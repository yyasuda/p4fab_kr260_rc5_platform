# 新品のKR260へ導入する

P4Fabを入れたことがないKR260のための手順です。以前のP4Fabが入っている機体は[MIGRATE_FROM_RC51.md](MIGRATE_FROM_RC51.md)を使ってください。`<…>`は自分の環境の値に置き換えます。

> **確認の範囲：** 3〜10は、AMD公式1.07で起動しているKR260で、この文書のcommandを実機で実行しました（2026-12-28。kernelとFPGAは、先に同じ手順でbuildしたものを使用）。1と2は、同じ内容の設定を以前に実機で行いましたが、この文書のとおりには通していません。11の自動更新を有効にした長期運用と、**工場出荷時のBootFWからの更新は未確認です。** この確認では、2段階目もRC5.2でした。

**1段階目はtag `rc5.2`、2段階目はtag `rc5.3`を使います。** 途中でcloneする1段階目の中の文書は古いので、最後まで[`main`のこの文書](https://github.com/yyasuda/p4fab_kr260_rc5_platform/blob/main/docs/INSTALL_NEW.md)を見て進めてください。

## 用意するもの

- KR260、microSD（16 GB以上）、UART用のUSB cable、USB Ethernet adapter
- 1段階目用のHost（x86_64、Ubuntu 22.04）
- 2段階目用の環境（Vivado 2026.1、VNP4 2.5のlicenseなど。2段階目の`BUILD.md`）。同じHostで構いません

この文書では、KR260のloginを`<user>`、管理用addressを`<address>`と書きます。

## 1. Ubuntuを書き込んで起動する

1. [Ubuntuの配布page](https://ubuntu.com/download/xilinx)から、Kria用のUbuntu 24.04 imageを取得します。検証したのは`iot-limerick-kria-classic-server-2404-classic-24.04-x07-20250423.img.xz`（SHA-256 `a724dd61d1020000fc68fa0794e4fc8c26a136e89d5c0c09fa0d6d1255a368da`）です。SHA-256は手元で計算した値で、配布元の値は見つかっていません。
2. microSDへ書き込みます。**disk名を間違えると、そのdiskの内容がすべて消えます。**

   ```
   lsblk -o NAME,SIZE,TRAN,MODEL,SERIAL      # cardを挿す前後で比べ、増えたdiskを使う
   xz -dc <image>.img.xz | sudo dd of=/dev/<disk> bs=4M conv=fsync status=progress
   ```

3. UARTをHostにつなぎ、`picocom -b 115200 /dev/<UART>`などで開きます。
4. USB Ethernetは、**LAN cableを抜いたまま**電源を入れます。起動直後の自動更新を防ぐためです。
5. UARTから`ubuntu`／`ubuntu`でloginし、passwordを変更します。最初の起動は数分かかることがあります。Ubuntuが起動しない場合は、BootFWが古い可能性があります。[RECOVERY.md](RECOVERY.md)の4でBootFWを更新してください。
6. 導入が終わるまで、自動更新を止めます。

   ```
   sudo systemctl disable --now apt-daily.timer apt-daily-upgrade.timer unattended-upgrades.service
   sudo snap refresh --hold
   ```

7. LAN cableをつなぎます。

## 2. SSHとsudoを設定する

以後の導入は、password入力のないSSHと`sudo`を使います。

> **注意：** この設定をすると、SSHの秘密鍵を持つ人は、KR260の管理者権限を使えます。信頼できるnetworkだけで使ってください。

1. UARTで、管理用interface名、address、host keyを調べます。以後、USB Ethernetのinterface名を`<iface>`と書きます。

   ```
   ip -br link; ip -br address
   ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
   ```

2. Hostから公開鍵を登録します。表示されるfingerprintが1と同じことを確認して`yes`と答えます。鍵がなければ、先に`ssh-keygen -t ed25519`で作ります。

   ```
   ssh-copy-id <user>@<address>
   ```

3. KR260で、loginしている利用者の`sudo`をpasswordなしにします。

   ```
   echo "$USER ALL=(ALL) NOPASSWD: ALL" | sudo tee /etc/sudoers.d/99-p4fab-nopasswd
   sudo chmod 0440 /etc/sudoers.d/99-p4fab-nopasswd && sudo visudo -c
   ```

4. Hostから確認します。何も聞かれずに`OK`が出れば完了です。

   ```
   ssh -o BatchMode=yes <user>@<address> 'sudo -k; sudo -n true' && echo OK
   ```

## 3. BootFWを確認する

[BOOTFW_UPDATE.md](BOOTFW_UPDATE.md)に従います。1.07なら更新は不要です。更新する場合は、**platformの導入より先に**済ませます。

## 4. initrdを作り直す

公式imageのinitrdには`fsck`がなく、材料に使えません。KR260で作り直します。`missing firmware`の警告は無視して構いません。

```
sudo update-initramfs -u -k "$(uname -r)"
lsinitramfs "/boot/initrd.img-$(uname -r)" | grep fsck.ext4       # 表示されればよい
sudo install -m 0600 -o "$USER" "/boot/initrd.img-$(uname -r)" ~/
sudo reboot
```

標準Ubuntuが起動することを確認し、Hostへcopyします。

```
scp '<user>@<address>:initrd.img-*' .
```

## 5. HostでLinux platformを作る

```
git clone --branch rc5.2 https://github.com/yyasuda/p4fab_kr260_rc5_platform.git
cd p4fab_kr260_rc5_platform
make check-host                                   # 足りないpackageを表示する
make fetch-source SOURCE_DIR=<download先>
make kernel  OUT=<新しいdirectory> SOURCE_DIR=<download先>
make package OUT=<同じdirectory> BASE_INITRD=<initrdのpath>
make verify  RELEASE=<同じdirectory>/platform-single/release
```

`make package`が`kernel identity mismatch: System.map`で止まったら、値を書き換えずに[BUILD_TOOLCHAIN.md](BUILD_TOOLCHAIN.md)を見てください。

できたreleaseには、自分のKR260のinitrdの内容が入っています。他人に配布しないでください。

## 6. KR260へ導入する

1. releaseをcopyします。

   ```
   scp -r <同じdirectory>/platform-single/release <user>@<address>:p4fab-platform-release
   ```

2. KR260で検査し、導入します。既定の起動先は、まだ標準Ubuntuのままです。

   ```
   cd ~/p4fab-platform-release
   sudo target/check-target.sh . <iface>            # CHECK_TARGET_PASS
   sudo target/install-platform.sh . <iface>        # INSTALL_PLATFORM_PASS id=<id>
   ```

3. 1回だけP4Fabで起動します。再起動し、UARTで自動起動を止めて入力します。**`saveenv`は実行しません。** `p4fab-<id>.scr.uimg`は、2の最後に表示された名前を使います。

   ```
   setenv boot_scripts p4fab-<id>.scr.uimg; run bootcmd
   ```

4. 起動したら、既定にします。検査に1つでも通らなければ、何も変わりません。

   ```
   sudo /usr/lib/p4fab-platform/<id>/activate-platform.sh <iface>       # ACTIVATE_PLATFORM_PASS
   ```

5. 再起動し、手入力なしでP4Fabが起動することを確認します。

   ```
   P=/usr/lib/p4fab-platform/<id>
   sudo $P/check-platform.py --dir $P --stage active --mgmt-iface <iface>     # CHECK_PLATFORM_PASS
   ```

戻すときは、`rollback-platform.sh ubuntu <iface>`、再起動、`uninstall-platform.sh`の順です（[README](../README.md)）。uninstall後も、次のものは残ります。不要なら、中を確かめてから自分で消してください。

- `~/p4fab-runtime`（導入したpackage、Server、設定、log）
- `~/p4fab-platform-release`、`~/initrd.img-*`（この手順でcopyしたfile）
- `/usr/lib/firmware/xilinx/p4fab-runtime`（FPGAのload用のdirectory。中は空）

標準Ubuntuの起動が途中で止まったときは、[RECOVERY.md](RECOVERY.md)の「標準Ubuntuの起動が途中で止まったとき」を見てください。

## 7. FPGA側を作る

2段階目のrepositoryを使います。必要なtool、設定項目、commandの詳細は、そのrepositoryの`RUNTIME_BUILD_PROCEDURE.md`が正本です。

```
git clone --recurse-submodules --branch rc5.3 https://github.com/yyasuda/p4fab_kr260_rc5.git
cd p4fab_kr260_rc5
scripts/check_platform_compatibility.sh <1段階目のrepository>      # 2つの版が合うこと
cp config/local.mk.example config/local.mk                       # Vivadoとlicenseのpathを書く
make check-tools
```

`make check-tools`は、licenseの期限までは調べません。VNP4のlicense（`sdnet_p4`など）が有効かを、`lmutil lmdiag sdnet_p4`などで先に確認します。VNP4の評価licenseで作ったFPGAは、load後およそ48時間で転送が止まることがあります。

続けて、bitstream（Stage A）、P4Runtime Server、TargetConfig、runtime package（Stage B）の順に作ります。できたpackageは、次のbuildで消えない場所へcopyします。

## 8. runtimeを導入する

KR260がP4Fabのkernelで動いている状態で、Hostから実行します。`~/p4fab-runtime`は自動で作られます。

```
cp p4runtime/server/config/server-rc5-nondfx.yaml.example <server.yaml>
TARGET_HOST=<address> TARGET_USER=<user> MGMT_IFACE=<iface> \
  TARGET_STAGE_DIR=/tmp/p4fab-<任意の名前> P4RUNTIME_PYTHON=<p4runtime-shell 0.0.6のpython> \
  scripts/install_p4runtime.sh --package <package> --server <vnp4rs> \
  --server-sha256 <vnp4rsのSHA-256> --server-config <server.yaml> --grpc-addr <address>:50051
```

platformとpackageが合わなければ、FPGAを書き換える前に止まります。`P4FAB_P4RUNTIME_INSTALL_PASS`で完了です。FPGAの内容は再起動で消えます。起動のたびに同じcommandを実行するか、10で自動loadを有効にします。

## 9. 動作を確認する

1. KR260で状態を確認します。

   ```
   P=/usr/lib/p4fab-platform/<id>
   sudo $P/check-platform.py --dir $P --stage running --mgmt-iface <iface>
   sudo env MGMT_IFACE=<iface> bash ~/p4fab-runtime/current/runtime-helper/audit.sh
   sudo ~/p4fab-runtime/current/p4fab-stats show
   ```

   `audit.sh`と`p4fab-stats`は、**FPGAをloadする前に実行しないでください**（bus errorで止まります）。

2. 各portから通信し、`p4fab-stats`の数が増えることを確認します。portの対応と試験例は、2段階目の`docs/runtime-validation.md`にあります。

## 10. 起動時の自動loadを設定する（任意）

**既定はManual**で、起動時には何もloadしません。Automaticにすると、起動の約90秒後に導入処理が始まり、検査、FPGAのload、P4Runtime Serverの起動を1回だけ行います。先に検査をするので、FPGAのloadが始まるのは90秒後ではありません。検証した環境では、起動の約135秒後でした（保証値ではありません）。

```
# Host（2段階目のrepository）。この時点ではManualのまま
TARGET_HOST=<address> TARGET_USER=<user> scripts/install_autoload.sh       # P4FAB_AUTOLOAD_INSTALL_PASS

# KR260。8の導入が成功した後、同じ起動中に実行する
sudo p4fab-autoload automatic
p4fab-autoload status
sudo p4fab-autoload manual        # やめるとき
```

検査に通らなければloadしません。失敗しても再試行せず、LinuxとSSHはそのまま使えます。評価licenseの約48時間の停止は防げません。詳細は、2段階目の`RUNTIME.md`「起動時の自動load」にあります。

## 11. 自動更新を戻すか決める

自動更新を元に戻すかを決めます。P4Fabの起動fileはkernel更新から保護されていますが、自動更新を有効にした長期運用は試していません。

```
sudo systemctl enable --now apt-daily.timer apt-daily-upgrade.timer unattended-upgrades.service
sudo snap refresh --unhold
```
