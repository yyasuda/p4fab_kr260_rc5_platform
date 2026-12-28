#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
    echo "usage: $0 PATCHED_SOURCE_DIR [IDENTITY_OUTPUT]" >&2
    exit 2
fi

source_dir=$(realpath "$1")
identity_output=${2:-}
platform_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
source "$platform_dir/scripts/kernel-identity.sh"

check_file() {
    local path=$1 expected=$2 actual
    [[ -f "$source_dir/$path" ]] || { echo "missing patched file: $path" >&2; exit 1; }
    actual=$(sha256sum "$source_dir/$path" | awk '{print $1}')
    [[ "$actual" == "$expected" ]] || {
        echo "patched source mismatch: $path" >&2
        echo "expected=$expected actual=$actual" >&2
        exit 1
    }
    printf '%s  %s\n' "$actual" "$path"
}

records=$(
    check_file drivers/net/ethernet/cadence/macb.h 9615950f185d987a2fc9660286cbad74baddd57c58f261f030072f0f4f1398b7
    check_file drivers/net/ethernet/cadence/macb_main.c 27567bcb99de893b924492c7e44e67c0d6721582026302a088dc67e4c483b86f
    check_file Documentation/devicetree/bindings/net/cdns,macb.yaml de46848d6928668b8ada4349fbd9e25f83c1af05193a8526697daf0d257314f3
)

config_path="$source_dir/.config"
if [[ ! -f "$config_path" ]]; then
    config_path="$platform_dir/kernel/kernel.config"
fi
config_hash=$(sha256sum "$config_path" | awk '{print $1}')
[[ "$config_hash" == "$(kernel_identity config_sha256)" ]] || {
    echo "kernel config mismatch" >&2
    exit 1
}
patch_hash=$(sha256sum "$platform_dir/kernel/patches/0001-net-macb-p4fab-external-fifo-management.patch" | awk '{print $1}')
[[ "$patch_hash" == "$(kernel_identity patch_sha256)" ]]

printf '%s\n' "$records"
echo "$config_hash  .config"
if [[ -n "$identity_output" ]]; then
    {
        echo "source_package=linux-xilinx"
        echo "source_version=6.8.0-1035.36"
        echo "source_dsc_sha256=cb159c18afb50cc4f0e4004362160987a6045ef0e9b702adf8a5bc0cdb7c1318"
        echo "source_orig_sha256=26512115972bdf017a4ac826cc7d3e9b0ba397d4f85cd330e4e4ff54c78061c8"
        echo "source_diff_sha256=572c213728c2a81ce5d0c69fb1146719f927a5858ce0ddab16eba76f6d09a5ca"
        echo "unified_patch_sha256=$patch_hash"
        printf '%s\n' "$records"
        echo "$config_hash  .config"
    } > "$identity_output"
fi
echo "PATCHED_SOURCE_PASS"
