# Terrapin 詳細技術設計書

更新日: 2026-11-30 ／ 旧仮称: TortoiseMac

この文書は、**実装を正として**書き直したものです。元の設計書と `DESIGN_REVIEW.md` の指摘は、理由として残しています。

## この文書の読み方
- 断りのない記述は 2026-11-30 時点のコード（英語化と新しい機能を含む）を読んで確かめたことです（**事実**）。
- `main` に入っているのは PR #97 までです。英語化（8.6）は PR #99 として Mac で確認中で、合わせる前の競合の知らせ（6.6）、コマンドラインの `terrapin`（2.4）、競合の印の確認（6.5）、自動の読み取りの守り（6.4）はその次です。この 4 つは、Mac で確かめた記録がまだありません（`VERIFICATION.md`）。
- 動かして確かめたかどうかは、12・13 章と `VERIFICATION.md` に分けて書いています。
- 根拠はあるが断定できないものは **推測**、まだ確かめていないものは **未確認** と書きます。
- 設計の理由は「理由:」で始めます。コードや資料から読み取れない理由は書きません。
- 図は等幅の文字で書いています。表は 3 列までです。

## 1. プロジェクト概要・スコープ

### 1.1 コンセプト
Windows の TortoiseGit に相当する、macOS ネイティブ・オープンソースの Finder 統合型 Git クライアント。
Finder 上のアイコンバッジ（状態表示）とショートカットメニューから、Git 操作を専用の画面で行う。

### 1.2 設計原則
- **完全ネイティブ**（Swift / SwiftUI / AppKit）: Web 技術は使わず、起動速度と低メモリ消費を最優先する。
- **ローカルファースト・外部依存ゼロ**: クラウド連携・テレメトリ・外部 API キーは持たない。課題管理システムの連携（bugtraq）も、リンクの URL を作るだけで通信はしない。
  - アプリが自分から通信するのは、利用者がオンにしたときの新しいバージョンの確認（8.5）だけ。既定はオフで、オフのあいだは自分からは通信しない。GitHub Releases の公開情報を GET で読むだけで、利用者やリポジトリの情報は送らない。通信の API が `UpdateNotifier.swift` のほかに無いことは、`Scripts/check-network-use.py` が CI で確かめる。
- **本家 Git CLI 完全準拠**: `libgit2` は採用せず、システムの `git` を非同期実行する。SSH 鍵、Credential Helper、Git LFS、Git フックの挙動を本家と一致させる。
- **AI 実装耐性**: プロジェクト構成は XcodeGen（`project.yml`）で宣言的に管理し、コアロジックはローカル Swift Package として `swift test` できるようにする。

### 1.3 スコープ
作るもの（実装済み。画面の一覧は 8.2）:
- バッジ、ショートカットメニュー、Finder のツールバーのメニュー。
- Commit、Diff、Log、Pull / Push / Fetch、ブランチ・タグ、Stash、Merge、Rebase、Reset、Cherry-pick など、日常の Git 操作の画面。
- **3-way マージエディタ**（競合の解決）。`App/Sources/UI/Merge/`。
- **SVN 連携**（`git svn`）。`App/Sources/UI/Advanced/SVNWindow.swift`、操作名 `svn`。
- Submodule、Worktree、Git LFS、Bisect、Blame、Daemon、Request Pull。
- クライアント側フック（16 章）。
- 合わせる前の競合の知らせ（6.6）。
- コマンドラインの `terrapin`（2.4。使い方は `docs/CLI.md`）。
- ショートカット App のアクション（2.5。使い方は `docs/SHORTCUTS.md`）。
- Finder の「サービス」から Commit・Diff・Log を開く操作（2.6）。
- 画面の言葉の英語化（8.6。進め方は `docs/LOCALIZATION.md`）。

作らないもの:
- App Store 配布（Developer ID 署名 + 公証 + DMG 配布を前提）。
- 自動アップデートの入れ替え（新しいバージョンの知らせだけ。8.5）。

アプリの外に置くもの（19 章）:
- 紹介サイト（`site/`）、デザインシステム（`design-system/`）、Homebrew の tap（`packaging/homebrew-tap/`）。

理由（元の設計書より）: 3-way マージエディタと SVN は、はじめは MVP の外としていた。のちに実装した。

### 1.4 技術選定

候補の比較（元の設計書より）:
- **Swift + SwiftUI / AppKit（採用）**: 軽さ・配布サイズが最良。対応 OS は macOS のみ。
- Tauri（Rust）+ Web 画面: Windows / Mac 両対応。軽さと配布サイズは中程度。
- Electron: 作りやすさは最良。軽さと配布サイズは劣る。

採用理由: Finder Sync 拡張は Swift / Objective-C でしか書けず、拡張と本体で通信の型定義を共有できるため。

使うもの:
| 対象 | バージョン | 根拠 |
|---|---|---|
| XcodeGen | 2.46.0 | https://formulae.brew.sh/formula/xcodegen |
| CI の実行機 | `macos-26`（Xcode 26.6） | https://github.com/actions/runner-images |
| 下限に近い OS の確認 | `macos-15`（Xcode 16.4） | `.github/workflows/ci.yml` |
| 対応 OS の下限 | macOS 14.0 | `project.yml`、`Config/Base.xcconfig`、各 Package.swift |

動作を確認した環境（事実。出典は `VERIFICATION.md`）:
| 環境 | 確認できたこと | 備考 |
|---|---|---|
| macOS 26.7.2 / Xcode 26.6 | テスト・ビルド・疎通確認・画面操作。最後に全部通ったのは PR #97 の実行 46361657167 | Swift 6.3.3、git 2.56.1（Homebrew）、3 CPU は 2026-11-29 の記録 |
| macOS 15 / Xcode 16.4 | テスト・ビルド・疎通確認。最後に通ったのは `main` への push の実行 46367880618 | 付属の git 2.39.5 は 2026-11-29 の記録。画面操作は行わない。`main` への push のときだけ動く |
| macOS 14 | **未確認** | 下記 |

- 対応 OS の下限は macOS 14 のままです。macOS 14 で動くかは**未確認**です。GitHub の実行機が 2026-11-02 に提供終了したためです（https://github.blog/changelog/2026-10-01-github-actions-macos-14-runner-image-retirement ）。
- Swift の言語モードは 5（`Config/Base.xcconfig` の `SWIFT_VERSION = 5.0`）。Package の最低ツールは 5.9。コンパイラは上の表のとおり 6.x で動かしている。

## 2. システムアーキテクチャ

### 2.1 2 プロセス分離モデル（必須）
Finder Sync 拡張は App Sandbox 必須で、拡張内で `git` を実行できない。責務を 2 プロセスに分ける。
（「メモリ上限 30MB 前後」は公式の数値を確認できていない。軽く保つ方針は維持する。）

```
Finder
  |  バッジ・メニューを要求
  v
Finder 拡張（サンドボックス。軽い。Git を実行しない）
  |  XPC（Mach Service）
  v
常駐の本体（サンドボックスなし。メニューバーに常駐）
  +- RepositoryStore : 状態の保持、ファイル監視
  +- TerrapinCore    : git の実行
  +- 画面（SwiftUI）
```

**1. Host App（`Terrapin.app` / サンドボックスなし / メニューバー常駐）**
- `LSUIElement = true`（Dock に出さない）。
- Git 実行エンジン、状態キャッシュ、FSEvents 監視、SwiftUI の画面を担当。
- Mach Service の公開は `SMAppService.agent(plistName:)` で行う（14 章）。
  - アプリ内 `Contents/Library/LaunchAgents/` に登録用 plist を置く。ビルドの最後に `Scripts/write-launch-agent.sh` が、テンプレートの Mach Service 名を Info.plist の値に置き換えて書き出す。
  - 拡張が接続した時点で launchd が Host を起動する。ログイン時起動もこの登録で兼ねる（`SMAppService.mainApp` は使わない）。
  - ユーザーが Finder からアプリを直接開くと別プロセスになる。**直接起動された側は、常駐に XPC で用件を渡して終了する**（用件が無ければ設定画面を開かせる）。
  - 理由: `NSXPCListener(machServiceName:)` は launchd に登録された名前でしか待ち受けできない。サンドボックス内の拡張から外へつなぐ先は、LaunchAgent に置いたリスナーを App Group 名で始まる名前で公開する、が Apple DTS の案内（`DESIGN_REVIEW.md` 1-1）。
  - 根拠: https://developer.apple.com/forums/thread/703702 ／ https://developer.apple.com/documentation/servicemanagement/smappservice

**2. Finder Sync Extension（`TerrapinFinderSync.appex` / App Sandbox 有効）**
- 超軽量な UI プロキシ。Git 処理・ファイル I/O・SwiftUI はリンクしない（依存は `TerrapinIPC` と `FinderSync.framework` だけ）。
- 責務は「手元のキャッシュからのバッジ描画」「ショートカットメニューとツールバーのメニューの構築」「Host への XPC 問い合わせ・操作の通知」のみ。

### 2.2 モジュール構成
- `TerrapinCore`（Swift Package）: Git CLI ランナー、各コマンドの出力の解析、状態の計算、設定・フック・認証の入力の決まり。画面にも Finder にも依存しない。
- `TerrapinIPC`（Swift Package）: XPC プロトコル、転送モデル、`BadgeState`、メニューの中身を決める `MenuModel`。
- `Terrapin`（App ターゲット）: 常駐の制御、XPC サーバー、FSEvents 監視、SwiftUI の画面。
- `TerrapinFinderSync`（拡張ターゲット）: `FIFinderSync` のサブクラス、XPC クライアント、バッジとメニュー状況の手元キャッシュ。
- `TerrapinCLI`（コマンドラインのターゲット。製品名 `terrapin`）: ターミナルから画面を開き、状態を読む（2.4）。
- `TerrapinUITests`（テストターゲット）: 画面操作のテスト（18 章）。

フォルダごとの役割:
| 場所 | 役割 | 主な中身 |
|---|---|---|
| `Packages/TerrapinIPC/Sources/` | 本体と拡張の共有 | `HostServiceProtocol`、`MenuModel`、`HostClient`、`HostReconnect`、`AgentIdentity`、`AskPassIPC` |
| `…/TerrapinCore/` の直下 | 状態の読み取り | `GitRunner`、`StatusService`、`StatusParser`、`RollUp`、`RepoSnapshot`、`TrackedFileCache`、`NULSeparatedRecords`、`FSEventFilter`、`GitBinaryLocator`、`WatchedFolderRules`、`AgentRegistrationPolicy`、`RecentRepositories` |
| `…/TerrapinCore/Operations/` | 書き込み操作の土台 | `RepositoryQueue`、`RepositoryOperations`、`TransferOptions`、`HunkCommit`、`CommitExtras`、`LoginEnvironment`、`GitRunner+Streaming`、`AuthenticationAdvice` |
| `…/Config/` | 設定・フック・認証の入力 | `GitConfigService`、`ClientHooks`、`ClientHookGate`、`AskPass`、`AskPassScript`、`AskPassDialog`、`Bugtraq`、`CommitTemplate`、`GitVersion` |
| `…/Log/` `Graph/` `Diff/` | 履歴と差分 | `LogService`、`GraphLayout`、`RevisionGraph`、`DiffService`、`ImageDiffSource`、`SideBySide`、`InlineDiff` |
| `…/History/` `Refs/` `Merge/` | 履歴の操作・参照・マージ | `MergeRebase`、`PickRevertReset`、`RebasePlan`、`Reflog`、`RepositoryState`、`Tags`、`MergeEditorService`、`MergeDocument` |
| `…/Tools/` `Structure/` `Advanced/` `Status/` `Daily/` `CommitMessage/` | 各画面の裏側 | `Blame`、`Bisect`、`Patch`、`Cleanup`、`LFSService`、`SubmoduleService`、`WorktreeService`、`GitSVN`、`GitDaemon`、`RequestPull`、`StatusOverview`、`CommitMessageLint` |

`App/Sources/` の構成:
| 場所 | 役割 | 主な中身 |
|---|---|---|
| 直下 | 常駐・通信・登録 | `main.swift`、`AppDelegate*.swift`、`RepositoryStore`、`XPCServer`、`FSEventsMonitor`、`AgentRegistrar`、`CommandLineTools`（確認用の起動オプション）、`Preferences`、`WatchedFolderStore`、`StatusItemController`、`UpdateNotifier`（8.5）、`Localization`（8.6） |
| `UI/` | 操作ごとの画面 | 8.2 に一覧。`DialogWindowManager`、`PanelChooser`、`Theme`、`AppAppearance` |
| `Settings/` | 設定画面のタブ | 8.4 |
| `AskPass/` | 認証の入力 | 15 章 |

`AppDelegate+*.swift` は、操作名から画面を開く処理を分野ごとに分けたもの（Advanced / Browse / Daily / Dialogs / Files / History / Merge / Refs / Status / Structure / Tools）。

### 2.3 起動のされ方
同じ実行ファイルが、次のどれかとして動く（`main.swift`、`AppDelegate.swift`）。
| 起動のされ方 | 見分け方 | 動き |
|---|---|---|
| 常駐 | 環境変数 `TERRAPIN_AGENT=1`（plist で設定） | 待ち受け・メニューバー・画面 |
| 直接起動 | 上記なし | 常駐に用件を渡して終了。常駐と話せないときだけ自分で画面を出す |
| askpass | 最初の引数が `--askpass` | 質問に答えて終了（15 章） |
| 確認用 | `--ping`、`--register-agent` など | 結果を標準出力に出して終了（14 章） |

画面操作のテスト用に、DEBUG ビルド限定の `--ui-test` がある（18 章）。

### 2.4 コマンドラインの `terrapin`
アプリの中の `Terrapin.app/Contents/Helpers/terrapin` に置く、画面を開いて状態を読むだけのコマンド。使い方と終了コードは `docs/CLI.md`。
- 作り: `project.yml` の `TerrapinCLI` ターゲットを、アプリが `Contents/Helpers` にコピーし、コピーのときにアプリと同じ署名で署名し直す。サンドボックスの外で、Hardened Runtime は他のターゲットと同じ。引数の解釈・パス・文言・JSON は `TerrapinCore/CLI/`（`CommandLineInterface`、`CLIStatusReport`）に置き、`swift test` で確かめる。常駐への接続とアプリの起動だけが `CommandLineTool/Sources/main.swift` にある。
- 画面を開く操作: 常駐の `triggerAction` に、Finder 拡張と同じ操作名を送る。常駐に届かないときは `terrapin://action` の URL でアプリを開く（5.4）。画面を開くだけで、コミットや Push は自分ではしない。
- 状態の読み取り（`terrapin status --json`）: 常駐の `queryMenuContext` の答え（`MenuContext`）を使う。`MenuContext` には、変更の数を持つ省略可能な項目 `changes` を足した。古い Finder 拡張はこの項目を無視する。常駐に届かないときと、まだ状態を読んでいないときは終了コード 1 で失敗し、値を別の方法で作らない。XPC の関数は足していない。
- PATH: Homebrew の Cask は `binary` で `$(brew --prefix)/bin` にリンクする（`packaging/homebrew-tap/Casks/terrapin.rb`）。dmg で入れた人には設定の「一般」の「コマンドラインツール」に、置き場所と PATH に足す 1 行をコピーするボタンつきで見せる。Terrapin が利用者のシェルの設定やリンクを黙って作ることはしない。
- 文言（`--help` と誤りの文）は英語だけで、String Catalog を通さない（8.6）。
- 疎通確認（`Scripts/smoke-test.sh` の 7g）が、コマンドがアプリの中にあること、`--version` がアプリと同じであること、`status --json` が git の報告と合うこと、`terrapin commit` で Commit の画面が開くこと、リポジトリの外では失敗することを確かめる。**未確認**: Mac での実行結果（`VERIFICATION.md`）。

### 2.5 ショートカット App のアクション
ショートカット App と Spotlight に出すアクション（App Intents。Issue #90）。使い方、根拠にした Apple の文書、まだ確かめていないことは `docs/SHORTCUTS.md`。
- アクションは 2 つ。「リポジトリの状態を取得」はフォルダかファイルを受け取り、`terrapin status --json` と同じ中身を返す。「Terrapin の画面を開く」は画面（Commit・Log・Diff・状態の一覧・Push・Pull・Fetch）とフォルダかファイルを受け取り、その画面を開く。コマンドラインと同じく、Commit や Push を画面なしで実行するアクションは作らない。通信もしない。
- 置き場所: App Intents の型は `App/Sources/Shortcuts/TerrapinShortcuts.swift`（Xcode がビルドのときにコードから情報を取り出すので、アプリのターゲットに直接置く）。常駐とのやり取りは `ShortcutAgentBridge.swift`。用件の組み立て・状態の読み方・文は TerrapinCore の `Shortcuts/`（`ShortcutActions`）で、Linux のテストがある。
- つなぎ方: システムはアプリのプロセスの中で `perform()` を呼ぶ。それが常駐か、直接起動されたプロセスかは決められないので、どちらでも常駐の Mach Service へ `queryMenuContext` と `triggerAction` を送る（新しい XPC の呼び出しは足していない）。常駐が答えないときは失敗として返し、ほかの道で値を作らない。
- 直接起動されたプロセス（2.3）は、ショートカットの操作が動いている間は終了を待ち、操作がすでに始まっていれば設定画面を開かない（TerrapinCore の `ShortcutActivity`）。
- 文言は、鍵が英語の 2 つの表（`AppIntents.xcstrings`、`AppShortcuts.xcstrings`）に 11 言語で入れる（8.6）。
- 疎通確認（`Scripts/smoke-test.sh` の 7h）が、出来上がったアプリに App Intents の情報（`Metadata.appintents`）と 2 つのアクションの名前が入っていることを確かめる。ショートカット App からの実行は自動では確かめていない（**未確認**。手順は `MANUAL_CHECK.md` の 20）。

### 2.6 Finder の「サービス」
Finder で項目を Control キーを押しながらクリックし、「サービス」から Commit・Diff・Log の画面を開く操作（Issue #81）。Finder Sync 拡張のバッジとメニューが出ないフォルダ（同期アプリのフォルダや、監視フォルダの外）でも使える。新しい画面は無く、既存の画面を開くだけ。
- 宣言: `App/Resources/Info.plist` の `NSServices` に 3 つ。名前は「Open Commit in Terrapin」「Open Diff in Terrapin」「Open Log in Terrapin」（画面の名前は、どの言語でも英語のまま）。どれも `NSMessage` は `openInTerrapin`、`NSUserData` は `commit`・`diff`・`log`、`NSSendFileTypes` は `public.item`（ファイルとフォルダ）、`NSRequiredContext` は空。`NSRequiredContext` が無いと、登録はされてもメニューに出ない。
- 名前の訳: macOS は `ServicesMenu.strings` から引く（鍵は `NSMenuItem` の `default` の文）。`App/Resources/Localization/ServicesMenu.xcstrings` に 11 言語で入れ、ビルドで各言語の `ServicesMenu.strings` になる。`check-localization.py` が、Info.plist の宣言と表を突き合わせる。
- 受け取るコード: `App/Sources/ServiceMenuProvider.swift`（`NSApp.servicesProvider`）。受け取ったファイルの URL から用件を作るのは TerrapinCore の `Services/ServiceMenuActions.swift` で、Linux のテストがある。パスの扱いはコマンドラインの `terrapin <操作名> <パス>...` と同じ。
- 受けないもの: リポジトリの外の項目、2 つ以上のリポジトリにまたがる選択、Diff にリポジトリの最上位のフォルダだけを渡したとき。理由を知らせる窓（`DailyAlert.notify`）を出し、画面は開かない。文はショートカット App のアクションと同じものを使う。
- 届く先: 常駐が登録していれば、システムは常駐に届ける。常駐が動いていなければ、システムがアプリを起動する。直接起動の側（2.3）は URL と同じ道で常駐へ渡し、断る知らせを閉じるまでは終了しない（`ShortcutActivity`）。
- 一覧の作り直し: システムのサービスの一覧はログインのときに作られる。入れたばかりのアプリのサービスが出るよう、常駐は起動のときに `NSUpdateDynamicServices()` を 1 回呼ぶ。通信はしない。
- 根拠（Apple の Services Implementation Guide）: 宣言の項目は https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/SysServices/Articles/properties.html 、受け取るオブジェクトの登録と一覧の作り直しは https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/SysServices/Articles/providing.html 。
- **未確認**: Finder から押したときの動き。サービスを押す操作は画面操作のテストにできないため、手順は `MANUAL_CHECK.md` の 24。

## 3. macOS 特有の制約と必須回避策（Must-Follow Rules）

1. **FSEvents 無限ループ防止**: 状態を読むだけの `git` には必ず `--no-optional-locks` を付ける（`GitRunner.run` の `readOnly: true`）。`git status` が索引を書き換えて、ファイル監視をまた起こすのを防ぐため。
2. **日本語ファイル名の正規化（NFD/NFC）**: すべての git 実行に `-c core.quotepath=false -c core.precomposeunicode=true` を付ける（`GitRunner.baseOptions`）。Swift 側はパスの比較・キャッシュのキーを `PathKey.normalize`（`standardizedFileURL.resolvingSymlinksInPath().path.precomposedStringWithCanonicalMapping`）で NFC にそろえる。git の出力のパスも NFC にする。
3. **同期 XPC の禁止**: `requestBadgeIdentifier(for:)` は拡張内の辞書（`BadgeCache`）を即時参照して返す。手元に無いものは 50ms でまとめて XPC で問い合わせ、返答で `setBadgeIdentifier(_:for:)` を呼ぶ。ショートカットメニューも、手元の `MenuContextCache` だけで作る（待たない）。
4. **監視対象の明示的限定**: 利用者が設定画面で追加したフォルダだけを `directoryURLs` に設定する。追加時に、既存の監視フォルダと入れ子・重複していないか、ルート（`/`）でないかを検査して断る（`WatchedFolderRules`）。理由: 重複すると片方が動かない（https://developer.apple.com/forums/thread/806607 ）。
5. **Host 未起動時の起動**: 主経路は launchd による自動起動（2.1）。XPC がエラーになったときの保険として、拡張は URL スキーム `terrapin://action?...` で本体を起こして用件を渡す（`ActionRequest`）。
6. **App Group と Mach Service の命名**: 名前の前に Team ID を付ける（ビルド設定 `TERRAPIN_TEAM_PREFIX`。仮署名のビルドでは空）。Mach Service 名は「App Group 名 + `.xpc`」。具体的な識別子は `PHASE0_SPEC.md` 1 章。
7. **通信相手の確認**: Team ID があるビルドでは、XPC の接続を同じ Team の署名に限る（`CodeSignature.peerRequirement`）。仮署名のビルドは確認なしで受け付け、警告をログに出す。

## 4. データモデル・ステータス伝播（Roll-up）

### 4.1 バッジ状態と優先順位
数値が小さい状態を親フォルダに伝える。

| 優先度 | BadgeID | 意味 |
|---|---|---|
| 1 | `conflict` | マージ競合 |
| 2 | `modified` | 変更・削除・リネーム |
| 3 | `added` | 新規追加（ステージ済み） |
| 4 | `untracked` | 未追跡 |
| 5 | `clean` | 変更なし |
| 6 | `ignored` | `.gitignore` 対象 |
| 7 | `none` | Git 管理外（バッジなし） |

親フォルダへの伝播:
- `conflict` `modified` `added`: 常に伝える。
- `untracked`: 設定で ON/OFF（既定 ON。`Preferences.propagateUntracked`）。
- `clean`: 上位の状態が無いときだけ（土台の値がそのまま残る）。
- `ignored` `none`: 伝えない。
- 「無視されたファイルのバッジを表示する」を切ると、返す直前で `ignored` を `none` にする（既定は表示。`RepositoryStore.statuses`）。

色・記号は 7.4。

### 4.2 Roll-up 計算
リポジトリルート単位で、次の 2 つを**同時に**走らせる（`StatusService.snapshot` の `async let`）。
1. 状態: `git --no-optional-locks -c core.quotepath=false -c core.precomposeunicode=true status --porcelain=v2 --branch -z -unormal --ignored=matching`
   - `-uall` ではなく `-unormal`。未追跡フォルダは 1 行で返るので、その配下のパスは「未追跡」を引き継ぐ。理由: 未追跡ファイルが大量にあるときの遅さを避けるため（`DESIGN_REVIEW.md` 中-5。**推測**として記録されたもの）。
   - `--branch` で、ブランチ名と上流との差（`# branch.ab`）も同じ 1 回で読む。
2. 土台: 追跡ファイルの一覧（`git ls-files -z`）から作る「土台」。**索引が変わらない間は、前回のものを使い回す**（4.4）。

そのあと:
3. 状態の出力（NUL 区切り）を解析する（`StatusParser`。切り分けは 17 章の「NUL 区切りの解析」）。
4. 土台の上に「差分」を重ねる（`RollUp.overlay`）。差分は、`git status` に出た項目と、その親フォルダへの伝播ぶんだけ。
5. 伝播は、変更のある各パスから親をたどり、すでに同じか上位の状態なら、そこで止める。ルート自体にも付ける。
6. 未追跡・無視のフォルダが 1 行で返ってきたときは `inheritedDirectories` に記録する。配下のパスは、近い親から順に見て、最初に見つかった状態を引き継ぐ。

### 4.3 主なデータ構造
```swift
// TerrapinIPC
enum BadgeState: String, Codable, Comparable { case conflict, modified, added, untracked, clean, ignored, none }

// TerrapinCore
struct StatusEntry { let path: String; let state: BadgeState; let isDirectory: Bool
                     let xy: String; let originalPath: String?; let submodule: SubmoduleWorkState? }
struct StatusReport { var branch: String?; var entries: [StatusEntry]; var ahead: Int?; var behind: Int? }

struct RepoSnapshot {            // 土台と差分の 2 層
    let root: String
    let branch: String?          // ブランチ上にいないときは nil
    let ahead: Int?, behind: Int?   // 上流が無いときは nil
    let inheritedDirectories: [String: BadgeState]
    let base: RollUp.CleanBase   // 土台。追跡ファイルと親フォルダを「変更なし」で埋めたもの。共有して変えない
    let overlay: [String: BadgeState]   // 差分。土台と違うものだけ
    var badges: [String: BadgeState] { get }   // 計算プロパティ。呼ばれたときだけ全件の辞書を作る
    func badge(forAbsolutePath:) -> BadgeState // 1 件ずつ引く。土台と差分の両方を見る
    var hasChanges: Bool { get }               // ルートの状態が added 以上に高いか
}

// TerrapinIPC（拡張へ JSON で渡す）
struct MenuContext: Codable {
    let isInsideRepository: Bool
    let repositoryRoot: String?
    let branch: String?
    let hasChanges: Bool
    let ahead: Int?, behind: Int?
    let ongoingOperation: MenuOngoingOperation?   // merge / rebase / cherry-pick / revert / bisect / am
    let hasRemotePage: Bool                       // origin の URL から Web のページの場所が分かるか
    let hasOwnershipProblem: Bool                 // 持ち主が違うため、git が状態の読み取りを断った（6.7）
}

// TerrapinCore
struct GitError: Error { let arguments: [String]; let exitCode: Int32; let stderr: String; let kind: Kind }
//   Kind: launchFailed / notARepository / authenticationFailed / indexLocked / conflict / hookRejected / other
```
補足:
- `MenuContext` の `ahead` `behind` `ongoingOperation` は、JSON に無くても読める。知らない操作名は nil として読む。理由（コードのコメント）: 古い Host や新しい Host とやり取りしても、全体が読めなくなるのを避けるため。`hasRemotePage` と `hasOwnershipProblem` は JSON に無ければ false として読む。
- `GitError.kind` は、標準エラーの**英語の文面**から推定する。git の表示が英語でないときは `other` になる。
- 上流との差の「取り込んでいない数」は、最後に fetch した時点のもの。

### 4.4 追跡ファイル一覧のキャッシュ（`TrackedFileCache`）
- 鍵: 索引ファイルの様子（更新日時・大きさ・ファイル番号）。この 3 つがすべて前回と同じなら、前回の一覧と土台を返す。
- ファイル番号を入れる理由（コードのコメント）: git は索引をロックファイルからの改名で書き換えるので、書き換えのたびに番号が変わる。
- 索引の場所は `git rev-parse --git-path index` で求め、リポジトリごとに覚える。ワークツリーやサブモジュールでも正しい場所になる。
- 一覧を取る**前**に索引の様子を読む。取っている最中に索引が変わっても、次回は必ず取り直しになる。
- 土台は、初めて求められたときに作り、同じ鍵のあいだ共有する。取り直した回には番号（generation）を振り、古い一覧に新しい土台を誤って付けない。
- 索引がまだ無いリポジトリ（最初のコミットもステージも無い）は、様子を nil として扱う。
- リポジトリごとに別々に覚える。

## 5. XPC プロトコル（`TerrapinIPC`）

### 5.1 Extension → Host（`HostServiceProtocol`）
引数は Objective-C 互換の型だけを使う。

| 関数 | 呼ぶ側 | 役割 |
|---|---|---|
| `ping(reply:)` | 拡張・直接起動・確認用 | 疎通確認。`"pong"` を返す |
| `beginObserving(directoryPath:)` | 拡張 | Finder で開かれたフォルダのリポジトリの監視を始める（数えて管理） |
| `endObserving(directoryPath:)` | 拡張 | フォルダが閉じられた。開いている数を減らす |
| `requestStatuses(paths:reply:)` | 拡張 | `[パス: BadgeID]` を非同期で返す。バッジなしは空文字 |
| `queryMenuContext(directoryPath:reply:)` | 拡張 | フォルダの状況（`MenuContext` の JSON）を返す |
| `triggerAction(name:targetPath:selectedPaths:)` | 拡張・直接起動 | メニューが押された。`name` は `MenuAction` の rawValue。画面を開く |
| `requestWatchedFolders(reply:)` | 拡張 | 監視フォルダの一覧（正規化済みのパス）を返す |
| `showSettings()` | 直接起動・確認用 | 設定画面を前面に出す |
| `queryAgentIdentity(reply:)` | 直接起動・設定画面・確認用 | 動いている常駐のアプリの場所とバージョン（`AgentIdentity` の JSON）。拡張は呼ばない |
| `askPass(prompt:mode:credentialHelperState:reply:)` | askpass として起動したプロセス | 認証の質問を常駐の入力欄で聞く。呼び出し元が自分と同じ実行ファイルでなければ断る |

- 元の設計書の `executeAction` は `triggerAction` に、`queryContextMenuContext(targetPath:selectedPaths:)` は `queryMenuContext(directoryPath:)` になった。選択項目は拡張が自分のキャッシュで判断するので、問い合わせには送らない。
- `requestWatchedFolders` の理由: 共有の `UserDefaults` は使わない。サンドボックスなしの Host とサンドボックスの拡張で保存先が一致するか確かめられなかったため（`DESIGN_REVIEW.md` 中-4）。
- 古い Host は `queryAgentIdentity` を知らず、答えが返らない。呼ぶ側は時間を区切って待つ（`HostClient.queryAgentIdentity(timeout:)`。答え・エラー・時間切れのうち最初の 1 つだけを伝える）。

### 5.2 Host → Extension
`DistributedNotificationCenter` で通知する。中身はほとんど載せない。
| 通知 | 載せるもの | 拡張の動き |
|---|---|---|
| `watchedFoldersDidChange` | なし | `requestWatchedFolders` を呼び直し、`directoryURLs` を更新 |
| `repositoryDidChange` | リポジトリのルートのパス | 開いているフォルダの状況を取り直し、表示中の項目のバッジを問い合わせ直す |
| `hostWillQuit` | なし | 利用者の操作で終了するので、続く途切れでは伝え直さない（5.3） |

### 5.3 Host が落ちたとき（つなぎ直し）
起動し直した Host は、どのリポジトリも覚えていない。Finder はバッジを手元に持っているので問い合わせ直さず、新しいフォルダを開くまで監視が始まらない（バッジが古いまま）。そこで拡張が伝え直す。
1. `HostClient` が、使っていた接続の相手が終わったこと（`interruptionHandler`、またはプロキシのエラー）を知らせる。つなげなかったときは知らせない。
2. 拡張は少し待つ。最初は 2 秒。前回の伝え直しから 60 秒以内にまた途切れたら、待ち時間を倍にする（最大 300 秒）。理由: 起動するたびに落ちる Host に、短い間隔で繰り返さないため。
3. 待ったあと、開いているフォルダすべてについて `beginObserving` と状況の取得をやり直し、そのフォルダの中で表示中の項目のバッジを問い合わせ直す。閉じたフォルダの項目は除く。
4. 開いているフォルダが無ければ何も送らない。理由: 送ると launchd が Host を起動するので、要るときまで待つ。
5. 利用者が Host を終了したとき（`hostWillQuit`）は、すぐ後の途切れでは伝え直さない（10 秒以内のものだけ）。理由: 伝え直すと launchd が Host を起動し直し、終了の操作が効かなくなる。強制終了ではこの通知が出ないので、伝え直しが動く。

これらは `HostReconnectPolicy` と `HostResync`（`TerrapinIPC`）にまとめてあり、単体でテストできる。

### 5.4 操作が届かなかったとき
`triggerAction` が XPC で届かないときは、拡張が `terrapin://action?name=…&target=…&selected=…` を `NSWorkspace.open` で開く。本体はその URL を同じ `ActionRequest` として処理する。

## 6. Git 実行エンジン（`TerrapinCore`）

### 6.1 環境変数とバイナリ解決
- 検索順: 利用者の設定 → `/opt/homebrew/bin/git` → `/usr/local/bin/git` → `/usr/bin/git`（`GitBinaryLocator`）。
- `/usr/bin/git` を使う前に `xcode-select -p` の終了コードを確認する。理由: 開発ツールが無いと、実行時に OS のインストール案内が出るだけなので、候補から外す。
- 常駐として起動すると `PATH` が最小になる。そこで、ログインシェルを起動して環境変数を取り、**`PATH` と `SSH_AUTH_SOCK` だけ**を引き継ぐ（`LoginEnvironment`。待つ上限は 3 秒。取れなければ OS の既定の `PATH`）。この取得は、起動時と、設定を変えて git を設定し直すたびに行う。
- 通信を伴う操作（push / pull / fetch / clone / ls-remote、`remote update|show|prune`、`submodule add|update`、LFS の通信系）と、`interactive` を指定した操作は、認証の入力を許す環境で動かす（15 章）。それ以外は `GIT_TERMINAL_PROMPT=0` で、質問で止まらずに失敗させる。

### 6.2 同時実行制御
- `RepositoryQueue`（1 つの `actor`）が、リポジトリのルートごとに順番を管理する。
- 書き込み系（commit / pull / push / checkout など）は、同じリポジトリでは 1 つずつ、頼まれた順に実行する。理由: 同時に走らせると `index.lock` の取り合いで失敗する。
- 読み取り系は、書き込み中でなければ同時に実行できる。先に待っている書き込みがあれば、その後ろに並ぶ。別のリポジトリどうしは待たない。
- 書き込みが終わると（失敗・中止でも）登録済みの通知を呼び、`RepositoryStore.refreshNow` で状態をすぐ読み直す。ファイル監視を待たない。
- 注意: `write` の処理の中から同じリポジトリの `write` / `read` を呼ぶと、待ち合って止まる。

### 6.3 FSEvents 監視
コード（`FSEventsMonitor.swift`、`RepositoryStore.swift`、`FSEventFilter.swift`）と照合した結果。
- 単位はリポジトリのルート。FSEvents のストリームは「ファイル単位のイベント」「すぐ通知」の指定で、まとめる待ちは 0.1 秒。
- 受け取ったパスは `FSEventFilter` で選ぶ。作業ツリーは何でも対象（`*.lock` という名前でも対象。依存関係のロックファイルが追跡されているため）。`.git` の中は次のものだけ。
  - `HEAD`、`index`、`refs/`、`packed-refs`
  - `config`（origin の URL が変わると、ショートカットメニューに「リモートのページを開く」を出すかが変わるため）
  - 途中の操作の目印: `MERGE_HEAD`、`CHERRY_PICK_HEAD`、`REVERT_HEAD`、`BISECT_LOG`、`rebase-merge`、`rebase-apply`（できた・消えたときだけ）
  - `*.lock`、`objects/`、`logs/` などは無視。
- **待ち方**: 最後のイベントから **300ms** 待って読み直す（デバウンス）。イベントが途切れなく続いても、最初のイベントから **2 秒**を超えては待たない（予約済みの読み直しを走らせる）。
- つまり、元の設計書の「受信後 300ms デバウンス」は正しい。ただし、2 秒の上限と、FSEvents 側の 0.1 秒が加わる。
- 読み直しの結果が前と同じなら、拡張には通知しない。
- 監視の対象: 元の設計書は「現在 Finder で開かれているリポジトリのみ」としていた。実装は、**一度開かれたリポジトリの監視を、閉じても止めない**。止まるのは、リポジトリでなくなったときと、覚えている数（30）を超えて古いものから手放すときだけ（開かれているものは手放さない）。この食い違いが意図したものかは、コードから読み取れない（**未確認**）。
- 画面から書き込み操作をしたあとは、この監視を待たずに読み直す（6.2）。

### 6.4 自動の読み取りとリポジトリの設定（`RepositoryConfigGuard`）
Finder でフォルダを開くだけで、Terrapin は利用者の操作なしに git を動かす。リポジトリの `.git/config` は、そのリポジトリを置いた人が自由に書ける（zip で受け取ったものなど）。git 自身も「信頼できない `.git` の中で git を実行するのは安全でない」と書いている（https://git-scm.com/docs/git#_security ）。そこで、**自動の読み取りでは、リポジトリの設定に書かれたプログラムを動かさない**。

- 自動の読み取り（`RepositoryStore` → `StatusService`）が動かす git: `status --porcelain=v2 --branch -z -unormal [--ignored=matching]`、未追跡のフォルダに絞った `--literal-pathspecs status ...`、`ls-files -z`（`TrackedFileCache`）、`rev-parse --git-path index`。どれも `--no-optional-locks` つき。途中の操作は `.git` の中のファイルを見るだけで、git を動かさない。
- git 2.43.0 で確かめた事実（印のファイルを作るプログラムで試した）: `status` は、リポジトリの設定の `core.fsmonitor` のフック（`include.path` 先・`config.worktree`・サブモジュールの設定のものも）と、属性と組み合わせた `filter.<名前>.clean` / `process`（サブモジュールのものも）を動かした。`ls-files` も fsmonitor のフックを動かした。フック（`core.hooksPath` を含む）・`core.pager`・`diff.external`・textconv・`core.sshCommand`・`core.editor`・`credential.helper`・`remote.*.uploadpack` などは動かなかった。`rev-parse`・`git config` は何も動かさなかった。
- 直し方: 読む前に `git config --show-scope -z --get-regexp` でリポジトリの設定（local・worktree の範囲）を、`git config --file <共通の .git>/modules/**/config --includes` でサブモジュールの設定を読み、`status` と `ls-files` に `-c` を足す（`-c` はどの設定ファイルより優先され、サブモジュールの中の git にも引き継がれる）。
  - `core.fsmonitor`: 最後に効く値がリポジトリの設定のフック（真偽値でない）か、サブモジュールにフックがあれば `-c core.fsmonitor=false`。組み込みの監視（`true`。「高速化」タブが書く）はそのまま。
  - フィルター: リポジトリの設定やサブモジュールが書いた clean・smudge・process だけを、利用者自身の範囲（system・global・command）の値か空にし、`required` をその範囲の値か false にする。空の `process` は同じ名前の `clean` も止めるので、書かれていない項目には触らない。`git lfs install`（global に書く）の LFS はそのまま動く。
  - 名前に `=` を含むフィルターは `-c` で上書きできないので、そのリポジトリの自動の読み取りを止める（バッジが出ない。ログに残る）。
- 信頼: 設定の「高速化」タブに「このリポジトリの設定にあるプログラムは、自動の読み取りでは使っていません」と、見つかった設定を出す。「このリポジトリを信頼する…」（確認つき）で、自動の読み取りでもそのまま使う。保存先は Terrapin の設定（`Preferences.trustedRepositoryRoots`）で、リポジトリの中には書かない。
- 利用者が押した操作（Commit・Diff・Pull など、画面を開いてからの読み取りも）は止めない（ターミナルの git と同じ。止めると LFS やフックを使う普通の使い方が壊れる）。
- 限界: サブモジュールの本体が `<パス>/.git` のフォルダにある古い形（`.git/modules` に移されていないもの）は見つけない。`include.path` 先のファイルだけが変わったサブモジュールの設定は、元のファイルが変わるまで読み直さない。Mac 付属の git（2.39 系）での動きは未確認。

### 6.5 競合の印の確かめ
「解決済みにする」（`HistoryOperations.markResolved`）は、`git add` の前に作業ツリーのファイルを読み、競合の印が残っていれば `ConflictMarkersRemainError`（ファイルと行）で止める。画面は既存の確認（`HistoryAlerts.confirm`）で何行目かを出し、「それでも解決済みにする」を選べる（`git add` は印があっても通し、TortoiseGit の Resolved も `git add` をするだけで、印に似た行を本当に書いた文書もあるため）。
- 印の形は `MergeText.conflictMarkerLines`（3 者比較のエディタの保存と同じ判定。印の 1 行の形は `parse` と同じ）。長さは属性 `conflict-marker-size`（既定 7）。開始と終わりの印は 1 行でも数え、祖先（`|||||||`）と区切り（`=======`）は開始の印のあとだけ数える（見出しの下線や罫線で止めないため。`git diff --check` はこれらも印として出す）。
- 確かめないもの: 無いファイル（削除で解決）、普通のファイルでないもの、属性が `-diff`（`binary`）のもの、先頭 8000 バイトに NUL があるもの。
- 「自分側を採用」「相手側を採用」（`takeSide`）と、3 者比較のエディタの「塊ごとに選ぶ」保存は確かめない（中身を片方の側や選んだ側で置き換えるため）。

### 6.6 合わせる前の競合の知らせ
Merge・Cherry-pick・Revert・Rebase の画面に、実行する前に「競合しそうか」を 1 行で出す（`MergePreview`、`MergePreviewService`。`TerrapinCore/History/MergePreview.swift`、画面は `App/Sources/UI/History/HistoryCommon.swift` の `ConflictPreviewLine`）。見込みであって、実行したときの結果を約束するものではない。
- 仕組み: `git merge-tree --write-tree` で、マージを試して競合の有無と名前だけを読む。作業ツリーも索引も読み書きせず、ブランチや HEAD も動かさない。木やブロブはオブジェクトとして書き込むが、どこからも指されないので `git gc` で消える（git 2.43.0 で `.git/objects` が増えることを確かめた）。
- 必要な git のバージョン: Merge は 2.38 以降、Cherry-pick・Revert・Rebase は `--merge-base` のために 2.40 以降。木をそのまま渡せるのは 2.45 以降なので、それより古い git では結果の木から `git commit-tree` で一時のコミットを作って続ける。macOS 14 付属の git は 2.39.3、macOS 15 付属は 2.39.5 なので、この 2 つの OS の付属の git では Merge だけに出て、ほかの 3 つでは何も出ない。macOS 26 の実行機の付属の git は 2.50.1（Apple Git-155。PR #97 の疎通確認の記録）で、4 つとも調べられるはず（**未確認**。Mac で動かした記録がない）。
- 何コミットも順に当てる操作（Cherry-pick と Revert の複数、Rebase）は、1 つ当てた結果を次の「自分の側」にして、最初に競合しそうなコミットで止める。その先は、利用者がどう解決するかで変わる。
- 出し方: 競合しそうなときはオレンジの 1 行で、押すとファイルの名前の一覧と、見込みの限界の説明（作業ツリーの未コミットの変更を含めていないこと。順に当てる操作では、最初に競合しそうなコミットまでを調べていること）が開く。競合がなさそうなときは「競合はなさそうです」だけ。古い git のとき、調べるのに失敗したとき、時間がかかりすぎたときは何も出さず（「なさそう」とも言わない）、理由をログに残す。取り消したときも何も出さず、ログには残さない。
- 読むだけなので、書き込みの順番待ち（6.2 の `write`）を通さない。
- 識別子: 1 行は `<prefix>-conflict-preview`、名前の一覧は `<prefix>-conflict-preview-files`。prefix は `merge`、`pick-revert`、`rebase`。
- 限界（コードのコメントより）: 改行コードや `.gitattributes` のマージドライバが関わると、実際の操作と結果が違うことがある（**推測**）。サブモジュールは指しているコミットの食い違いだけを見る。Git LFS のファイルはポインタで比べる（**推測**）。Rebase は上流にすでにある同じパッチのコミットを飛ばさずに当てる。
- テスト: `MergePreviewIntegrationTests`（実際に `git init` したリポジトリ。Linux の git で動かす）。Mac での結果は**未確認**。

### 6.7 持ち主の違うフォルダ（`safe.directory`）
外付けのディスクや、ほかの利用者が作ったフォルダでは、git が「持ち主が違う」と断って何も読ませない（Issue #80）。Terrapin はこの確認を自分では外さない。理由と直し方を出し、足すかどうかは利用者が決める。
- 見分け方（`SafeDirectory.detect`、`TerrapinCore/Config/SafeDirectory.swift`）: git の文面の最後にある `git config --global --add safe.directory <パス>` の行で見分け、足すパスもこの行から取る。説明の文（2.36〜2.37 は「unsafe repository」、2.38 からは「detected dubious ownership」）は git の表示の言語で変わる。この行は訳のある言語（2.43.0 の de・fr・es・zh_CN・zh_TW で確かめた）でもそのまま残る。Terrapin は git の表示を英語に固定していない（常駐は launchd から起動するので、ふつうは `LANG` が無く英語になる）。パスは git の `sq_quote_buf_pretty` の引用を元に戻して読む。
- 偽の行への備え: git は文面の 1 行目にフォルダのパスをそのまま出すので、名前に改行とコマンドの形の文字を入れたフォルダは、偽のコマンドの行を文面に混ぜられる。そのときはコマンドの行が 2 つ以上になるので、行がちょうど 1 つのときだけ受け取る（git 2.43.0 で、そういう名前のフォルダを作って確かめた）。足す操作では、案内されたパスでもう一度確かめ、同じパスが案内されなければ何も足さない（`SafeDirectoryError.unconfirmedPath`）。
- 画面のエラー: git の失敗を文にする所（`CommitWindowModel.describeGit`。各画面の `describe` がここを通る）で、git の文面の後ろに理由と、そのフォルダだけを足すコマンドを足す（`SafeDirectory.appendingAdvice`）。設定は書き換えない。
- Finder: 常駐の状態の読み取り（`RepositoryStore`）がこの断りで失敗すると、今まではログに 1 行残るだけで、バッジもメニューの状況も出なかった。いまは `MenuContext.hasOwnershipProblem` で拡張に伝え、ショートカットメニューとツールバーのメニューに、理由の行と `Trust This Folder (safe.directory)...` だけを出す（7.1、7.2）。「リモートのページを開く」「リモートのリンクをコピー」も出さず、覚えていた `hasRemotePage` は false に戻す。バッジは出せない（git が何も読ませないため）。
- 足す操作（操作名 `safe-directory`、`AppDelegate.performSafeDirectory`）: 新しい窓は作らず、確認のダイアログで済ませる。表示を英語に固定した `git rev-parse --git-dir` で、断られていることを確かめる（`SafeDirectoryService.check`）。足す値と意味と取り消し方を見せ、「信頼して足す」を押したときだけ `git config --global --add safe.directory <パス>` を動かす。足すのはリポジトリの最上位 1 つで、`*` と `<フォルダ>/*` は `SafeDirectoryService.add` が断る。同じ値がすでにあれば書き足さない。足したあとでもう一度確かめ、まだ断られていればその旨を出す。
- 書く先: `safe.directory` は「保護された設定」（system・global・command の範囲）に書いたものだけが効くので、利用者の設定（global）に書く。Terrapin の設定に覚えて `-c` で渡す方法は採らなかった。ターミナルの git と結果が食い違うため。
- コマンドライン: `terrapin status` は、読めていないときの文とは別の文で、この理由を出す（終了コード 1）。
- テスト: `SafeDirectoryTests`（文面の読み取り）と `SafeDirectoryIntegrationTests`。後者は git の公式のテスト（t/t0033-safe-directory.sh）と同じ `GIT_TEST_ASSUME_DIFFERENT_OWNER=1` で、持ち主が違うものとして扱わせる。画面は `SafeDirectoryUITests`（同じ環境変数をアプリに渡す）。本当に持ち主の違うフォルダ（外付けのディスクなど）での動きは**未確認**。
- 根拠: https://git-scm.com/docs/git-config#Documentation/git-config.txt-safedirectory 、git のソースの `setup.c`・`quote.c`（v2.36.0・v2.43.0）。

### 6.8 Rebase で上に積んだブランチも動かす（`--update-refs`）
Rebase の画面の「この上に作ったブランチも動かす」（Issue #85）。載せ替えるコミットを指しているほかの手元のブランチを、載せ替えた後のコミットへ一緒に動かす。
- git のバージョン: `--update-refs` は git 2.38 から（RelNotes/2.38.0）。`GitFeature.rebaseUpdateRefs`（必須ではない）で確かめ、古い git では選択肢を無効にして「git 2.38 以降で使えます」と理由を出す。macOS 14・15 付属の git は 2.39 系なので使える。
- 動くブランチの一覧（`HistoryOperations.stackedBranches`）: git と同じ決まり（`sequencer.c` の `todo_list_add_update_ref_commands`）で選ぶ。`upstream..HEAD` のマージでないコミットを指している `refs/heads/` のブランチのうち、現在のブランチと、どこかのワークツリーで開いているブランチを除いたもの。画面は対象を読み込んだときに選択肢の下へ名前を出し、実行の確認にも出す。
- 選択肢の初めの値は利用者の設定 `rebase.updateRefs`。使える git では入・切のどちらも `--update-refs` / `--no-update-refs` で明示する（設定ではなく画面の選択どおりに動く）。使えない git には何も付けない。
- 対話式（並べ替え・Squash・Reword・Drop があるとき）: Terrapin は git の指示の一覧を自分の一覧で丸ごと置き換えるので、git が足す `update-ref` の行も消える。そこで、自分の一覧に `update-ref refs/heads/<名前>` を書く。行を書く位置は、指していたコミットの手順と、それにまとめる Squash / Fixup の後ろ（git が autosquash で並べ替えたときと同じ）。Drop にしたコミットを指していたブランチは、その位置の直前のコミットを指す。
- 競合で止まっている間はブランチは動かず、続行して終わったときに動く。中止すれば元のまま（git の動き。テストで確かめた）。
- 限界: 対話式でない Rebase では、載せ替え先にすでに同じ変更があるコミットを git が飛ばす。そのコミットだけを指しているブランチは、一覧に出ても実際には動かない。Pull の Rebase にはこの選択肢を足していない。
- 識別子: `rebase-update-refs`（選択肢）、`rebase-update-refs-branches`（ブランチの名前）、`rebase-update-refs-unavailable`（使えない理由）。
- 根拠: https://git-scm.com/docs/git-rebase （`--update-refs`）、https://github.com/git/git/blob/v2.38.0/Documentation/RelNotes/2.38.0.txt 。

### 6.9 クリップボードのパッチと Stash のパッチ
Issue #83。
- 「パッチの適用」の「クリップボードから」: クリップボードの文字を `ClipboardPatch`（`TerrapinCore/Tools/Patch.swift`）で整えて一時ファイルに書き、あとはファイルを選んだときと同じ道（`git apply --check` で確かめてから適用）を通す。整えるのは 3 つだけ。先頭の BOM を除く。見出しの行がどれも CRLF で終わっていれば、全部の行を LF に戻す。最後に改行が無ければ足す。前後の説明の文や ``` の囲みは git が読み飛ばすので触らない（git 2.43.0 で確かめた）。パッチらしくない中身（`diff --git` も、`---`・`+++`・`@@` の組も無い）は、何も書かずに理由を出す。一時ファイルは別のパッチを選んだときと画面を閉じたときに消す。
- Stash の一覧の「パッチとして保存…」: `git stash show --include-untracked -p --binary` の出力を保存する（`RepositoryOperations.stashPatch`）。読むだけで、Stash は一覧に残る。`--include-untracked`（git 2.32 から）を付けるので、未追跡のファイルも退避した Stash では、そのファイルも「新しいファイル」としてパッチに入る。付けないと、未追跡のファイルが抜けたパッチになる。利用者の設定で `git apply` が読めない形にならないよう、`--no-ext-diff`・`--no-textconv`・`--no-color` と接頭辞（`a/`・`b/`）も指定する。索引に載せていたかどうかの区別は、パッチには残らない。
- 識別子: `apply-patch-clipboard`、`apply-patch-file`（一覧の行）、`stash-list-save-patch`。
- 根拠: https://git-scm.com/docs/git-stash （`show`）、https://git-scm.com/docs/git-apply 。

### 6.10 選んだ行の履歴（`git log -L`）
Issue #87。Blame の画面で選んだ行の範囲の履歴を、履歴の画面（Log）に出す。新しい画面は作らない。
- 選び方: 行をクリックし、Shift を押しながら別の行をクリックする。下の欄の「選んだ行の履歴」を押すと、履歴の画面が開く。
- git の決まり（https://git-scm.com/docs/git-log の `-L`）と、それに合わせた作り。
  - パスの指定と一緒に渡せない（「You may not give any pathspec limiters」）。`--follow` もパスの指定が 1 つ要るので付けない（git 2.43.0 で「--follow requires exactly one pathspec」と断られることを確かめた）。`-L` は自分でリネーム前まで辿る。
  - 起点は 1 つだけ（「you may only give zero or one positive revision arguments」）。`--all` は渡せない。
  - 行番号は起点のコミットのファイルでの番号（「<start> and <end> … must exist in the starting revision」）。コミットを調べている Blame からはそのコミットを起点にする。作業ツリーの Blame からは HEAD が起点になるので、コミットしていない変更でずれた行番号を HEAD の行番号に直す（`LineRangeMapping`。`git diff -U0 HEAD -- <ファイル>` の `@@` の行から計算する）。範囲の中にコミットしていない変更があれば、開かずに理由を出す。
  - パッチを伴う（「Implies --patch」）。パッチと `--no-patch` 以外の出し方（`--name-status` など）は、今の git の文書では使えると書いてあるが、git 2.43.0 では「-L does not yet support diff formats besides -p and -s」と断られる。古い git でも動くよう、パッチだけを使う。
  - `-S` / `-G` との組み合わせは Git 2.54 から。git 2.43.0 では、渡すと別のコミットが出た（正しく絞られない）。使わせない。
- 読み方: 書式の前後に NUL を置き（`%x00<項目>%x00`）、`-z` は付けない。出力は「NUL、項目、NUL、パッチ」の繰り返しになる。NUL で切って、コミットの項目とパッチを分ける（`LineRangeLogParser`）。コミットごとのパッチは範囲の中の変更だけ。履歴の画面は選んだコミットの差分の欄にこのパッチを出す（コミット全体の差分ではない）。
- 履歴の画面でそのまま使えるもの: ページ送り（`--max-count`・`--skip`）、メッセージと作者の検索、絞り込み（作者・期間・マージ・最初の親）。ページ送り・メッセージの検索・期間は統合テストで確かめ、作者・マージ・最初の親は git 2.43.0 で動かして確かめた。
- 履歴の画面で使えなくするもの: 表示範囲の切り替え（起点を変えると行番号が合わなくなる）、ハッシュでの検索（起点を変える）、変更パスの検索（パスの指定）、変更の中身の検索（上のとおり）、統計（`git shortlog` は `-L` を受け取らない）。理由は上の帯の下の説明（`log-line-range-note`）に出す。枝分かれの図はパスで絞った履歴と同じく出さない。
- 上の帯（`LogToolbar`）に部品は足していない。パスで絞った履歴の表示（`log-path-filter`）に、`パス:開始-終了` を出す。
- 識別子: `blame-line-history`（ボタン）、`blame-line-selection`（選んでいる行の説明）、`blame-line-history-notice`（開けなかった理由）、`log-line-range-note`。
- 差分の画面からは開けない（行を選ぶ仕組みが無い）。関数の名前で範囲を決める書き方（`-L:<関数名>:<ファイル>`）も使っていない。
### 6.11 部分クローンと浅い複製
Clone の画面の「取り方」（Issue #82）。新しい窓は作らず、既存の画面に 2 つの選択肢を足した。
- 「過去のファイルの中身は、必要になったときに取る」は `git clone --filter=blob:none`。いまのファイルと履歴の全部を取り、過去のファイルの中身（blob）を省く。「履歴を浅く取る」は `--depth=<数>`。数は 1 以上の整数で、読めないあいだは Clone を押せない。git は `--depth` を付けると既定のブランチだけを取る（`--single-branch`）ので、画面にもそう書く。引数は `CloneOptions`（`TerrapinCore/Operations/PartialClone.swift`）が組み立てる。
- git のバージョン: `--filter` は git 2.17 の `git clone` からあり、受け取ったものの確かめ方が 2.19 で直った（RelNotes/2.19.0）。`GitFeature.cloneFilter` は 2.19 で、アプリの最低のバージョン（2.36）より古いので、画面での切り替えは要らない。
- リモートの条件: リモートが `uploadpack.allowFilter` を有効にしていないと、git は「filtering not recognized by server, ignoring」と警告して全部を取る。`file://` でない手元のパスからの Clone では、`--filter` も `--depth` も警告を出して無視する。どちらも終了コードは 0。設定には部分クローンと書かれる（`remote.origin.promisor`）ので、設定からは効いたかどうかが分からない。
- そこで、Clone のあとに読むだけの確認をする（`PartialCloneService`）。`git rev-list --objects --missing=print --max-count=200 HEAD` に `?` で始まる行があれば、省かれたものがある。`git rev-parse --is-shallow-repository` が `true` なら浅い複製。指定したのに効いていなければ、その理由の候補を画面に出す（`CloneOutcome.notes`）。調べるのは HEAD から 200 コミットの範囲だけ（大きなリポジトリで待たせないため）。
- 読み取りが起こす通信: 部分クローンでは、足りない中身が要るたびに git が自分でリモートから取る。git 2.43.0 で 1 つずつ確かめた。取りに行くのは blame、`log -S`・`-G`、`log --numstat`・`--stat`、`show`・`diff`（差分の本文と行数）、`cat-file`、`ls-tree -l`、`grep`、`archive`、`checkout`。取りに行かないのは `log`（一覧）、`--name-status`、`status`、大きさを出さない `ls-tree`。
- 案内: Blame と履歴の画面は開いたときに `remote.<名前>.promisor` を読み、部分クローンなら 1 行の案内を出す（`PartialCloneState.readingNotice`）。Blame は 1 コミットごとに取りに行くことがあり、変更内容の検索（-S・-G）は全部の履歴の中身を取るので、待ち時間が長くなりやすい。案内を出していない画面もある。Repo-browser、ファイルの情報、Export、リビジョンどうしの Diff、Switch / Checkout でも通信は起きる。
- 認証: 読み取りの実行には認証の入力（askpass）を付けていない。credential helper や ssh-agent で通らないリモートでは、足りない中身を取れず、git のエラーが画面に出る。
- 識別子: `clone-filter-blobs`、`clone-shallow`、`clone-depth`、`clone-depth-problem`、`clone-options-note`、`clone-result-notes`、`blame-partial-clone-notice`、`log-partial-clone-notice`。
- テスト: `PartialCloneTests`（`file://` のリモートで、`uploadpack.allowFilter` がある場合と無い場合、`--depth`、手元のパス、Blame が取りに行くこと）。画面は `PartialCloneMaintenanceUITests`。本物のサーバー（GitHub など）相手の部分クローンは**未確認**。
- 根拠: https://git-scm.com/docs/git-clone （`--filter`、`--depth`）、https://git-scm.com/docs/partial-clone 、https://git-scm.com/docs/git-config （`uploadpack.allowFilter`）、https://github.com/git/git/blob/v2.19.0/Documentation/RelNotes/2.19.0.txt 。

### 6.12 定期的な手入れ（`git maintenance`）
設定の「高速化」タブの「定期的な手入れ」（Issue #91）。リポジトリごとに登録する・外す。Terrapin が自分から登録することはなく、ボタンを押したあとにも確認を出す。
- 登録（`MaintenanceService.register`）は `git maintenance start` を実行する。git がすることは 3 つ。利用者の設定（global）の `maintenance.repo` にリポジトリのパスを足す。リポジトリの設定に `maintenance.auto=false` を書き、`maintenance.strategy` がどこにも無ければ `incremental` を書く。macOS では `~/Library/LaunchAgents/` に `org.git-scm.git.hourly.plist`・`daily`・`weekly` を書いて `launchctl bootstrap gui/<利用者の番号>` で launchd に登録する。plist は `start` を実行した git で `git for-each-repo --config=maintenance.repo maintenance run --schedule=<頻度>` を動かす。
- 通信: `incremental` の予定には 1 時間ごとの prefetch（登録されたすべてのリモートへの `git fetch`）が入っている。Terrapin は完全に手元で動く方針なので、`maintenance.prefetch.enabled` がどこにも無ければ、登録の前にリポジトリの設定へ `false` を書く。利用者が自分で決めた値があれば変えず、通信が起きることを行の状態に出す。`false` のときに予定の実行で `git fetch` が動かないことは、`GIT_TRACE` を見るテストで確かめた。
- 外す（`MaintenanceService.unregister`）は `git maintenance unregister`。`maintenance.repo` から消すだけで、launchd の登録は残る。git は `maintenance.auto=false` と `maintenance.strategy` を残すので、そのままでは外したあともコマンドのあとの自動の手入れが止まったままになる。そこで、登録のときにリポジトリの設定へ新しく増えた値を Terrapin の設定（`maintenanceAddedSettings`）に覚え、外すときに、値が登録のときのままなら消す。利用者がもともと書いていた値と、あとで変えた値は残す。ターミナルで登録したリポジトリには記録が無いので、設定は消さない。
- 止める（`MaintenanceService.stopScheduler`）は `git maintenance stop`。launchd の登録を外して 3 つの plist を消す。`maintenance.repo` は変えない。Terrapin の外で登録したリポジトリの定期実行も止まるので、確認にそう書く。
- 失敗したとき: `start` は一覧と設定を書いたあとで launchd への登録に失敗することがある。そのときは書かれた一覧と設定を外してから理由を出す。外せなかったものがあれば、その名前も出す。
- 失敗したときの plist（Issue #104）: `start` は頻度の順に plist を書いて launchd に登録し、登録に失敗するとその場で止まる。自分が書いた plist は片づけない（builtin/gc.c の `launchctl_schedule_plist`）。登録の前に plist が 1 つも無かったときは、残った plist を Terrapin が片づける。まず `git maintenance stop` を実行し、失敗の前に launchd へ読み込まれた plist を外す。`stop` は、読み込まれていない plist の `bootout` に失敗するとそこで止まり、launchctl を実行できないときは plist を消す前に止まる（`launchctl_remove_plists`・`launchctl_boot_plist`）。そのため `stop` の終了コードは見ず、残ったファイルを確かめて、git が書く 3 つの名前のファイルだけを消す。消せなかった plist のパスは外せなかった設定と同じ文に出す。前から plist があったときは、ほかのリポジトリやターミナルでの登録のものなので触らない。
- 状態の表示: 登録の有無は `maintenance.repo` の値と、git が書くパス（`git rev-parse --show-toplevel`。bare では `--absolute-git-dir`）を比べて決める。launchd の登録は plist のファイルがあるかどうかだけを見る。launchd に読み込まれているかは見ていない。plist の置き場所は git に渡す環境変数 `HOME` から求めて画面に出す。
- git のバージョン: `register`・`unregister`・`start`・`stop` は git 2.30 から、launchd を使うのは 2.31 から（RelNotes/2.31.0）。`GitFeature.maintenanceLaunchctl` は 2.31 で、アプリの最低のバージョン（2.36）より古い。
- 識別子: `settings-maintenance-description`、`settings-maintenance-agents-folder`、`settings-maintenance-scheduler`、`settings-maintenance-stop`、`settings-maintenance-notice`、`settings-maintenance-empty`、`settings-maintenance-error`、`settings-maintenance-reload`、行ごとの `settings-maintenance-row-<パス>`・`-state-<パス>`・`-register-<パス>`・`-unregister-<パス>`。
- テスト: `MaintenanceTests` と `PartialCloneMaintenanceUITests`。どちらも実行機の本物の設定と launchd に触れない。利用者の設定は `GIT_CONFIG_GLOBAL` の一時ファイルにし、plist の置き場所は `HOME` を一時フォルダにして変える。launchctl は git の公式のテスト（t/t7900-maintenance.sh）と同じ `GIT_TEST_MAINT_SCHEDULER="launchctl:<代わりのコマンド>"` で、引数を書き留めるだけのスクリプトに置き換える。本物の launchd に登録して実際に定期実行されることは**未確認**。
- 根拠: https://git-scm.com/docs/git-maintenance 、https://github.com/git/git/blob/v2.43.0/builtin/gc.c 、https://github.com/git/git/blob/v2.43.0/t/t7900-maintenance.sh 、https://github.com/git/git/blob/v2.31.0/Documentation/RelNotes/2.31.0.txt 。

## 7. Finder Sync Extension

### 7.1 ショートカットメニュー
中身は `MenuModel.entries(context:selection:)`（`TerrapinIPC`）が決める。画面を持たないので、`swift test` で確かめられる。拡張は結果を `NSMenu` に並べるだけ。
- **状況がまだ届いていない**: `Terrapin ▸` の中に `Settings...` だけ。理由: 誤った操作を出さないため。
- **リポジトリ外**: `Git Clone...` ／ `Git Create repository here (init)`
- **持ち主の違うフォルダ**（git が状態の読み取りを断った。6.7）: 押せない情報の行「持ち主の違うフォルダのため、git が状態を読ませません」、`Trust This Folder (safe.directory)...`、`Terrapin ▸` の中に `Settings...` だけ。理由: ほかの操作も同じ理由で失敗するため。
- **リポジトリ内**（上から順）:
  1. 途中の操作の欄（7.3。あるときだけ）
  2. `Git Commit -> "<branch>"...`（ブランチ上にいないときは `Git Commit...`）
  3. `Git Sync (Pull / Push)...`
  4. `Diff`（変更・追加・競合のファイルを選んだとき）
  5. `Resolve Conflicts...`（競合のファイルを選んだとき。途中の操作の欄に出ているときは重ねない）
  6. サブメニュー `Terrapin ▸`

サブメニュー `Terrapin ▸` の中身（区切り線ごと）:
| まとまり | 項目 | 出る条件 |
|---|---|---|
| 通信 | `Pull...` `Push...` `Fetch...` | 常に |
| 調べる | `Check for Modifications` `Show Log` `Show Reflog` `Undo Last Operation...` | 常に |
| 〃 | `Blame` | 追跡中のファイルを 1 つだけ選択 |
| 〃 | `Properties...` | 項目を 1 つ選択 |
| 〃 | `Revert...` | 変更あり |
| 参照 | `Switch / Checkout...` `Create Branch...` `Create Tag...` `Merge...` `Rebase...` `Browse References...` `Clean Up Branches...` `Revision Graph` `Repo-browser` `Remotes...` | 常に |
| Stash | `Stash Save...` `Stash List / Pop...` | 常に |
| 未追跡 | `Add` `Add to .gitignore...` | 未追跡の項目を選択 |
| 追跡中 | `Rename...` `Move...` `Delete...` | 追跡中の項目を選択 |
| そのほか | `Resolve Conflicts...` `Bisect...` `Clean up...` `Create Patch...` `Apply Patch...` `Export...` `Request Pull...` `Daemon...` `git svn...` | 常に |
| 構造 | `Submodules...` `Worktrees...` `Git LFS...` | 常に |
| 設定 | `Settings...` | 常に |

- 選択項目の状態は、拡張の `BadgeCache` から読む。手元に無いものは「バッジなし」として扱う。
- 操作の番号: Finder はメニュー項目の題・番号（tag）・画像しか保持しない。そこで `MenuAction` の並びの位置 + 1 を番号にする。**後から足す操作は、必ず列の末尾に足す**（番号がずれないように。コードのコメント）。

### 7.2 Finder のツールバーのメニュー
`MenuModel.toolbarEntries(context:)`。ツールバー項目の名前は `Terrapin`、ツールチップは「ブランチと同期状況」。
- 状況が届いていない、または監視フォルダの外（対象が無い）: `Settings...` だけ。
- リポジトリ外: `Git Clone...` ／ `Git Create repository here (init)` ／ `Settings...`
- 持ち主の違うフォルダ（6.7）: 同じ情報の行、`Trust This Folder (safe.directory)...`、`Settings...` だけ。ブランチ名や「変更なし」は出さない（読めた値ではないため）。
- リポジトリ内（上から順）:
  - 途中の操作の欄（7.3）
  - 押せない情報の行: ブランチ名、上流との差（`↑2 ↓1`、差が無ければ「最新」。上流が無ければ行ごと出さない）、「変更あり」または「変更なし」
  - `Git Commit -> "<branch>"...` `Git Sync (Pull / Push)...` `Pull...` `Push...`
  - `Show Log` `Check for Modifications` `Switch / Checkout...`
  - `Settings...`
- 画像は `toolbar-terrapin`（テンプレート画像。メニューバーと同じ甲羅の絵。`docs/design/icons/final-s2.mjs` で作る）。

### 7.3 途中の操作の表示
作業ツリーで途中になっている操作（Merge・Rebase・Cherry-pick・Revert・Bisect・`git am`）を、メニューの先頭に出す。
- 判定は `RepositoryState.detect`。`.git` の中の目印のファイルを見るだけで、git は起動しない。状態を読み直すたびに更新する。
- 途中の操作だけが変わったときも、拡張にメニューの状況を取り直させる（「変わった」として通知する）。
- 欄の中身:
  - 情報の行「<操作名> の途中です」
  - Merge・Rebase・Cherry-pick・Revert: `Resolve Conflicts...` `Continue <操作名>...` `Abort <操作名>...`（Rebase と Cherry-pick は `Skip Current Commit...` も）。
  - Bisect: `Bisect...`
  - `git am`: 情報の行のみ。
- 続行・スキップ・中止は、どれも「進行中の操作」の画面（`conflicts`）を開く。理由（コードのコメント）: 画面なしで直接実行すると、競合の残りや結果を確かめられないため。押した項目の名前で、その画面で何をするかを示す。
- ターミナルなど外で始めた・終えた操作にも気づけるよう、目印のファイルの変化を監視する（6.3）。

### 7.4 バッジ画像
- `init()` で 6 種（`conflict` `modified` `added` `untracked` `clean` `ignored`。`none` は画像なし）を登録する。
- **【確定】** 形は六角形（甲羅）、白フチ 1.5px、16x16 の @1x / @2x を Asset Catalog に置く。見本: `docs/design/final.png`
- 色・記号: `conflict` 赤の `!`、`modified` オレンジの鉛筆、`added` 青の `+`、`untracked` 灰の `?`、`clean` 緑のチェック、`ignored` 濃灰の `−`。

### 7.5 拡張の手元のキャッシュ
- `BadgeCache`: パスごとのバッジ ID。Finder から高頻度で読まれるので、通信を待たずに返すために持つ。監視フォルダが変わると全部捨てる。
- `known`: Finder から尋ねられたことのある項目（上限 20,000 件。超えたら全部捨てる）。状態が変わったときに、ここから該当分を問い合わせ直す。
- `MenuContextCache`: 開いているフォルダごとの `MenuContext`（上限 500 件。超えたら、開いていないフォルダの分を捨てる）。覚えていない場所（サイドバーなど）は、取りに行く。今回のメニューには間に合わないが、次回から出る。
- 監視フォルダの取得に失敗したときは、2 秒おきに 3 回までやり直す。

## 8. UI / UX

### 8.1 デザイン方針
- 色・書体・余白・角丸・動き・バッジ・アイコン・ロゴの値と使い方は、[`design-system/`](../design-system/README.md) にまとめた（値の元は `design-system/tokens.json`。見本は `design-system/index.html`）。アプリとサイトで値が違う所も、そこに書いてある。
- 黄色（`#F7CB46`）は HEAD だけに使う。Log と Revision Graph の HEAD のラベルが黄色で、文字は濃い色（`Theme.head`、`Theme.onHead`）。文字の色には使わない。
- **【確定】** A 案の配置（左に一覧・右に差分・下にメッセージ）＋ 六角形バッジ。見本: `docs/design/final.png`
- ダーク基準。色は macOS のセマンティックカラーを使い、ライトも破綻させない。表示は設定で「Mac の設定に合わせる / ライト / ダーク」から選べる（`AppAppearance`）。
- キーボード: `Esc` 閉じる ／ `⌘↩` 主要アクション ／ `⇧⌘↩` Commit & Push ／ `Space` チェック切替。**未確認**: 画面ごとに今のコードでどこまで効くか（キーの割り当ては画面の実装側にある）。
- 画面は操作ごとの別ウィンドウ。`DialogWindowManager` が、**同じ名前（キー）の画面は 1 つだけ**にして、開いていれば前面に出す。キーはリポジトリのパスを含むので、別のリポジトリの画面は同時に開ける。画面は表示領域からはみ出さない大きさに収める。
- `Esc` で閉じられるウィンドウ（`EscapeClosableWindow`）。

### 8.2 画面の一覧
操作名は `MenuAction` の rawValue（`terrapin://action?name=…` でも同じ）。「ほか」は、メニューには無く、ほかの画面から開くもの。ファイルは `App/Sources/` からの相対パス。

**コミットと差分**
| 画面 | 開き方（操作名） | 主なファイル |
|---|---|---|
| Commit | `commit` | `UI/CommitWindow.swift`、`UI/Commit/` |
| Diff（選んだファイル） | `diff` | `UI/DiffWindow.swift`、`UI/DiffViews.swift`、`UI/Diff/` |
| Diff（コミット・2 点の比較・作業ツリーとの比較） | ほか（Log の行） | `AppDelegate+Dialogs.swift`、`UI/Log/LogCommitActions.swift` |
| Fetch / Pull / Push / Sync | `fetch` `pull` `push` `sync` | `UI/OperationWindow.swift` |
| 状態の一覧 | `status` | `UI/Status/StatusWindow.swift` |

**履歴と調べる**
| 画面 | 開き方（操作名） | 主なファイル |
|---|---|---|
| Log | `log` | `UI/Log/` |
| Reflog | `reflog` | `UI/History/ReflogWindow.swift` |
| Revision Graph | `revision-graph` | `UI/Graph/RevisionGraphWindow.swift` |
| Repo-browser | `repo-browser` | `UI/Browser/RepoBrowserWindow.swift` |
| Blame | `blame` | `UI/Tools/BlameWindow.swift` |
| Bisect | `bisect` | `UI/Tools/BisectWindow.swift` |

**ブランチ・タグ・リモート**
| 画面 | 開き方（操作名） | 主なファイル |
|---|---|---|
| Switch / Checkout | `switch` | `UI/Refs/SwitchWindow.swift` |
| Create Branch | `branch` | `UI/Refs/CreateBranchWindow.swift` |
| Create Tag | `tag` | `UI/Refs/CreateTagWindow.swift` |
| Browse References | `refs` | `UI/Refs/RefBrowserWindow.swift` |
| Remotes | `remotes` | `UI/Refs/RemotesWindow.swift` |

**履歴の操作と競合**
| 画面 | 開き方（操作名） | 主なファイル |
|---|---|---|
| Merge | `merge` | `UI/History/MergeWindow.swift` |
| Rebase | `rebase` | `UI/History/RebaseWindow.swift` |
| Reset | ほか（Log の行） | `UI/History/ResetWindow.swift` |
| Cherry-pick / Revert（コミット） | ほか（Log の行） | `UI/History/PickRevertWindow.swift` |
| 進行中の操作（続行・スキップ・中止） | `conflicts` | `UI/History/ConflictsWindow.swift` |
| Undo Last Operation | `undo-last` | `UI/History/UndoWindow.swift`（21 章） |
| 競合の解決（3-way マージエディタ） | ほか（進行中の操作の画面から） | `UI/Merge/` |

**日常の操作とファイル**
| 画面 | 開き方（操作名） | 主なファイル |
|---|---|---|
| Clone | `clone` | `UI/Daily/CloneWindow.swift` |
| Init / Add | `init` `add` | `AppDelegate+Daily.swift`（確認の窓だけで、専用の画面は無い） |
| 持ち主の違うフォルダを信頼する | `safe-directory` | `AppDelegate+Daily.swift`（確認の窓だけで、専用の画面は無い。6.7） |
| Clean Up Branches | `branch-cleanup` | `UI/Refs/BranchCleanupWindow.swift`（20 章） |
| Add to .gitignore | `ignore` | `UI/Daily/IgnoreWindow.swift` |
| Revert（ファイルの変更を捨てる） | `revert` | `UI/Daily/RevertWindow.swift` |
| Stash Save / Stash List・Pop | `stash-save` `stash-pop` | `UI/Daily/StashWindow.swift` |
| Clean up | `cleanup` | `UI/Daily/CleanupWindow.swift` |
| 名前を変更 / Git から削除 | `rename` `remove` | `UI/Daily/RemoveRenameWindow.swift` |
| 移動 | `move` | `UI/Files/MoveWindow.swift` |
| 情報（Properties） | `info` | `UI/Files/InfoWindow.swift` |

**パッチ・書き出し・公開**
| 画面 | 開き方（操作名） | 主なファイル |
|---|---|---|
| Create Patch / Apply Patch | `create-patch` `apply-patch` | `UI/Tools/CreatePatchWindow.swift`、`ApplyPatchWindow.swift` |
| Export | `export` | `UI/Tools/ExportWindow.swift` |
| Request Pull | `request-pull` | `UI/Advanced/RequestPullWindow.swift` |
| Daemon | `daemon` | `UI/Advanced/DaemonWindow.swift` |
| git svn（SVN） | `svn` | `UI/Advanced/SVNWindow.swift` |

**構造**
| 画面 | 開き方（操作名） | 主なファイル |
|---|---|---|
| Submodules | `submodules` | `UI/Structure/SubmoduleWindow.swift` |
| Worktrees | `worktrees` | `UI/Structure/WorktreeWindow.swift` |
| Git LFS | `lfs` | `UI/Structure/LFSWindow.swift` |

**設定・認証・メニューバー**
| 画面 | 開き方 | 主なファイル |
|---|---|---|
| 設定（6 つのタブ） | `settings`、メニューバー、直接起動 | `SettingsView.swift`、`Settings/` |
| 認証の入力 | git / ssh の質問 | `AskPass/AskPassPanel.swift` |
| メニューバーのメニュー | アイコンを押す | `StatusItemController.swift` |

補足:
- Log の行のショートカットメニューから開く操作: Checkout、Revert、Reset、Cherry-pick、ここからブランチ・タグを作る、作業ツリーとの比較、親との比較、ブラウズ、パッチの書き出し（`handleLogAction`）。
- Stash Save は、Finder で選んだファイルがあれば「選んだ N 個のファイルだけ」「すべての変更」を選べる（`git stash push -- <パス>`。パスごとに `:(literal)` を付ける）。Reset のモードは Soft・Mixed・Hard・Keep で、Keep が止まったら重なったファイルを `HistoryError.resetKeepBlocked` で出す。
- Log の検索の対象に「増減した文字（-S）」「変更行の正規表現（-G）」がある（中止すると git も止める）。行と変更ファイルのショートカットメニューの「リモートで開く」「リンクをコピー」の URL は、TerrapinCore の `RemoteWebRepository` が origin から組み立てる（https だけ。資格情報は除き、種類の分からないホストでは項目を出さない）。
- Finder のショートカットメニューの「リモートのページを開く」「リモートのリンクをコピー」も、同じ `RemoteWebRepository` を使う。拡張は git を動かさない。常駐（`RepositoryStore`）が、状態を読み直すたびに origin を読み、Web のページの場所が分かるかを覚えて `MenuContext.hasRemotePage` で拡張に伝える（メニューを開くたびには git を動かさない）。項目が押されたら、常駐が HEAD のコミットのハッシュを読み、選んだものがそのコミットにあるかを `git ls-tree` で確かめてから、URL を組み立てる（`RemoteWebRepository.pageURL`）。ファイルは blob、フォルダは tree、リポジトリの最上位はそのコミットでの最上位のフォルダのページ。HEAD のコミットに無いもの（追加しただけのファイルなど）とサブモジュールでは、理由を出して開かない。
- Log・Diff・Commit は、さらに細かい部品に分かれる（列の設定、絞り込み、統計、画像の差分、空白の扱い、大きなファイルの注意など）。
- 疎通確認は、このうち 32 の画面が開くことを確かめている（`VERIFICATION.md`）。画面操作のテストは 18 章。

### 8.3 部品分割と状態管理
| 部品 | 役割 |
|---|---|
| `DiffContentView` / `DiffHeaderBar` / `DiffOptionsBar` | 差分表示。Commit・Log・単体で共用。画像は `ImageDiffView` |
| `CommitMessageTextView` / `CommitMessageFooter` / `CommitIssueField` | メッセージ入力、書式の注意、課題番号 |
| `LogTable` / `LogRowView` / `LogFilterBar` | 履歴の表、行、絞り込み |
| `BadgeIcon` | 六角バッジ（画面内表示用） |
| `HistoryHeader` / `RefDialogHeader` / `ToolsHeader` | 分野ごとの共通の見出し・エラー表示 |

- 画面ごとに `@Observable` のモデルを 1 つ持つ（`CommitWindowModel`、`LogWindowModel`、`SettingsModel` など）。
- Git 実行は `TerrapinCore` の型（`GitRunner`、各 Service、`RepositoryQueue`）経由のみ。書き込みは `RepositoryQueue` を通す。
- 設定の保存は Host 側の標準 `UserDefaults`（`Preferences`）。クライアント側フックの登録だけは JSON ファイル（16 章）。
- ファイル・フォルダを選ぶ対話は、必ず `PanelChooser` を通す（18 章）。

### 8.4 設定画面
6 つのタブ（`SettingsView`。一般・フォルダ・バッジ・Git・フック・高速化）。英語の画面では「General / Folders / Badges / Git / Hooks / Performance」。
- **一般**: Finder 拡張の状態（`FIFinderSyncController.isExtensionEnabled`）と、`showExtensionManagementInterface()` で設定画面を開くボタン。**常駐サービス**の状態、ログイン項目の設定を開く、動いている常駐の場所とバージョン、「登録し直す」（14 章）。**表示**（ライト・ダーク）。
  - 理由: Finder 拡張の設定の場所は OS のバージョンで変わるため、文言を固定せず、API で開く（`DESIGN_REVIEW.md` 中-1）。
  - 「会社などが管理している Mac では、『有効』と表示されていても動かないことがあります」の注記を入れている（同 中-2）。
  - **新しいバージョン**: 自動の確認の切り替え（既定はオフ）と「今すぐ確認」（8.5）。
  - **コマンドラインツール**: `terrapin` の置き場所と、PATH に足す 1 行、コピーするボタン（2.4）。
- **フォルダ**: 監視フォルダの追加・削除（入れ子の検査つき）。
- **バッジ**: 未追跡を親フォルダに伝えるか、無視されたファイルのバッジを表示するか。
- **Git**: git の場所（自動 / 手動指定）、git のバージョン、利用者の設定（global）の編集。`pull.rebase`、`core.autocrlf` などを選べる。空欄で保存すると、その項目は設定から削除される。
- **フック**: クライアント側フックの登録（16 章）。その下に、git 自身が動かすフックの一覧（見るだけ。16.1）。
- **高速化**（`FSMonitorSettingsTab`）: 監視中のリポジトリの一覧。リポジトリごとに、git 組み込みのファイル監視（`core.fsmonitor=true`）を入れる・外す（既定はどれもオフ。オンにすると、そのリポジトリの git の設定に書くので、ターミナルの git にも効く）。見込める効果はコードのコメントでは 10 万ファイルで 1.1 秒が 0.39 秒で、1 万では速くならなかった（Mac での再計測は**未確認**）。そのリポジトリの設定にプログラム（`core.fsmonitor` のフックやフィルター）があるときは、自動の読み取りでは使っていないことと見つかった設定を出し、「このリポジトリを信頼する…」（確認つき）と「信頼をやめる」で切り替える（6.4。保存先は `Preferences.trustedRepositoryRoots`）。同じタブの下に「定期的な手入れ（git maintenance）」がある（`MaintenanceSettingsSections`）。同じ一覧のリポジトリを、確認つきで登録する・外す。何がどこに書かれ、何が launchd に登録されるかを先に見せる（6.11）。

### 8.5 新しいバージョンの通知
`UpdateCheck`（`TerrapinCore/Update/`）と `UpdateNotifier`（`App/Sources/`）。自前の通知だけで、ダウンロードや入れ替えはしない（`RELEASE_PLAN.md` 1 章の A）。
- 確認先: `https://api.github.com/repos/kajisho5/Terrapin/releases/latest`。下書きと試験的なリリースは含まれない（https://docs.github.com/en/rest/releases/releases#get-the-latest-release ）。
- 送るもの: 普通の GET。見出しは `User-Agent: Terrapin/<バージョン>`、`Accept: application/vnd.github+json`、`Accept-Language: en`（OS が利用者の言語を付けないよう固定）だけ。クッキーとキャッシュは使わない（`URLSessionConfiguration.ephemeral`）。
- 既定: 自動の確認はオフ（`UpdateCheck.automaticCheckDefault`）。利用者がオンにするまで、自分からは通信しない。すでに保存された値はオンでもオフでもそのまま使い、既定で上書きしない（`UpdateCheck.automaticCheckEnabled(stored:)`）。「今すぐ確認」は、自動の確認がオフでも、押したときだけ問い合わせる。
- 頻度: 自動の確認は、オンのときだけ常駐が行う。起動の 1 分後と 1 時間ごとに「最後の確認から 1 日たったか」を見て、たっていれば確認する。オフのあいだもこの見回りは動くが、設定がオフなら何もせずに戻る。確認した時刻は結果によらず保存するので、1 日 1 回までになる。ログインなしの上限は 1 時間に 60 回。
- 比べ方: `v` の有無は問わない。数字を前から比べる（`0.10.0 > 0.9.0`）。ハイフン付きのタグ・prerelease・下書きは知らせない。
- 見つけたら: メニューバーのメニューの先頭に「新しいバージョン X があります」（押すとリリースのページをブラウザで開く）と「このバージョンは知らせない」。見つけたバージョンは保存し、起動し直しても出す（自分が追いついたら消す）。
- 失敗（オフライン・回数の上限・404 = まだ公開リリースが無い）: 自動の確認ではログに残して次回へ回す（仕様）。「今すぐ確認」では理由を文で出す。「今すぐ確認」で見つけたバージョンは、知らせない設定にしていても知らせる（設定は解く）。
- 権限: 常駐はサンドボックスの外なので、`com.apple.security.network.client`（サンドボックスのアプリの外向きの通信の許可）は要らない（https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.network.client ）。拡張は通信しない。
- 通信の準備: `URLSession` は `URLSessionUpdateTransport` の `static let` に持ち、最初に送るとき（オンの自動の確認か「今すぐ確認」）まで作らない。起動時に作るのは、中身のない `URLSessionUpdateTransport` の値だけ。
- 通信の一覧は次のとおり。コードの走査と読みで確かめ、通信の API を `UpdateNotifier.swift` の外に書くと CI が失敗する。
  - 利用者が押さずに外へ出る通信は、新しいバージョンの確認（オンのときだけ）だけ。
  - 利用者の操作で Mac の `git` が行う通信は、Clone、Fetch、Pull、Push、Sync、ブランチ・タグの Push と削除、Submodule の追加・更新、Git LFS の取得・ロック・実体の取得、`git svn`。どれも `App/Sources/UI/` の画面から、利用者が押したときだけ動く。画面を開いただけでは Fetch などは動かず、送るものと受け取るものの一覧は手元の履歴の件数だけから作る。認証の質問は git が起動する askpass が受け、同じ Mac の XPC（画面操作のテストでは Unix ソケット）で常駐の画面に渡す。
  - 利用者の操作で別のプログラムが行う通信は、ブラウザで開く課題管理システムの URL・リリースのページ・リモート（origin）のページ（`NSWorkspace.shared.open`）、`git daemon` の待ち受け（既定は 127.0.0.1 だけ）、利用者が登録したクライアント側フック。
  - 通信にあたらないものは XPC（同じ Mac の Mach サービス）、FSEvents、`Process` で呼ぶ `git`・`/usr/bin/open`・`xcode-select`・`/usr/bin/tar`。
- 確かめられていない範囲: Mac の実機で通信を観測していない。macOS 自体の通信と、起動後に 1 回だけ起動するログインシェル（利用者のシェルの設定ファイルが動く）、git が呼ぶ credential helper や ssh は、走査の外にある。
- 画面操作のテストでは通信しない（18.5）。既定がオフなので、自動の確認は始まらない。確かめるテストは `UpdateCheckTests`（既定・保存された値）と `UpdateCheckUITests`（画面の既定、開き直しても残る）。

### 8.6 画面の言語
Issue #27。画面の言葉は英語（既定）、日本語と、次の段階で足した 9 言語（de・fr・es・zh-Hans・ko・pt-BR・it・zh-Hant・ru）。Mac の言語に合う言語で出て、持っていない言語の Mac では英語で出る。9 言語の訳は Claude が書いたもので、母語の人の確認はまだ。設定に言語の切り替えは置かず、変えたいときは macOS のシステム設定の「言語と地域」の「アプリケーション」で選ぶ。決めたことと理由、検査、言語の足し方、用語集は `docs/LOCALIZATION.md`。
- 表は String Catalog（`.xcstrings`）。アプリ（`Localizable`、`TerrapinCore`、`InfoPlist`）と Finder 拡張（`TerrapinIPC`）の 4 つ。全部の文字列がここから引かれる。Info.plist の `CFBundleDevelopmentRegion` は `en`、`CFBundleLocalizations` は表にある 11 言語（検査で表の言語と同じかを確かめる）。
- 鍵は今の日本語の文のままにした（約 1,500 の文字列を書き換えず、日本語の画面テストを壊さないため）。SwiftUI の `Text("…")` などは文字列リテラルをそのまま鍵として引き、それ以外（補間や連結のある文、AppKit の窓、エラーの文、パッケージの中の文）は `tr("…")`（`LocalizedText`）を通す。パッケージは表を持たず、動いているアプリか拡張の束の表を引く。Linux では表を引かず、いつも鍵を返す。
- `Scripts/check-localization.py` が、日本語の文字列が上の 2 つのどちらかの書き方であること、使う鍵が全部表にあること、全部の言語の値がそろい書式の指定子が合うことを確かめる。CI の「パッケージのテスト」で動く。
- 画面テストは日本語の文言で探す既存のものを `-AppleLanguages (ja)` で動かし、英語は `EnglishUITests` と `ScreenshotGalleryEnglishUITests`、9 言語は `ScreenshotGalleryLanguagesUITests`（言語ごとに 5 画面をライトで撮る）が受け持つ。
- コマンドラインの `terrapin` の文言は、いまは英語だけ（2.4）。
- ショートカット App のアクションの名前・説明・呼び出しの文だけは、鍵が英語の 2 つの表（`AppIntents`、`AppShortcuts`）に入れる（2.5）。訳を引けなかったときにシステムが鍵をそのまま出すので、英語の Mac に日本語が出ないようにするため。`check-localization.py` は、この 2 つの表も `App/Sources/Shortcuts` のコードと突き合わせる。
- **未確認**: 英語と 9 言語の画面の実機での見え方（`VERIFICATION.md`、手順は `MANUAL_CHECK.md`）。

### 8.7 終わった操作の通知
Issue #84。`CompletionNotice`（`TerrapinCore/Operations/`。判断と文面）と `CompletionNotifier`（`App/Sources/`。macOS の UserNotifications）。
- 対象: Clone・Fetch・Pull・Push・Sync（`CloneWindowModel` と `OperationWindowModel`）。ほかの操作（Submodule の更新、Git LFS、`git svn` など）は対象にしていない。
- 出す条件（`CompletionNotice.shouldNotify`）: 設定がオン、30 秒以上かかった、その画面が手前にない（アプリが前面でないか、その画面がキーウィンドウでない。閉じたあとも含む）、成功か失敗で終わった。利用者が中止したものは知らせない。
- 既定はオフ。オフのあいだは `UNUserNotificationCenter` に触らず、許可のダイアログも出さない。設定の「一般」でオンにしたときに、まだ聞いていなければ許可を求める（Apple の案内:「Make the request in a context that helps people understand why your app needs authorization」、https://developer.apple.com/documentation/usernotifications/asking-permission-to-use-notifications ）。
- 断られているとき: 設定はオンのまま、「一般」にそのことと直し方（システム設定の「通知」）を出す。システム設定を開くボタンは置いていない（システム設定のその画面を開く URL を、Apple が文書にしていないため）。出す前にも許可の状態を読み（「Always check your app's authorization status before scheduling local notifications」）、許可が無ければ出さない。
- 文面（`CompletionNotice.content`）: 題は「<操作の名前> が終わりました」か「<操作の名前> に失敗しました」、本文はリポジトリのフォルダの名前。リモートの URL、資格情報、git のエラーの文面、フォルダの場所は出さない。Clone は保存先のフォルダの名前を出す。
- 押したとき: 通知に持たせた画面の名前（`DialogWindowManager` の key）で、その画面を手前に出す。もう閉じていれば、アプリを前面に出すだけ。同じ画面の通知は 1 つにまとめる（要求の名前を画面ごとに同じにする。「If the identifier matches a previously delivered notification, the system … replaces the old notification with the new one」）。
- アプリが前面のとき（Terrapin のほかの画面を見ているとき）も出すよう、`userNotificationCenter(_:willPresent:withCompletionHandler:)` で表示を指定する。実装しないと出ない（「the system behaves as if you had passed the UNNotificationPresentationOptionNone option」）。
- Info.plist の鍵と entitlement は足していない。Apple の上の文書と `UNUserNotificationCenter` の文書に、手元の通知のために要る鍵の指定は無い。メニューバーに常駐するアプリ（`LSUIElement`）についての制限も、文書には見当たらなかった。**Mac の実機では未確認**（12 章）。
- 画面操作のテスト（DEBUG ビルドの `--ui-test`）: 本物の通知にも許可の要求にも触らない（18.5）。

## 9. リポジトリ構成
```
Terrapin/
+- project.yml
+- Config/            Base.xcconfig / Local.xcconfig.example
+- App/
|  +- Sources/        AppDelegate*, RepositoryStore, XPCServer, FSEventsMonitor, AgentRegistrar,
|  |                  CommandLineTools, Preferences, UpdateNotifier, UI/, Settings/, AskPass/,
|  |                  Shortcuts/（ショートカット App のアクション。2.5）、ServiceMenuProvider（2.6）
|  +- Resources/      Info.plist, Terrapin.entitlements, LaunchAgent.plist.template, Assets.xcassets,
|                     Localization/
+- FinderSyncExtension/
|  +- Sources/        FinderSync.swift, BadgeCache.swift, MenuContextCache.swift
|  +- Resources/      Info.plist, TerrapinFinderSync.entitlements, Assets.xcassets, Localization/
+- CommandLineTool/   Sources/main.swift（`terrapin`。2.4）
+- Packages/
|  +- TerrapinCore/   Sources/ Tests/
|  +- TerrapinIPC/    Sources/ Tests/
+- UITests/           画面操作のテスト（XCUITest）
+- Scripts/           generate.sh, build.sh, smoke-test.sh, stability-test.sh, ui-test.sh,
|                     finder-ui-test.sh, perf-test.sh, release-build.sh, write-launch-agent.sh,
|                     check-network-use.py, check-localization.py, ui-test-groups.py（tests/ に試験）、
|                     test-git-lfs-server.py, test-git-http-server.py, start-http-test-server.sh,
|                     check-system-dialogs.sh, badge-pixels.py, build-gallery.py
+- design-system/     デザインの値と使い方（8.1）
+- site/              紹介サイト（9.1）
+- packaging/         homebrew-tap/（9.1）
+- .github/workflows/ ci.yml, release.yml, pages.yml
+- docs/
```
- `.xcodeproj` はコミットしない（`xcodegen generate` で毎回作る）。
- 本体のアプリはサンドボックスなし（権限は App Group だけ）。拡張はサンドボックスあり + App Group。`UITests` の実行役は、テストの中で `git` を動かすのでサンドボックスに入れない。
- 本体の依存は `TerrapinCore`、`TerrapinIPC`、拡張（埋め込み・署名あり）。拡張の依存は `TerrapinIPC` と `FinderSync.framework` だけ。

### 9.1 アプリの外にあるもの
アプリのビルド（`project.yml`）には入らない。
- **デザインシステム**（`design-system/`）: 色・書体・余白・バッジ・アイコン・ロゴ・動き・言葉の決まりを、実際のファイルから写してまとめたもの。値の元は `tokens.json`、`build.py` が `tokens.css`、`theme-map.md`、見本のページ `index.html` を作る。アプリとサイトで値が違う所は、そこに書いてある。新しく決めたものではない。
- **紹介サイト**（`site/`。Astro。英語と日本語）: 公開先は https://kajisho5.github.io/Terrapin/ 。`main` に `site/**` か `pages.yml` の変更が入ると、`.github/workflows/pages.yml` が Linux の実行機でビルドして公開する。2026-11-30 に、公開先が 200 を返すことと、`main` への push の Pages の実行（46348432995）が成功していることを確かめた。**未確認**: iPhone での動き。ダウンロードのボタンは、`site/src/content/release.json` の `status` が `unreleased` のあいだは押せない表示で、`released` にすると GitHub の最新のリリースへのリンクになる（公開の準備の `Scripts/bump-version.py` が書き換える。`docs/RELEASING.md`）。
- **Homebrew の tap**: `packaging/homebrew-tap/` は、tap のリポジトリに置く中身の元（Cask の `Casks/terrapin.rb`、1 日 1 回リリースを見て Cask を書き換えるワークフロー、書き換えのスクリプトと試験）。配布用のリポジトリは `kajisho5/homebrew-tap`。2026-11-30 に公開の内容を見ると、Cask の `version` と `sha256` は仮の値のままで、Terrapin にはまだリリースが無い。`brew install` は**未確認**。決めたことは `docs/RELEASE_PLAN.md`。

## 10. 実装フェーズと完了条件
- **Phase 0**: 骨格と Finder Sync の疎通確認。詳細は `PHASE0_SPEC.md`（Phase 0 の時点の記録）。完了。
- **Phase 1**: `TerrapinCore` と単体テスト。日本語ファイル名・空白入りパス・入れ子・競合・`.gitignore` を網羅した `swift test` が通る。完了。
- **Phase 2**: リアルタイムバッジ。編集・保存から 1 秒以内にバッジが変わる。CPU 高騰が起きない。完了（13 章の実測）。
- **Phase 3**: Commit、Diff、Log、Pull / Push / Fetch、Revert、Switch、Clone / Init、Settings が動き、操作後すぐバッジに反映される。完了。さらに、8.2 の画面を実装した。
- **Phase 4**: メモリリーク・再接続の検証、Developer ID 署名・公証スクリプト、README。仕組みは用意済み。実機での確認は 12 章の「残っているもの」。

## 11. 実装ガードレール
- `.xcodeproj` を手で編集しない。
- `FinderSyncExtension/` 配下から `Process` や `SwiftUI` を使わない。
- `TerrapinCore` は、実際に `git init` した一時リポジトリでの統合テストと、固定文字列のユニットテストの両方を書く。
- Git の `stderr` は必ず構造化エラー（`GitError`）としてログビューに出す。
- 認証の答え（パスワードなど）は、ログにもファイルにも環境変数にも残さない（15 章）。
- ファイル・フォルダを選ぶ対話は `PanelChooser` を通す。
- テストの確認用の経路（`--ui-test`、テスト用の保存先、`PanelChooser` の答え）は DEBUG ビルドだけに入れ、配布用には入れない。
- 仕様の曖昧さや SDK の変更を見つけたら、推測で回避せず設計書との差分を報告する。

## 12. 未確認事項
Phase 0 で解消したもの（詳細は `PHASE0_SPEC.md` 7章）:
- `SMAppService.agent` の Mach Service に Finder 拡張から接続できる → **確認済み**
- GitHub Actions の実行機で Finder 拡張を有効化し、画面キャプチャを取れる → **確認済み**
- 仮署名でも App Group 経由の通信が成立する → **確認済み**（Team ID なしの名前で動作）

Phase 2 で確認したもの（`macos-26`、仮署名ビルド）:
- 状態ごとのバッジ（追加・変更・未追跡・無視・変更なし）が Finder に出る（`docs/design/phase2-ci-badges.png`）
- 保存から状態の読み直し完了まで 529 ミリ秒（目標 1 秒以内。1 回の測定）
- 何も変えない 15 秒間、読み直しは 0 回（空回りなし）

残っているもの（詳しくは `VERIFICATION.md` (c)）:
1. 署名・公証をした dmg での動作。配布用の手順（`.github/workflows/release.yml`。共通基盤リポジトリ runway の `mac-notarize.yml` を使う）を手動で 1 回実行して成功した（実行 46270259811、2026-11-29。Phase 2 の時点のアプリ）。今の機能がそろったアプリでの再確認と、タグを打ってリリースの下書きができるまでの流れは**未確認**。
2. Finder のショートカットメニューとツールバーのボタンを、実際に押す自動の確認（`Scripts/finder-ui-test.sh`）。まだ通っていない（直近の実行は FAIL 8。直しは PR #99 で確認中。18.9）。人の目での確認も未実施。
3. 認証つきの通信（HTTPS のパスワード、ssh の鍵の合言葉、ホスト鍵の確認）。画面テストの 2 本は Issue #98 のため飛ばされている。
4. アプリを移動・置き換えたときの、常駐サービスの登録し直し。
5. macOS 14 での動作。
6. 本物の LFS サーバーと本物の SVN サーバー相手の動作、Daemon の画面操作、画像の差分の見た目。
7. 英語の画面の実機での見え方、Homebrew からのインストール、iPhone での紹介サイトの動き、同期アプリのフォルダと並べたときの見え方。
8. 新しい機能（合わせる前の競合の知らせ、`terrapin`、競合の印の確認、自動の読み取りの守り）の、Mac での動き。
9. 終わった操作の通知（8.7）。通知が実際に出るか、押すと画面が手前に出るか、メニューバーに常駐するアプリ（`LSUIElement`）と仮署名のビルドで許可のダイアログが出るかは、どれも未確認。自動で確かめたのは、判断のロジックと、設定の保存、出したことにした通知の記録だけ。手順は `MANUAL_CHECK.md` の 18。

長時間の安定性（`Scripts/stability-test.sh`、約 300 回の操作）は、PR #97 の実行で PASS 41・FAIL 0 だった（常駐のメモリ約 69MB、拡張約 35MB で増えない）。

## 13. 実測と確認の状況
確認は GitHub Actions の `macos-26` で行った（速度の実測は 2026-11-29、3 CPU）。何をどこまで確かめたかは `VERIFICATION.md` にある。
- 実測（状態の読み取り 1 回、3 回の中央値）: 1 万ファイルは初回 0.32 秒・2 回目以降 0.09 秒・100 変更＋50 未追跡の後 0.15 秒、最大メモリ 33.6MB。10 万ファイルは初回 1.72 秒・2 回目以降 1.33 秒・変更後 0.91 秒、最大メモリ 142.0MB。参考として Linux（4 CPU）の 10 万ファイル・2 回目以降は 0.13 秒。
- 10 万ファイルでの macOS の遅さは改善の作業中。内訳（`git status` そのものが大半）は**推測**で、裏付けていない（19 章の fsmonitor の切り替えも参照）。
- 保存からバッジ更新までは 529 ms（疎通確認での 1 回の実測）。
- Mac で最後に全部通った実行（PR #97、実行 46361657167、macOS 26.7.2 / Xcode 26.6）: TerrapinCore 1004 本（飛ばし 2）、TerrapinIPC 63 本、画面操作 157 本実行（飛ばし 8）、失敗 0。出どころは `VERIFICATION.md`。
- 今のコードのテストの本数はここには書かない（コードと一緒に変わり、文書の数が古くなるため）。数え方は `VERIFICATION.md` の「Linux だけで確かめていること」にある。上の実行のあとに英語化と新しい機能のテストを足したので、今の数は上の実行の本数より多い。
- 自動で確かめられていないこと（ショートカットメニューの押下、認証つきの通信など）は `VERIFICATION.md` の (c)、人が Mac で確かめる手順は `MANUAL_CHECK.md`。

## 14. 常駐の登録と登録し直し
`AgentRegistrar`（`App/Sources/AgentRegistrar.swift`）と `AgentRegistrationPolicy`（`TerrapinCore`）。

### 14.1 登録するもの
アプリ内の `Contents/Library/LaunchAgents/<ラベル>.plist`（ビルドの最後に書き出す）。主な設定:
- `Label`: 常駐のラベル。`BundleProgram`: `Contents/MacOS/Terrapin`（`.app` ではなく中の実行ファイル）。
- `MachServices`: Mach Service 名（Info.plist の `XPCMachServiceName`）。
- `EnvironmentVariables`: `TERRAPIN_AGENT=1`（常駐として動いていることの目印）。
- `RunAtLoad`: true。`LimitLoadToSessionType`: `Aqua`（画面のあるログインのときだけ）。
- 自動で起動し直す設定（`KeepAlive`）は**無い**。落ちたあとは、次に誰かが Mach Service に接続したとき（拡張の伝え直しなど）に launchd が起動する。

### 14.2 直接起動されたときの流れ
```
アプリを直接起動（Finder、URL など）
  1. 登録が enabled でなければ register()
  2. 常駐へ ping（5 秒で打ち切り）
        答えなし -> 単独で動く（拡張とはつながらない。設定画面で原因を見せる）
  3. 常駐に場所とバージョンを聞く（3 秒で打ち切り）
  4. AgentRegistrationPolicy で「そのまま」か「登録し直す」かを決める
        登録し直す -> unregister -> register -> つなぎ直して確認
  5. 用件（URL の操作、無ければ設定画面）を常駐へ渡す
  6. 最後の ping の答えを待って終了（同じ接続では送った順に届く）
```
- 登録し直したあと enabled にならなかった（許可待ちなど）・失敗したときは、このプロセスで設定画面を出す（許可の案内のため）。

### 14.3 そのままにするか、登録し直すかの決まり
| 状況 | 判断 | 理由 |
|---|---|---|
| 自分が `/Volumes/` の中や App Translocation の場所から動いている | そのまま | ここで登録すると、取り出した後に常駐が起動できなくなる |
| 常駐が問い合わせに答えない | 登録し直す | 問い合わせが無かった頃の古い常駐 |
| 常駐のアプリが元の場所に無い | 登録し直す | 移動・削除された |
| 同じ場所で、ビルド番号か実行ファイルが違う | 登録し直す | 置き換え前の常駐が動き続けている |
| 同じ場所・同じビルド番号 | そのまま | 同じ |
| 別の場所で、自分のビルド番号のほうが新しい | 登録し直す | 新しいほうに揃える |
| 別の場所で、常駐のほうが新しい | そのまま | 古いコピーを開いただけ |
| 別の場所で同じビルド番号 | そのまま | どちらが正しいか決められない |
| ビルド番号が数字と点でなく、比べられない | そのまま | 新旧が分からない |

### 14.4 登録し直しの手順
- 登録済みのまま `register()` を呼んでも `kSMErrorAlreadyRegistered` になるだけなので、先に `unregister` する。解除すると、動いている常駐は終了させられる。解除の完了を待ってから登録する。
- 解除の直後の登録が失敗する、という報告がある（https://developer.apple.com/forums/thread/768592 ）。そのため 1 秒おいて 1 度だけやり直す。
- 設定画面の「登録し直す」は、`open -n <アプリ> --args --reregister-agent --show-settings` で**別のプロセス**を起動して任せる。理由: 常駐自身が解除すると、登録し直す前に自分が終了させられるため。

### 14.5 確認用の起動オプション
| オプション | 動き |
|---|---|
| `--register-agent` | 登録する（enabled なら 0） |
| `--ping` | 常駐に ping する（`pong` なら 0） |
| `--agent-identity` | 動いている常駐の場所とバージョンを出し、このアプリと同じなら 0（違えば 7、判断できなければ 8） |
| `--reregister-agent` | 解除してから登録し直し、同じ確認をする。`--show-settings` を足すと設定画面も開く |
| `--unregister-agent` | 登録を解除する（アンインストール用） |

疎通確認（`smoke-test.sh`）は、同じ場所・同じバージョンと判定されること（`--agent-identity`）までを確かめている。**未確認**: 実際にアプリを移動・置き換えたあとの登録し直し。

## 15. 認証の入力（askpass）の流れ
`TerrapinCore/Config/AskPass*.swift`、`App/Sources/AskPass/`、`XPCServer.swift`。

### 15.1 流れ
```
git / ssh が質問したい
  | GIT_ASKPASS / SSH_ASKPASS が指すスクリプトを起動
  v
askpass-<ハッシュ>.sh        （Application Support/Terrapin/ に書き出したもの）
  | exec <アプリの実行ファイル> --askpass "<質問文>"
  v
Terrapin --askpass           （別プロセス。常駐ではない）
  | 質問を分類。HTTPS なら credential.helper の有無も調べる
  | 常駐へ ping（3 秒）
  +- 常駐が動いている -> askPass(prompt, mode, helperState) を XPC で送る
  |     常駐が入力欄を出す（1 つずつ順に）-> 答えを XPC で返す
  +- 届かない・断られた -> このプロセスで入力欄を出す
  v
答えを標準出力に 1 行（終了コード 0）／ キャンセルは終了コード 1
  v
git / ssh が読む
```

### 15.2 決まり
- **スクリプト**: 本人だけが実行できる権限（0700）で、アプリの Application Support フォルダに書き出す。名前は実行ファイルの場所のハッシュ（FNV-1a）から決める。理由: 常駐のアプリと、開発中に別の場所から起動したアプリが同時に動いても、互いのスクリプトを書き換えないため。中身は実行ファイルを `--askpass` つきで呼ぶだけで、秘密は書かない。書きかけを git が実行しないよう、一時ファイルに書いて名前を置き換える。書き出しは起動のたびと、設定を変えたとき。
- **環境変数**（通信を伴う操作のときだけ）: `GIT_ASKPASS`、`SSH_ASKPASS`、`SSH_ASKPASS_REQUIRE=force`、`GIT_TERMINAL_PROMPT=0`、`TERRAPIN_ASKPASS_GIT`（git の場所。`credential.helper` の確認用）。`DISPLAY` が空のときだけ、中身のない値を入れる（古い OpenSSH への保険。8.4 より前は `DISPLAY` が条件だった。**未確認**: この環境に ssh が無く、挙動は確かめていない）。
- **git は askpass をシェルを通さず、パスのまま実行する**。そのため、パスは引用符で囲まずに渡し、引数つきのコマンドは書けない。だから実行ファイルを呼び直すスクリプトを挟む。git 2.43 で確かめた（`AskPassGitIntegrationTests`）。
- **質問の分類**（`AskPassPrompt.classify`）: ユーザー名、パスワード、ssh 鍵のパスフレーズ、ssh のホスト鍵の確認、そのほか。git と ssh の**英語の決まり文句を読む**しかない。当てはまらないものは「そのほか」にして、質問文をそのまま見せる（誤判定を避けるため）。
- **種類**（`SSH_ASKPASS_PROMPT`）: 入力（隠す欄・隠さない欄）、確認（許可する / しない。答えは `yes`）、通知（閉じるだけ）。通知は、ssh が用事を終えるとこのプロセスごと止まるので、常駐には送らず、このプロセスで出す。
- **呼び出し元の確認**: 常駐は、`askPass` を呼んだプロセスの実行ファイルが自分と同じか確かめる（`proc_pidpath`）。違えば窓を出さず `refused` を返す。理由（コードのコメント）: 答えは利用者のパスワードなので、同じ署名でも Finder 拡張などからは受けない。
- **表示**: 質問文の中の URL のパスワード部分（`https://user:secret@host`）は `****` に置き換える。HTTPS で `credential.helper` が未設定なら、設定の Git タブで `osxkeychain` にする案内を添える。
- **秘密の扱い**: 質問文も答えも、ログに出さない。保存しない。
- 実装は、画面に依存しない部分を `TerrapinCore`（分類、窓の中身の決定、スクリプトの書き出し、`credential.helper` の確認）、画面を `App/Sources/AskPass/` に分けている。

**未確認**: 実際の認証つきの通信（`VERIFICATION.md` (c)）。

## 16. クライアント側フック
TortoiseGit の Client Side Hook Scripts に相当する。git 標準の `.git/hooks` とは別に、アプリが操作の前後に実行する、利用者登録のプログラム。`TerrapinCore/Config/ClientHooks.swift`、`ClientHookGate.swift`、`App/Sources/Settings/Hooks*.swift`。

- **種類**: `start-commit`、`pre-commit`、`post-commit`、`pre-push`、`post-push`、`pre-rebase`。
- **登録**: `~/Library/Application Support/Terrapin/hooks.json`（`version: 1`）。呼ぶたびに読み直す。ファイルが無ければ「登録なし」。読めないときは、登録の内容が分からないので**操作を止める**。保存は一時ファイル経由で置き換える。
- **1 件の中身**: 種類、対象のフォルダ（そのフォルダとその下のリポジトリで有効。フォルダ単位で比べる）、実行ファイルの絶対パス、引数の配列、「終わるまで待つか」、「失敗したら操作を止めるか」、有効・無効。
- **コマンド**: 実行ファイルと引数の配列で持つ。**シェルを通さず**、文字列を連結してコマンドを組み立てない。相対パスは断る（リポジトリの中身に左右されて、意図しないものを実行しないため）。
- **渡すもの**: 登録した引数の後ろに、必ずこの順で 3 つ付ける（TortoiseGit と同じ並び）: ①対象ファイルの一覧を 1 行 1 件で書いた一時ファイル、②メッセージを書いた一時ファイル（無い操作では空文字）、③作業フォルダ。一時ファイルは本人だけが読める場所に置き、待たないフックが終わったあとで消す。環境変数は git と同じもの（ログインシェルから引き継いだ `PATH` など）。
- **止め方**: 待つフックが失敗し、かつ「失敗したら操作を止める」なら、そこで打ち切る。前に実行する種類は操作を実行せず、後に実行する種類は「操作は済んでいます」と知らせる。
- **呼ぶ場所**:
  - Commit 画面: 画面を開いたとき（`start-commit`）、コミットの前（`pre-commit`）、後（`post-commit`）。
  - Push と Sync（`OperationWindow`）: 送る前（`pre-push`）、後（`post-push`）。Sync では、Pull を済ませてから `pre-push` を実行する（送る内容が決まるのは Pull のあとのため）。
  - `start-commit` が失敗しても、「止める」設定のものでなければ、コミットはできる（画面にメッセージが出る）。
  - Fetch と Pull では実行しない（設定画面にもそう書いてある）。
  - **`pre-rebase` は、登録はできるが、実行する場所がコードに見つからない**（未接続。Rebase の画面や `TerrapinCore` のどこからも呼ばれていない）。

### 16.1 git が動かすフックの一覧
Issue #88。設定の「フック」タブの下に「git が動かすフック」の節がある。リポジトリを 1 つ選ぶと、git 自身が動かすフック（`.git/hooks`、または `core.hooksPath` の指す先にあるもの）を並べる。見るだけで、フックのファイルを書き換えず、実行もしない。設計書と承認した絵は `docs/design/new-screens/DESIGN.md` の 2 章にある（同じ文書に、承認済みで未実装の #86 と #89 もある）。

- **読み方**（`TerrapinCore/Config/GitHooksInventory.swift` の `GitHooksService`）: `git rev-parse --path-format=absolute --git-path hooks` で置き場所を読み、`git config --show-scope -z --get-all core.hooksPath` で設定の値と範囲を読む。フォルダの中は `FileManager` で読む。Git 2.54 以降では `git config --show-scope -z --get-regexp '^hook\.'` で、設定に書かれたフックも読む。どれも、リポジトリの設定に書かれたプログラムを動かさない。`git hook list` は使わない（プログラムを動かさないことを確かめられていないため）。
- **分類**（`GitHooksInventory.classify`。git を呼ばない）: 実行される、実行権がなく無視される、設定で止められている、Push を受け取る側で動く、git の知らない名前、の 5 つに分ける。見本（`*.sample`）は数だけを数える。実行できるかどうかは git と同じ見方（`access(X_OK)`）で決める。
- **画面**（`App/Sources/Settings/GitHooksSection.swift`）: リポジトリを選ぶ行、置き場所と「Finder で表示」、フックの行（丸の色と文、いつ動くか）、見本の数、説明を並べる。選べるリポジトリは「高速化」タブと同じである。`core.hooksPath` があるときは設定の範囲と、`.git/hooks` のフックが使われないことを書く。
- **読むとき**: タブを開いたときと、リポジトリを選び直したときに読む。自動の読み取り（Finder のバッジのためのもの）には足していない。

## 17. 速度の設計
大きなリポジトリ（10 万ファイル）でも、状態の読み取りを速くするための設計。実測は 13 章。

### 17.1 土台と差分
- 追跡ファイルは、編集しただけでは増減しない。毎回の読み取りで、追跡ファイル全部を作り直す必要はない。
- そこで、結果を 2 層に分ける。
  - **土台**（`RollUp.CleanBase`）: 追跡中の全ファイルと、その親フォルダを「変更なし」で埋めたもの。索引が変わらない間は共有し、変えない。
  - **差分**（`overlay`）: `git status` に出た項目と、その親フォルダへの伝播ぶんだけ。毎回作るが小さい。
- 引くときは、差分、土台、引き継ぎ（未追跡・無視のフォルダ）の順に見る。結果は、全部を 1 つの辞書で持った場合と同じになる（`RollUpEquivalenceTests` で確かめている）。
- 全件の辞書（`badges`）は、呼ばれたときだけ作る。毎回の読み取りでは使わない。
- 2 つのスナップショットを比べるとき、土台が同じものなら差分だけを比べる。理由: 読み直しの結果が前と同じかを、大きな辞書を作らずに決めるため。
- `git status` と `git ls-files` は並行して実行する（4.2）。

### 17.2 NUL 区切りの解析
- git の `-z` の出力は、NUL（0 のバイト）で区切られる。大きな出力を 1 バイトずつ Swift で回すと遅い（最適化なしのビルドでは特に）。
- そこで、区切りの探索と「ASCII だけか」の判定を、C ライブラリの `strcspn` / `strlen` に任せる（`NULSeparatedRecords`）。結果は 1 バイトずつ調べた場合と同じ。
- 文字列は 1 件につき 1 回だけ作る。ASCII だけのパスは、NFC にそろえても変わらないので、正規化を飛ばす。日本語・濁点つき・不正なバイトを含むものは、1 件ずつ正規化する。

### 17.3 そのほか
- `--no-optional-locks`（3 章）。索引への書き戻しを避け、監視の空回りを防ぐ。
- ファイル監視のデバウンスと、変更なしなら通知しないこと（6.3）。
- 拡張側で、同期の通信をしないこと、50ms でまとめて問い合わせること（3 章）。
- 覚えておくリポジトリは 30 まで（`RepositoryStore.maxRepositories`）。

## 18. テストと確認の仕組み
持ち主は Mac を持っていないので、確認は GitHub Actions の Mac の実行機だけで行う。結果は `VERIFICATION.md`、人が確かめる手順は `MANUAL_CHECK.md`。

| 種類 | 何を確かめるか | 入口 |
|---|---|---|
| 中核のテスト | Git まわりの動きと、本体と拡張の共有部分 | `swift test --package-path Packages/TerrapinCore`（と `TerrapinIPC`） |
| 疎通確認 | 本体・常駐・拡張がつながって動くか | `Scripts/smoke-test.sh` |
| 安定性の確認 | 落ちたあとの立ち直り、メモリ、空回り | `Scripts/stability-test.sh` |
| 画面操作のテスト | ボタンを押して、結果の Git の状態まで | `Scripts/ui-test.sh`（`UITests/`） |
| 速度計測 | 1 万・10 万ファイルでの読み取り | `Scripts/perf-test.sh` |

### 18.1 中核のテスト
- `TerrapinCore` のテストは、固定文字列のユニットテストと、実際に `git init` した一時リポジトリでの統合テストの両方（11 章）。ファイル名の付け方で、解析・計算・統合・画面の表示の決まりが分かれている。
- `TerrapinIPC` のテストは、メニューの中身（`MenuModel`）、つなぎ直しの決まり（`HostReconnectPolicy`）、転送モデルなど。画面にも Finder にも依存しない。`HostServiceProtocol` と `HostClient` は Apple のプラットフォームのときだけビルドされる（`#if canImport(ObjectiveC)`）。
- 件数は 13 章。

### 18.2 疎通確認
`smoke-test.sh` は、ビルドしたアプリを入れ、次を順に確かめる。
- アプリ内に登録用ファイルと拡張がある。常駐が登録でき、`ping` が通る。
- 常駐を止めても、接続すると自動で起動し直す。
- 動いている常駐が、このアプリと同じ場所・バージョンだと判定される。認証用のスクリプトが 0700 で置かれる。
- 拡張が登録・有効化・起動され、状態を受け取りバッジを付ける。ショートカットメニュー用の状況とツールバー用の情報も受け取る。監視フォルダが拡張に伝わる。
- 保存から 1 秒以内に読み直され、何も変えない 15 秒は読み直しが起きない。
- URL で渡した操作が届く。Commit・Diff・Pull・Log など多くの画面が開く。ダーク表示でも開く。
- 画面キャプチャを取る（取れた場合のみ）。
- 拡張のログに出す文字列を疎通確認が探しているので、ログの文言は変えない（`FinderSync.swift` のコメント）。

### 18.3 安定性の確認
`stability-test.sh`。疎通確認のあとに動かす。
1. 常駐を強制終了（kill -9）しても、拡張の伝え直しで起動し直し、バッジの更新が動く（5 回）。
2. 拡張を落としても、起動し直した拡張と常駐の通信が再開する。
3. 書き換え・コミット・ブランチの切り替えを 300 回ほど続けても、メモリが増え続けず、止めれば CPU も落ち着く。メモリは「最後が最初の 2 倍かつ +150MB」を両方超えたら失敗。CPU は止めたあとの 15 秒で 1.5 秒を超えたら失敗。
4. 画面を 10 個続けて開いても、常駐が落ちない。
- CI では `continue-on-error`（初めて実機で動かす確認なので、まず結果を集める扱い）。PR #97 の実行（46361657167）は PASS 41・FAIL 0 で、常駐のメモリは約 69MB、拡張は約 35MB のまま増えなかった。長い時間（数時間）の安定性は**未確認**。

### 18.4 画面操作のテスト
- XCUITest（`UITests/`）。実際にボタンを押して、結果の Git の状態まで確かめる。つなぐ先は、同じ実行機に作る手元のリポジトリだけ。
- 起動のしかた: `--ui-test --action <操作名> --target <リポジトリ> [--selected <パス>]...`。本体は常駐側に渡さず、**そのプロセスで画面を開く**（`AppDelegate`）。
- テストごとに一時フォルダに新しいリポジトリを作る。git は `GIT_CONFIG_GLOBAL=/dev/null` など、利用者の設定に左右されない環境で動かす。名前はすべて架空。
- CI ではテストクラスを 3 組に分け、3 台の実行機で並べて動かす（18.8）。手元の Mac では `Scripts/ui-test.sh` が全部を順番に動かす。
- 範囲は `VERIFICATION.md` の表（コミット、Push、ブランチ・タグ、リモート、ログ・差分、Reset 系、マージ・競合・Rebase、Stash、ファイル操作、Clean up、Clone、調べる、状態一覧・Worktree・Submodule、Repo-browser・Revision graph）。

### 18.5 テスト時の保存先の分離
画面操作のテストが、利用者の設定を書き換えないように、DEBUG ビルドを `--ui-test` で起動したときだけ、保存先を切り替える。配布用には入らない。
- 設定（`Preferences`）: 専用の `UserDefaults`（`<Bundle ID>.ui-test-preferences`）を使い、起動のたびに空にする。監視フォルダも同じ保存先なので、常駐側の設定も汚さない。「開き直しても設定が残る」ことを確かめるテストだけは、環境変数 `TERRAPIN_UITEST_KEEP_PREFERENCES=1` で空にしない。
- クライアント側フックの登録: 環境変数 `TERRAPIN_UITEST_HOOKS_PATH` が指す場所。
- 新しいバージョンの確認: 本物の通信をしない。環境変数 `TERRAPIN_UITEST_UPDATE_RESPONSE` が指すファイルを応答（HTTP 200）の本文として読む。無ければ通信せずに失敗にする。自動の確認は始めない。
- Commit 画面の保存（下書きなど）: 一時フォルダの `terrapin-ui-test-state/` の下に、対象のリポジトリごとに分ける。
- 操作の控え（20 章、21 章）: Commit 画面の保存と同じフォルダの下の `undo/`。
- 履歴の列の設定も、テスト時は専用の保存先を使う。
- 終わった操作の通知（8.7）: 本物の通知も許可の要求も行わない（許可のダイアログが出ると、ほかの画面テストのクリックを覆う）。`CompletionNotifier` が、記録だけの `RecordingNotificationBackend` を使う。出したことにした通知は環境変数 `TERRAPIN_UITEST_NOTIFICATION_LOG` が指すファイルに「題、タブ、本文」の 1 行で足す。許可を求められたときの答えは `TERRAPIN_UITEST_NOTIFICATION_AUTHORIZATION`（`deny` で断る）、時間の決まりは `TERRAPIN_UITEST_NOTIFICATION_MIN_SECONDS`、画面が手前にないものとして扱うかは `TERRAPIN_UITEST_NOTIFICATION_ASSUME_BACKGROUND=1` で決める。配布用のビルドを `--ui-test` で起動したときも、本物の通知には触らない（`SystemNotificationBackend` が何もしない）。

### 18.6 対話の入口 `PanelChooser`
- ファイル・フォルダを選ぶ対話（`NSOpenPanel` / `NSSavePanel`）の入口。アプリの中で対話を出すときは、必ずここを通す。
- 通常は今までどおり対話を出す。DEBUG ビルドで `--ui-test` かつ環境変数 `TERRAPIN_UITEST_PANEL_ANSWERS` があるときだけ、対話を出さず、答えを順に返す。理由: 画面操作のテストは、システムの対話を操作できないため。
- 答えは `|` 区切りのパスの列。1 回の対話に 1 つずつ使う。空の要素は「キャンセル」。使い切ったあともキャンセル。パスに `|` は使えない。
- 種類は、ファイル 1 つ・ファイル複数（テストでは 1 つ）・フォルダ・保存先。

### 18.7 速度計測
- `perf-test.sh` が、`PerformanceMeasurementTests` を `TERRAPIN_PERF=1` で動かす。既定は 1 万と 10 万ファイル（`TERRAPIN_PERF_SIZES` で変える）。
- 結果は `perf-output/`（`perf.txt`、`perf.md`、`raw.log`）。CI では合否を決めず、失敗しても全体は落とさない。
- アプリと同じ `--no-optional-locks` 付きの読みと、外した読み、git の設定ごとの読み（untracked cache、fsmonitor）を比べる項目がある。使えない環境では `seconds=NA`。

### 18.8 CI と配布
- `ci.yml`: プルリクエストで、パッケージのテスト（`swift test`、`Scripts/check-localization.py`、`Scripts/check-network-use.py`、`Scripts/tests`、速度計測）、アプリのビルド・疎通確認・安定性の確認・Finder の確認（18.9）、画面操作のテスト（3 組。下の項）、画面一覧のジョブを `macos-26` で行う。`main` への push では下限に近い OS（`macos-15`、Xcode 16.4）でのテスト・ビルド・疎通確認だけを行う（失敗しても全体は赤にしない）。macOS 14 の実行機は提供が終わったので使えない（1.4）。
- 画面操作のテストの組分け: 1 台で順番に動かすと約 57 分かかる（実行 46547491937 で 207 本）。そこで、ジョブ `ui-tests` がテストクラスを 3 組に分け、3 台の実行機で並べて動かす。どの組も必須の確認で、1 組が失敗しても、ほかの組は最後まで動かす（`fail-fast: false`）。
  - 組の中身は `Scripts/ui-test-groups.txt` に書く（1 行に「組の名前 テストクラス」）。最後の組は「名前のないクラスの全部」で、ほかの組のクラスと画面一覧のクラスを `-skip-testing` で除いた残りを動かす。新しいテストクラスは何も書かなくても最後の組で動く。引数を作るのは `Scripts/ui-test-groups.py`。
  - 全部のテストクラスがちょうど 1 つの組か画面一覧のジョブで動くことは、`Scripts/tests/test_ui_test_groups.py` が確かめる（パッケージのテストのジョブで動く）。組分けに書いたクラスがソースに無いときは、組のジョブも失敗する。`Scripts/ui-test.sh` はテストが 1 本も動かなかったときも失敗にする。
  - 分け方はクラスごとの所要時間の実測から決めた。見直すときは成果物の `uitest.log` を `python3 -I Scripts/ui-test-groups.py timings` に渡す。所要時間の表と、合計がそろう分け方の案が出る。
  - ビルドは組ごとに行う（新しい実行機で約 2 分）。ビルドを 1 回にして成果物で配る方法は採らない。xctestrun が指すパスと、配ったあとの署名・実行の許可の扱いを、Mac の実行機で確かめきれていない。縮むのは、ビルドの約 2 分から成果物の出し入れの時間を引いた分だけで、ビルドのジョブを待つぶん、かえって遅くなる。
  - 「アプリのビルドと疎通確認」のジョブは、Finder の確認（18.9）に要る画面テストのビルドだけを行う（`Scripts/ui-test.sh --build-only`）。Finder の確認は画面操作のテストの全体を待たずに動く。
  - 成果物は組ごとに `ui-tests-1`・`ui-tests-2`・`ui-tests-3`（それぞれの `uitest.log`）。失敗したテストの名前は実行のページの要点（組ごと）にも出る。
- `pages.yml`: 紹介サイトのビルドと公開（9.1）。Linux の実行機。プルリクエストでは公開せず、ビルドが通るかだけを確かめる。
- `release.yml`: 署名・公証・dmg 化（共通基盤の `mac-notarize.yml`）のあと、できた dmg のアプリで疎通確認を行い、GitHub のリリースを作る。きっかけは 3 つ。`main` に `Config/Base.xcconfig` の変更が入ると、`MARKETING_VERSION` のバージョンを公開まで行う（リリースかタグが既にあれば何もしない）。手動実行では、dmg を作るだけ・下書き・公開を選べる。タグの push では下書きを作る。ハイフン入りのタグには試験用の印も付ける。判定は `Scripts/release-prepare.py`、リリースの作成は `Scripts/release-publish.py`、本文は `CHANGELOG.md` から作る（`Scripts/release-notes.py`）。バージョンを上げる道具は `Scripts/bump-version.py`。手順は `docs/RELEASING.md`。**未確認**: 自動のきっかけと、下書きにしない公開（Actions の上でまだ動かしていない）。手動で 1 回実行して、署名・公証・疎通確認が成功した（実行 46270259811、2026-11-29。Phase 2 の時点のアプリ）。**未確認**: 今のアプリでの再確認、タグでの実行。

### 18.9 Finder の上での確認（`Scripts/finder-ui-test.sh`）
疎通確認が用意した状態（確認用のリポジトリ、Finder 拡張の有効化、監視フォルダ）と、画面操作のテストのビルド（同じジョブの中で `Scripts/ui-test.sh --build-only` が作る）を使い、Finder の上の表示と操作を確かめる。ショートカットメニューの項目、メニューから Commit の画面が開くこと、ブランチを切り替えたあとのメニュー、ツールバーの項目を、`FinderIntegrationUITests` の 6 本が操作する。バッジは画面キャプチャの橙・青・緑の画素の数（`Scripts/badge-pixels.py`）で見て、コミット後に変わることも確かめる。
- テストの実行役はサンドボックスの中で動き、監視フォルダに書けない。ブランチの切り替えとコミットは、このスクリプトが合間に行う。
- 常駐と同じ bundle ID を持つアプリが、テストの対象のアプリの指定に入っていると、動いている常駐を見ない。そこで、画面テストのビルドの xctestrun から対象の指定を取り除いたものを使う（`prepare_xctestrun`）。
- PR #99 の実行 46376268423・46385996939・46395316112 の 3 回続けて PASS 20・FAIL 0 だったので、CI の手順から `continue-on-error` を外し、失敗を全体の失敗にした（Issue #24）。それ以前の PR #97 の実行（46361657167）は FAIL 8（6 本が始まらなかった。直前の変更が xctestrun の必須の項目まで取り除いたため）。

## 19. 決まっていないこと・持ち主の判断待ち
| 項目 | 状態 | 備考 |
|---|---|---|
| ライセンス | 決定（Apache-2.0） | `LICENSE`・`NOTICE`・`docs/THIRD_PARTY.md` |
| アプリアイコン | S2「甲板の履歴」に確定・組み込み済み | 見本 `docs/design/icon-final.png`、説明 `docs/design/icons/README.md`。Mac での見え方（特に macOS 26）は未確認 |
| 最初の公開バージョン | 決定（0.1.0） | `Config/Base.xcconfig` の `MARKETING_VERSION`。ビルド番号の付け方は従来どおり |
| 自動アップデートの方式 | 決定（自前の通知だけ） | 8.5。入れ替えはしない |
| ロゴ | 決定（L2「git log」） | 横組みと記号。`docs/design/logo/README.md`、`design-system/` |
| Homebrew での配布 | 決定（自前の tap `kajisho5/homebrew-tap`） | リポジトリはある。Cask の `version` と `sha256` は仮の値で、最初のリリース後に tap のワークフローが書き換える（9.1、`RELEASE_PLAN.md`） |
| 公開の時期 | 自動で公開する（2026-12-01 に持ち主が改めた。手動確認は公開のあとでもよい） | バージョンを上げる変更が `main` に入ると公開される。手順は `RELEASING.md`、決定の記録は `RELEASE_PLAN.md` の 0 章 |
| 「大きなリポジトリを速くする」切り替え | 実装済み（設定の「高速化」タブ） | 下記 |

「大きなリポジトリを速くする」切り替え:
- 内容: git の fsmonitor（git 自身のファイル監視の仕組み）を、**利用者が選んだリポジトリにだけ**有効にする。
- 現状: 設定の「高速化」タブ（8.4）に入っている。リポジトリごとの切り替えで、既定はオフ。`TerrapinCore/Config/FSMonitor.swift` と `FSMonitorTests`。
- 効果はコードのコメントで 10 万ファイルが 1.1 秒から 0.39 秒、1 万では速くならなかった。Mac の実行機での再計測は**未確認**（`VERIFICATION.md` の 10 万ファイルの遅さの内訳が、裏付けのない推測のため）。
- 注意: `--no-optional-locks` は索引への書き戻しを避ける（3 章）。fsmonitor や untracked cache は、git が索引に情報を書き戻して効くので、この指定との関係を確かめる必要がある（速度計測の `locked` / `nolock` の比較はそのため）。**推測**。

## 20. 取り込み済みのブランチの掃除と操作の控え

Issue #86。Clean Up Branches の窓（操作名 `branch-cleanup`）は、手元のブランチを取り込み先と比べて並べ、選んだものを消します。消すのは手元のブランチだけで、リモート側は変えません。窓を開いただけでは通信しません。この窓は、Finder のショートカットメニュー（Browse References... の下）、Browse All Refs の上の帯のボタン、メニューバーのリポジトリごとのメニュー、`terrapin branch-cleanup` から開けます。

### 20.1 判定

`TerrapinCore/Refs/BranchCleanup.swift` の `branchCleanupListing` が判定します。`git for-each-ref` で手元とリモートのブランチを 1 回読み、`for-each-ref --merged=<取り込み先>` で取り込み先から辿れるブランチを読みます。

- 取り込み先は、指定がなければ現在のブランチの上流、`origin/HEAD` の指す先、現在のブランチの順に選びます。
- 取り込み先から辿れるブランチは「取り込み済み」とし、初めからチェックを入れます。
- 上流の設定があるのに、その参照が手元にないブランチは「上流が消えた」とみなします。git の出力の `[gone]` は表示の言語で変わるので使いません。
- 上流が消えていて取り込み先から辿れないブランチは、候補に出しますがチェックは入れません。まとめて 1 個のコミットにして取り込まれた（squash）可能性があるだけで、取り込まれたとは確かめていないためです。選んで消すときは 2 段目の確認を出します。
- 現在のブランチ、別の作業ツリーで使用中のブランチ、取り込み先に選んだブランチ、取り込み先を上流にしているブランチ、取り込まれていないコミットのあるブランチは候補から外し、理由を出します。

### 20.2 削除と控え

`deleteBranches` は順番待ち（`queue.write`）の中で 1 個ずつ消します。1 個ごとに、先端が一覧を作ったときと同じかを確かめ、取り込み済みのものはいまも取り込み先から辿れるかも確かめます。違っていれば消さずに知らせます。git が失敗したらそこで止め、消した分と失敗の理由を出します。`git branch -d` は使いません。git が `-d` で確かめるのは上流に取り込み済みかどうかで、この窓の基準（取り込み先から辿れるか）と違うためです。

消す前に、先端のハッシュと上流の設定（`branch.<名前>.remote` と `.merge`）を控えます。控えは `OperationJournal`（`TerrapinCore/History/OperationJournal.swift`）が `~/Library/Application Support/Terrapin/undo/<リポジトリのパスのハッシュ>.json` に書きます。1 回の実行が 1 件で、リポジトリごとに新しい 20 件を残します。ブランチの削除のほかに控える操作は 21 章にあります。

控えたコミットは `refs/terrapin/undo/<控えの名前>/<番号>` に結びます。消したブランチのコミットがどのブランチからも辿れなくなっても、この参照があるあいだは `git gc` に消されません。この参照を消すのは、ブランチを元に戻したときと、件数の上限で控えを捨てるときです。

「元に戻す」（`restoreDeletedBranch`）は、同じ名前のブランチを同じコミットに作り直し、上流の設定を戻します。同じ名前のブランチがすでにあれば、作らずに知らせます。

### 20.3 控えの参照を一覧と Push に出さない

`refs/terrapin/` の下はブランチでもタグでもないので、`git branch`、`git push --all`、`git push --tags`、clone には出ません。統合テスト（`BranchCleanupTests`）で確かめています。Terrapin の中で参照を広く読む箇所と送る箇所は次のとおりです。

| 箇所 | 読み方・送り方 | 控えの参照の扱い |
|---|---|---|
| Log の「すべてのブランチ」、統計 | `git log --all`、`git shortlog --all` | `--all` の前に `--exclude=refs/terrapin/*` を付けて除く（`UndoRefs.revisionExcludeArguments`） |
| Revision Graph | `--branches`、`--tags`、`--remotes` | 読む範囲に入らない |
| Browse All Refs、Switch、Log のブランチの一覧 | `for-each-ref` に `refs/heads`、`refs/remotes`、`refs/tags` | 読む範囲に入らない |
| コミットを含む参照の一覧 | `for-each-ref --contains` に `refs/heads`、`refs/remotes`、`refs/tags` | 読む範囲に入らない |
| Push の「すべてのブランチを送る」「すべてのタグ」 | `--all`、`--tags` | 送らない |

`--exclude` は次の `--all` にだけ効きます。`--all` に使うときは `refs/` で始め、末尾の `/*` は自分で書きます（https://git-scm.com/docs/git-rev-list ）。

Log の行に出す参照の印（`--decorate=full`）には、git 2.43.0 では `refs/terrapin/` の参照は出ませんでした。Mac 付属の git では確かめていません。

### 20.4 mirror のリモートがあるとき

`remote.<名前>.mirror` が真のリモートへの Push は、`--mirror` を付けたときと同じ動きになり、`refs/` の下を全部送ります（https://git-scm.com/docs/git-config の `remote.<name>.mirror`）。控えの参照も送られます（git 2.43.0 で試しました）。そこで次のようにしています。

- mirror のリモートが 1 つでもあるリポジトリでは、消したブランチのコミットを `refs/terrapin/undo/` に結びません。控えの JSON には先端のハッシュと上流の設定を書くので、`git gc` がコミットを消す前なら元に戻せます。どのブランチからも辿れないコミットは、約 2 週間（`gc.pruneExpire`）のあとで消されることがあります。窓の下の帯、確認のダイアログ、消したあとの結果に、その旨を出します。
- mirror の設定は `git config --type=bool --get-regexp '^remote\..+\.mirror$'` で読みます（`UndoRefs.mirrorRemotes`）。一覧を作るときと、消す直前に読みます。
- 掃除のあとで mirror のリモートを足した場合は、控えの参照が残っています。Terrapin の Push（Push、Sync、Commit のあとの Push）は、mirror のリモートがあって控えの参照が残っていれば、git を呼ぶ前に止めて理由と参照を消すコマンドを出します（`UndoRefs.checkBeforePush`）。送り先がどのリモートになるかは git の設定で決まるので、mirror のリモートが 1 つでもあれば止めます。
- タグを 1 つ送る操作とリモート側のブランチやタグを消す操作は参照を名指しします。mirror のリモートに対しては git がこの送り方を断ります（統合テストで確かめています）。
- 利用者がターミナルで `git push --mirror` を実行した場合や、Terrapin を通さずに mirror のリモートへ Push した場合は防げません。控えの参照が残っていれば、そのリモートに送られます。

## 21. 直前の操作を取り消す

Issue #89。Undo Last Operation の窓（操作名 `undo-last`）は、Terrapin の画面で行った直前の操作 1 件を、行う前の状態に戻します。戻すものと戻さないものを窓に出し、利用者が「取り消す」を押したときだけ取り消します。取り消せるのは直前の 1 件だけで、取り消しの取り消し（やり直し）はありません。この窓は Finder のショートカットメニュー（Show Reflog の下）、メニューバーのリポジトリごとのメニュー、`terrapin undo-last` から開けます。画面の案と、設計から変えた点は `docs/design/new-screens/DESIGN.md` の 3 章にあります。

### 21.1 控えを取る

操作を呼ぶ所は順番待ち（`queue.write`）の中を `OperationRecorder.record(_:) { 操作 }` で包みます（`TerrapinCore/History/OperationRecorder.swift`）。包んでいるのは次の画面です。

| 操作 | 画面 | 操作の前に控えるもの |
|---|---|---|
| Commit・Amend | Commit | 参照の位置 |
| Reset（Soft） | Reset | 参照の位置 |
| Reset（Mixed・Keep） | Reset | 参照の位置と、索引のツリー（`git write-tree`） |
| Reset（Hard） | Reset | 参照の位置と、コミットしていない変更（`git stash create`） |
| Merge・Rebase | Merge、Rebase | 参照の位置 |
| ブランチの削除 | Browse All Refs、Clean Up Branches | 先端と上流の設定 |
| Stash の破棄 | Stash List | 破棄する Stash のコミットと説明 |
| Push、タグの Push、リモート側の削除 | Push、Sync、Create Tag、Browse All Refs | なし（取り消せない操作として書く） |

- 参照の位置は `git for-each-ref refs/heads refs/stash` で読みます。HEAD は同じ出力の `%(HEAD)` で分かるので、ふつうは操作の前後に git を 1 回ずつ動かすだけです。
- 控えは、操作が最後まで終わったときだけ書きます。失敗した操作、競合などで途中で止まった Merge・Rebase、何も動かさなかった Merge は控えません。
- 控えを取るのに失敗しても、操作は止めません。理由をログに残し、取り消せない控え（`problem`）を書きます。窓は「控えが無いので取り消せません」と出します。
- 途中の操作（競合の解決など）を終わらせるコミットや Reset も、取り消せない控えにします。前の位置に戻しても、途中の状態までは戻らないためです。
- Pull、Cherry-pick、Revert（コミット）、Switch は控えません。そのあとで先端が動いていれば、21.2 で確かめて取り消しを断ります。

### 21.2 取り消せるかを確かめる

`HistoryOperations.undoPlan`（`TerrapinCore/History/UndoPlan.swift`）が、いちばん新しい控えといまのリポジトリの状態から計画を作ります。読むだけで、何も変えません。次のどれかに当たると、理由（`UndoPlan.Blocker`）を付けて取り消せない計画にします。

- 控えが 1 件も無い。
- 直前の操作をもう取り消してある。
- 直前の操作が Push か、リモート側の削除である。
- 控えを取り切れなかった。
- いま、途中の操作（Merge・Rebase・Cherry-pick など）がある。
- HEAD が操作のあとと別のブランチにある。
- 控えた「操作のあと」の位置と、いまの位置が 1 つでも違う（Terrapin の外でコミットした、など）。
- 戻すのに要るコミットがリポジトリに無い。
- 消したブランチと同じ名前のブランチがある。動かすブランチが別の作業ツリーで使われている。

`undoLastOperation` は、順番待ちの中で計画を作り直します。窓に出した控えと同じ操作で、いまも取り消せるときだけ進めます。

### 21.3 戻し方

| 操作 | 戻し方 | 作業フォルダと索引 |
|---|---|---|
| Commit・Amend・Reset（Soft） | `git reset --soft <前>` | 変えない。コミットした変更は索引に残る |
| 最初のコミット | ブランチの参照を消す | 変えない。コミットの無い状態に戻る |
| Reset（Mixed） | `git reset --soft <前>` のあと `git read-tree <索引のツリー>` | 索引だけを操作の前に戻す |
| Reset（Keep） | `git reset --keep <前>` のあと `git read-tree <索引のツリー>` | 戻す先と違うファイルだけを書き換える |
| Reset（Hard） | `git reset --hard <前>` のあと `git stash apply --index <控え>` | 戻す先に合わせ、控えた変更を戻す |
| Merge・Rebase | `git reset --hard <前>` | 戻す先に合わせる |
| ブランチの削除 | `restoreDeletedBranch`（20.2） | 変えない |
| Stash の破棄 | `git stash store -m <説明> <コミット>` | 変えない。一覧の先頭に戻る |

- Rebase の `--update-refs` が動かしたほかのブランチは、`git update-ref --stdin` で戻します。現在のブランチがいまも同じ位置にあることも、同じ取り引きの中で確かめます。1 つでも位置が違えば、git が何も変えずに失敗します。
- 取り消しがいまの変更を上書きするときは、先に `git stash push` で退避します。Reset（Hard）・Merge・Rebase の取り消しで追跡しているファイルに変更があるときと、Reset（Keep）の取り消しで戻すファイルに変更があるときです。窓のチェックを外すと、取り消せません。
- 戻すファイルと同じ場所に未追跡のファイルがあるときだけ、退避に `--include-untracked` を付けます。`git reset --hard` がそのファイルを上書きするためです。
- 取り消したら、控えに日時（`undoneAt`）を書きます。同じ控えは 2 回取り消せません。

### 21.4 控えの参照

- 控えたコミットは `refs/terrapin/undo/<控えの名前>/` の下に結びます。名前は、Reset（Hard）の変更が `snapshot`、索引のツリーが `index`、破棄した Stash が `stash`、消したブランチが番号です。
- 次の操作を控えたときと、取り消したときに、その控えの参照を消します。ブランチの削除の控えの参照は、Clean Up Branches の窓の「元に戻す」が使うので、次の操作のあとも残します。
- mirror のリモートがあるリポジトリでは、参照に結びません（20.4）。git の掃除の前なら取り消せます。
- mirror のリモートがあって控えの参照が残っているときは、Undo の窓に「控えの参照を消す…」が出ます。押すと、確認のあとで `refs/terrapin/undo/` の下の参照を全部消します（`UndoRefs.removeAll`）。Push が止まったときの案内（20.4）にも、この窓から消せることを書いています。
