#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 3 ]]; then
    echo "usage: $0 BUILD_DIR MODULES_STAGING VERIFICATION_DIR" >&2
    exit 2
fi

build_dir=$(realpath "$1")
stage_dir=$(realpath "$2")
verification_dir=$3
script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/kernel-identity.sh"
module_tree="$stage_dir/lib/modules/$release"
expected_vermagic="$release SMP preempt mod_unload modversions aarch64"

[[ -d "$module_tree" ]] || { echo "missing module tree: $module_tree" >&2; exit 1; }
mkdir -p "$verification_dir"

module_count=$(find "$module_tree" -type f -name '*.ko*' -printf '.\n' | wc -l)
[[ "$module_count" -eq "$(kernel_identity module_count)" ]] || { echo "module count mismatch: $module_count" >&2; exit 1; }

"$script_dir/verify-module-crcs.py" "$build_dir/Module.symvers" "$module_tree" \
    "$verification_dir/module-crc-vermagic.txt" \
    --expected-vermagic "$expected_vermagic"

# -n: a check must not rewrite the index files of the tree it checks.
depmod -n -e -F "$build_dir/System.map" -b "$stage_dir" "$release" \
    2>&1 >/dev/null | tee "$verification_dir/depmod-errors.txt" >&2
[[ ! -s "$verification_dir/depmod-errors.txt" ]]

layout=$(awk '$2 == "module_layout" { print $1 }' "$build_dir/Module.symvers")
[[ "$layout" == "$(kernel_identity module_layout_crc)" ]]
vmlinux_symvers_sha=$(awk '$3 == "vmlinux"' "$build_dir/Module.symvers" | sha256sum | awk '{print $1}')
[[ "$vmlinux_symvers_sha" == "$(kernel_identity vmlinux_symvers_sha256)" ]]

{
    echo "kernel_release=$release"
    echo "module_count=$module_count"
    echo "expected_vermagic=$expected_vermagic"
    echo "module_layout_crc=$layout"
    echo "vmlinux_symvers_sha256=$vmlinux_symvers_sha"
    echo "depmod_errors=0"
} > "$verification_dir/abi-summary.txt"

echo "MODULE_ABI_PASS modules=$module_count module_layout=$layout"
