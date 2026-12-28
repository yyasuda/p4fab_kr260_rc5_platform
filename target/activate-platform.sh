#!/usr/bin/env bash
# Step 3: make P4Fab the default boot.  Only after a one-shot boot of this very platform
# passes every check.  flash-kernel keeps updating the Ubuntu kernel and FIT, but writes
# its boot script to boot-ubuntu.scr.uimg from now on.  image.fit is not touched here.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); source "$here/common.sh"
[[ $# == 1 ]] || { echo "usage: sudo $0 MGMT_IFACE   (run the copy in $base/ID/)" >&2; exit 2; }
iface=$1; need_root; check_management "$iface"
c=$here/platform-contract.env; id=$(get "$c" platform_id); state=$state_root/$id; prev=$fw/boot.scr.uimg.p4fab-prev
[[ $here == "$base/$id" ]] || die "run the installed copy: $base/$id/activate-platform.sh"
phase=$(get "$state/state.env" phase)
[[ $phase != activating ]] || die "an earlier activation was interrupted; run rollback-platform.sh previous first"
[[ $phase =~ ^(installed|rolled-back)$ ]] || die "not in the installed state"
systemctl start p4fab-kernel-log.service || die "the kernel log could not be recorded: journalctl -u p4fab-kernel-log"
"$here/check-platform.py" --dir "$here" --stage running --mgmt-iface "$iface" || die "this platform is not running correctly"
# Standard Ubuntu must stay bootable: a script that flash-kernel made, and a FIT with an installed kernel.
if is_ubuntu_script "$live_script"; then ubuntu_from=$live_script; fix="run flash-kernel"
else ubuntu_from=$ubuntu_script; fix="run $here/prepare-ubuntu-boot.sh"; fi
[[ -s $ubuntu_from ]] && is_ubuntu_script "$ubuntu_from" || die "no usable Ubuntu boot script; $fix"
kv=$(ubuntu_fit_kernel "$fw/image.fit") || die "image.fit holds no installed Ubuntu kernel; $fix"

p=$(old_problem); [[ -z $p ]] || die "not as RC4 to RC5.1 installed it, so it may be yours: $p; restore the original or move it away, then run this again"

# Complete backup first; it only gets its final name when it is complete.
b=$state/before; [[ ! -e $b ]] || mv -- "$b" "$state/rolled-back.$(date +%s)"      # left by "rollback ubuntu"
rm -rf -- "$b.new"; mkdir -m 0700 "$b.new"
cp "$live_script" "$b.new/boot.scr.uimg"; cp "$fk_db" "$b.new/db"
[[ ! -e $ubuntu_script ]] || cp "$ubuntu_script" "$b.new/boot-ubuntu.scr.uimg"
[[ ! -e $prev ]] || cp "$prev" "$b.new/boot.scr.uimg.p4fab-prev"
link_or_none "$base/current" > "$b.new/current"; old_save "$b.new"
(cd "$b.new" && sha256sum -- * > SHA256SUMS); fit_sha=$(sha "$fw/image.fit"); sync
undo() {
  rc=$?; trap - EXIT; trap '' INT TERM; (( rc )) || exit 0
  set +e; echo "activation failed; undoing" >&2
  if [[ -d $b ]]; then
    try "default boot script" put_boot_file "$b/boot.scr.uimg" "$live_script"
    try "flash-kernel db" put_etc_file "$b/db" "$fk_db"
    try "Ubuntu boot script" restore_ubuntu_script "$b"
    try "old network settings" old_restore "$b"
    try "current link" put_link "$(<"$b/current")" "$base/current"
    if [[ -e $b/boot.scr.uimg.p4fab-prev ]]; then try "older script copy" put_boot_file "$b/boot.scr.uimg.p4fab-prev" "$prev"; else try "older script copy" rm -f -- "$prev"; fi
    sync
    expect "default boot script" "$(sha "$live_script")" "$(sha "$b/boot.scr.uimg")"; expect "flash-kernel db" "$(sha "$fk_db")" "$(sha "$b/db")"
    expect "Ubuntu boot script" "$(sha_or_none "$ubuntu_script")" "$(sha_or_none "$b/boot-ubuntu.scr.uimg")"
    expect "current link" "$(link_or_none "$base/current")" "$(<"$b/current")"; old_check "$b"
  fi
  expect "image.fit" "$(sha "$fw/image.fit")" "$fit_sha"
  if (( steps_failed == 0 && not_ok == 0 )); then
    [[ ! -d $b ]] || mv -- "$b" "$state/failed-activation.$(date +%s)"; rm -rf -- "$b.new"; set_phase "$phase"
    echo "UNDO_PASS everything is as before" >&2
  else echo "UNDO_FAIL see above; do not reboot.  The backup is $b; repair the cause and run rollback-platform.sh previous $iface" >&2; fi
  exit "$rc"
}
trap undo EXIT; trap 'exit 130' INT TERM
mv -- "$b.new" "$b"; set_phase activating

# 1. Redirect flash-kernel; check the new file with flash-kernel's own parser first.
new=$b/db.redirected; { strip_db "$fk_db"; db_block; } > "$new"
check_db "$new" "$ubuntu_script"; put_etc_file "$new" "$fk_db"
# 2. Have the standard script under its new name.
[[ $ubuntu_from == "$ubuntu_script" ]] || put_boot_file "$live_script" "$ubuntu_script"
# 3. The kernel overlay is in effect since this boot; the old settings for eth0/eth1 go.
old_retire
# 4. Switch.
put_boot_file "$b/boot.scr.uimg" "$prev"
put_boot_file "$fw/$(get "$c" boot_script_name)" "$live_script"
put_link "$id" "$base/current"
"$here/check-platform.py" --dir "$here" --stage active --mgmt-iface "$iface" || die "check after activation"
check_db "$fk_db" "$ubuntu_script"; is_ubuntu_script "$ubuntu_script" || die "$ubuntu_script is not the Ubuntu script"
[[ $(sha "$fw/image.fit") == "$fit_sha" ]] || die "image.fit changed"
set_phase active; sync; trap - EXIT INT TERM
echo "ACTIVATE_PLATFORM_PASS id=$id ubuntu_kernel=$kv"
echo "Ubuntu once: stop autoboot and run  setenv boot_scripts boot-ubuntu.scr.uimg; run bootcmd"
