#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 2 ]]; then
    echo "usage: $0 SOURCE_PACKAGE_DIR OUTPUT_SOURCE_DIR" >&2
    exit 2
fi

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
platform_dir=$(cd "$script_dir/.." && pwd)
input_dir=$(realpath "$1")
output_dir=$2

[[ ! -e "$output_dir" ]] || { echo "refusing to overwrite: $output_dir" >&2; exit 1; }
command -v dpkg-source >/dev/null
command -v patch >/dev/null

"$script_dir/verify-source.sh" "$input_dir"
mkdir -p "$(dirname "$output_dir")"
dpkg-source -x "$input_dir/linux-xilinx_6.8.0-1035.36.dsc" "$output_dir"

check_clean() {
    local path=$1 expected=$2 actual
    actual=$(sha256sum "$output_dir/$path" | awk '{print $1}')
    [[ "$actual" == "$expected" ]] || {
        echo "clean source mismatch before patch: $path" >&2
        exit 1
    }
}
check_clean drivers/net/ethernet/cadence/macb.h 8ddb34333a78cef659d89edfc5fdc5241ef221f8d7e1f476d83b9ca79125935a
check_clean drivers/net/ethernet/cadence/macb_main.c 5b7f03c49d85cbfe8a52426ea352c291f9b1fb88dd3ccfc6744a25af366379d5
check_clean Documentation/devicetree/bindings/net/cdns,macb.yaml 24e307bc4bc4887a22e962ed968405a2a8da1d45931f8e767023838da9a83ff6

patch -d "$output_dir" -p1 --forward --batch \
    < "$platform_dir/kernel/patches/0001-net-macb-p4fab-external-fifo-management.patch"
cp "$platform_dir/kernel/kernel.config" "$output_dir/.config"
"$script_dir/verify-patched-source.sh" "$output_dir" "$output_dir/P4FAB_SOURCE_IDENTITY"

echo "SOURCE_PREPARATION_PASS output=$(realpath "$output_dir")"
