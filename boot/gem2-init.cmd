# ---- P4Fab GEM2 pre-Linux initialization (begin) ----
# AMD standard BootFW 1.07 hands over GEM2 without PM permission, without the EMIO
# clock selection, and held in reset.  The Linux macb driver identifies the MAC before
# it releases the reset, so all three must be done here.  Every step is idempotent and
# is verified by readback; on any mismatch Linux is NOT started.
#   0xff5e0058 GEM2_REF_CTRL  bit25 CLKACT  (checked only: needed to access GEM2)
#   0xff180308 GEM_CLK_CTRL   bits 11:10    (GEM2 REF/RX clock from EMIO)
#   0xff5e0230 RST_LPD_IOU0   bit2          (GEM2 reset; other bits are preserved)
#   0xff0d00fc GEM2 module ID bits 27:16    (what macb uses to tell GEM from MACB)
# "zynqmp pmufw node" returns 0 even when PMUFW refuses the change, so the permission
# itself can only be confirmed from Linux (GEM2 probe).
if test "${card1_name}" = "SCK-KR-G"; then
  setenv p4fab_gem2 fail
  setenv p4fab_step pm-permission
  setenv p4fab_c0; setenv p4fab_c1; setenv p4fab_cx; setenv p4fab_r0; setenv p4fab_r1; setenv p4fab_rx; setenv p4fab_t; setenv p4fab_id
  if zynqmp pmufw node 31; then
    setenv p4fab_step ref-clock-active
    if setexpr.l p4fab_t *0xff5e0058 && setexpr p4fab_t ${p4fab_t} \& 0x02000000 && test "${p4fab_t}" = "2000000"; then
      setenv p4fab_step emio-clock
      if setexpr.l p4fab_c0 *0xff180308 && setexpr p4fab_cx ${p4fab_c0} \| 0xc00 && zynqmp mmio_write 0xff180308 0xc00 0xc00 && setexpr.l p4fab_c1 *0xff180308 && test -n "${p4fab_c1}" && test "${p4fab_c1}" = "${p4fab_cx}"; then
        setenv p4fab_step reset-release
        if setexpr.l p4fab_r0 *0xff5e0230 && setexpr p4fab_rx ${p4fab_r0} \& 0xfffffffb && mw.l 0xff5e0230 ${p4fab_rx} && setexpr.l p4fab_r1 *0xff5e0230 && test -n "${p4fab_r1}" && test "${p4fab_r1}" = "${p4fab_rx}"; then
          setenv p4fab_step module-id
          if setexpr.l p4fab_id *0xff0d00fc && setexpr p4fab_t ${p4fab_id} \& 0x0fff0000 && test "${p4fab_t}" = "70000"; then
            setenv p4fab_gem2 ok
          fi
        fi
      fi
    fi
  fi
  echo "P4FAB_GEM2 clk ${p4fab_c0}->${p4fab_c1} (want ${p4fab_cx}) rst ${p4fab_r0}->${p4fab_r1} (want ${p4fab_rx}) id ${p4fab_id}"
  if test "${p4fab_gem2}" = "ok"; then
    echo "P4FAB_GEM2_INIT_PASS"
  else
    echo "P4FAB_GEM2_INIT_FAIL step=${p4fab_step}"
    # Leaving this script, even by Ctrl-C, lets the U-Boot distro logic try other boot
    # sources.  Disable them in RAM only (no saveenv); "reset" restores the defaults.
    setenv boot_a_script true
    setenv scan_dev_for_scripts true
    setenv scan_dev_for_extlinux true
    setenv scan_dev_for_efi true
    for p4fab_t in ${boot_targets}; do setenv bootcmd_${p4fab_t} true; done
    echo "Linux was not started. Press Ctrl-C for the U-Boot prompt, then reset to retry."
    while true; do sleep 60; done
  fi
fi
# ---- P4Fab GEM2 pre-Linux initialization (end) ----

