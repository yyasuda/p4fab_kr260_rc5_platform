# RC5.1からRC5.2へ移行する

RC5.1（公開していない以前の版）が動いているKR260を、RC5.2へ移す手順です。RC5.1のfileは消さずに残します。新品のKR260は[INSTALL_NEW.md](INSTALL_NEW.md)を使ってください。

**1段階目はtag `rc5.2`、2段階目はtag `rc5.3`を使います。** 途中でcloneする1段階目の中の文書は古いので、最後まで[`main`のこの文書](https://github.com/yyasuda/p4fab_kr260_rc5_platform/blob/main/docs/MIGRATE_FROM_RC51.md)を見て進めてください。

> **確認の範囲：** 1〜5と7は、RC5.1が動いている開発機で、この文書のcommandを実機で実行しました（2026-12-28。kernelとFPGAは、先に同じ手順でbuildしたものを使用）。6は、その機体がすでに1.07で起動していたので、確認だけをしました。
>
> 「戻すとき」の標準Ubuntuへのrollbackとuninstallは、新規に導入した別のmicroSDで確認しました。**RC5.1から移行した機体では、RC5.2専用のkernel名を使う版のrollbackとuninstallは未確認です。** RC5.1へ戻す`rollback-platform.sh previous`も、この版では未確認です（RC5.1と同じkernel名を使っていた前の版では確認しました）。

## 考え方

| もの | RC5.1 | RC5.2 | 移行後 |
|---|---|---|---|
| kernel名 | `6.8.0-1035-xilinx-06a1k2` | `6.8.0-1035-xilinx-p4fab-rc52` | 両方残る |
| `/usr/lib/modules/<kernel名>` | RC5.1用 | RC5.2用 | 両方残る |
| FIT | RC5.1のFIT | `p4fab-<id>.fit` | 両方残る |
| runtime package | revision 1 | revision 10以上 | 両方残る |
| `eth0`／`eth1`の設定 | kernelを区別しない2 file | RC5.2のkernelだけで有効 | RC5.1用は保存される |
| BootFW | 独自BootFWの場合がある | AMD標準1.07 | 1.07。旧BootFWへは戻さない |

**戻り先は標準Ubuntuです。** 問題が起きたときは、標準Ubuntuを起動して直します（[RECOVERY.md](RECOVERY.md)）。RC5.1は後継のRC5.2へ置き換わるため、RC5.1へ完全に戻すことは保証しません。

RC5.2が安定して動くまでは、次のものを残しておきます。

- `/usr/lib/modules/6.8.0-1035-xilinx-06a1k2`
- `/boot/firmware`にあるRC5.1のFITと、`boot.scr.uimg.p4fab-prev`
- `~/p4fab-runtime`のRC5.1のpackage

**RC5.1のkernelではRC5.1のinstallerとpackageを、RC5.2のkernelではRC5.2以降のものを使います。** RC5.2のinstallerは、違う組合せをServer停止より前に拒否します。RC5.1のinstallerもRC5.2のkernelではFPGAを書き換えませんが、止まるのはServerを停止した後です。packageの中の`p4fab-load`と`load.sh`は、直接実行しないでください。RC5.1のものは、合わないkernelでも書き込むことがあります。

`<iface>`は管理用USB Ethernetの名前、`<user>`と`<address>`はKR260のloginとaddressです。

## 1. 移行前の確認と保存

1. RC5.1が正常に動いていること、UARTが使えることを確認します。UARTは、1回だけの起動と復旧に必要です。
2. KR260で現在の状態を記録し、記録した2つのfileをHostへcopyします。

   ```
   { uname -r; cat /proc/sys/kernel/tainted; readlink ~/p4fab-runtime/current; ip -br address; ls -l /boot/firmware; } > ~/before-rc52.txt
   sudo tar -C / -czf ~/boot-firmware-before-rc52.tar.gz boot/firmware
   ```

3. 次のものがHostにあることを確認します。
   - 使っていたRC5.1のpackage、P4Runtime Server、Server YAML
   - RC5.1を導入したときのsource一式（installerを含む。RC5.1は公開していないので、手元のものを保存します）
   - いま使っているBootFWの`BOOT.BIN`（独自BootFWの場合）。旧版だと同定するために使います（[BOOTFW_UPDATE.md](BOOTFW_UPDATE.md)の1）
4. 自動更新が止まっていることを確認します。RC5.1の起動fileは、Ubuntuのkernel更新で上書きされることがあります。

   ```
   systemctl is-enabled apt-daily.timer apt-daily-upgrade.timer unattended-upgrades.service      # disabledが3つ
   ```

   `enabled`があれば、`sudo systemctl disable --now <名前>`で止めます。

5. SSHと`sudo`がpassword入力なしで使えることを確認します。

   ```
   ssh -o BatchMode=yes <user>@<address> 'sudo -k; sudo -n true' && echo OK
   ```

## 2. HostでLinux platformを作る

材料のinitrdは、KR260にある**標準Ubuntuのもの**を使います（名前が`-xilinx`で終わるもの）。

```
# KR260
ls /boot/initrd.img-*-xilinx
lsinitramfs /boot/initrd.img-<version>-xilinx | grep fsck.ext4       # 表示されなければ、sudo update-initramfs -uは使わず、下の注意を読む
sudo install -m 0600 -o "$USER" /boot/initrd.img-<version>-xilinx ~/

# Host
scp '<user>@<address>:initrd.img-*' .
git clone --branch rc5.2 https://github.com/yyasuda/p4fab_kr260_rc5_platform.git && cd p4fab_kr260_rc5_platform
make check-host
make fetch-source SOURCE_DIR=<download先>
make kernel  OUT=<新しいdirectory> SOURCE_DIR=<download先>
make package OUT=<同じdirectory> BASE_INITRD=<initrdのpath>
make verify  RELEASE=<同じdirectory>/platform-single/release
scp -r <同じdirectory>/platform-single/release <user>@<address>:p4fab-platform-release
```

`make package`が`kernel identity mismatch: System.map`で止まったら、値を書き換えずに[BUILD_TOOLCHAIN.md](BUILD_TOOLCHAIN.md)を見てください。

**注意：** RC5.1が既定の機体では、`update-initramfs`が`flash-kernel`を呼び、RC5.1の`boot.scr.uimg`を上書きすることがあります。`fsck.ext4`がない場合は、`sudo mkinitramfs -o ~/initrd.img-<version>-xilinx <version>-xilinx; sudo chown "$USER" ~/initrd.img-*`で、`/boot`を変えずに作ります（この方法はP4Fabの材料としては未確認）。

## 3. 標準Ubuntuを起動できるようにする

RC5.1の機体では、`image.fit`が標準Ubuntu用でないことがあります。KR260で実行します。RC5.1の起動設定は変わりません。

```
cd ~/p4fab-platform-release
sudo target/prepare-ubuntu-boot.sh          # PREPARE_UBUNTU_BOOT_PASS
```

`not needed`と出た場合は、すでに準備ができています。

再起動し、UARTで自動起動を止めて、標準Ubuntuが起動することを1回確認します。**`saveenv`は実行しません。**

```
setenv boot_scripts boot-ubuntu.scr.uimg; run bootcmd
```

確認したら、もう一度再起動します（既定のRC5.1に戻ります）。

## 4. RC5.2を並べて導入する

RC5.1を動かしたままで実行できます。既定の起動先はRC5.1のままです。RC5.1のkernel、module、設定は変わりません。

```
cd ~/p4fab-platform-release
sudo target/check-target.sh . <iface>            # CHECK_TARGET_PASS
sudo target/install-platform.sh . <iface>        # INSTALL_PLATFORM_PASS id=<id>
```

`NOTE`には、自分で作ったnetwork設定などが表示されます。変更はされません。`NOTE not the file of RC4 to RC5.1`と出たfileは、次の5で止まる原因になります。自分のfileなら別の場所へ移し、そうでなければ元の内容に戻します。

## 5. 1回だけ起動し、既定にする

1. 再起動し、UARTで自動起動を止めて入力します。名前は4の最後に表示されたものです。

   ```
   setenv boot_scripts p4fab-<id>.scr.uimg; run bootcmd
   ```

2. 既定にします。検査に1つでも通らなければ、何も変わりません。RC5.1の`eth0`／`eth1`の設定は、ここで保存してから取り除かれます。

   ```
   sudo /usr/lib/p4fab-platform/<id>/activate-platform.sh <iface>       # ACTIVATE_PLATFORM_PASS
   ```

3. 再起動し、手入力なしで起動することと、検査を確認します。

   ```
   P=/usr/lib/p4fab-platform/<id>
   uname -r                                                                   # 6.8.0-1035-xilinx-p4fab-rc52
   ls -d /usr/lib/modules/6.8.0-1035-xilinx-06a1k2                              # RC5.1用も残っている
   sudo $P/check-platform.py --dir $P --stage active --mgmt-iface <iface>     # CHECK_PLATFORM_PASS
   ```

途中でやめる場合は、2の前なら、再起動すればRC5.1に戻ります。

## 6. BootFWを確認し、必要なら1.07へ更新する

**必ず5が終わってから行います。** RC5.1の元のboot scriptは、1.07ではCPU portを使えるようにできません。RC5.2のboot scriptは、RC5.1用のBootFWでも1.07でも動きます。

[BOOTFW_UPDATE.md](BOOTFW_UPDATE.md)に従います。旧BootFWと同定できない場合は、更新せずに止まります。1.07へ更新した後は、旧BootFWへ戻しません。

## 7. RC5.3のruntimeを作って導入する

[INSTALL_NEW.md](INSTALL_NEW.md)の7〜9と同じです。RC5.1のpackageは使えません。2段階目のrepository（tag `rc5.3`）で作り直します。RC5.1とは別のdirectoryにcloneし、packageも別の場所に保存してください。

## 戻すとき

**標準Ubuntuへ戻します。** RC5.2の稼働中に実行できます。`ROLLBACK_PLATFORM_PASS`が出るまで再起動しません。

```
sudo /usr/lib/p4fab-platform/<id>/rollback-platform.sh ubuntu <iface>
```

再起動後は標準Ubuntuです。P4Fabの自動loadは動きません。RC5.2を取り除く場合は、続けて次を実行します。RC5.1のfileは消えません。

```
sudo p4fab-autoload uninstall                                   # 自動loadを導入していた場合
sudo /usr/lib/p4fab-platform/<id>/uninstall-platform.sh         # UNINSTALL_PLATFORM_PASS
```

BootFWは1.07のままです。標準Ubuntuは1.07で動きます。

### RC5.1を起動し直す（開発・検証環境だけ）

利用者向けの手順ではありません。旧環境を調べる必要がある場合に使います。

- `rollback-platform.sh previous <iface>`で、直前のactivateの前の起動先へ戻ります。最後の行が`default=previous`であることを確認します。戻るのは、起動設定（`boot.scr.uimg`、`flash-kernel`の設定、`current`のlink）と、保存しておいたRC5.1のnetwork設定です。moduleとRC5.2用の設定には触れません。
- **1.07では、RC5.1の元のboot scriptはCPU portを使えるようにしません。** 1.07のまま使うので、CPU portを除いた範囲で動かすことになります。旧BootFWへは戻しません。
- runtimeは、**保存しておいたRC5.1のinstallerとpackage**で導入します。
- RC5.1には直接loadの問題があります。packageの中の`p4fab-load`と`load.sh`を直接実行しないでください。
- `flash-kernel`からの保護がなくなるので、自動更新は止めたままにします。

## 移行が終わった後

RC5.2が安定して動くことを確認したら、「考え方」に挙げたRC5.1のfileは消して構いません。
