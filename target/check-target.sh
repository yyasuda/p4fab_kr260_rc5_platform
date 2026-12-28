#!/usr/bin/env bash
# Read-only: can this KR260 take the platform?  usage: check-target.sh RELEASE_DIR MGMT_IFACE
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); source "$here/common.sh"
[[ $# == 2 ]] || { echo "usage: sudo $0 RELEASE_DIR MGMT_IFACE" >&2; exit 2; }
rel=$(realpath "$1"); c=$rel/platform-contract.env
need_root; use_release "$c"
for t in flash-kernel depmod modinfo zstd python3 nmcli awk tar dumpimage; do command -v "$t" >/dev/null || die "missing command: $t"; done
(cd "$rel" && sha256sum --strict --quiet -c SHA256SUMS) || die "release files are damaged"
[[ $(get "$c" contract_version) == 1 ]] || die "unsupported contract version"
grep -qx 'ID=ubuntu' /etc/os-release && grep -qx 'VERSION_ID="24.04"' /etc/os-release || die "Ubuntu 24.04 is required"
is_kr260 || die "this is not a KR260"
[[ $(findmnt -no FSTYPE "$fw") == vfat ]] || die "$fw is not the mounted boot partition"
check_management "$2"
systemctl is-active --quiet NetworkManager.service || die "NetworkManager is not active"
[[ -s $fw/image.fit && -s $live_script ]] || die "the standard Ubuntu boot files are missing"
# Room for our FIT, and afterwards for flash-kernel's temporary copy of a new image.fit.
fit=$(stat -c %s "$rel/$(get "$c" fit_name)"); std=$(stat -c %s "$fw/image.fit"); free=$(df -B1 --output=avail "$fw" | tail -1)
[[ -e $fw/$(get "$c" fit_name) ]] && fit=0
(( free >= fit + 2 * std + 20000000 )) || die "$fw: $free bytes free, $(( fit + 2 * std + 20000000 )) needed"
mod=$(get "$c" modules_unpacked_bytes); free=$(df -B1 --output=avail /usr/lib/modules | tail -1)
(( free >= mod + mod / 2 + 200000000 )) || die "/: $free bytes free, $(( mod + mod / 2 + 200000000 )) needed"
check_settings "$rel/kernel-overlay"; report_user_settings "$rel/kernel-overlay"
echo "CHECK_TARGET_PASS id=$(get "$c" platform_id) running=$(uname -r)"
