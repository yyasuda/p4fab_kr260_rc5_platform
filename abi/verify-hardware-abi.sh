#!/usr/bin/env bash
set -euo pipefail

[[ $# == 2 ]] || { echo "usage: $0 HARDWARE_ABI_DESCRIPTOR VERIFICATION_OUTPUT" >&2; exit 2; }
descriptor=$(realpath "$1")
output=$2
[[ -f $descriptor ]] || { echo "missing hardware ABI descriptor" >&2; exit 1; }

get_one() {
    local key=$1 count value
    count=$(grep -c "^${key}=" "$descriptor" || true)
    [[ $count -eq 1 ]] || { echo "expected one ${key} in $descriptor" >&2; exit 1; }
    value=$(sed -n "s/^${key}=//p" "$descriptor")
    [[ -n $value ]] || { echo "empty ${key} in $descriptor" >&2; exit 1; }
    printf '%s' "$value"
}

keys=(format_version hardware_abi pl_generation csr_abi endpoint_count
  fabric_port_j10b fabric_port_j10a fabric_port_j10c fabric_port_j10d fabric_port_cpu_gem2
  gem0_role gem1_role gem2_role vnp4_physical_base vnp4_platform_aperture
  statistics_physical_base statistics_platform_aperture gem0_control_base
  gem0_fifo_status_base gem0_pause_config_base gem1_control_base gem1_fifo_status_base
  gem1_pause_config_base handshake_abi bootstrap_handshake run_handshake fit_configuration)
for key in "${keys[@]}"; do get_one "$key" >/dev/null; done
hardware_abi=$(get_one hardware_abi)
if [[ $hardware_abi == p4fab-kr260-five-port-dfx-fixed-window-v1 || \
      $hardware_abi == p4fab-kr260-five-port-dfx-fixed-window-v2 ]]; then
  dfx_keys=(rst1_base dfx_address_width rp_boundary)
  for key in "${dfx_keys[@]}"; do get_one "$key" >/dev/null; done
  keys+=("${dfx_keys[@]}")
fi
[[ $(wc -l < "$descriptor") -eq ${#keys[@]} ]] || { echo "unexpected or duplicate hardware ABI fields" >&2; exit 1; }
[[ $(get_one format_version) == 1 ]]
[[ $(get_one pl_generation) =~ ^0x[0-9A-Fa-f]{8}$ ]]
[[ $(get_one endpoint_count) == 5 ]]
[[ $(get_one fabric_port_j10a) == 1 && $(get_one fabric_port_j10b) == 2 ]]
[[ $(get_one fabric_port_j10c) == 4 && $(get_one fabric_port_j10d) == 8 ]]
[[ $(get_one fabric_port_cpu_gem2) == 256 ]]
[[ $(get_one gem0_role) == datapath && $(get_one gem1_role) == datapath ]]
[[ $(get_one gem2_role) == normal-macb-cpu-port ]]
case $hardware_abi in
  p4fab-kr260-five-port-mask9-v2)
    [[ $(get_one csr_abi) == dual-gem-datapath-v1 ]]
    [[ $(get_one vnp4_physical_base) == 0xA0000000 && $(get_one vnp4_platform_aperture) == 0x2000 ]]
    [[ $(get_one statistics_physical_base) == 0xA0002000 && $(get_one statistics_platform_aperture) == 0x1000 ]]
    [[ $(get_one gem0_control_base) == 0xA0003000 && $(get_one gem0_fifo_status_base) == 0xA0004000 ]]
    [[ $(get_one gem0_pause_config_base) == 0xA0005000 && $(get_one gem1_control_base) == 0xA0006000 ]]
    [[ $(get_one gem1_fifo_status_base) == 0xA0007000 && $(get_one gem1_pause_config_base) == 0xA0008000 ]]
    ;;
  p4fab-kr260-five-port-mask9-nondfx-1mib-v1)
    [[ $(get_one csr_abi) == dual-gem-datapath-v1 ]]
    [[ $(get_one vnp4_physical_base) == 0xA0000000 && $(get_one vnp4_platform_aperture) == 0x100000 ]]
    [[ $(get_one statistics_physical_base) == 0xA0100000 && $(get_one statistics_platform_aperture) == 0x1000 ]]
    [[ $(get_one gem0_control_base) == 0xA0101000 && $(get_one gem0_fifo_status_base) == 0xA0102000 ]]
    [[ $(get_one gem0_pause_config_base) == 0xA0103000 && $(get_one gem1_control_base) == 0xA0104000 ]]
    [[ $(get_one gem1_fifo_status_base) == 0xA0105000 && $(get_one gem1_pause_config_base) == 0xA0106000 ]]
    ;;
  p4fab-kr260-five-port-dfx-fixed-window-v1)
    [[ $(get_one csr_abi) == RST1 && $(get_one vnp4_physical_base) == 0xA0000000 ]]
    [[ $(get_one vnp4_platform_aperture) == 0x20000 && $(get_one statistics_physical_base) == 0xA0020000 ]]
    [[ $(get_one statistics_platform_aperture) == 0x1000 && $(get_one rst1_base) == 0xA0027000 ]]
    [[ $(get_one gem0_control_base) == 0xA0021000 && $(get_one gem0_fifo_status_base) == 0xA0022000 ]]
    [[ $(get_one gem0_pause_config_base) == 0xA0023000 && $(get_one gem1_control_base) == 0xA0024000 ]]
    [[ $(get_one gem1_fifo_status_base) == 0xA0025000 && $(get_one gem1_pause_config_base) == 0xA0026000 ]]
    [[ $(get_one dfx_address_width) == 17 && $(get_one rp_boundary) == 398 ]]
    ;;
  p4fab-kr260-five-port-dfx-fixed-window-v2)
    [[ $(get_one csr_abi) == RST1 && $(get_one vnp4_physical_base) == 0xA0000000 ]]
    [[ $(get_one vnp4_platform_aperture) == 0x100000 && $(get_one statistics_physical_base) == 0xA0100000 ]]
    [[ $(get_one statistics_platform_aperture) == 0x1000 && $(get_one rst1_base) == 0xA0107000 ]]
    [[ $(get_one gem0_control_base) == 0xA0101000 && $(get_one gem0_fifo_status_base) == 0xA0102000 ]]
    [[ $(get_one gem0_pause_config_base) == 0xA0103000 && $(get_one gem1_control_base) == 0xA0104000 ]]
    [[ $(get_one gem1_fifo_status_base) == 0xA0105000 && $(get_one gem1_pause_config_base) == 0xA0106000 ]]
    [[ $(get_one dfx_address_width) == 20 && $(get_one rp_boundary) == 404 ]]
    ;;
  *) echo "unsupported hardware ABI: $hardware_abi" >&2; exit 1 ;;
esac
[[ $(get_one handshake_abi) == ready-idle-alive-v1 ]]
[[ $(get_one bootstrap_handshake) == 0x6 && $(get_one run_handshake) == 0x7 ]]
[[ $(get_one fit_configuration) == conf-1 ]]

mkdir -p "$(dirname "$output")"
{
  echo "hardware_abi_descriptor=$descriptor"
  echo "hardware_abi_descriptor_sha256=$(sha256sum "$descriptor" | awk '{print $1}')"
  for key in "${keys[@]}"; do printf '%s=%s\n' "$key" "$(get_one "$key")"; done
  echo verification=PASS
} > "$output"
echo "HARDWARE_ABI_DESCRIPTOR_PASS descriptor=$descriptor"
