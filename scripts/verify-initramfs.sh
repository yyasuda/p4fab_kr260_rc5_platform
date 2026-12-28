#!/usr/bin/env bash
# Second, independent look at the finished initramfs with Ubuntu's own tool.
set -euo pipefail
export LC_ALL=C
[[ $# == 4 ]] || { echo "usage: $0 INITRAMFS MODULES_STAGING MODULE_SYMVERS REPORT_DIR" >&2; exit 2; }
img=$(realpath "$1"); stage=$(realpath "$2"); symvers=$(realpath "$3"); rep=$4
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); source "$here/kernel-identity.sh"; mkdir -p "$rep"; t=$(mktemp -d); trap 'rm -rf -- "$t"' EXIT
TMPDIR=$t unmkinitramfs "$img" "$t/x"
main=$t/x; [[ -d $t/x/main ]] && main=$t/x/main
ko=$main; [[ -d $t/x/early ]] && ko=$t/x/early
[[ -x $main/init && -s $main/scripts/local && -x $main/usr/sbin/fsck.ext4 ]]
[[ $(find "$t/x" -type d -path '*/usr/lib/modules/*' -prune -printf '%f\n' | sort -u) == "$release" ]] || { echo "foreign module release" >&2; exit 1; }
mapfile -t kos < <(find "$t/x" -name '*.ko*' | sort); [[ ${#kos[@]} == 11 ]] || { echo "module count ${#kos[@]}" >&2; exit 1; }
for f in "${kos[@]}"; do cmp "$f" "$stage/lib/modules/$release/${f#*"/lib/modules/$release/"}"; done
"$here/verify-module-crcs.py" "$symvers" "$ko/usr/lib/modules/$release" "$rep/module-crc.txt" --expected-vermagic "$release SMP preempt mod_unload modversions aarch64" >/dev/null
echo "INITRAMFS_CHECK_PASS modules=11"
