
#
# 08b-2f one-shot RC3 Candidate FIT boot script
# Based on the deployed flash-kernel script; production files are not modified.
#

# This is a boot script for U-Boot
# Generate boot.scr:
# mkimage -c none -A arm -T script -d boot.cmd boot.scr
# For initrd, when using a file override:
# mkimage -A arm -O linux -T ramdisk -d initrd.img rootfs.cpio.gz.u-boot
# Kernel "Image" file must be of EFI type:
# - Get vmlinuz from Ubuntu rootfs and uncompress
# system.dtb is a normal dtb file
#
#
# Here is the Kria board support list:
#
# Kria board                     | DTB Name                      |
# :----------------------------- | :---------------------------- |
# Revision A   KR Carrier Card   | smk-k26-revA-sck-kr-g-revA    |
# Revision B/1 KR Carrier Card   | smk-k26-revA-sck-kr-g-revB    |
# Revision A/Z KV Carrier Card   | smk-k26-revA-sck-kv-g-revA    |
# Revision B/1 KV Carrier Card   | smk-k26-revA-sck-kv-g-revB    |
# Revision A   KD Carrier Card   | smk-k24-revA-sck-kd-g-revA    |
#
#
# Variables expected to be in the environment:
#
# Variable       | Description                                                                           |
# :------------- | :------------------------------------------------------------------------------------ |
# card1_name     | Holds the information about the carrier card configuration (utilized for Kria family) |
# boot_targets   | Includes the list of devices that can be used to look for image boot                  |
#
#
# Local Variables:
#
# Variable        | Description                                                                           |
# :-------------- | :------------------------------------------------------------------------------------ |
# kria            | Holds the information about the type of the board in Kria family.                     | \
#                 | Possible values when it is initialized: "KD", "KR", "KV"                              |
################



# Legacy KV260 U-Boot was not eliminating a space at the end of the card1_name variable
# e.g. card1_name is "SCK-KV-G ", not "SCK-KV-G"
# Force drop of the extra space character by setenv for backward compatibility
setenv card1_name $card1_name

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

for boot_target in ${boot_targets};
do
  if test "${boot_target}" = "jtag" ; then
    booti 0x00200000 0x04000000 0x00100000
    exit;
  fi
  if test "${boot_target}" = "mmc0" || test "${boot_target}" = "mmc1" || test "${boot_target}" = "usb0" || test "${boot_target}" = "usb1"; then
    # Load alternative bitstream if present
    if test -e ${devtype} ${devnum}:${distro_bootpart} /system.bit; then
      echo "Loading alternative bitstream"
      load ${devtype} ${devnum}:${distro_bootpart} 0x10000000 system.bit
      fpga load 0 0x10000000 $filesize
    fi

    # Check for KR/KV260 board and choose the proper device tree
    if test "${card1_name}" = "SCK-KV-G" || test "${card1_name}" = "SCK-KR-G" || test "${card1_name}" = "SCK-KD-G"; then
      echo "Selecting DT for Kria boards"
      if test "${card1_name}" = "SCK-KV-G"; then
        setenv kria "KV"
        if test "${card1_rev}" = "Z" || test "${card1_rev}" = "A"; then
          # revA dtb also supports revZ boards
          boot_conf=#conf-smk-k26-revA-sck-kv-g-revA
        elif test "${card1_rev}" = "B" || test "${card1_rev}" = "1" || test "${card1_rev}" = "2"; then
          # revB dtb also supports rev1 and rev2 boards
          boot_conf=#conf-smk-k26-revA-sck-kv-g-revB
        else
          # fallback to the latest dtb
          boot_conf=#conf-smk-k26-revA-sck-kv-g-revB
        fi
      elif test "${card1_name}" = "SCK-KR-G"; then
        setenv kria "KR"
        if test "${card1_rev}" = "B" || test "${card1_rev}" = "1"; then
          # revB dtb also supports rev1 dtb
          boot_conf=#conf-1
        elif test "${card1_rev}" = "A"; then
          boot_conf=#conf-1
        else
          # fallback to the latest dtb
          boot_conf=#conf-1
        fi
      elif test "${card1_name}" = "SCK-KD-G"; then
        boot_conf=#conf-zynqmp-smk-kd-g-revA
        setenv kria "KD"
      else
        # fallback dtb
        boot_conf=#conf-zynqmp-smk-k26-revA
        echo "The detected Kria board is not in the supported list"
      fi
      echo "Kria DT: ${boot_conf}"
    fi

    setenv bootargs "root=LABEL=writable rootwait"
    if test "${card1_name}" = "SCK-KR-G" || test "${card1_name}" = "SCK-KV-G" || test "${card1_name}" = "SCK-KD-G"; then
      setenv bootargs "${bootargs} earlycon console=ttyPS1,115200 console=tty1 clk_ignore_unused uio_pdrv_genirq.of_id=generic-uio xilinx_tsn_ep.st_pcp=4"
    else
      setenv bootargs "${bootargs} earlycon console=ttyPS0,115200 console=tty1 uio_pdrv_genirq.of_id=generic-uio"
    fi

    echo "Configuring the cma value based on the board type"

    fdt addr $fdtcontroladdr
    # For Kria: ZynqMP K26 Rev*
    # For Kria: ZynqMP K24 Rev*
    fdt get value model_test / model
    if test $kria = "KD"; then
      cma="512M"
    elif  test -n $kria; then
      cma="800M"
    fi

    if test -n $cma; then
      echo "cma=${cma}"
      setenv bootargs "${bootargs} cma=${cma}"
    fi

    # Get custom values from /etc/default/flash-kernel
    setenv bootargs " ${bootargs} cpuidle.off=1"
    img_addr=-
    initrd_addr=-

    # Take dtb from boot image unless Kria, where we take from FIT
    if test -n $kria; then
      dtb_addr=0x10000000${boot_conf}
    else
      dtb_addr=$fdtcontroladdr
    fi

    if test -e ${devtype} ${devnum}:${distro_bootpart} /Image; then
      echo "Loading Image"
      img_addr=0x00200000
      load ${devtype} ${devnum}:${distro_bootpart} ${img_addr} Image;
    fi
    if test -e ${devtype} ${devnum}:${distro_bootpart} /user-override.dtb; then
      echo "Loading user-override.dtb"
      dtb_addr=0x70000000
      load ${devtype} ${devnum}:${distro_bootpart} ${dtb_addr} user-override.dtb;
    fi
    if test -e ${devtype} ${devnum}:${distro_bootpart} /rootfs.cpio.gz.u-boot; then
      echo "Loading rootfs.cpio.gz.u-boot"
      initrd_addr=0x04000000
      load ${devtype} ${devnum}:${distro_bootpart} ${initrd_addr} rootfs.cpio.gz.u-boot
    fi



    if test $img_addr = "-" || test $initrd_addr = "-"; then
      if test -e ${devtype} ${devnum}:${distro_bootpart} /@@P4FAB_FIT@@; then
        echo "Loading @@P4FAB_FIT@@"
        load ${devtype} ${devnum}:${distro_bootpart} 0x10000000 @@P4FAB_FIT@@;
        if test $img_addr = "-"; then
          if test -n $kria; then
            img_addr=0x10000000${boot_conf}
          else
            img_addr=0x10000000
          fi
        fi
        if test $initrd_addr = "-"; then
          if test -n $kria; then
            initrd_addr=0x10000000${boot_conf}
          else
            initrd_addr=0x10000000
          fi
        fi
      fi
    fi
    if test "${img_addr}" -eq "0x10000000"; then
      bootm ${img_addr} ${initrd_addr} ${dtb_addr}
    elif test "${img_addr}" -eq "0x00200000"; then
      booti ${img_addr} ${initrd_addr} ${dtb_addr}
    fi
    echo "No kernel found in ${devtype}"
    exit;
  fi
  if test "${boot_target}" = "xspi0" || test "${boot_target}" = "qspi" || test "${boot_target}" = "qspi0"; then
    sf probe 0 0 0;
    if test "image.fit" = "image.fit"; then
      sf read 0x10000000 0xF00000 0x6400000;
      bootm 0x10000000;
      exit;
    fi
    if test "image.fit" = "Image"; then
      sf read 0x00200000 0xF00000 0x1D00000;
      sf read 0x04000000 0x4000000 0x4000000
      booti 0x00200000 0x04000000 0x00100000
      exit;
    fi
    exit;
  fi
  if test "${boot_target}" = "nand" || test "${boot_target}" = "nand0"; then
    nand info
    if test "image.fit" = "image.fit"; then
      nand read 0x10000000 0x4100000 0x6400000;
      bootm 0x10000000;
      exit;
    fi
    if test "image.fit" = "Image"; then
      nand read 0x00200000 0x4100000 0x3200000;
      nand read 0x04000000 0x7800000 0x3200000;
      booti 0x00200000 0x04000000 0x00100000
      exit;
    fi
  fi
done
