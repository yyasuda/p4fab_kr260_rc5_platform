#!/usr/bin/env bash
# Make a small release directory for the tests of the KR260 side and of verify-release.sh.
# It holds NO kernel: Image.gz and initramfs.bin are texts, the five modules are empty.  Device
# tree, FIT, boot script, contract and target scripts are made by the real assemble-release.sh.
# Its platform_version is TEST-FIXTURE, so it cannot be taken for a platform.   usage: make-fixture.sh NEW_DIR
set -euo pipefail
export LC_ALL=C SOURCE_DATE_EPOCH=1792149683
[[ $# == 1 && ! -e $1 ]] || { echo "usage: $0 NEW_DIR" >&2; exit 2; }
h=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd); mkdir -p "$1"; o=$(realpath "$1"); rel=$o/release; mkdir -p "$rel" "$o"/{repo,work,ver,build}
for d in abi boot dts kernel kernel-overlay scripts target Makefile; do cp -r "$h/$d" "$o/repo/"; done; echo TEST-FIXTURE > "$o/repo/VERSION"
s=$o/repo/scripts; source "$s/kernel-identity.sh"; tree=$o/stage/lib/modules/$release; note="P4FAB TEST FIXTURE - NOT A KERNEL"
elf() { printf '__asm__(".section .modinfo,\\"a\\"\\n.asciz \\"license=GPL\\"\\n.asciz \\"vermagic=%s SMP preempt mod_unload modversions aarch64\\"\\n.asciz \\"name=%s\\"\\n");\n' "$release" "$1" |
  aarch64-linux-gnu-gcc -x c -c - -o "$o/work/$1.o"; }
for m in raid0 raid1 raid456 xor i2c-cadence; do
  case $m in raid*) d=drivers/md;; xor) d=arch/arm64/lib;; *) d=drivers/i2c/busses;; esac; mkdir -p "$tree/kernel/$d"
  elf $m; aarch64-linux-gnu-ld -r --build-id=sha1 -o "$tree/kernel/$d/$m.ko" "$o/work/$m.o"; echo "kernel/$d/$m.ko" >> "$tree/modules.order"; done
: > "$tree/modules.builtin"; : > "$tree/modules.builtin.modinfo"
elf vmlinux; aarch64-linux-gnu-ld --build-id=sha1 -e 0 -o "$o/build/vmlinux" "$o/work/vmlinux.o"
echo "$note" | gzip -n > "$rel/Image.gz"; for f in initramfs.bin kernel.config vmlinux.symvers; do echo "$note" > "$rel/$f"; done
echo "0000000000000000 T $release" > "$rel/System.map"; printf '0x00000000\tmodule_layout\tvmlinux\tEXPORT_SYMBOL\t\n' > "$rel/Module.symvers"
depmod -C /dev/null -e -F "$rel/System.map" -b "$o/stage" "$release"
tar --zstd --sort=name --owner=0 --group=0 --numeric-owner -C "$o/stage" -cf "$rel/modules.tar.zst" lib
echo "note=$note" > "$rel/build-record.env"; printf 'layout=none\nbase_initrd_sha256=%064d\n' 0 > "$o/ver/initramfs.env"
"$s/assemble-release.sh" "$rel" "$o/build" "$o/stage" "$o/ver/initramfs.env" "$o/work" "$o/ver"
echo "FIXTURE_PASS $(sed -n 's/^platform_id=//p' "$rel/platform-contract.env")"
