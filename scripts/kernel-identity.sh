# Sourced: the values of kernel/kernel-identity.env.  Sets release, build_version and kernel_identity().
_top=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
kernel_identity() { # KEY
  local f=$_top/kernel/kernel-identity.env v
  [[ $(grep -c "^$1=" "$f") == 1 ]] || { echo "expected one $1 in $f" >&2; return 1; }
  v=$(sed -n "s/^$1=//p" "$f"); [[ -n $v ]] || { echo "empty $1 in $f" >&2; return 1; }; printf '%s\n' "$v"; }
release=$(kernel_identity kernel_release) && build_version=$(kernel_identity kernel_build) || exit 1
[[ $release =~ ^6\.8\.0-1035-xilinx-[a-z0-9-]+$ && ${#release} -le 64 ]] || { echo "bad kernel release name: $release" >&2; exit 1; }
grep -qx "CONFIG_LOCALVERSION=\"${release#6.8.0-1035-xilinx}\"" "$_top/kernel/kernel.config" || { echo "kernel.config has another CONFIG_LOCALVERSION than $release" >&2; exit 1; }
