#!/usr/bin/env bash
# Step 1: add the P4Fab files beside the standard Ubuntu ones.  What the KR260 boots by
# default does not change.  Works on a KR260 that has never had P4Fab, and beside RC4 to RC5.1:
# their kernel has another name, so their modules, FIT and settings are not touched.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); source "$here/common.sh"
[[ $# == 2 ]] || { echo "usage: sudo $0 RELEASE_DIR MGMT_IFACE" >&2; exit 2; }
rel=$(realpath "$1")
"$here/check-target.sh" "$rel" "$2"
c=$rel/platform-contract.env; id=$(get "$c" platform_id); inst=$base/$id; state=$state_root/$id
[[ $id =~ ^[A-Za-z0-9._-]+$ ]] || die "bad platform id"
[[ ! -e $inst && ! -e $state ]] || die "already installed: $id"
fit=$fw/$(get "$c" fit_name); script=$fw/$(get "$c" boot_script_name); use_release "$c"
[[ ! -e $fit && ! -e $script ]] || die "a file with the new name already exists in $fw"
default_before=$(sha "$live_script")
check_settings "$rel/kernel-overlay"; added=$(settings_absent "$rel/kernel-overlay"); settings=0
stage=; swapped=0; mode=new
undo() {
  rc=$?; trap - EXIT; trap '' INT TERM; (( rc )) || exit 0
  set +e; echo "install failed; undoing" >&2      # go on with the rest if one step fails
  rm -f -- "$fit" "$script" "$fit.p4fab-new" "$script.p4fab-new"; rm -rf -- "$inst" "$state"
  (( ! settings )) || remove_settings "$rel/kernel-overlay" "$added"
  (( ! swapped )) || rm -rf -- "$target"
  [[ -n $stage ]] && rm -rf -- "$stage"
  sync; good=1
  for f in "$fit" "$script" "$inst" "$state"; do [[ ! -e $f ]] || { echo "still there: $f" >&2; good=0; }; done
  [[ $mode == same || ! -e $target ]] || { echo "still there: $target" >&2; good=0; }
  left=$(comm -13 <(settings_absent "$rel/kernel-overlay" | sort) <(sort <<< "$added") | grep .) && { echo "settings still there: $left" >&2; good=0; }
  [[ $(sha "$live_script") == "$default_before" ]] || { echo "default boot script changed" >&2; good=0; }
  if (( good )); then echo "UNDO_PASS everything is as before" >&2; else echo "UNDO_FAIL see above; do not reboot before this is repaired" >&2; fi
  exit "$rc"
}
trap undo EXIT; trap 'exit 130' INT TERM

if [[ -e $target ]]; then
  mode=same      # before any die: the undo must not touch it
  if [[ $(tree_sha "$target") != $(get "$c" module_tree_sha256) ]]; then
    users=$(module_users "$id" | tr '\n' ' '); die "$target holds modules of another build with the same kernel name; uninstall that platform first${users:+: $users}"; fi
fi
if [[ $mode != same ]]; then
  stage=$(mktemp -d /usr/lib/modules/.p4fab-stage.XXXXXX)
  tar --zstd --same-owner -xf "$rel/modules.tar.zst" -C "$stage"
  new=$stage/lib/modules/$release
  [[ $(find "$new" -name '*.ko' | wc -l) == $(get "$c" module_count) ]] || die "module count"
  [[ $(tree_sha "$new") == $(get "$c" module_tree_sha256) ]] || die "module contents"
  err=$(depmod -e -F "$rel/System.map" -b "$stage" "$release" 2>&1) || die "depmod failed: $err"
  [[ -z $err ]] || die "depmod: $err"
  swapped=1
  chmod 0755 "$new"; mv -- "$new" "$target"; rm -rf -- "$stage"; stage=
  depmod "$release"
fi
put_boot_file "$rel/$(get "$c" fit_name)" "$fit"
put_boot_file "$rel/$(get "$c" boot_script_name)" "$script"
mkdir -p "$inst" "$state"
cp -r "$here/." "$inst/"; cp -r "$rel/kernel-overlay" "$inst/"
cp "$c" "$rel/hardware-abi.env" "$rel/csr-register-layout.tsv" "$inst/"
chown -R 0:0 "$inst"; chmod 0755 "$inst"
settings=1; put_settings "$inst/kernel-overlay"
[[ $(sha "$live_script") == "$default_before" ]] || die "the default boot script changed during installation"
{ echo "platform_id=$id"; echo "modules=$mode"; echo "phase=installed"; } > "$state/state.env"
sync
"$inst/check-platform.py" --dir "$inst" --stage installed || die "the installed files do not match the contract"
trap - EXIT INT TERM
echo "INSTALL_PLATFORM_PASS id=$id modules=$mode"
echo "The default boot is unchanged.  One-shot test: stop autoboot on the UART and run"
echo "  setenv boot_scripts $(get "$c" boot_script_name); run bootcmd"
