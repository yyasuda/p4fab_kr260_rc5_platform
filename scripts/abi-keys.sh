# The 26 hardware ABI items, in the order of RC5.1's verify-fpga-runtime-compatibility.sh.
ABI_KEYS=(pl_generation csr_abi endpoint_count
  fabric_port_j10b fabric_port_j10a fabric_port_j10c fabric_port_j10d fabric_port_cpu_gem2
  gem0_role gem1_role gem2_role
  vnp4_physical_base vnp4_platform_aperture statistics_physical_base statistics_platform_aperture
  gem0_control_base gem0_fifo_status_base gem0_pause_config_base
  gem1_control_base gem1_fifo_status_base gem1_pause_config_base
  handshake_abi bootstrap_handshake run_handshake fit_configuration hardware_abi)
