# 変更の受け入れとGit履歴

P4Fab独自のsourceへの変更は、MIT Licenseで受け入れる。第三者のsourceから派生したfileへの変更は、そのfileのlicenseに従う（`THIRD_PARTY_NOTICES.md`）。

## 履歴の規則

このrepositoryの履歴は、RC5.2のroot commit 1つから始まる。以前の開発repositoryの履歴には、再配布できないものと、開発環境の情報が含まれる。**今後も、その履歴をこのrepositoryへ入れない。**

- 以前の開発repositoryのbranchやtagを、merge、rebase、cherry-pick、`replace`、push、pull requestで持ち込まない。`--allow-unrelated-histories`を使わない。
- 以前の開発repositoryを、このrepositoryのcloneのremoteに登録しない。逆も同じ。
- 以前のものが必要なときは、fileの内容を確認し、このrepositoryの新しいcommitとして書く。commitやpatch file（`git am`）をそのまま移さない。
- 履歴を書き換えない。公開済みのtagを動かさない。
- commitとannotated tagの作者のe-mailには、GitHubのnoreply addressを使う。

pushの前に、root commitが1つだけで、公開したものと同じことを確かめる。

```bash
git rev-list --max-parents=0 --all        # 1行だけ
git rev-list --max-parents=0 rc5.2        # 上と同じ
```

## 入れないもの

- BOOT.BIN、AMDのtoolが生成したfile
- kernel、initramfs、DTB、FIT
- 秘密鍵、token、password、実際のMAC address、host名、内部のpath
