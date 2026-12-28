#!/usr/bin/env bash
# Report missing build tools.  Changes nothing on the host.
set -uo pipefail
missing=(); bad=0
need() { command -v "$1" >/dev/null || missing+=("$2"); }
for p in make:make aarch64-linux-gnu-gcc:gcc-aarch64-linux-gnu aarch64-linux-gnu-ld:binutils-aarch64-linux-gnu gcc:gcc bc:bc bison:bison flex:flex \
  openssl:openssl perl:perl python3:python3 depmod:kmod modinfo:kmod modprobe:kmod readelf:binutils nm:binutils objcopy:binutils strings:binutils gzip:gzip xz:xz-utils \
  dpkg-source:dpkg-dev patch:patch zstd:zstd dtc:device-tree-compiler unmkinitramfs:initramfs-tools-core cpio:cpio file:file \
  mkimage:u-boot-tools curl:curl sha256sum:coreutils; do need "${p%%:*}" "${p##*:}"; done
for h in openssl/ssl.h:libssl-dev; do printf '#include <%s>\n' "${h%%:*}" | gcc -E - >/dev/null 2>&1 || missing+=("${h##*:}"); done
if (( ${#missing[@]} )); then echo "missing packages: $(printf '%s\n' "${missing[@]}" | sort -u | tr '\n' ' ')"; bad=1; fi
v() { printf '%-28s %s\n' "$1" "$2"; }
grep -q 'VERSION_ID="22.04"' /etc/os-release && v host "Ubuntu 22.04" || { v host "not Ubuntu 22.04 (unsupported)"; bad=1; }
if command -v aarch64-linux-gnu-gcc >/dev/null; then g=$(aarch64-linux-gnu-gcc -dumpfullversion); v gcc "$g"; [[ $g == 11.4.0 ]] || { echo "GCC 11.4.0 is required"; bad=1; }; fi
if command -v aarch64-linux-gnu-ld >/dev/null; then l=$(aarch64-linux-gnu-ld --version | awk 'NR==1{print $NF}'); v binutils "$l"; [[ $l == 2.38 ]] || { echo "binutils 2.38 is required"; bad=1; }; fi
command -v mkimage >/dev/null && v mkimage "$(mkimage -V 2>&1)"
while read -r p w; do g=$(dpkg-query -W -f '${Version}' "$p" 2>/dev/null) || g=none
  [[ $g == "$w" ]] || echo "NOTE $p is $g; validated with $w (docs/BUILD_TOOLCHAIN.md)"
done < <(grep -v '^#' "$(dirname "${BASH_SOURCE[0]}")/../kernel/validated-toolchain.txt")
(( bad )) && { echo HOST_CHECK_FAIL; exit 1; }; echo HOST_CHECK_PASS
