#!/usr/bin/env python3
"""Create a minimal Android DT table image (DTBO v0) from one or more overlays."""
from __future__ import annotations

import argparse
import os
import struct
import sys
from pathlib import Path

MAGIC = 0xD7B7AB1E
HEADER = struct.Struct("<8I")
ENTRY = struct.Struct("<8I")


def align(value: int, boundary: int) -> int:
    return (value + boundary - 1) // boundary * boundary


def create(output: Path, inputs: list[Path], page_size: int) -> None:
    if not inputs:
        raise ValueError("at least one DTBO input is required")
    if page_size <= 0 or page_size & (page_size - 1):
        raise ValueError("page size must be a positive power of two")
    payloads = []
    for path in inputs:
        data = path.read_bytes()
        if not data:
            raise ValueError(f"empty DTBO input: {path}")
        payloads.append(data)
    header_size = HEADER.size
    entry_size = ENTRY.size
    entries_offset = header_size
    first_blob_offset = align(entries_offset + entry_size * len(payloads), page_size)
    entries = []
    cursor = first_blob_offset
    for data in payloads:
        entries.append(ENTRY.pack(len(data), cursor, 0, 0, 0, 0, 0, 0))
        cursor = align(cursor + len(data), page_size)
    total_size = cursor
    header = HEADER.pack(
        MAGIC,
        total_size,
        header_size,
        entry_size,
        len(payloads),
        entries_offset,
        page_size,
        0,
    )
    output.parent.mkdir(parents=True, exist_ok=True)
    with output.open("wb") as stream:
        stream.write(header)
        for entry in entries:
            stream.write(entry)
        stream.write(b"\0" * (first_blob_offset - stream.tell()))
        for data in payloads:
            stream.write(data)
            padding = align(stream.tell(), page_size) - stream.tell()
            if padding:
                stream.write(b"\0" * padding)
    if output.stat().st_size != total_size:
        raise OSError("internal error: generated DT table size does not match header")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    create_parser = sub.add_parser("create", help="create a DT table image")
    create_parser.add_argument("output", type=Path)
    create_parser.add_argument("dtbos", nargs="+", type=Path)
    create_parser.add_argument("--page_size", "--page-size", type=int, default=4096)
    args = parser.parse_args()
    try:
        create(args.output, args.dtbos, args.page_size)
    except (OSError, ValueError) as error:
        print(f"mkdtboimg.py: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
