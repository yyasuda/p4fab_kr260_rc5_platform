#!/usr/bin/env bash
# Check a release directory without the kernel build tree.
set -euo pipefail
export LC_ALL=C
[[ $# == 1 ]] || { echo "usage: $0 RELEASE_DIR" >&2; exit 2; }
rel=$(realpath "$1"); s=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); source "$s/abi-keys.sh"
(cd "$rel" && sha256sum --strict --quiet -c SHA256SUMS) || { echo "SHA256SUMS mismatch" >&2; exit 1; }
diff <(sed 's/^[0-9a-f]*  //' "$rel/SHA256SUMS" | sort) <(cd "$rel" && find . -type f ! -name SHA256SUMS -printf '%P\n' | sort) >/dev/null || { echo "SHA256SUMS does not list exactly the files" >&2; exit 1; }
c=$rel/platform-contract.env
get() { local n; n=$(grep -c "^$1=" "$c" || true); [[ $n == 1 ]] || { echo "contract: expected one $1" >&2; exit 1; }; sed -n "s/^$1=//p" "$c"; }
is() { local v; v=$(get "$1"); [[ $v == "$2" ]] || { echo "contract mismatch: $1" >&2; exit 1; }; }
sha() { sha256sum "$rel/$1" | awk '{print $1}'; }
is contract_version 1
"$s/../abi/verify-hardware-abi.sh" "$rel/hardware-abi.env" /dev/null >/dev/null || { echo "invalid hardware ABI descriptor" >&2; exit 1; }
is hardware_abi_descriptor_sha256 "$(sha hardware-abi.env)"; is csr_register_layout_sha256 "$(sha csr-register-layout.tsv)"
for k in "${ABI_KEYS[@]}"; do is "$k" "$(sed -n "s/^$k=//p" "$rel/hardware-abi.env")"; done
is kernel_image_sha256 "$(sha Image.gz)"; is modules_archive_sha256 "$(sha modules.tar.zst)"; is dtb_sha256 "$(sha p4fab-kr260.dtb)"
is initramfs_sha256 "$(sha initramfs.bin)"; is vmlinux_symvers_sha256 "$(sha vmlinux.symvers)"
is fit_sha256 "$(sha "$(get fit_name)")"; is boot_script_sha256 "$(sha "$(get boot_script_name)")"
"$s/check-boot-images.py" fit "$rel/$(get fit_name)" "$rel/Image.gz" "$rel/initramfs.bin" "$rel/p4fab-kr260.dtb" "$(get hardware_abi)"
"$s/check-boot-images.py" script "$rel/$(get boot_script_name)" "$rel/boot.cmd" 22
"$s/verify-kernel-overlay.sh" "$rel/kernel-overlay" "$(get kernel_release)"
[[ $(grep -c -F "$(get fit_name)" "$rel/boot.cmd") == 3 ]] || { echo "boot script names another FIT" >&2; exit 1; }
echo "PLATFORM_RELEASE_PASS id=$(get platform_id)"
