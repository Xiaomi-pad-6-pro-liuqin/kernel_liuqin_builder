#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
WORK_DIR="${WORK_DIR:-$ROOT_DIR/.work}"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/out}"
ARTIFACT_DIR="${ARTIFACT_DIR:-$ROOT_DIR/artifacts}"
TOOLCHAIN_DIR="${TOOLCHAIN_DIR:-$ROOT_DIR/.toolchains/llvm-${LLVM_VERSION:-19.1.7}}"
LLVM_VERSION="${LLVM_VERSION:-19.1.7}"
KERNEL_BRANCH="${KERNEL_BRANCH:-lineage-24.0}"
MODULES_BRANCH="${MODULES_BRANCH:-$KERNEL_BRANCH}"
DT_BRANCH="${DT_BRANCH:-lineage-24.0}"
LIUQIN_DT_BRANCH="${LIUQIN_DT_BRANCH:-liuqin-t-oss}"
JOBS="${JOBS:-$(nproc)}"
CLEAN_BUILD="${CLEAN_BUILD:-false}"

KERNEL_URL="${KERNEL_URL:-https://github.com/Xiaomi-pad-6-pro-liuqin/android_kernel_xiaomi_sm8450.git}"
MODULES_URL="${MODULES_URL:-https://github.com/Xiaomi-pad-6-pro-liuqin/android_kernel_xiaomi_sm8450-modules.git}"
DT_URL="${DT_URL:-https://github.com/Xiaomi-pad-6-pro-liuqin/android_kernel_xiaomi_sm8450-devicetrees.git}"
LIUQIN_DT_URL="${LIUQIN_DT_URL:-https://github.com/Xiaomi-pad-6-pro-liuqin/kernel_devicetree.git}"

log() { printf '\n[%s] %s\n' "$(date -u +'%H:%M:%S')" "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "Missing required command: $1"; }

for cmd in git curl tar xz make python3 zip sha256sum; do need "$cmd"; done
[[ "$JOBS" =~ ^[0-9]+$ ]] && (( JOBS > 0 )) || die "JOBS must be a positive integer"

if [[ "$CLEAN_BUILD" == "true" || "$CLEAN_BUILD" == "1" ]]; then
  log "Clean build requested: removing build outputs and cached toolchain"
  rm -rf -- "$WORK_DIR" "$OUT_DIR" "$ARTIFACT_DIR" "$TOOLCHAIN_DIR"
fi
mkdir -p "$WORK_DIR" "$OUT_DIR" "$ARTIFACT_DIR" "$(dirname -- "$TOOLCHAIN_DIR")"

clone_shallow() {
  local url="$1" branch="$2" destination="$3"
  if [[ -d "$destination/.git" ]]; then
    local checked_out
    checked_out="$(git -C "$destination" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
    if [[ "$checked_out" == "$branch" ]]; then
      log "Using existing shallow checkout: $destination ($branch)"
      return
    fi
    rm -rf -- "$destination"
  fi
  log "Cloning $url at $branch (depth=1)"
  git clone --depth=1 --single-branch --branch "$branch" "$url" "$destination"
}

KERNEL_SRC="$WORK_DIR/android_kernel_xiaomi_sm8450"
MODULES_SRC="$WORK_DIR/android_kernel_xiaomi_sm8450-modules"
DT_COMMON_SRC="$WORK_DIR/android_kernel_xiaomi_sm8450-devicetrees"
LIUQIN_DT_SRC="$WORK_DIR/kernel_devicetree"
clone_shallow "$KERNEL_URL" "$KERNEL_BRANCH" "$KERNEL_SRC"
clone_shallow "$MODULES_URL" "$MODULES_BRANCH" "$MODULES_SRC"
clone_shallow "$DT_URL" "$DT_BRANCH" "$DT_COMMON_SRC"
clone_shallow "$LIUQIN_DT_URL" "$LIUQIN_DT_BRANCH" "$LIUQIN_DT_SRC"

if [[ ! -x "$TOOLCHAIN_DIR/bin/clang" || ! -x "$TOOLCHAIN_DIR/bin/llvm-strip" ]]; then
  mkdir -p "$TOOLCHAIN_DIR"
  archive="$WORK_DIR/llvm-${LLVM_VERSION}-linux-x64.tar.xz"
  url="${LLVM_ARCHIVE_URL:-https://github.com/llvm/llvm-project/releases/download/llvmorg-${LLVM_VERSION}/LLVM-${LLVM_VERSION}-Linux-X64.tar.xz}"
  log "Downloading standalone LLVM/Clang ${LLVM_VERSION} from GitHub Releases"
  curl --fail --location --retry 5 --retry-delay 2 --connect-timeout 30 "$url" --output "$archive"
  tmp_extract="$WORK_DIR/llvm-extract"
  rm -rf -- "$tmp_extract"
  mkdir -p "$tmp_extract"
  tar -xJf "$archive" -C "$tmp_extract" --strip-components=1
  [[ -x "$tmp_extract/bin/clang" ]] || die "LLVM archive did not contain bin/clang"
  rm -rf -- "$TOOLCHAIN_DIR"
  mv "$tmp_extract" "$TOOLCHAIN_DIR"
  rm -f "$archive"
fi
export PATH="$TOOLCHAIN_DIR/bin:$PATH"
export ARCH=arm64
export SUBARCH=arm64
export LLVM=1
export LLVM_IAS=1
export CROSS_COMPILE=aarch64-linux-gnu-
export HOSTCC=clang
export HOSTCXX=clang++
export HOSTAR=llvm-ar
export LD=ld.lld

log "Configuring GKI base plus the repository's WAIPIO vendor fragment"
[[ -f "$KERNEL_SRC/arch/arm64/configs/gki_defconfig" ]] || die "gki_defconfig not found in kernel source"
[[ -f "$KERNEL_SRC/arch/arm64/configs/vendor/waipio_GKI.config" ]] || die "vendor/waipio_GKI.config not found"
make -C "$KERNEL_SRC" O="$OUT_DIR" ARCH=arm64 LLVM=1 LLVM_IAS=1 gki_defconfig
cat > "$WORK_DIR/liuqin-build.config" <<'CONFIG'
CONFIG_BUILD_ARM64_DT_OVERLAY=y
CONFIG_ARCH_CAPE=y
CONFIG_ARCH_WAIPIO=y
CONFIG_MODULES=y
CONFIG_MODVERSIONS=y
CONFIG_LOCALVERSION="-liuqin"
CONFIG_LOCALVERSION_AUTO=n
CONFIG
"$KERNEL_SRC/scripts/kconfig/merge_config.sh" -m -O "$OUT_DIR" \
  "$OUT_DIR/.config" \
  "$KERNEL_SRC/arch/arm64/configs/vendor/waipio_GKI.config" \
  "$KERNEL_SRC/arch/arm64/configs/vendor/mondrian_GKI.config" \
  "$WORK_DIR/liuqin-build.config"
make -C "$KERNEL_SRC" O="$OUT_DIR" ARCH=arm64 LLVM=1 LLVM_IAS=1 olddefconfig

log "Preparing the DT source overlay: common Qualcomm sources + LiQiuin T branch"
# The legacy organization devicetree repo supplies the common cape/Qualcomm
# sources; its MiCode-derived fork supplies liuqin-specific fragments and overlay.
DT_TREE="$LIUQIN_DT_SRC"
[[ -f "$DT_TREE/qcom/Makefile" ]] || die "Missing qcom/Makefile in LiQiuin DT source"
VENDOR_DTS="$KERNEL_SRC/arch/arm64/boot/dts/vendor"
mkdir -p "$VENDOR_DTS"
rm -rf -- "$VENDOR_DTS/qcom" "$VENDOR_DTS/xiaomi"
cp -a "$DT_TREE/qcom" "$VENDOR_DTS/qcom"
if [[ -d "$DT_TREE/xiaomi" ]]; then cp -a "$DT_TREE/xiaomi" "$VENDOR_DTS/xiaomi"; fi
cp "$DT_TREE/Makefile" "$VENDOR_DTS/Makefile"
# If the fork is missing common files, fill only absent paths from the
# organization's aligned Qualcomm devicetree checkout.
while IFS= read -r -d '' file; do
  rel="${file#"$DT_COMMON_SRC/"}"
  [[ -e "$VENDOR_DTS/$rel" ]] || { mkdir -p "$(dirname -- "$VENDOR_DTS/$rel")"; cp -a "$file" "$VENDOR_DTS/$rel"; }
done < <(find "$DT_COMMON_SRC" -type f -print0)

log "Building kernel Image and configured in-tree modules"
make -C "$KERNEL_SRC" O="$OUT_DIR" ARCH=arm64 LLVM=1 LLVM_IAS=1 \
  CROSS_COMPILE=aarch64-linux-gnu- HOSTCC=clang HOSTCXX=clang++ \
  -j"$JOBS" Image modules
IMAGE="$OUT_DIR/arch/arm64/boot/Image"
[[ -s "$IMAGE" ]] || die "Kernel build completed without Image"

log "Building DTBs/DTBOs through the kernel Kbuild tree"
make -C "$KERNEL_SRC" O="$OUT_DIR" ARCH=arm64 LLVM=1 LLVM_IAS=1 \
  CROSS_COMPILE=aarch64-linux-gnu- HOSTCC=clang HOSTCXX=clang++ -j"$JOBS" dtbs

find_one() {
  local search_root="$1" pattern="$2" result
  result="$(find "$search_root" -type f -name "$pattern" -print -quit)"
  [[ -n "$result" ]] || return 1
  printf '%s\n' "$result"
}
BASE_DTB="$(find_one "$OUT_DIR/arch/arm64/boot/dts" cape.dtb)" || die "cape.dtb was not generated"
LIUQIN_DTBO="$(find_one "$OUT_DIR/arch/arm64/boot/dts" liuqin-sm8475-pm8008-overlay.dtbo)" || die "LiQiuin DTBO was not generated"
python3 "$ROOT_DIR/scripts/merge_dtbs.py" \
  --dtb "$BASE_DTB" --dtbo "$LIUQIN_DTBO" \
  --output-dir "$WORK_DIR/dt-package" --mkdtboimg "$ROOT_DIR/scripts/mkdtboimg.py"

log "Building external modules in deterministic dependency order"
mapfile -t KBUILD_CANDIDATES < <(find "$MODULES_SRC" -type f -name Kbuild -printf '%h\n' | sort -u)
# The vendor tree contains many nested Kbuild fragments, not independent modules.
# Build only the shallowest Kbuild root in each subtree; dataipa is the one
# module group whose entry point is a Makefile rather than a root Kbuild file.
KBUILD_DIRS=()
if [[ -f "$MODULES_SRC/qcom/opensource/dataipa/Makefile" ]]; then
  KBUILD_DIRS+=("$MODULES_SRC/qcom/opensource/dataipa")
fi
for candidate in "${KBUILD_CANDIDATES[@]}"; do
  nested=false
  for selected in "${KBUILD_DIRS[@]}"; do
    if [[ "$candidate" == "$selected"/* ]]; then nested=true; break; fi
  done
  [[ "$nested" == false ]] && KBUILD_DIRS+=("$candidate")
done
((${#KBUILD_DIRS[@]} > 0)) || die "No external Kbuild module roots found"
# Ensure common WLAN exports are available before qcacld's dependent module.
mapfile -t KBUILD_DIRS < <(printf '%s\n' "${KBUILD_DIRS[@]}" | awk '
  /\/qcacld-3\.0$/ { late[++n]=$0; next }
  { print }
  END { for (i=1; i<=n; i++) print late[i] }
')
EXTRA_SYMBOLS=()
BUILT_MODULES=0
for module_dir in "${KBUILD_DIRS[@]}"; do
  [[ -f "$module_dir/Makefile" || -f "$module_dir/Kbuild" ]] || continue
  make_args=( -C "$KERNEL_SRC" O="$OUT_DIR" ARCH=arm64 LLVM=1 LLVM_IAS=1
    CROSS_COMPILE=aarch64-linux-gnu- HOSTCC=clang HOSTCXX=clang++
    M="$module_dir" "-j$JOBS" modules )
  if ((${#EXTRA_SYMBOLS[@]})); then
    make_args+=( "KBUILD_EXTRA_SYMBOLS=${EXTRA_SYMBOLS[*]}" )
  fi
  log "Building external module directory: ${module_dir#"$MODULES_SRC/"}"
  make "${make_args[@]}"
  if [[ -s "$module_dir/Module.symvers" ]]; then EXTRA_SYMBOLS+=("$module_dir/Module.symvers"); fi
  while IFS= read -r -d '' ko; do
    "$TOOLCHAIN_DIR/bin/llvm-strip" --strip-debug "$ko"
    ((BUILT_MODULES+=1))
  done < <(find "$module_dir" -type f -name '*.ko' -print0)
done
(( BUILT_MODULES > 0 )) || die "No external .ko modules were built"

log "Staging AnyKernel3 payload"
AK3="$ROOT_DIR/AnyKernel3"
cp "$IMAGE" "$AK3/Image"
cp "$WORK_DIR/dt-package/dtb" "$AK3/dtb"
cp "$WORK_DIR/dt-package/dtbo.img" "$AK3/dtbo.img"
rm -rf -- "$AK3/modules/vendor/lib/modules"
mkdir -p "$AK3/modules/vendor/lib/modules"
while IFS= read -r -d '' ko; do
  "$TOOLCHAIN_DIR/bin/llvm-strip" --strip-debug "$ko"
  cp "$ko" "$AK3/modules/vendor/lib/modules/"
done < <(find "$MODULES_SRC" -type f -name '*.ko' -print0)
[[ -n "$(find "$AK3/modules/vendor/lib/modules" -type f -name '*.ko' -print -quit)" ]] || die "No .ko files staged for AnyKernel3"

kernel_hash="$(git -C "$KERNEL_SRC" rev-parse --short=8 HEAD)"
build_date="$(date -u +%Y%m%d)"
zip_name="AnyKernel3-liuqin-${build_date}-${kernel_hash}.zip"
rm -f "$ARTIFACT_DIR"/AnyKernel3-liuqin-*.zip
(
  cd "$AK3"
  zip -q -r "$ARTIFACT_DIR/$zip_name" . -x '.*' '*/.*'
)
[[ -s "$ARTIFACT_DIR/$zip_name" ]] || die "Failed to create flashable archive"
cp "$IMAGE" "$ARTIFACT_DIR/Image"
cp "$WORK_DIR/dt-package/dtb" "$ARTIFACT_DIR/dtb"
cp "$WORK_DIR/dt-package/dtbo.img" "$ARTIFACT_DIR/dtbo.img"
cp -a "$AK3/modules/vendor/lib/modules" "$ARTIFACT_DIR/modules"
printf '%s  %s\n' "$(sha256sum "$ARTIFACT_DIR/$zip_name" | awk '{print $1}')" "$zip_name" > "$ARTIFACT_DIR/$zip_name.sha256"

log "SUCCESS: $ARTIFACT_DIR/$zip_name (kernel=$kernel_hash, external_modules=$BUILT_MODULES)"
