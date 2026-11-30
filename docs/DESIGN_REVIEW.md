# TortoiseMac（仮称）設計書レビュー結果

確認日: 2026-11-29 ／ 対象: 受領した「詳細技術設計書」「Phase 0 詳細仕様書」

この文書の「右クリック」「右クリックメニュー」は、以降の文書ではショートカットメニュー（Control キーを押しながらクリックして開くメニュー）と呼ぶ。

凡例: **事実** = 一次情報で確認 ／ **推測** = 根拠はあるが断定不可 ／ **未確認** = 実機検証が必要

## 1. 重大（このままだと Phase 0 が通らない）

### 1-1. Host App は普通に起動しただけでは Mach Service を公開できない
- **事実**: `NSXPCListener(machServiceName:)` は launchd に登録された名前でしか待ち受けできない（launchd の plist の `MachServices` に名前が必要。無い場合は接続が無効エラーになる）。
  - https://developer.apple.com/documentation/foundation/nsxpclistener
  - https://developer.apple.com/forums/thread/717439
- **事実**: サンドボックス内の拡張から外へつなぐ先は「ログイン項目 または LaunchAgent に置いたリスナー」を App Group 名で始まる名前で公開する、が Apple DTS の案内。
  - https://developer.apple.com/forums/thread/703702
  - https://developer.apple.com/forums/thread/677665
- 設計書の「Host App 起動時に Listener を作って resume する」（設計書 2.1 / Phase 0 仕様 5.2）だけでは**つながらない**。
- **修正案**: `SMAppService.agent(plistName:)` で、アプリ内 `Contents/Library/LaunchAgents/` に置いた plist を登録する。
  - plist に `MachServices`（App Group 名 + `.xpc`）と `BundleProgram`（アプリ内の実行ファイルへの相対パス。`.app` ではなく中の実行ファイルを指す）を書く。
  - https://developer.apple.com/documentation/servicemanagement/smappservice
  - https://developer.apple.com/forums/thread/750528
- 修正に伴う設計変更:
  - 拡張が接続した時点で launchd が Host を自動起動する → 「URL スキームでのフォールバック起動」（Must-Follow 5）は主経路ではなく保険になる。
  - ログイン起動は `SMAppService.mainApp` ではなく agent 登録に一本化する。
  - plist 内の Team ID はビルド時に置換するスクリプトが必要（Info.plist 以外は変数展開されないため）。
  - ユーザーが Finder からアプリを直接開いた場合、launchd 管理下のプロセスとは別プロセスになる。**直接起動された側は agent に「設定画面を開け」と伝えて終了する**方式を提案。
- **未確認**: 「SMAppService の agent ＋ Finder Sync 拡張」の組み合わせを明記した一次情報は見つからなかった。Phase 0 の最優先検証項目にする。

### 1-2. 動作確認の手段（Mac 実機が無い）
- ビルド・署名・テストは GitHub Actions の macOS ランナーで実行できる（**事実**: `macos-26` が一般提供中）。
  - https://github.blog/changelog/2026-02-26-macos-26-is-now-generally-available-for-github-hosted-runners/
- **未確認**: ランナー上で Finder 拡張を有効化し、バッジ表示や右クリックメニューを画面キャプチャで確かめられるか。Phase 0 完了条件のうち「Dock 非表示」「バッジ表示」「右クリック → ログ出力」「未起動からの自動起動」は目視が必要な項目。
  - 代替: `pluginkit` での登録確認とログ（`log show`）での XPC 疎通確認を完了条件の一次判定にし、画面キャプチャは取れた場合の追加証拠とする。
- 配布（Developer ID 署名・公証）には Apple Developer Program の加入と証明書が必要。
- **未実施**: `kajisho5/runway` の `docs/playbook.md` は、このセッションからリポジトリ追加が権限で拒否されたため読めていない。

## 2. 中（設計に反映したい）

| # | 箇所 | 指摘 | 区分 | 根拠 |
|---|---|---|---|---|
| 1 | 8.2-5 設定画面 | macOS 15.0 で Finder 拡張の設定画面が一時的に消えた経緯があり、設定の場所は OS バージョンで変わる。文言を固定せず `FIFinderSyncController.showExtensionManagementInterface()` を呼ぶ | 事実 | https://developer.apple.com/forums/thread/756711 |
| 2 | 8.2-5 設定画面 | 会社管理の Mac（MDM）では拡張が裏で拒否され、設定上は「有効」に見えたまま動かないことがある。オンボーディングに注記する | 事実 | https://developer.apple.com/forums/thread/806607 |
| 3 | Must-Follow 4 | 監視フォルダが入れ子・他拡張と重複すると片方が動かない。設定画面で重複を検出して警告する | 事実 | 同上（DTS 回答） |
| 4 | Phase 0 仕様 5.4 | 非サンドボックスの Host とサンドボックスの拡張で `UserDefaults(suiteName:)` が同じ保存先を見るかは要検証。監視フォルダ一覧は XPC で渡す方式を正とし、UserDefaults は使わない案を推奨 | 未確認 | https://developer.apple.com/forums/thread/774979 |
| 5 | 4.2 / Must-Follow | `-uall` は未追跡ファイルが大量にあると遅い。`-unormal`（未追跡フォルダは1行）にして、配下は「未追跡」を引き継がせる方が軽い | 推測 | git-status の仕様 https://git-scm.com/docs/git-status |
| 6 | 2.1 | 「拡張のメモリ上限 30MB 前後」は公式の数値を確認できなかった。「拡張は軽く保つ」という方針自体は妥当 | 未確認 | — |
| 7 | 全体 | Finder Sync は廃止されていない（Apple DTS 明言）。ただし同期アプリ向けには File Provider への移行が案内されている。本アプリは同期アプリではないため Finder Sync のままで妥当 | 事実 | https://developer.apple.com/forums/thread/756711 |
| 8 | 名前 | 「Tortoise」は既存の TortoiseGit / TortoiseSVN と紛らわしい。リポジトリ名は Terrapin。Bundle ID・App Group 名に入るため Phase 0 着手前に確定が必要 | 提案 | — |

## 3. 貼り付けで欠けていた箇所
見出しだけで中身が空だった（コード部分が貼り付け時に落ちたと思われる）:
- 設計書 9章「リポジトリ構成と XcodeGen 方針」
- Phase 0 仕様 3.1 / 3.2（Entitlements の中身）、4.2（拡張の Info.plist）、6章（デバッグ手順）

こちらで補って書くことは可能。その場合は補った内容を明示する。

## 4. 使用バージョン（確認日時点）
| 対象 | バージョン | 根拠 | 備考 |
|---|---|---|---|
| XcodeGen | 2.46.0 | https://formulae.brew.sh/formula/xcodegen | GitHub のリリース一覧では直接確認できていない |
| CI ランナー | `macos-26`（Xcode 26.6 が既定） | https://github.com/actions/runner-images | 既定 Xcode は 2026-07 時点の告知。着手時に再確認する |
| 最新 macOS | 27（2026-09 公開） | https://github.blog/changelog/2026-09-10-xcode-27-runner-image-now-runs-on-macos-27 | Xcode 27 のランナーはプレビュー扱いのため採用しない |
| 対応 OS 下限 | macOS 14.0 | 設計書どおり | `SMAppService` は macOS 13 以降で利用可 |

## 5. デザイン 3 案
`docs/design/option-a.png` / `option-b.png` / `option-c.png`（元データ: `docs/design/mock.html`）

| | A案 macOS標準 | B案 密度優先 | C案 Terrapin |
|---|---|---|---|
| 配置 | 左に一覧・右に差分・下にメッセージ（設計書どおり） | 上にメッセージ・中に一覧・下に左右並び差分 | 左でメッセージを書く・右で一覧と差分を確かめる |
| 文字 | システム標準 | 等幅で統一 | システム標準 |
| 基調色 | グレー＋青 | 黒＋黄緑 | 暖色の黒＋緑 |
| バッジ形 | 丸 | 角丸の四角 | 六角形（甲羅） |
| 向く人 | Mac らしさ重視 | TortoiseGit からの移行者 | 独自性・覚えやすさ重視 |
| 弱点 | 個性が薄い | 初見で窮屈 | 設計書の配置と異なる |
