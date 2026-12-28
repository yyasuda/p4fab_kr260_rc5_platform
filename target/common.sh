# Shared by the P4Fab platform scripts on the KR260.  Never touches a PL address.
export LC_ALL=C
fw=/boot/firmware
live_script=$fw/boot.scr.uimg
ubuntu_script=$fw/boot-ubuntu.scr.uimg
fk_db=/etc/flash-kernel/db
base=/usr/lib/p4fab-platform
state_root=/var/lib/p4fab-platform
dt=/sys/firmware/devicetree/base
db_begin='# BEGIN P4FAB PLATFORM (added by activate-platform.sh)'
db_end='# END P4FAB PLATFORM'

die() { echo "ERROR: $*" >&2; exit 1; }
need_root() { [[ $(id -u) == 0 ]] || die "run as root"; }
sha() { sha256sum "$1" | awk '{print $1}'; }
get() { # FILE KEY: exactly one value
  local n; n=$(grep -c "^$2=" "$1" || true); [[ $n == 1 ]] || die "expected one $2 in $1"; sed -n "s/^$2=//p" "$1"; }

# Replace a file on the boot partition: full copy, readback, then rename.
put_boot_file() { # SRC DST
  cp -- "$1" "$2.p4fab-new" && sync -f "$2.p4fab-new" && cmp -- "$1" "$2.p4fab-new" || { rm -f -- "$2.p4fab-new"; die "could not write $2"; }
  mv -f -- "$2.p4fab-new" "$2" || { rm -f -- "$2.p4fab-new"; die "could not replace $2"; }; sync -f "$fw"
}
# The same for a file on the root file system; owner and mode stay as they were.
put_etc_file() { # SRC DST
  cp -a -- "$2" "$2.p4fab-new" && cat -- "$1" > "$2.p4fab-new" && sync -f "$2.p4fab-new" && cmp -- "$1" "$2.p4fab-new" || { rm -f -- "$2.p4fab-new"; die "could not write $2"; }
  mv -f -- "$2.p4fab-new" "$2" || { rm -f -- "$2.p4fab-new"; die "could not replace $2"; }
}
# For recovery: run one step, report a failure, go on with the next one.  Call it with errexit
# off and never as part of a condition, or errexit has no effect inside the step.
steps_failed=0
try() { local l=$1; shift; ( set -e; "$@" ); local r=$?; (( r == 0 )) || { echo "step failed: $l" >&2; steps_failed=$((steps_failed+1)); }; }
not_ok=0
expect() { [[ $2 == "$3" ]] || { echo "not as expected: $1" >&2; not_ok=$((not_ok+1)); }; }
link_or_none() { readlink "$1" 2>/dev/null || echo none; }
put_link() { if [[ $1 == none ]]; then rm -f -- "$2"; else ln -sfn -- "$1" "$2"; fi; }
sha_or_none() { if [[ -e $1 ]]; then sha "$1"; else echo none; fi; }
set_phase() { sed -i "s/^phase=.*/phase=$1/" "$state/state.env" && sync -f "$state/state.env"; }
is_kr260() { tr '\0' '\n' < "$dt/compatible" | grep -qx 'xlnx,zynqmp-sk-kr260'; }
is_p4fab_script() { grep -aq 'P4FAB_GEM2_INIT_PASS\|@@P4FAB\|p4fab-.*\.fit' "$1"; }
is_ubuntu_script() { grep -aq '^# flash-kernel: bootscr.zynqmp.kria' "$1" && ! is_p4fab_script "$1"; }
# The .ko files of a module tree, as in platform-contract.env (module_tree_sha256).
tree_sha() { (cd "$1" && find . -name '*.ko' -print0 | sort -z | xargs -0 sha256sum | sha256sum | awk '{print $1}'); }
# The kernel name comes from the contract.  Its module directory is created and deleted by these
# scripts, so it must be a name that neither Ubuntu nor RC4 to RC5.1 (-06a1k2) uses.
use_release() { release=$(get "$1" kernel_release)
  [[ $release =~ ^[0-9]+\.[0-9]+\.[0-9]+-[0-9]+-xilinx-p4fab-[a-z0-9]+$ ]] || die "not a kernel name of this platform: $release"; target=/usr/lib/modules/$release; }
module_users() { # OWN_ID: other installed platforms with the same kernel name
  local f o; for f in "$state_root"/*/state.env; do
    [[ -e $f ]] || continue; o=${f%/state.env}; o=${o##*/}; [[ $o != "$1" && -e $base/$o/platform-contract.env ]] || continue
    [[ $(get "$base/$o/platform-contract.env" kernel_release) != "$release" ]] || echo "$o"; done; }

# Never delete what we did not write: rename it so that nothing reads it any more, and say so.
keep_aside() { local n=$1.p4fab-saved-$(date +%s%N); mv -- "$1" "$n" && echo "NOTE changed by you, kept as $n" >&2; }
there() { [[ -e $1 || -L $1 ]]; }
same_file() { [[ -f $2 && ! -L $2 ]] && cmp -s -- "$1" "$2"; }

# KERNEL OVERLAY: settings that only have an effect under the P4Fab kernel (each has a kernel
# version condition): names eth0-eth2, no dfx-mgr, eth0/eth1 up and not managed by NetworkManager,
# eth2 up without an address, and a record of the kernel log for check-platform.py.  Shared by all
# installed platforms.  It has no effect under standard Ubuntu or an older P4Fab (another kernel name).
settings_links='etc/systemd/system/NetworkManager.service.wants/p4fab-network-settings.service
etc/systemd/system/multi-user.target.wants/p4fab-port-links.service
etc/systemd/system/timers.target.wants/p4fab-kernel-log.timer'
settings_files() { (cd "$1" && find etc -type f | sort); }      # OVERLAY
settings_absent() { local f; { settings_files "$1"; echo "$settings_links"; } | while read -r f; do there "/$f" || echo "$f"; done; }
check_settings() { # OVERLAY: every path is free or already ours
  local f
  while read -r f; do ! there "/$f" || same_file "$1/$f" "/$f" || die "/$f exists with other contents; uninstall the platform it is from, or move it away"; done < <(settings_files "$1")
  while read -r f; do ! there "/$f" || [[ $(readlink "/$f") == ../${f##*/} ]] || die "/$f exists and is not ours; move it away"; done <<< "$settings_links"; }
put_settings() { local f
  while read -r f; do install -D -m 0644 -o 0 -g 0 "$1/$f" "/$f"; done < <(settings_files "$1")
  while read -r f; do mkdir -p "/${f%/*}"; ln -sfn "../${f##*/}" "/$f"; done <<< "$settings_links"; systemctl daemon-reload; }
remove_settings() { # OVERLAY [PATHS]: all of it, or only these paths
  local f bad=0
  [[ ${2-kernel-log.timer} != *kernel-log.timer* ]] || systemctl stop p4fab-kernel-log.timer 2>/dev/null || true
  while read -r f; do
    [[ -n $f ]] && there "/$f" || continue
    if [[ -e $1/$f ]]; then if same_file "$1/$f" "/$f"; then rm -f -- "/$f"; else keep_aside "/$f"; fi
    elif [[ $(readlink "/$f") == ../${f##*/} ]]; then rm -f -- "/$f"; else keep_aside "/$f"; fi
    ! there "/$f" || { echo "could not remove /$f" >&2; bad=1; }
  done <<< "${2-$(settings_files "$1"; echo "$settings_links")}"
  rmdir --ignore-fail-on-non-empty /etc/systemd/system/{NetworkManager.service.wants,timers.target.wants,dfx-mgr.service.d} /etc/p4fab-platform 2>/dev/null || true
  systemctl daemon-reload && (( ! bad )); }
settings_needed() { # OWN_STATE_DIR: by another installed platform
  local s; for s in "$state_root"/*/state.env; do [[ ! -e $s || $s == "$1/state.env" ]] || return 0; done; return 1; }

# OLD NETWORK SETTINGS: what RC4, RC5 and RC5.1 installed for eth0/eth1.  They work under every
# kernel.  Activation saves and removes them, because the overlay replaces them; every rollback
# puts them back.  Anything else at these two paths belongs to the user and is never replaced.
old_conf=/etc/NetworkManager/conf.d/90-p4fab-gem-unmanaged.conf
old_name=p4fab-gem-management-links.service; old_unit=/etc/systemd/system/$old_name
old_conf_sha=624bee08c6d993c4ed97a1c9f668158fd3866cf03baeebd75a09cb714b9cf050
old_unit_sha=b89ebcf78bb1360912657a67ab9c2df75be47f4675538aa3ca36ebddd49c88ec
old_problem() { # prints what is not as RC4 to RC5.1 left it
  ! there "$old_conf" || [[ ! -L $old_conf && $(sha "$old_conf") == "$old_conf_sha" ]] || echo "$old_conf"
  ! there "$old_unit" || [[ ! -L $old_unit && $(sha "$old_unit") == "$old_unit_sha" ]] || echo "$old_unit"
  ! there "$old_unit.d" || echo "$old_unit.d"; }
file_state() { if there "$1"; then echo "$(sha "$1") $(stat -c %a:%u:%g "$1")"; else echo absent; fi; }
old_enabled() { [[ -e $old_unit ]] || { echo no-unit; return; }; systemctl is-enabled "$old_name" 2>/dev/null || true; }
old_status() { echo "conf=$(file_state "$old_conf")"; echo "unit=$(file_state "$old_unit")"; echo "enabled=$(old_enabled)"
  echo "active=$(systemctl is-active "$old_name" 2>/dev/null || true)"; echo "boot_id=$(</proc/sys/kernel/random/boot_id)"; }
old_save() { # DIR
  old_status > "$1/old-net.status"
  [[ ! -e $old_conf ]] || cp -a -- "$old_conf" "$1/old-net.conf"; [[ ! -e $old_unit ]] || cp -a -- "$old_unit" "$1/old-net.service"; }
old_retire() {
  if [[ -e $old_unit ]]; then systemctl disable --now "$old_name"; rm -f -- "$old_unit"; systemctl daemon-reload; fi      # stopping it leaves the links up
  if [[ -e $old_conf ]]; then rm -f -- "$old_conf"; nmcli general reload conf; fi
  [[ ! -e $old_unit && ! -e $old_conf ]] || die "could not remove the old network settings"; }
old_restore() { # DIR
  local p f
  for p in "old-net.conf $old_conf" "old-net.service $old_unit"; do
    f=${p#* }; p=$1/${p%% *}
    if [[ -e $p ]]; then if there "$f" && ! same_file "$p" "$f"; then keep_aside "$f"; fi; cp -a -- "$p" "$f"
    elif there "$f"; then echo "NOTE $f was not there before the activation; it is not ours and stays" >&2; fi
  done
  if [[ -e $1/old-net.service ]]; then
    systemctl daemon-reload
    if grep -qx enabled=enabled "$1/old-net.status"; then systemctl enable "$old_name"; else systemctl disable "$old_name"; fi
    # After a reboot the next boot decides whether it runs.
    if grep -qx active=active "$1/old-net.status" && grep -qx "boot_id=$(</proc/sys/kernel/random/boot_id)" "$1/old-net.status"; then systemctl start "$old_name"; fi
  fi
  if [[ -e $1/old-net.conf ]]; then nmcli general reload conf; fi; }
old_check() { # DIR: what was saved is back, with its mode, owner and enabled state
  local was=$1/old-net.status
  [[ ! -e $1/old-net.conf ]] || expect "$old_conf" "$(file_state "$old_conf")" "$(sed -n 's/^conf=//p' "$was")"
  [[ ! -e $1/old-net.service ]] || { expect "$old_unit" "$(file_state "$old_unit")" "$(sed -n 's/^unit=//p' "$was")"; expect "$old_name enabled" "$(old_enabled)" "$(sed -n 's/^enabled=//p' "$was")"; }; }

# Settings of the user that name one of the ports.  They are listed and never changed.
report_user_settings() { # OVERLAY
  local f
  { grep -lsE '(^|[^[:alnum:]])(eth[0-2]|ff0[bcd]0000)([^[:alnum:]]|$)' /etc/NetworkManager/conf.d/* /etc/NetworkManager/system-connections/* \
      /etc/systemd/network/* /etc/systemd/system/*.service /etc/netplan/* /etc/udev/rules.d/* || true; } | while read -r f; do
    [[ -e $1$f || $f == "$old_conf" || $f == "$old_unit" ]] || echo "NOTE your own setting, not changed: $f"; done
  old_problem | while read -r f; do echo "NOTE not the file of RC4 to RC5.1: $f  (activation will stop until you move it away or restore the original)"; done; }

check_management() { # IFACE: present, USB, link up, and not one of the GEMs
  [[ $1 =~ ^[A-Za-z0-9._-]{1,15}$ && -e /sys/class/net/$1/device ]] || die "management interface is missing: $1"
  [[ $(readlink -f "/sys/class/net/$1/device") == */usb[0-9]*/* ]] || die "management interface is not a USB device: $1"
  [[ $(<"/sys/class/net/$1/carrier") == 1 ]] || die "management interface has no link: $1"
}

# db file without our block
strip_db() { awk -v b="$db_begin" -v e="$db_end" '$0==b{s=1;next} s&&$0==e{s=0;next} !s' "$1"; }
db_block() {
  # The blank lines belong to the block, so removing it gives back the original file.
  printf '%s\n' "$db_begin" '' 'Machine: ZynqMP SMK-K26 Rev1/B/A' 'Machine: ZynqMP *K26*' 'Machine: ZynqMP *KR260*' \
    "Boot-Script-Path: $ubuntu_script" '' "$db_end"; }
# What would flash-kernel itself read from this db file?
fk_field() ( # DB MACHINE FIELD
  FK_ETC_DB=$1 sh -c 'FK_DIR=/usr/share/flash-kernel; . "$FK_DIR/functions"; get_machine_field "$1" "$2"' sh "$2" "$3" )
check_db() { # DB EXPECTED_SCRIPT_PATH
  local m
  for m in "$(tr -d '\0' < "$dt/model")" 'ZynqMP KR260 revB' 'ZynqMP SMK-K26 Rev1/B/A'; do
    [[ $(fk_field "$1" "$m" Boot-Script-Path) == "$2" ]] || die "flash-kernel would not write to $2 for '$m'"
    [[ $(fk_field "$1" "$m" Boot-FIT-Path) == $fw/image.fit ]] || die "flash-kernel FIT path changed for '$m'"
    [[ $(fk_field "$1" "$m" U-Boot-Script-Name) == bootscr.zynqmp.kria ]] || die "flash-kernel script name changed for '$m'"
  done
}

# The files flash-kernel puts into image.fit for a kernel, in the order of the FIT's images.
fit_sources() { # VERSION
  sed -n 's/.*\/incbin\/("\([^"]*\)").*/\1/p' "/usr/share/flash-kernel/its/$(fk_field "$fk_db" "$(tr -d '\0' < "$dt/model")" Boot-ITS-File-Name)" |
    sed "s#@@LINUX_IMAGE_FILE@@#/boot/vmlinuz-$1#; s#@@INITRD_FILE@@#/boot/initrd.img-$1#; s#@@KERNEL_VERSION@@#$1#g"; }
# Which installed Ubuntu kernel is in this FIT?  Compares the data of the kernel and of every
# device tree, not names; a FIT with a changed device tree is not a standard one.
ubuntu_fit_kernel() ( # FIT -> 6.8.0-NNNN-xilinx
  t=$(mktemp) || exit 1; trap 'rm -f -- "$t"' EXIT
  part() { dumpimage -T flat_dt -p "$1" -o "$t" "$2" >/dev/null 2>&1; }
  for k in /boot/vmlinuz-*-xilinx; do
    v=${k#/boot/vmlinuz-}; [[ -d /usr/lib/modules/$v ]] && part 0 "$1" && cmp -s "$k" "$t" || continue
    n=0; good=1
    while read -r f; do if (( n >= 2 )); then part "$n" "$1" && cmp -s "$f" "$t" || good=0; fi; n=$((n+1)); done < <(fit_sources "$v")
    if (( n >= 3 && good )); then echo "$v"; exit 0; fi
  done; exit 1 )
# The FIT names in a boot script; empty for a script that uses none.
script_fits() { grep -ao 'load [^;]*0x10000000 [A-Za-z0-9._-]*\.fit' "$1" | awk '{print $NF}' | sort -u; }

# State before the activation, used by its undo and by rollback-platform.sh.
db_before() { # BACKUP: the db to go back to; keeps edits made since then outside our block
  if cmp -s <(strip_db "$fk_db") <(strip_db "$1/db"); then cat "$1/db"
  elif grep -qF "$db_begin" "$1/db"; then cat "$fk_db"; else strip_db "$fk_db"; fi; }
restore_db() ( t=$(mktemp); trap 'rm -f -- "$t"' EXIT; db_before "$1" > "$t"; [[ -s $t ]]; put_etc_file "$t" "$fk_db" )
restore_ubuntu_script() { if [[ -e $1/boot-ubuntu.scr.uimg ]]; then put_boot_file "$1/boot-ubuntu.scr.uimg" "$ubuntu_script"; else rm -f -- "$ubuntu_script"; fi; }
