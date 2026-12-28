#!/usr/bin/env bash
# make test.  Tests whose inputs are not given are reported as NOT RUN, never as passed.
#   RELEASE=release directory of a real build (without it, the KR260 side is tested with an artificial
#           release that holds no kernel; see make-fixture.sh)   BASE_INITRD=your Ubuntu initrd   MODULE_TREE=<package work>/initramfs-modules
#   FLASH_KERNEL_ROOT=unpacked flash-kernel .deb   UBUNTU_FILES=boot/ and etc/flash-kernel/ of Ubuntu's Kria image
set -uo pipefail
t=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); w=$(mktemp -d); trap 'rm -rf -- "$w"' EXIT; rc=0; skipped=0
not_run() { echo "NOT RUN $1"; skipped=$((skipped+1)); }
"$t/test-static.sh" || rc=1
if [[ ${RELEASE:-} ]]; then "$t/test-release.sh" "$RELEASE" || rc=1
else not_run "test-release with a real build (RELEASE)"; fi
"$t/make-fixture.sh" "$w/fixture" || rc=1; echo "-- test-release with the artificial release"; "$t/test-release.sh" "$w/fixture/release" || rc=1
if [[ ${BASE_INITRD:-} && ${MODULE_TREE:-} ]]; then "$t/test-initramfs.py" "$BASE_INITRD" "$MODULE_TREE" || rc=1; else not_run "test-initramfs (BASE_INITRD, MODULE_TREE)"; fi
if [[ ${FLASH_KERNEL_ROOT:-} && ${UBUNTU_FILES:-} ]]; then
  echo "-- test-target with $([[ ${RELEASE:-} ]] && echo "$RELEASE" || echo "the artificial release")"
  for p in $("$t/test-target.sh"); do PART=$p "$t/test-target.sh" "${RELEASE:-$w/fixture/release}" "$FLASH_KERNEL_ROOT" "$UBUNTU_FILES" "$w/$p" > "$w/$p.log" 2>&1 & done
  wait; for p in $("$t/test-target.sh"); do cat "$w/$p.log"; grep -q "^TOTAL $p .* FAILED 0$" "$w/$p.log" || rc=1; done
else not_run "test-target (FLASH_KERNEL_ROOT, UBUNTU_FILES)"; fi
if (( rc )); then echo TEST_FAIL; elif (( skipped )); then echo "TEST_INCOMPLETE nothing failed, $skipped test groups NOT RUN"; else echo TEST_PASS; fi; exit $rc
