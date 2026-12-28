#!/usr/bin/env python3
"""Create the directory tree of an imitation KR260 for test-target.sh.
usage: make-fake-kr260.py ROOT FLASH_KERNEL_PACKAGE_ROOT UBUNTU_FILES DTB
UBUNTU_FILES: extracted parts of Ubuntu's official Kria rootfs (boot/, etc/flash-kernel/)"""
import os, pathlib, re, shutil, struct, subprocess, sys
root, fk, ub, dtb = map(pathlib.Path, sys.argv[1:5]); root.mkdir(parents=True)
W = lambda p, t, m=0o644: (((root / p).parent.mkdir(parents=True, exist_ok=True)), (root / p).write_bytes(t if isinstance(t, bytes) else t.encode()), (root / p).chmod(m))
for d in ("proc", "dev", "tmp", "rel", "src", "root", "var/tmp", "boot/firmware", "usr/lib/modules/6.8.0-1036-xilinx", "usr/share", "var/lib", "run", "etc/systemd/system", "etc/NetworkManager/conf.d"): (root / d).mkdir(parents=True, exist_ok=True)
W("etc/os-release", 'ID=ubuntu\nVERSION_ID="24.04"\n'); W("etc/passwd", "root:x:0:0::/root:/bin/sh\n"); W("etc/group", "root:x:0:\n")
W("etc/default/flash-kernel", 'LINUX_KERNEL_CMDLINE="quiet splash"\n')
shutil.copytree(fk / "usr/share/flash-kernel", root / "usr/share/flash-kernel")
shutil.copytree(ub / "etc/flash-kernel", root / "etc/flash-kernel")
for f in ("image.fit", "boot.scr.uimg"): shutil.copy(ub / "boot/firmware" / f, root / "boot/firmware" / f)
for v, src in (("6.8.0-1015-xilinx", "6.8.0-1015-xilinx"),): 
    for n in ("vmlinuz", "initrd.img"): W(f"boot/{n}-{v}", (n + v).encode() * 100000)
its = (fk / "usr/share/flash-kernel/its/image-kria.its").read_text()
for v in ("6.8.0-1015-xilinx", "6.8.0-1036-xilinx"):
    for f in re.findall(r'/incbin/\("(/lib/firmware/[^"]+)"', its):
        W("usr" + f.replace("@@KERNEL_VERSION@@", v), subprocess.run(["dtc", "-q", "-I", "dts", "-O", "dtb"], input=b"/dts-v1/; / { };", stdout=subprocess.PIPE, check=True).stdout)
# live device trees: standard Ubuntu and P4Fab (from the real DTB)
id_ = {"model": b"ZynqMP KR260 revB\0", "compatible": b"xlnx,zynqmp-sk-kr260-revB\0xlnx,zynqmp-sk-kr260\0xlnx,zynqmp\0"}
for k, v in id_.items(): W("sys/firmware/ubuntu/" + k, v)
b = dtb.read_bytes(); off, so = struct.unpack(">2I", b[8:16]); p, path = off, []
while True:
    t, = struct.unpack(">I", b[p:p+4]); p += 4
    if t == 1: e = b.index(0, p); path.append(b[p:e].decode() or "p4fab"); p = (e + 4) & ~3; (root / "sys/firmware" / "/".join(path)).mkdir(parents=True, exist_ok=True)
    elif t == 2: path.pop()
    elif t == 3:
        l, o = struct.unpack(">2I", b[p:p+8]); p += 8; W("sys/firmware/" + "/".join(path) + "/" + b[so+o:b.index(0, so+o)].decode(), b[p:p+l]); p = (p + l + 3) & ~3
    elif t == 9: break
(root / "sys/firmware/devicetree").mkdir()
# network and GEM state
def dev(n, path, carrier="1"):
    W(f"sys/devices/{path}/net/{n}/carrier", carrier + "\n"); W(f"sys/devices/{path}/net/{n}/flags", "0x1003\n")  # boot() of test-target.sh sets it for the ports
    (root / f"sys/devices/{path}/net/{n}/device").symlink_to("/sys/devices/" + path); (root / "sys/class/net").mkdir(parents=True, exist_ok=True)
    (root / f"sys/class/net/{n}").symlink_to(f"/sys/devices/{path}/net/{n}")
dev("usb0", "platform/axi/xhci/usb1/1-1/1-1:1.0")
for n, a in (("eth0", "ff0b0000"), ("eth1", "ff0c0000"), ("eth2", "ff0d0000")):
    dev(n, f"platform/axi/{a}.ethernet"); (root / "sys/bus/platform/devices").mkdir(parents=True, exist_ok=True)
    (root / f"sys/bus/platform/devices/{a}.ethernet").symlink_to(f"/sys/devices/platform/axi/{a}.ethernet")
    (root / "sys/bus/platform/drivers/macb").mkdir(parents=True, exist_ok=True); (root / f"sys/devices/platform/axi/{a}.ethernet/driver").symlink_to("/sys/bus/platform/drivers/macb")
for a in ("ff0b0000", "ff0c0000"): W(f"sys/devices/platform/axi/{a}.ethernet/external_fifo_reload", "bootstrap\n")
(root / "sys/kernel").mkdir(); (root / "sys/module").mkdir()
# commands that need the real machine
W("stub/uname", '#!/bin/sh\ncase $1 in -r) cat /proc/sys/kernel/osrelease;; *) echo Linux;; esac\n', 0o755)
W("stub/systemctl", """#!/bin/sh
# Remembers enable/start of a unit like systemd does (link in multi-user.target.wants, active flag).
echo "systemctl $*" >> /run/calls; now=0; q=0; c=; u=; e=/etc/systemd/system
for a; do case $a in --now) now=1;; --quiet) q=1;; -*|ActiveState) ;; *) if [ -z "$c" ]; then c=$a; else u=$a; fi;; esac; done
[ -n "$u" ] && [ -e /run/systemctl_broken ] && { [ "$c" = enable ] || [ "$c" = disable ]; } && exit 1
w=$e/multi-user.target.wants
case $c in
show) [ -e /run/active-$u ] && echo active || echo inactive;;
is-active) [ $q = 1 ] && exit 0; [ -e /run/active-$u ] && { echo active; exit 0; }; echo inactive; exit 3;;
is-enabled) [ -L $w/$u ] && { echo enabled; exit 0; }; [ -e $e/$u ] && { echo disabled; exit 1; }; echo not-found; exit 4;;
enable) [ -e $e/$u ] || exit 1; mkdir -p $w; ln -sfn $e/$u $w/$u; [ $now = 0 ] || : > /run/active-$u;;
disable) rm -f $w/$u; [ $now = 0 ] || rm -f /run/active-$u;;
start) [ -e $e/$u ] || exit 1; if [ $u = p4fab-kernel-log.service ]; then grep -qx "ConditionKernelVersion=$(uname -r)" $e/$u || exit 0; exec $(sed -n 's/^ExecStart=//p' $e/$u); fi; : > /run/active-$u;; stop) rm -f /run/active-$u;;
esac; exit 0
""", 0o755); (root / "etc/systemd/system/multi-user.target.wants").mkdir()
# Kernel log: line N of run/klog is message N-1.  run/kmsg_gone lists the lines that the ring buffer
# lost, run/journal_gone those that the journal does not have (sed addresses).
W("stub/journalctl", """#!/usr/bin/python3 -I
import json, subprocess
gone = open("/run/journal_gone").read().split()
lines = subprocess.run(["sed", "-n", "=;p", "/run/klog"], capture_output=True, text=True).stdout.splitlines()
keep = set(subprocess.run(["sed", *sum((["-e", f"{g}d"] for g in gone), []), "-e", "="] + ["-n", "/run/klog"], capture_output=True, text=True).stdout.split())
for n, m in zip(lines[::2], lines[1::2]):
    if n in keep:
        # run/journal_mode: "N" prints every entry N times, "shift" gives it another time
        mode = open("/run/journal_mode").read().strip()
        for _ in range(int(mode) if mode.isdigit() else 1):
            print(json.dumps({"MESSAGE": m, "_SOURCE_MONOTONIC_TIMESTAMP": str(int(n) // 2 * 1000 + (500 if mode == "shift" else 0))}))
""", 0o755)
W("stub/make-kmsg", """#!/bin/sh
sed -n = /run/klog | sed $(sed 's/.*/-e &d/' /run/kmsg_gone) -e '' > /run/kmsg_keep
awk 'NR == FNR { keep[$1] = 1; next } FNR in keep { printf "6,%d,%d,-;%s\\n SUBSYSTEM=x\\n", FNR - 1, int(FNR / 2) * 1000, $0 }' /run/kmsg_keep /run/klog > /run/kmsg
""", 0o755)
W("run/kmsg_gone", ""); W("run/journal_gone", ""); W("run/journal_mode", "1")
W("stub/dmesg", '#!/bin/sh\ncat /run/klog\n', 0o755)
W("stub/findmnt", '#!/bin/sh\necho vfat\n', 0o755)
W("stub/nmcli", '#!/bin/sh\necho "nmcli $*" >> /run/calls\ncase "$*" in *GENERAL.NM-MANAGED*eth[01]) [ ! -e /run/nm_lost ] && cat /etc/NetworkManager/conf.d/90-p4fab-gem-unmanaged.conf /run/NetworkManager/conf.d/* 2>/dev/null | grep -q "interface-name:eth0;interface-name:eth1" && echo no || echo yes;; *GENERAL.NM-MANAGED*) [ -e /run/usb_lost ] && echo no || echo yes;; "general reload conf") [ ! -e /run/nm_broken ] || : > /run/nm_lost;; esac\n', 0o755)
W("stub/dpkg-query", '#!/bin/sh\ncase "$*" in *--search*) echo "linux-image: $(echo "$*" | sed "s/.*--search //")";; *) printf installed;; esac\n', 0o755)
W("stub/dpkg", '#!/bin/sh\ncase $1 in --verify) cat /run/dpkg_verify 2>/dev/null;; *) echo arm64;; esac\n', 0o755)
shutil.copy(fk / "usr/sbin/flash-kernel", root / "stub/flash-kernel"); (root / "stub/flash-kernel").chmod(0o755)
W("run/klog", "Booting Linux on physical CPU 0x0\n" + "filler\n" * 200 + "\n".join(f"macb {a}.ethernet eth{i}: Cadence GEM rev 0x50070106 at 0x{a}" for i, a in enumerate(("ff0b0000", "ff0c0000", "ff0d0000"))) + "\n")
