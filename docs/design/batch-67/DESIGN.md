# Issue #67 バッチ 1 の設計書とデザイン案（既存の画面への追加）

対象は Issue #67 の残りの項目のうち、既存の画面に小さく足すもの 8 つ。まとめて「バッチ 1」と呼ぶ。持ち主が A 案を承認した（2026-12-10。決めたことは「持ち主の決定」の節）。

| 番号 | 項目 | 元の Issue | 足す画面 |
|---|---|---|---|
| 1 | 状態の一覧からの削除 | #38 | Check for Modifications |
| 2 | Cleanup でサブモジュールを含めるかの選択 | #47 | Cleanup（main に入っていた。0 章） |
| 3 | マージ戦略の指定 | #41 | Merge |
| 4 | Rebase でマージを保つ指定 | #42 | Rebase |
| 5 | Reflog の一覧からの切り替え | #43 | Reflog |
| 6 | 履歴からの Rebase・直前のコミットとまとめる・メッセージの修正 | #52 | Log |
| 7 | 子のコミットへ移動 | #52 | Log |
| 8 | Revision Graph の節からの切り替え | #44 | Revision Graph |

絵はこのフォルダにあり、承認した A 案のものだけを入れた（代表の 4 画面: 履歴のショートカットメニュー、状態の一覧、Merge の窓、Rebase の窓。`<画面>-a--<light|dark>.png`、8 枚）。B 案と C 案の絵、3 案を見比べた 1 枚、絵の元の HTML は入れていない。

絵の色・文字の大きさ・余白・角丸は `design-system/tokens.json` から読んで描いた。窓の地やボタンの色は macOS の標準の色に近い値を置いた（トークンにない値で、実機の色とは少し違う）。文字は Inter と Noto Sans CJK JP で描いた（実機は SF とヒラギノ）。

## 持ち主の決定（2026-12-10）

| 決めること | 決めた中身 |
|---|---|
| 案 | A 案（その場のメニューに足す） |
| #47 Cleanup のサブモジュール | Issue に済みの印を付け、確認の文にサブモジュールの中まで消えることを書き足す |
| 出すマージ戦略 | 全部（戦略 4 つと、戦略のオプション 6 つ） |
| マージの選択肢の名前 | git の名前にし、やりたいことの言葉を説明として添える |
| 子のコミットの探し方 | 表示している行の中だけ（git を呼ばない） |
| 親・子への移動 | 詳細の欄に「子」の行を足す。キーは割り当てない |
| もう入っている Reword・範囲の Squash・Revision Graph の「ここへ切り替え」の画面テスト | バッチ 1 で足す |
| マージを保つ Rebase で行を変えられるか | 変えられない（Drop・Reword は選べない） |
| `rebase.rebaseMerges` の設定を画面の初めの値にするか | する（`--update-refs` と同じ） |

## この文書の読み方

- **試した** と書いた事実は、手元の git 2.43.0 で使い捨てのリポジトリを作って確かめた。
- URL を添えた事実は、git の公式の文書（https://git-scm.com/docs/ ）で 2026-12-03 に確かめた。
- **コードを読んだ** と書いた事実は、main と同じ中身のワークツリー（コミット 4e30f8d）のコードで確かめた。
- **未確認** と書いた点は、最後の「未確認の点」にまとめた。

## おすすめ

おすすめは **A 案（その場のメニューに足す）**。理由は 9 章に書いた。

| 案 | 考え方 | 代表の絵 |
|---|---|---|
| A その場のメニューに足す | 行や節への操作は、いまあるショートカットメニューに項目を足す。窓の選択肢は、いまの並びの最後に足す。危ない選択肢（マージ戦略）は「詳しいオプション」に畳む | `log-a`、`status-a`、`merge-a`、`rebase-a` |
| B 見える場所に置く | 操作をボタンにして、詳細の欄や下の帯に常に出す。選択肢は畳まずに出す | `log-b`、`status-b`、`merge-b`、`rebase-b` |
| C まとめて整理する | メニューをサブメニューで組み直し、選択肢を git の名前ではなく「やりたいこと」の言葉で並べる。状態の一覧は複数選択にする | `log-c`、`status-c`、`merge-c`、`rebase-c` |

---

## 0. 現状の確認（main に入っているもの）

Issue #67 の一覧では未着手の印だったが、コードを読むと main に入っているものがある。どれも PR #65（コミット 8141680）で入った。

| 項目 | main にあるもの | 画面テスト |
|---|---|---|
| 2 Cleanup のサブモジュール | Cleanup の窓の「サブモジュールの中も対象にする」（`cleanup-include-submodules`）。`CleanupService` が取り出し済みのサブモジュールを入れ子までたどる | あり（`WorkingTreeFollowUpUITests.testCleanupIncludesSubmodulesOnlyWhenChosen`） |
| 6 メッセージの修正 | 履歴のショートカットメニューの「このコミットのメッセージを修正（Reword）...」（`log-menu-reword`）。Rebase の窓を、その行を Reword にした状態で開く | 見つからない |
| 6 まとめる（範囲） | 「このコミットからここまでを 1 つにまとめる（Squash）...」（`log-menu-squash`）。選択中の行と比較の相手の行のあいだをまとめる | 見つからない |
| 8 節からの切り替え | Revision Graph の行のショートカットメニューの「ここへ Switch...」（`revision-graph-menu-switch`）。Switch / Checkout の窓をハッシュを入れた状態で開く（ブランチから離れる） | 見つからない |
| 4 マージを保つ | 中核の `RebaseOptions.rebaseMerges` は `--rebase-merges` を付けられる。画面からは選べない | なし |

このため、バッチ 1 で作るものは次のように絞る。

- 2 は作らない。Issue の印を付けることを持ち主に提案する（11 章の 1）。
- 6 は「直前のコミットとまとめる」と「履歴からの Rebase」を足す。メッセージの修正は今のまま使う。
- 8 は「節に付いたブランチへの切り替え」を足す。いまの「ここへ Switch...」はハッシュで切り替えるので、ブランチの付いた節でもブランチから離れた状態（detached HEAD）になる。

---

## 1. 状態の一覧からの削除（#38）

### 1.1 要件

#### できること

- Check for Modifications の一覧の行から、そのファイルを Git から削除する。管理しているファイルは `git rm` で、手元のファイルを残すか消すかを選べる。
- 未追跡のファイルと無視されたファイルは、ゴミ箱に入れる。

#### しないこと

- 競合中のファイルは削除の対象にしない（競合の解決の窓を使ってもらう）。
- 自分で別の削除の仕組みを作らない。管理しているファイルは、既存の「Git から削除」の窓（`RemoveWindowModel`）を開く。ゴミ箱に入れる処理は、Cleanup の窓と同じ `FileManager.trashItem` を使う。

### 1.2 git の動き

- `git rm <パス>` は索引と作業フォルダから消す。`--cached` は索引からだけ消し、作業フォルダのファイルは残す（https://git-scm.com/docs/git-rm ）。**試した**: `--cached` のあと、ファイルは未追跡として残った。
- コミットしていない変更があるファイルに `git rm` をすると、git は断る（`-f` か `--cached` を求める）。**試した**。
- `git rm -f` は変更ごと消す。**試した**: そのあと `git restore --staged --worktree <パス>` で戻ると、中身は HEAD の内容になり、コミットしていない変更は失われた。
- 変更のないファイルを `git rm` で消したあとは、`git restore --staged --worktree <パス>` で元に戻った（**試した**。https://git-scm.com/docs/git-restore ）。
- 未追跡のファイルに `git rm` をすると「did not match any files」で失敗する（**試した**）。だから未追跡のものはゴミ箱に入れる。

### 1.3 危険と守り

- 取り消せないのは「手元のファイルも消す」と「強制」を選んだときだけ。既存の「Git から削除」の窓は、手元のファイルを残すのが既定で、消すときは確認の窓に「この操作は取り消せません」と出す（コードを読んだ）。この動きはそのまま使う。
- ゴミ箱に入れる前に確認の窓を出す。文は Cleanup と同じ「ゴミ箱から元に戻せます」。
- 直前の操作を取り消す（Undo Last Operation）は、この削除を控えない（控える操作の一覧に `git rm` がない。コードを読んだ）。戻し方は、確認の窓と完了の文で案内する。管理しているファイルは「Commit の前なら Revert で戻せます」、ゴミ箱は「Finder のゴミ箱から戻せます」。

### 1.4 足す場所（A 案）

絵: `status-a--light.png`、`status-a--dark.png`。

行のショートカットメニュー（`StatusFileList.rowMenu`）に足す。

| 行の種類 | 足す項目 | 押したとき |
|---|---|---|
| Modified・Added・Deleted・Renamed など管理しているもの | `Git から削除...` | 既存の「Git から削除」の窓を、そのパスを入れて開く |
| Untracked・Ignored | `ゴミ箱に入れる...` | 確認の窓を出し、ゴミ箱に入れて一覧を読み直す |
| Conflict | 出さない | |

「Git から削除」の窓を閉じたら、状態の一覧を読み直す。

### 1.5 状態管理

- `StatusWindowModel` に `moveToTrash(_ path: String) async` を足す。書き込みの順番待ち（`queue.write`）を通し、終わったら `load()` を呼ぶ。
- 「Git から削除」の窓は `AppDelegate` の既存の `showRemove` を、状態の一覧からパスを渡して呼べるようにする（いまは Finder の選択から作る）。窓のキーは今と同じ `remove:<root>:<パス>`。
- 一覧は今と同じく 1 行の選択にする（C 案だけが複数選択）。

### 1.6 文言

| 日本語 | 英語 |
|---|---|
| Git から削除...（既存の窓の名前に合わせる） | Remove from Git... |
| ゴミ箱に入れる... | Move to Trash... |
| 「notes.txt」をゴミ箱に入れますか？ | Move “notes.txt” to the Trash? |
| ゴミ箱から元に戻せます。 | You can restore it from the Trash. |

### 1.7 画面テストの案

- `StatusUITests`（既存の組）に 2 本足す。管理しているファイルの行でショートカットメニューの `Git から削除...` を押すと「Git から削除」の窓が出ること。削除すると、`git status --porcelain` で `D ` になること。
- 未追跡のファイルの行で `ゴミ箱に入れる...` を押し、確認で「ゴミ箱に入れる」を押すと、ファイルが無くなり一覧から消えること。ゴミ箱の中身は確かめない（実行機のゴミ箱に頼らない）。
- 足す識別子: `status-menu-remove`、`status-menu-trash`。

### 1.8 実装で設計と違えた点

- 英語の名前は「Delete from Git...」にした（1.6 の表は Remove from Git...）。表にある「Git から削除」の英語が Delete from Git で、窓の題（`Delete — %@`）と Finder のメニュー（Delete...）も Delete を使っているので、それにそろえた。
- 1.3 の戻し方の案内のうち、管理しているファイルの「Commit の前なら Revert で戻せます」は足さなかった。案内を出す場所は既存の「Git から削除」の窓の確認だけで、Finder から開いたときと共通になる。そのうえ、手元のファイルを残して外したファイル（`git rm --cached`）に状態の一覧の Revert を使うと、手元のファイルが HEAD の中身で上書きされ、コミットしていない変更が失われる（`RepositoryOperations.revert` は HEAD にあるパスを HEAD の内容に戻す。コードを読んだ）。案内どおりに戻すと変更を失うことがあるので、案内は出さない。ゴミ箱の確認には 1.6 の「ゴミ箱から元に戻せます。」を出した。
- 索引からもう消してある行（索引側が `D`）には「Git から削除...」を出さない。もう一度 `git rm` しても「did not match any files」で失敗するだけのため。
- 12 章の 6（窓が閉じたことを状態の一覧に伝える方法）は、`DialogWindowManager.show` に `onClosed` を足して解決した。窓の管理役は窓の代理（delegate）として `windowWillClose` を受けていて、そこで窓を一覧から外している。同じ場所で、key ごとに預かった処理を 1 回だけ呼ぶ。閉じるボタン・Esc（`cancelOperation` から `performClose`）・中身からの close のどれで閉じても通る。同じ key の窓がもう開いているとき（Finder から開いた窓など）は、その窓が閉じたときに呼ぶ。`showRemove` は `onClosed` を受け取って `show` に渡し、状態の一覧は閉じたときに `load()` を呼ぶ。Daemon の窓が使う `AdvancedWindowHooks.onClose` は使わなかった。これは `NSApp.windows` から識別子で窓を探すので、閉じたあとにまだ残っている同じ識別子の窓を拾うことがありうる。
- 画面テストは `StatusUITests` という組が無いので、状態の一覧のテストがある `FileOperationsFollowUpUITests`（組 2）に 2 本足した。「Git から削除」のテストは `D ` になるかではなく、索引に入れたばかりのファイル（Added）を外して未追跡（`?? `）に戻るかを確かめる。理由は 2 つある。手元のファイルを残す既定のまま変更のあるファイルを外すと、`D ` と `??` の 2 行が同じパスで出る。また、一覧を読み直したことを、行の種類が Added から Untracked に変わることで確かめられる。

---

## 2. Cleanup でサブモジュールを含めるかの選択（#47）

main に入っている（0 章）。中核のテスト（`ToolsIntegrationTests`）と画面テストもある。設計は作らない。

気づいた小さな点を 1 つ書いておく。サブモジュールの中も対象にしたとき、確認の窓の文は「一覧のファイルとフォルダを…」のままで、サブモジュールの中が含まれることを書いていない。直すかは持ち主に決めてもらう（11 章の 2）。

---

## 3. マージ戦略の指定（#41）

### 3.1 要件

#### できること

- Merge の窓で、戦略（`-s`）と戦略のオプション（`-X`）を選ぶ。
- 選べる戦略は `ort`（既定）、`resolve`、`ours`、`subtree`。選べるオプションは `ours`、`theirs`、`ignore-space-change`、`ignore-all-space`、`renormalize`、`diff-algorithm=patience`。

#### しないこと

- `octopus` は出さない。この窓はマージ元を 1 つしか選べず、相手が 1 つの `octopus` は失敗する（**試した**: 「Nope.」と出て失敗した）。
- `recursive` は出さない。git 2.50.0 から `ort` の別名になった（https://git-scm.com/docs/merge-strategies ）。
- 利用者の設定（`pull.twohead` など）は読まない。窓で選んだものだけを付ける。

### 3.2 git の動き

- `-s <戦略>` で戦略を、`-X <オプション>` で戦略に渡すオプションを選ぶ（https://git-scm.com/docs/git-merge 、https://git-scm.com/docs/merge-strategies ）。
- `-X ours` と `-X theirs` は、競合した箇所だけを片方の内容にする。競合しない変更は両方から取り込む（同じ文書）。**試した**: `-X theirs` で、競合していた行が相手の内容になり、マージは止まらずに終わった。
- `-s ours` は相手の変更を 1 つも取り込まず、結果の中身は現在のブランチのままになる。`-X ours` とは違う（同じ文書）。**試した**: マージコミットはでき、ファイルの中身は変わらなかった。reflog には「Merge made by the 'ours' strategy.」と残った。
- **試した**: `-s ours` は、早送りできる相手でもマージコミットを作った。`--ff-only` を付けても早送りせず、マージコミットを作った（git 2.43.0）。`--squash` と合わせると、索引は変わらなかった。
- 合わせる前の競合の知らせ（6.6 の `git merge-tree --write-tree`）にも `-X` を渡せる。**試した**: 2.43.0 で `-X theirs` を付けると、競合なしの結果（終了コード 0）になった。公式の文書に `-X` が載っているのは 2.50.0 からで、2.48.0 の文書にはない（https://git-scm.com/docs/git-merge-tree ）。`merge-tree` は `ort` でしか合わせないので、`ort` 以外の戦略では見込みを出さない。

### 3.3 危険と守り

- `-s ours` と `-X ours`・`-X theirs` は、相手か自分の変更を確かめずに捨てる。選んだときは、オプションの下に橙の文で何が起きるかを書く。実行前の確認の窓にも同じ文を出す。
- `-s ours` を選んだときは、Squash と「Fast-forward only」を押せなくする。上の試したとおり、利用者の意図（早送りだけ、まとめるだけ）と違う結果になるため。Terrapin が「Fast-forward only」で先に調べる処理（`isAncestor`）も、この組み合わせでは意図と違う結果を通してしまう。
- 終わったマージは、いまと同じく直前の操作として控えられる（`OperationRecorder` の `.merge`。コードを読んだ）。Undo Last Operation で `git reset --hard <前>` に戻せる。戦略を変えても、この控えは変わらない。
- 競合して止まったときは、いまと同じく「進行中の操作」の窓に進む。中止（`git merge --abort`）も今のまま。

### 3.4 足す場所（A 案）

絵: `merge-a--light.png`、`merge-a--dark.png`。

オプションの節の最後に、畳んだ「詳しいオプション（マージのやり方）」を足す。開くと、戦略（-s）とオプション（-X）のポップアップが 2 つ並ぶ。既定は閉じた状態で、`ort`・オプションなし。既定以外を選んでいるあいだは、閉じても見出しの右に選んだもの（例: 「theirs」）を出す。

### 3.5 状態管理

- 中核の `MergeOptions` に `strategy: MergeStrategy?` と `strategyOptions: [String]` を足す。`mergeArguments` は `--end-of-options` の前に `-s` と `-X` を足す。nil と空なら今と同じ引数になる。
- `MergeStrategy` は `ort`・`resolve`・`ours`・`subtree` の 4 つの列挙。`-X` も決まった値の列挙（`MergeStrategyOption`）にして、入力欄にしない。
- `MergeWindowModel` に `strategy`、`strategyOption`、`showsAdvanced` を足す。`problem`（`HistoryDisplay.mergeProblem`）に「`-s ours` と Squash・Fast-forward only は一緒に選べない」を足す。
- `MergePreviewService.merge` に `-X` を渡す。`ort` 以外の戦略では見込みを調べず、`ours` では「この戦略では競合は起きません」と出す。古い git で `-X` 付きの `merge-tree` が失敗したときは、いまと同じく何も出さない。

### 3.6 文言

| 日本語 | 英語 |
|---|---|
| 詳しいオプション（マージのやり方） | Advanced Options (Merge Strategy) |
| 戦略（-s） | Strategy (-s) |
| 戦略のオプション（-X） | Strategy option (-X) |
| ort（既定） | ort (default) |
| 競合した箇所は、確かめずに \(相手) の側の内容になります。 | Conflicting parts will take \(ref)’s version without asking you. |
| 競合した箇所は、確かめずに現在のブランチの内容になります。 | Conflicting parts will keep the current branch’s version without asking you. |
| \(相手) の変更は 1 つも取り込みません。マージしたという記録だけが残ります。 | No changes from \(ref) are taken. Only the record of the merge is kept. |
| この戦略では競合は起きません | This strategy does not cause conflicts |
| ours を選んだときは、Squash と Fast-forward only は使えません。 | Squash and Fast-forward only are not available with the ours strategy. |

### 3.7 画面テストの案

- `RebaseMergeUITests` に 2 本足す。競合する 2 つのブランチを作り、`-X theirs` で Merge すると止まらずに終わり、ファイルの中身が相手の内容になること。`-s ours` で Merge すると、`rev-list --parents -1 HEAD` の親が 2 つで、ファイルの中身が変わらないこと。
- `-s ours` を選ぶと Squash のチェックが押せなくなること。
- 中核のテスト: `mergeArguments` の引数の組み立てと、使い捨てのリポジトリでの結果（`MergeRebaseTests` に足す）。
- 足す識別子: `merge-advanced`、`merge-strategy`、`merge-strategy-option`、`merge-strategy-warning`。

### 3.8 git のバージョンで確かめたこと（実装のとき）

git の公式のソースとリリースノートを読み、git 2.39.5（macOS 15 に付く git と同じ系統。kernel.org のソースから作った）と手元の 2.43.0 で試した。

- `-s ours` と `--ff-only` を合わせると、どちらの git でも早送りせずにマージコミットを作った（`rev-list --parents -1 HEAD` の親が 2 つ）。`subtree` も同じだった。git の戦略の表で、`ours` と `subtree` には `NO_FAST_FORWARD` が付いていて、`--ff-only` より優先される。この表は 2.39.0 と master で同じ。
  - https://github.com/git/git/blob/v2.39.0/builtin/merge.c （97〜98 行、1525 行）
  - https://github.com/git/git/blob/master/builtin/merge.c （106〜107 行、1613 行）
- `git merge-tree` の `-X` は 2.43.0 から。リリースノートに「"git merge-tree" learned to take strategy backend specific options via the "-X" option」とある。2.39.5 では、知らないオプションとして終了コード 129 で失敗した。
  - https://github.com/git/git/blob/master/Documentation/RelNotes/2.43.0.adoc （98 行）
- `resolve` と `ours` は `-X` を受け付けない（受け付けるのは `ort` とそれを使う `subtree`）。**試した**: `resolve` に `-X theirs` を付けても、競合は解決されずに止まった（終了コード 2）。
  - https://git-scm.com/docs/merge-strategies

これに合わせて、次のように作った。

- `-s ours` に加え、`subtree` でも「Fast-forward only」を選べなくした（3.9）。
- 戦略のオプション（-X）は、`ort` と `subtree` のときだけ選べる。
- 競合の見込みで `-X` を `merge-tree` に渡すのは git 2.43 以上のときだけ（`GitFeature.mergeTreeStrategyOption`）。古い git で `-X` を選んだときは、見込みを出さない（設計どおり、何も出さない）。

### 3.9 実装で設計と違えた点

- `subtree` と「Fast-forward only」も一緒に選べなくした。3.8 のとおり、`subtree` も早送りしないため。文言「subtree を選んだときは、Fast-forward only は使えません。」を足した。
- 「Fast-forward only」は横並びの選択肢の 1 つで、1 つだけを押せなくできない。押せなくする代わりに、選んだときは `mergeProblem` の文を出して Merge を押せなくする。Squash も、すでに入っているときは押せなくせず、同じく文を出す（入っていないときだけ押せなくする）。
- `strategyOptions` は `[String]` でなく `[MergeStrategyOption]` にした。決まった値だけを渡すため。
- `resolve` と `ours` を選んだときは、戦略のオプション（-X）のポップアップを押せなくし、選んでいたオプションを「なし」に戻す。ツールチップに「ort と subtree のときだけ選べます。」と出す。
- 戦略とオプションの説明（やりたいことの言葉）を、ポップアップの下に灰色の文で出す。持ち主の決定（名前は git の名前、説明を添える）に合わせた。
- 実行前の確認の窓は、いまの Merge の窓にはなかった。変更を捨てる選択をしたときだけ、橙の文と同じ内容で「Merge を実行しますか？」と確かめる。
- マージ元を決めていないときの橙の文のために、「マージ元」を主語にした文を足した。
- 画面テストは `RebaseMergeUITests` に足さず、新しいクラス `MergeStrategyUITests` にした（4.7 の 1 本も同じクラス）。`Scripts/ui-test-groups.txt` の組 1 に書いた。
- 中核のテストは `MergeRebaseTests` に足さず、新しいファイル `MergeStrategyTests.swift` にした。

---

## 4. Rebase でマージを保つ指定（#42）

### 4.1 要件

#### できること

- Rebase の窓で「マージを保つ」を選ぶと、`git rebase --rebase-merges` で、ブランチの分かれ目と合流を作り直す。

#### しないこと

- マージを保つときは、行ごとの扱い（Squash・Reword・Drop など）と並べ替えはできなくする。Terrapin は git の指示の一覧を自分の一覧で置き換えて対話式の Rebase をする（6.8）。`--rebase-merges` の指示の一覧には `label`・`reset`・`merge` の行が入り、いまの一覧の作りでは扱えない。
- autosquash も一緒には使えなくする。いまの autosquash は、画面の行を並べ替える作りのため。
- `rebase-cousins` は選べるようにしない。既定の `no-rebase-cousins` だけにする。

### 4.2 git の動き

- `--rebase-merges` は、載せ替えるコミットの中のマージを作り直して、分かれ目の形を保つ。付けないときは、マージを外して 1 本の履歴にする（https://git-scm.com/docs/git-rebase ）。**試した**: 付けないとマージコミットは 0 個になり、付けると 1 個残って形が同じになった。
- マージを作り直すと、そのマージで解決した競合や手で直した中身は残らない。もう一度解決が要る（同じ文書）。**試した**: 競合を解決して作ったマージを含むブランチで、作り直しの途中に競合で止まった。そのとき `.git/MERGE_HEAD` と `.git/rebase-merge` が両方あった。Terrapin の `RepositoryState` は、このときリベース中として扱う（コードのコメントに書いてある）。
- マージを作り直せるのは `ort` だけ（同じ文書）。
- 対話式で開くと、指示の一覧は `label onto`、`reset onto`、`pick`、`label`、`merge -C <元のマージ>` の形になった（**試した**）。
- `--update-refs` と一緒に使えた。**試した**: 合流したブランチ（`feature/receipt-number`）も一緒に動いた。付けないときは動かなかった。
- 利用者の設定 `rebase.rebaseMerges` があると、付けなくても `--rebase-merges` が効く。`--no-rebase-merges` で打ち消せる（同じ文書）。いまの `rebaseArguments` は、選んだときに付けるだけで、選ばないときに `--no-rebase-merges` を付けていない（コードを読んだ）。画面の選択どおりに動かすには、`--update-refs` と同じく入・切の両方を明示する。`--no-rebase-merges` が使える git のバージョンは確かめていない（12 章の 3）。

### 4.3 危険と守り

- 実行前の確認の窓に「マージ N 件を作り直します。そのマージで解決した競合は、もう一度解決が要ることがあります。」を足す。Push 済みのコミットの注意はいまのまま出す。
- 途中で止まったときは、いまと同じく進行中の操作の窓に進み、続行・スキップ・中止ができる。
- 終わった Rebase は直前の操作として控えられ、Undo Last Operation で戻せる（`.rebase`。コードを読んだ）。控えは `refs/heads` の前後を比べて作るので、`--rebase-merges` でも同じ作りで控えられるはず。試していない（12 章の 4）。

### 4.4 足す場所（A 案）

絵: `rebase-a--light.png`、`rebase-a--dark.png`。

「この上に作ったブランチも動かす」の帯の下に、同じ形の帯「マージを保つ（--rebase-merges。ブランチの分かれ目と合流を作り直す）」を足す。対象にマージが 1 つもないときは押せなくし、理由をツールチップに出す。入れると次のようになる。

- 一覧に、いまは除いているマージの行も出し、扱いは「Merge」と文字だけで出す。Pick のポップアップと上下のボタンは消し、扱いを変えられないことを見た目で示す。
- autosquash の帯は押せなくなる。
- 「指定を元に戻す」は押せなくなる。行の扱いをすでに変えていたら、入れる前に「行の指定は元に戻ります」と確かめる。
- 下の文の「マージコミット N 件は一覧に含めていません」は出さず、代わりに 4.6 の注意を出す。

### 4.5 状態管理

- `RebaseWindowModel` に `rebaseMerges: Bool` を足す。入れたら `usesPlan` を false にし、`run()` は `operations.rebase(upstream:options:)` に `RebaseOptions(rebaseMerges: true, updateRefs: …)` を渡す。
- 一覧の行は、マージの行を含めた並びを別に持つ（`mergeRows`）。行の並びは `git rev-list --topo-order --reverse --parents <upstream>..HEAD` で作る（表示だけに使う）。
- `RebaseOptions` の `rebaseMerges` を `Bool?` にして、nil は何も付けない、true は `--rebase-merges`、false は `--no-rebase-merges` にする（`updateRefs` と同じ形）。
- 合わせる前の競合の知らせ（`MergePreviewService` の Rebase）は、マージを順に当てる作りではないので、マージを保つときは出さない。

### 4.6 文言

| 日本語 | 英語 |
|---|---|
| マージを保つ（--rebase-merges。ブランチの分かれ目と合流を作り直す） | Keep merges (--rebase-merges: recreate where branches split and join) |
| マージを保つときは、並べ替えと扱いの変更はできません。上の順に作り直します。 | When keeping merges, you can’t reorder commits or change their actions. They are recreated in the order above. |
| マージ \(count: n) 件を作り直します。そのマージで解決した競合は、もう一度解決が要ることがあります。 | \(count: n) merges will be recreated. Conflicts you resolved in them may need to be resolved again. |
| 対象にマージコミットがありません。 | There are no merge commits to keep. |
| 行の指定は元に戻ります。 | Your changes to the rows will be reset. |

### 4.7 画面テストの案

- `RebaseMergeUITests` に 1 本足す。マージを含むブランチで「マージを保つ」を入れて Rebase すると、`git rev-list --merges main..HEAD` が 1 件のままで、`git merge-base --is-ancestor main HEAD` が成り立つこと。
- 入れると Pick のポップアップが無くなり、autosquash が押せなくなること。
- 中核のテスト: `rebaseArguments` に `--rebase-merges` と `--no-rebase-merges` が付くこと。使い捨てのリポジトリで形が保たれること。Undo Last Operation で戻ること（`UndoPlanTests` に足す）。
- 足す識別子: `rebase-rebase-merges`、`rebase-rebase-merges-notice`、`rebase-row-merge-<ハッシュ>`。

### 4.8 git のバージョンで確かめたこと（実装のとき）

- `--rebase-merges` は 2.18.0 から（https://github.com/git/git/blob/master/Documentation/RelNotes/2.18.0.adoc 、98 行）。
- `--no-rebase-merges` は、2.39.0 でもオプションの読み取りの作りで受け付ける（`PARSE_OPT_NONEG` が付いていない）。**試した**: 2.39.5 と 2.43.0 で、`--no-rebase-merges` を付けると失敗せず、マージを外して 1 本にした。公式の文書に書かれたのは 2.41.0 から。
  - https://github.com/git/git/blob/v2.39.0/builtin/rebase.c （1137 行）
  - https://github.com/git/git/blob/v2.41.0/Documentation/git-rebase.txt
- 設定 `rebase.rebaseMerges` は 2.41.0 から。2.40.0 の文書とソースにはなく、2.41.0 で入った。リリースノートには書かれていない。**試した**: 2.39.5 では設定を true にしても効かず、マージは 0 個になった。2.43.0 では 1 個残った。
  - https://github.com/git/git/blob/v2.41.0/Documentation/config/rebase.txt
  - https://github.com/git/git/blob/v2.40.0/Documentation/config/rebase.txt （項目がない）
- 設定の値は true・false のほかに `rebase-cousins`・`no-rebase-cousins` も取る。`git config --type=bool` はこの 2 つで失敗する（終了コード 128）。

これに合わせて、次のように作った。

- 画面の初めの値に `rebase.rebaseMerges` を使うのは、git 2.41 以上のときだけ（`GitFeature.rebaseMergesConfig`）。古い git では設定が効かないので、初めは切にする。
- 設定が `rebase-cousins`・`no-rebase-cousins` のときは「入」として扱う。読めない値のときは失敗として出す。
- `--no-rebase-merges` は 2.39 でも使えるので、バージョンで分けずに付ける。

### 4.9 実装で設計と違えた点

- 合わせる前の競合の見込みは、マージを保つときは出さない（4.5 の文どおり）。絵には見込みの行が描いてあるが、文を優先した。
- 「マージを保つ」が入っていても、対象にマージが 1 つもなければ、いつもの一覧（行の扱いを変えられる）にする。設定 `rebase.rebaseMerges` が true で、マージのないブランチを Rebase するときに、行の指定ができなくならないようにするため。
- `--rebase-merges` と `--no-rebase-merges` は、どちらかを必ず付ける（`--update-refs` と同じ）。
- 履歴の窓から「このコミットの扱い」を決めて Rebase の窓を開いたとき（行の扱いが既定から変わったとき）は、「マージを保つ」を切にする。
- マージの行の並びは `git rev-list --topo-order --reverse <upstream>..HEAD` で作る（`--parents` は使わない）。HEAD から最初の親をたどった行を本筋とし、それ以外の行（合流したブランチのコミット）は「└」を付けて字下げする。
- 確認の小窓の、確かめるボタンの名前は「マージを保つ」にした。
- `--rebase-merges` の Rebase を Undo Last Operation で戻せることを、中核のテスト（`UndoPlanTests.testUndoRebaseWithRebaseMerges`）で確かめた（12 章の 4）。

---

## 5. Reflog の一覧からの切り替え（#43）

### 5.1 要件

- Reflog の行から、そのコミットへ切り替える。手元のブランチがそのコミットを指していれば、そのブランチへの切り替えも選べる。
- 切り替えの確認と、コミットしていない変更があるときの案内は、既存の Switch / Checkout の窓に任せる（Revision Graph の「ここへ Switch...」と同じ作り。コードを読んだ）。

### 5.2 git の動き

- `git switch --detach <コミット>` は、ブランチから離れてそのコミットへ移る（https://git-scm.com/docs/git-switch ）。**試した**: 消したブランチの先端（reflog にだけ残るコミット）へも切り替えられ、「HEAD detached at …」になった。
- `git branch --points-at <コミット>` で、そのコミットを指すブランチが分かる（**試した**）。
- **試した**: コミットしていない変更があっても、切り替え先で同じファイルが変わらなければ、git は変更を持ったまま切り替えた。

### 5.3 危険と守り

- 切り替えは履歴を消さない。ブランチから離れた状態でコミットすると、あとで辿りにくくなる。Switch / Checkout の窓が、ブランチから離れることをすでに知らせている（`leadsToDetachedHead`。コードを読んだ）。
- 切り替えは Undo Last Operation の控えに入らない。切り替えると HEAD が動くので、それより前の操作は「この操作のあとに別の変更がありました」となり、取り消せなくなる（`UndoPlan` の `headMoved`。コードを読んだ）。元のブランチへ戻れば、また取り消せるはず（コードを読んだかぎり。試していない）。

### 5.4 足す場所（A 案）

行のショートカットメニューの先頭に足す。

- `ここへ Switch...`: Switch / Checkout の窓を、ハッシュを入れた状態で開く。
- そのコミットを指す手元のブランチがあれば、ブランチごとに `ブランチ “<名前>” へ Switch...` を出す（4 つを超えたらサブメニューにまとめる）。

### 5.5 状態管理

- `ReflogWindowModel.Row` に、そのコミットを指す手元のブランチの名前を足す。一覧を読むときに `git for-each-ref --format=%(objectname) %(refname:short) refs/heads` を 1 回だけ動かし、ハッシュで引く（行ごとに git を動かさない）。
- `ReflogWindowView` に `onSwitch: (String) -> Void` と `onSwitchBranch: (String) -> Void` を足す。`AppDelegate` から `showSwitch(for:commit:)` と、8 章で足すブランチ指定の呼び方につなぐ。

### 5.6 文言

| 日本語 | 英語 |
|---|---|
| ここへ Switch... | Switch Here... |
| ブランチ “\(name)” へ Switch... | Switch to Branch “\(name)”... |

### 5.7 画面テストの案

- `HistoryToolsUITests`（Reflog の既存の組）に 1 本足す。ブランチを消してから Reflog を開き、消したブランチの先端の行で `ここへ Switch...` を押すと、Switch / Checkout の窓にハッシュが入っていること。切り替えたあと `git rev-parse HEAD` がそのハッシュになること。
- 足す識別子: `reflog-menu-switch`、`reflog-menu-switch-branch-<名前>`（128 文字を超えうるので、長い名前は既存の決まりどおり切ってハッシュを付ける）。

### 5.8 実装で設計と違えた点

- 行のブランチは `git for-each-ref` を直接は呼ばず、既存の `LogService.branches`（手元とリモートのブランチを 1 回で読む）を一覧を読むときに 1 回だけ使い、ハッシュで引く。現在のブランチは出さない（Switch / Checkout の窓で選んでも切り替えられないため）。
- 4 つを超えたときのサブメニューの名前は「ブランチへ Switch」（`reflog-menu-switch-branches`）にした。設計に文言が無かった。
- `reflog-menu-switch-branch-<名前>` は長い名前でも切らない。製品のコードに識別子を切る決まりは無く、画面テストは 128 文字を超える識別子を `identified(_:in:)` で探す。
- Undo の窓から開いた Reflog は依頼（`ActionRequest`）を持たないので、`AppDelegate` に `showSwitch(root:runner:commit:ref:)` を足し、Reflog はこれを呼ぶ。
- 設計に書いた `HistoryToolsUITests` が無いので、画面テストは新しい組 `HistoryRewriteSwitchUITests`（`Scripts/ui-test-groups.txt` の組 2）に入れた。6〜8 章の画面テストも同じ組に入れた。ブランチへの切り替えのテストも 1 本足した。
- 5.3 の「元のブランチへ戻れば、また取り消せるはず」は、既存の中核のテスト `UndoPlanTests.testRefusesAfterSwitchingToAnotherBranch` が確かめていた（ほかのブランチへ切り替えると取り消せず、元のブランチへ戻すと取り消せる）。取り消しの計画はいまの HEAD の名前とブランチの位置を控えと比べるだけで、途中の切り替えの記録は見ない（`UndoPlan.swift` を読んだ）。

---

## 6. 履歴からの Rebase・直前のコミットとまとめる（#52）

メッセージの修正は main にある（0 章）。ここで足すのは 2 つ。

### 6.1 要件

- 「このコミットを載せ替え先にして Rebase...」: Rebase の窓を、載せ替え先にそのコミットを入れて開く。コミットが現在のブランチの中にあれば、それより後のコミットを並べ替えたりまとめたりする窓になる。別のブランチのコミットなら、現在のブランチをその上に載せ替える窓になる。
- 「ひとつ前のコミットとまとめる（Squash）...」: そのコミットと親を 1 つにまとめる。いまの範囲の Squash（比較の相手を選ぶ手間がある）を、1 回の操作でできるようにする。
- どちらも窓を開くだけで、すぐには書き換えない。書き換えは Rebase の窓の「Rebase」と確認の窓のあとだけ。

### 6.2 git の動き

- 載せ替え先を `<コミット>` にした `git rebase -i <コミット>` は、`<コミット>..HEAD` を並べる（https://git-scm.com/docs/git-rebase ）。Terrapin の Rebase の窓は、この範囲を読んで行にする（コードを読んだ）。
- ひとつ前とまとめるのは、既存の `LogRebasePreset.squash(newestFirst: [コミット, 親])` で作れる。親を Pick、コミットを Squash にし、載せ替え先は親の親になる（コードを読んだ）。親が最初のコミット（親を持たない）のときは載せ替え先がないので作れない。`--root` は Terrapin の Rebase の窓では使っていない。
- 範囲の中にマージがあると、Rebase はそのマージを外して 1 本の履歴にする（4.2）。いまの窓はその数を「マージコミット N 件は一覧に含めていません」と出す。

### 6.3 危険と守り

- 書き換えはいまの Rebase の窓の守り（Push 済みの数と強制 Push の注意、確認の窓、競合の知らせ）をそのまま通る。
- 終わった Rebase は直前の操作として控えられ、Undo Last Operation で戻せる。
- 押せなくする場合: マージコミット、最初のコミット、親がマージのコミット。理由はツールチップに書く。現在のブランチに含まれないコミットでの「まとめる」は、窓を開いたときに既存の作り（`applied(to:)` の `missing`）が理由を出す。

### 6.4 足す場所（A 案）

絵: `log-a--light.png`、`log-a--dark.png`。

行のショートカットメニューの、いまの Squash と Reword の並び（`rebaseButtons`）の先頭に 2 つ足す。並びは上から「載せ替え先にして Rebase」「ひとつ前とまとめる」「ここまでを 1 つにまとめる」「メッセージを修正」。いまの項目の文と識別子は変えない。

### 6.5 状態管理

- `LogRebasePreset` に、指示のない（全部 Pick の）`onto(_ commit:)` と、`squashIntoParent(_ commit:, parent:)` を足す。親は読み込み済みの行から引き、無ければ押せなくする（git は動かさない）。
- `LogWindowModel.openRebase(_:)` は今のまま使う。

### 6.6 文言

| 日本語 | 英語 |
|---|---|
| このコミットを載せ替え先にして Rebase... | Rebase onto This Commit... |
| ひとつ前のコミットとまとめる（Squash）... | Squash into Previous Commit... |
| 最初のコミットとはまとめられません。 | Can’t squash into the first commit. |
| マージコミットはまとめられません。 | Merge commits can’t be squashed. |

### 6.7 画面テストの案

- `LogUITests` に 2 本足す。3 つのコミットのブランチで、真ん中の行の `ひとつ前のコミットとまとめる（Squash）...` を押すと Rebase の窓が開き、該当の行が Squash になっていること。Rebase すると `git rev-list --count main..HEAD` が 1 つ減ること。
- 別のブランチのコミットで `このコミットを載せ替え先にして Rebase...` を押すと、載せ替え先の欄にそのハッシュが入っていること。
- 既存の Reword と範囲の Squash には画面テストが見つからないので、同じ組に 1 本ずつ足すことも提案する（11 章の 7）。
- 足す識別子: `log-menu-rebase-onto`、`log-menu-squash-previous`。

### 6.8 実装で設計と違えた点

- 中核の関数の名前は `LogRebasePreset.onto(_:)`、`squashIntoParent(_:parent:)`、使えない理由を返す `squashIntoParentProblem(_:parent:)` にした。
- ひとつ前のコミットが読み込み済みの行に無い（絞り込みで抜けている、など）ときも押せなくし、ツールチップに「ひとつ前のコミットが、表示中の一覧にありません。」と出す。設計に文言が無かったので足した。親がマージのときは「マージコミットはまとめられません。」、そのコミットか親が最初のコミットのときは「最初のコミットとはまとめられません。」を出す。
- 押せるときのツールチップも 2 つ足した（何が開くかの説明）。
- 「このコミットを載せ替え先にして Rebase...」は押せなくしない。HEAD の行で押すと、Rebase の窓は「載せ替えるコミットはありません」と出す（既存の作り）。
- 既存の Reword と範囲の Squash の画面テストも足した（`testRewordFromHistory`、`testSquashRangeFromHistory`）。

---

## 7. 子のコミットへ移動（#52）

### 7.1 要件

- 選んだコミットの子（そのコミットを親に持つコミット）へ移る。親へ移る操作は詳細の欄の「親」のハッシュを押せば今もできる（コードを読んだ）。
- 子が 2 つ以上あるときは選ばせる。

### 7.2 git の動き

- git のコミットは親だけを持ち、子は持たない。`git rev-list --children` は、たどった範囲の中で子を並べる（https://git-scm.com/docs/git-rev-list ）。**試した**: 分かれ目のコミットでは子が 2 つ出た。
- 子は「どの範囲を見ているか」で変わる。ほかのブランチにある子はそのブランチもたどらないと見つからない。

### 7.3 探し方

- git を動かさず、履歴の窓が読み込み済みの行から、親にそのハッシュを持つ行を探す。履歴の窓は新しい順に読むので、子は必ず選んだ行より上にあり、読み込み済み。
- このため、見つかるのは「いま表示している範囲（ブランチの選択と絞り込み）の中の子」だけになる。文言で「表示中の範囲」と断る。範囲の外の子まで探すか（`git rev-list --children --all` を動かすか）は持ち主に決めてもらう（11 章の 5）。

### 7.4 危険と守り

読むだけで、何も書き換えない。

### 7.5 足す場所（A 案）

行のショートカットメニューの最後に「親のコミットへ移動」と「子のコミットへ移動」を足す。子が 2 つ以上ならサブメニューにして、ハッシュと 1 行目を並べる。子がなければ押せなくし、ツールチップに「表示中の範囲に子のコミットはありません」と書く。親が 2 つ（マージ）のときも同じくサブメニューにする。

キーの割り当ては、A 案では付けない（C 案は ⌘[ と ⌘] を付ける。11 章の 6）。

### 7.6 状態管理

- `LogWindowModel` に `children(of hash: String) -> [Commit]` を足す。`commits` を 1 回なめる。行が多い窓（数千行）でもメニューを開いたときだけ計算する。
- 移る処理は既存の `jump(to:)` を使う。

### 7.7 文言

| 日本語 | 英語 |
|---|---|
| 親のコミットへ移動 | Go to Parent Commit |
| 子のコミットへ移動 | Go to Child Commit |
| 表示中の範囲に子のコミットはありません | No child commit in the shown history |

### 7.8 画面テストの案

- `LogUITests` に 1 本足す。分かれ目のあるリポジトリで「すべてのブランチ」を選び、分かれ目の行で `子のコミットへ移動` のサブメニューに 2 つ出ること。1 つを選ぶと、その行が選ばれること（`log-row-<ハッシュ>` の選択の状態で確かめる）。
- 足す識別子: `log-menu-parent`、`log-menu-child`、`log-menu-child-<ハッシュ>`。

### 7.9 実装で設計と違えた点

持ち主の決定（詳細の欄に「子」の行を足し、キーは割り当てない）に従い、7.5 のショートカットメニューの項目は作らなかった。

- 詳細の欄の「親」の下に「子」の行を足した。子のハッシュを並べ、押すと既存の `jump(to:)` でそのコミットへ移る。子が無いときは「表示中の範囲に子のコミットはありません」と出す。子が 2 つ以上でもサブメニューにせず、親の行と同じく横に並べる。
- 「親のコミットへ移動」は足していない。親の行のハッシュを押せば今も移れる。
- 足した識別子は `log-detail-child-<ハッシュ>` と `log-detail-no-child`（設計の `log-menu-parent`・`log-menu-child`・`log-menu-child-<ハッシュ>` は作らない）。
- 子を探す処理は中核の `LogNavigation.children(of:in:)` にし、`LogWindowModel.children(of:)` から呼ぶ。
- 7.8 の画面テストでは選ばれたことを行の選択の状態ではなく、詳細の欄のメッセージ（`log-detail-message`）で確かめる。

---

## 8. Revision Graph の節からの切り替え（#44）

### 8.1 要件

- 節に手元のブランチが付いていれば、そのブランチへ切り替える。
- 節にリモートのブランチだけが付いていれば、それを追う手元のブランチを作って切り替える。
- いまの「ここへ Switch...」（ハッシュへ切り替え）は残す。

### 8.2 git の動き

- `git switch <名前>` は、その名前の手元のブランチがなくても、1 つのリモートにだけ同じ名前の追跡ブランチがあれば、それを追う手元のブランチを作って切り替える（`--guess`。既定で有効。https://git-scm.com/docs/git-switch ）。**試した**: `git switch feature/coupon` で手元のブランチができ、上流が `origin/feature/coupon` になった。
- `git switch origin/main` のようにリモートの追跡ブランチの名前をそのまま渡すと、git は断る（「a branch is expected, got remote branch」）。**試した**。だから Switch / Checkout の窓のリモートの扱い（手元の名前を決めてから作る）を使う。

### 8.3 危険と守り

5.3 と同じ。切り替えの確認は Switch / Checkout の窓に任せる。

### 8.4 足す場所（A 案）

行のショートカットメニューの「ここへ Switch...」の上に、節の参照ごとに項目を足す。

- 手元のブランチ: `ブランチ “<名前>” へ Switch...`
- リモートのブランチ: `“<名前>” から手元のブランチを作って Switch...`
- 現在のブランチは出さない。タグは出さない（タグへの切り替えはブランチから離れるので、いまの「ここへ Switch...」と同じになる）。

### 8.5 状態管理

- `SwitchWindowModel` に `preselect(id: String)` を足す。読み込みが終わったときに、その項目（`local:<名前>` または `remote:<名前>`）を選ぶ。項目が無ければ何も選ばず、理由を `hint` に出す。
- `AppDelegate` の `showSwitch(for:commit:)` に `ref:` を足す。Reflog（5 章）も同じ呼び方を使う。

### 8.6 文言

| 日本語 | 英語 |
|---|---|
| ブランチ “\(name)” へ Switch... | Switch to Branch “\(name)”... |
| “\(name)” から手元のブランチを作って Switch... | Create Local Branch from “\(name)” and Switch... |

### 8.7 画面テストの案

- `RevisionGraphUITests` に 1 本足す。`feature/payment` の付いた節で `ブランチ “feature/payment” へ Switch...` を押すと、Switch / Checkout の窓でそのブランチが選ばれていること。切り替えたあと `git symbolic-ref --short HEAD` が `feature/payment` になること。
- 既存の「ここへ Switch...」にも画面テストが見つからないので、同じ組で確かめる。
- 足す識別子: `revision-graph-menu-switch-branch-<名前>`、`revision-graph-menu-switch-remote-<名前>`。

### 8.8 実装で設計と違えた点

- 節に手元のブランチが 1 つでも付いていれば、リモートのブランチの項目は出さない（8.1 の「リモートのブランチだけが付いていれば」のとおり）。`origin/HEAD` のような別名も出さない。項目を作る処理は中核の `SwitchRefChoice.choices(for:)` にした。
- `preselect(id:)` で項目が見つからなかったときの `hint` は、いまの窓ではエラーが無いと出ない。エラーが無いときにも橙の 1 行（`switch-hint`）で出すようにした。
- 画面テストは手元のブランチの場合と、既存の「ここへ Switch...」の場合の 2 本。リモートのブランチの場合は中核のテストだけで、画面テストは無い。

---

## 9. 3 案の比較

### 9.1 案ごとの画面

| 項目 | A その場のメニューに足す | B 見える場所に置く | C まとめて整理する |
|---|---|---|---|
| 1 状態の一覧の削除 | 行のショートカットメニュー（`status-a`） | 下の帯に、選んだファイルへのボタン（Diff・Revert・削除）（`status-b`） | 行にチェックを付けて複数を選び、上の帯の「選んだ N 個」から実行（`status-c`） |
| 3 マージ戦略 | 畳んだ「詳しいオプション」に、git の名前のポップアップ 2 つ（`merge-a`） | オプションの節に「やり方」の行を常に出す（`merge-b`） | 「競合したときの扱い」をやりたいことの言葉で 4 択と 1 つのチェックにする（`merge-c`） |
| 4 マージを保つ | 既存の帯と同じ形の帯を 1 本足す（`rebase-a`） | マージがあるときだけ、下に「直線にする・マージを保つ」の切り替え（`rebase-b`） | 3 つの帯を「オプション」の節にまとめる（`rebase-c`） |
| 5・8 切り替え | 行のショートカットメニュー | Reflog の下に帯を足してボタン。Revision Graph は詳細の欄のボタンに足す | ショートカットメニューの「Switch」サブメニューにまとめる |
| 6 Rebase・まとめる | 行のショートカットメニューに 2 項目（`log-a`） | 詳細の欄の下に「このコミットを書き換える」のボタン 3 つ（`log-b`） | 「このコミットを書き換える」サブメニュー（`log-c`） |
| 7 子へ移動 | 行のショートカットメニュー | 詳細の欄の「親」の下に「子」の行（`log-b`） | 「移動」サブメニューと ⌘[・⌘] |

### 9.2 見比べ

| | A | B | C |
|---|---|---|---|
| 見つけやすさ | ○ いつものメニューの中 | ◎ 常に見える | ○ サブメニューの中で 1 段深い |
| 操作の手数 | ○ Control キーを押しながらクリック、1 項目 | ◎ 1 回のクリック | △ サブメニューを 1 段たどる |
| 安全 | ◎ 危ない戦略は畳み、選んだら橙の文 | △ 危ない戦略が常に見え、押しやすい | ◎ 結果の言葉で選ぶので取り違えにくい |
| 既存の画面との一貫性 | ◎ 今の窓の作り（メニュー、帯）のまま | ○ ボタンの帯は Revision Graph の詳細の欄と同じ形 | △ 既存のメニューと帯の並びを組み替える |
| 既存の画面テストへの影響 | ◎ 既存の項目の位置と識別子を変えない | ○ 足すだけ | △ 既存の項目がサブメニューに移り、`app.menuItems` で押すテストの手順が変わる |
| 作りやすさ | ◎ 項目と選択肢を足すだけ | ○ 帯と選択の連動が要る | △ 状態の一覧の複数選択は、差分の表示と選択の作りを変える |

### 9.3 おすすめ

おすすめは **A 案**。理由は 3 つある。

1. バッチ 1 はどれも、利用者がいま見ている行や節への追加の操作である。Terrapin の履歴・Reflog・Revision Graph・状態の一覧は、行への操作をすべてショートカットメニューに置いている。同じ場所に足せば、新しい置き場所を覚えなくてよい。
2. マージ戦略の `ours` と `theirs` は、確かめずに変更を捨てる。B 案のように常に見せると押しやすくなる。A 案は既定で畳み、選んだときだけ橙の文で結果を書く。
3. 既存の項目の並びと識別子を変えないので、Mac で通っている画面テストの前提を壊さない。C 案は整理としては分かりやすいが、既存のメニューを組み替える分だけ確かめる範囲が広がる。

A 案に足すとよい他の案の部品は次の 2 つ（どちらも持ち主に決めてもらう。11 章の 4 と 6）。

- B 案の詳細の欄の「子」の行。見るだけで子が分かり、作りも小さい。
- C 案の Merge の選択肢の言葉（「競合した箇所は、feature/coupon の内容にする」）。A 案のポップアップの項目の説明に使える。

---

## 10. バッチ 1 に共通すること

- `MenuAction` に足す case はない。どれも Terrapin の窓の中の操作で、Finder のメニューは変えない。
- 画面の言葉は 11 言語（`docs/LOCALIZATION.md`）。足す日本語の文字列には、全部の言語の訳を String Catalog に足す。この文書では日本語と英語だけを書いた。操作の名前（Merge、Rebase、Switch など）は今どおり英語のままにする。
- どの追加も自分から通信しない。
- 書き込みはすべて今の順番待ち（`queue.write`）を通す。
- 作る順は 1・5・8（窓を開くだけ、または既存の窓に渡すだけ）、6・7（履歴）、3・4（中核の引数とテストが要る）をすすめる。

---

## 11. 持ち主に決めてもらう点

| 番号 | 決めること | 選択肢 | おすすめ |
|---|---|---|---|
| 1 | 案 | A・B・C | A |
| 2 | #47（Cleanup のサブモジュール）の扱い | Issue の印を付けて終える／確認の窓の文にサブモジュールの中も含むことを足す | 印を付け、文も足す |
| 3 | マージ戦略で出すもの | 3.1 の 4 つの戦略と 6 つのオプション／`ours`・`theirs` と `ignore-space-change` だけ | 3.1 のとおり |
| 4 | Merge の選択肢の言葉 | git の名前（A 案の絵）／やりたいことの言葉（C 案の絵） | git の名前に、C 案の言葉を説明として添える |
| 5 | 子のコミットを探す範囲 | 表示中の範囲だけ（git を動かさない）／すべての参照（`rev-list --children --all`） | 表示中の範囲だけ |
| 6 | 親・子への移動にキーを割り当てるか、詳細の欄に「子」の行を足すか | キーなし・行なし／⌘[・⌘]／「子」の行を足す | 「子」の行を足し、キーは付けない |
| 7 | 既存の Reword・範囲の Squash・Revision Graph の「ここへ Switch...」に画面テストを足すか | バッチ 1 で足す／足さない | バッチ 1 で足す |
| 8 | マージを保つときに行の扱い（Drop・Reword）を変えられるようにするか | できなくする（この文書）／`label`・`merge` の行を扱う一覧を作る | できなくする |
| 9 | `rebase.rebaseMerges` の設定があるとき、画面の初めの値に使うか | 使う（`--update-refs` と同じ）／使わず、いつも切りから始める | 使う |

---

## 12. 未確認の点

1. git の動きは手元の git 2.43.0 でだけ試した。Mac の実行機の git（2.56 系）と、macOS 付属の git（2.39 系）では試していない。特に、`-s ours` と `--ff-only` を合わせたときにマージコミットを作る動き（3.2）が新しい git でも同じかは確かめていない。
   - 実装のときに確かめた: 2.39.5 でも同じ動きだった。2.56 系では試していないが、戦略の表（`NO_FAST_FORWARD`）は master でも同じ（3.8）。
2. `git merge-tree` の `-X` が、どの git から使えるか。公式の文書に載ったのは 2.50.0 からで、手元の 2.43.0 では受け付けた。古い git で失敗したときは見込みを出さない作りにする。
   - 実装のときに確かめた: 2.43.0 から（リリースノート）。2.39.5 では失敗した（3.8）。
3. `--no-rebase-merges` が使える git のバージョン。公式の文書に載っていることだけを確かめた。
   - 実装のときに確かめた: 2.39 でも受け付ける。文書に書かれたのと、設定 `rebase.rebaseMerges` が入ったのは 2.41.0 から（4.8）。
4. `--rebase-merges` の Rebase を Undo Last Operation で戻せるか。控えの作りから戻せるはずだが、試していない。
   - 実装のときに確かめた: 戻せた（中核のテスト。4.9）。
5. 切り替えのあと、元のブランチへ戻れば Undo Last Operation がまた使えるか（5.3）。コードを読んだだけで、試していない。
6. 状態の一覧から「Git から削除」の窓を開いたとき、窓を閉じたことを状態の一覧に伝える方法。いまの `showRemove` は閉じたことを呼び出し元に返さない（コードを読んだ）。窓の作りを少し変える必要があるかは、実装のときに確かめる。
7. 絵の窓の色は macOS の標準の色に近い値で、実機の色そのものではない。文字は実機と違う書体で描いたので、実機では文字の幅が少し違う。英語の絵は描いていない。英語ではショートカットメニューの項目と Merge の選択肢の幅が変わる。
8. Issue #67 の一覧のチェックは PR #65 で入ったもの（0 章）を反映していない。ほかの項目にも同じことがあるかは調べていない。
