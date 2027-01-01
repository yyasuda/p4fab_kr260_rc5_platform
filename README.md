# P4Fab KR260 Linux platform

（このリポジトリは AI 支援によって作成されたもので、今後の AI coding のために AI が読むことを想定して作られています。[P4Fab/FPGA Overview](https://hackmd.io/@yyasuda/HytjXe4fmg) に人間にとって読みやすい形の概説があります。）

KR260でP4Fabを動かすためのLinux（kernel、modules、initramfs、DTB、FIT、boot script）をsourceから作り、標準のUbuntu 24.04に追加するrepositoryです。Vivado、VNP4、FPGAの成果物、P4Runtime Serverは要りません。

P4Fabの構築は2つのステップに分かれています。このrepositoryは1段階目にあたります。

| 段階 | Repository | 内容 |
|---|---|---|
| **1** | [`p4fab_kr260_rc5_platform`](https://github.com/yyasuda/p4fab_kr260_rc5_platform) | Linux platform（kernel、modules、initramfs、DTB、FIT、起動設定）。hardware ABIの正本。 |
| 2 | [`p4fab_kr260_rc5`](https://github.com/yyasuda/p4fab_kr260_rc5) (本repositry) | FPGA、P4、P4Runtime Server |

**この1段階目はtag `rc5.2`、2段階目はtag `rc5.3`を使います。** 2段階目には、AMD Vivado 2026.1とVNP4 2.5のlicenseが要ります。VNP4の評価licenseで作ったFPGAは、load後およそ48時間で転送が止まることがあります。検証していない項目は、2段階目の`KNOWN_LIMITATIONS.md`にまとめてあります。

**導入手順は、[`main`の文書](https://github.com/yyasuda/p4fab_kr260_rc5_platform/blob/main/README.md)を見てください。** tag `rc5.2`でcloneした中の文書は古く、2段階目もtag `rc5.2`と書かれています。

新規導入とRC5.1からの移行は、代表条件で実機確認しました（2026-12-28）。確認の範囲は各手順書の冒頭にあります。sourceだけを配布します。

BootFWは**AMD標準の1.07**を使います。独自の`BOOT.BIN`は作りません。1.07以外では検証していません。

| 目的 | 文書 |
|---|---|
| 新品のKR260へ導入する（最初から最後まで） | [docs/INSTALL_NEW.md](docs/INSTALL_NEW.md) |
| RC5.1の機体を移行する、標準Ubuntuへ戻す | [docs/MIGRATE_FROM_RC51.md](docs/MIGRATE_FROM_RC51.md) |
| BootFWを調べる、1.07へ更新する | [docs/BOOTFW_UPDATE.md](docs/BOOTFW_UPDATE.md) |
| 起動しなくなったとき | [docs/RECOVERY.md](docs/RECOVERY.md) |

以下は各commandの説明です。2段階目との取決めは[docs/PLATFORM_CONTRACT.md](docs/PLATFORM_CONTRACT.md)、licenseは、P4Fab独自のsourceが[MIT](LICENSE)、第三者のsourceから派生したfileがGPL-2.0などです（[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)）。

## Hostでのbuild（Ubuntu 22.04）

```
make check-host                                  # 不足packageを表示する。Hostは変更しない
make fetch-source SOURCE_DIR=/path/to/downloads  # 約240 MB
make kernel  OUT=/path/to/new SOURCE_DIR=/path/to/downloads
make package OUT=/path/to/new BASE_INITRD=/path/to/initrd.img-<version>-xilinx
make verify  RELEASE=/path/to/new/platform-single/release
```

`BASE_INITRD`には、自分のKR260の**標準Ubuntu用**initrdを使います。KR260を一度起動し、`/boot/initrd.img-*-xilinx`をcopyしてください。versionは問いません。公式imageに最初から入っているinitrdには`fsck`がないため、使えません。その場合は、KR260で`sudo update-initramfs -u`を実行してからcopyします。

検証したtoolchainのpackage版と、`make package`が`System.map`の違いで止まったときの調べ方は、[docs/BUILD_TOOLCHAIN.md](docs/BUILD_TOOLCHAIN.md)にあります。原因を確かめずに期待値を書き換えないでください。

できたrelease directoryには、自分のKR260のinitrdの内容（乱数の種を含む）が入っています。他人に配布しないでください。

initramfsは1本のcpioにまとめます（`LAYOUT=single`、既定値）。`LAYOUT=split`にすると、Ubuntuと同じ2分割の形になります。比較・予備用です。

試験は`make test`で実行します。入力を渡さない試験は`NOT RUN`と表示されます。実buildのreleaseがなければ、KR260側のscriptは、kernelを含まない模擬releaseで試験します。必要な入力は`tests/run.sh`の先頭にあります。

## KR260への導入

release directoryをKR260へcopyし、USB Ethernetのinterface名を指定して実行します。

| 順 | 操作 | 起動するもの |
|---|---|---|
| 1 | `sudo target/check-target.sh RELEASE IFACE` | 変わらない（読取りだけ） |
| 2 | `sudo target/install-platform.sh RELEASE IFACE` | 変わらない（標準Ubuntu） |
| 3 | UARTで`setenv boot_scripts p4fab-<id>.scr.uimg; run bootcmd` | 1回だけP4Fab |
| 4 | `sudo /usr/lib/p4fab-platform/<id>/activate-platform.sh IFACE` | 次からP4Fab。標準Ubuntuは`boot-ubuntu.scr.uimg`から起動できる |
| 復旧 | `sudo /usr/lib/p4fab-platform/<id>/rollback-platform.sh ubuntu IFACE` | 次から標準Ubuntu（下記） |
| 取消し | `sudo /usr/lib/p4fab-platform/<id>/uninstall-platform.sh` | 変わらない（2の前に戻す） |

kernel名は`6.8.0-1035-xilinx-p4fab-rc52`で、RC5.1（`-06a1k2`）やUbuntuのkernelとは違います。moduleは別のdirectoryに入るので、以前のP4Fabはそのまま残り、P4Fabの稼働中でも導入と取消しができます。

同じkernel名で中身の違うplatformは、同時に入れられません。作り直した版を入れるときは、先に入っている版を標準Ubuntuへ戻し（`rollback-platform.sh ubuntu`）、再起動して、取り消してから導入します。取消しは、稼働中のkernelと、ほかのplatformが使っているmoduleを消しません。

既定の起動先が古いP4Fabになっている機体では、4の前に`sudo target/prepare-ubuntu-boot.sh`を1回実行します。`flash-kernel`を使って標準Ubuntuの`image.fit`と`boot-ubuntu.scr.uimg`を作り直し、導入済みのkernel・initrd・DTBと照合します。`boot.scr.uimg`は変えません。標準ではない`image.fit`は`image.fit.p4fab-before-<SHA>`として残します。

`rollback-platform.sh ubuntu`で戻る標準Ubuntuの設定は、導入前の状態によって違います。

- **新品から導入した機体:** P4Fabのnetwork設定は効きません。
- **RC4〜RC5.1から移行した機体:** 当時の`eth0`／`eth1`の設定も元に戻ります。この設定はkernelを区別しないので、標準Ubuntuでも`eth0`／`eth1`がNetworkManagerの対象外になります（移行前と同じ動作です）。

以前の起動先へ戻すときは`rollback-platform.sh previous IFACE`を実行します。どちらの復旧でも、**`ROLLBACK_PLATFORM_PASS`が出るまで再起動しないでください。** 失敗した場合は、原因を直して同じcommandを再実行できます。

4は、起動中のkernel、device tree、GEMの状態がすべて合っているときだけ進みます。確認できない部分がある（`UNVERIFIED`）場合も止まります。動作中のP4Fabを止めることはありません。

## 状態の確認

```
sudo /usr/lib/p4fab-platform/<id>/check-platform.py --dir /usr/lib/p4fab-platform/<id> --stage running --mgmt-iface IFACE
```

読取りだけの検査です。最後に3つの結果を分けて表示します。

| 表示 | 意味 |
|---|---|
| `BOOT_CHECK` | 起動時に異常がなかったか（起動時の記録で判定） |
| `RUNNING_CHECK` | 今の状態（kernel、module、device tree、driver、GEM、管理用link、taint、failed unit） |
| `KERNEL_LOG` | 起動後のkernel logの異常と、確認した範囲。`not_examined`は確認できなかった件数。`since=none`は、起動時の記録の後に新しいlogがないという意味 |

| 終了code | 最後の行 | 意味 |
|---|---|---|
| 0 | `CHECK_PLATFORM_PASS` | すべて確認でき、異常なし |
| 1 | `CHECK_PLATFORM_FAIL` | 異常あり |
| 3 | `CHECK_PLATFORM_UNVERIFIED` | 異常は見つからないが、確認できない部分がある。PASSではない |

P4Fab kernelで起動すると、`p4fab-kernel-log.timer`が起動の約1分後と、その後1時間ごとにkernel logを調べ、結果を`/run/p4fab-platform/kernel-log.json`に残します。このため、長く動かして古いlogが消えても、検査をやり直す必要はありません。定期記録の前に消えたlogは「確認できなかった」と数えます。journalは異常を探すためだけに使い、journalに残っていても確認済みとは扱いません。記録は再起動で消えます。

`there is no record`と出たときは、表示されたcommandで記録を作ってください。起動時のlogが既に消えていれば`UNVERIFIED`のままです。その場合、起動時の状態を確かめるには再起動が必要です。

## networkの設定

2では、P4Fab kernelで起動したときだけ効く設定（`kernel-overlay/`）も置きます。標準Ubuntuでは効きません。

- J10D（GEM0）を`eth0`、J10C（GEM1）を`eth1`、CPU port（GEM2）を`eth2`に固定します。
- `eth0`と`eth1`をNetworkManagerの対象外にし、link upします。
- `eth2`はaddressなしでlink upします。自分で`eth2`の接続profileを作れば、そちらが優先されます。
- FPGAを上書きする`dfx-mgr`を止めます。
- kernel logを定期的に調べて記録します（「状態の確認」を参照）。

RC4〜RC5.1が入れた`eth0`／`eth1`の設定（`90-p4fab-gem-unmanaged.conf`と`p4fab-gem-management-links.service`）は、4で保存してから取り除き、復旧のときに元へ戻します。内容が当時の配布物と違う場合、4は何も変えずに止まります。自分のfileなら別の場所へ移し、そうでなければ元の内容に戻してから、もう一度実行してください。

| 操作 | kernel-overlay | RC4〜RC5.1の設定 |
|---|---|---|
| 2 導入 | 置く | そのまま |
| 4 切替え | そのまま | 保存して取り除く |
| `rollback ubuntu` | 残る（標準Ubuntuでは効かない） | 戻す |
| `rollback previous`（以前のP4Fabへ） | 残る（以前のP4Fabでは効かない） | 戻す |
| 取消し（uninstall） | 取り除く | そのまま（復旧の時点で戻っている） |

`rollback previous`の戻り先は、**直前の**切替えの前の状態です。一度`rollback ubuntu`で戻してからもう一度切り替えた場合、戻り先は標準Ubuntuになります。以前のP4Fabのboot scriptは`boot.scr.uimg.p4fab-prev`に残っています。

ほかの自分の設定は変更しません。port名を含む設定があれば、導入のときに`NOTE`として表示します。
