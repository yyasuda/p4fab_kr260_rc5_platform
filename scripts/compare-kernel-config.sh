#!/usr/bin/env bash
# Exact comparison of two kernel configs, except the one line that records the
# distribution's compiler package text.  Kconfig always rewrites that line from the
# running compiler, so an Ubuntu package update (11.4.0-1ubuntu1~22.04.3 -> .4) changes
# it without changing the compiler version.  CONFIG_GCC_VERSION, CONFIG_AS_VERSION and
# CONFIG_LD_VERSION are ordinary lines and still have to match.
set -euo pipefail
export LC_ALL=C
[[ $# == 2 ]] || { echo "usage: $0 EXPECTED_CONFIG ACTUAL_CONFIG" >&2; exit 2; }
key=CONFIG_CC_VERSION_TEXT
for f in "$1" "$2"; do
  [[ -s $f ]] || { echo "missing kernel config: $f" >&2; exit 1; }
  [[ $(grep -c "^$key=" "$f" || true) == 1 ]] || { echo "expected one $key in $f" >&2; exit 1; }
  grep -Eqx "$key=\"aarch64-linux-gnu-gcc \([^)\"]*\) 11\.4\.0\"" "$f" || { echo "unsupported compiler text in $f" >&2; exit 1; }
done
expected=$(mktemp); actual=$(mktemp); trap 'rm -f -- "$expected" "$actual"' EXIT
# Blank the value but keep the line, so its position is compared too.
sed "s/^$key=.*/$key=/" "$1" > "$expected"; sed "s/^$key=.*/$key=/" "$2" > "$actual"
diff -u "$expected" "$actual" >&2 || { echo "kernel config mismatch" >&2; exit 1; }
echo "KERNEL_CONFIG_PASS expected_cc=$(sed -n "s/^$key=//p" "$1") actual_cc=$(sed -n "s/^$key=//p" "$2")"
