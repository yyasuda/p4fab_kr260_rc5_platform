#!/usr/bin/python3 -I
"""Compare platform-contract.env with this KR260.  Read-only; no PL address is accessed.

  check-platform.py --dir DIR --stage installed            files only (any kernel)
  check-platform.py --dir DIR --stage running --mgmt-iface IF   booted from it
  check-platform.py --dir DIR --stage active  --mgmt-iface IF   and it is the default boot

A matching contract file alone proves nothing about what is running, so 'running' reads
the build ID of the kernel, the live device tree and the state of the three GEMs.

The end of the report keeps three things apart: BOOT_CHECK (was the boot good), RUNNING_CHECK
(is the machine good now) and KERNEL_LOG (which messages were examined).  Exit status: 0 PASS,
1 FAIL, 3 UNVERIFIED: nothing wrong was found, but something could not be examined."""
import argparse, hashlib, importlib.util, os, re, struct, subprocess, sys

sys.dont_write_bytecode = True

FW, DT = "/boot/firmware", "/sys/firmware/devicetree/base"
ABI = """pl_generation csr_abi endpoint_count fabric_port_j10b fabric_port_j10a fabric_port_j10c fabric_port_j10d
fabric_port_cpu_gem2 gem0_role gem1_role gem2_role vnp4_physical_base vnp4_platform_aperture statistics_physical_base
statistics_platform_aperture gem0_control_base gem0_fifo_status_base gem0_pause_config_base gem1_control_base
gem1_fifo_status_base gem1_pause_config_base handshake_abi bootstrap_handshake run_handshake fit_configuration
hardware_abi""".split()
SYSTEMD = "/etc/systemd/system"
LINKS = (("NetworkManager.service", "p4fab-network-settings.service"), ("multi-user.target", "p4fab-port-links.service"),
         ("timers.target", "p4fab-kernel-log.timer"))
failed = unverified = 0


def ck(name, ok, note=""):
    global failed
    failed += not ok
    print(f"{'PASS' if ok else 'FAIL'} {name}{' ' + str(note) if note != '' and not ok else ''}")


def unsure(name, why):
    """why: empty when everything could be examined"""
    global unverified
    unverified += bool(why)
    print(f"{'UNVERIFIED' if why else 'PASS'} {name}{' ' + why if why else ''}")


def attempt(name, fn):
    """fn returns (ok, note); a missing file or node is a FAIL, not a crash."""
    try:
        ck(name, *fn())
    except (OSError, KeyError, ValueError, IndexError, subprocess.SubprocessError) as e:
        ck(name, False, repr(e))


def read(p, mode="r"):
    with open(p, mode) as f:
        return f.read()


def sha(p):
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""):
            h.update(b)
    return h.hexdigest()


def env(p):
    out = {}
    for line in read(p).splitlines():
        if line and not line.startswith("#"):
            k, v = line.split("=", 1)
            if k in out or not v:
                raise ValueError(f"duplicate or empty {k}")
            out[k] = v
    return out


def run(*a):
    """Output of a command; a command that fails must never look like 'nothing found'."""
    return subprocess.run(a, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=60, check=True).stdout


def same(a, b):
    return a == b, f"{a} != {b}"


def tree_sha(top):
    lines = []
    for d, _, files in os.walk(top):
        for f in files:
            if f.endswith(".ko"):
                p = os.path.join(d, f)
                lines.append((("./" + os.path.relpath(p, top)).encode(), p))
    lines.sort()
    text = b"".join(sha(p).encode() + b"  " + n + b"\n" for n, p in lines)
    return len(lines), hashlib.sha256(text).hexdigest()


def loaded_modules(tree):
    """Each loaded module must be the file in the tree (compared by build ID)."""
    files, bad = {}, []
    for d, _, fs in os.walk(tree):
        files.update((f[:-3].replace("-", "_"), os.path.join(d, f)) for f in fs if f.endswith(".ko"))
    for m in sorted(os.listdir("/sys/module")):
        if os.path.exists(f"/sys/module/{m}/initstate"):
            try:
                if read(f"/sys/module/{m}/notes/.note.gnu.build-id", "rb") not in read(files[m], "rb"):
                    bad.append(m)
            except (OSError, KeyError):
                bad.append(m)
    return not bad, "not from this platform: " + " ".join(bad)


def log_module(folder):
    spec = importlib.util.spec_from_file_location("kernel_log", f"{folder}/kernel-overlay/etc/p4fab-platform/kernel-log.py")
    kl = importlib.util.module_from_spec(spec); spec.loader.exec_module(kl)
    return kl


def kernel_log(folder):
    """Results of kernel-log.py's record, continued up to now.  Nothing is written."""
    kl = log_module(folder)
    k, log = kl.kernel(), kl.ring()
    r, why = kl.load(k)
    try:
        r = r or kl.fresh(k); kl.advance(r, log)
    except ValueError as e:
        r, why = kl.fresh(k), str(e); kl.advance(r, log)
    return r, why


def main():
    a = argparse.ArgumentParser(); a.add_argument("--dir", required=True)
    a.add_argument("--stage", choices=("installed", "running", "active"), required=True)
    a.add_argument("--mgmt-iface"); a = a.parse_args()
    if a.stage != "installed" and not a.mgmt_iface:
        sys.exit("--mgmt-iface is required")
    try:
        c = env(f"{a.dir}/platform-contract.env"); d = env(f"{a.dir}/hardware-abi.env")
    except (OSError, ValueError) as e:
        sys.exit(f"CHECK_PLATFORM_FAIL cannot read the contract: {e}")
    rel = c.get("kernel_release", "?")
    ck("contract_version", c.get("contract_version") == "1")
    attempt("descriptor_sha256", lambda: same(sha(f"{a.dir}/hardware-abi.env"), c["hardware_abi_descriptor_sha256"]))
    attempt("abi_26_items", lambda: (len(ABI) == 26 and all(c[k] == d[k] for k in ABI), [k for k in ABI if c.get(k) != d.get(k)]))
    attempt("fit_file", lambda: same(sha(f"{FW}/{c['fit_name']}"), c["fit_sha256"]))
    attempt("boot_script_file", lambda: same(sha(f"{FW}/{c['boot_script_name']}"), c["boot_script_sha256"]))
    attempt("modules", lambda: same(tree_sha(f"/usr/lib/modules/{rel}"), (int(c["module_count"]), c["module_tree_sha256"])))

    def settings():
        top, bad = f"{a.dir}/kernel-overlay", []
        files = [os.path.relpath(os.path.join(p, f), top) for p, _, fs in os.walk(top) for f in fs]
        for f in files:
            if not os.path.isfile(f"/{f}") or sha(f"{top}/{f}") != sha(f"/{f}"):
                bad.append(f)
        for w, u in LINKS:
            if not os.path.samefile(f"{SYSTEMD}/{w}.wants/{u}", f"{SYSTEMD}/{u}"):
                bad.append(f"{w}.wants/{u}")
        return len(files) == 11 and not bad, bad or files
    attempt("kernel_settings", settings)

    boot_state = now_state = log_state = None
    if a.stage != "installed":
        mark = (failed, unverified)
        def state():        # of the checks since the last call
            nonlocal mark
            old, mark = mark, (failed, unverified)
            return "FAIL" if failed > old[0] else "UNVERIFIED" if unverified > old[1] else "PASS"
        files_state = state()
        print("-- the boot")
        r = None
        try:
            r, why = kernel_log(a.dir)
        except (OSError, KeyError, ValueError, TypeError, AttributeError, SyntaxError, subprocess.SubprocessError) as e:
            ck("kernel_log_readable", False, repr(e))
        if r:
            boot = r["boot"] if not why else r      # without a record, look at all there is, but do not vouch for it
            unsure("boot_record", why and f"{why}; run: sudo systemctl start p4fab-kernel-log.service")
            unsure("boot_log_complete", f"{boot['lost']} messages could not be examined" if boot["lost"] else "")
            ck("boot_log_errors", not boot["problems"], boot["problems"][:1])
            for unit in ("ff0b0000", "ff0c0000", "ff0d0000"):
                if unit in r["gems"] or not (boot["lost"] or r["lost"]):
                    ck(f"gem_id_{unit}", unit in r["gems"], "not probed as GEM")
                else:
                    unsure(f"gem_id_{unit}", "its probe message could not be examined")
        boot_state = state()
        print("-- now")
        attempt("running_release", lambda: same(read("/proc/sys/kernel/osrelease").strip(), rel))
        attempt("running_build", lambda: (lambda v: (v.startswith(f"#{c['kernel_build']} "), v))(read("/proc/sys/kernel/version")))
        attempt("running_build_id", lambda: same(log_module(a.dir).build_id(), c["kernel_build_id"]))
        attempt("loaded_modules", lambda: loaded_modules(f"/usr/lib/modules/{rel}"))
        attempt("taint", lambda: same(read("/proc/sys/kernel/tainted").strip(), "0"))
        text = lambda p: read(f"{DT}/{p}", "rb")
        s = lambda v: v.encode() + b"\0"
        u32 = lambda v: struct.pack(">I", int(v, 0))
        attempt("dt_hardware_abi", lambda: same(text("p4fab,hardware-abi"), s(c["hardware_abi"])))
        attempt("dt_pl_generation", lambda: same(text("p4fab,pl-generation"), u32(c["pl_generation"])))
        nodes = {}
        for p, dirs, _ in os.walk(DT):
            for n in dirs:
                nodes.setdefault(n.split("@")[0] if n.startswith("p4fab-") else n, []).append(os.path.join(p, n))
        for label, key, size in (("vnp4", "vnp4_physical_base", c.get("vnp4_platform_aperture", "0")),
                                 ("statistics", "statistics_physical_base", c.get("statistics_platform_aperture", "0")),
                                 *((f"{g}-{n}", f"{g}_{k}_base", "0x1000") for g in ("gem0", "gem1")
                                   for n, k in (("control", "control"), ("fifo-status", "fifo_status"), ("pause-config", "pause_config")))):
            attempt(f"dt_{label}", lambda: (len(nodes["p4fab-" + label]) == 1 and read(nodes["p4fab-" + label][0] + "/reg", "rb")
                                            == struct.pack(">4I", 0, int(c[key], 0), 0, int(size, 0)), "node or reg"))
        for unit in ("ff0b0000", "ff0c0000"):
            n = lambda: nodes[f"ethernet@{unit}"][0]
            attempt(f"dt_role_{unit}", lambda: same(read(n() + "/xlnx,external-fifo-role", "rb"), s("datapath")))
            attempt(f"dt_generation_{unit}", lambda: same(read(n() + "/xlnx,external-fifo-pause-generation", "rb"), u32(c["pl_generation"])))
            attempt(f"gem_state_{unit}", lambda: (lambda v: (v in ("bootstrap", "run"), v))(
                read(f"/sys/bus/platform/devices/{unit}.ethernet/external_fifo_reload").strip()))
        attempt("dt_role_ff0d0000", lambda: (not any("external-fifo" in x for x in os.listdir(nodes["ethernet@ff0d0000"][0])), "unexpected property"))
        for i, unit in enumerate(("ff0b0000", "ff0c0000", "ff0d0000")):
            attempt(f"name_eth{i}", lambda: same(os.listdir(f"/sys/bus/platform/devices/{unit}.ethernet/net"), [f"eth{i}"]))
        managed = lambda i: run("nmcli", "-g", "GENERAL.NM-MANAGED", "device", "show", i).strip()
        for i in ("eth0", "eth1"):
            attempt(f"nm_ignores_{i}", lambda: same(managed(i), "no"))
            attempt(f"link_up_{i}", lambda: (int(read(f"/sys/class/net/{i}/flags"), 0) & 1 == 1, "administratively down"))
        attempt("mgmt_managed", lambda: same(managed(a.mgmt_iface), "yes"))
        attempt("dfx_mgr_not_running", lambda: same(run("systemctl", "show", "-p", "ActiveState", "--value", "dfx-mgr.service").strip(), "inactive"))
        attempt("gem2_netdev", lambda: (len(os.listdir("/sys/bus/platform/devices/ff0d0000.ethernet/net")) == 1, "no single net device"))
        for i, unit in enumerate(("ff0b0000", "ff0c0000", "ff0d0000")):
            attempt(f"gem{i}_driver", lambda: same(os.path.basename(os.path.realpath(f"/sys/bus/platform/devices/{unit}.ethernet/driver")), "macb"))
        attempt("kernel_log_timer", lambda: same(run("systemctl", "show", "-p", "ActiveState", "--value", "p4fab-kernel-log.timer").strip(), "active"))
        attempt("mgmt_link", lambda: ("/usb" in os.path.realpath(f"/sys/class/net/{a.mgmt_iface}/device")
                                      and read(f"/sys/class/net/{a.mgmt_iface}/carrier").strip() == "1", a.mgmt_iface))
        attempt("failed_units", lambda: (lambda o: (not o.strip(), o))(run("systemctl", "--failed", "--no-legend", "--plain")))

    if a.stage == "active":
        attempt("default_boot_script", lambda: same(sha(f"{FW}/boot.scr.uimg"), c["boot_script_sha256"]))
        attempt("flash_kernel_redirect", lambda: (read("/etc/flash-kernel/db").count("Boot-Script-Path: /boot/firmware/boot-ubuntu.scr.uimg") == 1, "db"))
        attempt("ubuntu_script", lambda: (b"flash-kernel: bootscr.zynqmp.kria" in read(f"{FW}/boot-ubuntu.scr.uimg", "rb"), "not the Ubuntu script"))
        attempt("current_link", lambda: same(os.path.realpath("/usr/lib/p4fab-platform/current"), os.path.realpath(a.dir)))
    if a.stage != "installed":
        now_state = state()
        if r and not why:
            print("-- the kernel log since the boot record")
            ck("log_since_boot_errors", not r["problems"], r["problems"][:1])
            unsure("log_since_boot_complete", f"{r['lost']} messages could not be examined" if r["lost"] else "")
            log_state = state()
        print(f"BOOT_CHECK {boot_state}")
        print(f"RUNNING_CHECK {'FAIL' if 'FAIL' in (files_state, now_state) else now_state}")
        if r and not why:
            b = r["boot"]
            since = f"{b['seq'] + 1}-{r['seq']}" if r["seq"] > b["seq"] else "none"
            print(f"KERNEL_LOG {log_state} boot=0-{b['seq']} since={since} not_examined={b['lost'] + r['lost']}")
        else:
            print("KERNEL_LOG UNVERIFIED no usable record of this boot")
    word = f"FAIL failed={failed}" if failed else f"UNVERIFIED unverified={unverified}" if unverified else "PASS"
    print(f"CHECK_PLATFORM_{word} stage={a.stage} id={c.get('platform_id')}")
    sys.exit(1 if failed else 3 if unverified else 0)


main()
