#!/usr/bin/env bash
# Build one release directory.  Needs no FPGA artifact, XSA, Vivado, VNP4, P4Runtime
# Server or runtime manifest; the FPGA side checks itself against platform-contract.env.
set -euo pipefail
export LC_ALL=C SOURCE_DATE_EPOCH=1792149683
[[ $# == 6 ]] || { echo "usage: $0 PREPARED_SOURCE KERNEL_BUILD_DIR KERNEL_OUTPUT BASE_INITRD LAYOUT(single|split) OUTPUT_DIR" >&2; exit 2; }
src=$(realpath "$1"); build=$(realpath "$2"); kernel=$(realpath "$3"); base=$(realpath "$4"); layout=$5; out=$(realpath -m "$6")
here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd); s=$here/scripts; source "$s/kernel-identity.sh"
[[ ! -e $out ]] || { echo "refusing to overwrite output: $out" >&2; exit 1; }
rel=$out/release; work=$out/work; ver=$out/verification; mkdir -p "$rel" "$work" "$ver"

"$here/abi/verify-hardware-abi.sh" "$here/abi/hardware-abi.env" "$ver/hardware-abi.txt" >/dev/null
"$s/verify-kernel-build.sh" "$src" "$build" "$kernel" > "$ver/kernel-build.txt"
"$s/verify-module-abi.sh" "$build" "$kernel/modules-staging" "$ver/module-abi" > "$ver/module-abi.txt"
"$s/verify-kernel-identity.sh" "$src" "$kernel" > "$ver/kernel-identity.txt"
for f in Image.gz kernel.config System.map Module.symvers vmlinux.symvers; do cp "$kernel/artifacts/$f" "$rel/$f"; done

"$s/package-modules.sh" "$build" "$kernel" "$rel/modules.tar.zst" "$ver/modules-archive" > "$ver/modules-package.txt" & modules_job=$!
"$s/stage-initramfs-modules.sh" "$kernel/modules-staging" "$rel/System.map" "$work/initramfs-modules" > "$ver/initramfs-modules.txt"
"$s/repack-initramfs.py" --base "$base" --modules "$work/initramfs-modules" --release "$release" --layout "$layout" \
  --output "$rel/initramfs.bin" --report "$ver/initramfs.env" > "$ver/initramfs.txt"
"$s/verify-initramfs.sh" "$rel/initramfs.bin" "$kernel/modules-staging" "$rel/Module.symvers" "$ver/initramfs-check" > "$ver/initramfs-check.txt"

wait "$modules_job"
{
  grep -v '^\(source_dir\|build_dir\|output_dir\)=' "$kernel/build-environment.txt"
  cat "$ver/initramfs.env"
  for p in u-boot-tools device-tree-compiler gcc-11-aarch64-linux-gnu binutils-aarch64-linux-gnu zstd kmod; do
    echo "package_$p=$(dpkg-query -W -f '${Version}' "$p" 2>/dev/null || echo unknown)"; done
} > "$rel/build-record.env"
"$s/assemble-release.sh" "$rel" "$build" "$kernel/modules-staging" "$ver/initramfs.env" "$work" "$ver"
echo "PLATFORM_PACKAGE_PASS id=$(sed -n 's/^platform_id=//p' "$rel/platform-contract.env") layout=$layout release=$rel"
