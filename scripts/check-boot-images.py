#!/usr/bin/env python3
"""Check a P4Fab FIT or boot script by parsing its bytes, independently of mkimage.
  fit FIT KERNEL_GZ INITRAMFS DTB HARDWARE_ABI | script UIMG CMD ARCH(arm64=22)"""
import hashlib, struct, sys, zlib
def fail(m): sys.exit("CHECK_FAIL " + m)
def need(c, m):
    if not c: fail(m)
def fdt(b):
    magic, total, off, soff = struct.unpack(">4I", b[:16])
    need(magic == 0xd00dfeed and total <= len(b), "not a FIT/FDT")
    root, stack, p = {}, [], off
    while True:
        t, = struct.unpack(">I", b[p:p+4]); p += 4
        if t == 1:
            e = b.index(0, p); n = b[p:e].decode(); p = (e + 4) & ~3
            d = {}; 
            if stack:
                need(n not in stack[-1], "duplicate node " + n); stack[-1][n] = d
            else: root = d
            stack.append(d)
        elif t == 2: stack.pop()
        elif t == 3:
            l, o = struct.unpack(">2I", b[p:p+8]); p += 8
            k = b[soff+o:b.index(0, soff+o)].decode(); stack[-1]["@"+k] = b[p:p+l]; p = (p + l + 3) & ~3
        elif t == 9: return root
        elif t != 4: fail("bad FDT token")
S = lambda s: s.encode() + b"\0"
A = lambda v: struct.pack(">2I", v >> 32, v & 0xffffffff)
def fit(path, kernel, initrd, dtb, abi):
    raw = open(path, "rb").read(); r = fdt(raw)
    need(set(r["images"]) == {"kernel", "ramdisk", "fdt"}, "image set")
    want = {"kernel": (kernel, dict(type="kernel", arch="arm64", os="linux", compression="gzip"), dict(load=0x200000, entry=0x200000)),
            "ramdisk": (initrd, dict(type="ramdisk", arch="arm64", os="linux", compression="none"), {}),
            "fdt": (dtb, dict(type="flat_dt", arch="arm64", compression="none"), dict(load=0x44000000))}
    for n, (f, strs, addrs) in want.items():
        i = r["images"][n]; data = open(f, "rb").read()
        need(i.get("@data") == data, n + " payload differs from input")
        for k, v in strs.items(): need(i.get("@"+k) == S(v), f"{n}.{k}")
        for k in ("load", "entry"):
            need(i.get("@"+k) == (A(addrs[k]) if k in addrs else None), f"{n}.{k} address")
        hs = [k for k in i if not k.startswith("@")]
        need(hs == ["hash-1"], n + " hash node set")
        need(i["hash-1"].get("@algo") == S("sha256") and i["hash-1"].get("@value") == hashlib.sha256(data).digest(), n + " hash")
    c = r["configurations"]
    need(c.get("@default") == S("conf-1") and [k for k in c if k[0] != "@"] == ["conf-1"], "configuration set")
    need({k: v for k, v in c["conf-1"].items() if k != "@description"} == {"@kernel": S("kernel"), "@ramdisk": S("ramdisk"), "@fdt": S("fdt")}, "conf-1 links")
    d = fdt(open(dtb, "rb").read()); need(d.get("@p4fab,hardware-abi") == S(abi), "DTB hardware ABI")
    need(0x10000000 + len(raw) < 0x4b000000, "U-Boot memory limit")
def script(path, cmd, arch):
    b = open(path, "rb").read(); c = open(cmd, "rb").read()
    m, hcrc, _, size, load, ep, dcrc, os_, ar, ty, comp, _ = struct.unpack(">7I4B32s", b[:64])
    need(m == 0x27051956, "uImage magic"); need(zlib.crc32(b[:4] + b"\0"*4 + b[8:64]) == hcrc, "header CRC")
    need(len(b) == 64 + size and zlib.crc32(b[64:]) == dcrc, "data size/CRC")
    need((os_, ar, ty, comp, load, ep) == (5, int(arch), 6, 0, 0, 0), f"header type {(os_, ar, ty, comp, load, ep)}")
    need(struct.unpack(">2I", b[64:72]) == (len(c), 0) and b[72:72+len(c)] == c and not any(b[72+len(c):]), "script body differs")
{"fit": fit, "script": script}[sys.argv[1]](*sys.argv[2:]); print("CHECK_PASS", sys.argv[1])
