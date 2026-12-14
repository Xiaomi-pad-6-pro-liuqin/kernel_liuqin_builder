#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Install the stock liuqin config into android_kernel_xiaomi_sm8450.

Run from the GitHub root folder:
    python kernel_liuqin_builder/tools/install_config.py
"""
import shutil
from pathlib import Path

ROOT = Path(".")
KERNEL = ROOT / "android_kernel_xiaomi_sm8450"

COPIES = [
	(ROOT / "config", KERNEL / "arch/arm64/configs/liuqin_defconfig"),
	(KERNEL / "modules.list.msm.waipio", KERNEL / "modules.list.msm.liuqin"),
	(KERNEL / "modules.vendor_blocklist.msm.waipio",
	 KERNEL / "modules.vendor_blocklist.msm.liuqin"),
]


def main():
	for src, dst in COPIES:
		if not src.is_file():
			raise SystemExit(f"missing source: {src}")
		data = src.read_bytes().replace(b"\r\n", b"\n")
		dst.write_bytes(data)
		print(f"{src} -> {dst} ({len(data)} B)")


if __name__ == "__main__":
	main()
