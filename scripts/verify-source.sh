#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
    echo "usage: $0 SOURCE_PACKAGE_DIR" >&2
    exit 2
fi

input_dir=$(realpath "$1")
platform_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
manifest="$platform_dir/kernel/source-inputs.sha256"

while read -r expected name; do
    [[ -n "$expected" && "${expected:0:1}" != "#" ]] || continue
    file="$input_dir/$name"
    [[ -f "$file" ]] || { echo "missing source input: $file" >&2; exit 1; }
    actual=$(sha256sum "$file" | awk '{print $1}')
    [[ "$actual" == "$expected" ]] || {
        echo "source hash mismatch: $name" >&2
        echo "expected=$expected actual=$actual" >&2
        exit 1
    }
done < "$manifest"

dsc="$input_dir/linux-xilinx_6.8.0-1035.36.dsc"
grep -qx 'Source: linux-xilinx' "$dsc"
grep -qx 'Version: 6.8.0-1035.36' "$dsc"

echo "SOURCE_INPUTS_PASS source=linux-xilinx version=6.8.0-1035.36"
