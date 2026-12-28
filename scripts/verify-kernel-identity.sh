#!/usr/bin/env bash
# The kernel output must come from the fixed source, patch and config.  Image.gz itself is
# not compared: it contains the build time and a per-build module signing key.
set -euo pipefail
[[ $# == 2 ]] || { echo "usage: $0 PREPARED_SOURCE KERNEL_OUTPUT" >&2; exit 2; }
src=$1; out=$2; here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
source "$here/scripts/kernel-identity.sh"
"$here/scripts/verify-patched-source.sh" "$src" >/dev/null
"$here/scripts/compare-kernel-config.sh" "$here/kernel/kernel.config" "$out/artifacts/kernel.config"
env=$out/build-environment.txt
want() { [[ $(sed -n "s/^$1=//p" "$env") == $2 ]] || { echo "kernel identity mismatch: $1" >&2; exit 1; }; }
want kernel_release "$release"; want build_version "$build_version"; want arch arm64
want source_identity "$(kernel_identity source_identity_sha256)"
want patch_sha256 "$(kernel_identity patch_sha256)"
want config_sha256 "$(kernel_identity config_sha256)"
want gcc '*11.4.0'; want ld '*2.38'
same() { [[ $(sha256sum "$out/artifacts/$1" | awk '{print $1}') == "$2" ]] || { echo "kernel identity mismatch: $1" >&2; exit 1; }; }
same vmlinux.symvers "$(kernel_identity vmlinux_symvers_sha256)"
map=$(kernel_identity system_map_sha256)
[[ $map != not-recorded ]] || { echo "kernel identity: system_map_sha256 is not recorded yet for $release; this build has $(sha256sum "$out/artifacts/System.map" | cut -c1-64).  See kernel/kernel-identity.env" >&2; exit 1; }
[[ $(sha256sum "$out/artifacts/System.map" | cut -c1-64) == "$map" ]] || {
  echo "kernel identity mismatch: System.map (expected $map, this build $(sha256sum "$out/artifacts/System.map" | cut -c1-64))" >&2
  echo "Another package revision of the compiler can cause this.  Do not change kernel-identity.env; see docs/BUILD_TOOLCHAIN.md" >&2; exit 1; }
echo KERNEL_IDENTITY_FIXED_VALUES_PASS
