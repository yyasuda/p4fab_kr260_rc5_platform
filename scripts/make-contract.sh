#!/usr/bin/env bash
# Write platform-contract.env for a finished release directory.
set -euo pipefail
export LC_ALL=C
[[ $# == 4 ]] || { echo "usage: $0 RELEASE_DIR KERNEL_BUILD_DIR MODULES_STAGING INITRAMFS_REPORT" >&2; exit 2; }
rel=$(realpath "$1"); build=$(realpath "$2"); stage=$(realpath "$3"); report=$(realpath "$4")
here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd); source "$here/scripts/kernel-identity.sh"
sha() { sha256sum "$1" | awk '{print $1}'; }
abi() { sed -n "s/^$1=//p" "$rel/hardware-abi.env"; }
source "$here/scripts/abi-keys.sh"
build_id=$(readelf -n "$build/vmlinux" | awk '/Build ID:/ {print $3}')
[[ $build_id =~ ^[0-9a-f]{40}$ ]] || { echo "vmlinux has no build ID" >&2; exit 1; }
tree=$stage/lib/modules/$release
id=$(basename "$(ls "$rel"/p4fab-*.fit)" .fit); id=${id#p4fab-}
commit=none
if [[ $(git -C "$here" rev-parse --show-toplevel 2>/dev/null) == "$here" ]]; then commit=$(git -C "$here" rev-parse HEAD); fi
out=$rel/platform-contract.env; [[ ! -e $out ]] || { echo "refusing to overwrite: $out" >&2; exit 1; }
{
  echo contract_version=1
  echo "platform_version=$(<"$here/VERSION")"
  echo "platform_id=$id"
  echo "platform_source_commit=$commit"
  echo "platform_source_sha256=$(cd "$here" && find VERSION Makefile abi boot dts kernel kernel-overlay scripts target -type f ! -path '*/__pycache__/*' -print0 | sort -z | xargs -0 sha256sum | sha256sum | awk '{print $1}')"
  echo "hardware_abi_descriptor_sha256=$(sha "$rel/hardware-abi.env")"
  echo "csr_register_layout_sha256=$(sha "$rel/csr-register-layout.tsv")"
  for k in "${ABI_KEYS[@]}"; do v=$(abi "$k"); [[ -n $v ]]; echo "$k=$v"; done
  echo "kernel_release=$release"
  echo "kernel_build=$build_version"
  echo "kernel_build_id=$build_id"
  echo "kernel_image_sha256=$(sha "$rel/Image.gz")"
  echo "module_layout_crc=$(awk '$2 == "module_layout" {print $1}' "$rel/Module.symvers")"
  echo "vmlinux_symvers_sha256=$(sha "$rel/vmlinux.symvers")"
  echo "module_count=$(find "$tree" -name '*.ko' | wc -l)"
  echo "module_tree_sha256=$(cd "$tree" && find . -name '*.ko' -print0 | sort -z | xargs -0 sha256sum | sha256sum | awk '{print $1}')"
  echo "modules_unpacked_bytes=$(du -sb --exclude=build "$tree" | awk '{print $1}')"
  echo "modules_archive_sha256=$(sha "$rel/modules.tar.zst")"
  echo "dtb_sha256=$(sha "$rel/p4fab-kr260.dtb")"
  echo "initramfs_sha256=$(sha "$rel/initramfs.bin")"
  echo "initramfs_layout=$(sed -n 's/^layout=//p' "$report")"
  echo "base_initrd_sha256=$(sed -n 's/^base_initrd_sha256=//p' "$report")"
  echo "fit_name=p4fab-$id.fit"
  echo "fit_sha256=$(sha "$rel/p4fab-$id.fit")"
  echo "boot_script_name=p4fab-$id.scr.uimg"
  echo "boot_script_sha256=$(sha "$rel/p4fab-$id.scr.uimg")"
  echo validated_bootfw=1.07
} > "$out"
[[ $(cut -d= -f1 "$out" | sort | uniq -d) == "" ]] && ! grep -q '=$' "$out" || { echo "invalid contract" >&2; exit 1; }
echo "PLATFORM_CONTRACT_PASS id=$id"
