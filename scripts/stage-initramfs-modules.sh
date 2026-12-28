#!/usr/bin/env bash
# Collect the initramfs modules (same set as RC5.1) and their dependencies from one build.
set -euo pipefail
export LC_ALL=C
[[ $# == 3 ]] || { echo "usage: $0 MODULES_STAGING SYSTEM_MAP OUTPUT_DIR" >&2; exit 2; }
stage=$(realpath "$1"); map=$(realpath "$2"); out=$3; source "$(dirname "${BASH_SOURCE[0]}")/kernel-identity.sh"
[[ ! -e $out ]] || { echo "refusing to overwrite: $out" >&2; exit 1; }
top=$out/lib/modules/$release; mkdir -p "$top"
# -C /dev/null: the build host's own modprobe/depmod configuration must not matter.
for m in raid0 raid1 raid456 raid10 i2c-cadence i2c-mux-pca954x; do
  modprobe -C /dev/null -d "$stage" -S "$release" --show-depends "$m"
done | awk '$1 == "insmod" {print $2}' | sort -u > "$out/list"
while IFS= read -r src; do
  rel=${src#*"/lib/modules/$release/"}
  install -D -m 0644 "$stage/lib/modules/$release/$rel" "$top/$rel"
done < "$out/list"
rm "$out/list"
cp "$stage/lib/modules/$release"/modules.{builtin,builtin.modinfo,order} "$top/"
errors=$(depmod -C /dev/null -e -F "$map" -b "$out" "$release" 2>&1) || true
[[ -z $errors ]] || { echo "$errors" >&2; echo "initramfs module dependencies are not closed" >&2; exit 1; }
[[ $(find "$top" -name '*.ko' | wc -l) == 11 ]] || { echo "initramfs module count is not 11" >&2; exit 1; }
while IFS= read -r f; do
  [[ $(modinfo -F vermagic "$f") == "$release SMP preempt mod_unload modversions aarch64" ]] || { echo "vermagic: $f" >&2; exit 1; }
  [[ $(modinfo -F sig_key "$f") ]] || { echo "unsigned module: $f" >&2; exit 1; }
done < <(find "$top" -name '*.ko')
# modprobe must find every module and dependency inside this small tree alone.
for m in raid0 raid1 raid456 raid10 i2c-cadence i2c-mux-pca954x; do
  modprobe -C /dev/null -d "$out" -S "$release" --show-depends "$m" >/dev/null
done
echo "INITRAMFS_MODULES_PASS modules=11"
