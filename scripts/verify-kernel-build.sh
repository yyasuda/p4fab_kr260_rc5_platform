#!/usr/bin/env bash
set -euo pipefail
# 08-6-5a-3: fixed collation for every ordered list (SHA256SUMS order).
export LC_ALL=C

# Default (verification): OUTPUT_DIR/artifacts/SHA256SUMS must already exist; it is
# checked and never rewritten.  Any mismatch, missing or extra artifact stops.
# --generate-sha256sums (first creation only, used by finalize-kernel-build.sh):
# writes SHA256SUMS and refuses to replace an existing one.
mode=verify
if [[ ${1-} == --generate-sha256sums ]]; then mode=generate; shift; fi
if [[ $# -ne 3 ]]; then
    echo "usage: $0 [--generate-sha256sums] PREPARED_SOURCE BUILD_DIR OUTPUT_DIR" >&2
    exit 2
fi

source_dir=$(realpath "$1")
build_dir=$(realpath "$2")
output_dir=$(realpath "$3")
script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
platform_dir=$(cd "$script_dir/.." && pwd)
source "$script_dir/kernel-identity.sh"

"$script_dir/verify-patched-source.sh" "$source_dir"
"$script_dir/compare-kernel-config.sh" "$platform_dir/kernel/kernel.config" "$build_dir/.config"
actual_release=$(make -s -C "$source_dir" O="$build_dir" ARCH=arm64 \
    CROSS_COMPILE=aarch64-linux-gnu- KERNELRELEASE="$release" kernelrelease)
[[ "$actual_release" == "$release" ]]
grep -qx 'CONFIG_MODVERSIONS=y' "$build_dir/.config"
grep -qx "CONFIG_LOCALVERSION=\"${release#6.8.0-1035-xilinx}\"" "$build_dir/.config"
grep -qx '# CONFIG_LOCALVERSION_AUTO is not set' "$build_dir/.config"

for artifact in arch/arm64/boot/Image arch/arm64/boot/Image.gz System.map \
                Module.symvers vmlinux; do
    [[ -s "$build_dir/$artifact" ]] || { echo "missing build artifact: $artifact" >&2; exit 1; }
done
awk '$3 == "vmlinux"' "$build_dir/Module.symvers" | cmp - "$output_dir/artifacts/vmlinux.symvers"
file "$build_dir/arch/arm64/boot/Image" | grep -q 'Linux kernel ARM64 boot executable Image'
file "$build_dir/arch/arm64/boot/Image.gz" | grep -q 'gzip compressed data'

cmp "$build_dir/arch/arm64/boot/Image" "$output_dir/artifacts/Image"
cmp "$build_dir/arch/arm64/boot/Image.gz" "$output_dir/artifacts/Image.gz"
cmp "$build_dir/System.map" "$output_dir/artifacts/System.map"
cmp "$build_dir/Module.symvers" "$output_dir/artifacts/Module.symvers"
cmp "$build_dir/.config" "$output_dir/artifacts/kernel.config"
[[ "$(<"$output_dir/artifacts/kernel.release")" == "$release" ]]

grep -q "^Linux version $release (p4fab@kr260) .*#$build_version SMP" "$output_dir/artifacts/version-string.txt"
sums="$output_dir/artifacts/SHA256SUMS"
if [[ $mode == generate ]]; then
    [[ ! -e $sums ]] || { echo "refusing to replace existing artifact SHA256SUMS: $sums" >&2; exit 1; }
    tmp_sums=$(mktemp "$output_dir/artifacts/.SHA256SUMS.XXXXXX")
    (cd "$output_dir/artifacts" && \
        find . -maxdepth 1 -type f ! -name SHA256SUMS ! -name '.SHA256SUMS.*' -printf '%P\0' | \
        sort -z | xargs -0 sha256sum) > "$tmp_sums"
    mv -n -- "$tmp_sums" "$sums"
    [[ ! -e $tmp_sums ]] || { rm -f -- "$tmp_sums"; echo "SHA256SUMS appeared concurrently: $sums" >&2; exit 1; }
    echo "KERNEL_ARTIFACT_SHA256SUMS_CREATED $sums"
else
    [[ -s $sums ]] || { echo "missing artifact SHA256SUMS: $sums" >&2; exit 1; }
    (cd "$output_dir/artifacts" && sha256sum --strict -c SHA256SUMS >/dev/null) || {
        echo "artifact SHA256SUMS verification failed: $sums" >&2; exit 1; }
    listed=$(awk '{ name = substr($0, 67); sub(/^\*/, "", name); print name }' "$sums" | sort)
    [[ -z $(printf '%s\n' "$listed" | uniq -d) ]] || { echo "duplicate entry in artifact SHA256SUMS" >&2; exit 1; }
    present=$(cd "$output_dir/artifacts" && find . -maxdepth 1 -type f ! -name SHA256SUMS -printf '%P\n' | sort)
    [[ $listed == "$present" ]] || {
        echo "artifact SHA256SUMS does not list exactly the present artifacts" >&2
        diff <(printf '%s\n' "$listed") <(printf '%s\n' "$present") >&2 || true
        exit 1; }
    echo "KERNEL_ARTIFACT_SHA256SUMS_VERIFIED $sums"
fi
echo "KERNEL_IDENTITY_PASS release=$release"
