# BootFWの確認と更新

このplatformは、AMD標準BootFW**1.07**で検証しています。ここでは、いまのBootFWを調べ、必要なときだけ1.07へ更新します。更新するときは、いま起動できている面を必ず残します。

> **実機での確認範囲：** 独自BootFWから1.07への更新、試験起動、validationは確認済みです。**工場出荷時のBootFWからの更新は未確認です。**

## 1. いまの版を調べる

`xmutil bootfw_status`の`Revision Info`は、版の判定に使わないでください。中身が違うBootFWでも`v1.07`と表示することがあります（実機で確認）。AMDのwikiにも、この表示は更新しても変わらないと書かれています。

KR260で実行します。

```
sudo xmutil bootfw_status
for s in A B; do
  m=$(sed -n "s/^\(mtd[0-9]*\):.*\"Image $s (.*/\1/p" /proc/mtd)
  echo "Image $s $m $(sudo head -c 1935432 /dev/${m}ro | sha256sum | cut -c1-64) $(sudo head -c 13631488 /dev/${m}ro | grep -ao 'k26-smk-kr-sdt-v[0-9.]*-[0-9]*' | head -1)"
done
```

`Last Booted Image`が、いま起動している面です。UARTでは、起動直後の`MultiBootOffset`が`0x40`ならImage A、`0x1F0`ならImage Bです。

いま起動している面の値を、上から順に比べます。**版の文字列だけでは同定しません。** 独自に作ったBootFWにも`v1.07`の文字列が入っていることがあります。

| 判定 | 条件 | すること |
|---|---|---|
| 1.07 | SHA-256が`152f026f9ec0288e7231053d9ea1bca1dd48bcbc7a2e392918e8514bc115c40f` | 更新は不要 |
| 1.07より新しい | 版の文字列が1.07より大きい（1.08など） | **更新しない。** 古い版へ戻さず、ここで止めます。このplatformは1.07以外で未検証です |
| 既知の旧版 | 下の「旧版の同定」のどれかに当てはまる | 2へ進む |
| 不明 | どれにも当てはまらない | **更新しない。** 1.07で上書きすると、新しい版や、別の用途のBootFWを失うことがあります。下の「不明な場合」へ |

### 旧版の同定

次のどちらかで確かめます。

- **元の`BOOT.BIN`が手元にあり、由来が分かっている。** AMDから入手した1.07より古い版か、以前P4Fab用に作ったものです。QSPIの内容と一致することを確認します。

  ```
  n=$(stat -c %s <BOOT.BIN>); sha256sum < <BOOT.BIN>; sudo head -c $n /dev/<起動中の面のmtd>ro | sha256sum      # 2つが同じ
  ```

- **BootFWを一度も書き換えていないAMD製のKR260で、版の文字列が1.07より小さい。** この場合の更新は、AMDが案内している操作です。P4Fabの実機では未確認です。

### 不明な場合

書き込まずに、次を記録します。

```
sudo xmutil bootfw_status > ~/bootfw-status.txt
for m in <Image Aのmtd> <Image Bのmtd>; do sudo cat /dev/${m}ro > ~/$m.bin; done; sha256sum ~/mtd*.bin
```

このKR260を以前使っていた人や、入手元に確認してください。由来が分かり、旧版だと確かめられた場合だけ、2へ進みます。分からないままなら、このKR260への導入はここで止めます。

## 2. 更新する

1. [AMDのBootFW更新page](https://xilinx-wiki.atlassian.net/wiki/spaces/A/pages/3020685316/Kria+SOM+Boot+Firmware+Update)から「KR260 Boot FW 1.07」を取得します（AMD accountが必要）。1,935,432 bytesで、SHA-256が上の表の値と一致することを確認します。**一致しないfileは書き込まないでください。**
2. **UARTを記録しながら、電源を切って入れ直します。** 自動起動は止めず、U-Bootで何も入力しません。起動したら次を確認し、1つでも違えば中止します。
   - `xmutil bootfw_status`の`Last Booted Image`と、UARTの`MultiBootOffset`が同じ面を示す。**違う場合は更新もvalidationもしません。** `xmutil`は、`Last Booted Image`を基に書込み先と確定する面を決めるので、対象を誤ります。
   - U-Bootの`mmio_write`などで起動面を指定した起動（[RECOVERY.md](RECOVERY.md)の3）ではない。その状態では、`Last Booted Image`が実際の面と食い違います。
   - 両面とも`Bootable`で、`Requested Boot Image`が起動中の面である。`Non Bootable`の面があれば、前の更新が途中です。先にその面をどうするか決めます。
   - 上書きされる面（いま起動していない面）の中身を失ってよい。必要なら、その`BOOT.BIN`を別に持っている。
3. 書き込みます。いま起動していない面に書かれます。

   ```
   sha256sum <BOOT.BIN>
   sudo xmutil bootfw_update -i <BOOT.BIN>
   ```

4. 1のcommandをもう一度実行し、新しい面が1.07のSHA-256になったこと、元の面のSHA-256が変わっていないことを確認します。新しい面は、この時点では`Non Bootable`と表示されます。試験起動待ちの正常な状態です。
5. `sudo poweroff`の後、電源を切って入れ直します。
6. 起動したら、**次の再起動の前に**確認します。
   - `Last Booted Image`が新しい面である。UARTの`MultiBootOffset`も同じ面を示す。**食い違っていたら`-v`を実行しません。**
   - Linuxが起動し、管理用SSHが使える。platformを導入済みなら、`check-platform.py`もPASSする。
7. すべて合っていれば確定します。

   ```
   sudo xmutil bootfw_update -v
   sudo xmutil bootfw_status       # 両面ともBootable、Requestedは新しい面
   ```

8. もう一度再起動し、新しい面から起動することを確認します。

起動しない、または6が合わないときは、`-v`を実行せずに[RECOVERY.md](RECOVERY.md)へ進みます。

## 注意

- 確定していない面は、起動のたびにもう一方の面と交互に選ばれます（実機で確認）。確定前に何度も再起動すると、どちらで動いているか分からなくなります。
- Ubuntu 24.04では、`apt`でpackageを更新した後に`xmutil bootfw_*`が動かなくなる既知問題をAMDが挙げています。BootFWの更新は、packageの更新より先に行ってください（この記載は検索結果の抜粋で確認したもので、page本文は確認できていません）。
- **1.07へ更新した後、以前の独自BootFWへは戻しません。** RC5.2は1.07だけを対象にします。もう一方の面に残る旧BootFWは、1.07の面が壊れたときの予備です。
- 書き直さずに起動面だけを恒久的に切り替える方法は、確認できていません（`xmutil`の説明には見つかりませんでした。Image Recovery Toolで変更できるとAMDの文書にありますが、試していません）。面を切り替える目的で`bootfw_update -i`を使わないでください。正常な面を上書きします。
- 更新はmicroSDではなくKR260本体のQSPIに残ります。microSDを替えても元に戻りません。
