#!/usr/bin/env bash
set -euo pipefail
# 08-6-5a-3: fixed collation for sort/find/cpio order and SHA256SUMS.
export LC_ALL=C
[[ $# == 4 ]] || { echo "usage: $0 BUILD_DIR KERNEL_OUTPUT ARCHIVE VERIFICATION_DIR" >&2; exit 2; }
build_dir=$(realpath "$1"); kernel_output=$(realpath "$2"); archive=$3; verification_dir=$4
script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/kernel-identity.sh"
stage="$kernel_output/modules-staging"; tree="$stage/lib/modules/$release"
[[ -d $tree ]]; [[ ! -e $archive ]] || { echo "refusing to overwrite: $archive" >&2; exit 1; }
mkdir -p "$(dirname "$archive")" "$verification_dir"
"$script_dir/verify-module-abi.sh" "$build_dir" "$stage" "$verification_dir/source-abi"
tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner \
  --exclude="lib/modules/$release/build" -C "$stage" -cf - "lib/modules/$release" |
  zstd -q -19 -T0 -o "$archive"
extract=$(mktemp -d); trap 'rm -rf -- "$extract"' EXIT
tar --zstd -xf "$archive" -C "$extract"
[[ ! -L "$extract/lib/modules/$release/build" ]]
[[ -z $(find "$extract" -type l -lname '/*' -print -quit) ]]
"$script_dir/verify-module-abi.sh" "$build_dir" "$extract" "$verification_dir/extracted-abi"
find "$tree" -type f -printf '%P\0' | sort -z |
while IFS= read -r -d '' rel; do cmp "$tree/$rel" "$extract/lib/modules/$release/$rel"; done
{
  echo "kernel_release=$release"
  echo "module_count=$(find "$extract/lib/modules/$release" -type f -name '*.ko*' | wc -l)"
  echo "archive_sha256=$(sha256sum "$archive" | awk '{print $1}')"
  echo "host_specific_build_symlink=excluded"
  echo "absolute_symlinks=0"
} > "$verification_dir/modules-archive-summary.txt"
echo "MODULES_PACKAGE_PASS archive=$archive"
