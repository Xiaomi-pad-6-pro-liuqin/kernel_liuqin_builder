# Kernel overlay

Files copied into the kernel tree by `build.sh` (`apply_kernel_overlay`) before
configuration. They are taken unmodified from the `liuqin-t-oss` branch of
`Xiaomi-pad-6-pro-liuqin/Xiaomi_Kernel_OpenSource` (commit `eb49e10`):

- `include/linux/mmhardware_sysfs.h`
- `drivers/misc/mmhardware_sysfs.c`

Those are required by `audio-kernel` (`cs35l43`, `wcd938x`, `spf-core`), which
is built with `CONFIG_MMHARDWARE_DETECTION` for `TARGET_PRODUCT=liuqin`. The
source is built into the kernel (`obj-y`), because it relies on
`subsys_initcall()` to create `/sys/mm_hardware`.
