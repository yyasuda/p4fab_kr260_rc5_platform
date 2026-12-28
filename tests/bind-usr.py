#!/usr/bin/env python3
"""Show the programs and libraries of the host read-only in ROOT (for sandbox.sh; one process
instead of two "mount" processes for each of several hundred entries).  usage: bind-usr.py ROOT"""
import ctypes, os, sys
R = sys.argv[1]; libc = ctypes.CDLL(None, use_errno=True)
RDONLY, REMOUNT, BIND, REC = 1, 32, 4096, 16384
SKIP = {"/usr/lib/modules", "/usr/lib/firmware", "/usr/share/flash-kernel", "/usr/share/doc", "/usr/share/man"}


def mount(src, dst, flags):
    return 0 if libc.mount(src and src.encode(), dst.encode(), None, flags, None) == 0 else ctypes.get_errno()


def bind(src, flags):
    e = mount(src, R + src, BIND | flags)
    if e:
        sys.exit(f"bind {src}: {os.strerror(e)}")
    if flags:   # as before: a failure of this second step is not an error
        mount(None, R + src, REMOUNT | BIND | RDONLY)


for d in ("/usr/bin", "/usr/sbin", "/usr/lib64", "/usr/libexec"):
    if os.path.isdir(d):
        os.makedirs(R + d, exist_ok=True); bind(d, REC)
for top in ("/usr/lib", "/usr/share"):
    for n in sorted(os.listdir(top)):
        d = f"{top}/{n}"
        if n.startswith(".") or d in SKIP or n.startswith("p4fab-platform"):
            continue
        if os.path.islink(d):
            if os.path.islink(R + d) or os.path.isfile(R + d):
                os.unlink(R + d)
            os.symlink(os.readlink(d), R + d)
        elif os.path.isdir(d):
            os.makedirs(R + d, exist_ok=True); bind(d, REC)
        elif os.path.isfile(d):
            if not os.path.exists(R + d):
                open(R + d, "w").close()
            bind(d, 0)
