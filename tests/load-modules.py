#!/usr/bin/env python3
"""Pretend that three modules of MODULE_TREE are loaded.  usage: load-modules.py ROOT MODULE_TREE"""
import pathlib, re, sys
root, tree = map(pathlib.Path, sys.argv[1:])
for name in ("raid1", "raid456", "xor"):
    for p in tree.rglob(name + ".ko"):
        m = re.search(rb"\x04\0\0\0\x14\0\0\0\x03\0\0\0GNU\0.{20}", p.read_bytes(), re.S)
        if m:
            d = root / "sys/module" / name; (d / "notes").mkdir(parents=True)
            (d / "initstate").write_text("live\n"); (d / "notes/.note.gnu.build-id").write_bytes(m[0])
