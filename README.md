# LiQiuin kernel build and AnyKernel3 packager

This repository builds a flashable `AnyKernel3-liuqin-<UTC date>-<kernel SHA>.zip` from source. The GitHub Actions workflow runs on pushes and supports manual builds with a selectable kernel/modules branch and an optional clean build.

`Xiaomi-pad-6-pro-liuqin/informations` is project context for AI-assisted reverse engineering and kernel modification; it is not checked out or used as a build input. The build uses the upstream LineageOS source repositories, plus the LiQiuin-specific device-tree branch needed to produce the device DT overlay. Separate reverse-engineering materials are not cloned as build inputs.

## Source layout verified for this build

- `LineageOS/android_kernel_xiaomi_sm8450` defaults to `lineage-24.0`. There is no `liuqin_defconfig`; the repository does have `arch/arm64/configs/vendor/waipio_GKI.config` and `vendor/mondrian_GKI.config`. The build starts with `gki_defconfig`, merges those GKI/vendor fragments plus a small build fragment enabling Cape DT overlays and module versioning, then runs `olddefconfig`.
- `LineageOS/android_kernel_xiaomi_sm8450-modules` defaults to `lineage-24.0`. The script discovers external `Kbuild` module roots, builds them against the prepared kernel output tree, passes previously generated `Module.symvers` files along, and schedules `qcom/opensource/wlan/qcacld-3.0` after the other modules.
- `LineageOS/android_kernel_xiaomi_sm8450-devicetrees` defaults to `lineage-24.0` and contains shared Qualcomm/Cape DTS sources. The organization copies of all three LineageOS repositories were checked against the same branch and currently point to identical commit hashes; the build now clones LineageOS directly.
- The MiCode-derived organization fork `Xiaomi-pad-6-pro-liuqin/kernel_devicetree` has the `liuqin-t-oss` branch. Its liuqin-specific overlay is `qcom/liuqin-sm8475-pm8008-overlay.dts`, and its Makefile declares that overlay against the `cape.dtb`, `cape-v2.dtb`, and `capep.dtb` base family. The build selects `cape.dtb` for this package and produces an Android-format `dtbo.img` from the liuqin overlay.

At the time this pipeline was prepared, neither the selected `kernel_devicetree/liuqin-t-oss` branch nor the legacy organization devicetree branch contained `merge_dtbs.py` or `mkdtboimg.py`. This repository therefore supplies focused equivalents in `scripts/`: `merge_dtbs.py` stages the base tree and invokes `mkdtboimg.py` to build the Android DT table image.

The requested `informations` repository could not be retrieved during implementation (GitHub returned “Repository not found” for `Xiaomi-pad-6-pro-liuqin/informations`). Likewise, the specified Melt Kernel `melt-rebase` tree did not contain an `AnyKernel3/` directory. Please restore access/update those references if their project-specific rules or a Melt-specific installer implementation must supersede the defaults here. The included installer/tool layout is based on the upstream AnyKernel3 template and retains its license.

## Local build

On Ubuntu 22.04/24.04, install the packages listed in `.github/workflows/build.yml`, then run:

```bash
./build.sh
```

The script shallow-clones the kernel, modules, shared devicetrees and liuqin MiCode-derived device-tree source. It downloads LLVM/Clang 19.1.7 from the LLVM GitHub release to `.toolchains/` if no cached installation exists. No AOSP checkout or organization-provided prebuilts are required. Common overrides:

```bash
KERNEL_BRANCH=lineage-24.0 \
LIUQIN_DT_BRANCH=liuqin-t-oss \
LLVM_VERSION=19.1.7 JOBS=8 ./build.sh
```

Use `CLEAN_BUILD=true ./build.sh` to delete the worktree, output, artifacts, and configured toolchain cache before rebuilding. `TOOLCHAIN_DIR`, `WORK_DIR`, `OUT_DIR`, `ARTIFACT_DIR`, repository URLs/branches, and `LLVM_ARCHIVE_URL` can be overridden through environment variables.

## Outputs

On success, `artifacts/` contains:

- `AnyKernel3-liuqin-<date>-<hash>.zip` and a SHA-256 checksum;
- the raw `Image`, `dtb`, `dtbo.img`, and built external `.ko` files for inspection.

The AnyKernel3 installer checks `device.name1=liuqin`, replaces the boot image kernel, hands the DTB to the boot/vendor-boot path handled by AnyKernel3, flashes the packaged `dtbo.img` to the active `dtbo` partition when available, and includes the external modules under `vendor/lib/modules` for installation. Module ABI/KMI compatibility remains dependent on the target ROM/device vendor image; test with a known-good boot image and recovery before daily use.

## GitHub Actions

`Build liuqin kernel` runs on pushes and `workflow_dispatch`. Manual inputs:

- `kernel_branch` (default `lineage-24.0`) selects the kernel/modules branch;
- `clean_build` removes the toolchain and build cache;
- `publish_release` optionally publishes the ZIP and checksum as a GitHub Release.

The workflow caches the LLVM distribution, validates the kernel image, DTBO image, and module bundle, and uploads build outputs as a 30-day GitHub Artifact.
