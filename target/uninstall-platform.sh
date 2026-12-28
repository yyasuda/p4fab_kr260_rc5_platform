#!/usr/bin/env bash
# Undo install-platform.sh, for a platform that is not the default boot: remove its files and
# its modules.  Run it from standard Ubuntu or another P4Fab.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); source "$here/common.sh"
[[ $# == 0 ]] || { echo "usage: sudo $0   (run the copy in $base/ID/)" >&2; exit 2; }
need_root; c=$here/platform-contract.env; id=$(get "$c" platform_id); state=$state_root/$id
[[ $here == "$base/$id" ]] || die "run the installed copy: $base/$id/uninstall-platform.sh"
[[ $(get "$state/state.env" phase) =~ ^(installed|rolled-back)$ ]] || die "this platform is the default boot; run rollback-platform.sh first"
fit=$fw/$(get "$c" fit_name); script=$fw/$(get "$c" boot_script_name)
live=$(sha "$live_script"); [[ $live =~ ^[0-9a-f]{64}$ ]] || die "cannot read $live_script"
[[ $live != $(get "$c" boot_script_sha256) ]] || die "the default boot script is still this platform's"
[[ $(readlink "$base/current" 2>/dev/null || true) != "$id" ]] || die "$base/current still points to this platform"
running=$(od -An -v -tx1 /sys/kernel/notes | tr -d ' \n')
[[ $running != *"$(get "$c" kernel_build_id)"* ]] || die "this platform is running; boot another system first"
use_release "$c"; mode=$(get "$state/state.env" modules); [[ $mode == new || $mode == same ]] || die "unknown module state: $mode"
# Modules are only deleted when no other installed platform and no running kernel uses them.
users=$(module_users "$id")
if [[ -n $users ]]; then
  if [[ $mode == new ]]; then o=$(head -1 <<< "$users"); sed -i 's/^modules=.*/modules=new/' "$state_root/$o/state.env"; sync -f "$state_root/$o/state.env"; fi      # it deletes them
  echo "the modules stay for another installed platform: ${users//$'\n'/ }"
elif [[ $mode == new ]]; then
  [[ $(</proc/sys/kernel/osrelease) != "$release" ]] || die "a $release kernel is running and uses these modules; boot another system first"
  rm -rf -- "$target"
else echo "the modules stay; they were there before the installation: $target"; fi
if settings_needed "$state"; then echo "the kernel overlay stays for another installed platform"; else remove_settings "$here/kernel-overlay"; fi
rm -f -- "$fit" "$script"; rm -rf -- "$state" "$base/$id"; rmdir --ignore-fail-on-non-empty -- "$state_root" "$base"; sync
echo "UNINSTALL_PLATFORM_PASS id=$id modules=$mode"
