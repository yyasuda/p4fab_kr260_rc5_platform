#!/usr/bin/env bash
# Checks that need only this source tree and the host tools (a few seconds).
set -uo pipefail
export LC_ALL=C; h=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd); s=$h/scripts; t=$(mktemp -d); trap 'rm -rf -- "$t"' EXIT; n=0; bad=0
yes() { local d=$1; shift; n=$((n+1)); if "$@" > "$t/out" 2>&1; then echo "PASS accepted: $d"; else bad=$((bad+1)); echo "FAIL accepted: $d | $(tail -1 "$t/out")"; fi; }
no() { local d=$1 m=$2; shift 2; n=$((n+1)); if ! "$@" > "$t/out" 2>&1 && grep -qF -- "$m" "$t/out"; then echo "PASS refused: $d | $(grep -m1 -F -- "$m" "$t/out" | sed "s#$t/##g" | cut -c1-110)"; else bad=$((bad+1)); echo "FAIL refused: $d | $(tail -1 "$t/out")"; fi; }
K=$h/kernel/kernel.config; cc=$s/compare-kernel-config.sh
sed 's/22\.04\.3)/22.04.4)/' $K > $t/pkg; yes "config, other Ubuntu package of GCC 11.4.0" $cc $K $t/pkg; yes "config, identical" $cc $K $K
sed 's/^CONFIG_GCC_VERSION=.*/CONFIG_GCC_VERSION=130200/' $t/pkg > $t/a; no "config, other GCC_VERSION" "config mismatch" $cc $K $t/a
sed 's/^CONFIG_LD_VERSION=.*/CONFIG_LD_VERSION=24200/' $t/pkg > $t/a; no "config, other LD_VERSION" "config mismatch" $cc $K $t/a
sed 's/^CONFIG_MACB=.*/# CONFIG_MACB is not set/' $t/pkg > $t/a; no "config, option changed" "config mismatch" $cc $K $t/a
sed '/^CONFIG_MODVERSIONS=/d' $t/pkg > $t/a; no "config, option missing" "config mismatch" $cc $K $t/a
sed 's/^CONFIG_CC_VERSION_TEXT=.*/CONFIG_CC_VERSION_TEXT="aarch64-linux-gnu-gcc (Ubuntu 13.2.0-1) 13.2.0"/' $K > $t/a; no "config, compiler 13.2.0" "unsupported compiler text" $cc $K $t/a
sed '/^CONFIG_CC_VERSION_TEXT=/d' $K > $t/a; no "config, compiler text missing" "expected one" $cc $K $t/a

D=$h/abi/hardware-abi.env; L=$h/abi/csr-register-layout.tsv; P=$(ls $h/kernel/patches/*.patch); v=$s/verify-dtb-abi.py
"$s/render-hardware-abi-dts.py" $h/dts/p4fab-kr260.dts.in $D $t/d.dts; dtc -q -I dts -O dtb -o $t/d.dtb $t/d.dts
yes "DTB is byte-identical to RC5.1's" bash -c "[ \$(sha256sum < $t/d.dtb | cut -c1-64) = 85fcf3affbf82ac3e183991eb0532a4a25a033e86f4394338f27c35f127e203c ]"
yes "descriptor is byte-identical to RC5.1's" bash -c "[ \$(sha256sum < $D | cut -c1-64) = 3d5ffda26314bc1b4ea1a5a161e791c98b9b085cdebfff3209073e4ae34f5b4c ]"
yes "DTB against descriptor and macb patch" $v $t/d.dtb $D $L $P $t/r
for k in pl_generation vnp4_physical_base vnp4_platform_aperture statistics_physical_base statistics_platform_aperture gem0_control_base gem0_fifo_status_base gem0_pause_config_base gem1_control_base gem1_fifo_status_base gem1_pause_config_base; do
  sed "s/^$k=.*/$k=0x00900000/" $D > $t/a; no "DTB, descriptor changed: $k" DTB_ABI_FAIL $v $t/d.dtb $t/a $L $P $t/r; done
for k in hardware_abi gem0_role gem1_role gem2_role csr_abi; do sed "s/^$k=.*/$k=other/" $D > $t/a; no "DTB, descriptor changed: $k" DTB_ABI_FAIL $v $t/d.dtb $t/a $L $P $t/r; done
sed 's/ACTIVE_XON\t0x18/ACTIVE_XON\t0x24/' $L > $t/a; no "register layout changed" "EXT_CFG_ACTIVE_XON" $v $t/d.dtb $D $t/a $P $t/r

c=$s/check-boot-images.py; A=$(sed -n 's/^hardware_abi=//p' $D); head -c 5000 /dev/urandom | gzip > $t/k; head -c 9000 /dev/urandom > $t/i
its() { sed "s/$1/$2/" <<EOF > $t/f.its
/dts-v1/; / { description = "t"; #address-cells = <2>; images {
kernel { data = /incbin/("$t/k"); type = "kernel"; arch = "arm64"; os = "linux"; compression = "gzip"; load = <0x0 0x00200000>; entry = <0x0 0x00200000>; hash-1 { algo = "sha256"; }; };
ramdisk { data = /incbin/("$t/i"); type = "ramdisk"; arch = "arm64"; os = "linux"; compression = "none"; hash-1 { algo = "sha256"; }; };
fdt { data = /incbin/("$t/d.dtb"); type = "flat_dt"; arch = "arm64"; compression = "none"; load = <0x0 0x44000000>; hash-1 { algo = "sha256"; }; }; };
configurations { default = "conf-1"; conf-1 { kernel = "kernel"; ramdisk = "ramdisk"; fdt = "fdt"; }; }; };
EOF
mkimage -f $t/f.its $t/f.fit >/dev/null 2>&1; }
F() { $c fit $t/f.fit $t/k ${1:-$t/i} $t/d.dtb ${2:-$A}; }
its x x; yes "FIT" F; no "FIT, other initramfs" "ramdisk payload" F $t/k; no "FIT, other ABI name" "DTB hardware ABI" F $t/i other
its '0x44000000' '0x45000000'; no "FIT, DTB load address" "fdt.load" F
its 'entry = <0x0 0x00200000>' 'entry = <0x0 0x00200040>'; no "FIT, kernel entry" "kernel.entry" F
its '"sha256"' '"sha1"'; no "FIT, sha1" "hash" F
its 'compression = "gzip"' 'compression = "none"'; no "FIT, compression" "kernel.compression" F
its 'ramdisk = "ramdisk"; ' ''; no "FIT, no ramdisk in conf-1" "conf-1 links" F
its x x; printf '\xff' | dd of=$t/f.fit bs=1 seek=2000 conv=notrunc 2>/dev/null; no "FIT, one byte changed" "payload differs" F
"$s/make-boot-script.sh" p4fab-t.fit $t/b.cmd $t/b.uimg >/dev/null; yes "boot script" $c script $t/b.uimg $t/b.cmd 22
sed 's/p4fab-t.fit/image.fit/' $t/b.cmd > $t/b2.cmd; no "boot script, other source" "body differs" $c script $t/b.uimg $t/b2.cmd 22
printf X | dd of=$t/b.uimg bs=1 seek=900 conv=notrunc 2>/dev/null; no "boot script, one byte changed" "CRC" $c script $t/b.uimg $t/b.cmd 22
no "boot script, bad FIT name" "plain file name" "$s/make-boot-script.sh" '../x.fit' $t/c.cmd $t/c.uimg
# The kernel name: one definition, and everything else follows it or is refused.
I=$h/kernel/kernel-identity.env; val() { sed -n "s/^$1=//p" $I; }; KR=$(val kernel_release)
copy() { rm -rf $t/r; mkdir $t/r; cp -r $h/kernel $h/kernel-overlay $h/scripts $t/r/; }
yes "kernel name is defined and matches kernel.config" bash -c ". $s/kernel-identity.sh"
yes "recorded config and patch are the files of this repository" bash -c "[ \$(sha256sum < $K | cut -c1-64) = $(val config_sha256) ] && [ \$(sha256sum < $P | cut -c1-64) = $(val patch_sha256) ]"
yes "the name is written nowhere else in the code" bash -c "cd $h && ! grep -rnF -e '$KR' -e 06a1k2 scripts target kernel-overlay boot dts Makefile kernel/kernel.config | grep -v 'RC5.1 (-06a1k2)'"
yes "not the name of RC4 to RC5.1" bash -c "[ $KR != 6.8.0-1035-xilinx-06a1k2 ]"
copy; sed -i 's/^CONFIG_LOCALVERSION=.*/CONFIG_LOCALVERSION="-06a1k2"/' $t/r/kernel/kernel.config; no "kernel.config with another name" "another CONFIG_LOCALVERSION" bash $t/r/scripts/render-kernel-overlay.sh $t/ov0
copy; echo "kernel_release=$KR" >> $t/r/kernel/kernel-identity.env; no "name defined twice" "expected one kernel_release" bash $t/r/scripts/render-kernel-overlay.sh $t/ov0
copy; f=$t/r/kernel-overlay/etc/systemd/network/10-p4fab-gem1.link; sed -i 's/@KERNEL_RELEASE@/6.8.0-1035-xilinx-06a1k2/' $f; no "overlay file for another kernel" "wrong kernel condition" bash $t/r/scripts/render-kernel-overlay.sh $t/ov1
copy; sed -i '/^ConditionKernelVersion/d' $t/r/kernel-overlay/etc/systemd/system/p4fab-port-links.service; no "overlay file without a condition" "wrong kernel condition" bash $t/r/scripts/render-kernel-overlay.sh $t/ov2
yes "kernel overlay" $s/render-kernel-overlay.sh $t/ov3
# System.map differs: say what may cause it, never pass.  The source and config checks before it are replaced here.
id_repo() { copy; printf 'exit 0\n' | tee $t/r/scripts/verify-patched-source.sh > $t/r/scripts/compare-kernel-config.sh; rm -rf $t/ko; mkdir -p $t/ko/artifacts; echo map > $t/ko/artifacts/System.map; echo sym > $t/ko/artifacts/vmlinux.symvers
  printf '%s\n' kernel_release=$KR build_version=$(val kernel_build) arch=arm64 source_identity=$(val source_identity_sha256) patch_sha256=$(val patch_sha256) config_sha256=$(val config_sha256) "gcc=x 11.4.0" "ld=x 2.38" > $t/ko/build-environment.txt
  sed -i "s/^vmlinux_symvers_sha256=.*/vmlinux_symvers_sha256=$(echo sym | sha256sum | cut -c1-64)/; s/^system_map_sha256=.*/system_map_sha256=${1:-$(echo map | sha256sum | cut -c1-64)}/" $t/r/kernel/kernel-identity.env; }
id_repo; yes "System.map as recorded" bash $t/r/scripts/verify-kernel-identity.sh $t $t/ko
id_repo $(val system_map_sha256); no "other System.map" "Do not change kernel-identity.env; see docs/BUILD_TOOLCHAIN.md" bash $t/r/scripts/verify-kernel-identity.sh $t $t/ko
id_repo not-recorded; no "System.map not recorded" "not recorded yet" bash $t/r/scripts/verify-kernel-identity.sh $t $t/ko
copy; sed -i 's/^\(zstd\) .*/\1 0.0-other/' $t/r/kernel/validated-toolchain.txt; yes "another package version is only a NOTE" bash -c "bash $t/r/scripts/check-host.sh > $t/n; rc=\$?; grep -q '^NOTE zstd is .*validated with 0.0-other' $t/n && [ \$rc = 0 ]"
yes "toolchain table in the document equals the list" bash -c "cd $h && grep -v '^#' kernel/validated-toolchain.txt | while read -r p v; do grep '^| .'\$p'.' docs/BUILD_TOOLCHAIN.md | grep -qF \"\$v\" || exit 1; done"
# What is in the repository: source only, nothing of one machine, nothing of the FPGA side.
files() { if [[ $(git -C "$h" rev-parse --show-toplevel 2>/dev/null) == "$h" ]]; then git -C "$h" ls-files; else (cd "$h" && find . -type f ! -path '*/__pycache__/*' -printf '%P\n'); fi; }
files > $t/files
yes "repository, no binary or build product" bash -c "cd $h && ! xargs -d '\n' grep -LI '' < $t/files | grep . && ! grep -iE '\.(fit|uimg|dtb|ko|bin|bit|xsa|dcp|xci|zst|gz|deb|lic|pem|zip)\$|(^|/)(Image|vmlinu[xz]|initrd)|(^|/)id_(rsa|ed25519)' $t/files"
# 192.168.0.111 is the fixed address of AMD's Image Recovery Tool.
yes "repository, no path, address or interface of a developer" bash -c "cd $h && ! grep -v '^tests/test-static.sh' $t/files | xargs -d '\n' grep -nP '/home/[a-z]|/mnt/|\bkria[0-9]\b|192\.168\.(?!0\.(111|x)\b)|enx[0-9a-f]{12}|BEGIN [A-Z ]*PRIVATE KEY'"
yes "repository, scripts do not use the FPGA side" bash -c "cd $h && ! grep -E '^(scripts|target|kernel-overlay|abi|Makefile)' $t/files | xargs -d '\n' grep -nE 'p4fab_kr260_rc5/|p4fab_kr260_p4runtime|runtime-manifest|\.xsa|\.bit\b|settings64|vivado'"
echo "TOTAL static $n FAILED $bad"; [[ $bad == 0 ]]
