#!/usr/bin/env bash
# Every setting of the overlay must be limited to this kernel, and none to another one.
set -euo pipefail
export LC_ALL=C
[[ $# == 2 ]] || { echo "usage: $0 OVERLAY_DIR KERNEL_RELEASE" >&2; exit 2; }
n=0
while IFS= read -r f; do
  case $f in *.link) want="KernelVersion=$2";; */dfx-mgr.service.d/*) want="ConditionKernelVersion=!$2";; *) want="ConditionKernelVersion=$2";; esac
  [[ $(grep -E '^(Condition)?KernelVersion=' "$f") == "$want" ]] || { echo "kernel overlay: wrong kernel condition in ${f#"$1"/}" >&2; exit 1; }; n=$((n+1))
done < <(find "$1/etc/systemd" -type f | sort)
[[ $n == 8 ]] || { echo "kernel overlay: $n conditional files, expected 8" >&2; exit 1; }
! grep -rn '@KERNEL_RELEASE@' "$1" >&2 || exit 1
echo "KERNEL_OVERLAY_PASS files=$n release=$2"
