#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# Builder for the Xiaomi Pad 6 Pro (liuqin, SM8475) kernel.
#
# Strict order: toolchain -> kernel -> devicetrees -> external modules
# -> AnyKernel3 zip. Every repository is cloned with --depth=1.
#
# Layout under $WORK (default: ./out):
#   src/kernel                 android_kernel_xiaomi_sm8450
#   src/sm8450-devicetrees     android_kernel_xiaomi_sm8450-devicetrees
#   src/sm8450-modules         android_kernel_xiaomi_sm8450-modules
#   toolchain/                 Clang/LLVM (cached by CI)
#   kbuild/                    kernel O= directory
#   dist/                      final artifacts
#
# The directory names under src/ are fixed: arch/arm64/boot/dts/vendor in
# the kernel is a symlink to ../../../../../sm8450-devicetrees.

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="${WORK:-$ROOT/out}"
SRC="$WORK/src"
KSRC="$SRC/kernel"
DTSRC="$SRC/sm8450-devicetrees"
MODSRC="$SRC/sm8450-modules"
KOUT="$WORK/kbuild"
DIST="$WORK/dist"
STAGE="$WORK/stage"
DTB_OUT="$WORK/dtb"
TOOLCHAIN="${TOOLCHAIN:-$WORK/toolchain}"

ORG_URL="${ORG_URL:-https://github.com/Xiaomi-pad-6-pro-liuqin}"
KERNEL_REPO="${KERNEL_REPO:-$ORG_URL/android_kernel_xiaomi_sm8450}"
DT_REPO="${DT_REPO:-$ORG_URL/android_kernel_xiaomi_sm8450-devicetrees}"
MODULES_REPO="${MODULES_REPO:-$ORG_URL/android_kernel_xiaomi_sm8450-modules}"
KERNEL_BRANCH="${KERNEL_BRANCH:-lineage-24.0}"
DT_BRANCH="${DT_BRANCH:-}"
MODULES_BRANCH="${MODULES_BRANCH:-}"

# Same compiler family as the stock config (Android clang 12.0.5, r416183b).
CLANG_VERSION="${CLANG_VERSION:-clang-r416183b}"
TOOLCHAIN_URL="${TOOLCHAIN_URL:-https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/android12-release/${CLANG_VERSION}.tar.gz}"

DEFCONFIG="${DEFCONFIG:-liuqin_defconfig}"
CUSTOM_FRAGMENT="${CUSTOM_FRAGMENT:-$ROOT/liuqin_custom.config}"
JOBS="${JOBS:-$(nproc)}"

# Device tree packaging (see step 3). Names are bare dtb names without
# the .dtb suffix, resolved inside the built vendor/qcom directory.
DTB_BASES="${DTB_BASES:-waipio-v2 waipio cape}"
# Optional: space separated .dtbo names to merge into every base with
# fdtoverlay. Empty means: use the dtbs already produced by kbuild.
DTB_OVERLAYS="${DTB_OVERLAYS:-}"
# Which overlays are packed into dtbo.img (shell glob, relative to dtbo dir).
DTBO_GLOB="${DTBO_GLOB:-*.dtbo}"

# Extra make variables for modules that need Kconfig-style switches.
# They mirror the Android.mk of each module and may need tuning.
DISPLAY_OPTS="${DISPLAY_OPTS:-CONFIG_DRM_MSM=m}"
AUDIO_OPTS="${AUDIO_OPTS:-}"
# 1 = a failing external module is reported but does not stop the build.
KEEP_GOING="${KEEP_GOING:-0}"

DATE="$(date -u +%Y%m%d)"

log()  { printf '\n==> %s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

kmake() {
	make -C "$KSRC" O="$KOUT" ARCH=arm64 LLVM=1 LLVM_IAS=1 \
		CROSS_COMPILE=aarch64-linux-gnu- -j"$JOBS" "$@"
}

clone() { # url branch dir
	local url="$1" branch="$2" dir="$3"
	if [ -n "${GIT_TOKEN:-}" ]; then
		url="${url/https:\/\//https://x-access-token:${GIT_TOKEN}@}"
	fi
	rm -rf "$dir"
	if [ -n "$branch" ]; then
		git clone --depth=1 --branch "$branch" "$url" "$dir"
	else
		git clone --depth=1 "$url" "$dir"
	fi
}

# ---------------------------------------------------------------- 1. toolchain
step_toolchain() {
	log "1/5 toolchain: $CLANG_VERSION"
	if [ ! -x "$TOOLCHAIN/bin/clang" ]; then
		mkdir -p "$TOOLCHAIN"
		curl -fL --retry 3 -o "$WORK/clang.tar.gz" "$TOOLCHAIN_URL"
		tar -xzf "$WORK/clang.tar.gz" -C "$TOOLCHAIN"
		rm -f "$WORK/clang.tar.gz"
	else
		echo "toolchain cache hit: $TOOLCHAIN"
	fi
	export PATH="$TOOLCHAIN/bin:$PATH"
	clang --version | head -n 1
	command -v ld.lld llvm-strip >/dev/null \
		|| die "ld.lld/llvm-strip not found in $TOOLCHAIN/bin"
}

# ------------------------------------------------------------------ 2. kernel
step_kernel() {
	log "2/5 kernel: $KERNEL_REPO ($KERNEL_BRANCH)"
	mkdir -p "$SRC"
	clone "$KERNEL_REPO" "$KERNEL_BRANCH" "$KSRC"
	clone "$DT_REPO" "$DT_BRANCH" "$DTSRC"
	clone "$MODULES_REPO" "$MODULES_BRANCH" "$MODSRC"

	[ -f "$KSRC/arch/arm64/configs/$DEFCONFIG" ] \
		|| die "$DEFCONFIG is missing in the kernel tree (is the defconfig commit pushed?)"
	[ -e "$KSRC/arch/arm64/boot/dts/vendor" ] \
		|| die "vendor dts symlink is missing in the kernel tree"

	rm -rf "$KOUT"
	mkdir -p "$KOUT"
	kmake "$DEFCONFIG"

	if [ -f "$CUSTOM_FRAGMENT" ]; then
		log "merging $(basename "$CUSTOM_FRAGMENT") into .config"
		# -m: only merge; olddefconfig below resolves the new symbols
		# (the tree is newer than the 5.10.177 stock config).
		ARCH=arm64 "$KSRC/scripts/kconfig/merge_config.sh" -m \
			-O "$KOUT" "$KOUT/.config" "$CUSTOM_FRAGMENT"
	fi
	kmake olddefconfig

	local sym
	for sym in CONFIG_ARCH_WAIPIO CONFIG_ARCH_CAPE CONFIG_BUILD_ARM64_DT_OVERLAY; do
		grep -q "^${sym}=y" "$KOUT/.config" \
			|| die "$sym did not survive olddefconfig (Kconfig dependency?)"
	done
	grep -q '^CONFIG_CFG80211=m' "$KOUT/.config" \
		|| warn "CONFIG_CFG80211=m was not applied; cfg80211.ko will be missing"

	# "dtbs" is built in step 3 and "modules" provides Module.symvers.
	kmake Image modules
	[ -f "$KOUT/arch/arm64/boot/Image" ] || die "Image was not produced"
	[ -f "$KOUT/Module.symvers" ] || die "Module.symvers was not produced"
}

# ------------------------------------------------------------- 3. devicetrees
step_dtb() {
	log "3/5 devicetrees: $DT_REPO"
	[ -d "$DTSRC/qcom" ] || die "no qcom/ directory in $DTSRC"
	kmake dtbs

	local dtdir="$KOUT/arch/arm64/boot/dts/vendor/qcom"
	[ -d "$dtdir" ] || die "dtb output directory not found: $dtdir"
	rm -rf "$DTB_OUT"
	mkdir -p "$DTB_OUT/merged" "$DIST"

	local base ovl found=0 out args
	for base in $DTB_BASES; do
		[ -f "$dtdir/$base.dtb" ] || { warn "base $base.dtb not built, skipped"; continue; }
		found=1
		if [ -n "$DTB_OVERLAYS" ]; then
			args=()
			for ovl in $DTB_OVERLAYS; do
				[ -f "$dtdir/$ovl" ] || die "overlay $ovl not found in $dtdir"
				args+=("$dtdir/$ovl")
			done
			out="$DTB_OUT/merged/$base.dtb"
			fdtoverlay -i "$dtdir/$base.dtb" -o "$out" "${args[@]}"
		else
			cp "$dtdir/$base.dtb" "$DTB_OUT/merged/$base.dtb"
		fi
	done
	[ "$found" = 1 ] || die "none of the base dtbs ($DTB_BASES) was built"

	# vendor_boot carries all dtbs concatenated, the bootloader picks one.
	cat "$DTB_OUT"/merged/*.dtb > "$DTB_OUT/dtb"

	# dtbo.img from the overlays selected by DTBO_GLOB.
	local -a dtbos
	mapfile -t dtbos < <(cd "$dtdir" && ls $DTBO_GLOB 2>/dev/null | sort)
	[ "${#dtbos[@]}" -gt 0 ] || die "no overlays match '$DTBO_GLOB' in $dtdir"
	local -a paths=()
	for ovl in "${dtbos[@]}"; do paths+=("$dtdir/$ovl"); done
	python3 "$ROOT/tools/mkdtboimg.py" create "$DTB_OUT/dtbo.img" \
		--page_size=4096 "${paths[@]}"
	echo "dtb: $(du -h "$DTB_OUT/dtb" | cut -f1), dtbo.img: ${#dtbos[@]} overlays"
}

# -------------------------------------------------------------- 4. modules
EXTRA_SYMS="$KOUT/Module.symvers"

ext_module() { # name dir [make vars...]
	local name="$1" dir="$2"
	shift 2
	local abs="$MODSRC/qcom/opensource/$dir"
	if [ ! -d "$abs" ]; then
		warn "module dir missing: $dir"
		[ "$KEEP_GOING" = 1 ] && return 0 || die "module dir missing: $dir"
	fi
	log "module: $name ($dir)"
	if kmake M="$abs" modules KBUILD_EXTRA_SYMBOLS="$EXTRA_SYMS" "$@"; then
		[ -f "$abs/Module.symvers" ] && EXTRA_SYMS="$EXTRA_SYMS $abs/Module.symvers"
	else
		[ "$KEEP_GOING" = 1 ] || die "module $name failed"
		warn "module $name failed (KEEP_GOING=1, continuing)"
	fi
}

step_modules() {
	log "4/5 external modules: $MODULES_REPO"
	[ -d "$MODSRC/qcom/opensource" ] || die "no qcom/opensource in $MODSRC"

	# Order is fixed: camera and display link against mmrm symbols.
	ext_module mmrm mmrm-driver MMRM_ROOT="$MODSRC/qcom/opensource/mmrm-driver"
	# shellcheck disable=SC2086
	ext_module display display-drivers \
		DISPLAY_ROOT="$MODSRC/qcom/opensource/display-drivers" $DISPLAY_OPTS
	ext_module camera camera-kernel \
		CAMERA_KERNEL_ROOT="$MODSRC/qcom/opensource/camera-kernel" \
		KERNEL_ROOT="$KSRC" MODNAME=camera
	# shellcheck disable=SC2086
	ext_module audio audio-kernel \
		AUDIO_ROOT="$MODSRC/qcom/opensource/audio-kernel" \
		MODNAME=audio_dlkm $AUDIO_OPTS
	# Same variables as wlan/qcacld-3.0/Makefile passes to kbuild.
	ext_module wlan wlan/qcacld-3.0 \
		WLAN_ROOT="$MODSRC/qcom/opensource/wlan/qcacld-3.0" \
		CONFIG_QCA_CLD_WLAN=m WLAN_PROFILE=qcacld-3.0 \
		DYNAMIC_SINGLE_CHIP=qcacld-3.0 MODNAME=qca_cld3_qcacld-3.0 \
		DEVNAME=qcacld-3.0 WLAN_CTRL_NAME=wlan

	# Collect and strip every .ko (in-tree and out-of-tree).
	rm -rf "$STAGE/modules"
	mkdir -p "$STAGE/modules"
	local ko
	while IFS= read -r ko; do
		cp -f "$ko" "$STAGE/modules/"
	done < <(find "$KOUT" "$MODSRC" -name '*.ko' -type f | sort)
	local n
	n="$(find "$STAGE/modules" -name '*.ko' | wc -l)"
	[ "$n" -gt 0 ] || die "no .ko files were built"
	find "$STAGE/modules" -name '*.ko' -exec llvm-strip --strip-debug {} +

	# Load order: entries of modules.list.msm.liuqin that were built,
	# then every other built module.
	local list="$KSRC/modules.list.msm.liuqin"
	: > "$STAGE/modules/modules.load"
	if [ -f "$list" ]; then
		while IFS= read -r ko; do
			[ -n "$ko" ] && [ -f "$STAGE/modules/$ko" ] && echo "$ko" >> "$STAGE/modules/modules.load"
		done < "$list"
		while IFS= read -r ko; do
			[ -n "$ko" ] && [ ! -f "$STAGE/modules/$ko" ] && warn "listed but not built: $ko"
		done < "$list"
	fi
	( cd "$STAGE/modules" && ls ./*.ko | sed 's|^\./||' | sort ) \
		| grep -vxFf "$STAGE/modules/modules.load" >> "$STAGE/modules/modules.load" || true
	echo "$n modules collected"
}

# -------------------------------------------------------------- 5. packaging
step_package() {
	log "5/5 AnyKernel3 package"
	local sha zip ak
	sha="$(git -C "$KSRC" rev-parse --short HEAD)"
	zip="AnyKernel3-liuqin-${DATE}-${sha}.zip"
	ak="$STAGE/ak"

	rm -rf "$ak" "$DIST"
	mkdir -p "$DIST" "$ak"
	cp -a "$ROOT/AnyKernel3/." "$ak/"
	cp "$KOUT/arch/arm64/boot/Image" "$ak/Image"
	cp "$DTB_OUT/dtb" "$ak/dtb"
	cp "$DTB_OUT/dtbo.img" "$ak/dtbo.img"

	mkdir -p "$ak/modules/vendor/lib/modules"
	cp "$STAGE"/modules/*.ko "$STAGE/modules/modules.load" \
		"$ak/modules/vendor/lib/modules/"
	rm -f "$ak/modules/.placeholder"

	sed -i "s|^kernel.string=.*|kernel.string=liuqin kernel ${sha} (${DATE})|" \
		"$ak/anykernel.sh"
	( cd "$ak" && zip -r9q "$DIST/$zip" . -x '.git*' -x '*.md' )

	cp "$KOUT/arch/arm64/boot/Image" "$DIST/Image"
	cp "$DTB_OUT/dtbo.img" "$DIST/dtbo.img"
	cp "$KOUT/Module.symvers" "$DIST/Module.symvers"
	ls -l "$DIST"
	echo "$zip" > "$DIST/zip-name.txt"
}

main() {
	mkdir -p "$WORK"
	local want="${1:-all}"
	case "$want" in
		all)
			step_toolchain; step_kernel; step_dtb; step_modules; step_package ;;
		*)
			die "usage: $0 [all]" ;;
	esac
	log "done: $DIST"
}

main "$@"
