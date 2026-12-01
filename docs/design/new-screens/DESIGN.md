# 新しい画面 3 つの設計書とデザイン案

対象は Issue #86（取り込み済みのブランチの掃除）、#88（git が動かすフックの一覧）、#89（直前の操作を取り消す）の 3 つ。持ち主が 3 つとも承認した（決めたことは「持ち主の決定」の節）。3 つとも実装した。設計と違えた点は、それぞれの章の最後の節に書いた。

絵はこのフォルダにあり、承認した A 案のものだけを入れた（`hooks-a--*.png`、`cleanup-a--*.png`、`cleanup-a-done--*.png`、`undo-a--*.png`）。B 案と C 案の絵と、絵の元の HTML は入れていない。絵の色・文字の大きさ・余白・角丸は `design-system/tokens.json` から読んで描いた。窓の地の色やボタンの色は macOS の標準の色に近い値を置いた（トークンにない値。実機の色とは少し違う）。

## この文書の読み方

- **試した** と書いた事実は手元の git 2.43.0 で、使い捨てのリポジトリを作って確かめた。
- URL を添えた事実は git の公式の文書（https://git-scm.com/docs/ ）で 2026-11-30 に確かめた。
- **未確認** と書いた点は最後の「未確認の点」にまとめた。

## 持ち主の決定（2026-11-30）

| 決めること | 決めた中身 |
|---|---|
| 案 | 3 画面とも A 案 |
| 作る順 | #88、#86、#89 の順 |
| #86 の初めのチェック | 確実に取り込み済みのブランチだけに入れる |
| 控えたコミットの残し方 | `refs/terrapin/undo/` に結ぶ |
| 取り消しの取り消し（やり直し） | 入れない |
| 「直前の操作を取り消す」のキーの割り当て | 入れない |

| 画面 | 状態 |
|---|---|
| #88 git のフックの一覧 | 実装した（2 章。設計と違えた点は 2.7） |
| #86 ブランチの掃除 | 実装した（1 章。設計と違えた点は 1.7） |
| #89 Undo | 実装した（3 章。設計と違えた点は 3.7） |

## 3 画面のおすすめ

| 画面 | 新しい窓か | おすすめ | 理由 |
|---|---|---|---|
| #86 ブランチの掃除 | 新しい窓 | A 案（一覧と確認を 1 枚にした専用の窓） | 既存の Cleanup の窓と同じ型で、消す前の一覧と、消したあとの戻し方を 1 か所で見せられる |
| #88 git のフックの一覧 | 既存のタブに足す | A 案（「フック」のタブに節を 1 つ足す） | 読むだけの小さな追加で済み、Terrapin のフックと並べて違いが分かる |
| #89 Undo | 新しい窓 | A 案（直前の 1 件を確かめる窓） | Issue の求め（取り消す前に何が戻るかを見せる）をいちばん少ない部品で満たし、順番を飛ばした取り消しを画面の作りで防げる |

---

## 1. 取り込み済みのブランチの掃除（#86）

状態: 実装した（設計と違えた点は 1.7）。

新しい窓にする。既存の Browse All Refs に足す案（B 案）も作ったが、すすめない（理由は 1.6）。

### 1.1 要件

#### できること

- 手元のブランチのうち、選んだ取り込み先（既定は現在のブランチの上流。なければ `origin/HEAD` の指す先）から辿れるものを「消せるブランチ」として並べる。
- 上流がリモートで消えたブランチ（`[gone]`）も、設定を入れれば候補に出す。
- 候補を選んで、まとめて消す。消す前に確認の窓を出す。
- 消したあと、ブランチごとに「削除する前の先端」のハッシュを見せ、「元に戻す」で作り直せる。

#### しないこと

- リモートのブランチは消さない。
- 窓を開いただけでは通信しない。`[gone]` は最後の Fetch の時点の情報なので、その旨を窓に書く。最新にするには既存の Fetch の窓（prune つき）を使ってもらう。
- 現在のブランチ、別の作業ツリーで使用中のブランチ、取り込み先そのものを上流にしているブランチ（`main` など）は候補に出さない。「候補から外したもの」に理由つきで並べる。

#### 安全の決まり

- 消すのは確認の窓で「削除」を押したあとだけ。確認の窓には消すブランチの名前を全部出す。
- 消す直前に、順番待ち（`queue.write`）の中で先端のハッシュを読み直す。一覧を作ったときと違っていたら、そのブランチは消さずに「一覧を作ったあとに動きました」と知らせる。
- 消す前に、名前・先端の完全なハッシュ・上流の設定（`branch.<名前>.remote` と `.merge`）を控える。git はブランチを消すと、そのブランチの reflog と上流の設定も消す（**試した**）。控えがないと、名前と先端を対にして戻せない。
- 取り込み先から辿れないブランチ（squash で取り込まれた可能性があるもの）は、初めはチェックを入れない。選んで消すときは既存の「マージされていません。強制的に削除しますか？」と同じ 2 段目の確認を出す。
- 1 個ずつ消し、結果を 1 個ずつ記録する。`git branch -d a b` は、b で失敗しても a は消えたままになる（**試した**）。

### 1.2 git の事実

- `git branch --merged [<commit>]` は、先端がそのコミットから辿れるブランチだけを並べる（https://git-scm.com/docs/git-branch ）。`git for-each-ref --merged=<commit>` も同じ絞り込みができる（https://git-scm.com/docs/git-for-each-ref ）。**試した**。
- `for-each-ref` の `%(upstream:track)` は、上流の参照が見つからないときに `[gone]` を出す（同じ文書）。**試した**: リモートでブランチを消して `git fetch --prune` したあと、`[gone]` になった。
- `%(worktreepath)` は、そのブランチを使っている作業ツリーのパスを出す（同じ文書）。**試した**: 別の作業ツリーで使っているブランチは、`git branch -D` でも消せなかった。
- squash で取り込まれたブランチは、`--merged` に出ない（**試した**）。取り込み先にあるのは中身をまとめた別のコミットで、ブランチの先端そのものではないため。
- `git branch -d` が消してよいと判断する基準は「上流のブランチに取り込み済み。上流がなければ HEAD に取り込み済み」（https://git-scm.com/docs/git-branch ）。この基準はこの窓の「取り込み先から辿れる」とは違う。**試した**: squash で取り込まれたブランチでも、上流の追跡ブランチと同じ位置なら `-d` で消えた（警告つき）。
- Git 2.56 の文書には `git branch --delete-merged <pattern>` と `--dry-run` がある（同じ文書）。こちらの基準も「設定された上流から先端が辿れること」で、古い git では使えない。Terrapin は一覧を自分で作る。
- 消したブランチのコミットは、どの参照からも reflog からも辿れなくなると、`git gc` が 2 週間の猶予（`gc.pruneExpire`）のあとで消しうる（https://git-scm.com/docs/git-gc ）。HEAD の reflog に残っていれば、その記録が消えるまでは残る（`gc.reflogExpire` は 90 日、辿れないものは 30 日。https://git-scm.com/docs/git-reflog ）。
- squash の見分け方（C 案で使う）: ブランチの中身を 1 個にまとめた仮のコミットを `git commit-tree` で作り、`git cherry <取り込み先> <仮のコミット>` が `-` を返せば、同じ中身のコミットが取り込み先にある。**試した**（`commit-tree` と `cherry` を組み合わせた手順で、公式の文書には載っていない）。仮のコミットはどの参照にも結ばないが、オブジェクトは 1 個増える。

### 1.3 画面の構成（A 案）

絵: `cleanup-a--light.png`、`cleanup-a--dark.png`、`cleanup-a--en-light.png`、消したあとは `cleanup-a-done--light.png`。

上から順に次のものを置く。

1. 見出し（`HistoryHeader` と同じ形）。題は `Clean Up Branches — <リポジトリ名>`。
2. 条件の行。取り込み先を選ぶポップアップ、「上流が消えたブランチも候補にする」のチェック、読み直すボタン。
3. 「消せるブランチ（N 個）」の表。列はチェック・名前・先端・理由・最後のコミット。行を選ぶと、要確認のブランチでは下に説明と「Log で見る」「取り込み先との差分」が出る。
4. 「候補から外したもの（N 個）」。チェックは押せない。理由を右に書く。現在のブランチには HEAD の黄のラベルを付ける。
5. 下の帯。左に戻し方の説明、右に「閉じる」と「選んだ N 個を削除…」。

消したあとは、同じ窓の中身が結果に替わる。ブランチごとに削除する前の先端（完全なハッシュ）と「元に戻す」、下に「すべて元に戻す」「一覧をコピー」。

入口は 3 つ。Finder のショートカットメニューの「参照」の並びに `Clean Up Branches...`、Browse All Refs の上の帯にボタン、メニューバーのアイコンの、リポジトリごとの操作の一覧。

### 1.4 部品・状態・データ

置き場所は既存の命名に合わせる。

| ファイル | 中身 |
|---|---|
| `Packages/TerrapinCore/Sources/TerrapinCore/Refs/BranchCleanup.swift` | 候補を作る処理（`HistoryOperations` の拡張）と、`for-each-ref` の出力の解析 |
| `Packages/TerrapinCore/Sources/TerrapinCore/History/OperationJournal.swift` | 操作の控え（#89 と共用。先に #86 で「ブランチの削除」だけ入れる） |
| `App/Sources/UI/Refs/BranchCleanupWindow.swift` | `BranchCleanupModel`（`@Observable`）と `BranchCleanupView` |
| `App/Sources/AppDelegate+Refs.swift` | `showBranchCleanup(for:)`。キーは `branch-cleanup:<root>`、ログは `branch-cleanup window opened` |
| `Packages/TerrapinIPC/Sources/TerrapinIPC/MenuModel.swift` | `MenuAction` の**末尾**に `branchCleanup = "branch-cleanup"` |

データの形は次のとおり。

```swift
public struct BranchCleanupCandidate: Equatable, Sendable {
    public enum Verdict: Equatable, Sendable {
        case merged                 // 取り込み先から辿れる
        case upstreamGone           // 上流が消えた。取り込み先からは辿れない（要確認）
        case skipped(SkipReason)    // 候補から外した
    }
    public enum SkipReason: Equatable, Sendable {
        case current, checkedOutElsewhere(path: String), tracksBase, notMerged(ahead: Int)
    }
    public let name: String
    public let hash: String              // 完全なハッシュ
    public let upstream: String?
    public let upstreamIsGone: Bool
    public let lastCommitDate: Date
    public let verdict: Verdict
}
```

読み取りは 2 回の git で済む。`for-each-ref --format=...%(refname)%00%(objectname)%00%(upstream:short)%00%(upstream:track)%00%(HEAD)%00%(worktreepath)%00%(committerdate:unix) refs/heads` で全部のブランチを読み、`for-each-ref --merged=<取り込み先> --format=%(refname) refs/heads` で辿れるものの名前を読む。どちらも `readOnly: true`。区切りは NUL にする（既存の `NULSeparatedRecords` を使う）。

消すときは `queue.write` の中で、1 個ずつ次の順に進める。

1. `rev-parse --verify refs/heads/<名前>` が控えたハッシュと同じかを確かめる。
2. `merged` のものは `merge-base --is-ancestor <ハッシュ> <取り込み先>` をもう一度確かめる。
3. 控えを書く（`OperationJournal`）。
4. `git branch -D --end-of-options <名前>` で消す。`-d` を使わないのは、git の基準（上流に取り込み済みか）とこの窓の基準が違い、取り込み先には入っているのに `-d` が断る場合があるため。安全は 1 と 2 と確認の窓で保つ。

画面の状態は `BranchCleanupModel` が持つ。`base`（取り込み先）、`includeGone`、`candidates`、`checked: Set<String>`、`phase`（`.listing` / `.deleting` / `.done([DeletedBranch])`）、`errorText`。

### 1.5 足す識別子とテスト

足す識別子は次のとおり。`branch-cleanup-base`、`branch-cleanup-include-gone`、`branch-cleanup-reload`、`branch-cleanup-row-<名前>`、`branch-cleanup-check-<名前>`、`branch-cleanup-reason-<名前>`、`branch-cleanup-skipped-<名前>`、`branch-cleanup-delete`、`branch-cleanup-close`、`branch-cleanup-result-<名前>`、`branch-cleanup-restore-<名前>`、`branch-cleanup-restore-all`。Browse All Refs に足すボタンは `ref-browser-cleanup`。

テストは次のものを書く。

- `BranchCleanupTests.swift`（TerrapinCore）。解析の単体テストと、使い捨てのリポジトリでの統合テスト。場面は、ふつうのマージ、squash、上流が消えた、現在のブランチ、別の作業ツリー、取り込み先を上流にしているブランチ、一覧のあとで先端が動いた場合。確かめるのは `rev-parse` と `for-each-ref` の結果で、git の出力の文面には頼らない。
- `OperationJournalTests.swift`。控えの読み書きと、消してから戻すと名前・ハッシュ・上流の設定が元どおりになること。
- `UITests/BranchCleanupUITests.swift`。`--ui-test --action branch-cleanup` で開き、候補が出ること、選んで消せること、消したあとに「元に戻す」で戻ること、現在のブランチが選べないこと。

### 1.6 3 案の比較

| | A 専用の窓（一覧と確認を 1 枚） | B Browse All Refs に分類を足す | C 左に候補・右に判断の材料 |
|---|---|---|---|
| 見通しのよさ | ◎ 消せるものと外したものが 1 枚で分かる | ○ いつもの一覧の中で見える。外した理由は出せない | ◎ 1 個ずつ根拠まで見える |
| 操作の手数 | ◎ 開く、確かめる、消す | ○ 分類を選ぶ、選ぶ、消す | △ 1 個ずつ見ると多い |
| 安全 | ○ 要確認は初めは外し、説明と Log への道を出す | △ 行の選び方（1 行選択）にチェックが混ざり、消したあとの結果の置き場がない | ◎ squash まで見分ける |
| 作りやすさ | ○ 窓 1 つと読み取り 2 回 | △ 既存の一覧と、その画面操作のテストの前提に手を入れる | △ ブランチごとに追加の git が要り、遅くなりうる |
| 既存の画面との一貫性 | ◎ Cleanup の窓と同じ型（条件、消える予定のもの、下に実行） | ◎ 既存の窓そのもの | ○ Log や Browse All Refs の左右の分け方に近い |

おすすめは **A 案**。掃除は「まとめて確かめて、まとめて消す」作業で、Cleanup の窓という手本がすでにある。B 案は窓を増やさずに済むが、Browse All Refs の一覧は 1 行を選んでショートカットメニューで操作する作りで、チェックの列と結果の表示を足すと既存の動きと混ざる。C 案の squash の見分けは安全に効くので、A 案の「要確認」の説明の中に、あとから足せる（1 個を選んだときだけ調べればよい）。

### 1.7 実装で設計と違えた点

- 控えは 1 回の実行で 1 件にした。#89 が掃除 1 回を直前の操作として扱えるようにするためである。そのため `RefChange` に `undoneAt` を足し、控えの参照は `refs/terrapin/undo/<控えの名前>/<番号>` にした。
- いま `OperationRecord.Kind` にあるのは `branchDelete` だけである。ほかの種類は #89 で足す。
- 上流が消えたかどうかは `%(upstream:track)` の `[gone]` で見ず、上流の参照が手元にあるかで決める。`[gone]` の文面は表示の言語で変わる。
- 読み取りは 2 回では済まない。取り込まれていないコミットの数は、候補から外すブランチごとに `git rev-list --count` で数える。mirror のリモートの設定も読む。
- `SkipReason` に `isBase` を足した。手元のブランチを取り込み先に選んだとき、そのブランチ自身に付ける。
- 先端が動いていたブランチと、取り込み先から辿れなくなったブランチは、消さずに飛ばして次へ進む。git が失敗したときはそこで止める。1 個も消せなかったときは、結果に替えず一覧に戻して理由を出す。
- mirror のリモートがあるリポジトリでは、控えのコミットを参照に結ばない。Push で送られてしまうためである。この場合、窓の「あとで元に戻せます」の文を、約 2 週間あとは元に戻せないことがある、という注意に替える。控えの参照が残っているのに mirror のリモートがあるときは、Terrapin の Push を止める（`docs/DESIGN.md` の 20.4）。
- 英語の「元に戻す」は Restore にした。既存の鍵「元に戻す」の英語は Revert なので、文脈つきの鍵 `元に戻す||ブランチ` に分けた。現在のブランチの理由は既存の鍵を使ったので、英語は絵の「Current branch」ではなく「Current Branch」である。
- 「上流が消えたかどうかは最後の Fetch の時点の情報」という説明は、チェック「上流が消えたブランチも候補にする」のツールチップに入れた。絵に置き場所がないためである。
- 戻した行はボタンの代わりに「元に戻しました」と出す。失敗したブランチと飛ばしたブランチがあれば、結果の下に理由を出す。
- 「取り込み先との差分」は取り込み先からブランチへの差分を開く。「Log で見る」はそのブランチの履歴を開く。
- 消したあとの窓に、候補の一覧へ戻るボタンはない。続けて掃除するには窓を開き直す。
- 1.5 の識別子に加えて、`branch-cleanup-check-all`、`branch-cleanup-skipped-check-<名前>`、`branch-cleanup-restored-<名前>`、`branch-cleanup-review-text`、`branch-cleanup-review-log`、`branch-cleanup-review-diff`、`branch-cleanup-done`、`branch-cleanup-copy`、`branch-cleanup-journal-location`、`branch-cleanup-footnote`、`branch-cleanup-mirror-notice`、`branch-cleanup-notice`、`branch-cleanup-error` などを足した。名前を含む識別子は 128 文字を超えないよう、長い名前を途中で切ってハッシュを付ける。
- Log の行に出す参照の印（`--decorate=full`）は変えていない。git 2.43.0 では `refs/terrapin/` の参照は出なかった。Mac 付属の git では確かめていない。

---

## 2. git が自動で動かすフックの一覧（#88）

状態: 実装した（設計と違えた点は 2.7）。

既存の画面への追加で済む。設定の「フック」のタブに節を 1 つ足す。

### 2.1 要件

#### できること

- リポジトリを 1 つ選ぶと、そのリポジトリで git 自身が動かすフックを並べる。
- フックごとに、名前、いつ動くか、状態（実行される・実行権がなく無視される・見本）を見せる。
- フックの置き場所（`.git/hooks` か、`core.hooksPath` の指す先か）と、その設定がどの範囲（リポジトリ・利用者・システム）に書かれているかを見せる。
- 「Finder で表示」で置き場所を開く。

#### しないこと

- フックを足さない、消さない、書き換えない、実行権を変えない。読むだけ。
- フックの中身を画面に出さない（長く、秘密が書かれていることがある）。
- フックを実行しない。一覧を作るために動かす git は、プログラムを動かさないものだけにする（2.2）。

#### 安全の決まり

- リポジトリの設定（local）に書かれたフックは、置いた人が自由に書ける（zip で受け取ったリポジトリなど）。範囲が「リポジトリ」のものは、そうと分かるように書く。6.4 の `RepositoryConfigGuard` と同じ考え。
- この一覧は、利用者がタブを開いてリポジトリを選んだときにだけ作る。自動の読み取りには足さない。

### 2.2 git の事実

- フックは `$GIT_DIR/hooks` に置く。`core.hooksPath` を設定すると、置き場所がその先に替わる（https://git-scm.com/docs/githooks ）。**試した**: `core.hooksPath` を別のフォルダにすると、`.git/hooks/pre-commit` は動かなかった。`git rev-parse --git-path hooks` は替わった先を返した。
- 実行権のないフックは無視される（同じ文書）。**試した**: 実行権のない `pre-commit` は動かず、コミットは通り、git は「無視した」という案内を出した（`advice.ignoredHook`。https://git-scm.com/docs/git-config ）。
- 文書に載っているフックは 28 種類（同じ文書）。手元の操作で動くものは `pre-commit`、`pre-merge-commit`、`prepare-commit-msg`、`commit-msg`、`post-commit`、`pre-rebase`、`post-checkout`、`post-merge`、`pre-push`、`post-rewrite`、`reference-transaction`、`applypatch-msg`、`pre-applypatch`、`post-applypatch`、`pre-auto-gc`、`post-index-change`、`fsmonitor-watchman`、`sendemail-validate` と、`p4-` で始まる 4 つ。`pre-receive`、`update`、`proc-receive`、`post-receive`、`post-update`、`push-to-checkout` は、Push を受け取る側で動く。
- `--no-verify` で飛ばせるのは `pre-commit`、`commit-msg`、`pre-merge-commit`（同じ文書）。`prepare-commit-msg` は飛ばせない。
- `git init` は見本のファイル（`*.sample`）を置く。**試した**: 2.43.0 では 14 個だった。`.sample` の付いた名前はフックの名前と違うので動かない。
- 新しい git には `git hook list [-z] [--show-scope] <フック名>` があり、設定で書いたフック（`hook.<名前>.command` と `hook.<名前>.event`）も含めて、その出来事で動くものを並べる。設定で書いたものが先、置き場所のものが最後に動く。1 つもなければ終了コード 1（https://git-scm.com/docs/git-hook ）。`hook.<名前>.command` には、実行ファイルのパスのほかにシェルの 1 行も書ける（同じ文書）。
- 手元の 2.43.0 の `git hook` には `run` しかなく、`list` は「unknown subcommand」で失敗した（**試した**）。

### 2.3 画面の構成（A 案）

絵: `hooks-a--light.png`、`hooks-a--dark.png`、`hooks-a--en-light.png`。

「登録したフック」と説明の節はそのまま残し、その下に「git が動かすフック」の節を足す。

1. リポジトリを選ぶ行。一覧は「高速化」のタブと同じ、監視中のリポジトリ。
2. 場所の行。`.git/hooks` か、`core.hooksPath` の値と範囲。右に「Finder で表示」。
3. フックの行。丸の色と文で状態を書く。緑は「実行されます」、橙は「実行権がないので、git は無視します」。右にいつ動くかを書く。
4. 見本の行。「見本のファイル（.sample）が N 個あります。見本は実行されません。」と 1 行にまとめる。
5. Push を受け取る側のフックと、git の知らない名前のファイルは、あれば「手元の操作では動きません」として灰色の行にする。
6. 説明の節。読むだけであること、`--no-verify` で飛ばせるものを書く。

`core.hooksPath` があるときは、場所の行の下に「`.git/hooks` のフックは使われません」と書く。Git 2.54 以降で設定のフックがあるときは、行に「設定（リポジトリ）」「設定（利用者）」のように出どころを添える。

### 2.4 部品・状態・データ

| ファイル | 中身 |
|---|---|
| `Packages/TerrapinCore/Sources/TerrapinCore/Config/GitHooksInventory.swift` | 置き場所を決め、フォルダを読み、分類する |
| `App/Sources/Settings/GitHooksSection.swift` | `GitHooksSectionModel`（`@Observable`）と節の View。`HooksSettingsTab` から呼ぶ |
| `Packages/TerrapinCore/Sources/TerrapinCore/Config/GitVersion.swift` | `GitFeature` に `hookList`（2.54）を足す |

```swift
public struct GitHookEntry: Equatable, Sendable {
    public enum State: Equatable, Sendable { case runs, notExecutable, sample, serverSide, unknownName }
    public enum Source: Equatable, Sendable { case hooksDirectory, config(scope: String, friendlyName: String) }
    public let event: String        // pre-commit など。見本と知らない名前ではファイル名
    public let path: String?        // 置き場所のファイル。設定のフックでは nil
    public let state: State
    public let source: Source
}
public struct GitHooksInventory: Equatable, Sendable {
    public let directory: String            // 絶対パス
    public let hooksPathScope: String?      // core.hooksPath の範囲。設定がなければ nil
    public let entries: [GitHookEntry]
    public let sampleCount: Int
}
```

読む順は次のとおり。

1. `git rev-parse --path-format=absolute --git-path hooks`（置き場所。古い git では相対のパスを自分で絶対にする。`GitFeature.revParsePathFormat` がある）。
2. `git config --show-scope --get core.hooksPath`（範囲）。
3. `FileManager` でフォルダを読み、名前と実行権で分類する。git は動かさない。
4. Git 2.54 以降では、`git config --show-scope -z --get-regexp '^hook\.'` で設定のフックを読む。`git hook list` はここでは使わない（一覧を出すだけでも、リポジトリの設定に書かれたものを動かさないことを、まだ確かめられていないため）。

`rev-parse` と `git config` は何も動かさないことを、6.4 で確かめてある。

### 2.5 足す識別子とテスト

足す識別子は次のとおり。`settings-githook-repository`、`settings-githook-location`、`settings-githook-reveal`、`settings-githook-row-<名前>`、`settings-githook-state-<名前>`、`settings-githook-samples`、`settings-githook-empty`、`settings-githook-error`。

テストは次のものを書く。

- `GitHooksInventoryTests.swift`。使い捨てのリポジトリで、実行権あり・なし・見本・`core.hooksPath`（相対と絶対）・受け取る側のフック・知らない名前を作り、分類を確かめる。あわせて、一覧を作っても印のファイルを作るフックが動かないことを確かめる（6.4 のテストと同じやり方）。
- `SettingsUITests.swift` に 1 本。フックのタブでリポジトリを選ぶと行が出て、実行権のないフックに「無視」の文が出ること。既存の `settings-hook-*` の識別子と動きは変えない。

### 2.6 3 案の比較

| | A タブに節を足す | B 「動く順番」の表に替える | C Commit の画面で見せる |
|---|---|---|---|
| 見通しのよさ | ○ Terrapin のフックと並ぶ | ◎ コミットで何がどの順に動くかが 1 つの表になる | ◎ 失敗したその場で分かる |
| 操作の手数 | ○ 設定を開いてタブを選ぶ | ○ 同じ。切り替えが 1 つ増える | ◎ 失敗の表示から 1 回 |
| 安全 | ◎ 読むだけ | ◎ 読むだけ | ○ 読むだけ。ただし失敗の原因を「フック」と言い切る判定が要る |
| 作りやすさ | ◎ 節 1 つ | △ 登録の一覧の見せ方を作り替える | △ Commit の窓と、失敗の読み分けに手を入れる |
| 既存の画面との一貫性 | ◎ 今のタブの形のまま | △ 今のタブの形が変わる | ○ 既存の失敗の表示に足す |

おすすめは **A 案**。Issue の見立て（作る大きさは小、危険は小、新しい画面は要らない）のとおりに収まる。困りごと（コミットが失敗する理由がフックだと気づけない）にいちばん効くのは C 案なので、A 案の一覧の処理（`GitHooksInventory`）をそのまま使い、Commit の失敗の表示に「フックを見る」を足すのを 2 段目として提案する。B 案の「動く順番」は分かりやすいが、Terrapin のフックと git のフックの前後を言い切るには、Commit の窓の中の呼ぶ順をもう一度確かめる必要がある。

B 案と C 案の絵は、このフォルダには入れていない。

### 2.7 実装で設計と違えた点

- `GitFeature` に足した名前は `hookList` ではなく、`configuredHooks`（2.54）と `hookEventSwitch`（2.55）にした。`git hook list` は使わず、設定に書かれたフックを読むだけなので、読む対象の名前を付けた。
- 状態に `disabledByConfig` を足した。`hook.<名前>.enabled=false`（2.54）と `hook.<出来事>.enabled=false`（2.55）で止められたフックを「実行されます」と書かないためである。見本は行にせず数だけを持つので、`sample` の状態は作っていない。
- `GitHooksInventory` に `directoryExists`（置き場所のフォルダがあるか）と `hooksPathValue`（設定に書かれた値）を足した。
- 置き場所にあるフォルダ、名前が点で始まるファイル（`.DS_Store` など）、行き先のないリンクは行にしない。git はどれも実行しない。
- 古い git のために相対のパスを自分で絶対にする処理は作っていない。`--path-format=absolute` は 2.31 からあり、Terrapin が前提にする git は 2.36 以降である。
- タブを開くと、先頭のリポジトリを選んだ状態で一覧を読む（絵と同じ）。読み取りは `git rev-parse`・`git config`・`git version` とフォルダの読み取りだけで、プログラムを動かさない。
- 2.5 の識別子に加えて、`settings-githook-hookspath`（`core.hooksPath` の注記）と `settings-githook-description`（説明の文）を足した。設定のフックの行の識別子は `settings-githook-row-<出来事>-<名前>`。
- 絵の「登録したフック」の節は既存の画面のままにした。絵では「削除」が文字のボタンだが、既存の画面ではアイコンのボタンである。説明の文も既存のままである。
- 「いつ動くか」の文は手元の操作で動く 22 種類のすべてに付けた。`fsmonitor-watchman` には「core.fsmonitor で指定したとき」と書く（置いただけでは動かないため）。

---

## 3. 直前の操作を取り消す（#89）

状態: 実装した（設計と違えた点は 3.7）。

新しい窓にする（戻す内容を確かめる窓）。Reflog の窓に足す案（C 案）も作ったが、すすめない。

### 3.1 要件

#### できること

- Terrapin の画面で行った直前の操作を、行う前の状態に戻す。
- 取り消す前に、何が戻り、何が戻らないかを窓で見せる。
- いまコミットしていない変更があるときは、先に Stash に退避してから取り消す（既定）。

#### 取り消せる操作（1 段目）

| 操作 | 控えるもの | 戻し方 |
|---|---|---|
| Commit（Amend を含む） | 前の HEAD | `git reset --soft <前>`。変更は索引に残る |
| Reset（Soft・Mixed・Hard・Keep） | 前の HEAD、索引と作業フォルダの控え | `git reset --hard <前>` のあと、控えを `git stash apply --index` で戻す |
| Merge（早送りを含む。終わったもの） | 前の HEAD | `git reset --hard <前>` |
| Rebase（終わったもの） | 動いたブランチすべての前の位置 | 現在のブランチは `git reset --hard <前>`、ほかは `git update-ref <参照> <前> <いま>` |
| ブランチの削除 | 名前、先端、上流の設定 | `git branch <名前> <先端>` と上流の設定 |
| Stash の破棄（Drop） | Stash のコミットとメッセージ | `git stash store -m <メッセージ> <コミット>` |

#### 取り消せない操作

- Push、リモートのブランチやタグの削除。相手のリポジトリを変えたあとなので、手元だけ戻しても元どおりにならない。
- Fetch。取り消す意味のある変化がない。Pull は手元を動かした部分（Merge か Rebase）だけを取り消せる。
- Clean up の「完全に削除する」。ゴミ箱に入れた分は Finder で戻す。
- 途中で止まっている Merge や Rebase。こちらは既存の「中止（Abort）」を使う。
- Finder やターミナルで行った操作。Terrapin は控えを取っていない。

#### 安全の決まり

- 取り消せるのは、**控えた「操作のあと」の位置と、いまの位置が同じとき**だけ。1 つでも違えば取り消さず、「この操作のあとに別の変更がありました」と知らせて Reflog を案内する。ブランチの付け替えは `git update-ref <参照> <新> <旧>` で行い、位置が違えば git の側で失敗させる。
- 取り消しが作業フォルダを書き換える場合（Reset・Merge・Rebase の取り消し）、コミットしていない変更があれば、先に `git stash push --include-untracked` で退避する。退避のチェックを外したら取り消しを止める。変更を知らせずに消すことはしない。
- 取り消すコミットがすでに上流にあるとき（Commit や Merge を Push したあと）は、「送信済みのコミットです。取り消すと手元だけが戻ります」と確認の窓に書く。
- 途中の操作（Merge・Rebase・Cherry-pick・Bisect）があるリポジトリでは取り消さない（既存の `RepositoryState` で調べる）。
- 取り消しは 1 回に 1 件。取り消したあと、メニューの項目は次の操作まで使えなくなる。取り消しの取り消し（やり直し）は 1 段目に入れない。

### 3.2 git の事実

- reflog は、ブランチなどの参照の先端が手元でいつ動いたかを記録する（https://git-scm.com/docs/git-reflog ）。`<参照>@{<n>}` で n 個前の位置を指せる（https://git-scm.com/docs/gitrevisions ）。
- `ORIG_HEAD` は、HEAD を大きく動かす操作（`git am`、`git merge`、`git rebase`、`git reset`）が、動かす前の HEAD の位置を記録する（https://git-scm.com/docs/gitrevisions ）。**試した**: Reset・Merge・Rebase のあと、`ORIG_HEAD` は操作の前の位置だった。`git commit` は `ORIG_HEAD` を書き換えなかった。
- `ORIG_HEAD` は 1 つだけで、次の操作で上書きされる。ブランチの削除や Stash の破棄では書かれない。Terrapin は `ORIG_HEAD` に頼らず、操作の前に自分で位置を控える。
- コミットの直後に `git reset --soft HEAD@{1}` をすると、HEAD は前の位置に戻り、変更は索引に残った（**試した**）。
- `git update-ref <参照> <新> <旧>` は、いまの値が `<旧>` と同じときだけ書き換える（https://git-scm.com/docs/git-update-ref ）。**試した**: 違う値を渡すと失敗し、参照は動かなかった。
- `git stash create` は、作業フォルダと索引の変更を Stash の形のコミットにして、ハッシュを返す。どの参照にも結ばない。`git stash store` は、そのコミットを Stash の一覧に入れる（https://git-scm.com/docs/git-stash ）。**試した**: `create` のあとも作業フォルダは変わらなかった。`create` は未追跡のファイルを含めなかった（`--include-untracked` は `push` と `save` のもの）。破棄した Stash のハッシュを `store` に渡すと、一覧に戻った（位置は `stash@{0}` になる）。
- 次のことも**試した**。`git reset --hard` は未追跡のファイルを消さなかった。変更がないときの `git stash create` は何も返さなかった。索引に載せた変更と載せていない変更がある状態を `stash create` で控え、Reset (Mixed) のあとに `git reset --hard <前>` と `git stash apply --index <控え>` をすると、索引と作業フォルダが前と同じ状態に戻った。
- 破棄した Stash はふつうの手段では戻せない（https://git-scm.com/docs/git-stash ）。ハッシュを控えていれば戻せるが、どの参照からも辿れないコミットは、`git gc` が 2 週間の猶予のあとで消しうる（https://git-scm.com/docs/git-gc ）。
- `git gc` は `refs/` の下にある参照から辿れるオブジェクトを消さない（同じ文書）。**試した**: `refs/terrapin/undo/<名前>` に結んだコミットは `git gc --prune=now` のあとも残った。この参照は `git branch` の一覧に出ず、`git push --all --dry-run` の出力にも出なかった。一方、`git log --all` にはそのコミットが出た。
- ブランチを消すと、`branch.<名前>.remote` と `.merge` の設定も消える（**試した**）。

### 3.3 画面の構成（A 案）

絵: `undo-a--light.png`、`undo-a--dark.png`、`undo-a--en-light.png`。

1. 見出し。題は `Undo Last Operation — <リポジトリ名>`。
2. 「取り消す操作」。操作の名前、何をしたかの 1 行、行った時刻。
3. 「戻るもの」。行ごとに、ブランチの先端（いまの位置から戻る先へ。HEAD は黄のラベル）、作業フォルダと索引、控えてあった未コミットの変更。
4. 「戻らないもの」。未追跡のファイル、リモート。
5. いまの未コミットの変更の知らせと、「先に Stash に退避してから取り消す」のチェック（変更があるときだけ）。
6. 下の帯。左に「Reflog を開く」、右に「閉じる」と「取り消す」。

取り消せないとき（位置が動いている、途中の操作がある、直前の操作が Push だった）は、3 から 5 の代わりに理由を書き、「取り消す」を押せなくする。

入口は 2 つ。メニューバーのアイコンのメニュー（リポジトリごとの操作の一覧に「直前の操作を取り消す…」）と、Finder のショートカットメニュー（`Undo Last Operation...`）。メニューバーの「編集」の「取り消す（⌘Z）」は文字の入力の取り消しに使っているので、それとは別の項目にして、⌘Z は割り当てない。

### 3.4 部品・状態・データ

| ファイル | 中身 |
|---|---|
| `Packages/TerrapinCore/Sources/TerrapinCore/History/OperationJournal.swift` | 操作の控えの読み書き（#86 と共用） |
| `Packages/TerrapinCore/Sources/TerrapinCore/History/OperationRecorder.swift` | 操作の前後で参照の位置を読み、控えを作る |
| `Packages/TerrapinCore/Sources/TerrapinCore/History/UndoPlan.swift` | 控えといまの状態から、戻す手順と「戻るもの」を作る。取り消せない理由もここで決める |
| `App/Sources/UI/History/UndoWindow.swift` | `UndoWindowModel`（`@Observable`）と `UndoWindowView` |
| `App/Sources/AppDelegate+History.swift` | `showUndo(for:)`。キーは `undo:<root>`、ログは `undo window opened` |
| `MenuModel.swift` | `MenuAction` の**末尾**に `undoLast = "undo-last"` |

```swift
public struct OperationRecord: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case commit, amend, reset, merge, rebase, branchDelete, stashDrop
        case push, other            // 取り消せない操作も「直前」を正しく示すために控える
    }
    public struct RefChange: Codable, Equatable, Sendable {
        public let ref: String      // refs/heads/main、refs/stash など
        public let before: String?  // nil は「なかった」
        public let after: String?   // nil は「消えた」
    }
    public let id: String
    public let kind: Kind
    public let detail: String           // Reset のモード、ブランチの名前など
    public let date: Date
    public let headBefore: String       // ブランチの名前か、切り離された HEAD のハッシュ
    public let changes: [RefChange]
    public let snapshot: String?        // 操作の前に `git stash create` で作ったコミット
    public let branchConfig: [String: String]   // 消したブランチの上流の設定
    public var undoneAt: Date?
}
```

保存先は `~/Library/Application Support/Terrapin/undo/<リポジトリのパスのハッシュ>.json`（`version: 1`。フックの登録と同じく、一時ファイルを経て置き換える）。リポジトリごとに新しい 20 件を残す。リポジトリの中には書かない。

控えは次のように取る。書き込みの操作を呼ぶ所（Commit、Reset、Merge、Rebase、Browse All Refs の削除、Stash の破棄、#86 の窓）で、`queue.write` の中を `OperationRecorder.record(kind:detail:) { 操作 }` で包む。前後に `for-each-ref refs/heads refs/stash` と HEAD を読み、差を `changes` にする。Reset では前に `git stash create` で索引と作業フォルダを控える。操作が失敗したら控えを残さない。

控えたコミットの残し方には、持ち主の判断が要る。消したブランチの先端、破棄した Stash、`stash create` の控えは、どの参照からも辿れなくなりうる。おすすめは、控えが残っているあいだ `refs/terrapin/undo/<id>` に結んでおくこと（控えを捨てるときに参照も消す）。結ばない場合、2 週間たつと `git gc` に消されうる（未確認の点 5）。

### 3.5 足す識別子とテスト

足す識別子は次のとおり。`undo-operation`、`undo-operation-date`、`undo-change-<参照>`、`undo-worktree`、`undo-snapshot`、`undo-not-restored`、`undo-dirty-notice`、`undo-stash-first`、`undo-blocked-reason`、`undo-open-reflog`、`undo-close`、`undo-confirm`。

テストは次のものを書く。

- `OperationRecorderTests.swift` と `UndoPlanTests.swift`（TerrapinCore）。使い捨てのリポジトリで、操作ごとに「行う、取り消す、`rev-parse` と `status --porcelain` とファイルの中身が前と同じ」を確かめる。Issue の言う「操作ごとの統合テスト」がこれに当たる。
- 取り消さない場合のテスト。操作のあとに別のコミットをした、ブランチが動いた、途中の操作がある、直前が Push だった。どれも参照と作業フォルダが変わらないことを確かめる。
- 未コミットの変更があるときに、退避してから取り消すと変更が Stash に残ること。
- `UITests/UndoUITests.swift`。`--ui-test --action undo-last` で開き、Reset (Hard) のあとに取り消すと先端が戻ること、取り消せないときにボタンが押せないこと。

### 3.6 3 案の比較

| | A 直前の 1 件を確かめる窓 | B 操作の記録の一覧（左に一覧・右に前後） | C Reflog の窓に帯を足す |
|---|---|---|---|
| 見通しのよさ | ○ 戻るものと戻らないものが 1 枚 | ◎ 何をしてきたかも分かる | △ Reflog は HEAD の記録なので、ブランチの削除や Stash の破棄は一覧に出ない |
| 操作の手数 | ◎ メニュー、確かめる、取り消す | ○ 一覧から選ぶ分が増える | ○ Reflog を開いて帯のボタン |
| 安全 | ◎ 直前の 1 件しか選べない | ○ 下の行を選べそうに見える。「上から順に」の決まりを文で補う必要がある | △ 確認が標準の警告で、戻るものを細かく書けない |
| 作りやすさ | ○ 窓 1 つ。控えの仕組みは 3 案に共通 | △ 一覧と、選んだ行ごとの前後の表示が要る | ○ 既存の窓に帯を足す |
| 既存の画面との一貫性 | ◎ Reset の窓と同じ型（見出し、説明つきの項目、下に実行） | ○ 左右の分け方は Log に近いが、新しい種類の窓 | ◎ 既存の窓そのもの |

おすすめは **A 案**。戻す操作そのものがデータを消しうるので、選べるものを直前の 1 件に絞り、戻るものを文で全部見せる形がいちばん安全に作れる。控えの仕組み（`OperationJournal`）は 3 案で同じなので、B 案の一覧は A 案を出したあとで、同じ控えを読む窓として足せる。C 案は窓を増やさずに済むが、Reflog に出ない操作（ブランチの削除、Stash の破棄）を扱えない。

B 案と C 案の絵は、このフォルダには入れていない。

### 3.7 実装で設計と違えた点

戻し方は手元の git 2.43.0 で使い捨てのリポジトリを作って試してから決めた。統合テスト（`UndoPlanTests`）が同じことを確かめる。

#### 戻し方

| 操作 | 控えるもの | 戻し方 | 設計との違い |
|---|---|---|---|
| Commit・Amend | 前後の位置 | `git reset --soft <前>` | 同じ |
| 最初のコミット | 前後の位置 | ブランチの参照を消し、コミットの無い状態に戻す | 足した。変更は索引に残る |
| Reset（Soft） | 前後の位置 | `git reset --soft <前>` | 変えた。索引も作業フォルダも動いていないので、先端だけを戻す |
| Reset（Mixed） | 索引のツリー（`git write-tree`） | `git reset --soft <前>` のあと `git read-tree <ツリー>` | 変えた（下の 1） |
| Reset（Keep） | 索引のツリー | `git reset --keep <前>` のあと `git read-tree <ツリー>` | 変えた（下の 2） |
| Reset（Hard） | `git stash create` の控え | `git reset --hard <前>` のあと `git stash apply --index <控え>` | 同じ |
| Merge | 前後の位置 | `git reset --hard <前>` | 同じ |
| Rebase | 動いたブランチすべての前後の位置 | ほかのブランチは `git update-ref --stdin`、現在のブランチは `git reset --hard <前>` | 同じ（下の 3） |
| ブランチの削除 | 先端と上流の設定 | #86 の `restoreDeletedBranch` | 同じ |
| Stash の破棄 | コミットと説明 | `git stash store -m <説明> <コミット>` | 同じ。一覧の先頭（`stash@{0}`）に戻る |

1. Reset（Mixed）を設計の手順（`reset --hard` と `stash apply --index`）で戻すと、失敗する場合があった（**試した**）。Reset の前に新しいファイルを索引に足していた場合である。Mixed のあと、そのファイルは未追跡のファイルとして残る。そこへ `stash apply` が同じファイルを書こうとして止まり、先端だけが戻った状態になった。索引のツリーを控えて `read-tree` で戻す手順では、索引も作業フォルダも Reset の前と同じになった（**試した**）。この手順は作業フォルダを書き換えないので、退避も要らない。
2. Reset（Keep）は未確認の点 10 だった。`reset --keep <前>` と `read-tree` で、索引に載せていた変更も、載せていなかった変更も、Reset の前と同じになった（**試した**）。Reset のあとに、戻すファイルを編集していた場合は、git が `reset --keep` を断る。このときは先に退避してから `reset --keep` だけを行う。索引に載せていた変更は退避の中にあるので、索引は戻さない。
3. Rebase の `--update-refs` も未確認の点 10 だった。**試した**: 載せ替える範囲を指しているほかのブランチは一緒に動いた。別の作業ツリーで使用中のブランチは動かなかった。控えは操作の前後で `refs/heads` の位置を比べて作るので、動いたブランチだけが入る。戻すときは `git update-ref --stdin` の 1 回の取り引きで、ほかのブランチを付け替え、現在のブランチがいまも同じ位置にあることを確かめる。1 つでも位置が違えば、git が何も変えずに失敗する。動いたブランチがあとから別の作業ツリーで使われていたら取り消さない（参照だけを動かすと、その作業ツリーの中身と合わなくなる）。

#### 退避

- 退避を求めるのは、取り消しがいまの変更を上書きするときだけにした。Reset（Hard）・Merge・Rebase の取り消しで追跡しているファイルに変更があるときと、Reset（Keep）の取り消しで戻すファイルに変更があるときである。Commit・Amend・Reset（Soft・Mixed）・ブランチの削除・Stash の破棄の取り消しは、作業フォルダを書き換えないので退避を求めない。
- 未追跡のファイルは、ふだんは退避しない（窓の「未追跡のファイルは変えません」のとおり）。ただし、戻すファイルと同じ場所に未追跡のファイルがあるときは、`--include-untracked` を付けて未追跡のファイルも退避する。`git reset --hard` は、そのファイルを何も言わずに上書きした（**試した**）。
- 変更を残したまま行った Merge や Rebase を取り消すと、その変更は Stash に入る。作業フォルダには戻らない。

#### 控え

- `OperationRecord.Kind` は `commit`・`amend`・`reset`・`merge`・`rebase`・`branchDelete`・`stashDrop`・`push`・`remoteDelete` にした。`other` は作っていない。
- `OperationRecord` に、操作のあとの HEAD（`headAfter`）、前後の HEAD のコミット、索引のツリー、破棄した Stash、控えを取り切れなかった理由（`problem`）を足した。どれも省ける欄なので、#86 のときの控えもそのまま読める。
- 控えは `OperationRecorder.record(_:) { 操作 }` で取る。前後に `git for-each-ref` を 1 回ずつ動かす（HEAD は同じ出力の `%(HEAD)` で読む）。それ以外に git を動かすのは、Reset の Mixed・Keep（`write-tree`）と Hard（`stash create`）、Stash の破棄、ブランチの削除と、控えのコミットを参照に結ぶときだけである。
- 控えの参照は `refs/terrapin/undo/<控えの名前>/` の下に、`snapshot`・`index`・`stash`・番号（消したブランチ）の名前で結ぶ。次の操作を控えたときと、取り消したときに消す。ブランチの削除の控えの参照だけは #86 の窓の「元に戻す」が使うので残す。
- 次の操作は控えない。途中で止まった Merge・Rebase（競合など）、何も動かさなかった Merge（すでに取り込み済み）、`--squash` の Merge、Pull、Cherry-pick、Revert、Switch。そのあとで先端が動いていれば、「この操作のあとに別の変更がありました」と出して取り消さない。競合で止まり、あとから続行して終えた Merge・Rebase も取り消せない。
- 途中の操作（Merge の競合の解決など）を終わらせるコミットは、取り消せない控えとして書く。前の位置に戻しても、途中の状態までは戻らないためである。
- 控えを取るのに失敗しても、操作は止めない。理由はログに残し、取り消せない控えを書く。窓には「控えが無いので取り消せません」と出る。控えのファイルそのものを書けなかったときは、ログにだけ残る。

#### 窓と入口

- Finder のショートカットメニューでは Terrapin の中の「Show Reflog」のすぐ下に置いた。
- メニューバーの項目はほかの操作と同じく英語の「Undo Last Operation…」にした。
- 取り消したあとも、メニューの項目は押せるままにした。Finder の拡張から控えを読む仕組みが無いためである。窓を開くと「直前の操作は、もう取り消してあります」と出て、「取り消す」は押せない。
- 「取り消す」のボタンにはキーを割り当てていない（⌘Return も付けない）。
- いまの変更のファイル名は絵のように文の中のかっこには入れず、次の行に出す。数で形が変わる文は、差し込む値を数 1 つにする決まりのためである。同じ理由で「「…」まで、N 個のコミットが戻ります。」は 2 つの鍵をつないでいる。英語は「Up to “…”: 3 commits come back.」で、絵と語順が違う。
- 先端から外れるコミットがあるときは、「N 個のコミットがブランチから外れます（Reflog には残ります）。」も出す（Commit・Merge・Rebase の取り消し）。
- 取り消すコミットがもう上流にあるときは、「戻らないもの」に橙の注意を出す。
- 取り消せないときは、「取り消す操作」の箱は出したまま、理由の箱を出す。控えが 1 件も無いときは、理由の箱だけを出す。
- mirror のリモートがあって控えの参照が残っているときだけ、窓に「控えの参照を消す…」を出す（絵には無い）。Push が止まったときの案内にも、この窓から消せることを足した。#86 で残っていた、控えの参照を消す画面が無いという弱点への手当てである。
- 3.5 の識別子に加えて、`undo-operation-summary`、`undo-snapshot-files`、`undo-dirty-files`、`undo-stash-required`、`undo-stashed-notice`、`undo-pushed-notice`、`undo-mirror-notice`、`undo-leftover-refs`、`undo-remove-refs`、`undo-refs-removed`、`undo-done`、`undo-error` を足した。`undo-change-<参照>` の参照は完全な名前（`undo-change-refs/heads/main`）で、128 文字を超える名前は途中で切ってハッシュを付ける。Reset の窓の完了の表示に `reset-done` を足した（画面テストが、控えを書き終えたことを待つため）。
- Reset の窓の Hard の確認にある「この操作は取り消せません」の文は変えていない。

---

## 4. 3 画面に共通すること

- 作る順は #88、#86、#89 をすすめる。#88 は独立していて小さい。#86 で `OperationJournal` の最初の形（ブランチの削除だけ）を入れ、#89 でそれを広げる。
- 画面の言葉は 11 言語（`docs/LOCALIZATION.md`）。足す日本語の文字列には、全部の言語の訳を String Catalog に足す。絵は日本語と英語だけを描いた。おすすめ案の英語の絵は `*--en-light.png`。窓の題と操作の名前は、既存どおり英語のままにする。
- どの画面も自分から通信しない。
- `MenuAction` に足す case は 2 つ（`branchCleanup`、`undoLast`）で、どちらも末尾に足す。

## 5. 未確認の点

1. `git hook list` が Git 2.54 から、`git branch --delete-merged` が Git 2.56 からという番号は、`docs/IDEAS.md` の記述による。公式の文書ではどちらの項目も今の文書にあることと、`git-branch` の文書が 2.56.0 で、`git-hook` の文書が 2.55.0 で最後に変わったことまでを確かめた。入った番号そのものは確かめていない。 **追記**: `git-hook` の文書を 2026-11-30 にバージョンごとに見た（https://git-scm.com/docs/git-hook/2.54.0 と https://git-scm.com/docs/git-hook/2.53.0 ）。2.54.0 の文書には `hook.<名前>.command`・`event`・`enabled` があり、2.53.0 の文書にはない。`hook.<出来事>.enabled` は 2.54.0 の文書になく、今の文書（2.55.0 で変わった）にある。`git hook list` と `git branch --delete-merged` が入った番号は確かめていない。
2. `git hook list` が、一覧を出すだけでプログラムを動かさないかどうか。手元の git は 2.43.0 で試せない。2.4 では使わない読み方にした。
3. `core.hooksPath` に相対のパスを書いたとき、どこを起点にするか。公式の文書の該当の段落を読み切れていない。**試した**: 作業フォルダのいちばん上で `git rev-parse --path-format=absolute --git-path hooks` を実行すると、そのフォルダを起点にした絶対のパスが返った。下のフォルダから実行した場合は試していない。 **追記**: 実装のテストで、最上位から実行した場合と、別の場所に作ったワークツリーの最上位から実行した場合を確かめた（git 2.43.0）。どちらも、実行した作業フォルダが起点になった。下のフォルダから実行した場合は試していない（Terrapin は最上位で実行する）。
4. `%(worktreepath)` が使える git の最も古い番号。2.43.0 では使えた。Mac 付属の git（2.39 系）で使えるかは確かめていない。使えなければ、既存の `git worktree list` の解析に替える。
5. 控えたコミットを `refs/terrapin/undo/` に結んで残すかどうか。**試した**: この参照に結ぶと、消したブランチのコミットが `git log --all` に出た（参照の名前は、既定の飾りには出なかった）。結ぶなら、Log の「すべてのブランチ」などの読み取りでこの参照を除く必要がある。`git push --mirror` がこの参照を送るかは試していない。結ばずに「2 週間を過ぎると戻せないことがあります」と書く道もある。 **追記**: 持ち主の決定で、`refs/terrapin/undo/` に結ぶことにした。
6. 取り消しの取り消し（やり直し）を入れるか。1 段目には入れていない。 **追記**: 持ち主の決定で、入れないことにした。
7. 「直前の操作を取り消す」にキーを割り当てるか。⌘Z は文字の入力で使っている。 **追記**: 持ち主の決定で、入れないことにした。
8. #86 で、取り込み済みのブランチに初めからチェックを入れておくか。絵では入れてある。`release/1.x` のように残したいブランチが取り込み済みに出ることがある。 **追記**: 持ち主の決定で、初めのチェックは確実に取り込み済みのブランチだけに入れることにした。
9. squash の見分け（1.2 の最後）は、ブランチが大きいと遅くなりうる。速さは測っていない。
10. Rebase で `--update-refs` を使ったときの取り消しと、Reset (Keep) の取り消しは、手順を決めただけで、試していない。試したのは、Reset・Merge・Rebase のあとの `ORIG_HEAD`、Commit と Amend のあとの `reset --soft`、Reset (Mixed) のあとに `reset --hard` と `stash apply --index` で索引と作業フォルダが戻ること、ブランチの作り直し、Stash の `store`。 **追記**: 実装のときに両方を試し、戻し方を決めた（3.7 の 2 と 3）。Reset (Mixed) の手順も、失敗する場合が見つかったので替えた（3.7 の 1）。
11. 絵の窓の色（地、ボタン、選んだ行）は macOS の標準の色に近い値で、実機の色そのものではない。文字は Inter と Noto Sans CJK JP で描いた（実機は SF と ヒラギノ）。実機では文字の幅が少し違う。
12. 設定のフックのタブに節を足すと、窓の高さ（いまは 652）に収まらず、スクロールが要る。「一般」のタブはすでにスクロールしている。 **追記**: 実装では、設定の Form がそのままスクロールする。Mac での見た目はまだ確かめていない（画面一覧の `settings-githooks` で見る）。
