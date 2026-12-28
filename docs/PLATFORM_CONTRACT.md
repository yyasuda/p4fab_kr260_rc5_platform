# Platform contract

このplatformをbuildすると、releaseに`platform-contract.env`が入ります。FPGA側（`p4fab_kr260_rc5`）は、これを読んで互換性を確かめます。依存は一方向です。このrepositoryは、FPGA側のfileもbuild結果も使いません。

## このrepositoryが正本を持つもの

| File | 内容 |
|---|---|
| `abi/hardware-abi.env` | hardware ABI descriptor。address、port、GEMの役割、handshakeなど26項目 |
| `abi/csr-register-layout.tsv` | PAUSE設定registerの配置（9個） |
| `VERSION` | `platform_version` |

FPGA側は、descriptorと配置表のbyte一致の写しと、対応するversionの表を持ちます。

## Contractの主な項目

| 項目 | 意味 |
|---|---|
| `contract_version` | 形式の版（現在は`1`） |
| `platform_version`、`platform_id` | 版と、build結果ごとの識別子 |
| `platform_source_commit`、`platform_source_sha256` | buildに使ったsource |
| `hardware_abi_descriptor_sha256`、`csr_register_layout_sha256` | 上の2つの正本のSHA-256 |
| ABIの26項目 | descriptorの値 |
| `kernel_release`、`kernel_build`、`kernel_build_id` | kernelの識別。`kernel_build_id`はbuildごとに変わる |
| `module_*`、`*_sha256`、`fit_name`、`boot_script_name` | 導入物の識別 |
| `validated_bootfw` | 検証したAMD標準BootFWの版 |

file同士が一致しても、実際に動いているものが正しいとは限りません。KR260では`check-platform.py --stage running`が、稼働中のkernel、device tree、GEMまで確かめます。

## ABIを変えるとき

1. `abi/`を変更し、`VERSION`を上げる。
2. `make test`で、DTBとmacb patchとの一致を確認する。
3. FPGA側で、写しと対応表のSHA-256を更新する。
4. 両方を作り直して、KR260で確認する。

## Kernelを変えるとき

kernel名と、buildが満たすべき値は`kernel/kernel-identity.env`だけに書きます。Hostのscriptはこのfileを、KR260のscriptは`platform-contract.env`を読みます。`kernel-overlay/`の`@KERNEL_RELEASE@`は、package作成時に実際の名前へ置き換わります。`CONFIG_LOCALVERSION`が名前と違えば、scriptは始まる前に止まります。

**利用者に渡す版でmoduleの中身が変わるときは、kernel名も変えます。** 名前が同じだと、2つの版を並べて導入できません。

1. `kernel/kernel.config`の`CONFIG_LOCALVERSION`と、`kernel/kernel-identity.env`の`kernel_release`を変更する。名前は`6.8.0-1035-xilinx-p4fab-<英小文字と数字>`とする。
2. `config_sha256`と`source_identity_sha256`を更新し、`system_map_sha256`を`not-recorded`にする。
3. `VERSION`を上げ、FPGA側の`platform-compatibility.env`と`common_07d5k.sh`のkernel名を更新する。
4. `make kernel`と`make package`を実行する。packageは止まり、`System.map`のSHA-256を表示する。
5. 前の版との違いを確認してから、値を`kernel-identity.env`に記録してcommitする。
6. commitしたsourceで、もう一度buildする。

kernelに入るuser名、host名、時間帯は、`build-kernel.sh`が固定します（`p4fab@kr260`、UTC）。Hostの名前によって`System.map`が変わるのを防ぐためです。

`vmlinux_symvers_sha256`など、ほかの値が変わった場合も止まります。**原因を確かめずに値だけを書き換えることは認めません。** compilerのpackage版だけで`System.map`が変わる場合があります（[BUILD_TOOLCHAIN.md](BUILD_TOOLCHAIN.md)）。
