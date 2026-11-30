# Terrapin Phase 0 詳細仕様書

この文書は Phase 0 の時点の記録です。現在の実装は `DESIGN.md` を見てください。

この文書の「右クリック」「右クリックメニュー」は、以降の文書ではショートカットメニュー（Control キーを押しながらクリックして開くメニュー）と呼ぶ。

更新日: 2026-11-29
`DESIGN.md` の Phase 0（骨格と Finder Sync の疎通確認）の仕様。**【変更】【補完】** は受領時からの差分。

## 1. 識別子・命名規則（全ファイルで統一）

| 項目 | 値 | 備考 |
|---|---|---|
| Development Team ID | `$(DEVELOPMENT_TEAM)` | `Config/Local.xcconfig` で注入。直書き禁止 |
| Team Prefix | `$(TERRAPIN_TEAM_PREFIX)` | **【変更】** 自前のビルド設定。仮署名では空、配布用ビルドでは `<TEAM_ID>.` を渡す。Xcode の `TeamIdentifierPrefix` は署名方法によって空になりうるため使わない |
| Host App Bundle ID | `com.seventh-well.terrapin` | **【変更・提案】** 旧 `com.tortoisemac.app` |
| Extension Bundle ID | `com.seventh-well.terrapin.findersync` | Host の Bundle ID を先頭に含める |
| App Group ID | `$(TERRAPIN_TEAM_PREFIX)com.seventh-well.terrapin.shared` | `group.` ではなく Team Prefix |
| XPC Mach Service 名 | `$(TERRAPIN_TEAM_PREFIX)com.seventh-well.terrapin.shared.xpc` | App Group ID + `.xpc` |
| LaunchAgent ラベル | `com.seventh-well.terrapin.agent` | **【変更】** 新規 |
| URL スキーム | `terrapin` | 保険の起動経路 |
| 対応 OS 下限 | macOS 14.0 | |

## 2. XcodeGen（`project.yml`）

### 2.1 パッケージ・ターゲット
- ローカル Swift Package: `TerrapinCore`（`Packages/TerrapinCore`）、`TerrapinIPC`（`Packages/TerrapinIPC`）
- **Target 1 `Terrapin`**（`application` / macOS）
  - 依存: `TerrapinCore`、`TerrapinIPC`、`TerrapinFinderSync`（埋め込み・署名あり・PlugIns へコピー）
  - 設定: `CODE_SIGN_ENTITLEMENTS: App/Resources/Terrapin.entitlements`、`INFOPLIST_FILE: App/Resources/Info.plist`、`ENABLE_HARDENED_RUNTIME: YES`
  - **【変更】** ビルド後スクリプトで `LaunchAgent.plist.template` の Team ID を置換し、`Contents/Library/LaunchAgents/com.seventh-well.terrapin.agent.plist` に書き出す。
- **Target 2 `TerrapinFinderSync`**（`app-extension` / macOS）
  - 依存: `TerrapinIPC`、`FinderSync.framework`（`TerrapinCore` はリンクしない）
  - 設定: 専用の entitlements と Info.plist、`ENABLE_HARDENED_RUNTIME: YES`、`SKIP_INSTALL: YES`

### 2.2 共有設定
- `Config/Local.xcconfig`（`.gitignore` 対象）に `DEVELOPMENT_TEAM` を書く。リポジトリには `.example` を置く。
- CI では GitHub の Secrets から同じ値を注入する。

## 3. Entitlements【補完】

### 3.1 Host App（非サンドボックス）
```xml
<key>com.apple.security.application-groups</key>
<array><string>$(TERRAPIN_TEAM_PREFIX)com.seventh-well.terrapin.shared</string></array>
```
`com.apple.security.app-sandbox` は書かない。

### 3.2 Finder Sync Extension（サンドボックス必須）
```xml
<key>com.apple.security.app-sandbox</key><true/>
<key>com.apple.security.application-groups</key>
<array><string>$(TERRAPIN_TEAM_PREFIX)com.seventh-well.terrapin.shared</string></array>
```
一時的な例外（temporary-exception）は付けない。

## 4. Info.plist

### 4.1 Host App
- `LSUIElement`: `true`
- `CFBundleURLTypes`: スキーム `terrapin`
- `AppGroupIdentifier` / `XPCMachServiceName`: 1章の値（コードから実行時に読む）

### 4.2 Finder Sync Extension【補完】
```xml
<key>NSExtension</key>
<dict>
  <key>NSExtensionPointIdentifier</key><string>com.apple.FinderSync</string>
  <key>NSExtensionPrincipalClass</key><string>$(PRODUCT_MODULE_NAME).FinderSync</string>
  <key>NSExtensionAttributes</key><dict/>
</dict>
<key>XPCMachServiceName</key><string>$(TERRAPIN_TEAM_PREFIX)com.seventh-well.terrapin.shared.xpc</string>
```

### 4.3 LaunchAgent plist【変更・新規】
```xml
<key>Label</key><string>com.seventh-well.terrapin.agent</string>
<key>BundleProgram</key><string>Contents/MacOS/Terrapin</string>
<key>ProgramArguments</key><array><string>Contents/MacOS/Terrapin</string><string>--agent</string></array>
<key>MachServices</key><dict><key>__TEAM_ID__.com.seventh-well.terrapin.shared.xpc</key><true/></dict>
<key>RunAtLoad</key><true/>
<key>LimitLoadToSessionType</key><string>Aqua</string>
```
- `BundleProgram` は `.app` ではなく中の実行ファイルを指す（根拠: https://developer.apple.com/forums/thread/750528 ）。
- `ProgramArguments` と `BundleProgram` の併用可否は**未確認**。動かなければ引数なしにし、「launchd から起動されたか」を別の方法で判定する。

## 5. XPC 疎通仕様

### 5.1 プロトコル（`TerrapinIPC`）
- `@objc public protocol` で定義し、引数は `String` / `[String]` / `[String: String]` / `Data` のみ。
- Phase 0 の最小定義:
  - `ping(reply:)` … `"pong"` を返す
  - `requestDummyBadge(for:reply:)` … ダミーのバッジ ID を返す
  - `triggerAction(name:targetPath:selectedPaths:)` … メニュー押下の通知
  - **【変更】** `requestWatchedFolders(reply:)` … 監視フォルダ一覧を返す
  - **【変更】** `showSettings()` … 直接起動されたプロセスから agent へ設定画面表示を依頼

### 5.2 Host 側
- **【変更】** 初回起動時に `SMAppService.agent(plistName:).register()` を呼ぶ。状態が `.requiresApproval` のときは設定画面への案内を出す。
- `--agent` で起動された場合のみ `NSXPCListener(machServiceName:)` を作って `resume()` する。
- 直接起動された場合は agent に `showSettings()` を送って終了する。
- 切断時はログ出力のみ。Listener は維持する。

### 5.3 Extension 側
- `NSXPCConnection(machServiceName:options: [])` で接続。切断時は `nil` にして次回呼び出しで再接続する。
- メニュー押下時にプロキシがエラーを返したら `terrapin://action?...` を開く（保険）。

### 5.4 監視フォルダの同期【変更】
- 一覧は Host の標準 `UserDefaults` に保存する。
- 拡張は起動時と、Host からの `DistributedNotificationCenter` 通知を受けたときに `requestWatchedFolders` を呼び、`directoryURLs` を更新する。

## 6. デバッグ・動作確認手順【補完】
```sh
# 拡張が登録されているか
pluginkit -m -i com.seventh-well.terrapin.findersync
# 拡張を有効化
pluginkit -e use -i com.seventh-well.terrapin.findersync
# agent が登録されているか
launchctl print gui/$(id -u)/com.seventh-well.terrapin.agent
# ログを見る
log stream --predicate 'subsystem == "com.seventh-well.terrapin"'
# Finder を再起動
killall Finder
```
CI では上記を自動実行し、`log show` の結果に疎通ログ（`ping -> pong`、メニュー押下のパス）が出ることを合格判定にする。画面キャプチャは取れた場合に成果物として保存する。

## 7. Phase 0 完了条件と結果

確認方法: GitHub Actions の `macos-26` ランナーで `Scripts/smoke-test.sh` を実行（仮署名のビルド）。

- [x] `Scripts/generate.sh` がエラーなく終わる。
- [x] 2 ターゲットがビルド・署名（仮署名）できる。
- [x] `swift test`（`TerrapinCore` / `TerrapinIPC`）が通る。
- [x] `pluginkit` で拡張の登録と有効化を確認できる。
- [x] `SMAppService` で常駐サービスを登録でき、`launchctl print` で確認できる。
- [x] 拡張（サンドボックス内）→ Host の `ping` が `pong` を返したログが出る。
- [x] Host を止めた状態から接続すると、Host が自動起動する（プロセス番号が変わることで判定）。
- [x] 監視フォルダが拡張の `directoryURLs` に反映されたログが出る。
- [x] URL スキーム（保険の経路）で渡した操作が Host に届く。
- [x] 画面キャプチャで、Dock 非表示・メニューバーアイコン・バッジ表示を確認（`docs/design/phase0-ci-finder.png`）。
- [ ] 右クリックで `Terrapin PoC Action` が表示され、押すと Host にログが出る。**未確認**（画面操作の自動化には OS の許可が必要なため、ランナーでは試していない）。
- [ ] 設定画面からのフォルダ追加。**未確認**（同上。保存先への書き込みと拡張への反映はコマンド経由で確認済み）。

### 分かったこと
- `SMAppService.agent` で公開した Mach Service に、サンドボックス内の Finder 拡張から App Group 名だけで接続できた（例外の権限は不要）。
- 仮署名（Team ID なし）でも Phase 0 の範囲は動く。Developer ID 署名での確認は Phase 4 で行う。
- launchd から起動したプロセスは引数が相対パス（`Contents/MacOS/Terrapin`）になる。プロセスの有無は `launchctl print` で調べる。
- ビルドしただけで拡張が OS に自動登録される。インストール済みのものと二重にならないよう、確認前にビルド側の登録を外す。
