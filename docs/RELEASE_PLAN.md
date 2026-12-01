# 公開の準備の案（持ち主が決めるための材料）

作成日: 2026-11-29 ／ 更新日: 2026-12-01
対象: Issue #18 の残り、#21、#22、#32

この文書には公開の案と、決まったことの記録を書いています。最初のバージョン 0.1.0 は、2026-12-01 に公開しました（実行 46566969411。リリースとタグ v0.1.0、`Terrapin-0.1.0.dmg`。tap の Cask も同じ日に 0.1.0 になった）。以後の公開の手順は `docs/RELEASING.md` にあります。Homebrew の tap のリポジトリと紹介サイト（GitHub Pages）は、公開してあります（4 章の「公開前に済ませておくこと」を参照）。
凡例: **事実** = 公式の文書やリポジトリの中身で確かめた ／ **推測** = 根拠はあるが断定できない ／ **未確認** = 確かめられなかった

---

## 0. 決まったこと（2026-11-29、持ち主が決めた）

| 番号 | 質問 | 決まったこと |
|---|---|---|
| Q1 | 自動アップデートはどれにしますか | **A: 自前の通知だけ** |
| Q2 | 将来 Sparkle に移る前提で、署名鍵の置き場を今決めますか | **いいえ**（移るときに決める） |
| Q3 | Homebrew は自前の tap から始めますか | **はい**（自前の tap） |
| Q4 | 自前の tap のリポジトリ（`<owner>/homebrew-tap`）を作りますか | **はい（作成済み）**。`kajisho5/homebrew-tap`（公開）。2026-11-30 に確認した（2 章の「準備ができたこと」） |
| Q5 | Cask の更新の自動化はどちらにしますか | **A: tap 側が毎日見に行く** |
| Q6 | ライセンスはどれにしますか | **A: Apache-2.0**（`LICENSE`・`NOTICE` を置いた） |
| Q7 | 最初のバージョン番号は | **A: 0.1.0**（設定・スクリプトとも 0.1.0 で食い違いなし） |
| Q8 | タグでの公開を、先に試験しますか | **はい** |
| Q9 | 試験の前に、リリースを「下書き」で作るようにワークフローを直しますか | **はい（対応済み）**（`release.yml` は必ず下書きで作り、ハイフン入りのタグには試験用の印も付ける）。**2026-12-01 に改めた**（下の表） |
| Q10 | 誰かの Mac での手動確認（20 分）が済むまで、公開を待ちますか | **はい**（手動確認が済むまで公開を待つ）。**2026-12-01 に改めた**（下の表） |

### 改めたこと（2026-12-01、持ち主が決めた）
| 番号 | 前の決定 | 改めた決定 |
|---|---|---|
| Q9 | リリースは必ず下書きで作り、公開のボタンは持ち主が押す | **自動で公開する**。バージョンを上げる変更が `main` に入ると、`release.yml` が公開まで行う。下書きで作る経路（手動実行で `publish` をオフにしたときと、タグの push）は、試験用に残す |
| Q10 | 誰かの Mac での手動確認が済むまで、公開を待つ | **待たない**。手動確認は公開のあとでもよい |

改めた理由になった事実: Claude の作業環境からは、タグを送る操作も、リリースを作る・直す・消す操作も拒否される（HTTP 403）。できるのは、プルリクエストのマージと、ワークフローの手動実行。そのため、公開はワークフローの中のトークンが行う。手順は [RELEASING.md](RELEASING.md)。この文書の 1 章から後ろに残る「必ず下書き」「公開のボタンは持ち主が押す」「手動確認のあとで公開」という記述は、改める前の案と記録。

各章の最後の「持ち主に決めてもらうこと」は、決める前の材料として残しています。

### 決めたことの、今の状態（2026-12-01）
| 番号 | 状態 |
|---|---|
| Q1 | 実装済み。`UpdateNotifier`（`docs/DESIGN.md` 8.5）。自動の確認は既定でオフ（PR #96）で、ダウンロードも入れ替えもしない |
| Q3・Q4・Q5 | tap のリポジトリはある。中身は 2 章の「準備ができたこと」のとおり、まだ仮の値のところがある |
| Q6 | `LICENSE`・`NOTICE`・`docs/THIRD_PARTY.md` を置いた |
| Q7 | `Config/Base.xcconfig` の `MARKETING_VERSION` は 0.1.0 |
| Q8 | 手動実行での予行演習は済んだ（4 章の「予行演習の結果」。実行 46536792347）。下書きの作成まで通った。タグを送って始める経路はまだ動かしていない |
| Q9 | 改めた決定に合わせて、`release.yml` を自動で公開する形に直した（[RELEASING.md](RELEASING.md)）。自動のきっかけと、下書きにしない公開は、まだ GitHub Actions の上で動かしていない |
| Q10 | 手動確認（`docs/MANUAL_CHECK.md`）は、まだ誰もしていない（`docs/VERIFICATION.md`）。改めた決定では、公開はこれを待たない |

---

## 1. 自動アップデート（#32）

### 事実
- このアプリは、本体がメニューバーに常駐します。Dock には出ません（`App/Resources/Info.plist` の `LSUIElement` が true）。
- 本体はサンドボックス（アプリを囲って権限を絞る仕組み）の外です。Finder 拡張だけがサンドボックスの中です（`*.entitlements`）。
- アプリを置き換えたあと、新しい Terrapin を一度開くと、常駐サービスを自動で登録し直します（`README.md`「アプリを移動・更新したとき」）。
- 配布物は `Terrapin-<バージョン>.dmg` です。GitHub Release に添付されます（`release.yml`、runway の `mac-notarize.yml`）。
- ビルド番号（`CFBundleVersion`）は、ワークフローの実行回数（`GITHUB_RUN_NUMBER`）です（`Scripts/release-build.sh`）。

#### Sparkle（Mac アプリの自動アップデートの定番の部品）
- 最新の安定バージョン: **2.10.1**。リリース日は「10 月 25 日」（ページに年の表示なし。2026 年と推測）。macOS 12 以降が必要。このアプリの下限 macOS 14 は満たします。
  根拠: https://github.com/sparkle-project/Sparkle/releases/latest
- ライセンス: MIT 形式。中に BSD 2 条項形式（bsdiff）、zlib 形式（Ed25519 の実装）の部品があります。
  根拠: https://raw.githubusercontent.com/sparkle-project/Sparkle/2.x/LICENSE
- 鍵: `generate_keys` で EdDSA（更新ファイルの電子署名の方式）の鍵を作ります。秘密鍵は Mac のキーチェーンに入ります。`-x` で書き出し、`-f` で読み込みができます。公開鍵は `Info.plist` の `SUPublicEDKey` に書きます。配布サーバーと同じ所に秘密鍵を置かないよう書かれています。
  根拠: https://sparkle-project.org/documentation/
- appcast（更新情報の一覧ファイル）: 置き場所は `SUFeedURL` に書きます。`generate_appcast` が作り、署名も付けます。置き場所の指定（GitHub など）は公式に書かれていません。
  根拠: https://sparkle-project.org/documentation/ 、https://sparkle-project.org/documentation/publishing/
- 更新ファイルの形式: dmg・zip・tar・aar が使えます。
  根拠: https://sparkle-project.org/documentation/publishing/
- サンドボックス: 公式の案内は「本体がサンドボックスの中」の場合だけです。本体が外なら、その案内は飛ばしてよいとあります。**中の拡張だけがサンドボックス、という構成については書かれていません（未確認）。**
  根拠: https://sparkle-project.org/documentation/sandboxing/
- 常駐アプリ: Dock に出ないアプリでは、Sparkle 2.2 以降は更新の知らせが他の画面の前に割り込みません。「控えめな知らせ」（`supportsGentleScheduledUpdateReminders`）を実装するよう勧めています。
  根拠: https://sparkle-project.org/documentation/gentle-reminders/
- 秘密鍵を GitHub Actions の Secrets に入れて、CI で `--ed-key-file` に渡す方法は、公式の文書では**未確認**です。外部の記事やほかのアプリの手順書には、Secrets の値を一時ファイルに書いて `--ed-key-file` に渡し、終わったら消す例が複数ありました（推測の材料。個人の記事なので URL は載せません）。

#### GitHub Releases の API（自前の通知に使うもの）
- 「最新のリリース」は、下書きと試験的なリリース（prerelease）を除いた最新のものです。
  根拠: https://docs.github.com/en/rest/releases/releases#get-the-latest-release
- ログインなしの問い合わせは 1 時間に 60 回までです。
  根拠: https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api

#### Homebrew に任せる
- 自分で更新するアプリには、Cask に `auto_updates true` を書きます。ページを開くだけの「更新を確認」なら書きません。
  根拠: https://docs.brew.sh/Cask-Cookbook
- `auto_updates true` の Cask は、ふつうの `brew upgrade` で飛ばされることがあります。`--greedy` で含められます。
  根拠: https://docs.brew.sh/FAQ

### 選択肢の比較
| 観点 | (a) Sparkle | (b) 自前の通知 / (c) Homebrew |
|---|---|---|
| 軽さ・配布サイズ | 部品が増える。増える量は未確認（CI で測れる） | (b) コード数十行。(c) 増えない |
| 作りやすさ | 部品の組み込み・appcast 作り・控えめな知らせの実装が要る | (b) 簡単。(c) Cask を書くだけ |
| 鍵の管理 | EdDSA の秘密鍵が増える。漏れると危険、失うと更新を出せない | (b)(c) 新しい鍵は無し |
| 利用者の手間 | ボタン 1 つで入れ替え | (b) dmg を落として入れ替え。(c) `brew upgrade` |
| 将来性 | Mac の定番。長く使える | (b) あとで Sparkle に移れる。(c) brew を使う人だけ |
| Mac なしで確かめる | 入れ替えと再起動の動きは実機が要る | (b) 判定の部分は Linux でもテストできる。(c) CI の macOS で `brew install` を試せる |

#### Sparkle を入れる場合の注意（推測を含む）
- **鍵の置き場**: Secrets に入れれば CI で使えます。ただし Secrets は保存後に値を見られません（GitHub の画面の作り。出典の URL は未確認）。失うと、今の利用者に Sparkle で更新を届けられなくなります。別の場所（パスワード管理アプリなど）に控えが要ります。runway には、別のアプリ用に CI で更新の鍵を作る仕組み（`tauri-updater-key.yml`、公開鍵を `updater-keys/` に置く）があり、同じやり方を使える見込みです（推測）。
- **appcast の置き場**: 
  - GitHub Releases: 毎回のリリースに `appcast.xml` を添付し、`SUFeedURL` を `https://github.com/<owner>/Terrapin/releases/latest/download/appcast.xml` にする。最新のリリースの添付に飛ぶ URL は GitHub の公式の機能です（根拠: https://docs.github.com/en/repositories/releasing-projects-on-github/linking-to-releases ）。準備が要りません。
  - GitHub Pages: 別のブランチに置く。過去の更新の一覧を残しやすいが、設定と書き込みの手順が増えます。
- **常駐アプリでの知らせ**: メニューバーのアイコンに印を付け、メニューに「アップデートがあります」を出す形が合います（推測）。
- **更新後の登録し直し**: Sparkle は入れ替え後にアプリを開き直します。開き直した Terrapin が、場所とバージョンの違いに気付いて登録し直すはずです（推測。実機で未確認）。常駐サービスは本体と同じ実行ファイルなので、入れ替え中に古い常駐サービスが動き続ける点は、実機で確かめる必要があります（未確認）。
- **Finder 拡張**: 入れ替え後に Finder が新しい拡張を読むか、Finder の再起動が要るかは未確認です。
- **ビルド番号**: Sparkle はふつう `CFBundleVersion` で新旧を比べます（推測）。今の番号は実行回数なので、増え続ける点は合っています。

### おすすめ
**(b) 自前の通知 ＋ (c) Homebrew の Cask。** Sparkle は利用者が増えてから。
理由:
- 新しい秘密鍵を持たずに済みます。持ち主は Mac が無く、鍵の控えの管理が負担です。
- 入れ替えと再起動の動きを、Mac なしでは確かめられません。通知だけなら、判定の部分を CI でテストできます。
- 0.x の間は利用者が少なく、手で入れ替えてもらっても困りにくいです（推測）。
- (b) は Cask で `auto_updates` を書かない形になり、`brew upgrade` でそのまま更新できます。

(b) の中身の案: 1 日 1 回まで GitHub Releases の「最新」を見る → 自分より新しければメニューに「新しいバージョンがあります」→ 押すとリリースのページを開く。設定で止められるようにする。

### 持ち主に決めてもらうこと
- **Q1**: 自動アップデートは、A: 自前の通知だけ / B: Sparkle / C: Homebrew だけ、のどれにしますか。（おすすめ A。Homebrew の Cask は別に用意する）
- **Q2**: Sparkle の署名鍵の置き場を今決めますか。はい / いいえ。（おすすめ いいえ）

---

## 2. Homebrew Cask（#21）

Homebrew は Mac 用のソフトの入れ方の道具です。Cask はアプリの入れ方を書いたファイルです。tap は Cask を集めたリポジトリです。

### 事実
- 公式の tap（homebrew-cask）に入る条件の数字は、共通の規則にあります。GitHub のプロジェクトは「フォーク 30、ウォッチ 30、スター 75 のどれか以上」。**作者が自分で出す場合は「90、90、225 のどれか以上」**。**作って 30 日未満のリポジトリはふつう対象外**。
  根拠: https://docs.brew.sh/Package-Acceptance-Policy
- Cask 固有の条件: Gatekeeper（Mac の、身元の分からないアプリを止める仕組み）の確認に通ること。Gatekeeper を切る必要があるものは不可。
  根拠: https://docs.brew.sh/Acceptable-Casks
- Homebrew 5.0.0 の告知: 署名の無い Cask は非推奨。Gatekeeper の確認に通らない公式の Cask は 2026 年 9 月に止める。`--no-quarantine` は非推奨。
  根拠: https://brew.sh/2025/11/12/homebrew-5.0.0/
  - 食い違い: 外部の報告では、`--no-quarantine` は 4.7 で既に消えたとも書かれています。9 月に実際に止めたかは未確認です。このアプリは署名・公証をするので、影響は無い見込みです（推測）。
- 自前の tap: リポジトリ名は `homebrew-` で始めるのがおすすめ。Cask は一番上の `Casks` フォルダに置く。公式でない tap は、既定では利用者が信頼の操作（`brew trust`）をする必要がある、と書かれています。
  根拠: https://docs.brew.sh/How-to-Create-and-Maintain-a-Tap
- Cask の必須の項目: `version`、`sha256`、`url`、`name`、`desc`、`homepage` と、`app` など。`zap` は `brew uninstall --zap` のときだけ動く。`trash:` を `delete:` より優先。`uninstall` の `launchctl:` は launchd（Mac の常駐の仕組み）の登録を外し、`quit:` はアプリを終了させる。
  根拠: https://docs.brew.sh/Cask-Cookbook
- 新しいバージョンの見つけ方: `livecheck` の `:github_latest` が使える。GitHub の問い合わせの回数制限があるので、要るときだけ使うように書かれています。
  根拠: https://docs.brew.sh/Brew-Livecheck
- このリポジトリの最初のコミットは 2026-11-29 です（`git log`）。公式の tap の「30 日」の条件に、今は届きません（事実）。

### 選択肢の比較
| 観点 | 公式の tap | 自前の tap |
|---|---|---|
| 今すぐ出せるか | 出せない（30 日・スター数の条件） | 出せる |
| 利用者の手間 | `brew install --cask terrapin` | `brew install <owner>/tap/terrapin`。信頼の操作が要る場合あり |
| 更新の手間 | Homebrew 側の自動の仕組みに乗れる（推測） | 自分で用意する（下の自動化） |

### Cask の定義の案（`Casks/terrapin.rb`。ファイルはまだ作っていません）
README のアンインストール手順と `--unregister-agent` に合わせています。`<owner>` は持ち主のアカウント名に置き換えます。

```ruby
cask "terrapin" do
  version "0.1.0"
  sha256 "<リリースの dmg の SHA-256>"

  url "https://github.com/<owner>/Terrapin/releases/download/v#{version}/Terrapin-#{version}.dmg"
  name "Terrapin"
  desc "Finder extension with Git status badges and shortcut menus"
  homepage "https://github.com/<owner>/Terrapin"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :sonoma

  app "Terrapin.app"

  # 常駐サービスの登録を外してから、アプリを終了する
  uninstall early_script: {
              executable:   "#{appdir}/Terrapin.app/Contents/MacOS/Terrapin",
              args:         ["--unregister-agent"],
              must_succeed: false,
            },
            launchctl:    "com.seventh-well.terrapin.agent",
            quit:         "com.seventh-well.terrapin"

  # brew uninstall --zap のときだけ消すもの
  zap trash: [
    "~/Library/Application Support/Terrapin",
    "~/Library/Containers/com.seventh-well.terrapin.findersync",
    "~/Library/Group Containers/*.com.seventh-well.terrapin.shared",
    "~/Library/Preferences/com.seventh-well.terrapin.plist",
    "~/Library/Caches/com.seventh-well.terrapin",
    "~/Library/HTTPStorages/com.seventh-well.terrapin",
  ]
end
```

各行の根拠:
- `url` のファイル名: runway が `Terrapin-<タグから v を除いたもの>.dmg` を作る（`mac-notarize.yml`、事実）。
- `depends_on macos: :sonoma`: 対応の下限が macOS 14（`project.yml`、事実）。
- `launchctl` の名前: `App/Resources/LaunchAgent.plist.template` の `Label`（事実）。
- `quit` の名前: `project.yml` の `PRODUCT_BUNDLE_IDENTIFIER`（事実）。
- `~/Library/Application Support/Terrapin`: パスワード入力の補助ファイルなどの置き場（`AskPassScript.swift`、`CommitWindowStore.swift`、事実）。
- `Group Containers` の名前の先頭は Team ID です。この文書に書かないため `*` にしています。`trash:` が `*` を受け付けるかは未確認です。
- `Containers/...findersync`: サンドボックスの中の拡張の置き場（推測。名前の付き方は macOS の決まりによる）。
- `Caches`・`HTTPStorages`: 作られるかは未確認です。無ければ何も起きない見込みです（推測）。
- `early_script` の書き方（`must_succeed:` など）は、今回読んだ公式のページでは未確認です。
- 「設定」は `defaults delete com.seventh-well.terrapin` で消えるもの（README）と同じく、`Preferences` の plist です。
- Finder 拡張はアプリの中にあるので、アプリと一緒に消えます。拡張の登録が macOS に残るかは未確認です。

### リリースのたびに Cask を更新する自動化の案
- **A（おすすめ）: tap のリポジトリ側で、毎日 1 回見に行く。** tap の中のワークフローが、GitHub Releases の最新を見る → 新しければ dmg を落として SHA-256 を計算 → `Casks/terrapin.rb` を書き換えてコミット。tap 自身の `GITHUB_TOKEN` で書き込めるので、別のリポジトリ用の鍵が要りません（推測。tap の作りによる）。
- B: Terrapin の `release.yml` の最後で tap に書き込む。すぐ反映されますが、tap に書き込める鍵（トークン）を Terrapin の Secrets に置く必要があります。
- 注意（事実）: `GITHUB_TOKEN` で起こした出来事は、新しいワークフローを動かしません（`workflow_dispatch` と `repository_dispatch` は例外）。B で「tap 側のワークフローを動かす」形にするなら、この点に気を付けます。
  根拠: https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/trigger-a-workflow

### おすすめ
**自前の tap から始める。** 公式の tap は、作ってから 30 日が過ぎ、注目が集まってから出します（作者が出すならスター 225 など）。
理由: 公式の条件に今は届かない（事実）。自前なら今日から出せる。

### 持ち主に決めてもらうこと
- **Q3**: Homebrew は自前の tap から始めますか。はい / いいえ。（おすすめ はい）
- **Q4**: 自前の tap のリポジトリ（`<owner>/homebrew-tap`）を作りますか。はい / いいえ / あとで。（作るのは持ち主の許可のあと）
- **Q5**: Cask の更新の自動化は、A: tap 側が毎日見に行く / B: リリース時に本体から書き込む。（おすすめ A）

### 準備ができたこと（2026-11-30）
tap のリポジトリに置く中身一式を `packaging/homebrew-tap/` に作りました（Terrapin 本体のビルドや CI には影響しません）。tap のリポジトリ（`kajisho5/homebrew-tap`、公開）は、同じ日の 01:05（UTC）に作られ、中身が置かれています。

| ファイル | 内容 |
|---|---|
| `Casks/terrapin.rb` | Cask。`version` と `sha256` は仮の値（`PLACEHOLDER` の印付き）。更新のスクリプトが書き換える |
| `.github/workflows/update-cask.yml` | 1 日 1 回と手動実行。最新の公開リリースを見て、新しければ Cask を書き換えてコミット。権限は `contents: write` だけ。使う action は公式の `actions/checkout@v7` だけ |
| `scripts/update-cask.py` | 書き換えの本体（標準ライブラリだけ）。失敗のときは Cask を書き換えず、終了コード 1 |
| `tests/test_update_cask.py` | 手元（Linux）の試験 18 本。架空の応答で、書き換え・最新なら何もしない・dmg が無い／下書き／試験的／壊れた応答は失敗、を確かめる |
| `README.md` | tap の表紙（英語、日本語）。入れ方・更新・アンインストールと根拠の URL |

事実:
- Cask は上の「Cask の定義の案」から変えた点があります。`zap` は、アプリのコードで確かめられた 3 つ（`Application Support/Terrapin`、`Group Containers/*.com.seventh-well.terrapin.shared`、`Preferences/com.seventh-well.terrapin.plist`）だけにしました。`Containers/...findersync`・`Caches`・`HTTPStorages` は、コードから作られると確かめられないので入れていません。`depends_on macos:` は `:sonoma`（公式の説明にある書き方）です。
- `uninstall` の `early_script`（アプリの `--unregister-agent`）・`launchctl`・`quit` は公式の説明に載っているキーです（実行順は Homebrew が決める）。`early_script` の細かい書き方は公式に例が無く、`script:` の書き方（`executable`、`args`、`must_succeed`）に合わせました。
- 公式でない tap の信頼の操作（`brew trust`）の書き方は、公式の説明（How-to-Create-and-Maintain-a-Tap）どおりに README に書きました。

未確認（Mac が要るもの）:
- `brew audit` / `brew style`、実際の `brew install --cask` と `brew uninstall --cask --zap`、`launchctl` が `SMAppService` で登録した常駐サービスの名前を外せるか（外せなくても、先に走る `--unregister-agent` が外します）。
- tap のワークフローは、Terrapin のリポジトリが公開のときだけ、最新のリリースを読めます（非公開だと読めず失敗します。推測）。
- 最初の公開リリースの前は、ワークフローは「リリースが無い」ことで失敗します（静かに成功にしないため）。0.1.0 を公開するまでは、手動実行以外は動かさないか、失敗の通知は無視してください。

tap のリポジトリの中身（2026-11-30 に公開の内容を読んで確かめた）:
- 置かれているファイルは `.github/workflows/update-cask.yml`、`Casks/terrapin.rb`、`scripts/update-cask.py`、`tests/test_update_cask.py`、`README.md`、`LICENSE`、`.gitignore`。
- **食い違い**: 公開されている `Casks/terrapin.rb` にはコマンドの `terrapin` を PATH に通す `binary` の行（`binary "#{appdir}/Terrapin.app/Contents/Helpers/terrapin"`）がありません。`packaging/homebrew-tap/Casks/terrapin.rb` には 2 行（説明のコメントと `binary`）が足してあります。`README.md` と `CHANGELOG.md` の「Homebrew ならコマンドが PATH に入る」は、tap に反映するまで本当になりません。
- `version` は `0.0.0`、`sha256` は 0 の列で、どちらも仮の値（`PLACEHOLDER`）のままです。
- tap のワークフロー（`update-cask`）の実行は、まだ 1 件もありません（GitHub の API で確かめた）。

### 持ち主がやること
1. ~~tap のリポジトリを作る~~ **済み**（`kajisho5/homebrew-tap`、公開）。
2. tap の `Casks/terrapin.rb` を、`packaging/homebrew-tap/Casks/terrapin.rb` の今の内容に合わせる（`binary` の行を足す）。置くのは Claude ができます。
3. Terrapin 0.1.0 を公開したあと、tap の `update-cask.yml` を `packaging/homebrew-tap/` の今の内容（毎日の実行を有効にしたもの。2026-12-01）に合わせる。そのうえで、tap の Actions タブで `update-cask` を手動で一度走らせ、`Casks/terrapin.rb` が 0.1.0 の値に変わることを確かめる。
4. 公開の前に、利用者として入れる（`brew install --cask kajisho5/tap/terrapin`）確認を Mac で一度行う（`docs/MANUAL_CHECK.md` の 16。リリースが公開されたあとでないと入れられません）。

注意: GitHub は、公開リポジトリで 60 日間まったく動きが無いと、定期実行を止めます（事実。根拠: https://docs.github.com/en/actions/how-tos/manage-workflow-runs/disable-and-enable-workflows）。新しいリリースのたびにコミットが入りますが、リリースの間が 60 日を超えると止まることがあります。止まったら tap の Actions タブで有効にし直してください。

---

## 3. ライセンス（#22）

**これは法律の助言ではありません。決めるのは持ち主です。** 必要なら専門家に相談してください。

### 事実
- （決める前の状態）このリポジトリには `LICENSE` が無かった。Apache-2.0 に決まり、`LICENSE` と `NOTICE` を置いた。
- TortoiseGit は GPL で作られています。公式のページは GPL の第 2 の文面へリンクしています。「それ以降のバージョンも可」かどうかは未確認です。
  根拠: https://tortoisegit.org/about/
- このアプリは TortoiseGit のコードを使っていません。機能を参考にしただけで、名前・ロゴも使っていません（依頼の前提。コードの中に TortoiseGit のコードが無いことは、この作業では全部は確かめていません）。コードを使っていなければ、TortoiseGit の GPL に合わせる義務は無い見込みです（推測）。
- 外部のライブラリは今は使っていません（`project.yml` の依存はリポジトリ内のパッケージだけ）。Sparkle を入れる場合は MIT 形式で、どの候補とも一緒に使える見込みです（推測）。
- 3 つの違い（根拠: https://choosealicense.com/licenses/ ）:
  - MIT: 条件は著作権表示を残すことだけ。特許の条項は無い。
  - Apache-2.0: 特許の利用の許可がはっきり書いてある。商標の使用は許さない。変更点を示す。
  - GPL-3.0: 改変して配るなら、同じライセンスでソースも公開する。特許の許可あり。
- Apache-2.0 は GPL-3.0 と一緒に使えますが、GPL-2.0 とは一緒に使えないとされています。
  根拠: https://www.apache.org/licenses/GPL-compatibility.html

### 選択肢の比較
| 観点 | MIT | Apache-2.0 / GPL-3.0 |
|---|---|---|
| 商用利用・改変 | できる | どちらもできる。GPL は配るときにソース公開の義務 |
| 特許の条項 | なし | どちらもあり |
| 名前（Terrapin）の扱い | 書いていない | Apache は商標を許さないと明記。GPL は書いていない（choosealicense の表では） |
| 他の人の使いやすさ | 一番使いやすい | Apache は使いやすい。GPL は改変品も公開が要る |

アイコンや文書: ライセンスのファイルに「コードと同じ」と書くのが簡単です。アイコンだけ別にしたい（例: 改変品に同じアイコンを使わせない）なら、README にその旨を書く方法があります（推測）。

### おすすめ
**Apache-2.0。**
理由: 誰でも使いやすく、特許の条項があり、名前（商標）を許さないと明記されているので、似せたアプリに「Terrapin」の名前を使われにくいです（推測）。MIT もほぼ同じ使いやすさで、短く分かりやすいのが利点です。

### 持ち主に決めてもらうこと
- **Q6**: ライセンスは、A: Apache-2.0 / B: MIT / C: GPL-3.0 のどれにしますか。（おすすめ A）

---

## 4. 最初の公開バージョン（#18 の残り）

### 事実
- 今のバージョンの設定は `0.1.0` です（`Config/Base.xcconfig` の `MARKETING_VERSION`）。タグで動かすと、タグ名から `v` を除いたものに置き換わります（`Scripts/release-build.sh`）。
- SemVer 2.0.0（バージョン番号の付け方の決まり）: 0.y.z は初期の開発用で、何が変わってもよい。1.0.0 で公開の約束（API）が決まる。最初は 0.1.0 から始めるのが簡単。本番で使われているなら 1.0.0 にすべき。
  根拠: https://semver.org/
- Apple の決まりでは、`CFBundleShortVersionString`（アプリの見かけのバージョン）は「ピリオドで区切った整数 3 つ」で、数字とピリオドだけです。
  根拠: https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundleshortversionstring
  - そのため、`v0.0.1-test` のようなタグだと、アプリの中に `0.0.1-test` が入り、この決まりに外れます（事実）。公証で止められるかは未確認です。
- リポジトリは今、**公開**です（`gh api search/repositories` の結果、2026-11-29）。タグでリリースを作ると、すぐ誰でも見られます。
- `README.md` と `README.ja.md` の冒頭は今の機能に合わせて書き直してあります（「開発中・未公開」。2026-11-30 に読んで確かめた）。

### タグを打ってから GitHub Release ができるまで（`release.yml` を読んだ流れ）
2026-11-30 の時点の流れです。2026-12-01 に `release.yml` を自動で公開する形に直したので、今の流れは [RELEASING.md](RELEASING.md) を見てください（リリースの本文は `CHANGELOG.md` から作り、自動のリリースノートは使わない。公開のときは下書きにしない）。
1. `v` で始まるタグを push する。
2. 「署名と公証」（runway の `mac-notarize.yml`、macOS 26 の実行機）:
   1. `Scripts/release-build.sh` でビルド。バージョンはタグから、ビルド番号は実行回数。
   2. 名前に Team ID が入ったか、デバッグ用の権限が無いかを確かめる。
   3. 内側（Finder 拡張）から順に Developer ID で署名し直す。
   4. dmg を作り、dmg に署名し、Apple の公証に出して待つ（最大 60 分）。
   5. 通れば、dmg に公証の証明（チケット）を貼る（staple）。
   6. `Terrapin-notarized` という名前で Artifacts に置く（30 日で消える）。
3. 「署名済みアプリの疎通確認」: dmg を開き、`stapler validate`、`spctl`（Gatekeeper の判定）、`Scripts/smoke-test.sh` を行う。
4. 「リリースに添付」（タグのときだけ）: `gh release create` で、題名「Terrapin <バージョン>」、自動のリリースノートで、**必ず下書き**（`--draft`）のリリースを作る。タグにハイフンが入っているとき（`v0.0.1-test` など）は、試験用の印（`--prerelease`）も付ける（`release.yml` を 2026-11-30 に読んで確かめた）。公開のボタンは持ち主が押す。
   - `release-build.sh` は、タグのバージョンのハイフン以降を、アプリのバージョンに入れない（Apple の決まりに合わせるため）。

**未確認**: タグでの公開の経路はまだ一度も動かしていません。手動実行（実行 46270259811、2026-11-29）では、「署名と公証」と「署名済みアプリの疎通確認」が成功し、「リリースに添付」は動いていません（タグの実行ではないため）。

### タグを打たずに始める入口（2026-11-30 に足した）
手動実行（Actions → release → Run workflow）に `release_tag` の欄を足しました。`v0.1.0` や `v0.0.1-test` を入れると、1〜4 の全部が動きます。空のままなら、これまでどおり dmg を Artifacts に出すだけです。
- このやり方では、タグはまだ作りません。下書きのリリースにタグ名と対象のコミットを書いておき、持ち主が「公開」を押したときに GitHub がタグを作ります。
- 足した理由: Claude の作業環境からは、タグを送る操作が拒否されます（2026-11-30 に確かめた。HTTP 403）。iPhone の GitHub の画面からタグだけを作れるかは、確かめていません（未確認）。
- タグを付けて始める経路（`git push` でタグを送る）も、そのまま残しています。

### 予行演習の結果（2026-11-30。実行 46536792347）
main の 8d48f99 で、手動実行に `release_tag` = `v0.0.1-test` を入れて動かしました。
- **事実**: 4 つの段（タグ名を決める、署名と公証、署名済みアプリの疎通確認、リリースに添付）がすべて成功した。始めてから終わりまで約 23 分。
- **事実**: Apple の公証は「Accepted」。dmg への貼り付け（staple）と確かめも成功。Gatekeeper の判定（`spctl`）は「accepted」「source=Notarized Developer ID」。
- **事実**: 下書きのリリース「Terrapin 0.0.1-test」ができた。下書き・試験用の印つきで、対象は 8d48f99、添付は `Terrapin-0.0.1-test.dmg`（約 9.4 MB）。
- **事実**: タグは作られていない（下書きのあいだは作られない）。
- **事実**: Claude の作業環境からは、リリースを消す操作が拒否される（HTTP 403）。下書きは、持ち主が GitHub の画面で消す（下書きは、リポジトリに書き込める人にしか見えない）。
- **未確認**: 下書きを「公開」にしたときに、タグが対象のコミットに作られること。本番の公開で初めて確かめることになる。
- **未確認**: 人の Mac に dmg を入れての確認（`docs/MANUAL_CHECK.md`）。

### 試す方法の案（実際には打っていません）
- **案 1（おすすめ）**: `release.yml` と `release-build.sh` を直したあと（上のとおり、済んだ）で、`v0.0.1-test` を打ち、下書きのリリースができるかを見る。確かめたら、下書きとタグを消す。
- 案 2: 直さずに打ち、できたリリースとタグをすぐ消す。短い時間、公開のリリースが見えます。Cask の自動化を先に作っていると、拾われるおそれがあります。
- 案 3: まず手動実行（Actions → release → Run workflow）だけで、1〜3 が通るかを見る。4 は確かめられません。

### 公開前に済ませておくこと
2026-11-30 の状態です。

済んだもの:
1. ライセンスのファイル（Apache-2.0。`LICENSE`・`NOTICE`・`docs/THIRD_PARTY.md`）。
2. `README.md` と `README.ja.md` の冒頭を、今の機能に合わせた。
3. リリースを必ず下書きで作る・ハイフン入りのタグに試験用の印を付ける・バージョンのハイフン以降を落とす（`release.yml`、`release-build.sh`）。
4. 署名・公証・疎通確認を、手動実行で 1 回通した（実行 46270259811、2026-11-29。Phase 2 の時点のアプリ）。
5. 新しいバージョンの通知（既定はオフ）、通信の検査（`Scripts/check-network-use.py`）、コマンドラインの `terrapin`。
6. アプリのアイコンとロゴ、デザインシステム（`design-system/`）、紹介サイト（公開先 https://kajisho5.github.io/Terrapin/ ）。
7. Homebrew の tap のリポジトリ（`kajisho5/homebrew-tap`）。ただし中身は 2 章の食い違いのとおり直すところがある。

残っているもの:
1. **Mac の実機での確認**（`docs/MANUAL_CHECK.md`）。特に次は自動では確かめられていません（`docs/VERIFICATION.md` の (c)）:
   - Finder のショートカットメニューとツールバーを実際に押す（自動の確認は、まだ通っていません。Issue #24）。
   - ブランチの切り替えやコミットのあとのバッジの変化の目視。
   - 認証つきの Push・Pull（パスワード、ssh の鍵の合言葉、ホスト鍵）。
   - アプリを移動・置き換えたあとの、常駐サービスの登録し直し。
   - 英語の画面の見え方、`terrapin` コマンド、合わせる前の競合の知らせ、競合の印の確認、リポジトリの設定のプログラムの表示と信頼。
   - Homebrew からのインストール（リリースの公開後）。
   - macOS 14 での動作（GitHub の実行機が無いため）。
2. 英語化（PR #99）と、その次の新しい機能を `main` に入れる。どれも Mac の実行機で確かめてから。
3. 今のアプリで、手動実行の署名・公証・疎通確認をもう一度通す（上の案 3）。
4. tap の Cask を `packaging/homebrew-tap/` の今の内容に合わせる（2 章）。
5. タグでの公開を、下書きで試す（上の案 1）。
6. `CHANGELOG.md` の 0.1.0 の「(unreleased)」を、公開の日付に直す。リリースノートは `CHANGELOG.md` の 0.1.0 と同じ内容にする（下のひな形）。
7. 残りの未確認（本物の LFS サーバー、本物の SVN サーバー、Daemon の画面操作、画像の差分、iPhone での紹介サイトの動き、同期アプリのフォルダとの並び）は、リリースノートの「既知の制限」に書く。

### リリースノートのひな形
「できること」「通信」「動く環境」「既知の制限」は、`CHANGELOG.md` の 0.1.0 と同じ内容にする。ひな形と `CHANGELOG.md` が食い違わないよう、直すときは両方を直す。英語と日本語を並べて載せる。

```markdown
## Terrapin 0.1.0

[日本語は下にあります]

(英語の本文は、`CHANGELOG.md` の「0.1.0」の英語の節から写す)

---

## Terrapin 0.1.0（日本語）

最初のバージョンです。0.x の間は設定や動きが変わることがあります。

Finder に Git の状態バッジとショートカットメニューを足す、Mac 用の Git クライアントです。メニューバーに常駐する本体アプリと、Finder 拡張でできています。Git の操作は Mac に入っている `git` を呼びます。

### 入れ方
- dmg: `Terrapin-0.1.0.dmg` を開き、`Terrapin.app` を「アプリケーション」へ入れます。開くとメニューバーに亀のアイコンが出ます。設定から Finder 拡張をオンにします。
- Homebrew: `brew install --cask kajisho5/tap/terrapin`

### できること
（`CHANGELOG.md` の「できること」を写す）

### 通信
（`CHANGELOG.md` の「通信」を写す。新しいバージョンの確認は初期設定でオフ）

### 動く環境
（`CHANGELOG.md` の「動く環境」を写す）

### 既知の制限
（`CHANGELOG.md` の「既知の制限」を写す）

### 更新するとき
新しい dmg のアプリで置き換え、一度開いてください。常駐サービスを自動で登録し直します。Homebrew で入れた場合は `brew upgrade --cask terrapin` を使います。

### アンインストール
README の「アンインストール」を見てください。

（以下、GitHub の自動のリリースノート）
```

### 公開する／しないの判断
- リポジトリは既に公開です（事実）。決めるのは「タグを打って dmg を誰でも落とせるようにするか」です。
- 手動確認（上の「残っているもの」の 1）が済むまでは、手動実行の Artifacts（リポジトリに書き込める人だけ落とせる、と推測）で試してもらうのが安全です。

### おすすめ
**0.1.0 で始める。手動確認と、下書きでのタグの試験が済んでから公開する。**
理由: SemVer の勧めどおりで、設定にも既に 0.1.0 とある。Mac の実機での確認がまだ一度も無い（事実。`docs/VERIFICATION.md`）。

### 持ち主に決めてもらうこと
- **Q7**: 最初のバージョン番号は、A: 0.1.0 / B: 1.0.0。（おすすめ A）
- **Q8**: タグでの公開を、先に試験しますか。はい / いいえ。（おすすめ はい）
- **Q9**: 試験の前に、ハイフン付きのタグでは下書き・試験的なリリースにするよう、ワークフローを直しますか。はい / いいえ。（おすすめ はい。直すのは別の作業）
- **Q10**: 誰かの Mac での手動確認が済むまで、公開を待ちますか。はい / いいえ。（おすすめ はい）

---

## 5. 配布に必要な Apple 側の準備

### 事実
- 署名・公証は手動実行で成功しています（実行 46270259811、2026-11-29、`release.yml` の `workflow_dispatch`。「署名と公証」と「署名済みアプリの疎通確認」が成功。GitHub の API で確かめた）。実行番号は `docs/VERIFICATION.md` にも書きました。ただし Phase 2 の時点のアプリで、その後の変更を含む今のアプリでは再確認していません。
- 公証は App Store Connect の API キー（チームのキー）で行っています（`mac-notarize.yml` の `notarytool --key`）。証明書は runway が管理する別のリポジトリにあります。
- runway は dmg にだけ公証の証明を貼ります。dmg の中のアプリにはそのまま貼りません（`mac-notarize.yml`、事実）。Apple によると、dmg を出すと中のアプリにも証明が作られ、貼っていなくても Gatekeeper がネットで見つけます。貼る目的は、ネットが無くても見つけられるようにすることです。
  根拠: https://developer.apple.com/documentation/security/customizing-the-notarization-workflow
  - そのため、ネットにつながっていない Mac で、dmg から出したアプリを初めて開くと止められるかもしれません（推測）。Sparkle で zip を配る場合は、中のアプリに貼る手順が要ります（同じページ: zip には直接貼れない）。
- 公証で気を付ける点（Apple の文書）: 署名に時刻の証明（secure timestamp）を付ける。デバッグ用の権限（`get-task-allow`）を残すと公証が通らない。hardened runtime（実行時の保護）を有効にしないと通らない。
  根拠: https://developer.apple.com/documentation/security/resolving-common-notarization-issues
  - このアプリでの状況（事実）: `ENABLE_HARDENED_RUNTIME = YES`、`get-task-allow` は `release-build.sh` で無いことを確かめている、runway は `--timestamp --options runtime` で内側（拡張）から順に署名している。
- 証明書の期限（Apple の文書）:
  - 期限が切れても、それまでに署名したアプリは使える。新しいリリースには新しい証明書が要る。
  - 取り消された（revoke）証明書で署名したアプリは、入れることも開くこともできなくなる。
  - Developer ID Application の証明書は最大 5 つまで作れる。作れるのは Account Holder（アカウントの持ち主）。
  - 会員の期限が切れても配ったアプリは動くが、証明書の期限が来たら、新しい証明書には会員である必要がある。
  - 証明書そのものの有効期間（何年か）は、読んだページには書かれていません（未確認）。
  根拠: https://developer.apple.com/support/developer-id/ 、https://developer.apple.com/help/account/certificates/create-developer-id-certificates/ 、https://developer.apple.com/help/account/certificates/certificates-overview/
- Apple Developer Program は年 99 米ドル（または現地の通貨）。
  根拠: https://developer.apple.com/programs/whats-included/
- App Store Connect の API キー: 「ユーザとアクセス」→「統合」→「Team Keys」で作る・取り消す。作れるのは Account Holder と Admin。期限があるかは、読んだページには書かれていません（未確認）。取り消したキーは戻せません。
  根拠: https://developer.apple.com/help/app-store-connect/get-started/app-store-connect-api/

### 持ち主がサイトで操作するもの（必要なときだけ）
| やること | 場所 | 押す所 |
|---|---|---|
| 証明書の期限を見る | https://developer.apple.com/account/resources/certificates/list | 一覧の「Developer ID Application」の行（期限の列の名前は未確認） |
| 証明書を作り直す | 同じページ | 左上の「＋」→「Software」の「Developer ID」→「Continue」。実際は runway の仕組みで作るので、手で作る必要は無い見込み（推測） |
| 会員の期限を見る | https://developer.apple.com/account | 会員の情報の欄（画面の名前は未確認） |
| 公証の API キーを見る・取り消す | https://appstoreconnect.apple.com/access/integrations/api （URL は未確認。Apple の説明は「ユーザとアクセス」→「統合」） | 「Team Keys」。取り消しは右上の「Edit」→ キーを選ぶ →「Revoke Key」 |
| リポジトリの Secrets を見る | https://github.com/<owner>/Terrapin/settings/secrets/actions | 名前の一覧だけ見える。中身は runway の「sync-secrets」で配る |

### おすすめ
**新しく登録するものは無し。期限の確認を年 1 回する。**
理由: 署名・公証の仕組みは runway に揃っている。止まる原因になりうるのは、証明書と会員の期限と、キーの取り消しだけ（推測）。

### 持ち主に決めてもらうこと
- この章で新しく決めることはありません。会員と証明書の期限を、上の表の URL で一度見てください。

---

## 付録: 未確認のまま残ったこと
- Sparkle 2.10.1 のリリース日の年。
- Sparkle の「本体はサンドボックスの外、拡張だけ中」での注意点。入れ替え後の常駐サービスと Finder 拡張の動き。
- Sparkle の秘密鍵を CI で渡す公式の方法（`--ed-key-file` など）。
- Sparkle を入れたときに増えるサイズ。今の dmg のサイズ。
- Cask の `early_script` の書き方、`trash:` で `*` が使えるか、`Caches`・`HTTPStorages` が作られるか、拡張の登録が残るか。
- Homebrew が 2026 年 9 月に署名の無い Cask を実際に止めたか。
- TortoiseGit の GPL が「第 2 のみ」か「それ以降も可」か。
- ハイフン付きのタグでの `release.yml` の動き（バージョンからハイフン以降を落とす直しは済んだが、タグでの実行は未実施）。
- 今のアプリでの、署名・公証・疎通確認の再確認。
- Developer ID の証明書の有効期間、API キーの期限、Apple のサイトの画面の正確な名前と URL。
