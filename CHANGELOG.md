# Changelog

[日本語](#変更履歴)

This file records the changes in each released version. Versions follow [SemVer](https://semver.org/). While the version is 0.x, settings and behavior may change.

## 0.1.0 (unreleased)

The first version. It has not been tagged or published yet (it is waiting for a manual check on a physical Mac).

A Git client for the Mac that adds Git status badges and a shortcut menu to Finder. It consists of an app that stays in the menu bar and a Finder extension. Git operations run the `git` installed on your Mac.

### Features
- Finder: status badges (modified, added, conflicted, untracked, ignored and more), shortcut menu, toolbar menu (branch and how far it is ahead of or behind its upstream).
- Daily operations: Commit (including selecting individual hunks), Diff, Pull / Push / Fetch / Sync, Revert, Add, Stash, Clean up, Clone, Init.
- History: Show Log, Reflog, Blame, Revision Graph, Repo-browser, Bisect.
- Branches and refs: Switch / Checkout, creating branches and tags, Merge, interactive Rebase, Cherry-pick, continuing or aborting an operation in progress, resolving conflicts.
- Other: Submodule, Worktree, Git LFS, creating and applying patches, Export, Remotes, client-side hooks, entering credentials (askpass).
- Interface in English and Japanese, following the language of your Mac (English for every language other than Japanese). This covers the app, the Finder extension's menus and the system permission text ([#27](https://github.com/kajisho5/Terrapin/issues/27)).
- Licensed under Apache-2.0.

### Network use
- The check for a new version is off by default. Terrapin makes no network requests of its own until you turn it on in Settings (General). "Check now" asks only when you press it.
- The new-version check is the only place where Terrapin can make a request on its own. A CI check (`Scripts/check-network-use.py`) fails if a network API appears anywhere in the Swift code other than `App/Sources/UpdateNotifier.swift`.
- There is no analytics, crash reporting or usage reporting.

### Requirements
- Verified on macOS 15 and later. macOS 14 has not been verified (the app's minimum is macOS 14).
- Git is required (the Xcode command line tools, or git from Homebrew).

### Known limitations
These are the items from "What hasn't been verified automatically" in `docs/VERIFICATION.md` that affect users.
- Actually clicking items in the Finder shortcut menu and the toolbar button has not been verified.
- Visually checking that the Finder badges change after switching branches or committing has not been done.
- Authenticated network operations (HTTPS passwords, ssh key passphrases, host key confirmation) have not been verified.
- Registering the background service again after the app is moved or replaced has not been verified.
- Git LFS locking, working with a real SVN server, the Daemon window's interactions, and the look of image diffs have not been verified.
- Long-running stability has not been verified.
- Running from a signed and notarized dmg has not been checked again with the app that has the current features.
- Running on macOS 14 has not been verified.
- Network traffic has not been observed on a physical Mac.
- There is no automatic update. The notice about a new version appears only if you turn it on in Settings. Replace the app with the one from the new dmg and open it once (it registers the background service again automatically).

---

# 変更履歴

[English](#changelog)

このファイルは公開したバージョンごとの変更を記録します。バージョンの付け方は [SemVer](https://semver.org/) です。0.x の間は設定や動きが変わることがあります。

## 0.1.0（未公開）

最初のバージョンです。タグ付けも公開も、まだしていません（Mac の実機での手動確認が済むまで待ちます）。

Finder に Git の状態バッジとショートカットメニューを足す、Mac 用の Git クライアントです。メニューバーに常駐する本体アプリと、Finder 拡張でできています。Git の操作は Mac に入っている `git` を呼びます。

### できること
- Finder: 状態のバッジ（変更・追加・競合・未追跡・無視など）、ショートカットメニュー、ツールバーのメニュー（ブランチと上流との差）。
- 日々の操作: Commit（ハンク単位の選択を含む）、Diff、Pull / Push / Fetch / Sync、Revert、Add、Stash、Clean up、Clone、Init。
- 履歴: Show Log、Reflog、Blame、Revision Graph、Repo-browser、Bisect。
- ブランチと参照: Switch / Checkout、ブランチ・タグの作成、Merge、対話式の Rebase、Cherry-pick、途中の操作の続行・中止、競合の解決。
- そのほか: Submodule、Worktree、Git LFS、パッチの作成と適用、Export、Remotes、クライアント側フック、認証の入力（askpass）。
- 画面の言葉は英語と日本語。Mac の言語に合わせて切り替わります（日本語以外の言語では英語）。アプリ、Finder 拡張のメニュー、システムの許可の説明まで含みます（[#27](https://github.com/kajisho5/Terrapin/issues/27)）。
- ライセンスは Apache-2.0。

### 通信
- 新しいバージョンの確認は初期設定でオフです。設定の「一般」でオンにするまで、Terrapin は自分から通信しません。「今すぐ確認」は押したときだけ問い合わせます。
- Terrapin が自分から通信できる箇所は、新しいバージョンの確認だけです。通信の API が `App/Sources/UpdateNotifier.swift` のほかに現れると、CI の検査（`Scripts/check-network-use.py`）が失敗します。
- アクセス解析、クラッシュの報告、利用状況の送信はありません。

### 動く環境
- macOS 15 以降で確認しています。macOS 14 は未確認です（アプリの対応下限は macOS 14）。
- Git が必要です（Xcode のコマンドラインツール、または Homebrew の git）。

### 既知の制限
`docs/VERIFICATION.md` の「自動では確かめられていないこと」から、利用者に関係するものです。
- Finder のショートカットメニューとツールバーのボタンを実際に押す操作は、未確認です。
- ブランチの切り替えやコミットのあと、Finder のバッジが変わる様子の目視は、未確認です。
- 認証つきの通信（HTTPS のパスワード、ssh の鍵のパスフレーズ、ホスト鍵の確認）は、未確認です。
- アプリを移動・置き換えたときの、常駐サービスの登録し直しは、未確認です。
- Git LFS のロック、実際の SVN サーバー相手の動作、Daemon の画面操作、画像の差分の見た目は、未確認です。
- 長時間の安定性は未確認です。
- 署名・公証をした dmg での動作は、今の機能がそろったアプリでは再確認していません。
- macOS 14 での動作は未確認です。
- Mac の実機で、通信を観測した確認はしていません。
- 自動アップデートの仕組みはありません。新しいバージョンの知らせは設定でオンにしたときだけ出ます。新しい dmg のアプリで置き換え、一度開いてください（常駐サービスを自動で登録し直します）。
