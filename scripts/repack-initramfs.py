#!/usr/bin/env python3
"""Replace the kernel modules of a standard Ubuntu initrd with the P4Fab ones.

usage: repack-initramfs.py --base INITRD --modules DIR --release REL
                           --layout single|split --output FILE --report FILE

The archive is edited entry by entry instead of being extracted, so mode, owner, mtime,
symlink, hard link and device entries of the userland are carried over unchanged and no
root privilege is needed.  Input may be one compressed cpio, or uncompressed cpio
segments followed by the main one.  Anything that is not understood stops the build:
only kernel modules of the base are ever dropped.

DIR is a depmod-ed tree holding lib/modules/REL.
"""
import argparse, hashlib, os, re, stat, struct, subprocess, sys

EPOCH = 1792149683
MODULE_FILE = re.compile(r"(^|/)(modules\.[A-Za-z0-9_.]+|[^/]+\.ko(\.(zst|xz|gz))?)$")
EXECUTABLES = ["init", "bin/busybox", "sbin/modprobe", "bin/kmod", "bin/udevadm", "sbin/blkid",
               "bin/mount", "bin/run-init", "sbin/fsck", "sbin/fsck.ext4", "sbin/logsave"]
PLAIN_FILES = ["scripts/functions", "scripts/local", "conf/arch.conf", "conf/initramfs.conf"]
LIB_DIRS = ["usr/lib/aarch64-linux-gnu", "usr/lib", "usr/lib/aarch64-linux-gnu/systemd", "usr/lib/systemd"]


def fail(message):
    sys.exit("INITRAMFS_FAIL " + message)


class Entry:
    __slots__ = ("name", "f", "data")   # f: ino mode uid gid nlink mtime size maj min rmaj rmin namesize check

    def __init__(self, name, fields, data):
        self.name, self.f, self.data = name, fields, data

    mode = property(lambda self: self.f[1])


def parse_cpio(blob, start, what):
    """Return (entries, end offset after TRAILER!!!)."""
    entries, p = [], start
    while True:
        if blob[p:p + 6] != b"070701":
            fail(f"{what}: unsupported cpio header {blob[p:p+6]!r} at offset {p}")
        try:
            f = [int(blob[p + 6 + 8 * i:p + 14 + 8 * i], 16) for i in range(13)]
        except ValueError:
            fail(f"{what}: damaged cpio header at offset {p}")
        name_end = p + 110 + f[11]
        q = (name_end + 3) & ~3
        end = q + f[6]
        if end > len(blob) or not f[11]:
            fail(f"{what}: truncated cpio")
        name = blob[p + 110:name_end - 1].decode()
        p = (end + 3) & ~3
        if name == "TRAILER!!!":
            return entries, min(p, len(blob))
        name = name[2:] if name.startswith("./") else name
        if name.startswith("/") or ".." in name.split("/"):
            fail(f"{what}: unsafe path {name}")
        entries.append(Entry(name, f, blob[q:end]))


def decompress(blob, what):
    for magic, tool in ((b"\x28\xb5\x2f\xfd", ["zstd", "-qdc"]), (b"\x1f\x8b", ["gzip", "-qdc"]),
                        (b"\xfd7zXZ\x00", ["xz", "-qdc"]), (b"\x02\x21\x4c\x18", ["lz4", "-qdc"]),
                        (b"\x04\x22\x4d\x18", ["lz4", "-qdc"])):
        if blob.startswith(magic):
            r = subprocess.run(tool, input=blob, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            if r.returncode:
                fail(f"{what}: {tool[0]}: {r.stderr.decode(errors='replace').strip()}")
            return r.stdout, tool[0]
    fail(f"{what}: unknown data {blob[:6].hex()} (neither cpio nor a known compression)")


def read_segments(blob):
    segments, p = [], 0
    while p < len(blob):
        if blob[p:p + 4] == b"\0\0\0\0":
            p += 4
            continue
        what = f"segment {len(segments) + 1}"
        if blob[p:p + 5] == b"07070":
            entries, p = parse_cpio(blob, p, what)
            segments.append(("none", entries))
            continue
        if not blob[p:].strip(b"\0"):
            break
        plain, tool = decompress(blob[p:], what)
        entries, end = parse_cpio(plain, 0, what)
        if plain[end:].strip(b"\0"):
            fail(f"{what}: data after the end of the compressed cpio")
        segments.append((tool, entries))
        break
    if not segments:
        fail("empty initrd")
    return segments


def under_modules(name):
    return re.match(r"^(usr/)?lib/modules/", name) is not None


def is_droppable(e):
    return under_modules(e.name) and (stat.S_ISDIR(e.mode) or (stat.S_ISREG(e.mode) and MODULE_FILE.search(e.name)))


def split_base(segments):
    """Return (main entries, facts); refuse anything that would be lost silently."""
    for _, entries in segments:
        names = [e.name for e in entries]
        dup = {n for n in names if names.count(n) > 1} if len(set(names)) != len(names) else None
        if dup:
            fail(f"duplicate entries: {sorted(dup)[:3]}")
    mains = [i for i, (_, es) in enumerate(segments) if any(e.name == "init" for e in es)]
    if mains != [len(segments) - 1]:
        fail("the last segment, and only it, must contain /init")
    parents = {".", "", "usr", "usr/lib", "usr/lib/modules", "lib", "lib/modules"}
    for i, (_, entries) in enumerate(segments[:-1]):
        for e in entries:
            if not (is_droppable(e) or (e.name in parents and stat.S_ISDIR(e.mode))):
                fail(f"unknown content in early segment {i + 1}: {e.name}")
    main = segments[-1][1]
    for e in main:
        if under_modules(e.name) and not is_droppable(e):
            fail(f"unknown content below lib/modules: {e.name}")
    keep = [e for e in main if not under_modules(e.name)]
    kept_ids = {(e.f[7], e.f[8], e.f[0]) for e in keep if e.f[4] > 1 and not stat.S_ISDIR(e.mode)}
    for e in main:
        if under_modules(e.name) and not stat.S_ISDIR(e.mode) and (e.f[7], e.f[8], e.f[0]) in kept_ids:
            fail(f"hard link between a module and userland: {e.name}")
    return keep


class Tree:
    """Read-only view of a cpio entry list that follows symlinks."""

    def __init__(self, entries):
        self.e = {e.name.rstrip("/"): e for e in entries}
        self.link_data = {}
        for e in entries:
            if stat.S_ISREG(e.mode) and e.f[4] > 1 and e.data:
                key = (e.f[7], e.f[8], e.f[0])
                if key in self.link_data:
                    fail(f"hard link group with more than one content: {e.name}")
                self.link_data[key] = e.data

    def resolve(self, path):
        parts, done, hops = [p for p in path.split("/") if p not in ("", ".")], [], 0
        while parts:
            p = parts.pop(0)
            if p == "..":
                done = done[:-1]
                continue
            e = self.e.get("/".join(done + [p]))
            if e is None:
                return None
            if stat.S_ISLNK(e.mode):
                hops += 1
                if hops > 40:
                    return None
                target = e.data.decode()
                if target.startswith("/"):
                    done = []
                parts = [x for x in target.split("/") if x not in ("", ".")] + parts
            else:
                done.append(p)
        return self.e.get("/".join(done)) if done else None

    def data(self, e):
        return e.data or self.link_data.get((e.f[7], e.f[8], e.f[0]), b"")


def elf_info(b):
    """(machine, interpreter, needed, runpaths) of an ELF64 LE file."""
    if b[4] != 2 or b[5] != 1:
        return None, None, [], []
    machine, = struct.unpack_from("<H", b, 18)
    phoff, = struct.unpack_from("<Q", b, 32)
    size, count = struct.unpack_from("<HH", b, 54)
    loads, dyn, interp = [], None, None
    for i in range(count):
        t, _, off, va, _, fs = struct.unpack_from("<IIQQQQ", b, phoff + i * size)
        if t == 1: loads.append((va, off, fs))
        elif t == 2: dyn = (off, fs)
        elif t == 3: interp = b[off:off + fs].rstrip(b"\0").decode()
    needed, paths = [], []
    if dyn:
        tags = [struct.unpack_from("<QQ", b, dyn[0] + o) for o in range(0, dyn[1], 16)]
        table = next((v for t, v in tags if t == 5), None)
        if table is not None:
            base = next(o + table - va for va, o, fs in loads if va <= table < va + fs)
            text = lambda v: b[base + v:b.index(b"\0", base + v)].decode()
            for t, v in tags:
                if t == 0: break
                if t == 1: needed.append(text(v))
                elif t in (15, 29): paths += text(v).split(":")
    return machine, interp, needed, paths


def check_userland(tree):
    release = tree.resolve("etc/os-release") or tree.resolve("usr/lib/os-release")
    if release is None:
        fail("no os-release in the initrd")
    text = tree.data(release).decode()
    if not re.search(r'^ID="?ubuntu"?$', text, re.M) or not re.search(r'^VERSION_ID="24\.04"$', text, re.M):
        fail("the initrd is not from Ubuntu 24.04")
    missing = [p for p in EXECUTABLES + PLAIN_FILES if tree.resolve(p) is None]
    if missing:
        fail("missing required files: " + " ".join(missing))
    for p in EXECUTABLES:
        e = tree.resolve(p)
        if not stat.S_ISREG(e.mode) or e.mode & 0o111 != 0o111:
            fail(f"not an executable file: {p} mode {e.mode:o}")
        if not tree.data(e).startswith((b"\x7fELF", b"#!")):
            fail(f"neither a program nor a script: {p}")
    if "DPKG_ARCH=arm64" not in tree.data(tree.resolve("conf/arch.conf")).decode().split():
        fail("the initrd is not for arm64")
    elfs = 0
    for name, e in sorted(tree.e.items()):
        if not stat.S_ISREG(e.mode):
            continue
        b = tree.data(e)
        if b[:4] != b"\x7fELF":
            continue
        elfs += 1
        machine, interp, needed, paths = elf_info(b)
        if machine != 183:
            fail(f"not an AArch64 program: {name}")
        if interp and tree.resolve(interp) is None:
            fail(f"missing loader {interp} for {name}")
        here = os.path.dirname(name)
        dirs = [p.replace("$ORIGIN", here).replace("${ORIGIN}", here).strip("/") for p in paths] + LIB_DIRS
        for lib in needed:
            if not any(tree.resolve(f"{d}/{lib}") for d in dirs):
                fail(f"missing library {lib} for {name}")
    dangling = [n for n, e in tree.e.items() if stat.S_ISLNK(e.mode) and tree.resolve(n) is None]
    return {"elf_files_checked": elfs, "dangling_symlinks": len(dangling), "dangling": sorted(dangling)}


def new_entry(name, mode, data, ino, links=1):
    return Entry(name, [ino, mode, 0, 0, links, EPOCH, len(data), 0, 0, 0, 0, len(name) + 1, 0], data)


def module_entries(root, release, first_ino, with_ko=True, with_parent=False):
    top = os.path.join(root, "lib/modules", release)
    if not os.path.isdir(top):
        fail(f"missing {top}")
    out, ino = [], first_ino
    if with_parent:
        out.append(new_entry("usr/lib/modules", stat.S_IFDIR | 0o755, b"", ino, 2)); ino += 1
    for dirpath, dirs, files in os.walk(top):
        dirs.sort()
        if not with_ko and dirpath != top:
            continue
        rel = os.path.relpath(dirpath, root)
        out.append(new_entry("usr/" + rel, stat.S_IFDIR | 0o755, b"", ino, 2)); ino += 1
        for f in sorted(files):
            path = os.path.join(dirpath, f)
            if os.path.islink(path) or not MODULE_FILE.search(f):
                fail(f"unexpected file in the module tree: {path}")
            with open(path, "rb") as s:
                out.append(new_entry(f"usr/{rel}/{f}", stat.S_IFREG | 0o644, s.read(), ino)); ino += 1
    return out


def write_cpio(entries):
    out = bytearray()
    for e in entries + [Entry("TRAILER!!!", [0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 11, 0], b"")]:
        f = list(e.f)
        f[6], f[11] = len(e.data), len(e.name.encode()) + 1
        out += b"070701" + b"".join(b"%08X" % v for v in f) + e.name.encode() + b"\0"
        out += b"\0" * (-len(out) % 4) + e.data
        out += b"\0" * (-len(out) % 4)
    out += b"\0" * (-len(out) % 512)
    return bytes(out)


def describe(entries):
    """name -> everything except inode/device numbers; used to compare userlands."""
    tree = Tree(entries)
    return {e.name: (e.f[1:4], e.f[5], e.f[9:11], hashlib.sha256(tree.data(e)).hexdigest()) for e in entries}


def main():
    a = argparse.ArgumentParser()
    for name in ("base", "modules", "release", "output", "report"):
        a.add_argument("--" + name, required=True)
    a.add_argument("--layout", choices=("single", "split"), required=True)
    a = a.parse_args()
    if os.path.exists(a.output):
        fail(f"refusing to overwrite {a.output}")
    with open(a.base, "rb") as s:
        base = s.read()
    segments = read_segments(base)
    keep = split_base(segments)
    facts = check_userland(Tree(keep))
    parent = Tree(keep).e.get("usr/lib/modules")   # the base's own directory entry is kept
    if parent is None or not stat.S_ISDIR(parent.mode):
        fail("the main segment has no usr/lib/modules directory")
    ino = max(e.f[0] for e in keep) + 1
    full = module_entries(a.modules, a.release, ino)
    if a.layout == "single":
        plain, prefix = write_cpio(keep + full), b""
    else:
        # The RC5.1 layout: modules in an uncompressed cpio, their index in both.
        up = [new_entry(n, stat.S_IFDIR | 0o755, b"", i + 1, 2) for i, n in enumerate((".", "usr", "usr/lib"))]
        prefix = write_cpio(up + module_entries(a.modules, a.release, 10, with_parent=True))
        plain = write_cpio(keep + module_entries(a.modules, a.release, ino, with_ko=False))
    packed = subprocess.run(["zstd", "-q", "-19", "-T4", "-c"], input=plain, stdout=subprocess.PIPE, check=True).stdout
    result = prefix + packed
    # Read the result back and compare it with the input before writing it.
    again = read_segments(result)
    if len(again) != (1 if a.layout == "single" else 2):
        fail("readback: segment count")
    if describe(split_base(again)) != describe(keep):
        fail("readback: userland changed")
    with open(a.output, "xb") as s:
        s.write(result)
    base_ko = sum(1 for _, es in segments for e in es if re.search(r"\.ko(\.|$)", e.name))
    lines = {
        "base_initrd_sha256": hashlib.sha256(base).hexdigest(), "base_initrd_size": len(base),
        "base_segments": len(segments), "base_compression": ",".join(t for t, _ in segments),
        "base_modules_dropped": base_ko, "userland_entries": len(keep),
        "userland_symlinks": sum(stat.S_ISLNK(e.mode) for e in keep),
        "userland_hardlinked": sum(e.f[4] > 1 and stat.S_ISREG(e.mode) for e in keep),
        "userland_devices": sum(stat.S_ISCHR(e.mode) or stat.S_ISBLK(e.mode) for e in keep),
        "elf_files_checked": facts["elf_files_checked"], "dangling_symlinks": facts["dangling_symlinks"],
        "dangling_symlink_names": ",".join(facts["dangling"]),
        "layout": a.layout, "modules_added": sum(e.name.endswith(".ko") for e in full),
        "output_sha256": hashlib.sha256(result).hexdigest(), "output_size": len(result), "userland_unchanged": "PASS"}
    with open(a.report, "w") as s:
        s.writelines(f"{k}={v}\n" for k, v in lines.items())
    print(f"INITRAMFS_PASS layout={a.layout} segments={len(segments)} modules={lines['modules_added']} sha256={lines['output_sha256']}")


if __name__ == "__main__":
    main()
