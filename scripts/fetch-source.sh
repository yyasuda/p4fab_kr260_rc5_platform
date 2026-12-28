#!/usr/bin/env bash
# Download the three kernel source files from Ubuntu and check their SHA-256.
set -euo pipefail
[[ $# == 1 ]] || { echo "usage: $0 SOURCE_DIR" >&2; exit 2; }
dir=$1; here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd); mkdir -p "$dir"
while read -r _ name; do
  [[ -e $dir/$name ]] || { curl -fL --retry 3 -o "$dir/$name.part" "https://launchpad.net/ubuntu/+archive/primary/+files/$name"; mv "$dir/$name.part" "$dir/$name"; }
done < <(grep -v '^#' "$here/kernel/source-inputs.sha256")
"$here/scripts/verify-source.sh" "$dir"
