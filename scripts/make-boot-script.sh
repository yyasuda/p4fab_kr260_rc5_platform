#!/usr/bin/env bash
# Generate the P4Fab boot script for one FIT.  Only the three @@P4FAB_FIT@@ marks of
# boot/boot-conf1.cmd are replaced.  Nothing is written to a target device.
set -euo pipefail
export LC_ALL=C
[[ $# == 3 ]] || { echo "usage: $0 FIT_NAME OUTPUT_CMD OUTPUT_UIMG" >&2; exit 2; }
fit_name=$1; cmd=$2; out=$3
here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd); src=$here/boot/boot-conf1.cmd
[[ $fit_name =~ ^[A-Za-z0-9._-]+\.fit$ ]] || { echo "FIT_NAME must be a plain file name ending in .fit" >&2; exit 2; }
[[ ! -e $cmd && ! -e $out ]] || { echo "refusing to overwrite the boot script" >&2; exit 1; }
[[ $(grep -c '@@P4FAB_FIT@@' "$src") == 3 ]] || { echo "boot-conf1.cmd must name the FIT 3 times" >&2; exit 1; }
# The GEM2 initialization must be the reviewed block, unchanged.
python3 -I - "$src" "$here/boot/gem2-init.cmd" <<'P' || { echo "GEM2 initialization block differs from gem2-init.cmd" >&2; exit 1; }
import sys
sys.exit(0 if open(sys.argv[1]).read().count(open(sys.argv[2]).read().strip("\n")) == 1 else 1)
P
sed "s/@@P4FAB_FIT@@/$fit_name/g" "$src" > "$cmd"
[[ $(grep -c -F "$fit_name" "$cmd") == 3 ]] && ! grep -q '@@P4FAB' "$cmd" || { echo "FIT name substitution failed" >&2; exit 1; }
SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH:-1792149683} mkimage -C none -A arm64 -T script -n "P4Fab platform boot" -d "$cmd" "$out" >/dev/null
"$here/scripts/check-boot-images.py" script "$out" "$cmd" 22 >/dev/null
echo "BOOT_SCRIPT_PASS $out"
