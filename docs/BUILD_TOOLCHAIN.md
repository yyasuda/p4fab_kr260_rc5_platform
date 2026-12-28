# Buildに使うtoolchainと、`System.map`の検査

## 検証済みの版

Ubuntu 22.04（x86_64）と、次のpackageでbuildし、検証しました（2026-12-27）。同じ一覧が`kernel/validated-toolchain.txt`にあります。

| Package | 検証した版 | 条件 |
|---|---|---|
| `gcc-11-aarch64-linux-gnu` | `11.4.0-1ubuntu1~22.04.4cross1` | GCC `11.4.0`が必須 |
| `binutils-aarch64-linux-gnu` | `2.38-4ubuntu2.14` | binutils `2.38`が必須 |
| `gcc-aarch64-linux-gnu` | `4:11.2.0-1ubuntu1` | |
| `gcc-11`（Host用） | `11.4.0-1ubuntu1~22.04.5` | |
| `binutils`（Host用） | `2.38-4ubuntu2.14` | |
| `bison` | `2:3.8.2+dfsg-1ubuntu0.22.04.1` | |
| `flex` | `2.6.4-8build2` | |
| `bc` | `1.07.1-3build1` | |
| `libssl-dev` | `3.0.2-0ubuntu1.31` | |
| `kmod` | `29-1ubuntu1.1` | |
| `u-boot-tools` | `2022.01+dfsg-2ubuntu2.9` | |
| `device-tree-compiler` | `1.6.1-1` | |
| `zstd` | `1.4.8+dfsg-3build1` | |

`make check-host`は、必須の版と違えば`HOST_CHECK_FAIL`で止まります。それ以外の違いは`NOTE`として表示し、止めません。自分が使った版は、releaseの`build-record.env`に残ります。

## `System.map`の検査で止まったとき

`make package`は、できたkernelの`System.map`（symbolの配置表）のSHA-256を、`kernel/kernel-identity.env`の値と比べます。合わないと、`kernel identity mismatch: System.map`と表示して止まります。

**原因を確かめずに、`kernel-identity.env`の値を書き換えないでください。** この検査は、検証したものと違うkernelを導入しないためのものです。値だけを合わせると、違いを見落とします。

正しいsourceからbuildしても、compilerのpackageが変わると止まることがあります。kernelには、compilerの版の文字列（例: `Ubuntu 11.4.0-1ubuntu1~22.04.4`）が入ります。この文字列の長さが変わると（例: `22.04.9`から`22.04.10`）、後ろのsymbolの位置がずれます。GCC本体が同じ`11.4.0`でも起こります。

次の順で確かめます。

1. `make check-host`を実行し、`NOTE`が出たpackageを見る。
2. sourceに変更がないことを確かめる: `git status`が空で、releaseのcommitである。
3. `NOTE`が出た場合は、上の表の版にそろえた環境（別のUbuntu 22.04、chroot、containerなど）を用意し、**新しい`OUT`で**最初からbuildする。普段使うHostのpackageを無理に古い版へ戻す必要はない。
4. それでも合わない、または古い版が入手できない場合は、導入せずに、表示された値、`make check-host`の結果、`build-environment.txt`を添えてこのrepositoryへ報告する。

期待値の更新は、このrepositoryの開発者が行います。以前のkernelと、symbolの名前と順序、object、moduleを比べ、差をすべて説明できた場合だけ更新し、KR260で確認します（[PLATFORM_CONTRACT.md](PLATFORM_CONTRACT.md)の「Kernelを変えるとき」）。

`vmlinux.symvers`、設定、source、patchの不一致は、compilerのpackage版では起こりません。sourceが違うか、途中で変更されています。
