#!/usr/bin/env bash
# Exercise the KR260-side scripts, unmodified, on an imitation root (see sandbox.sh), with
# the real flash-kernel package and the real files of Ubuntu's Kria image.
# usage: test-target.sh RELEASE_DIR FLASH_KERNEL_PACKAGE_ROOT UBUNTU_FILES WORK_DIR
set -uo pipefail
[[ ${PART:-list} != list ]] || { sed -n 's/^parts="\(.*\)"$/\1/p' "$0"; exit 0; }
export LC_ALL=C; t=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); rel=$(realpath "$1"); fk=$(realpath "$2"); ub=$(realpath "$3"); w=$(realpath -m "$4")
[[ ! -e $w ]] || { echo "WORK_DIR exists" >&2; exit 2; }; mkdir -p "$w"
export SANDBOX_SRC=$t/.. ; bad=0; n=0; id=$(sed -n 's/^platform_id=//p' "$rel/platform-contract.env"); P=/usr/lib/p4fab-platform/$id
build_id=$(sed -n 's/^kernel_build_id=//p' "$rel/platform-contract.env"); sname=$(sed -n 's/^boot_script_name=//p' "$rel/platform-contract.env")
kr=$(sed -n 's/^kernel_release=//p' "$rel/platform-contract.env"); count=$(sed -n 's/^module_count=//p' "$rel/platform-contract.env"); okr=6.8.0-1035-xilinx-06a1k2      # ours; RC4 to RC5.1
new() { R=$w/$1; "$t/make-fake-kr260.py" "$R" "$fk" "$ub" "$rel/p4fab-kr260.dtb"; boot ubuntu; kernel_update; x flash-kernel || { echo "FAIL setup"; bad=$((bad+1)); }; rm -f "$R"/boot/firmware/*.bak; echo "== $1: $2"; }
boot() { # ubuntu|p4fab|rc51 [BUILD_ID]
  rm -f "$R/sys/firmware/devicetree/base"
  if [[ $1 != ubuntu ]]; then ln -s ../p4fab "$R/sys/firmware/devicetree/base"; if [[ $1 == p4fab ]]; then echo "$kr"; else echo "$okr"; fi > "$R/run/osrelease"; echo "#40 SMP PREEMPT_DYNAMIC test" > "$R/run/version"
  else ln -s ../ubuntu "$R/sys/firmware/devicetree/base"; echo 6.8.0-1036-xilinx > "$R/run/osrelease"; echo "#37 SMP test" > "$R/run/version"; fi
  echo 0 > "$R/run/tainted"; start_units
  : > "$R/run/kmsg_gone"; : > "$R/run/journal_gone"; echo 1 > "$R/run/journal_mode"; rm -rf "$R/run/p4fab-platform" "$R"/sys/module/*
  [[ $1 != p4fab ]] || python3 -I "$t/load-modules.py" "$R" "$R/usr/lib/modules/$kr"
  python3 -c 'import struct,sys; sys.stdout.buffer.write(struct.pack("<3I",4,20,3)+b"GNU\0"+bytes.fromhex(sys.argv[1]))' "${2:-$([[ $1 == p4fab ]] && echo "$build_id" || printf '0%.0s' {1..40})}" > "$R/sys/kernel/notes"
  if [[ -e $R/run/active-p4fab-kernel-log.timer ]]; then x systemctl start p4fab-kernel-log.service; fi; }
start_units() { # what systemd does at boot with the units these scripts install, read from the unit files
  local l f c v p; rm -rf "$R/run/NetworkManager" "$R"/run/active-* "$R/run/nm_lost"; cat /proc/sys/kernel/random/uuid > "$R/run/boot_id"
  for v in ff0b0000 ff0c0000; do echo 0x1002 > "$(echo "$R"/sys/devices/platform/axi/$v.ethernet/net/*)/flags"; done
  for l in "$R"/etc/systemd/system/{NetworkManager.service.wants/*.service,multi-user.target.wants/*.service,timers.target.wants/*.timer}; do
    f=$R/etc/systemd/system/${l##*/}; [[ -L $l && -f $f ]] || continue
    c=$(sed -n 's/^ConditionKernelVersion=//p' "$f"); if [[ $c == '!'* ]]; then [[ $(<"$R/run/osrelease") != "${c#!}" ]] || continue; elif [[ -n $c ]]; then [[ $(<"$R/run/osrelease") == "$c" ]] || continue; fi
    for p in $(sed -n 's/^ConditionPathExists=//p; s/^ExecStartPre=.*udevadm wait --timeout=[0-9]* //p' "$f"); do [[ -L $R$p ]] || continue 2; done
    : > "$R/run/active-${l##*/}"
    while read -r p; do set -- $p; case $1 in
      */install) install -D -m "$4" "$R$5" "$R$6";;
      */ip) [[ ${!#} != up ]] || echo 0x1003 > "$R/sys$(readlink "$R/sys/class/net/$5" | sed 's/^.sys//')/flags";; esac; done < <(sed -n 's/^ExecStart=//p' "$f")
  done; }
x() { SANDBOX_REL=${RELDIR:-$rel} "$t/sandbox.sh" "$R" bash -c 'for f in osrelease version tainted; do mount --bind /run/$f /proc/sys/kernel/$f; done; mount --bind /run/boot_id /proc/sys/kernel/random/boot_id; /stub/make-kmsg; mount --bind /run/kmsg /dev/kmsg; "$@"; exit $?' x "$@" > "$w/out" 2>&1; local rc=$?; { echo "--- $* rc=$rc"; cat "$w/out"; } >> "$w/full.log"; return $rc; }
ok() { local d=$1; shift; x "$@"; res "$d" $(( $? == 0 )); }
no() { local d=$1 msg=$2; shift 2; x "$@"; res "$d" $(( $? != 0 )) && { grep -qF -- "$msg" "$w/out" || { echo "FAIL   wrong reason, expected: $msg"; bad=$((bad+1)); }; }; }
res() { n=$((n+1)); if (( $2 )); then echo "PASS $1 | $(tail -1 "$w/out" | cut -c1-110)"; else bad=$((bad+1)); echo "FAIL $1"; tail -4 "$w/out" | sed 's/^/     /'; fi; }
is() { n=$((n+1)); if [[ $2 == "$3" ]]; then echo "PASS $1"; else bad=$((bad+1)); echo "FAIL $1: $2 != $3"; fi; }
s() { sha256sum "$R$1" 2>/dev/null | awk '{print $1}'; }
stub() { printf '#!/bin/sh\n%s\n' "$2" > "$R/stub/$1"; chmod +x "$R/stub/$1"; }
tsum() { (cd "$1" && { find . -type f -print0 | sort -z | xargs -0 sha256sum; find . -printf '%y %m %p %l\n' | sort; } | sha256sum); }
snap() { (cd "$R" && find boot etc usr/lib/modules usr/lib/p4fab-platform var/lib \( -type f -o -type l \) -printf '%p %l ' \( -type l -printf '\n' -o -exec sha256sum {} \; \) 2>/dev/null | grep -v 'modules\.\|ld.so.cache' | sort | sha256sum); }
kernel_update() { for f in vmlinuz initrd.img; do head -c $((3000000 + RANDOM)) /dev/urandom > "$R/boot/$f-6.8.0-1036-xilinx"; done; }
scr=/boot/firmware/boot.scr.uimg; uscr=/boot/firmware/boot-ubuntu.scr.uimg; fit=/boot/firmware/image.fit; pscr=$(sha256sum "$rel/$sname" | awk '{print $1}')

part1() {
new A "a KR260 that never had P4Fab"
std=$(s $scr); f0=$(s $fit)
ok "A1 target check" /rel/target/check-target.sh /rel usb0
ok "A2 install" /rel/target/install-platform.sh /rel usb0
is "A3 default boot script unchanged" "$(s $scr)" "$std"; is "A4 Ubuntu FIT unchanged" "$(s $fit)" "$f0"
no "A5 activation refused while Ubuntu is running" "not running correctly" $P/activate-platform.sh usb0
boot p4fab $(printf '1%.0s' {1..40}); no "A6 refused: another build of the same kernel is running" "not running correctly" $P/activate-platform.sh usb0; is "A6b only the build ID differs" "$(grep -c ^FAIL "$w/out") $(grep -c '^FAIL running_build_id' "$w/out")" "1 1"
boot p4fab; ok "A7 running check" $P/check-platform.py --dir $P --stage running --mgmt-iface usb0
is "A8 default still Ubuntu" "$(s $scr)" "$std"
ok "A9 activate" $P/activate-platform.sh usb0
is "A10 default is P4Fab" "$(s $scr)" "$pscr"; is "A11 Ubuntu script kept" "$(s $uscr)" "$std"
kernel_update; ok "A12 real flash-kernel after a kernel update" flash-kernel
is "A13 P4Fab script survives" "$(s $scr)" "$pscr"; is "A14 Ubuntu FIT was updated" "$([[ $(s $fit) != "$f0" ]] && echo yes)" yes; f1=$(s $fit)
kernel_update; ok "A15 real flash-kernel, second time" flash-kernel; is "A16 P4Fab script survives" "$(s $scr)" "$pscr"; is "A17 FIT updated again" "$([[ $(s $fit) != "$f1" ]] && echo yes)" yes
ok "A18 active check" $P/check-platform.py --dir $P --stage active --mgmt-iface usb0
u=$(s $uscr); ok "A19 roll back to Ubuntu" $P/rollback-platform.sh ubuntu usb0
is "A20 default is the current Ubuntu script" "$(s $scr)" "$u"; is "A21 flash-kernel db as delivered" "$(s /etc/flash-kernel/db)" "$(sha256sum "$ub/etc/flash-kernel/db" | awk '{print $1}')"
is "A22 NetworkManager setting removed" "$(find "$R/etc/NetworkManager/conf.d" "$R/etc/systemd/system" \( -name '90-p4fab-gem*' -o -name 'p4fab-gem*' \) -printf x)" ""
is "A22b no Ubuntu script copy is left" "$(ls "$R/boot/firmware" | grep -c "boot-ubuntu")" 0
ok "A23 flash-kernel is back to normal" flash-kernel; is "A24 it writes boot.scr.uimg" "$(grep -ac 'flash-kernel: bootscr.zynqmp.kria' "$R$scr")" 1
ok "A25 activate again" $P/activate-platform.sh usb0; is "A26 default is P4Fab" "$(s $scr)" "$pscr"
no "A26b uninstall refused while it is the default" "default boot" $P/uninstall-platform.sh
no "A27 second install refused" "already installed" /rel/target/install-platform.sh /rel usb0
}
old_p4fab() { new "$1" "$2"
old=$R/usr/lib/modules/$okr; mkdir -p "$old/kernel"; echo old > "$old/kernel/old.ko"; echo "old index" > "$old/modules.dep"; ln -s /nowhere "$old/build"; sum0=$(tsum "$old")
echo 'fatload usb 0 ${img_addr} p4fab-kr260-rc5.fit' > "$w/old.cmd"; mkimage -C none -A arm64 -T script -n old -d "$w/old.cmd" "$R$scr" >/dev/null; o=$(s $scr); }
part2() { old_p4fab B "a KR260 with an RC5.1-style P4Fab as the default"
is "B0 the old script is a P4Fab one" "$(grep -ac p4fab-kr260-rc5.fit "$R$scr")" 1; boot rc51 $(printf '2%.0s' {1..40}); kernel_update; mine=$R/usr/lib/modules/$kr
ok "B1 install while the old P4Fab runs" /rel/target/install-platform.sh /rel usb0; is "B2 old modules untouched, both are there" "$(tsum "$old") $([[ -d $mine ]] && echo both)" "$sum0 both"; is "B3 nothing was renamed or kept aside" "$(ls -A "$R/usr/lib/modules" | wc -l)" 3
no "B3b no activation under the old kernel" "FAIL running_release" $P/activate-platform.sh usb0; is "B3c default still the old one" "$(s $scr)" "$o"
boot p4fab; no "B4b activation needs a bootable Ubuntu" "prepare-ubuntu-boot.sh" $P/activate-platform.sh usb0; ok "B4c make the standard Ubuntu files" $P/prepare-ubuntu-boot.sh; is "B4d default still the old one" "$(s $scr)" "$o"
f0=$(s $fit); ok "B5 activate" $P/activate-platform.sh usb0; is "B5b activation does not touch image.fit" "$(s $fit)" "$f0"
is "B6 default is P4Fab" "$(s $scr)" "$pscr"; is "B7 Ubuntu script exists" "$(grep -ac 'flash-kernel: bootscr.zynqmp.kria' "$R$uscr")" 1
ok "B8 roll back to previous, while this platform runs" $P/rollback-platform.sh previous usb0; is "B9 old script" "$(s $scr)" "$o"; is "B10 old modules" "$(tsum "$old")" "$sum0"
no "B11 uninstall refused while it is running" "is running" $P/uninstall-platform.sh; is "B11b its modules are still there" "$(find "$mine" -name '*.ko' | wc -l)" "$count"
boot p4fab $(printf '1%.0s' {1..40}); no "B11c uninstall refused under another build with that name" "is running and uses these modules" $P/uninstall-platform.sh; is "B11d the modules are still there" "$(find "$mine" -name '*.ko' | wc -l)" "$count"
boot p4fab; ok "B11e activate again after rollback previous" $P/activate-platform.sh usb0; ok "B11f and back" $P/rollback-platform.sh previous usb0
boot rc51 $(printf '2%.0s' {1..40}); ok "B12 uninstall from the old P4Fab" $P/uninstall-platform.sh; is "B13 old modules stay" "$(tsum "$old")" "$sum0"; is "B14 nothing of the platform is left" "$(find "$R" -path "$R/run" -prune -o \( -name "*$id*" -o -name "$kr*" \) -print 2>/dev/null | grep -v '^'"$R"'/\(rel\|src\)')" ""
}
part2b() { old_p4fab B2 "the same, installation failures"; boot ubuntu; mine=$R/usr/lib/modules/$kr
before=$(snap); ok "B15 install" /rel/target/install-platform.sh /rel usb0; ok "B16 uninstall without activation" $P/uninstall-platform.sh
is "B17 everything as before the installation" "$(snap)" "$before"
i=(/rel/target/install-platform.sh /rel usb0)
stub sync 'f=/boot/firmware/'"$sname"'; [ $# = 0 ] && [ -e $f ] && printf x >> $f; exit 0'; no "B18 final check fails" "UNDO_PASS" "${i[@]}"; rm "$R/stub/sync"; is "B19 everything restored" "$(snap)" "$before"
stub sync '[ $# = 0 ] && [ -d '"$P"' ] && { mv '"$P"'/check-platform.py /run/; rm -f '"$P"'/check-platform.py; }; exit 0'; no "B20 final check cannot run" "UNDO_PASS" "${i[@]}"; rm "$R/stub/sync"; is "B21 everything restored" "$(snap)" "$before"
stub depmod '[ "$1" = -e ] && exit 0; kill -TERM $PPID; sleep 1'; no "B22 interrupted after the modules are in place" "UNDO_PASS" "${i[@]}"; rm "$R/stub/depmod"; is "B23 everything restored" "$(snap)" "$before"
stub depmod 'exit 1'; no "B24 depmod fails without a message" "UNDO_PASS" "${i[@]}"; rm "$R/stub/depmod"; is "B25 everything restored" "$(snap)" "$before"
no "B26 the option of earlier versions is gone" "usage:" "${i[@]}" --replace-modules
# the same kernel name with other modules, and with the same modules
mkdir -p "$mine/kernel"; echo other > "$mine/kernel/x.ko"; b2=$(snap); no "B27 modules of another build with our kernel name" "uninstall that platform first" "${i[@]}"; is "B28 nothing changed" "$(snap)" "$b2"; rm -r "$mine"
x "${i[@]}"; q=${P%/*}/other; so=$R/var/lib/p4fab-platform; cp -r "$R$P" "$R$q"; cp -r "$so/$id" "$so/other"; rm -r "$R$P" "$so/$id"; mv "$R/boot/firmware/$sname" "$R/boot/firmware/other.scr.uimg"; mv "$R/boot/firmware/${sname%.scr.uimg}.fit" "$R/boot/firmware/other.fit"
sed -i 's/^platform_id=.*/platform_id=other/; s/^fit_name=.*/fit_name=other.fit/; s/^boot_script_name=.*/boot_script_name=other.scr.uimg/' "$so/other/state.env" "$R$q/platform-contract.env"
printf x >> "$mine/kernel/drivers/md/raid1.ko"; no "B29 another platform with our kernel name and other modules" "uninstall that platform first: other" "${i[@]}"; truncate -s -1 "$mine/kernel/drivers/md/raid1.ko"
ok "B30 install beside a platform with the same modules" "${i[@]}"; is "B31 they are shared" "$(sed -n 's/^modules=//p' "$so/$id/state.env")" same
ok "B32 uninstall the one that installed them" $q/uninstall-platform.sh; is "B33 the modules stay, and now belong to the other" "$(find "$mine" -name '*.ko' | wc -l) $(sed -n 's/^modules=//p' "$so/$id/state.env")" "$count new"; ok "B34 which is still complete" $P/check-platform.py --dir $P --stage installed
ok "B35 uninstall it as well" $P/uninstall-platform.sh; is "B36 everything as before" "$(snap)" "$before"
for v in $okr 6.8.0-1036-xilinx ../../etc; do rm -rf "$w/bad"; cp -r "$rel" "$w/bad"; sed -i "s#^kernel_release=.*#kernel_release=$v#" "$w/bad/platform-contract.env"; (cd "$w/bad" && find . -type f ! -name SHA256SUMS -printf '%P\n' | xargs sha256sum > SHA256SUMS); RELDIR=$w/bad; no "B37 a contract that names $v" "not a kernel name of this platform" "${i[@]}"; unset RELDIR; done; is "B38 nothing changed" "$(snap)" "$before"
}
part2c() {
new F "without the redirect (what F3 prevents)"; ok "F1 install" /rel/target/install-platform.sh /rel usb0
cp "$R/boot/firmware/$sname" "$R$scr"; kernel_update; ok "F2 flash-kernel runs" flash-kernel; is "F3 the P4Fab script is overwritten" "$([[ $(s $scr) != "$pscr" ]] && echo overwritten)" overwritten
}
part6() {
new K "settings that only matter under the P4Fab kernel"; before=$(snap); f=/etc/systemd/system/dfx-mgr.service.d/90-p4fab-kernel.conf; l=/etc/systemd/system/NetworkManager.service.wants/p4fab-network-settings.service
mkdir -p "$R/etc/systemd/system/dfx-mgr.service.d"; echo other > "$R$f"; b2=$(snap); no "K1 a different file is not overwritten" "exists with other contents" /rel/target/install-platform.sh /rel usb0; is "K2 nothing changed" "$(snap)" "$b2"; rm -r "$R/etc/systemd/system/dfx-mgr.service.d"
ok "K3 install" /rel/target/install-platform.sh /rel usb0; is "K4 files and link are there" "$(cd "$R" && find etc -path '*p4fab*' -type f | wc -l) $([[ -e $R$l ]] && echo link)" "11 link"
is "K5 every setting has the kernel condition" "$(grep -lE '^(KernelVersion=|ConditionKernelVersion=!?)'"$kr"'$' "$R"/etc/systemd/network/*p4fab* "$R$f" "$R"/etc/systemd/system/p4fab-*.{service,timer} | wc -l)" 8
boot p4fab; rc=($P/check-platform.py --dir $P --stage running --mgmt-iface usb0); ok "K6 running check" "${rc[@]}"
: > "$R/run/active-dfx-mgr.service"; no "K7 dfx-mgr is running" "FAIL dfx_mgr_not_running" "${rc[@]}"; rm "$R/run/active-dfx-mgr.service"
d=$R/sys/devices/platform/axi/ff0b0000.ethernet/net; mv "$d/eth0" "$d/end0"; no "K8 GEM0 is named end0" "FAIL name_eth0" "${rc[@]}"; mv "$d/end0" "$d/eth0"
rm "$R$l"; no "K9 service link is missing" "FAIL kernel_settings" "${rc[@]}"; ln -s ../p4fab-network-settings.service "$R$l"; mv "$R$f" "$w/f"; no "K10 a setting is missing" "FAIL kernel_settings" "${rc[@]}"; mv "$w/f" "$R$f"
boot ubuntu; mkdir -p "$R/var/lib/p4fab-platform/other"; : > "$R/var/lib/p4fab-platform/other/state.env"; ok "K11 uninstall while another platform is installed" $P/uninstall-platform.sh; is "K12 the shared settings stay" "$([[ -e $R$f && -e $R$l ]] && echo stay)" stay; rm -r "$R/var/lib/p4fab-platform/other"
ok "K13 install over the same settings" /rel/target/install-platform.sh /rel usb0; ok "K14 uninstall" $P/uninstall-platform.sh; is "K15 everything as before the installation" "$(snap)" "$before"; is "K16 no empty directories left" "$(cd "$R" && find etc -type d -empty \( -path '*dfx*' -o -path '*wants*' -o -path '*p4fab*' \) | grep -v multi-user | wc -l)" 0
stub sync '[ $# = 0 ] && [ -d '"$P"' ] && printf x >> /boot/firmware/'"$sname"'; exit 0'; no "K17 installation fails after the settings" "UNDO_PASS" /rel/target/install-platform.sh /rel usb0; rm "$R/stub/sync"; is "K18 everything restored" "$(snap)" "$before"
}
part3() {
new C "refusals and undo"; std=$(s $scr)
before=$(snap); c=(/rel/target/install-platform.sh /rel)
no "C1 missing management interface" "management interface" "${c[@]}" usb9; no "C2 a GEM as management interface" "not a USB device" "${c[@]}" eth0
echo 0 > "$R/sys/devices/platform/axi/xhci/usb1/1-1/1-1:1.0/net/usb0/carrier"; no "C3 no link" "no link" "${c[@]}" usb0; echo 1 > "$R/sys/devices/platform/axi/xhci/usb1/1-1/1-1:1.0/net/usb0/carrier"
sed -i 's/24.04/26.04/' "$R/etc/os-release"; no "C4 other Ubuntu version" "24.04 is required" "${c[@]}" usb0; sed -i 's/26.04/24.04/' "$R/etc/os-release"
printf 'xlnx,zynqmp-sk-kv260\0xlnx,zynqmp\0' > "$R/sys/firmware/ubuntu/compatible"; no "C5 another board" "not a KR260" "${c[@]}" usb0; printf 'xlnx,zynqmp-sk-kr260\0xlnx,zynqmp\0' > "$R/sys/firmware/ubuntu/compatible"
printf '#!/bin/sh\necho Avail; echo 50000000\n' > "$R/stub/df"; chmod +x "$R/stub/df"; no "C6 boot partition too full" "needed" "${c[@]}" usb0; rm "$R/stub/df"
cp -r "$rel" "$w/damaged"; printf x >> "$w/damaged/initramfs.bin"; RELDIR=$w/damaged; no "C7 damaged release" "damaged" "${c[@]}" usb0; unset RELDIR; rm -r "$w/damaged"
printf '#!/bin/sh\n[ "$1" = -e ] && exit 0\nexit 1\n' > "$R/stub/depmod"; chmod +x "$R/stub/depmod"; no "C8 failure in the middle of the installation" "undoing" "${c[@]}" usb0; rm "$R/stub/depmod"
is "C9 nothing changed after C1-C8" "$(snap)" "$before"
ok "C10 install" "${c[@]}" usb0; boot p4fab; before=$(snap)
cp "$R/stub/systemctl" "$w/sc"; sed '2i case "$*" in *--failed*) [ -e /run/second ] \&\& exit 1; : > /run/second;; esac' "$w/sc" > "$R/stub/systemctl"; no "C11 failure in the middle of the activation" "undoing" $P/activate-platform.sh usb0; cp "$w/sc" "$R/stub/systemctl"; rm -f "$R/run/second"
rm -rf "$R/var/lib/p4fab-platform/$id"/failed-activation.*; is "C12 everything restored" "$(snap)" "$before"
sed -i 's/ff0d0000.ethernet eth2: Cadence GEM/ff0d0000.ethernet eth2: Cadence MACB/' "$R/run/klog"; rm -r "$R/run/p4fab-platform"; no "C13 GEM2 probed as MACB" "FAIL gem_id_ff0d0000" $P/activate-platform.sh usb0; sed -i 's/MACB rev/GEM rev/' "$R/run/klog"; rm -r "$R/run/p4fab-platform"; x systemctl start p4fab-kernel-log.service
printf '\0\0\0\1' > "$R/sys/firmware/p4fab/p4fab,pl-generation"; no "C14 device tree with another generation" "FAIL dt_pl_generation" $P/activate-platform.sh usb0; printf '\x08\x5e\0\1' > "$R/sys/firmware/p4fab/p4fab,pl-generation"
rc=($P/check-platform.py --dir $P --stage running --mgmt-iface usb0); cp "$R/stub/systemctl" "$w/sc"
ok "C14a running check" "${rc[@]}"
stub systemctl 'exit 1'; no "C14g systemctl fails" "FAIL failed_units" "${rc[@]}"; stub systemctl 'echo "x.service loaded failed failed"'; no "C14h failed unit" "FAIL failed_units" "${rc[@]}"; cp "$w/sc" "$R/stub/systemctl"
echo 4096 > "$R/run/tainted"; no "C15 tainted kernel" "FAIL taint" $P/activate-platform.sh usb0; echo 0 > "$R/run/tainted"
printf x >> "$R/usr/lib/modules/$kr/kernel/drivers/md/raid1.ko"; no "C16 changed module" "FAIL modules" $P/activate-platform.sh usb0
printf x >> "$R/boot/firmware/$sname"; no "C17 changed boot script" "FAIL boot_script_file" $P/activate-platform.sh usb0
is "C18 default boot untouched" "$(s $scr)" "$std"
boot ubuntu; ok "C19 uninstall on a KR260 without earlier modules" $P/uninstall-platform.sh; is "C20 no modules left" "$(ls "$R/usr/lib/modules")" "6.8.0-1036-xilinx"
}
rc51() { # a KR260 with RC5.1 as the default: own FIT, script, modules, NetworkManager setting and enabled link service
new "$1" "$2"; u=p4fab-gem-management-links.service; un=/etc/systemd/system/$u; nmf=/etc/NetworkManager/conf.d/90-p4fab-gem-unmanaged.conf
old=$R/usr/lib/modules/$okr; mkdir -p "$old/kernel"; echo old > "$old/kernel/old.ko"; echo rc51 > "$R/boot/firmware/p4fab-kr260-rc5.fit"
echo 'load ${devtype} ${devnum}:${distro_bootpart} 0x10000000 p4fab-kr260-rc5.fit;' > "$w/old.cmd"; mkimage -C none -A arm64 -T script -n old -d "$w/old.cmd" "$R$scr" >/dev/null; o=$(s $scr)
cp "$t/rc51-settings/${nmf##*/}" "$R$nmf"; cp "$t/rc51-settings/$u" "$R$un"; ns=$(s $nmf); ln -s "$un" "$R/etc/systemd/system/multi-user.target.wants/$u"; boot ubuntu
# image.fit as on such a machine: the standard kernel, but another device tree
printf '/dts-v1/; / { images { k { data = /incbin/("%s"); }; r { data = /incbin/("%s"); }; f { data = /incbin/("%s"); }; }; };' "$R/boot/vmlinuz-6.8.0-1036-xilinx" "$R/boot/initrd.img-6.8.0-1036-xilinx" "$rel/p4fab-kr260.dtb" | dtc -q -I dts -O dtb -o "$R$fit" -; f0=$(s $fit)
p=(/rel/target/prepare-ubuntu-boot.sh); before=$(snap); a=($P/activate-platform.sh usb0); }
act() { [[ -e $R/run/active-$u ]] && echo active; }
part4() { rc51 G "from RC5.1: preparation and failed activations"
echo "??5?????? /boot/vmlinuz" > "$R/run/dpkg_verify"; no "G1 changed kernel package" "were changed" "${p[@]}"; rm "$R/run/dpkg_verify"
mv "$R/stub/flash-kernel" "$w/fk"; stub flash-kernel 'exit 1'; no "G2 flash-kernel fails" "flash-kernel failed" "${p[@]}"
stub flash-kernel '/bin/sh /run/fk && printf x | dd of=$(sed -n "s/^Boot-FIT-Path: //p" $FK_ETC_DB) bs=1 seek=900000 conv=notrunc'; cp "$w/fk" "$R/run/fk"; no "G3 damaged FIT is not used" "part 0 is not" "${p[@]}"; mv "$w/fk" "$R/stub/flash-kernel"
stub mv 'for a; do l=$a; done; [ "$l" = '"$uscr"' ] && exit 1; exec /usr/bin/mv "$@"'; no "G4 second file cannot be written" "UNDO_PASS" "${p[@]}"; rm "$R/stub/mv"
printf '#!/bin/sh\necho Avail; echo 50000000\n' > "$R/stub/df"; chmod +x "$R/stub/df"; no "G5 not enough space" "not enough space" "${p[@]}"; rm "$R/stub/df"; is "G6 nothing changed after G1-G5" "$(snap)" "$before"
ok "G7 make the standard Ubuntu files" "${p[@]}"; is "G8 every part was compared" "$(grep -c '^PASS image.fit part' "$w/out")" 8; is "G9 default still RC5.1" "$(s $scr)" "$o"; is "G10 old image.fit kept" "$(s $fit.p4fab-before-${f0:0:8})" "$f0"
ok "G11 install" /rel/target/install-platform.sh /rel usb0; is "G11b default and modules of RC5.1 untouched, no warning" "$(s $scr) $(cat "$old/kernel/old.ko") $(grep -c WARNING "$w/out")" "$o old 0"
}
part4b() { rc51 G2 "from RC5.1: failed activations"; x "${p[@]}"; x /rel/target/install-platform.sh /rel usb0; boot p4fab; before=$(snap); clean() { rm -rf "$R/var/lib/p4fab-platform/$id"/{failed-activation,rolled-back}.*; }
cp "$R$fit" "$w/std.fit"; cp "$R$fit.p4fab-before-${f0:0:8}" "$R$fit"; no "G12 image.fit with a changed device tree" "no installed Ubuntu kernel" "${a[@]}"; cp "$w/std.fit" "$R$fit"
touch "$R/run/systemctl_broken"; no "G13 old link service cannot be disabled" "UNDO_FAIL" "${a[@]}"; is "G14 the other steps were still undone" "$(s $scr) $(grep -c P4FAB "$R/etc/flash-kernel/db")" "$o 0"; no "G15 no second activation on top" "interrupted" "${a[@]}"; no "G16 no uninstall either" "rollback-platform.sh first" $P/uninstall-platform.sh
rm "$R/run/systemctl_broken"; boot ubuntu; ok "G17 repaired by rollback previous" $P/rollback-platform.sh previous usb0; is "G18 RC5.1 is complete" "$(s $scr) $(cat "$old/kernel/old.ko") $(readlink "$R/etc/systemd/system/multi-user.target.wants/$u")" "$o old $un"
ok "G19 uninstall" $P/uninstall-platform.sh; ok "G20 install again" /rel/target/install-platform.sh /rel usb0; boot p4fab; is "G21 as before" "$(snap)" "$before"
touch "$R/run/nm_broken"; no "G22 NetworkManager takes the ports back" "FAIL nm_ignores_eth0" "${a[@]}"; is "G22b it was undone" "$(grep -c UNDO_PASS "$w/out")" 1; rm "$R/run/nm_broken" "$R/run/nm_lost"; clean; is "G23 everything restored" "$(snap) $(act)" "$before active"
}
part4c() { rc51 G3 "from RC5.1: activations that fail late"; x "${p[@]}"; x /rel/target/install-platform.sh /rel usb0; boot p4fab; before=$(snap); clean() { rm -rf "$R/var/lib/p4fab-platform/$id"/{failed-activation,rolled-back}.*; }
cp "$R/stub/systemctl" "$w/sc"; sed '2i case "$*" in *--failed*) [ -e /run/second ] \&\& exit 1; : > /run/second;; esac' "$w/sc" > "$R/stub/systemctl"; no "G24 check fails after the switch" "UNDO_PASS" "${a[@]}"; is "G24b it had been switched" "$(grep -c '^PASS default_boot_script' "$w/out")" 1; rm -f "$R/run/second"; clean; is "G25 everything restored" "$(snap) $(act)" "$before active"
sed '2i case "$*" in disable*) kill -TERM $(pgrep -n -f "activate-platform.sh usb0$");; esac' "$w/sc" > "$R/stub/systemctl"; no "G26 interrupted in the middle" "UNDO_PASS" "${a[@]}"; cp "$w/sc" "$R/stub/systemctl"; clean; is "G27 everything restored" "$(snap) $(act)" "$before active"
printf '#!/bin/sh\nfor a; do l=$a; done; [ "$l" = /etc/flash-kernel/db ] && exit 1; exec /usr/bin/mv "$@"\n' > "$R/stub/mv"; chmod +x "$R/stub/mv"; no "G28 flash-kernel db cannot be written" "step failed: flash-kernel db" "${a[@]}"; rm "$R/stub/mv"; is "G29 nothing is lost" "$(s $scr) $(grep -c P4FAB "$R/etc/flash-kernel/db")" "$o 0"
boot ubuntu; ok "G30 rollback previous" $P/rollback-platform.sh previous usb0; ok "G31 uninstall" $P/uninstall-platform.sh; ok "G32 install" /rel/target/install-platform.sh /rel usb0; boot p4fab; is "G33 as before" "$(snap)" "$before"
}
part5() { rc51 H "from RC5.1 and back"
ok "G34a make the standard Ubuntu files" "${p[@]}"; ok "G34b install" /rel/target/install-platform.sh /rel usb0; boot p4fab
ok "G34 activate" "${a[@]}"; is "G35 old settings are gone, new ones in effect" "$(ls "$R$nmf" "$R$un" "$R/etc/systemd/system/multi-user.target.wants/$u" 2>/dev/null | wc -l) $(x nmcli -g GENERAL.NM-MANAGED device show eth0; cat "$w/out")" "0 no"; kernel_update; ok "G36 flash-kernel" flash-kernel; is "G37 P4Fab stays the default" "$(s $scr)" "$pscr"
rb=($P/rollback-platform.sh); st=/var/lib/p4fab-platform/$id/before
cp "$R$st/boot.scr.uimg" "$w/keep"; echo x >> "$R$st/boot.scr.uimg"; no "G38 damaged backup" "backup is damaged" "${rb[@]}" ubuntu usb0; cp "$w/keep" "$R$st/boot.scr.uimg"; is "G38b nothing changed" "$(s $scr)" "$pscr"
cp "$R$fit" "$w/std.fit"; cp "$R$fit.p4fab-before-${f0:0:8}" "$R$fit"; no "G39 no way to an unbootable Ubuntu" "no installed Ubuntu kernel" "${rb[@]}" ubuntu usb0; cp "$w/std.fit" "$R$fit"
stub mv 'for a; do l=$a; done; [ "$l" = '"$scr"' ] && exit 1; exec /usr/bin/mv "$@"'; no "G40 boot script cannot be written" "ROLLBACK_PLATFORM_FAIL" "${rb[@]}" ubuntu usb0; rm "$R/stub/mv"; is "G41 the other steps were done" "$(grep -c P4FAB "$R/etc/flash-kernel/db") $(ls "$R/usr/lib/p4fab-platform" | grep -c current)" "0 0"
ok "G42 the same command again" "${rb[@]}" ubuntu usb0; is "G43 default is Ubuntu" "$(s $scr)" "$(s $uscr)"; is "G44 RC5.1 network setting and service" "$(s $nmf) $(readlink "$R/etc/systemd/system/multi-user.target.wants/$u")" "$ns $un"
mv "$R/boot/firmware/p4fab-kr260-rc5.fit" "$w/"; no "G46 FIT of RC5.1 is missing" "needs /boot/firmware/p4fab-kr260-rc5.fit" "${rb[@]}" previous usb0; mv "$w/p4fab-kr260-rc5.fit" "$R/boot/firmware/"; is "G47 nothing changed" "$(s $scr)" "$(s $uscr)"
touch "$R/run/systemctl_broken"; no "G48 one step fails" "ROLLBACK_PLATFORM_FAIL" "${rb[@]}" previous usb0; rm "$R/run/systemctl_broken"; is "G49 script and modules belong together" "$(s $scr) $(cat "$old/kernel/old.ko")" "$o old"
ok "G50 the same command again" "${rb[@]}" previous usb0; boot rc51; ok "G51 uninstall" $P/uninstall-platform.sh; is "G52 RC5.1 is complete" "$(s $scr) $(cat "$old/kernel/old.ko") $(readlink "$R/etc/systemd/system/multi-user.target.wants/$u") $(s $nmf)" "$o old $un $ns"
is "G53 only the Ubuntu files are new" "$(ls "$R/boot/firmware" | tr '\n' ' ')" "boot-ubuntu.scr.uimg boot-ubuntu.scr.uimg.bak boot.scr.uimg image.fit image.fit.bak image.fit.p4fab-before-${f0:0:8} p4fab-kr260-rc5.fit "
}
ports() { local e; for e in eth0 eth1 usb0; do x nmcli -g GENERAL.NM-MANAGED device show $e; printf '%s ' "$(cat "$w/out")"; done; for e in ff0b0000 ff0c0000; do printf '%s ' "$(( $(cat "$R"/sys/devices/platform/axi/$e.ethernet/net/*/flags) & 1 ))"; done; }
overlay() { (cd "$R" && find etc \( -name '*p4fab-port-links*' -o -name '*p4fab-network-settings*' -o -name '10-p4fab-gem*' -o -name '90-p4fab-kernel.conf' -o -name eth2.nmconnection -path '*p4fab-platform*' -o -name network.conf -o -name '*kernel-log*' \) \( -type f -o -type l \)) | wc -l; }
legacy() { local f; for f in $nmf $un; do [[ -e $R$f ]] && s $f || echo none; done | cut -c1-8 | tr '\n' ' '; readlink "$R/etc/systemd/system/multi-user.target.wants/$u" >/dev/null && echo enabled || echo -; }
net() { rc=($P/check-platform.py --dir $P --stage running --mgmt-iface usb0); rb=($P/rollback-platform.sh); i=(/rel/target/install-platform.sh /rel usb0); keep="624bee08 b89ebcf7 enabled"; }
part7() { # which network settings are there and in effect after each step
net
rc51 L "network settings: from RC5.1 and back"; before=$(snap)
is "L1 RC5.1 under Ubuntu: legacy only" "$(overlay) $(legacy)" "0 $keep"; x "${p[@]}"; ok "L2 install" "${i[@]}"; is "L3 legacy untouched, overlay added" "$(overlay) $(legacy)" "14 $keep"
boot p4fab; ok "L4 one-shot check with both present" "${rc[@]}"; is "L5 eth0/eth1 unmanaged and up, USB managed" "$(ports)" "no no yes 1 1 "
echo 0x1002 > "$R/sys/devices/platform/axi/ff0c0000.ethernet/net/eth1/flags"; no "L6 eth1 is down" "FAIL link_up_eth1" "${rc[@]}"; touch "$R/run/usb_lost"; no "L7 USB is not managed" "FAIL mgmt_managed" "${rc[@]}"; rm "$R/run/usb_lost"; boot p4fab
ok "L8 activate" "${a[@]}"; is "L9 legacy gone, overlay in effect" "$(overlay) $(legacy) $(ports)" "14 none none - no no yes 1 1 "; boot p4fab; is "L10 the same after a reboot" "$(ports)" "no no yes 1 1 "
x bash -c '. /src/target/common.sh; old_status'; is "L11 the saved state is not the current one" "$(grep -c '=absent' "$w/out")" 2
boot ubuntu; is "L12 under Ubuntu nothing of ours has an effect" "$(ports) $(ls "$R/run" | grep -c 'active-p4fab\|^NetworkManager')" "yes yes yes 0 0  0"
ok "L17 rollback previous" "${rb[@]}" previous usb0; is "L18 legacy restored, overlay stays" "$(overlay) $(legacy) $(cat "$old/kernel/old.ko")" "14 $keep old"
boot rc51 $(printf '2%.0s' {1..40}); is "L19 RC5.1 runs with its own settings only" "$(ports) $(ls "$R/run" | grep '^active-' | tr '\n' ' ')" "no no yes 1 1  active-$u "
boot p4fab; is "L20 and this platform with its own" "$(ports)" "no no yes 1 1 "; ok "L20b activate again" "${a[@]}"; is "L20c legacy gone again" "$(overlay) $(legacy)" "14 none none -"; ok "L20d rollback previous" "${rb[@]}" previous usb0; boot rc51; ok "L21 uninstall" $P/uninstall-platform.sh; rm -f "$R$uscr" "$R$fit.bak" "$R$uscr.bak"; is "L22 legacy still there" "$(overlay) $(legacy)" "0 $keep"
ok "L23 install, then uninstall without activation" "${i[@]}"; ok "L24 uninstall" $P/uninstall-platform.sh; is "L25 legacy untouched" "$(overlay) $(legacy)" "0 $keep"
}
part7b() { net; rc51 L2 "network settings: from RC5.1, several activations"
x "${p[@]}"; x "${i[@]}"; boot p4fab; ok "L26 activate" "${a[@]}"; boot ubuntu; ok "L27 rollback ubuntu" "${rb[@]}" ubuntu usb0; is "L27b legacy restored, overlay stays" "$(overlay) $(legacy)" "14 $keep"
boot p4fab; ok "L27c activate again" "${a[@]}"; is "L27d legacy gone again" "$(overlay) $(legacy)" "14 none none -"; boot ubuntu; ok "L27e previous is now Ubuntu, the default before this activation" "${rb[@]}" previous usb0; is "L27f legacy restored, overlay stays" "$(overlay) $(legacy)" "14 $keep"
is "L27g the boot script of RC5.1 is kept" "$(s $scr.p4fab-prev)" "$o"; ok "L28 uninstall directly after it" $P/uninstall-platform.sh; is "L29 RC5.1's settings and modules" "$(overlay) $(legacy) $(cat "$old/kernel/old.ko")" "0 $keep old"
rm "$R/etc/systemd/system/multi-user.target.wants/$u"; x "${p[@]}"; x "${i[@]}"; boot p4fab; ok "L30 activate, legacy service was disabled" "${a[@]}"; boot ubuntu; ok "L31 rollback previous" "${rb[@]}" previous usb0; is "L32 it is disabled again" "$(legacy)" "624bee08 b89ebcf7 -"
}
part7c() { net
rc51 M "network settings: files of the user"; echo "# mine" >> "$R$nmf"; mine=$(s $nmf)
printf '[connection]\nid=mine\ninterface-name=eth2\n' > "$R/etc/NetworkManager/conf.d/mine-eth2.conf"; { mkdir -p "$R/etc/systemd/network"; printf '[Match]\nPath=platform-ff0b0000.ethernet\n[Link]\nName=eth0\n' > "$R/etc/systemd/network/10-gem0-eth0.link"; }; um=$(s /etc/NetworkManager/conf.d/mine-eth2.conf) ul=$(s /etc/systemd/network/10-gem0-eth0.link)
x "${p[@]}"; ok "M1 install" "${i[@]}"; is "M2 user settings are reported" "$(grep -c '^NOTE your own setting' "$w/out") $(grep -c "^NOTE not the file of RC4 to RC5.1: $nmf" "$w/out")" "2 1"
boot p4fab; b2=$(snap); no "M3 changed RC5.1 file: activation refused" "it may be yours: $nmf" "${a[@]}"; is "M4 nothing changed" "$(snap)" "$b2"
cp "$t/rc51-settings/${nmf##*/}" "$R$nmf"; mkdir "$R$un.d"; echo '[Service]' > "$R$un.d/x.conf"; no "M5 drop-in of the user for the old service" "$un.d" "${a[@]}"; rm -r "$R$un.d"
mv "$R$un" "$w/un"; ln -s /dev/null "$R$un"; no "M6 masked old service" "it may be yours: $un" "${a[@]}"; rm "$R$un"; mv "$w/un" "$R$un"
ok "M7 activate with the original files" "${a[@]}"; echo "# created later" > "$R$nmf"; boot ubuntu
printf '# my change\n' >> "$R/etc/p4fab-platform/network.conf"; ok "M8 rollback previous" "${rb[@]}" previous usb0; is "M9 a file written later is kept under another name" "$(cat "$R$nmf".p4fab-saved-*)" "# created later"
is "M10 legacy restored, overlay stays" "$(overlay) $(legacy)" "14 $keep"; is "M11 user settings unchanged" "$(s /etc/NetworkManager/conf.d/mine-eth2.conf) $(s /etc/systemd/network/10-gem0-eth0.link)" "$um $ul"
ok "M12 uninstall" $P/uninstall-platform.sh; is "M12b a changed setting is kept under another name" "$(tail -1 "$R"/etc/p4fab-platform/network.conf.p4fab-saved-*)" "# my change"; is "M13 user settings unchanged" "$(s /etc/NetworkManager/conf.d/mine-eth2.conf) $(s /etc/systemd/network/10-gem0-eth0.link)" "$um $ul"
}
part7d() { net; u=p4fab-gem-management-links.service; un=/etc/systemd/system/$u; nmf=/etc/NetworkManager/conf.d/90-p4fab-gem-unmanaged.conf
new N "network settings: a KR260 that never had P4Fab"; before=$(snap); ok "N1 install" /rel/target/install-platform.sh /rel usb0; is "N2 no notes, no warning" "$(grep -cE 'NOTE|WARNING' "$w/out")" 0
is "N3 no effect under Ubuntu" "$(ports)" "yes yes yes 0 0 "; boot p4fab; is "N4 in effect at the first P4Fab boot" "$(ports)" "no no yes 1 1 "; ok "N5 activate" $P/activate-platform.sh usb0; is "N6 no legacy files are created" "$(overlay) $(legacy)" "14 none none -"
echo "# mine" > "$R$nmf"; ok "N7 rollback, with a file of the user at the old path" "${rb[@]}" ubuntu usb0; is "N8 it stays" "$(cat "$R$nmf") $(grep -c 'not ours and stays' "$w/out")" "# mine 1"; rm "$R$nmf"
boot ubuntu; ok "N9 uninstall" $P/uninstall-platform.sh; is "N10 everything as before" "$(snap)" "$before"
echo old > "$R/etc/systemd/system/p4fab-port-links.service"; no "N11 our name is taken" "exists with other contents" /rel/target/install-platform.sh /rel usb0; rm "$R/etc/systemd/system/p4fab-port-links.service"; ln -s /dev/null "$R/etc/systemd/system/multi-user.target.wants/p4fab-port-links.service"; no "N12 our link name is taken" "is not ours" /rel/target/install-platform.sh /rel usb0; rm "$R/etc/systemd/system/multi-user.target.wants/p4fab-port-links.service"; is "N13 nothing changed" "$(snap)" "$before"
# a second platform is installed as well
x /rel/target/install-platform.sh /rel usb0; so=/var/lib/p4fab-platform/other; mkdir -p "$R$so"; printf 'platform_id=other\nmodules=new\nphase=installed\n' > "$R$so/state.env"; ok "N14 uninstall one of two platforms" $P/uninstall-platform.sh; is "N15 the overlay stays" "$(overlay)" 14
stub sync '[ $# = 0 ] && [ -d '"$P"' ] && printf x >> /boot/firmware/'"$sname"'; exit 0'; b2=$(snap); no "N16 failed installation beside it" "UNDO_PASS" /rel/target/install-platform.sh /rel usb0; rm "$R/stub/sync"; is "N17 its overlay is not removed" "$(snap)" "$b2"
rm -r "$R$so"; x /rel/target/install-platform.sh /rel usb0; ok "N18 uninstall the last one" $P/uninstall-platform.sh; is "N19 the overlay goes" "$(overlay)" 0
}
# kernel log: "say" adds messages, "now" is what the current check says
say() { local k; for k in "$@"; do echo "$k" >> "$R/run/klog"; done; }
many() { seq -f "filler %g" "$1" >> "$R/run/klog"; }
lines() { wc -l < "$R/run/klog"; }
now() { x "${rc[@]}"; echo "$? $(sed -n 's/^\(BOOT_CHECK\|RUNNING_CHECK\|KERNEL_LOG\) \([A-Z]*\).*/\2/p' "$w/out" | tr '\n' ' ')$(sed -n 's/^KERNEL_LOG.*not_examined=//p' "$w/out")"; }
hourly() { x systemctl start p4fab-kernel-log.service; }
up() { new "$1" "$2"; x /rel/target/install-platform.sh /rel usb0; boot p4fab; rec=$R/run/p4fab-platform/kernel-log.json; good="0 PASS PASS PASS 0"; }
part8() { net; up S "the record of the kernel log"
is "S1 normal" "$(now)" "$good"; is "S2 record is root's, in /run" "$(stat -c %a "$rec" "$R/run/p4fab-platform" | tr '\n' ' ')" "600 755 "
c1=$(sha256sum < "$rec"); x "${rc[@]}"; is "S3 the check does not write" "$(sha256sum < "$rec")" "$c1"
since() { x "${rc[@]}"; sed -n "s/^KERNEL_LOG PASS boot=0-[0-9]* since=\([^ ]*\) .*/\1/p" "$w/out"; }; is "S3b nothing after the record" "$(since)" none; l=$(lines); say "one more"; is "S3c one message after it" "$(since)" "$l-$l"
many 300; is "S3d 301 messages after it" "$(since)" "$l-$((l+300))"; is "S4 later messages, still in the buffer" "$(now)" "$good"; hourly; many 50; echo "1,$(( $(lines) - 60 ))" > "$R/run/kmsg_gone"; echo '1,$' > "$R/run/journal_gone"
is "S5 long uptime: buffer wrapped, journal useless, hourly record" "$(now)" "$good"; hourly; is "S6 the next hourly record" "$(now)" "$good"
many 100; echo "1,$(( $(lines) - 20 ))" > "$R/run/kmsg_gone"; : > "$R/run/journal_gone"; is "S7 wrapped between two records: a complete journal is no proof" "$(now)" "3 PASS PASS UNVERIFIED 80"
for m in 2 3 shift; do echo $m > "$R/run/journal_mode"; is "S8 journal entries $m (repeated or at another time)" "$(now)" "3 PASS PASS UNVERIFIED 80"; done
echo 2 > "$R/run/journal_mode"; echo "$(( $(lines) - 60 )),$(( $(lines) - 21 ))" > "$R/run/journal_gone"; is "S8b half is missing, the rest is there twice" "$(now)" "3 PASS PASS UNVERIFIED 80"
echo "$(( $(lines) - 20 )),\$" > "$R/run/journal_gone"; is "S8c journal ends at the gap, entries twice" "$(now)" "3 PASS PASS UNVERIFIED 80"; echo 1 > "$R/run/journal_mode"
echo "$(( $(lines) - 50 )),$(( $(lines) - 48 ))" > "$R/run/journal_gone"; is "S9 journal lacks 3 of them" "$(now)" "3 PASS PASS UNVERIFIED 80"
cp "$R/stub/journalctl" "$w/j"; stub journalctl 'exit 1'; is "S10 journal unreadable" "$(now)" "3 PASS PASS UNVERIFIED 80"; cp "$w/j" "$R/stub/journalctl"
hourly; many 5; is "S11 a gap is not forgotten by the next record" "$(now)" "3 PASS PASS UNVERIFIED 80"; no "S12 no activation then" "UNVERIFIED log_since_boot_complete" $P/activate-platform.sh usb0
boot p4fab; is "S13 good again after a reboot" "$(now)" "$good"
say "Internal error: synchronous external abort"; is "S14 error after the boot" "$(now)" "1 PASS PASS FAIL 0"; hourly; many 90; hourly; echo "1,$(( $(lines) - 20 ))" > "$R/run/kmsg_gone"; is "S15 it stays after it left the buffer" "$(now)" "1 PASS PASS FAIL 0"
sed -i '/Internal error/d' "$R/run/klog"; boot p4fab; say "SError Interrupt on CPU0"; many 60; echo "1,$(( $(lines) - 20 ))" > "$R/run/kmsg_gone"; is "S16 error that only the journal still has" "$(now)" "1 PASS PASS FAIL 41"
echo 2 > "$R/run/journal_mode"; is "S16b the same, entries twice" "$(now)" "1 PASS PASS FAIL 41"; echo "$(( $(lines) - 60 )),\$" > "$R/run/journal_gone"; is "S16c nobody has the error: not a pass" "$(now)" "3 PASS PASS UNVERIFIED 41"
sed -i 's/^SError.*/Oops: 1/' "$R/run/klog"; boot p4fab; is "S17 error during the boot" "$(now)" "1 FAIL PASS PASS 0"; sed -i 's/^Oops.*/filler/' "$R/run/klog"
boot p4fab; many 40; l=$(lines); echo "$((l-9)),$((l-5))" > "$R/run/kmsg_gone"; echo "$((l-9)),$((l-5))" > "$R/run/journal_gone"; is "S18 hole in the middle of the buffer" "$(now)" "3 PASS PASS UNVERIFIED 5"
}
part8b() { net; up T "no usable record, and faults of the running machine"
rm -r "$R/run/p4fab-platform"; is "T1 no record" "$(now)" "3 UNVERIFIED PASS UNVERIFIED "; is "T2 it says what to do" "$(grep -c 'there is no record; run: sudo systemctl start' "$w/out")" 1; hourly; is "T3 made now, the log is complete" "$(now)" "$good"
rm -r "$R/run/p4fab-platform"; echo 1,100 > "$R/run/kmsg_gone"; echo 1,60 > "$R/run/journal_gone"; hourly; is "T4 made too late, journal lacks the start (RTC went back)" "$(now)" "3 UNVERIFIED PASS PASS 100"
rm -r "$R/run/p4fab-platform"; : > "$R/run/journal_gone"; hourly; is "T5 made too late: a complete journal is no proof" "$(now)" "3 UNVERIFIED PASS PASS 100"
rm -r "$R/run/p4fab-platform"; echo "1,$(( $(lines) - 1 ))" > "$R/run/kmsg_gone"; echo 1,190 > "$R/run/journal_gone"; echo '200,$' >> "$R/run/journal_gone"; hourly; x "${rc[@]}"; is "T6 GEM probe not seen is not a pass" "$(grep -c '^UNVERIFIED gem_id' "$w/out")" 2; boot p4fab; cp "$rec" "$w/rec"
bad() { python3 - "$rec" "$2" <<'PY'
import json, sys
r = json.load(open(sys.argv[1])); exec(sys.argv[2]); json.dump(r, open(sys.argv[1], "w"))
PY
is "$1" "$(now) $(grep -c "^UNVERIFIED boot_record.*$3" "$w/out")" "3 UNVERIFIED PASS UNVERIFIED  1"; cp "$w/rec" "$rec"; }
bad "T7 record of another boot" 'r["boot_id"] = "0"' "(boot_id)"; bad "T8 record of another kernel build" 'r["build_id"] = "0" * 40' "(build_id)"; bad "T9 record of another kernel release" 'r["release"] = "x"' "(release)"
bad "T10 record of another version of the tool" 'r["format"] = 2' "another format"; bad "T11 field missing" 'del r["lost"]' "another format"; bad "T12 record ahead of the log" 'r["seq"] = 99999' "does not belong"; bad "T13 other time for the same message" 'r["us"] += 7' "does not belong"
echo '{' > "$rec"; is "T14 damaged record" "$(now)" "3 UNVERIFIED PASS UNVERIFIED "; cp "$w/rec" "$rec"; chmod 666 "$rec"; is "T15 record that others can write" "$(now)" "3 UNVERIFIED PASS UNVERIFIED "; chmod 600 "$rec"
mv "$rec" "$rec.x"; ln -s kernel-log.json.x "$rec"; is "T16 record is a link" "$(now)" "3 UNVERIFIED PASS UNVERIFIED "; rm "$rec"; mv "$rec.x" "$rec"; is "T17 the good record again" "$(now)" "$good"
echo 'x' > "$rec"; hourly; is "T18 a damaged record is replaced" "$(now)" "$good"
cp "$R/run/klog" "$w/klog"; : > "$R/run/klog"; is "T19 kernel log unreadable" "$(now | cut -c1-11)" "1 FAIL PASS"; cp "$w/klog" "$R/run/klog"
echo 512 > "$R/run/tainted"; is "T20 taint" "$(now)" "1 PASS FAIL PASS 0"; echo 0 > "$R/run/tainted"
cp "$R/stub/systemctl" "$w/sc"; sed '2i case "$*" in *--failed*) echo "x.service loaded failed failed";; esac' "$w/sc" > "$R/stub/systemctl"; is "T21 failed unit" "$(now)" "1 PASS FAIL PASS 0"; cp "$w/sc" "$R/stub/systemctl"
rm "$R/run/active-p4fab-kernel-log.timer"; is "T22 the hourly record was stopped" "$(now) $(grep -c '^FAIL kernel_log_timer' "$w/out")" "1 PASS FAIL PASS 0 1"; : > "$R/run/active-p4fab-kernel-log.timer"
m=$(ls "$R/sys/module" | head -1); printf x | dd of="$R/sys/module/$m/notes/.note.gnu.build-id" bs=1 seek=20 conv=notrunc 2>/dev/null; is "T23 loaded module is another build" "$(now) $(grep -c "^FAIL loaded_modules.*$m" "$w/out")" "1 PASS FAIL PASS 0 1"
boot p4fab; mkdir -p "$R/sys/module/foreign"; echo live > "$R/sys/module/foreign/initstate"; is "T24 loaded module that is not in the platform" "$(now)" "1 PASS FAIL PASS 0"; rm -r "$R/sys/module/foreign"
g=$R/sys/devices/platform/axi/ff0c0000.ethernet; echo unknown > "$g/external_fifo_reload"; is "T25 GEM1 state" "$(now)" "1 PASS FAIL PASS 0"; echo run > "$g/external_fifo_reload"; is "T26 GEM1 in state run is good" "$(now)" "$good"
mv "$g/driver" "$w/drv"; is "T27 GEM1 without driver" "$(now)" "1 PASS FAIL PASS 0"; mv "$w/drv" "$g/driver"; c=$R/sys/devices/platform/axi/xhci/usb1/1-1/1-1:1.0/net/usb0/carrier; echo 0 > "$c"; is "T28 management link down" "$(now)" "1 PASS FAIL PASS 0"; echo 1 > "$c"
boot p4fab "$(printf '3%.0s' {1..40})"; is "T29 another kernel build, with its own good record" "$(now)" "1 PASS FAIL PASS 0"
boot ubuntu; is "T30 no record under standard Ubuntu" "$(ls "$R/run" | grep -c 'p4fab-platform')" 0; hourly; is "T31 nor when it is started by hand" "$(ls "$R/run" | grep -c 'p4fab-platform')" 0
boot p4fab; rm -r "$R/run/p4fab-platform"; ok "T32 the activation makes the record" $P/activate-platform.sh usb0; is "T33 good" "$(now)" "$good"
}
parts="part1 part2 part2b part2c part3 part4 part4b part4c part5 part6 part7 part7b part7c part7d part8 part8b"
[[ " $parts " == *" $PART "* ]] || exit 2
$PART
echo "TOTAL $PART $n FAILED $bad"; [[ $bad == 0 ]]
