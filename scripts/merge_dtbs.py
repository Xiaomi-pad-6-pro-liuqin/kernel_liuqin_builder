#!/usr/bin/env python3
"""Stage the liuqin cape base DTB and pack selected overlays into dtbo.img.

The two upstream source trees currently do not provide merge_dtbs.py. This
small repository-local equivalent keeps the merge/packaging step reproducible:
the cape base tree is exported as `dtb`, while the liuqin overlay is packaged
in an Android DT table image using the companion mkdtboimg.py.
"""
from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
from pathlib import Path


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dtb", required=True, type=Path, help="compiled cape base DTB")
    parser.add_argument("--dtbo", required=True, type=Path, help="compiled liuqin overlay DTBO")
    parser.add_argument("--output-dir", required=True, type=Path)
    parser.add_argument("--mkdtboimg", required=True, type=Path)
    args = parser.parse_args()
    for path in (args.dtb, args.dtbo, args.mkdtboimg):
        if not path.is_file() or path.stat().st_size == 0:
            parser.error(f"input file is missing or empty: {path}")
    args.output_dir.mkdir(parents=True, exist_ok=True)
    shutil.copy2(args.dtb, args.output_dir / "dtb")
    result = subprocess.run(
        [sys.executable, str(args.mkdtboimg), "create", str(args.output_dir / "dtbo.img"), str(args.dtbo)],
        check=False,
    )
    if result.returncode:
        return result.returncode
    if (args.output_dir / "dtbo.img").stat().st_size <= 32:
        raise SystemExit("generated dtbo.img is unexpectedly small")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
