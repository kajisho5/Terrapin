# Terrapin 詳細技術設計書

更新日: 2026-11-29 ／ 旧仮称: TortoiseMac
受領した設計書に `DESIGN_REVIEW.md` の指摘を反映したもの。変更・補完した箇所には **【変更】【補完】** を付けた。

## 1. プロジェクト概要・スコープ

### 1.1 コンセプト
Windows の TortoiseGit に相当する、macOS ネイティブ・オープンソースの Finder 統合型 Git クライアント。
Finder 上のアイコンバッジ（状態表示）と右クリックメニューから、主要な Git 操作を軽量ダイアログで完結させる。

### 1.2 設計原則
- **完全ネイティブ**（Swift / SwiftUI / AppKit）: Web 技術は使わず、起動速度と低メモリ消費を最優先する。
- **ローカルファースト・外部依存ゼロ**: クラウド連携・テレメトリ・外部 API キーは持たない。
- **本家 Git CLI 完全準拠**: `libgit2` は採用せず、システムの `git` を非同期実行する。SSH 鍵、Credential Helper、Git LFS、Git フックの挙動を本家と一致させる。
- **AI 実装耐性**: プロジェクト構成は XcodeGen（`project.yml`）で宣言的に管理し、コアロジックはローカル Swift Package として `swift test` 可能にする。

### 1.3 スコープ外（MVP では作らない）
- 3-way ビジュアルマージエディタ（競合時は外部エディタ / `git mergetool` に委譲）
- SVN 対応
- App Store 配布（Developer ID 署名 + 公証 + Homebrew Cask / DMG 配布を前提）

### 1.4 技術選定【補完】
| 候補 | 軽さ | 配布サイズ | 作りやすさ | 対応 OS | 将来性 | AI での書きやすさ |
|---|---|---|---|---|---|---|
| **Swift + SwiftUI / AppKit（採用）** | ◎ | ◎ | ○ | macOS のみ | ◎ | ○ |
| Tauri（Rust）+ Web 画面 | ○ | ○ | ○ | Win / Mac | ○ | ◎ |
| Electron | △ | △ | ◎ | Win / Mac | ○ | ◎ |

採用理由: Finder Sync 拡張は Swift / Objective-C でしか書けず、拡張と本体で通信の型定義を共有できるため。

| 対象 | バージョン | 根拠 |
|---|---|---|
| XcodeGen | 2.46.0 | https://formulae.brew.sh/formula/xcodegen |
| CI ランナー | `macos-26`（既定 Xcode 26.6） | https://github.com/actions/runner-images |
| Swift | 上記 Xcode 同梱のもの（**未確認**: 着手時に CI ログで番号を確認して追記） | — |
| 対応 OS 下限 | macOS 14.0 | — |

## 2. システムアーキテクチャ

### 2.1 2 プロセス分離モデル（必須）
Finder Sync 拡張は App Sandbox 必須で、拡張内で `git` を実行できない。責務を 2 プロセスに分ける。
（「メモリ上限 30MB 前後」は公式の数値を確認できていない。軽く保つ方針は維持する。）

**1. Host App（`Terrapin.app` / 非サンドボックス / メニューバー常駐）**
- `LSUIElement = true`（Dock に出さない）。
- Git 実行エンジン、状態キャッシュ、FSEvents 監視、SwiftUI ダイアログを担当。
- **【変更】** Mach Service の公開は `SMAppService.agent(plistName:)` で行う。
  - アプリ内 `Contents/Library/LaunchAgents/` に登録用 plist を同梱し、`MachServices` に「App Group 名 + `.xpc`」を書く。
  - 拡張が接続した時点で launchd が Host を自動起動する。ログイン時起動もこの登録で兼ねる（`SMAppService.mainApp` は使わない）。
  - ユーザーが Finder からアプリを直接開いた場合は別プロセスになるため、**直接起動された側は agent に「設定画面を開け」と XPC で伝えて終了する**。
  - 根拠: https://developer.apple.com/forums/thread/703702 ／ https://developer.apple.com/documentation/servicemanagement/smappservice

**2. Finder Sync Extension（`TerrapinFinderSync.appex` / App Sandbox 有効）**
- 超軽量な UI プロキシ。Git 処理・ファイル I/O・SwiftUI はリンクしない。
- 責務は「インメモリキャッシュからのバッジ描画」「右クリックメニュー構築」「Host への XPC 問い合わせ・アクション通知」のみ。

### 2.2 モジュール構成
- `TerrapinCore`（Swift Package）: Git CLI ランナー、`--porcelain=v2` パーサー、パス正規化、Roll-up 計算。GUI・Finder 非依存。
- `TerrapinIPC`（Swift Package）: XPC プロトコル定義、転送モデル、`BadgeState` 列挙型。
- `Terrapin`（App Target）: 常駐制御、XPC サーバー、FSEvents 監視、SwiftUI ダイアログ群。
- `TerrapinFinderSync`（Extension Target）: `FIFinderSync` サブクラス、XPC クライアント、軽量バッジキャッシュ。

## 3. macOS 特有の制約と必須回避策（Must-Follow Rules）

1. **FSEvents 無限ループ防止**: バックグラウンドの状態取得は必ず `git --no-optional-locks status ...` を使う。
2. **日本語ファイル名の正規化（NFD/NFC）**: Git 実行時は `-c core.quotepath=false -c core.precomposeunicode=true` を付け、Swift 側はキャッシュのキーにするパスを `URL.standardizedFileURL.resolvingSymlinksInPath().path.precomposedStringWithCanonicalMapping` で NFC に統一する。
3. **同期 XPC の禁止**: `requestBadgeIdentifier(for:)` では拡張内の辞書を即時参照して返す。キャッシュミスは 50ms デバウンスでまとめて XPC 問い合わせし、返答時に `setBadgeIdentifier(_:for:)` で更新する。
4. **監視対象の明示的限定**: ユーザーが設定画面で追加したフォルダのみを `directoryURLs` に設定する。**【変更】** 追加時に「既存の監視フォルダと入れ子になっていないか」を検査して警告する（重複すると片方が動かない。根拠: https://developer.apple.com/forums/thread/806607 ）。
5. **Host 未起動時の起動**: **【変更】** 主経路は launchd による自動起動（2.1）。XPC 接続がエラーになった場合の保険として URL スキーム `terrapin://action?...` を残す。
6. **App Group と Mach Service の命名**: 必ず Team ID を前に付ける（ビルド設定 `TERRAPIN_TEAM_PREFIX`。仮署名のビルドでは空）。Mach Service 名は「App Group 名 + `.xpc`」。

## 4. データモデル・ステータス伝播（Roll-up）

### 4.1 バッジ状態と優先順位
数値が小さい状態を親フォルダに伝える。

| 優先度 | BadgeID | 意味 | 色・記号 | 親フォルダへの伝播 |
|---|---|---|---|---|
| 1 | `conflict` | マージ競合 | 赤 `!` | 常に伝播 |
| 2 | `modified` | 変更・削除・リネーム | オレンジ 鉛筆 | 常に伝播 |
| 3 | `added` | 新規追加（ステージ済み） | 青 `+` | 常に伝播 |
| 4 | `untracked` | 未追跡 | 灰 `?` | 設定で ON/OFF（既定 ON） |
| 5 | `clean` | 変更なし | 緑 チェック | 上位状態がない場合のみ |
| 6 | `ignored` | `.gitignore` 対象 | 濃灰 `−`（設定で非表示可） | 伝播しない |
| 7 | `none` | Git 管理外 | バッジなし | 伝播しない |

### 4.2 Roll-up 計算
1. リポジトリルート単位で次を 1 回実行する。
   `git --no-optional-locks -c core.quotepath=false -c core.precomposeunicode=true status --porcelain=v2 -z -unormal --ignored=matching`
   - **【変更】** `-uall` → `-unormal`。未追跡フォルダは 1 行で返るので、その配下のパスは「未追跡」を引き継ぐ。未追跡ファイルが大量にあるときの遅さを避けるため。
2. NUL 区切り出力をパースし、変更・未追跡・競合・無視のマップを作る。
3. 追跡中の全ファイルは `git ls-files -z` から取得し（初回と `.git/index` 更新時のみ）、マップに無いものと親フォルダを `clean` とする。
4. 変更のある各パスからルートまで親をたどり、`min(現在, 子)` で更新する。ルート自体にも付ける。

### 4.3 主なデータ構造【補完】
```swift
enum BadgeState: String, Codable, Comparable { case conflict, modified, added, untracked, clean, ignored, none }
struct FileStatus { let path: String; let index: Character; let worktree: Character; let renamedFrom: String? }
struct RepoSnapshot { let root: String; let branch: String?; let badges: [String: BadgeState]; let generatedAt: Date }
struct MenuContext: Codable { let isInsideRepo: Bool; let branch: String?; let hasChanges: Bool; let hasUntrackedSelection: Bool }
struct GitError: Error { let command: [String]; let exitCode: Int32; let stderr: String; let kind: Kind }  // 認証失敗・競合・フック拒否 など
```

## 5. XPC プロトコル（`TerrapinIPC`）

### 5.1 Extension → Host（`HostServiceProtocol`）
- `beginObserving(directoryPath:)` / `endObserving(directoryPath:)`: 参照カウントで FSEvents 監視を開始・停止。
- `requestStatuses(paths:reply:)`: `[パス: BadgeID]` を非同期で返す。
- `queryContextMenuContext(targetPath:selectedPaths:reply:)`: キャッシュ参照のみで返す（JSON の `Data` で `MenuContext` を渡す）。
- `executeAction(action:targetPath:selectedPaths:)`: 対応するダイアログを開く。
- **【変更】** `requestWatchedFolders(reply:)`: 監視フォルダ一覧を返す。共有 `UserDefaults` は使わない（非サンドボックスの Host とサンドボックスの拡張で保存先が一致するか未確認のため）。

### 5.2 Host → Extension
- 状態更新時は `DistributedNotificationCenter` で「リポジトリルートのパス」だけを載せて通知し、拡張側が再取得する。
- 監視フォルダ変更時も同じ仕組みで通知し、拡張が `requestWatchedFolders` を呼び直す。

## 6. Git 実行エンジン（`TerrapinCore`）

### 6.1 環境変数とバイナリ解決
- 検索順: ユーザー設定 → `/opt/homebrew/bin/git` → `/usr/local/bin/git` → `/usr/bin/git`
- `/usr/bin/git` を使う前に `xcode-select -p` の終了コードを確認する。
- ログインシェル相当の `PATH` と `SSH_AUTH_SOCK` を引き継ぐ（起動時に 1 回だけ取得）。
- 非対話コマンドは `GIT_TERMINAL_PROMPT=0` を設定する。

### 6.2 同時実行制御
- リポジトリルートごとに `actor` を割り当て、書き込み系（commit / pull / push / checkout）を直列化する。
- 読み取り系は書き込み中でなければ並列可。書き込み完了後に状態を再計算する。

### 6.3 FSEvents 監視
- 対象は「現在 Finder で開かれているリポジトリ」のみ。
- 受信後 300ms デバウンスして再計算する。
- `.git/objects/`、`.git/logs/`、`*.lock` は無視。作業ツリーと `.git/HEAD`、`.git/index`、`.git/refs/` のみをきっかけにする。

## 7. Finder Sync Extension

### 7.1 右クリックメニュー
- **リポジトリ外**: `Git Clone...` ／ `Git Create repository here (init)`
- **リポジトリ内・トップ**: `Git Commit -> "<branch>"...` ／ `Git Sync (Pull / Push)...` ／ `Diff`（変更ファイル選択時のみ）
- **サブメニュー `Terrapin ▸`**: `Pull...` `Push...` `Fetch...` ／ `Show Log` ／ `Revert...`（変更あり時）／ `Switch / Checkout...` ／ `Create Branch...` ／ `Stash Save / Pop...` ／ `Add` `Add to .gitignore`（未追跡選択時）／ `Settings...`

### 7.2 バッジ画像
- `init()` で 6 種を登録する。
- **【確定】** 形は六角形（甲羅）、白フチ 1.5px、16x16 の @1x / @2x を Asset Catalog に置く。見本: `docs/design/final.png`

## 8. UI / UX

### 8.1 デザイン方針
- **【確定】** A 案の配置（左に一覧・右に差分・下にメッセージ）＋ 六角形バッジ。見本: `docs/design/final.png`
- ダークテーマ基準。色は macOS のセマンティックカラーを使い、ライトも破綻させない。
- キーボード: `Esc` 閉じる ／ `⌘↩` 主要アクション ／ `⇧⌘↩` Commit & Push ／ `Space` チェック切替
- アクション実行時は対象ダイアログを最前面に出し、リポジトリ単位でウィンドウを管理する。

### 8.2 MVP ダイアログ
1. **Commit**: 上部（ブランチ、選択数、Amend、メッセージ履歴）／左（変更ファイル一覧・絞り込み）／右（Diff）／下（メッセージ、Commit、Commit & Push）
2. **Diff ビューア**: Unified / Side by Side 切替、行番号、追加・削除の背景色、文字単位の強調
3. **Log**: 上（ブランチ絞り込み、検索）／中（履歴テーブル）／下（変更ファイル + Diff）
4. **Operation Progress**: 操作ごとのオプションと、実行中の標準出力・標準エラーのリアルタイム表示
5. **Settings & Onboarding**:
   - 拡張の有効状態を `FIFinderSyncController.isExtensionEnabled` で確認し、無効なら **【変更】** `FIFinderSyncController.showExtensionManagementInterface()` で設定画面を開く（設定の場所は OS バージョンで変わるため文言を固定しない）。
   - **【変更】** 「会社管理の Mac では、有効と表示されていても動かないことがあります」の注記を入れる。
   - 監視フォルダ管理（入れ子検査つき）、Git バイナリパス、未追跡の伝播 ON/OFF。

### 8.3 部品分割と状態管理【補完】
| 部品 | 役割 |
|---|---|
| `FileListView` / `FileRow` | チェック、バッジ、パス、増減行数 |
| `DiffView`（`UnifiedDiffView` / `SideBySideDiffView`） | 差分表示。Commit・Log・単体で共用 |
| `CommitMessageEditor` | メッセージ入力と履歴 |
| `OperationLogView` | 実行ログ表示 |
| `BadgeIcon` | 六角バッジ（画面内表示用） |

- 画面ごとに `@Observable` のモデル（`CommitModel`、`LogModel`、`OperationModel`、`SettingsModel`）を 1 つ持つ。
- Git 実行は `TerrapinCore` の `actor` 経由のみ。モデルは `@MainActor`。
- 設定の保存は Host 側の標準 `UserDefaults`。

## 9. リポジトリ構成【補完】
```
Terrapin/
├─ project.yml
├─ Config/            Base.xcconfig / Local.xcconfig.example
├─ App/
│  ├─ Sources/        AppDelegate, XPCServer, FSEventsMonitor, Windows/, Views/, Models/
│  └─ Resources/      Info.plist, Terrapin.entitlements, LaunchAgent.plist.template, Assets.xcassets
├─ FinderSyncExtension/
│  ├─ Sources/        FinderSync.swift, HostConnection.swift, BadgeCache.swift
│  └─ Resources/      Info.plist, TerrapinFinderSync.entitlements, Assets.xcassets
├─ Packages/
│  ├─ TerrapinCore/   Sources/ Tests/
│  └─ TerrapinIPC/    Sources/ Tests/
├─ Scripts/           generate.sh, build.sh, notarize.sh
├─ .github/workflows/ ci.yml
└─ docs/
```
`.xcodeproj` はコミットしない（`xcodegen generate` で毎回作る）。

## 10. 実装フェーズと完了条件
- **Phase 0**: 骨格と Finder Sync の疎通確認。詳細は `PHASE0_SPEC.md`。
- **Phase 1**: `TerrapinCore` と単体テスト。日本語ファイル名・空白入りパス・入れ子・競合・`.gitignore` を網羅した `swift test` が通る。
- **Phase 2**: リアルタイムバッジ。編集・保存から 1 秒以内にバッジが変わる。CPU 高騰が起きない。
- **Phase 3**: Commit、Diff、Log、Pull / Push / Fetch、Revert、Switch、Clone / Init、Settings が動き、操作後すぐバッジに反映される。
- **Phase 4**: メモリリーク・再接続の検証、Developer ID 署名・公証スクリプト、README。

## 11. 実装ガードレール
- `.xcodeproj` を手で編集しない。
- `FinderSyncExtension/` 配下から `Process` や `SwiftUI` を使わない。
- `TerrapinCore` は、実際に `git init` した一時リポジトリでの統合テストと、固定文字列のユニットテストの両方を書く。
- Git の `stderr` は必ず構造化エラーとしてログビューに出す。
- 仕様の曖昧さや SDK の変更を見つけたら、推測で回避せず設計書との差分を報告する。

## 12. 未確認事項
Phase 0 で解消したもの（詳細は `PHASE0_SPEC.md` 7章）:
- `SMAppService.agent` の Mach Service に Finder 拡張から接続できる → **確認済み**
- GitHub Actions のランナーで Finder 拡張を有効化し、画面キャプチャを取れる → **確認済み**
- 仮署名でも App Group 経由の通信が成立する → **確認済み**（Team ID なしの名前で動作）

Phase 2 で確認したもの（`macos-26` ランナー、仮署名ビルド）:
- 状態ごとのバッジ（追加・変更・未追跡・無視・変更なし）が Finder に出る（`docs/design/phase2-ci-badges.png`）
- 保存から状態の読み直し完了まで 529 ミリ秒（目標 1 秒以内）
- 何も変えない 15 秒間、読み直しは 0 回（空回りなし）

残っているもの:
1. Developer ID 署名・公証をした状態での動作。仕組みは用意済み（`.github/workflows/release.yml`、`kajisho5/runway` の `mac-notarize.yml` を利用）。runway から Secrets が配られたあとに実行して確かめる。
2. 右クリックメニューの表示と押下、設定画面の操作（画面操作の自動化が必要）。
3. アプリを移動・更新したときの常駐サービスの再登録（Phase 4）。

## 13. 実測と確認の状況
確認は GitHub Actions の `macos-26` で行った（2026-11-29、3 CPU）。何をどこまで確かめたかは `VERIFICATION.md` にある。
- 実測（状態の読み取り 1 回、3 回の中央値）: 1 万ファイルは初回 0.32 秒・2 回目以降 0.09 秒・100 変更＋50 未追跡の後 0.15 秒、最大メモリ 33.6MB。10 万ファイルは初回 1.72 秒・2 回目以降 1.33 秒・変更後 0.91 秒、最大メモリ 142.0MB。参考として Linux（4 CPU）の 10 万ファイル・2 回目以降は 0.13 秒。
- 10 万ファイルでの macOS の遅さは改善の作業中。内訳（`git status` そのものが大半）は**推測**で、裏付けていない。
- 高速化の仕組み: 追跡ファイルの一覧（`git ls-files -z`）と、それを「変更なし」で埋めた「土台」（`RollUp.CleanBase`）を、`.git/index` の更新日時・大きさ・ファイル番号が変わるまで使い回す（`TrackedFileCache`）。
- 毎回の読み取りで作るのは「差分」（`git status` に出た項目と、親フォルダへの伝播ぶん）だけ（`RollUp.overlay`）。
- `RepoSnapshot` は土台と差分を別々に持ち、1 件ずつ引くときは両方を見る。全件の辞書（`badges`）は呼ばれたときだけ作る。
- 保存からバッジ更新までは 529 ms（疎通確認での 1 回の実測）。
- 自動で確かめられていないこと（右クリックメニューの押下、認証つきの通信など）は `VERIFICATION.md` の (c)、人が Mac で確かめる手順は `MANUAL_CHECK.md`。
