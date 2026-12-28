#!/usr/bin/env bash
# Second half of package-platform.sh: everything that is made from the finished kernel, modules
# and initramfs in RELEASE_DIR.  tests/make-fixture.sh uses it too, with stand-ins for those three.
set -euo pipefail
export LC_ALL=C SOURCE_DATE_EPOCH=1792149683
[[ $# == 6 ]] || { echo "usage: $0 RELEASE_DIR KERNEL_BUILD_DIR MODULES_STAGING INITRAMFS_REPORT WORK_DIR VERIFICATION_DIR" >&2; exit 2; }
rel=$(realpath "$1"); build=$(realpath "$2"); stage=$(realpath "$3"); report=$(realpath "$4"); work=$(realpath "$5"); ver=$(realpath "$6")
here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd); s=$here/scripts; source "$s/kernel-identity.sh"
cp "$here/abi/hardware-abi.env" "$here/abi/csr-register-layout.tsv" "$rel/"
cp -r "$here/target" "$rel/"
"$s/render-kernel-overlay.sh" "$rel/kernel-overlay" > "$ver/kernel-overlay.txt"
"$s/render-hardware-abi-dts.py" "$here/dts/p4fab-kr260.dts.in" "$here/abi/hardware-abi.env" "$work/p4fab-kr260.dts"
dtc -I dts -O dtb -o "$rel/p4fab-kr260.dtb" "$work/p4fab-kr260.dts" 2> "$ver/dtc.txt"
"$s/verify-dtb-abi.py" "$rel/p4fab-kr260.dtb" "$here/abi/hardware-abi.env" "$here/abi/csr-register-layout.tsv" \
  "$here/kernel/patches/0001-net-macb-p4fab-external-fifo-management.patch" "$ver/dtb-abi.txt" >/dev/null

abi_name=$(sed -n 's/^hardware_abi=//p' "$rel/hardware-abi.env")
id=$(<"$here/VERSION")-$(cd "$rel" && sha256sum Image.gz initramfs.bin p4fab-kr260.dtb | sha256sum | cut -c1-8)
cat > "$work/p4fab.its" <<EOF
/dts-v1/;
/ {
 description = "P4Fab KR260 Linux platform $abi_name"; #address-cells = <2>;
 images {
  kernel { description = "Linux $release"; data = /incbin/("$rel/Image.gz"); type = "kernel"; arch = "arm64"; os = "linux"; compression = "gzip"; load = <0x0 0x00200000>; entry = <0x0 0x00200000>; hash-1 { algo = "sha256"; }; };
  ramdisk { description = "P4Fab initramfs"; data = /incbin/("$rel/initramfs.bin"); type = "ramdisk"; arch = "arm64"; os = "linux"; compression = "none"; hash-1 { algo = "sha256"; }; };
  fdt { description = "P4Fab five-port DTB $abi_name"; data = /incbin/("$rel/p4fab-kr260.dtb"); type = "flat_dt"; arch = "arm64"; compression = "none"; load = <0x0 0x44000000>; hash-1 { algo = "sha256"; }; };
 };
 configurations { default = "conf-1"; conf-1 { kernel = "kernel"; ramdisk = "ramdisk"; fdt = "fdt"; }; };
};
EOF
mkimage -f "$work/p4fab.its" "$rel/p4fab-$id.fit" > "$ver/mkimage.txt"
"$s/check-boot-images.py" fit "$rel/p4fab-$id.fit" "$rel/Image.gz" "$rel/initramfs.bin" "$rel/p4fab-kr260.dtb" "$abi_name" > "$ver/fit.txt"
"$s/make-boot-script.sh" "p4fab-$id.fit" "$rel/boot.cmd" "$rel/p4fab-$id.scr.uimg" > "$ver/boot-script.txt"
"$s/make-contract.sh" "$rel" "$build" "$stage" "$report" > "$ver/contract.txt"
(cd "$rel" && find . -type f ! -name SHA256SUMS -printf '%P\0' | sort -z | xargs -0 sha256sum > SHA256SUMS)
"$s/verify-release.sh" "$rel" > "$ver/release.txt"
