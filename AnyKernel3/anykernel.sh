### AnyKernel3 installer for Xiaomi Pad 6 Pro (liuqin)
### Based on the AnyKernel3 template by osm0sis; see LICENSE.

properties() { '
kernel.string=Liuqin custom kernel
do.devicecheck=1
do.modules=1
do.systemless=0
do.cleanup=1
do.cleanuponabort=0
device.name1=liuqin
device.name2=
device.name3=
device.name4=
device.name5=
supported.versions=
supported.patchlevels=
supported.vendorpatchlevels=
'; }

# Device uses A/B slots. AnyKernel detects the active slot and handles boot,
# vendor_boot and dtbo partition flashing according to the image layout.
BLOCK=boot;
IS_SLOT_DEVICE=1;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;
NO_VBMETA_PARTITION_PATCH=1;

. tools/ak3-core.sh;

dump_boot;
write_boot;
