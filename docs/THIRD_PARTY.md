# 同梱している第三者の部品

確認日: 2026-11-29

**同梱している第三者の部品は無い。** ライセンスの表記を足す義務のある部品は、今は無い。

## 確かめたこと
| 対象 | 結果 |
|---|---|
| `project.yml` の `packages` | `TerrapinCore` と `TerrapinIPC` だけ。どちらもこのリポジトリの中（`Packages/`）にある |
| `Packages/*/Package.swift` の dependencies | `TerrapinCore` は `TerrapinIPC` に依存するだけ。外部のパッケージは無い |
| フォント | 同梱していない（`.ttf` `.otf` `.woff` が無い） |
| 画像 | Finder 拡張のバッジ 6 種とツールバー画像だけ。ツールバー画像は `Scripts/make-toolbar-icon.py` で作っている。バッジの画像は Phase 0 のコミットで入れたもので、作り方を残したスクリプトは無い（外部から取り込んだ記録は無い） |
| メニューバーのアイコン | Apple の SF Symbols の `tortoise.fill` を、システムの機能で呼んでいる。ファイルとしては同梱していない |
| TortoiseGit | コードにも画像にも流用は無い。名前が出るのは、README の説明と、ソースのコメント（「TortoiseGit 相当」など、機能を参考にした旨）だけ |

## 実行時に使うもの（同梱していない）
- システムの `git`（Mac に入っているもの）。Terrapin は子プロセスとして呼ぶだけで、取り込んでいない。
- Git LFS、`git svn` など、利用者が入れたコマンド。同じく呼ぶだけ。

## 開発時に使うもの（成果物に入らない）
- XcodeGen（`project.yml` から Xcode のプロジェクトを作る）。

第三者の部品を足すときは、この文書に名前・バージョン・ライセンス・表記の義務を書き、必要なら `NOTICE` に追記する。
