#!/usr/bin/env bash
set -euo pipefail
# 08-6-5a-3: fixed collation (SHA256SUMS order).
export LC_ALL=C

if [[ $# -ne 3 ]]; then
    echo "usage: $0 PREPARED_SOURCE BUILD_DIR OUTPUT_DIR" >&2
    exit 2
fi

source_dir=$(realpath "$1")
build_dir=$(realpath "$2")
output_dir=$(realpath "$3")
script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/kernel-identity.sh"

for artifact in arch/arm64/boot/Image arch/arm64/boot/Image.gz System.map \
                Module.symvers vmlinux .config; do
    [[ -s "$build_dir/$artifact" ]] || {
        echo "missing completed build artifact: $artifact" >&2
        exit 1
    }
done
[[ -d "$output_dir/modules-staging/lib/modules/$release" ]] || {
    echo "missing installed module tree for $release" >&2
    exit 1
}
mkdir -p "$output_dir/artifacts" "$output_dir/verification"

cp "$build_dir/arch/arm64/boot/Image" "$output_dir/artifacts/Image"
cp "$build_dir/arch/arm64/boot/Image.gz" "$output_dir/artifacts/Image.gz"
cp "$build_dir/System.map" "$output_dir/artifacts/System.map"
cp "$build_dir/Module.symvers" "$output_dir/artifacts/Module.symvers"
awk '$3 == "vmlinux"' "$build_dir/Module.symvers" > "$build_dir/vmlinux.symvers"
cp "$build_dir/vmlinux.symvers" "$output_dir/artifacts/vmlinux.symvers"
cp "$build_dir/.config" "$output_dir/artifacts/kernel.config"
printf '%s\n' "$release" > "$output_dir/artifacts/kernel.release"

# Consume the complete strings output before selecting the version.  grep -m1
# makes strings receive SIGPIPE under pipefail on this vmlinux.
strings_tmp=$(mktemp "$output_dir/verification/vmlinux-strings.XXXXXX")
trap 'rm -f -- "$strings_tmp"' EXIT
strings "$build_dir/vmlinux" > "$strings_tmp"
[[ -s "$build_dir/include/generated/utsversion.h" ]] || {
    echo "missing generated utsversion.h" >&2
    exit 1
}
uts_version=$(sed -n 's/^#define UTS_VERSION "\(.*\)"$/\1/p' \
    "$build_dir/include/generated/utsversion.h")
[[ -n $uts_version ]] || { echo "invalid generated UTS_VERSION" >&2; exit 1; }
mapfile -t version_strings < <(grep -F "Linux version $release" "$strings_tmp" | \
    grep -F "$uts_version" || true)
[[ ${#version_strings[@]} -eq 1 ]] || {
    echo "expected exactly one Linux banner matching UTS_VERSION, found ${#version_strings[@]}" >&2
    exit 1
}
printf '%s\n' "${version_strings[0]}" > "$output_dir/artifacts/version-string.txt"
rm -f -- "$strings_tmp"
trap - EXIT

"$script_dir/verify-kernel-build.sh" --generate-sha256sums "$source_dir" "$build_dir" "$output_dir"
"$script_dir/verify-module-abi.sh" "$build_dir" "$output_dir/modules-staging" \
    "$output_dir/verification"

echo "KERNEL_BUILD_FINALIZATION_PASS release=$release"
