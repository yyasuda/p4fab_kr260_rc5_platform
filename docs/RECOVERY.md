# 起動しなくなったときの復旧

各手順に、確認の程度を付けています。

- **【実機】** 実機（開発用または試験用のmicroSD）で実行し、確認した操作
- **【AMD文書】** AMDの公式文書だけで確認した操作。P4Fabでは試していない

## どこまで動くかで選ぶ

UART（115200 bps、8N1）をつないで電源を入れ直し、どこまで表示されるかを見ます。

| 状態 | 進む先 |
|---|---|
| 自動loadをやめたい、起動後しばらくして止まる | 1の「自動loadを止める」 |
| Linuxは起動するが、P4Fabがおかしい | 1 |
| U-Bootまでは動く。Linuxが起動しない | 2 |
| 標準Ubuntuの起動が途中で止まる | 2の「標準Ubuntuの起動が途中で止まったとき」 |
| BootFWの更新後に起動しない | 3 |
| どちらの面からも起動しない | 4 |
| Image Recovery Toolも動かない | 5 |

先に確かめること：電源、microSDの挿し直し、microSDが1枚だけであること。microSDの故障は、BootFWを書き直しても直りません。

## 1. 標準Ubuntuへ戻す【実機】

```
sudo /usr/lib/p4fab-platform/<id>/rollback-platform.sh ubuntu <iface>
```

`ROLLBACK_PLATFORM_PASS`が出てから再起動します。失敗したときは再起動せず、原因を直して同じcommandを実行します。

### 自動loadを止める

自動loadをAutomaticにした機体だけが対象です。上から順に、使える方法を選びます。

1. 起動後およそ90秒以内に、SSHかUARTでloginし、`sudo p4fab-autoload manual`を実行する。間に合えば、その起動でも自動loadは始まらない【実機】（SSHで確認。UARTからは未確認）。
2. 2の方法で標準Ubuntuを1回だけ起動する（標準Ubuntuでは自動loadは動かない）。loginして`sudo p4fab-autoload manual`を実行する。UARTだけでできる【実機】（起動の選択はUART、`manual`はSSHで確認）。
3. microSDをPCに挿し、FATのpartitionに`p4fab-autoload-off`という名前の空のfileを作る。このfileがある間、自動loadは動かない【実機】（fileはKR260上で作って確認。PCで作る操作は未確認）。

1で90秒を過ぎた場合は、その起動の自動loadは始まっていることがあります。設定は次の起動から効きます。途中で電源を切らず、`p4fab-autoload status`で終わったことを確かめてください。

## 2. U-Bootから標準Ubuntuを1回だけ起動する【実機】

UARTで自動起動を止め、入力します。**`saveenv`は実行しません。**

```
setenv boot_scripts boot-ubuntu.scr.uimg; run bootcmd
```

起動したら1を実行します。`boot-ubuntu.scr.uimg`は、P4Fabを既定にした機体にあります。まだ既定にしていない機体は、そのまま起動すれば標準Ubuntuです。

`P4FAB_GEM2_INIT_FAIL`で止まったときは、Ctrl-CでU-Bootに戻れます【実機】。`reset`を入力すると最初からやり直します（この状態からの再試行は未確認）。

### 標準Ubuntuの起動が途中で止まったとき

検証中に1回、標準Ubuntu（`6.8.0-1047-xilinx`）の起動が途中で止まりました（kernelの`soft lockup`。P4Fabを導入する前）。再起動すると起動し、その後は再発していません。**原因は分かっていません。**

1. UARTで表示を確認し、記録します。`soft lockup`や`rcu ... stall`が繰り返し出る、または数分待ってもloginの表示が出なければ、止まったと判断します。初回起動やfileの検査は、長くかかることがあります。
2. loginできるなら、`sudo reboot`で再起動します。
3. loginできなければ、UARTからSysRqを送ります【実機】。BREAK信号に続けて、`s`（diskへの書出し）、`u`（読取り専用にする）、`b`（再起動）を、数秒ずつ空けて1つずつ送ります。BREAKは、`picocom`ではCtrl-A Ctrl-\です。
4. UARTが使えない、またはSysRqに反応しなければ、電源を切って入れ直します。書込み中のfileが壊れることがあるので、最後の手段です。

再起動や電源の入れ直しで、必ず復旧するとは限りません。繰り返し止まるときは、UARTの記録を残してから、P4Fabを既定にした機体ならそのkernelで起動して調べます。

## 3. もう一方のBootFW面で起動する

KR260は、BootFWをImage AとImage Bの2面に持っています。

- **確定（`bootfw_update -v`）していない面で失敗したとき：** 電源を入れ直すと、もう一方の面が選ばれます。交互に選ばれることは【実機】で確認しました。起動に失敗した面から戻る動作は【AMD文書】だけです。
- **U-Bootまで動くとき：** 次の起動だけ、面を指定できます【実機】。QSPIには書きません。

  ```
  zynqmp mmio_write 0xffca0010 0xfff 0x40; reset      # Image A。Image Bは0x1f0
  ```

  この方法で起動すると、`bootfw_status`の`Last Booted Image`が実際の面と食い違います。**この起動中に`xmutil bootfw_update`を実行しないでください。** 書込み先を誤ります。通常の方法で起動し直してから行います。

どちらの面かは、UARTの`MultiBootOffset`で確認します（`0x40`＝Image A、`0x1F0`＝Image B）。正常な面で起動できたら、**U-Bootで何も入力せずに**もう一度起動し、`Last Booted Image`と`MultiBootOffset`が同じ面を示すことを確かめます。その後、[BOOTFW_UPDATE.md](BOOTFW_UPDATE.md)の2で、壊れた面を書き直します。普通に起動すると壊れた面が選ばれて起動しない場合は、`xmutil`を使わず、4へ進みます。

## 4. Image Recovery Toolで書き直す【AMD文書】

AMDがQSPIに書き込んである復旧用toolです。PCのweb browserからBootFWを書きます。microSDとLinuxは使いません。**P4Fabでは実行していません。** 画面の表示は、AMDの文書と違うことがあります。

### 使うport

**J10C（GEM1）だけです。** AMDの文書は、ほかのportでは動かないと書いています。J10CはP4Fabのdata portでもあるため、普段の接続を外し、PCと直接つなぎます。管理用のUSB Ethernetは使えません。

### PCの設定

| 項目 | 値 |
|---|---|
| KR260（変更できない） | `192.168.0.111` |
| PCのaddress | `192.168.0.x`の固定address（111以外） |
| netmask | `255.255.255.0`（文書に明記はなく、同じsubnetという条件からの推定） |
| browser | ChromeまたはFirefox |

PCの別のinterfaceが`192.168.0.x`を使っていると、通信が違う方へ出ます。その場合は外しておきます。PCの設定は、作業後に戻してください。

### 手順

1. 書き込むfileを用意します。1.07なら、[BOOTFW_UPDATE.md](BOOTFW_UPDATE.md)のSHA-256と一致することを確認します。
2. 電源を切り、J10CとPCをつなぎ、UARTの記録を始めます。
3. **FWUEN button（SW1）を押したまま**電源を入れます。UARTにtoolの表示とIP addressが出たら離します。押す秒数は文書にありません。
4. browserで`http://192.168.0.111`を開きます。
5. 表示された2面の状態を記録します。
6. **1面だけ**に書き込みます。選び方は下の表のとおりです。
7. 書込みの完了を確認するまで、電源を切らず、画面も閉じません。
8. 電源を切り、FWUENを押さずに入れ直します。UARTの`MultiBootOffset`で、書いた面から起動したことを確認します。

| 状況 | 書く面 |
|---|---|
| 正常な面が分かっている | もう一方の面 |
| 両方とも起動しない | 最後に書き換えた面。以前動いていた面は残す |
| どちらも分からない | Image B。起動を確認してから、Image Aをどうするか決める |

toolでは、面ごとのbootable状態も変更できます。`Recover Image`は、選んだ面を上書きする機能です。**uploadした面は、試験起動の前に`bootable`になります。** Linuxで更新したときのような「試験起動してから確定」の保護はありません。

AMDの文書で見つからなかったこと：LED表示、押す秒数、書込み後の照合、読出し（backup）、toolの終了方法。

toolは、FWUENを押さなくても、両面とも`Non Bootable`なら自動で起動します【AMD文書】。

### 注意

- 書き込むと元の内容は失われます。toolで読み出せるとは書かれていないので、必要なfileは先に用意しておきます。
- 正常な面が1つでもあるなら、このtoolより3を先に試します。AMDも、Linuxが動くなら`xmutil`での更新を勧めています。

## 5. Image Recovery Toolも動かないとき

QSPIにはtoolの予備領域もあります【AMD文書】。その使い方や、JTAGで書き直す手順は、確認した範囲のAMD文書では見つかりませんでした。ここでは手順を示しません。UARTの記録を添えてAMDへ問い合わせてください。

## 参照したAMDの文書（2026-12-27に確認）

| 文書 | 確認した内容 |
|---|---|
| [Kria SOM Boot Firmware Update](https://xilinx-wiki.atlassian.net/wiki/spaces/A/pages/3020685316/Kria+SOM+Boot+Firmware+Update) | 使うport（J10C）、address、手順、BootFWの一覧、`xmutil` |
| [Boot Image Recovery Tool](https://xilinx.github.io/kria-apps-docs/bootfw/build/html/docs/bootfw_image_recovery.html) | address、toolの役割 |
| [Boot Firmware Overview](https://xilinx.github.io/kria-apps-docs/bootfw/build/html/docs/bootfw_overview.html) | 面を選ぶ規則、自動でtoolが起動する条件、QSPIの配置 |
| [UG1092 Firmware Update](https://docs.amd.com/r/en-US/ug1092-kr260-starter-kit/Firmware-Update) | FWUEN buttonの番号（SW1） |
