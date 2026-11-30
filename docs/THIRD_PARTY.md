# 同梱している第三者の部品

確認日: 2026-11-29（ロゴの書体の項は 2026-11-30）

**アプリに同梱している第三者の部品は無い。** アプリの成果物にライセンスの表記を足す義務のある部品は、今は無い。リポジトリの中には、ロゴを作るための書体の字形のデータがある（下の「ロゴの書体」）。

## 確かめたこと
| 対象 | 結果 |
|---|---|
| `project.yml` の `packages` | `TerrapinCore` と `TerrapinIPC` だけ。どちらもこのリポジトリの中（`Packages/`）にある |
| `Packages/*/Package.swift` の dependencies | `TerrapinCore` は `TerrapinIPC` に依存するだけ。外部のパッケージは無い |
| フォント | アプリに同梱していない（`.ttf` `.otf` `.woff` が無い）。ロゴの字形のデータは下の「ロゴの書体」 |
| 画像 | アプリのアイコン・メニューバーの画像・Finder のツールバー画像・Finder 拡張のバッジ 6 種。アイコンとメニューバー・ツールバーの画像は `docs/design/icons/final-s2.mjs` で自作の絵から描き出している。バッジの画像は Phase 0 のコミットで入れたもので、作り方を残したスクリプトは無い（外部から取り込んだ記録は無い） |
| メニューバーのアイコン | 自作の画像（`menubar-terrapin`）。Apple の SF Symbols は使っていない |
| TortoiseGit | コードにも画像にも流用は無い。名前が出るのは、README の説明と、ソースのコメント（「TortoiseGit 相当」など、機能を参考にした旨）だけ |

## ロゴの書体（リポジトリの中だけ。アプリには入らない）
| 書体 | バージョン | ライセンス | 著作権表示 | 使い方 |
|---|---|---|---|---|
| JetBrains Mono Bold | 2.304 | SIL Open Font License 1.1 | Copyright 2020 The JetBrains Mono Project Authors (https://github.com/JetBrains/JetBrainsMono) | 確定したロゴ（L2）の文字。字形をアウトライン化して SVG・PNG にした |
| Jost（wght 560） | 3.710 | SIL Open Font License 1.1 | Copyright 2020 The Jost Project Authors (https://github.com/indestructible-type/Jost) | 3 案のときの L3 の文字（採らなかった案。記録として残す） |

- 書体のファイル（`.ttf` など）は置いていない。`docs/design/logo/font-glyphs.json` に、2 つの書体から取り出した字形（`terrapin` などに使う数文字）のアウトラインがある。
- OFL 1.1 の本文（https://openfontlicense.org/open-font-license-official-text/ 、各書体の `OFL.txt` も同じ本文）で、次のことを確かめた。
  - 「Font Software」は、著作権者がこのライセンスで出したファイルの一式（定義）。
  - 条件 2: 書体（元のままでも改変したものでも）をソフトウェアと一緒に配るときは、各コピーに著作権表示とこのライセンスを含める。
  - 条件 5: 書体は改変したものも一部だけでも、このライセンスで配らなければならない。ただし「書体がこのライセンスのままでなければならない決まりは、書体を使って作った文書には当てはまらない」。
- ロゴの画像（SVG・PNG）は書体を使って作ったものなので、条件 5 のただし書きにより、ロゴの画像にライセンスの表記を付ける義務は無いと読める。
- `font-glyphs.json` は書体の一部を取り出したデータで、条件 2・5 の「改変した書体の一部」に当たると読める余地がある。安全側に取り、各書体の `OFL.txt` の写しを `docs/design/logo/licenses/` に置き、`NOTICE` に著作権表示とライセンスの所在を書き、このデータは OFL 1.1 のままとした。
- 予約された書体名（Reserved Font Name）は、どちらの `OFL.txt` にも宣言が無い。
- 紹介サイトの見本（`docs/site/mockups/`）と見本の画像は、端末に入っている Inter と JetBrains Mono で表示している（書体のファイルは置いていない）。本番のサイトで JetBrains Mono の書体のファイルを配るとき（`docs/site/DESIGN.md` の 5.3）は、条件 2 のとおり著作権表示とライセンスを添える。

## 紹介サイト（`site/`。アプリには入らない）
| もの | バージョン | ライセンス | 使い方 |
|---|---|---|---|
| Astro | 7.4.13 | MIT | サイトを静的な HTML にする（ビルドのときだけ。依存の sharp などもビルドのときだけ使い、配るのは出力だけ） |
| JetBrains Mono | 2.304 | SIL Open Font License 1.1（Copyright 2020 The JetBrains Mono Project Authors） | 可変フォントを太さ 400〜700・英数字と記号だけに絞った woff2 を、サイトから配る（改変した書体の一部）。条件 2・5 のとおり、OFL 1.1 のまま配り、ライセンスの本文を `site/public/fonts/JetBrainsMono-OFL.txt`（公開先では `/Terrapin/fonts/JetBrainsMono-OFL.txt`）として一緒に置く。予約された書体名の宣言は無い |

詳しくは `site/README.md`。

## 実行時に使うもの（同梱していない）
- システムの `git`（Mac に入っているもの）。Terrapin は子プロセスとして呼ぶだけで、取り込んでいない。
- Git LFS、`git svn` など、利用者が入れたコマンド。同じく呼ぶだけ。

## 開発時に使うもの（成果物に入らない）
- XcodeGen（`project.yml` から Xcode のプロジェクトを作る）。

第三者の部品を足すときは、この文書に名前・バージョン・ライセンス・表記の義務を書き、必要なら `NOTICE` に追記する。
