#!/usr/bin/env bash
# Undo activate-platform.sh.  Every step is tried even if another one fails, the result is
# checked, and the command can be repeated.  Reboot only after ROLLBACK_PLATFORM_PASS.
#   ubuntu    boot standard Ubuntu by default, with flash-kernel back to normal
#   previous  boot what was the default before activation; also possible after "ubuntu"
# Both put back the network settings of RC4 to RC5.1 that the activation removed.
# The FIT, modules and kernel overlay of this platform stay; only its own kernel uses them.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); source "$here/common.sh"
[[ $# == 2 && ( $1 == ubuntu || $1 == previous ) ]] || { echo "usage: sudo $0 ubuntu|previous MGMT_IFACE" >&2; exit 2; }
to=$1; iface=$2; need_root; check_management "$iface"
c=$here/platform-contract.env; id=$(get "$c" platform_id); state=$state_root/$id; b=$state/before; prev=$fw/boot.scr.uimg.p4fab-prev
[[ $here == "$base/$id" ]] || die "run the installed copy: $base/$id/rollback-platform.sh"
phase=$(get "$state/state.env" phase)
[[ -d $b && ( $phase == active || $phase == activating || ( $phase == rolled-back && $to == previous ) ) ]] || die "not active"
(cd "$b" && sha256sum --quiet --strict -c SHA256SUMS) || die "the backup is damaged: $b"
# "previous" was standard Ubuntu: use the current Ubuntu script, not the old copy.
was_ubuntu=0; if is_ubuntu_script "$b/boot.scr.uimg"; then was_ubuntu=1; to=ubuntu; fi
new=$(mktemp); trap 'rm -f -- "$new"' EXIT

# Everything that can be checked is checked before the first change.
if [[ $to == ubuntu ]]; then
  src=$new.script; trap 'rm -f -- "$new" "$src"' EXIT
  if is_ubuntu_script "$ubuntu_script"; then cp "$ubuntu_script" "$src"; elif is_ubuntu_script "$live_script"; then cp "$live_script" "$src"; else die "no Ubuntu boot script; run $here/prepare-ubuntu-boot.sh"; fi
  kv=$(ubuntu_fit_kernel "$fw/image.fit") || die "image.fit holds no installed Ubuntu kernel; run flash-kernel first (it does not touch the P4Fab boot)"
  strip_db "$fk_db" > "$new"; check_db "$new" "$live_script"
else
  src=$b/boot.scr.uimg; db_before "$b" > "$new"; [[ -s $new ]] || die "no flash-kernel db"
  for f in $(script_fits "$src"); do [[ $f == image.fit || -s $fw/$f ]] || die "the previous boot script needs $fw/$f"; done
fi
trap '' INT TERM; set +e
try "default boot script" put_boot_file "$src" "$live_script"      # boot path first, then flash-kernel
try "flash-kernel db" put_etc_file "$new" "$fk_db"
try "old network settings" old_restore "$b"
if [[ $to == ubuntu ]]; then try "current link" put_link none "$base/current"; else try "current link" put_link "$(<"$b/current")" "$base/current"; fi
sync
expect "default boot script" "$(sha "$live_script")" "$(sha "$src")"; expect "flash-kernel db" "$(sha "$fk_db")" "$(sha "$new")"
expect "current link" "$(link_or_none "$base/current")" "$([[ $to == ubuntu ]] && echo none || cat "$b/current")"; old_check "$b"
if (( steps_failed || not_ok )); then echo "ROLLBACK_PLATFORM_FAIL see above; do not reboot.  Repair the cause and run the same command again" >&2; exit 1; fi
# Copies that only the activation needed; the script of an earlier P4Fab stays until "previous".
if (( was_ubuntu )) || [[ $to == previous ]]; then rm -f -- "$prev"; [[ ! -e $b/boot.scr.uimg.p4fab-prev ]] || try "older script copy" put_boot_file "$b/boot.scr.uimg.p4fab-prev" "$prev"; fi
if [[ $to == ubuntu && ! -e $b/boot-ubuntu.scr.uimg ]]; then rm -f -- "$ubuntu_script" "$ubuntu_script.bak"; fi      # .bak is made by flash-kernel
if (( was_ubuntu )) || [[ $to == previous ]]; then mv -- "$b" "$state/rolled-back.$(date +%s)"; fi
set_phase rolled-back; sync
if [[ $to == ubuntu ]]; then echo "standard Ubuntu kernel in image.fit: $kv"
elif ! grep -qF "$db_begin" "$fk_db"; then echo "WARNING: flash-kernel writes $live_script again, as before activation" >&2; fi
echo "ROLLBACK_PLATFORM_PASS default=$to (takes effect at the next boot)"
