#!/usr/bin/env bash
# Only for a KR260 whose default boot is already an older P4Fab: make image.fit and
# boot-ubuntu.scr.uimg the standard Ubuntu ones, without touching boot.scr.uimg.
# flash-kernel itself makes both files, in a temporary directory; they are compared with the
# installed kernel, initrd and device trees before they are put in place.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); source "$here/common.sh"
[[ $# == 0 ]] || { echo "usage: sudo $0" >&2; exit 2; }
need_root; is_kr260 || die "this is not a KR260"
[[ $(findmnt -no FSTYPE "$fw") == vfat ]] || die "$fw is not the mounted boot partition"
for t in flash-kernel linux-version dumpimage dpkg-query; do command -v "$t" >/dev/null || die "missing command: $t"; done
! is_ubuntu_script "$live_script" || die "not needed: the default boot is standard Ubuntu and flash-kernel maintains it"
! grep -qF "$db_begin" "$fk_db" || die "not needed: flash-kernel is already redirected; run flash-kernel"
# The kernel that flash-kernel will take: the newest one with an exact Ubuntu release name.
kv=$(linux-version list | grep -Ex '[0-9]+\.[0-9]+\.[0-9]+-[0-9]+-xilinx' | linux-version sort | tail -1)
[[ -n $kv ]] || die "no Ubuntu kernel is installed"
[[ $(dpkg-query -W -f '${db:Status-Status}' "linux-image-$kv") == installed ]] || die "linux-image-$kv is not installed"
[[ -s /boot/vmlinuz-$kv && -s /boot/initrd.img-$kv && -d /usr/lib/modules/$kv ]] || die "files of $kv are missing"
diff=$(dpkg --verify "linux-image-$kv" "linux-modules-$kv") || true; [[ -z $diff ]] || die "files of $kv were changed: $diff"
need=$(( $(stat -c %s "/boot/vmlinuz-$kv") + $(stat -c %s "/boot/initrd.img-$kv") + 5000000 )); old=$(stat -c %s "$fw/image.fit" 2>/dev/null || echo 0)
(( $(df -B1 --output=avail "$fw" | tail -1) >= need + old + 20000000 )) || die "not enough space on $fw"
(( $(df -B1 --output=avail /var/tmp | tail -1) >= 2 * need + 200000000 )) || die "not enough space on /var/tmp"

t=$(mktemp -d /var/tmp/p4fab-ubuntu-boot.XXXXXX); changed=0; saved=
live=$(sha "$live_script"); fit0=$(sha_or_none "$fw/image.fit"); scr0=$(sha_or_none "$ubuntu_script")
undo() {
  rc=$?; trap - EXIT; trap '' INT TERM
  if (( rc && changed )); then
    set +e; echo "failed; undoing" >&2
    for f in image.fit boot-ubuntu.scr.uimg; do
      if [[ -e $t/old/$f ]]; then try "$f" put_boot_file "$t/old/$f" "$fw/$f"; else try "$f" rm -f -- "$fw/$f"; fi; done
    expect image.fit "$(sha_or_none "$fw/image.fit")" "$fit0"; expect boot-ubuntu.scr.uimg "$(sha_or_none "$ubuntu_script")" "$scr0"; expect boot.scr.uimg "$(sha "$live_script")" "$live"
    if (( steps_failed || not_ok )); then echo "UNDO_FAIL see above; the old files are in $t/old" >&2; exit "$rc"; fi
    [[ -z $saved ]] || rm -f -- "$saved"; echo "UNDO_PASS everything is as before" >&2
  fi
  rm -rf -- "$t"; exit "$rc"
}
trap undo EXIT; trap 'exit 130' INT TERM
mkdir "$t/new" "$t/old"
{ strip_db "$fk_db"; printf '%s\n' '' 'Machine: ZynqMP SMK-K26 Rev1/B/A' 'Machine: ZynqMP *K26*' 'Machine: ZynqMP *KR260*' "Boot-Script-Path: $t/new/boot.scr.uimg" "Boot-FIT-Path: $t/new/image.fit"; } > "$t/db"
m=$(tr -d '\0' < "$dt/model")
[[ $(fk_field "$t/db" "$m" Boot-Script-Path) == "$t/new/boot.scr.uimg" && $(fk_field "$t/db" "$m" Boot-FIT-Path) == "$t/new/image.fit" ]] || die "flash-kernel would not write to the temporary directory"
FK_ETC_DB=$t/db flash-kernel || die "flash-kernel failed"
[[ $(sha "$live_script") == "$live" && $(sha_or_none "$fw/image.fit") == "$fit0" ]] || die "flash-kernel wrote outside the temporary directory"
# Compare every part of the FIT with the installed file it must come from.
n=0; while read -r f; do
  dumpimage -T flat_dt -p "$n" -o "$t/part" "$t/new/image.fit" >/dev/null && cmp "$f" "$t/part" || die "image.fit part $n is not $f"
  echo "PASS image.fit part $n = $f"; n=$((n+1))
done < <(fit_sources "$kv")
(( n >= 3 )) || die "image.fit has only $n parts"
is_ubuntu_script "$t/new/boot.scr.uimg" || die "flash-kernel made no Ubuntu boot script"
[[ $(script_fits "$t/new/boot.scr.uimg") == image.fit ]] || die "the Ubuntu boot script does not load image.fit"
for f in image.fit boot-ubuntu.scr.uimg; do [[ ! -e $fw/$f ]] || { cp "$fw/$f" "$t/old/$f"; cmp "$fw/$f" "$t/old/$f"; }; done
if [[ $fit0 != none ]] && ! ubuntu_fit_kernel "$fw/image.fit" >/dev/null; then   # not made by flash-kernel
  keep=$fw/image.fit.p4fab-before-${fit0:0:8}
  if [[ -e $keep ]]; then [[ $(sha "$keep") == "$fit0" ]] || die "exists with other contents: $keep"; else changed=1; saved=$keep; put_boot_file "$t/old/image.fit" "$keep"; fi
  echo "the old image.fit is kept as $keep"
fi
changed=1; put_boot_file "$t/new/image.fit" "$fw/image.fit"; put_boot_file "$t/new/boot.scr.uimg" "$ubuntu_script"
[[ $(sha "$fw/image.fit") == $(sha "$t/new/image.fit") && $(sha "$ubuntu_script") == $(sha "$t/new/boot.scr.uimg") && $(sha "$live_script") == "$live" ]] || die "files differ after writing"
[[ $(ubuntu_fit_kernel "$fw/image.fit") == "$kv" ]] || die "image.fit does not hold $kv"
sync; echo "PREPARE_UBUNTU_BOOT_PASS kernel=$kv image.fit=$(sha "$fw/image.fit")"
echo "The default boot is unchanged.  Test it once: stop autoboot on the UART and run"
echo "  setenv boot_scripts boot-ubuntu.scr.uimg; run bootcmd"
