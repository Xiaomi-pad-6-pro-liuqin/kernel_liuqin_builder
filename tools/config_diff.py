#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Compare the stock liuqin .config against gki_defconfig + fragments.

Usage: config_diff.py <full .config> <out_dir> <base1> [<base2> ...]
Bases are applied in order (later ones override earlier ones).
"""
import re
import sys
from pathlib import Path

SET_RE = re.compile(r"^(CONFIG_\w+)=(.*)$")
UNSET_RE = re.compile(r"^# (CONFIG_\w+) is not set$")


def parse(path):
	opts = {}
	for line in Path(path).read_text(encoding="utf-8", errors="replace").splitlines():
		line = line.rstrip()
		m = SET_RE.match(line)
		if m:
			opts[m.group(1)] = m.group(2)
			continue
		m = UNSET_RE.match(line)
		if m:
			opts[m.group(1)] = "n"
	return opts


def main():
	cfg_path, out_dir, bases = sys.argv[1], Path(sys.argv[2]), sys.argv[3:]
	out_dir.mkdir(parents=True, exist_ok=True)
	cfg = parse(cfg_path)
	base = {}
	for b in bases:
		base.update(parse(b))

	changed = {k: (base[k], v) for k, v in cfg.items() if k in base and base[k] != v}
	added = {k: v for k, v in cfg.items() if k not in base and v != "n"}
	missing = {k: v for k, v in base.items() if k not in cfg and v != "n"}
	dropped = {k: v for k, v in base.items() if k in cfg and cfg[k] == "n" and v != "n"}

	def dump(name, items):
		with open(out_dir / name, "w", encoding="utf-8", newline="\n") as f:
			for k in sorted(items):
				f.write(f"{k} {items[k]}\n")

	dump("added.txt", {k: v for k, v in added.items()})
	dump("missing.txt", missing)
	with open(out_dir / "changed.txt", "w", encoding="utf-8", newline="\n") as f:
		for k in sorted(changed):
			f.write(f"{k} base={changed[k][0]} liuqin={changed[k][1]}\n")

	print(f"config options:          {len(cfg)}")
	print(f"base options:            {len(base)}")
	print(f"differ in value:         {len(changed)}")
	print(f"only in liuqin (set):    {len(added)}")
	print(f"in base, absent liuqin:  {len(missing)}")
	print(f"in base, off in liuqin:  {len(dropped)}")


if __name__ == "__main__":
	main()
