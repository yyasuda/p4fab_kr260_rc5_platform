#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 3 || $# -gt 4 ]]; then
    echo "usage: $0 PREPARED_SOURCE BUILD_DIR OUTPUT_DIR [JOBS]" >&2
    exit 2
fi

source_dir=$(realpath "$1")
build_dir=$2
output_dir=$3
jobs=${4:-16}
script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
platform_dir=$(cd "$script_dir/.." && pwd)
source "$script_dir/kernel-identity.sh"

[[ "$jobs" =~ ^[1-9][0-9]*$ ]] || { echo "invalid JOBS: $jobs" >&2; exit 2; }
[[ ! -e "$build_dir" ]] || { echo "refusing non-clean build directory: $build_dir" >&2; exit 1; }
[[ ! -e "$output_dir" ]] || { echo "refusing existing output directory: $output_dir" >&2; exit 1; }

for tool in make aarch64-linux-gnu-gcc aarch64-linux-gnu-ld bc bison flex \
            openssl perl python3 depmod modinfo readelf nm objcopy gzip; do
    command -v "$tool" >/dev/null || { echo "missing build tool: $tool" >&2; exit 1; }
done
if grep -qx 'CONFIG_DEBUG_INFO_BTF=y' "$platform_dir/kernel/kernel.config"; then
    command -v pahole >/dev/null || { echo "missing build tool: pahole" >&2; exit 1; }
fi

"$script_dir/verify-patched-source.sh" "$source_dir"
mkdir -p "$build_dir" "$output_dir/artifacts" "$output_dir/logs" \
    "$output_dir/modules-staging" "$output_dir/verification"
build_dir=$(realpath "$build_dir")
output_dir=$(realpath "$output_dir")

cp "$platform_dir/kernel/kernel.config" "$build_dir/.config"
# prepare-source.sh places a verified copy at the source root.  Kbuild rejects
# any source-root .config when O= is used, so keep the fixed copy in O= only.
rm "$source_dir/.config"
chmod +x "$source_dir/debian/scripts/sign-module"

{
    echo "source_dir=$source_dir"
    echo "build_dir=$build_dir"
    echo "output_dir=$output_dir"
    echo "jobs=$jobs"
    echo "kernel_release=$release"
    echo "build_version=$build_version"
    echo "arch=arm64"
    echo "cross_compile=aarch64-linux-gnu-"
    echo "gcc=$(aarch64-linux-gnu-gcc --version | head -n 1)"
    echo "ld=$(aarch64-linux-gnu-ld --version | head -n 1)"
    echo "make=$(make --version | head -n 1)"
    echo "source_identity=$(sha256sum "$source_dir/P4FAB_SOURCE_IDENTITY" | awk '{print $1}')"
    echo "patch_sha256=$(sha256sum "$platform_dir/kernel/patches/0001-net-macb-p4fab-external-fifo-management.patch" | awk '{print $1}')"
    echo "config_sha256=$(sha256sum "$platform_dir/kernel/kernel.config" | awk '{print $1}')"
} > "$output_dir/build-environment.txt"

# ubuntu/mali records "git describe" in its module; keep a repository that happens to
# contain the source directory out of the build.
export GIT_CEILING_DIRECTORIES=$(dirname "$source_dir")
unset GIT_DIR GIT_WORK_TREE
# The kernel's version text holds the user, host and time zone of the build.  Its length moves symbols, so
# System.map would depend on the Host's name; fixed values also keep the user's names out of the kernel.
export KBUILD_BUILD_USER=p4fab KBUILD_BUILD_HOST=kr260 TZ=UTC
unset KBUILD_BUILD_TIMESTAMP
exec > >(tee "$output_dir/logs/kernel-build.log") 2>&1
set -x
make -C "$source_dir" O="$build_dir" ARCH=arm64 \
    CROSS_COMPILE=aarch64-linux-gnu- KERNELRELEASE="$release" olddefconfig
"$script_dir/compare-kernel-config.sh" "$platform_dir/kernel/kernel.config" "$build_dir/.config"
actual_release=$(make -s -C "$source_dir" O="$build_dir" ARCH=arm64 \
    CROSS_COMPILE=aarch64-linux-gnu- KERNELRELEASE="$release" kernelrelease)
[[ "$actual_release" == "$release" ]]

make -C "$source_dir" O="$build_dir" ARCH=arm64 \
    CROSS_COMPILE=aarch64-linux-gnu- KERNELRELEASE="$release" \
    KBUILD_BUILD_VERSION=$build_version -j"$jobs" Image.gz modules
make -C "$source_dir" O="$build_dir" ARCH=arm64 \
    CROSS_COMPILE=aarch64-linux-gnu- KERNELRELEASE="$release" \
    INSTALL_MOD_PATH="$output_dir/modules-staging" INSTALL_MOD_STRIP=1 \
    modules_install
depmod -b "$output_dir/modules-staging" -F "$build_dir/System.map" "$release"
set +x

"$script_dir/finalize-kernel-build.sh" "$source_dir" "$build_dir" "$output_dir"

echo "KERNEL_MODULE_BUILD_PASS release=$release"
