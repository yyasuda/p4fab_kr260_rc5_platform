#!/usr/bin/python3 -I
"""Examine the kernel log of this boot and record the result in /run/p4fab-platform.

Run by p4fab-kernel-log.timer soon after the boot and then every hour.  The first run judges the
boot; later runs continue where the last one stopped, so nothing is lost when the ring buffer of a
long-running machine wraps.  The kernel numbers its messages from 0: a message that was not read
from the kernel itself is counted as not examined.  The journal has no such numbers, so it can
reveal an error but never prove that nothing is missing.  check-platform.py reads the record."""
import json, os, re, stat, struct, subprocess, sys, time

DIR = "/run/p4fab-platform"
FILE = f"{DIR}/kernel-log.json"
BAD = re.compile(r"Oops|BUG:|Internal error|SError|Unable to handle kernel|Kernel panic|WARNING: |Call trace|soft lockup|synchronous external abort")
GEM = re.compile(r"macb (ff0[bcd]0000)\.ethernet.*Cadence GEM rev 0x50070106")
KERNEL = ("boot_id", "release", "version", "build_id")


def read(p, mode="r"):
    with open(p, mode) as f:
        return f.read()


def build_id():
    b, p = read("/sys/kernel/notes", "rb"), 0
    while p + 12 <= len(b):
        n, d, t = struct.unpack_from("<3I", b, p)
        name, p = b[p + 12:p + 12 + n], p + 12 + ((n + 3) & ~3)
        if t == 3 and name == b"GNU\0":
            return b[p:p + d].hex()
        p += (d + 3) & ~3
    raise ValueError("no build ID")


def kernel():
    k = "/proc/sys/kernel/"
    return dict(zip(KERNEL, (read(k + "random/boot_id").strip(), read(k + "osrelease").strip(), read(k + "version").strip(), build_id())))


def ring():
    """[(number, microseconds, text)] of all messages that the kernel still has."""
    fd, data, end = os.open("/dev/kmsg", os.O_RDONLY | os.O_NONBLOCK), [], time.monotonic() + 30
    try:
        while time.monotonic() < end:
            try:
                b = os.read(fd, 65536)
            except BlockingIOError:
                break
            except BrokenPipeError:     # overwritten while we were reading: shows up as missing numbers
                continue
            if not b:
                break
            data.append(b)
        else:
            raise ValueError("the kernel log grows faster than it can be read")
    finally:
        os.close(fd)
    out = []
    for line in b"".join(data).decode(errors="replace").split("\n"):
        if line and line[0] != " ":
            m = re.match(r"\d+,(\d+),(\d+),[^;]*;(.*)", line)
            if not m:
                raise ValueError(f"unknown kernel log format: {line[:60]}")
            out.append((int(m[1]), int(m[2]), m[3]))
    if not out:
        raise ValueError("the kernel log is empty")
    if out[0][0] == 0 and "Booting Linux on physical CPU" not in out[0][2]:
        raise ValueError("the first kernel message is not the start of a boot")
    return out


def journal(lo, hi):
    """Kernel messages of this boot that the journal has between two kernel times."""
    p = subprocess.run(("journalctl", "-k", "-b", "-o", "json", "--no-pager", "--output-fields=MESSAGE,_SOURCE_MONOTONIC_TIMESTAMP"),
                       stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, timeout=120, check=True).stdout
    out = []
    for line in p.splitlines():
        e = json.loads(line); t, m = int(e.get("_SOURCE_MONOTONIC_TIMESTAMP", -1)), e.get("MESSAGE")
        if lo <= t <= hi and t >= 0:
            out.append(m if isinstance(m, str) else bytes(m or ()).decode(errors="replace"))
    return out


def fresh(k):
    return {"format": 1, **k, "boot": None, "seq": -1, "us": -1, "gems": [], "problems": [], "lost": 0}


def examine(r, text):
    if BAD.search(text) and len(r["problems"]) < 20:
        r["problems"].append(text[:200])
    m = GEM.search(text)
    if m and m[1] not in r["gems"]:
        r["gems"].append(m[1])


def advance(r, log):
    """Examine every message after number r["seq"]."""
    if r["seq"] >= 0 and (log[-1][0] < r["seq"] or any(n == r["seq"] and t != r["us"] for n, t, _ in log)):
        raise ValueError("it does not belong to this kernel log")
    for n, t, text in log:
        if n <= r["seq"]:
            continue
        if n > r["seq"] + 1:    # no longer in the ring buffer: look for errors, but do not vouch for them
            r["lost"] += n - r["seq"] - 1
            try:
                for m in journal(r["us"], t):
                    examine(r, m)
            except (OSError, ValueError, TypeError, subprocess.SubprocessError):
                pass
        examine(r, text)
        r["seq"], r["us"] = n, t


def load(k):
    """(record, None), or (None, why it cannot be used)."""
    try:
        for p, kind in ((DIR, stat.S_ISDIR), (FILE, stat.S_ISREG)):
            s = os.lstat(p)
            if not kind(s.st_mode) or s.st_uid != 0 or s.st_mode & 0o022:
                return None, f"{p} is not protected"
        r = json.loads(read(FILE))
        if set(r) != set(fresh(k)) or r["format"] != 1 or not isinstance(r["boot"], dict):
            return None, "the record has another format"
        for x in KERNEL:
            if r[x] != k[x]:
                return None, f"the record is from another boot or kernel ({x})"
        return r, None
    except FileNotFoundError:
        return None, "there is no record"
    except (OSError, ValueError, TypeError) as e:
        return None, f"the record cannot be read: {type(e).__name__}"


def update():
    k, log = kernel(), ring()
    r, why = load(k)
    try:
        r = r or fresh(k); advance(r, log)
    except ValueError as e:
        r, why = fresh(k), str(e); advance(r, log)
    if r["boot"] is None:       # the first record of this boot; what follows is counted separately
        r["boot"] = {x: r[x] for x in ("seq", "us", "problems", "lost")}
        r.update(problems=[], lost=0)
    os.makedirs(DIR, mode=0o755, exist_ok=True)
    fd = os.open(FILE + ".new", os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, 0o600)
    with os.fdopen(fd, "w") as f:
        os.fchmod(fd, 0o600); json.dump(r, f, indent=1); f.write("\n")
    os.replace(FILE + ".new", FILE)
    b = r["boot"]
    print(f"KERNEL_LOG_RECORDED {'new' if why else 'continued'} boot=0-{b['seq']} problems={len(b['problems'])} not_examined={b['lost']}"
          f" until={r['seq']} problems={len(r['problems'])} not_examined={r['lost']}")


if __name__ == "__main__":
    try:
        update()
    except (OSError, ValueError) as e:
        sys.exit(f"KERNEL_LOG_NOT_RECORDED {e!r}")
