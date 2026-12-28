# 第三者のsourceとlicense

このrepositoryのP4Fab独自のsourceは、top-levelの`LICENSE`（MIT）に従います。次のfileは第三者のsourceから派生しており、MITの対象外です。

| File | 出所 | License | P4Fabによる変更（2026年） |
|---|---|---|---|
| `kernel/patches/0001-net-macb-p4fab-external-fifo-management.patch` | Ubuntu Noble `linux-xilinx 6.8.0-1035.36`の`drivers/net/ethernet/cadence/macb.h`、`macb_main.c`、`cdns,macb.yaml` | driverは**GPL-2.0-only**。bindingは**GPL-2.0-only OR BSD-2-Clause** | External FIFOと管理専用modeを追加 |
| `kernel/kernel.config` | 同じkernelのconfig | kernelに合わせて**GPL-2.0**として扱う | P4Fab用の設定とkernel名 |
| `dts/p4fab-kr260.dts.in` | 同じkernelの`arch/arm64/boot/dts/xilinx/`にある`zynqmp.dtsi`、`zynqmp-clk-ccf.dtsi`（GPL-2.0+）、`zynqmp-sm-k26-revA.dts`、`zynqmp-smk-k26-revA.dts`、`zynqmp-sck-kr-g-revB.dtso`（GPL-2.0） | 合わせたものとして**GPL-2.0-only** | P4Fab用のnodeを9個追加し（2個はbuild時に生成）、GEMの設定を変更 |
| `boot/boot-conf1.cmd` | Ubuntuの`flash-kernel`にある`bootscr.zynqmp.kria`（`3.107ubuntu13~24.04.6`と照合） | **GPL-2.0-or-later**（packageの`debian/copyright`） | 起動するFITの名前を変え、GEM2の初期化（`boot/gem2-init.cmd`、P4Fab独自、MIT）を挿入 |

著作権者は次のとおりです。

- `macb` driver: Atmel Corporation（2004-2006）と、Linux kernelの各contributor
- Device tree: Xilinx, Inc.（2014-2022）、Advanced Micro Devices, Inc.（2022-2023）
- `flash-kernel`: Joey Hess、Martin Michlmayr、Loïc Minier、Ian Campbell、Karsten Merker、Roger Shimizuほか

device treeは、稼働していたKR260のDTBを復元して作りました。上のsourceから作り直したものと比べ、225個のnodeがすべて対応することを確認しています。

GPL-2.0の全文は`LICENSES/GPL-2.0.txt`にあります。これらのfileには保証がありません。

## 配布しないもの

- **kernel source**：`make fetch-source`がUbuntuから取得し、SHA-256を確認します（`kernel/source-inputs.sha256`）。
- **build成果物**：kernel、module、initramfs、DTB、FIT、boot scriptは、利用者が自分のHostで作ります。
- **initrd**：利用者のKR260から取得します。機体固有の情報を含みます。
- **BootFW**：AMD標準BootFW 1.07をAMDの方法で導入します。`BOOT.BIN`は、作りも配りもしません。

作ったbinaryを他人に配布する場合は、GPLのsource提供義務などを配布者が守る必要があります。releaseには自分のinitrdの内容が入るので、そのまま配布しないでください。

build時に使うUbuntuのpackage、`linux-firmware`などは、それぞれのlicenseに従います。輸出入に関する法令は、利用者が自分の国のものを確認してください。
