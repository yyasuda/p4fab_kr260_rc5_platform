#!/usr/bin/env bash
# usage: test-release.sh RELEASE_DIR   Damaged copies of a release must be refused, also when
# SHA256SUMS was recomputed to match the damage.
set -uo pipefail
export LC_ALL=C; h=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd); rel=$(realpath "$1"); t=$(mktemp -d); trap 'rm -rf -- "$t"' EXIT
fit=$(sed -n 's/^fit_name=//p' "$rel/platform-contract.env"); scr=$(sed -n 's/^boot_script_name=//p' "$rel/platform-contract.env")
one() { # NAME EXPECTED RESUM COMMAND
  local d=$t/$1; cp -r --reflink=auto "$rel" "$d"; (cd "$d" && eval "$4")
  [[ $3 == 1 ]] && (cd "$d" && find . -type f ! -name SHA256SUMS -printf '%P\n' | sort | xargs sha256sum > SHA256SUMS)
  if ! "$h/scripts/verify-release.sh" "$d" > "$t/$1.out" 2>&1 && grep -qF -- "$2" "$t/$1.out"; then echo "PASS refused: $1 | $(grep -m1 -F -- "$2" "$t/$1.out" | cut -c1-100)"; else echo "FAIL $1 | $(tail -1 "$t/$1.out")"; fi; rm -rf "$d"; }
export -f one; export h rel t
"$h/scripts/verify-release.sh" "$rel" > "$t/ok" 2>&1 && echo "PASS accepted: the release" || echo "FAIL accepted: $(tail -1 "$t/ok")"
{ while IFS='|' read -r a b c d; do printf '%s\0%s\0%s\0%s\0' "$a" "$b" "$c" "$d"; done <<EOF
changed-initramfs|FAILED|0|printf x >> initramfs.bin
extra-file|exactly the files|0|echo x > extra
missing-file|SHA256SUMS mismatch|0|rm System.map
initramfs-resummed|contract mismatch: initramfs_sha256|1|printf x >> initramfs.bin
kernel-resummed|contract mismatch: kernel_image_sha256|1|printf x >> Image.gz
modules-resummed|contract mismatch: modules_archive_sha256|1|printf x >> modules.tar.zst
dtb-resummed|contract mismatch: dtb_sha256|1|printf x >> p4fab-kr260.dtb
fit-resummed|contract mismatch: fit_sha256|1|printf x >> $fit
script-resummed|contract mismatch: boot_script_sha256|1|printf x >> $scr
symvers-resummed|contract mismatch: vmlinux_symvers_sha256|1|printf x >> vmlinux.symvers
descriptor-resummed|invalid hardware ABI descriptor|1|sed -i s/^endpoint_count=5/endpoint_count=6/ hardware-abi.env
contract-abi-value|contract mismatch: endpoint_count|1|sed -i s/^endpoint_count=5/endpoint_count=6/ platform-contract.env
contract-version|contract mismatch: contract_version|1|sed -i s/^contract_version=1/contract_version=2/ platform-contract.env
contract-key-twice|expected one fit_name|1|echo fit_name=x.fit >> platform-contract.env
boot-cmd|body differs|1|sed -i s/conf-1/conf-2/ boot.cmd
initramfs-and-contract|ramdisk payload|1|printf x >> initramfs.bin; sed -i "s/^initramfs_sha256=.*/initramfs_sha256=\$(sha256sum initramfs.bin \| cut -c1-64)/" platform-contract.env
EOF
} | sed -z 's/\\|/|/g' | xargs -0 -n4 -P6 bash -c 'one "$@"' x | sort > "$t/log"; cat "$t/log"
n=$(( $(wc -l < "$t/log") + 1 )); b=$(( $(grep -c ^FAIL "$t/log") + ($(grep -c PASS "$t/ok") ? 0 : 1) )); echo "TOTAL release $n FAILED $b"; [[ $n == 17 && $b == 0 ]]
