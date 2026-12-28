#!/usr/bin/env bash
# Copy kernel-overlay/ and put the kernel release name into its conditions.
set -euo pipefail
export LC_ALL=C
[[ $# == 1 ]] || { echo "usage: $0 OUTPUT_DIR" >&2; exit 2; }
here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd); source "$here/scripts/kernel-identity.sh"
[[ ! -e $1 ]] || { echo "refusing to overwrite: $1" >&2; exit 1; }
cp -r "$here/kernel-overlay" "$1"
find "$1" -type f -exec sed -i "s/@KERNEL_RELEASE@/$release/" {} +
"$here/scripts/verify-kernel-overlay.sh" "$1" "$release"
