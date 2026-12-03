# 何をどこまで確かめたか

更新日: 2026-12-01

持ち主は Mac を持っていません。確認は GitHub Actions の Mac の実行機だけで行っています。
凡例: **事実** = 実行結果で確認 ／ **推測** = 根拠はあるが断定できない ／ **未確認** = まだ確かめていない

## この文書が指す範囲
- **Mac で確かめた**と書くものは `main` に入っている PR #99 までの内容です。PR #99 には、英語化（Issue #27）、合わせる前の競合の知らせ、コマンドラインの `terrapin`、競合の印の確認、自動の読み取りでリポジトリの設定のプログラムを動かさない守り（`RepositoryConfigGuard`）が入っています。
- Linux で確かめたことは、(a) の最後に分けて書きます。

## (a) 自動で確かめていること

### Mac で最後に全部通った実行
`main` に入った PR #99 の最後の実行（実行番号 46395316112、2026-11-30、head e44980c）です。全部のチェックが成功でした。下の数は、ジョブの記録と成果物（`smoke-output`・`gallery`・`perf-output`）を読み直して確かめました。

| 項目 | 結果 |
|---|---|
| 環境 | macOS 26.7.2 / Xcode 26.6 / Swift 6.3.3 |
| TerrapinCore のテスト | 1092 本実行、飛ばし 2（git svn が無いため、計測は別の実行のため）、失敗 0 |
| TerrapinIPC のテスト | 73 本実行、失敗 0 |
| 画面操作のテスト | 164 本実行、成功 156、飛ばし 8、失敗 0、約 44 分（2660 秒） |
| 疎通確認（`Scripts/smoke-test.sh`） | PASS 91・FAIL 0 |
| 安定性の確認（`Scripts/stability-test.sh`） | PASS 41・FAIL 0 |
| Finder の自動確認（`Scripts/finder-ui-test.sh`） | PASS 20・FAIL 0 |
| 全画面の記録（画面一覧のジョブ） | 29 本、130 枚、失敗 0 |

- 画面操作のテストの飛ばし 8 の内訳: 認証の 2 本（実行役が 127.0.0.1 で待ち受けられないため）、Finder の 6 本（別のスクリプト `Scripts/finder-ui-test.sh` から動かす設計のため。そちらでは 6 本とも動いて通った）。
- この実行で動いて通った新しい画面テスト: 合わせる前の競合の知らせ（`testMergeShowsLikelyConflictFiles`・`testMergeShowsNoLikelyConflict`）、競合の印が残るときの確認（`testMarkResolvedWithMarkersAsksFirst`）、リポジトリの設定のプログラムの表示と信頼（`testRepositoryProgramSettingIsShownAndCanBeTrusted`）、英語の画面（`EnglishUITests` の 3 本）、新しいバージョンの確認（`UpdateCheckUITests` の 4 本）、同期フォルダの注意（`testSettingsWatchedFolderInsideSyncFolderShowsNote`）、Git LFS の Lock（`LFSLockUITests`）。
- この実行で動いて通ったパッケージのテスト: `MergePreviewIntegrationTests` 15 本（同じファイルの解析・文言のテスト 8 本も）、`RepositoryConfigGuardIntegrationTests` 8 本・`RepositoryConfigGuardLogicTests` 6 本、`GitRunnerStreamingTests` 11 本、コマンドラインの `CommandLineInterfaceTests` 31 本・`CLIStatusReportTests` 10 本。
- Mac の git: 実行機の PATH の先頭は Homebrew の git 2.56.1（画面の設定の「Git」でも「使用中」）、Mac 付属の git は 2.50.1。どちらも、競合の知らせが全部動く 2.40 以降です。パッケージのテストがどちらの git を使ったかは記録に出ていません（**未確認**）。
- 安定性の確認: 常駐のメモリは約 74MB、拡張は約 35MB で、操作を続けても増えませんでした。
- 全画面の記録に、macOS の「ローカルネットワーク」の許可の窓は写っていません。

### macOS 15（Xcode 16.4）
- `main` への push のときだけ動くジョブです（PR では動きません）。内容はパッケージのテスト、ビルド、疎通確認です。画面操作のテストは行いません。
- 最後に通った実行: 46367880618（PR #97 を `main` に入れた push、2026-11-30）。全部の手順が成功でした（GitHub の API で確かめた）。
- OS と Xcode と git のバージョン（macOS 15.8.2 / Xcode 16.4 / 付属の git 2.39.5）は、2026-11-29 の記録のままです。今回の更新では実行のログを読み直していません。
- このジョブは失敗しても全体を失敗にしない設定です（`continue-on-error`）。

### macOS 14
**未確認**です。GitHub の実行機の提供が 2026-11-02 に終わったため試せません。
根拠: https://github.blog/changelog/2026-10-01-github-actions-macos-14-runner-image-retirement
アプリの対応下限は macOS 14 のままです。macOS 14 で動くかは分かっていません。

### 疎通確認（`Scripts/smoke-test.sh`）
PR #99 の実行（46395316112、macOS 26）で PASS 91・FAIL 0 でした。見ている項目:
- アプリの中に、常駐サービスの登録ファイルと Finder 拡張が入っている。
- 常駐サービスを登録でき、起動していて、`ping` に `pong` が返る。
- 常駐サービスを止めても、接続すると自動で起動し直す。
- 動いている常駐サービスが、このアプリと同じ場所・同じバージョンだと分かる。
- パスワード入力の補助ファイルが本人だけ実行できる権限で置かれる。
- Finder 拡張が登録され、有効になり、Finder に起動される。
- 拡張が本体から状態を受け取り、バッジを付ける。ショートカットメニュー用の状況とツールバー用の情報も受け取る。
- 監視フォルダが拡張に伝わる。
- ファイルを保存すると、1 秒以内に状態が読み直される。
- 何も変えない 15 秒間は、読み直しが起きない。
- URL で渡した操作が本体に届く。
- Commit・Diff・Pull・Log などの画面が開く。そのほか 32 の画面も開くことを確認している。
- ダーク表示でも画面が開く。
- アプリと Finder 拡張に英語と日本語の表が入っていて、英語の表の値が引ける。
- アプリの束の中の `terrapin` が動く。`--version` がアプリのバージョンと一致し、`status --json` のブランチ名と変更の数が git と合い、`terrapin commit` で Commit の画面が開く。リポジトリの外では `status` と `commit` が 0 以外で終わる。

### 画面操作のテスト（`UITests/`、macOS 26）
実際にボタンを押して、結果の Git の状態まで確かめています。つなぐ先は同じ実行機に作った手元のリポジトリだけです。PR #99 の実行（46395316112）では 164 本を実行し、成功 156、飛ばし 8、失敗 0 でした。

CI ではテストクラスを 3 組に分け、3 台の実行機で並べて動かします（ジョブ「画面操作のテスト（組 1）」から「（組 3）」。組の中身は `Scripts/ui-test-groups.txt`）。
- どの組も必須の確認です。1 組が失敗すると、CI 全体が失敗になります。
- 成果物は組ごとに `ui-tests-1`・`ui-tests-2`・`ui-tests-3` で、それぞれに `uitest.log` が入ります。件数は 3 組の合計で数えます。
- 全部のテストクラスがちょうど 1 つの組か画面一覧のジョブで動くことは、`Scripts/tests/test_ui_test_groups.py` が確かめます（Linux でも動きます）。
- **未確認**: 組に分けた形では Mac の実行機でまだ動かしていません。上の 164 本の結果は 1 台で順番に動かしていたときのものです。

範囲:
- コミットとメッセージの補助、Push、ブランチ・タグ、リモート
- ログと差分、Reset・Cherry-pick・Revert（コミット）・Reflog
- マージ・競合・Rebase、Stash、ファイル操作、Clean up、Clone
- 調べる（Bisect・Blame・Request Pull）、状態一覧・Worktree・Submodule、Repo-browser・Revision graph
- Git LFS（次の項を参照）、新しいバージョンの確認の既定（`UpdateCheckUITests`）
- 英語の画面（`EnglishUITests`）、合わせる前の競合の知らせ、競合の印の確認、リポジトリの設定のプログラムの信頼

### Git LFS
- ロックの統合テスト（`LFSLockIntegrationTests`）4 本と画面テストは、Mac の実行機で成功しました（実行 46336023929。46395316112 でも成功）。本物の git-lfs と、ロックの API を持つテスト用サーバー（`Scripts/test-git-lfs-server.py`、127.0.0.1 だけ）を相手にしています。確かめた内容は Lock、一覧に出る、解除、消える、他の人のロックは強制しないと解除できない、です。
- 実際の LFS サーバー（GitHub など）での動作は**未確認**です。

### 認証の入力の画面テスト
- 実行 46348467019 で、外で立てたテスト用の HTTP サーバーを使い、2 本とも動いて通りました。
- そのときはサーバー（python）を普通の裏の処理として立てていました。macOS が「ローカルネットワーク」の許可の窓（Allow "Python" to find devices on local networks?）を出し、窓がほかの画面テストの操作を覆いました（実行 46348467019・46358972920、Issue #98）。
- 実行 46358972920 では、サーバーが 14 秒たっても待ち受けを始めず、画面に窓が出ていました。待ち受けの前の処理で、同じ python で立てる Git LFS のサーバー（窓を出していない）と違うのは、子プロセスの git（`git --exec-path`）を 1 回作ることだけでした。それが引き金かどうかは分かっていません（**未確認**）。
- Apple の TN3179（https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy ）では、待ち受けて受け付けるだけなら許可は要りません。許可が要るのは、外向きの TCP、UDP の送信、マルチキャスト、`.local` の名前解決、Bonjour です。macOS では、launchd が起動したデーモン、root で動くもの、Terminal か SSH から動かしたコマンドは自動的に許可されます。アプリが作った補助の道具の操作は、アプリの操作とみなされます。
- いまの作りは `Scripts/start-http-test-server.sh` にあり、画面テストの 3 組のすべてでサーバーを立てます。
  - サーバーを launchd のデーモンとして、実行機の利用者の権限で動かします。TN3179 の「launchd が起動したデーモン」の例外に入れるためです。利用者を指定したデーモンと、その子プロセスまで例外に入るかは、TN3179 に書かれていません（**推測**）。
  - 待ち受けまで子プロセスを作りません（リポジトリの元と git-http-backend の場所は、先に用意して渡す）。リポジトリを作るときも git を呼ばず、ファイルを写します。
  - 画面テストの前に、認証つきの要求を 1 回送ります。そのあと、許可を求める窓が出ていないかを System Events で確かめます（`Scripts/check-system-dialogs.sh`）。窓が出ていれば、その組を失敗にして、画面テストに進みません。画面テストのあとにも同じ確認をします。
  - サーバーは子プロセスを作るたびに、始めと終わりと所要時間を `server.err` に書きます。窓が出たときに、どの子プロセスのときかを追えます。記録は成果物 `ui-tests-1`〜`ui-tests-3` の `build/http-test-server` にあります。
  - サーバーを立てたのに待ち受けていないときは、2 本を飛ばさずに失敗にします。サーバーを立てない環境（手元の Mac など）では、これまでどおり理由を出して飛ばします。
- **未確認**: この作りで窓が出ないかは、Mac の実行機でまだ確かめていません。
- 本物の HTTPS のパスワード、ssh の鍵の合言葉（パスフレーズ）、ホスト鍵の確認は**未確認**です。

### Finder の自動確認（ショートカットメニューを実際に操作する）
`Scripts/finder-ui-test.sh` が動かします。「アプリのビルドと疎通確認」のジョブの中で、疎通確認と安定性の確認のあとに動きます。要るのは画面テストのビルドだけなので、同じジョブでビルドだけを行い（`Scripts/ui-test.sh --build-only`）、画面操作のテストの全体は待ちません。PR #99 の実行 46376268423・46385996939・46395316112 の 3 回続けて PASS 20・FAIL 0 でした（各実行の成果物の `finder/summary.txt` で確かめた）。
- 確かめている項目: リポジトリの外のショートカットメニュー（Git Clone... と Git Create repository here (init)）、変更のあるファイルのショートカットメニュー（Git Commit -> "main"...・Git Sync・Diff・下位メニュー Terrapin）、未追跡のファイルの下位メニュー（Add と Add to .gitignore...）、メニューの Git Commit を押すと Commit の画面が開くこと、ブランチの切り替え後のメニューの項目、ツールバーの Terrapin の項目のブランチのメニュー、バッジの色（橙・青・緑の画素の数。コミット後に橙が 18 から 0、緑が 14 から 56 に変わる）。
- 3 回続けて通ったので、CI の手順から `continue-on-error` を外しました（Issue #24）。今後は失敗すると CI 全体が失敗になります。
- それ以前の PR #97 の実行（46361657167）は FAIL 8 でした（xctestrun の必須の項目を取り除いたため、XCUITest の 6 本が始まらなかった）。

### 画面一覧（`ScreenshotGallery*`）
画面一覧のジョブで、各画面をライトとダークで撮っています。英語の画面は README と紹介サイトに載せる 7 画面だけライトとダークの両方で撮り、ほかはライトだけです（7 画面をダークでも撮る変更の Mac での結果は**未確認**）。PR #99 の実行（46395316112）で 29 本、130 枚、失敗 0 でした。
- 部品の位置からの機械的な指摘が 5 件ありました。英語の履歴の上の帯が窓に収まらず、左端のアイコンが窓の外、右端の読み直しのボタンが一部窓の外に出ています（英語の検索の選択肢を短くする直しを入れた。Mac での結果は**未確認**）。残りの 3 件は Commit の画面の「詳細」の開閉（`commit-options`）の枠が左に 8px 窓の外へかかるもので、画像では崩れて見えません。

### Linux だけで確かめていること
次は Linux（この文書の更新時点の作業環境）での結果で、Mac では動かしていません。
- テストの本数はこの節には書きません（コードと一緒に変わり、文書の数が古くなるため）。今の `func test` の数は `grep -rn "func test" Packages/TerrapinCore/Tests | wc -l` で数えます（TerrapinIPC は `Packages/TerrapinIPC/Tests`、画面操作は `UITests`）。実行した本数と飛ばした本数は、`swift test` の出力の最後にある「Executed … tests」の行で確かめます。Mac の実行の本数（上の表）とは数え方が違うので、同じコードでも数が合わないことがあります。
- 合わせる前の競合の知らせ（`MergePreviewIntegrationTests`）、コマンドラインの出力（`CLIStatusReportTests`）、`RepositoryConfigGuardTests` は、Linux の git で動かす統合テストです。
- 実行結果（2026-11-30 に動かした。Linux x86_64、Swift 6.2、git 2.43.0、git-lfs 3.4.1）: TerrapinCore と TerrapinIPC のテストを全部実行して、失敗は 0 でした。TerrapinCore の飛ばしは 2 です（`git svn` が無いため 1 本、速度の計測は別の実行のため 1 本）。
- Python の検査: `Scripts/check-localization.py` と `Scripts/check-network-use.py` は違反なし。`Scripts/tests`、`packaging/homebrew-tap/tests`、`design-system` のテストは全部通りました（本数は `python3 -m unittest` の出力の「Ran … tests」の行で確かめます）。
- macOS 15 付属の git（2.39 系）での、合わせる前の競合の知らせと設定のプログラムの扱いは**未確認**です（macOS 15 のジョブは `main` への push のときだけ動き、PR #99 を入れたあとの結果はまだ読んでいない）。macOS 26 での画面の見た目、`terrapin` の接続、Finder 拡張の英語の表は、上の実行 46395316112 で確かめました。

### Mac の実機での確認が要るもの
自動の確認とは別に、人が Mac で確かめる手順は `docs/MANUAL_CHECK.md` にあります。

## (b) 速度の実測
GitHub Actions、macOS 26、3 CPU、3 回の中央値（事実、2026-11-29 の計測）。数字は「状態の読み取り 1 回」の時間です。PR #97 の実行でも計測のジョブは動きましたが、この表の値は読み直していません。

| 項目 | 1 万ファイル | 10 万ファイル |
|---|---|---|
| 初回 | 0.32 秒 | 1.72 秒 |
| 2 回目以降 | 0.09 秒 | 1.33 秒 |
| 100 変更＋50 未追跡の後 | 0.15 秒 | 0.91 秒 |
| 最大メモリ | 33.6MB（計測前 21.1MB） | 142.0MB |

- 参考: Linux（4 CPU、git 2.43）の 10 万ファイル・2 回目以降は 0.13 秒（事実）。
- 保存からバッジ更新までは 529 ms。以前の疎通確認で 1 回だけ測った値です（事実。回数が少ない）。
- 10 万ファイルでの macOS の遅さは、改善の作業中です。
- 遅さの内訳は、`git status` そのものの時間が大半という見立てです。**推測**で、まだ裏付けていません。

## (c) 自動では確かめられていないこと（未確認）
- **未確認**: 実機での目視。Finder のバッジ、ショートカットメニュー、ツールバーのボタンを、人が見て押した確認。ブランチの切り替えやコミットのあとにバッジが変わる様子も含みます。Finder 上での自動の確認は、上の「Finder の自動確認」のとおり 3 回続けて通っています。
- **未確認**: macOS 14。
- **未確認**: ssh の合言葉（パスフレーズ）とホスト鍵の確認、HTTPS のパスワード。
- **未確認**: 本物の LFS サーバー（GitHub など）での動作。
- **未確認**: 本物の SVN サーバー相手の動作。
- **未確認**: iPhone での紹介サイトの動き。
- **未確認**: Dropbox や iCloud などの同期アプリのフォルダと並べたときの見え方（背景は `docs/SYNC_FOLDERS.md`）。
- **未確認**: Homebrew からのインストール。tap のリポジトリ（`kajisho5/homebrew-tap`）はありますが、Cask の `version` と `sha256` は仮の値のままです（2026-11-30 に公開の内容を見て確かめた）。公開されている Cask には `terrapin` を PATH に通す `binary` の行もまだありません（`packaging/homebrew-tap/` の中身とは違う）。Terrapin のリリースがまだ無いため、`brew install` は試せません。
- **未確認**: 英語の画面の、人の目での確認。Mac の実行機では、英語の画面のテスト 3 本が通り、画面一覧で 8 枚（ライトだけ）を撮りました（実行 46395316112）。手順は `docs/MANUAL_CHECK.md` にあります。
- **未確認**: アプリを移動・置き換えたときの、常駐サービスの登録し直し。
- **未確認**: Daemon の画面操作、画像の差分の見た目。
- **未確認**: 終わった操作の通知（Issue #84）と、選んだ行の履歴（Issue #87）の Mac での動き。Linux（git 2.43.0）では、パッケージのテスト（`CompletionNoticeTests` 11 本、`LineRangeLogTests` 19 本、`LineRangeLogIntegrationTests` 7 本）が通りました。画面テスト（`CompletionNotificationUITests` 6 本、`LineHistoryUITests` 2 本）は、Mac でまだ動かしていません。通知が実際に出るか、押すと画面が手前に出るかは、自動では確かめられません（手順は `docs/MANUAL_CHECK.md` の 18）。Mac の git（2.56 系）での `git log -L` の出力の読み取りも未確認です。
- **未確認**: 設定の「フック」タブの「git が動かすフック」（Issue #88）の、Mac での見た目と動き。Linux（git 2.43.0）ではパッケージのテスト（`GitHooksInventoryLogicTests` 11 本、`GitHooksInventoryIntegrationTests` 9 本）が通りました。`GitHooksInventoryIntegrationTests` の残りの 1 本は Git 2.54 以降でだけ動くので、飛ばされました。画面テスト（`SettingsUITests` の `testGitHooksSectionListsHooksAndFlagsNonExecutableOnes`）と、画面一覧の 1 枚（`settings-githooks`）は、Mac でまだ動かしていません。Git 2.54 以降の、設定に書いたフックの読み取りも Mac の git ではまだ動かしていません。人の目で見る手順は `docs/MANUAL_CHECK.md` の 21 にあります。
- **未確認**: 取り込み済みのブランチの掃除（Issue #86）の Mac での動き。Linux（git 2.43.0）では、判定・削除・元に戻す処理と、控えの参照が `git branch` と `git push --all` に出ないことを、パッケージのテストで確かめました。窓の見た目、確認の対話、Mac 付属の git での動きは、画面テストと画面一覧が Mac の実行機で動くまで未確認です。
- **未確認**: 直前の操作の取り消し（Issue #89）の Mac での動き。Linux（git 2.43.0）では、パッケージのテスト（`UndoPlanTests` 39 本、`OperationRecorderTests` 10 本）で、操作ごとに「操作、取り消し、操作の前と同じ状態」を確かめました。取り消さない場合（ブランチが動いた、控えが無い、直前が Push、途中の操作がある、続けて 2 回）と、mirror のリモートがある場合も確かめました。画面テスト（`UndoUITests` 5 本、`UndoEnglishUITests` 1 本）と画面一覧の 2 枚（`undo-last`、`en-undo-last`）は、Mac でまだ動かしていません。窓の見た目、Finder のメニューの項目、Mac の git での戻し方（`reset --keep`、`read-tree`、`stash apply --index`、`update-ref --stdin`）は未確認です。人の目で見る手順は `docs/MANUAL_CHECK.md` の 23 にあります。
- **未確認**: Git LFS のロック対象のファイルを、ロックするまで読み取り専用にする設定への対応と、Finder でロック中のファイルに印を付けること（どちらも未実装。Issue #67）。
- **未確認**: 本物のサーバーを相手にした部分クローン（`--filter=blob:none`）と、そのリポジトリでの Blame・差分の表示・変更内容の検索の待ち時間。自動の確認は一時フォルダのリポジトリを `file://` のリモートに見立てたものだけです。
- **未確認**: ショートカット App のアクション（Issue #90）の Mac での動き。Mac でのビルドもまだです。Linux では、用件の組み立て・状態の読み方・文のテスト（`ShortcutActionsTests` の 16 本、`ShortcutActivityTests` の 4 本）と、2 つの表の検査（`check-localization.py`）が通っています。確かめていないことの一覧は `docs/SHORTCUTS.md` の「まだ確かめていないこと」、手順は `MANUAL_CHECK.md` の 20 です。
- **未確認**: Finder の「サービス」から Commit・Diff・Log を開く操作（Issue #81）の Mac での動き。Mac でのビルドもまだです。Linux では、受け取ったパスから用件を作る部分のテスト（`ServiceMenuActionsTests`）と、名前の表の検査（`check-localization.py`）が通っています。手順は `MANUAL_CHECK.md` の 24 です。
- **未確認**: 定期的な手入れ（`git maintenance`）を本物の launchd に登録して、実際に定期実行されること。自動の確認では launchctl を、引数を書き留めるだけのスクリプトに置き換えています（git の公式のテストと同じ `GIT_TEST_MAINT_SCHEDULER`）。手順は `docs/MANUAL_CHECK.md` の 19 にあります。
- Developer ID 署名・公証つきの dmg の作成と、その dmg から起動したアプリでの疎通確認は、配布用の手順（release）を手動で 1 回実行して成功しています（実行 46270259811、2026-11-29。「署名と公証」と「署名済みアプリの疎通確認」が成功。Phase 2 の時点のアプリ）。**未確認**: その後の変更を含む今のアプリでの再確認、タグを打ってリリースの下書きができるまでの流れ。

## (d) 用語
- **バッジ**: Finder のファイルやフォルダの上に出る、Git の状態を示す小さな印。
- **常駐サービス**: メニューバーに常駐し、Git の実行と状態の管理をする本体側のプロセス。
- **Finder 拡張**: Finder の中で動く小さな部品。バッジとショートカットメニューだけを担当する。
- **疎通確認**: 本体・常駐サービス・Finder 拡張が、つながって動くかを自動で確かめる検査。
