#!/usr/bin/env python3
"""Verify every module __versions CRC against this build's Module.symvers.

This parser intentionally reads the module ELF metadata itself.  It does not
accept matching vermagic as proof of CONFIG_MODVERSIONS ABI compatibility.
"""
import argparse
import pathlib
import struct
import subprocess
import sys


def module_bytes(path: pathlib.Path) -> bytes:
    if path.suffix == ".zst":
        return subprocess.run(["zstd", "-qdc", str(path)], check=True,
                              stdout=subprocess.PIPE).stdout
    return path.read_bytes()


def elf_section(data: bytes, wanted: str) -> bytes:
    if data[:4] != b"\x7fELF" or data[4] != 2 or data[5] != 1:
        raise ValueError("not little-endian ELF64")
    e_shoff = struct.unpack_from("<Q", data, 0x28)[0]
    e_shentsize, e_shnum, e_shstrndx = struct.unpack_from("<HHH", data, 0x3A)
    sections = []
    for i in range(e_shnum):
        off = e_shoff + i * e_shentsize
        sh_name = struct.unpack_from("<I", data, off)[0]
        sh_offset, sh_size = struct.unpack_from("<QQ", data, off + 0x18)
        sections.append((sh_name, sh_offset, sh_size))
    _, names_off, names_size = sections[e_shstrndx]
    names = data[names_off:names_off + names_size]
    for name_off, sec_off, sec_size in sections:
        end = names.find(b"\0", name_off)
        name = names[name_off:end].decode("ascii", "replace")
        if name == wanted:
            return data[sec_off:sec_off + sec_size]
    raise ValueError(f"missing {wanted}")


def versions(blob: bytes):
    pos = 0
    while pos < len(blob):
        if len(blob) - pos < 8:
            if any(blob[pos:]):
                raise ValueError("nonzero truncated __versions tail")
            return
        name_len, crc = struct.unpack_from("<II", blob, pos)
        if name_len == 0:
            if any(blob[pos:]):
                raise ValueError("zero-length record before nonzero data")
            return
        # Linux' variable-length modversion record stores the complete record
        # byte count: u32 length, u32 CRC, then the NUL/padded symbol name.
        if name_len < 9 or name_len > len(blob) - pos:
            raise ValueError(f"invalid symbol length {name_len}")
        raw = blob[pos + 8:pos + name_len]
        name = raw.split(b"\0", 1)[0].decode("ascii")
        yield name, crc
        pos += name_len


def load_symvers(path: pathlib.Path):
    result = {}
    for line in path.read_text().splitlines():
        fields = line.split()
        if len(fields) >= 2:
            result[fields[1]] = int(fields[0], 16)
    return result


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("symvers", type=pathlib.Path)
    ap.add_argument("module_tree", type=pathlib.Path)
    ap.add_argument("report", type=pathlib.Path)
    ap.add_argument("--expected-vermagic")
    args = ap.parse_args()
    expected = load_symvers(args.symvers)
    modules = sorted(p for p in args.module_tree.rglob("*.ko*") if p.is_file())
    checked_symbols = 0
    failures = []
    layout_seen = 0
    vermagic_seen = 0
    for module in modules:
        try:
            data = module_bytes(module)
            entries = list(versions(elf_section(data, "__versions")))
            modinfo = elf_section(data, ".modinfo").split(b"\0")
            vermagic = [x[9:].decode("ascii") for x in modinfo
                        if x.startswith(b"vermagic=")]
        except Exception as exc:
            failures.append(f"{module}: {exc}")
            continue
        if len(vermagic) != 1:
            failures.append(f"{module}: vermagic record count={len(vermagic)}")
        else:
            vermagic_seen += 1
            if args.expected_vermagic and vermagic[0] != args.expected_vermagic:
                failures.append(
                    f"{module}: vermagic={vermagic[0]!r}, expected={args.expected_vermagic!r}")
        for name, actual in entries:
            checked_symbols += 1
            if name == "module_layout":
                layout_seen += 1
            wanted = expected.get(name)
            if wanted is None:
                failures.append(f"{module}: {name}: absent from Module.symvers")
            elif actual != wanted:
                failures.append(
                    f"{module}: {name}: module=0x{actual:08x} symvers=0x{wanted:08x}")
    summary = [
        f"modules_checked={len(modules)}",
        f"versioned_symbols_checked={checked_symbols}",
        f"module_layout_records={layout_seen}",
        f"vermagic_records={vermagic_seen}",
        f"failures={len(failures)}",
    ]
    args.report.write_text("\n".join(summary + failures) + "\n")
    print("\n".join(summary))
    return 1 if failures or not modules or layout_seen != len(modules) else 0


if __name__ == "__main__":
    sys.exit(main())
