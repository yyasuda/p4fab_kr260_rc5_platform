#!/usr/bin/env python3
"""usage: test-initramfs.py UBUNTU_INITRD MODULE_TREE [INITRD_WITHOUT_FSCK]
MODULE_TREE: a depmod-ed tree with lib/modules/REL.  Damages or rearranges a real initrd and
checks that repack-initramfs.py refuses it, or carries the userland over unchanged."""
import copy, gzip, importlib.util, os, pathlib, stat, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
tool = pathlib.Path(__file__).resolve().parents[1] / "scripts/repack-initramfs.py"
spec = importlib.util.spec_from_file_location("repack", tool); m = importlib.util.module_from_spec(spec); sys.dont_write_bytecode = True; spec.loader.exec_module(m)
base = pathlib.Path(sys.argv[1]).read_bytes(); rel, = os.listdir(sys.argv[2] + "/lib/modules")
early, main = [es for _, es in m.read_segments(base)]
tmp = pathlib.Path(tempfile.mkdtemp()); keep = m.split_base([("none", early), ("zstd", main)])
E = lambda name, mode, data=b"", ino=900000, links=1, uid=0, rdev=(0, 0): m.Entry(name, [ino, mode, uid, uid, links, 1, len(data), 8, 1, *rdev, len(name) + 1, 0], data)
z = lambda es: subprocess.run(["zstd", "-q", "-1", "-c"], input=m.write_cpio(es), stdout=subprocess.PIPE, check=True).stdout
def edit(name, fn):
    out = copy.deepcopy(main); hit = [e for e in out if e.name == name]; assert len(hit) == 1, name; fn(hit[0]); return out
def edit_content(name, fn):
    """The content of a hard-linked file is stored under only one of its names."""
    e = next(e for e in main if e.name == name); key = (e.f[7], e.f[8], e.f[0])
    return edit(next(x.name for x in main if (x.f[7], x.f[8], x.f[0]) == key and x.data), lambda x: setattr(x, "data", fn(x.data)))
def setf(i, v): return lambda e: e.f.__setitem__(i, v)
def sub(a, b): 
    def f(e): assert a in e.data; e.data = e.data.replace(a, b)
    return f
W = m.write_cpio; no = lambda n: [e for e in main if e.name != n]
real = lambda p: m.Tree(main).resolve(p).name
ko = [e for e in early if e.name.endswith((".ko.zst", ".ko"))][:3]; dirs = [e for e in early if stat.S_ISDIR(e.mode)]
extra = [E("dev/console", 0o20600, rdev=(5, 1)), E("dev", 0o40755, links=2, ino=900001), E("usr/bin/suid", 0o104755, b"#!/bin/sh\n", 900002, uid=1000), E("abs", 0o120777, b"/usr/bin/busybox", 900003)]
R, A = [], []
R += [("microcode-like file in the early part", W(early[:4] + [E("kernel/x86/microcode/x.bin", 0o100644, b"x")]) + z(main), "unknown content in early segment 1: kernel/x86/microcode/x.bin"),
      ("unknown file beside the early modules", W(early + [E("usr/lib/modules/NOTICE", 0o100644, b"x")]) + z(main), "unknown content in early"),
      ("unknown file in a second early part", W(early) + W([E("etc/keep.me", 0o100644, b"x")]) + z(main), "unknown content in early segment 2"),
      ("symlink in the early part", W([E("usr/lib/modules/x.ko", 0o120777, b"/x")]) + z(main), "unknown content in early"),
      ("unknown file below lib/modules in the main part", W(early) + z(main + [E("usr/lib/modules/extra.bin", 0o100644, b"x")]), "unknown content below lib/modules"),
      ("archive appended after the main part", W(early) + z(main) + W([E("etc/late", 0o100644, b"x")]), ""),
      ("overlay after an uncompressed main part", W(main) + W([E("etc/late", 0o100644, b"x")]), "last segment"),
      ("same path twice", W(early) + z(main + [E("init", 0o100755, b"x")]), "duplicate"),
      ("no fsck.ext4", W(early) + z(no(real("sbin/fsck.ext4") if real("sbin/fsck.ext4") != "usr/sbin/e2fsck" else "usr/sbin/fsck.ext4")), "missing required files: sbin/fsck.ext4"),
      ("no busybox", W(early) + z(no("usr/bin/busybox")), "missing required files: bin/busybox"),
      ("library missing", W(early) + z(no("usr/lib/aarch64-linux-gnu/libblkid.so.1")), "missing library libblkid.so.1"),
      ("loader missing", W(early) + z(no("usr/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1")), "missing "),
      ("x86 program", W(early) + z(edit_content("usr/bin/busybox", lambda d: d[:18] + b"\x3e\0" + d[20:])), "not an AArch64 program"),
      ("hard link group with two contents", W(early) + z(edit("usr/bin/busybox", lambda e: setattr(e, "data", b"\x3e\0"))), "more than one content"),
      ("busybox overwritten with garbage", W(early) + z(edit_content("usr/bin/busybox", lambda d: b"garbage")), "neither a program nor a script: bin/busybox"),
      ("init not executable", W(early) + z(edit("init", setf(1, 0o100644))), "not an executable file: init"),
      ("Ubuntu 22.04", W(early) + z(edit(real("etc/os-release"), sub(b'VERSION_ID="24.04"', b'VERSION_ID="22.04"'))), "not from Ubuntu 24.04"),
      ("amd64 configuration", W(early) + z(edit("conf/arch.conf", sub(b"arm64", b"amd64"))), "not for arm64"),
      ("truncated", base[:-100000], ""), ("damaged early header", W(early)[:200] + b"??" + W(early)[202:] + z(main), ""),
      ("random data", os.urandom(5000), "unknown data"), ("empty", b"", "empty"), ("early part only", W(early), "last segment")]
if len(sys.argv) > 3: R.append(("official image initrd (no fsck)", pathlib.Path(sys.argv[3]).read_bytes(), "missing required files: sbin/fsck sbin/fsck.ext4 sbin/logsave"))
A += [("as delivered (early + zstd)", base, main), ("one zstd archive", z(main + [e for e in early if e.name not in {x.name for x in main}]), main),
      ("one gzip archive", gzip.compress(W(main), 1), main), ("one uncompressed archive", W(main), main), ("two early module parts", W(dirs + ko) + W(early) + z(main), main),
      ("device, setuid, other owner, absolute link", W(early) + z(main + extra), main + extra)]
def run(i, blob, layout):
    f = tmp / f"i{i}"; f.write_bytes(blob); out = tmp / f"o{i}"
    r = subprocess.run([tool, "--base", f, "--modules", sys.argv[2], "--release", rel, "--layout", layout, "--output", out, "--report", tmp / f"r{i}"], text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    f.unlink(); return r.returncode, (r.stdout.strip().splitlines() or [""])[-1], out
bad = 0
def show(ok, text):
    global bad; bad += not ok; print("PASS" if ok else "FAIL", text)
with ThreadPoolExecutor(6) as pool:
    for (name, _, msg), (rc, out, f) in zip(R, pool.map(lambda x: run(f"r{x[0]}", x[1][1], "single"), enumerate(R))):
        show(rc != 0 and out.startswith("INITRAMFS_FAIL") and msg in out and not f.exists(), f"refused: {name} | {out[:120]}")
    jobs = [(n, b, want, l) for n, b, want in A for l in ("single", "split")] + [("again, for reproducibility", base, main, "single"), ("again, for reproducibility", base, main, "split")]
    seen = {}
    for (name, _, want, layout), (rc, out, f) in zip(jobs, pool.map(lambda x: run(f"a{x[0]}", x[1][1], x[1][3]), enumerate(jobs))):
        ok = rc == 0
        if ok:
            segs = m.read_segments(f.read_bytes()); got = m.describe(m.split_base(segs))
            ok = got == m.describe(m.split_base([("x", want)])) and len(segs) == (1 if layout == "single" else 2)
            links = lambda es: sorted(sorted(e.name for e in es if (e.f[7:9], e.f[0]) == k) for k in {(tuple(e.f[7:9]), e.f[0]) for e in es if e.f[4] > 1 and stat.S_ISREG(e.mode)} for k in [(list(k[0]), k[1])])
            ok = ok and links(m.split_base(segs)) == links(m.split_base([("x", want)]))
            data = f.read_bytes()
            if name.startswith(("as delivered", "again")): ok = ok and seen.setdefault(layout, data) == data
        show(ok, f"accepted, userland, attributes and hard links kept ({layout}): {name} | {out[:90]}")
print(f"TOTAL {len(R) + len(jobs)} FAILED {bad}"); subprocess.run(["rm", "-rf", str(tmp)]); sys.exit(1 if bad else 0)
