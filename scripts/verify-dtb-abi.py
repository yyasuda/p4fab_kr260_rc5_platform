#!/usr/bin/env python3
"""Check the DTB and the macb patch against the hardware ABI descriptor.
usage: verify-dtb-abi.py DTB DESCRIPTOR REGISTER_LAYOUT MACB_PATCH REPORT

This is the Linux half of RC5.1's scripts/verify_csr_address_contract.py.  The FPGA half
(XSA/HWH and RTL) stays in p4fab_kr260_rc5 and uses the same descriptor and layout."""
import hashlib, re, struct, sys


def fail(m): sys.exit("DTB_ABI_FAIL " + m)


def fdt(b):
    magic, total, off, soff = struct.unpack(">4I", b[:16])
    if magic != 0xd00dfeed or total > len(b): fail("not a DTB")
    root, stack, p = None, [], off
    while True:
        t, = struct.unpack(">I", b[p:p+4]); p += 4
        if t == 1:
            e = b.index(0, p); n = b[p:e].decode(); p = (e + 4) & ~3; d = {}
            if stack: stack[-1][n] = d
            else: root = d
            stack.append(d)
        elif t == 2: stack.pop()
        elif t == 3:
            l, o = struct.unpack(">2I", b[p:p+8]); p += 8
            stack[-1]["@" + b[soff+o:b.index(0, soff+o)].decode()] = b[p:p+l]; p = (p + l + 3) & ~3
        elif t == 9: return root
        elif t != 4: fail("bad token")


def nodes(tree, path=""):
    yield path, tree
    for k, v in tree.items():
        if isinstance(v, dict): yield from nodes(v, path + "/" + k)


def main():
    if len(sys.argv) != 6: fail(__doc__)
    dtb, desc, layout, patch, report = sys.argv[1:]
    v = dict(l.rstrip("\n").split("=", 1) for l in open(desc))
    raw = open(dtb, "rb").read(); tree = fdt(raw); every = list(nodes(tree))
    s = lambda x: x.encode() + b"\0"
    u32 = lambda x: struct.pack(">I", int(x, 0))
    if tree.get("@p4fab,hardware-abi") != s(v["hardware_abi"]): fail("hardware ABI name")
    if tree.get("@p4fab,pl-generation") != u32(v["pl_generation"]): fail("root PL generation")
    rows = []
    for name, base, size in (
            ("p4fab-vnp4", "vnp4_physical_base", v["vnp4_platform_aperture"]),
            ("p4fab-statistics", "statistics_physical_base", v["statistics_platform_aperture"]),
            ("p4fab-gem0-control", "gem0_control_base", "0x1000"), ("p4fab-gem0-fifo-status", "gem0_fifo_status_base", "0x1000"),
            ("p4fab-gem0-pause-config", "gem0_pause_config_base", "0x1000"), ("p4fab-gem1-control", "gem1_control_base", "0x1000"),
            ("p4fab-gem1-fifo-status", "gem1_fifo_status_base", "0x1000"), ("p4fab-gem1-pause-config", "gem1_pause_config_base", "0x1000")):
        found = [(p, n) for p, n in every if p.rsplit("/", 1)[-1].split("@")[0] == name]
        if len(found) != 1: fail(f"{name}: {len(found)} nodes")
        p, n = found[0]; b = int(v[base], 0)
        if int(p.rsplit("@", 1)[1], 16) != b or n.get("@reg") != struct.pack(">4I", 0, b, 0, int(size, 0)): fail(f"{name}: address or size")
        rows.append(f"node_{name}=0x{b:08X}+{size}")
    ports = {}
    for p, n in every:
        m = re.search(r"/ethernet@(ff0[bcd]0000)$", p)
        if m: ports[m.group(1)] = n
    if set(ports) != {"ff0b0000", "ff0c0000", "ff0d0000"}: fail("GEM0/1/2 nodes")
    for unit, key in (("ff0b0000", "gem0_role"), ("ff0c0000", "gem1_role")):
        n = ports[unit]
        if v[key] != "datapath" or n.get("@xlnx,external-fifo-role") != s("datapath"): fail(key)
        if n.get("@xlnx,external-fifo-pause-generation") != u32(v["pl_generation"]): fail(key + " generation")
    if v["gem2_role"] != "normal-macb-cpu-port" or any("external-fifo" in k for k in ports["ff0d0000"]): fail("gem2_role")
    text = open(patch).read(); count = 0
    if v["csr_abi"] != "dual-gem-datapath-v1": fail("csr_abi")
    for line in open(layout):
        if line.startswith("#"): continue
        name, offset = line.split(); count += 1
        if not re.search(rf"^\+#define {name}\s+{offset}$", text, re.M): fail(f"macb register offset: {name}")
    if count != 9: fail("register layout table")
    sha = lambda f: hashlib.sha256(open(f, "rb").read()).hexdigest()
    with open(report, "w") as f:
        f.write("\n".join([f"dtb_sha256={sha(dtb)}", f"descriptor_sha256={sha(desc)}", f"register_layout_sha256={sha(layout)}", *rows, f"registers={count}", "verification=PASS", ""]))
    print("DTB_ABI_PASS")


main()
