# The `terrapin` command

[日本語](#コマンドの-terrapin)

`terrapin` opens Terrapin's windows from the terminal, and prints the state Terrapin knows about a repository. It is installed inside the app, at `Terrapin.app/Contents/Helpers/terrapin`, and is signed together with the app.

`terrapin` never commits, pushes or changes a repository by itself. It opens the window, and you press the button there. To change a repository without a window, use `git`. Two commands have no window because they change nothing in the repository: `open-remote-page` opens the page in your browser, and `copy-remote-link` puts the link on the clipboard.

The Shortcuts app has actions that follow the same rule: one reads the state and one opens a window ([SHORTCUTS.md](SHORTCUTS.md)).

The messages of `terrapin` itself (help and errors) are in English only, whatever the Mac's language. The windows it opens are the app's windows, so they follow the app's language.

## Usage

```sh
terrapin commit [<path>]            # Open the Commit window
terrapin log [<path>...]            # Open the Log window (a path limits the history to that file or folder)
terrapin diff [<path>...]           # Open the Diff window for files or folders
terrapin push [<path>]              # Open the Push window
terrapin pull [<path>]              # Open the Pull window
terrapin <action> [<path>...]       # Open the window of any shortcut menu action
terrapin actions                    # List the action names
terrapin status [<path>] [--json]   # Print the branch, upstream, changes and any operation in progress
terrapin settings                   # Open Terrapin's settings
terrapin --help                     # Show the help
terrapin --version                  # Show the version of Terrapin (the same as the app)
```

`<action>` is a name from `terrapin actions`, the same name the shortcut menu sends to the app (for example `switch`, `branch`, `stash-save`, `blame`, `revision-graph`). Two items of the shortcut menu are not available:

- `add`: it runs `git add` as soon as you choose it, without a confirmation window. Use `git add`, or select the files in the Commit window.
- `status` (Check for Modifications): the name is used by `terrapin status`, which prints the state.

Three actions do not open a window of their own:

- `open-remote-page [<path>]` opens the page of a file or folder on the remote (origin) in your browser, and `copy-remote-link [<path>]` copies that link. Give at most one path. With no path, the current folder is used.
- `safe-directory [<path>]` is for a folder that git refuses because a different user owns it. It shows a confirmation, and adds only that repository to `safe.directory` in your global Git settings if you agree.

`branch-cleanup` opens the Clean Up Branches window, where you select merged local branches and delete them. Opening it deletes nothing.

`undo-last` opens the Undo Last Operation window. It shows the last operation you ran in Terrapin and what undoing it brings back. Opening it changes nothing; the undo happens only when you press Undo in the window. There is no command that undoes without the window.

### Paths

- With no path, the current folder is used.
- Paths may be relative. They are made absolute, and symbolic links are resolved in the same way as the app does (the path of the real folder, with Unicode normalized to NFC).
- The paths you give are treated like items selected in Finder. The repository is found from the first path (from the folder itself if it is a folder, or from the folder that contains it if it is a file). All paths must be in the same repository.
- A path that does not exist is accepted (for example, the history of a deleted file with `terrapin log`).
- `diff`, `ignore`, `remove` and `move` need at least one file or folder inside the repository. With no path, the current folder is used, so in the top folder of the repository you need to give a path. `blame`, `rename` and `info` need exactly one.
- `clone`, `init` and `settings` can be used outside a repository. `init` fails inside a repository.
- Use `--` before a path that starts with `-`.

### When Terrapin is not running

The window commands send the request to Terrapin's background agent, the same way the Finder extension does. If the agent is stopped, it is started automatically. If it cannot be reached (for example, it has never been registered), `terrapin` opens Terrapin with the request, as a `terrapin://action` URL, and Terrapin opens the window.

`terrapin status` only asks the background agent. If the agent cannot be reached, or has not read the state of the repository yet, it fails with exit status 1. It never makes up the values in another way.

If git refuses the folder because a different user owns it (`safe.directory`), `terrapin status` also fails with exit status 1 and says so. `terrapin safe-directory` opens the confirmation that adds that one folder to your global Git settings.

## `terrapin status --json`

The output is one JSON object. Keys are sorted by name, and a key whose value is unknown is kept with `null`.

```json
{
  "branch" : "feature/payment",
  "changes" : {
    "added" : 1,
    "conflicted" : 0,
    "modified" : 1,
    "total" : 4,
    "untracked" : 2
  },
  "hasChanges" : true,
  "hasConflicts" : false,
  "ongoingOperation" : null,
  "path" : "/Users/sample/Dev/sample-shop",
  "repositoryRoot" : "/Users/sample/Dev/sample-shop",
  "schemaVersion" : 1,
  "upstream" : {
    "ahead" : 2,
    "behind" : 1
  }
}
```

| Key | Type | Meaning |
| --- | --- | --- |
| `schemaVersion` | number | The version of this shape. It is `1`. |
| `path` | string | The path you asked about (absolute, normalized). |
| `repositoryRoot` | string | The top folder of the repository. |
| `branch` | string or `null` | The current branch. `null` when HEAD is detached. |
| `upstream` | object or `null` | `ahead`: commits not pushed yet. `behind`: commits not pulled yet, as of the last fetch. `null` when the branch has no upstream. |
| `changes` | object | The number of entries that `git status` lists, by kind: `conflicted`, `modified` (including deleted and renamed), `added` (newly staged), `untracked`, and `total`. Ignored files are not counted. An untracked folder counts as one, as in `git status`. `total` equals the number of lines of `git status --porcelain`. |
| `hasChanges` | boolean | Whether there is something to commit (conflicted, modified or added). |
| `hasConflicts` | boolean | Whether a conflicted file remains (it can remain without an operation in progress, for example after `git stash pop`). |
| `ongoingOperation` | string or `null` | The operation in progress: `merge`, `rebase`, `cherry-pick`, `revert`, `bisect` or `am`. `null` when there is none. |

Compatibility: keys may be added in the same `schemaVersion`, so ignore keys you do not know. A key is never renamed, removed or given another type or meaning without raising `schemaVersion`. More names may be added to `ongoingOperation`.

Without `--json`, `terrapin status` prints the same state for people to read. That text may change between versions; use `--json` in scripts.

## Exit status

| Code | Meaning |
| --- | --- |
| `0` | Success. For a window command, the request reached Terrapin (the window opens right after). For `status`, the state was printed. |
| `1` | Terrapin could not be reached or started, or did not report the state of the repository. |
| `2` | Usage error: an unknown command or option, a command that is not available (`add`), or the wrong number of paths. |
| `3` | Not inside a Git repository, or the paths are in different repositories (`init`: already inside a repository). |

Errors are written to standard error, starting with `terrapin: `.

## Adding `terrapin` to PATH

- **Homebrew**: `brew install --cask kajisho5/tap/terrapin` links `terrapin` into `$(brew --prefix)/bin`. Nothing else is needed.
- **dmg**: Terrapin does not change your shell settings or create links by itself. Open Terrapin's settings, **General** > **Command line tool**. It shows where the command is and one line to add to `~/.zshrc` (or `~/.bash_profile` for bash). Press **Copy this line**, add it, and open a new terminal window. For the app in `/Applications`, the line is:

  ```sh
  export PATH="/Applications/Terrapin.app/Contents/Helpers:$PATH"
  ```

  If you move the app, update the line. Do not copy the `terrapin` file out of the app: it finds the app from its own location. A symbolic link to it works.

## How it is built

- `project.yml` has a command line tool target, `TerrapinCLI` (product name `terrapin`). The app target depends on it, and a Copy Files phase copies it to `Contents/Helpers` of the app (`destination: wrapper`, `subpath: Contents/Helpers`), signing it on copy (`codeSign: true`).
  - Apple's rules for the place of a helper tool in a macOS app: `Contents/MacOS/` or `Contents/Helpers/` ([Placing content in a bundle](https://developer.apple.com/documentation/bundleresources/placing-content-in-a-bundle)).
  - XcodeGen: `type: tool`, and the `embed`, `codeSign` and `copy` options of a target dependency ([ProjectSpec](https://github.com/yonaskolb/XcodeGen/blob/master/Docs/ProjectSpec.md)).
  - Homebrew: `binary "#{appdir}/Terrapin.app/Contents/Helpers/terrapin"` in `packaging/homebrew-tap/Casks/terrapin.rb` ([Cask Cookbook](https://docs.brew.sh/Cask-Cookbook), the `binary` stanza).
- The command is not sandboxed (the app is not either). It has the Hardened Runtime like the other targets. It reaches the background agent by the Mach service name in the app's `Info.plist` (`XPCMachServiceName`). The agent accepts only callers signed by the same team in a signed build, so the command must be signed with the app.
- No new XPC method was added. The command uses `ping`, `triggerAction` and `queryMenuContext`. The answer of `queryMenuContext` (`MenuContext`) has a new optional field, `changes`, which older Finder extensions ignore.
- Parsing the arguments, the paths, the messages and the JSON are in `Packages/TerrapinCore/Sources/TerrapinCore/CLI/` and are tested with `swift test` (also on Linux). Only connecting to the agent and starting the app are in `CommandLineTool/Sources/main.swift`.
- `Scripts/smoke-test.sh` (section 7g) checks on a Mac that the command is in the app and runs, that `--version` matches the app, that `status --json` returns the branch and the number of changes that `git` reports, that `terrapin commit` opens the Commit window, and that it fails outside a repository.

---

# コマンドの terrapin

`terrapin` は、ターミナルから Terrapin の画面を開き、Terrapin が知っているリポジトリの状態を出すコマンドです。アプリの中（`Terrapin.app/Contents/Helpers/terrapin`）に入っていて、アプリと一緒に署名されます。

`terrapin` は、自分ではリポジトリを変えません。コミットも送信もしません。画面を開き、ボタンはその画面で人が押します。画面を使わずにリポジトリを変えるときは `git` を使ってください。画面を開かない命令が 2 つあります。どちらもリポジトリを変えません。`open-remote-page` はブラウザでページを開き、`copy-remote-link` はリンクをクリップボードに入れます。

ショートカット App にも、同じ決まりのアクションがあります。状態を読むものと、画面を開くものです（[SHORTCUTS.md](SHORTCUTS.md#ショートカット)）。

`terrapin` 自身の文言（使い方と誤りの文）は、Mac の言語にかかわらず英語だけです。`terrapin` が開く窓はアプリの窓なので、アプリの言語で出ます。

## 使い方

```sh
terrapin commit [<パス>]            # Commit の画面を開く
terrapin log [<パス>...]            # Log の画面を開く（パスを渡すと、そのファイルかフォルダの履歴に絞る）
terrapin diff [<パス>...]           # ファイルやフォルダの Diff の画面を開く
terrapin push [<パス>]              # Push の画面を開く
terrapin pull [<パス>]              # Pull の画面を開く
terrapin <操作名> [<パス>...]       # ショートカットメニューの操作の画面を開く
terrapin actions                    # 操作名の一覧を出す
terrapin status [<パス>] [--json]   # ブランチ・上流との差・変更・途中の操作を出す
terrapin settings                   # Terrapin の設定を開く
terrapin --help                     # 使い方を出す
terrapin --version                  # Terrapin のバージョンを出す（アプリと同じ）
```

`<操作名>` は `terrapin actions` に出る名前で、ショートカットメニューがアプリに送る名前と同じです（`switch`、`branch`、`stash-save`、`blame`、`revision-graph` など）。ショートカットメニューの項目のうち、次の 2 つは使えません。

- `add`: 選ぶとすぐに `git add` を実行し、確認の画面がありません。`git add` を使うか、Commit の画面でファイルを選んでください。
- `status`（Check for Modifications）: 名前を、状態を出す `terrapin status` に使っています。

次の 3 つは専用の画面を開きません。

- `open-remote-page [<パス>]` は、ファイルかフォルダのリモート（origin）のページをブラウザで開きます。`copy-remote-link [<パス>]` は、そのリンクをコピーします。パスは 1 つまでです。省くと今いるフォルダを使います。
- `safe-directory [<パス>]` は、持ち主が今の利用者と違うために git が断るフォルダで使います。確認を出し、同意したときだけ、そのリポジトリ 1 つを利用者の Git の設定（global）の `safe.directory` に足します。

`branch-cleanup` は、取り込み済みの手元のブランチを選んで消す窓（Clean Up Branches）を開きます。開いただけでは何も消しません。

`undo-last` は、直前の操作を取り消す窓（Undo Last Operation）を開きます。窓には Terrapin で行った直前の操作と、取り消すと戻るものが出ます。開いただけでは何も変えません。取り消すのは、窓の「取り消す」を押したときだけです。窓を出さずに取り消すコマンドはありません。

### パス

- パスを省くと、今いるフォルダを使います。
- 相対パスも使えます。絶対パスに直し、シンボリックリンクはアプリと同じ決まりでたどります（実体のフォルダの場所にし、文字は NFC にそろえる）。
- 渡したパスは、Finder で選んだ項目と同じに扱います。リポジトリは最初のパスから探します（フォルダならそのフォルダから、ファイルならそれが入っているフォルダから）。パスは全部、同じリポジトリの中にある必要があります。
- 無いパスも受け付けます（`terrapin log` で、消したファイルの履歴を見るときなど）。
- `diff`、`ignore`、`remove`、`move` は、リポジトリの中のファイルかフォルダが 1 つ以上要ります。パスを省くと今いるフォルダを使うので、リポジトリの最上位ではパスを渡してください。`blame`、`rename`、`info` はちょうど 1 つです。
- `clone`、`init`、`settings` はリポジトリの外でも使えます。`init` はリポジトリの中では失敗します。
- `-` で始まるパスの前には `--` を置いてください。

### Terrapin が動いていないとき

画面を開く命令は、Finder 拡張と同じく、Terrapin の常駐サービスに用件を渡します。常駐が止まっていれば自動で起動します。つながらないとき（一度も登録されていないなど）は、用件を `terrapin://action` の URL にして Terrapin を開き、Terrapin が画面を開きます。

`terrapin status` は常駐サービスにだけ聞きます。常駐につながらないとき、またはそのリポジトリの状態をまだ読めていないときは、終了コード 1 で失敗します。ほかの方法で値を作って返すことはしません。

フォルダの持ち主が今の利用者と違うために git が断ったとき（`safe.directory`）も、終了コード 1 で失敗し、その理由を出します。`terrapin safe-directory` は、そのフォルダ 1 つだけを利用者の Git の設定（global）に足す確認を開きます。

## `terrapin status --json`

出力は 1 つの JSON のオブジェクトです。キーは名前順で、値が分からないキーも省かずに `null` を入れます。形は英語の節の例を見てください。

| キー | 型 | 意味 |
| --- | --- | --- |
| `schemaVersion` | 数 | この形のバージョン。`1`。 |
| `path` | 文字列 | 問い合わせたパス（絶対パス、正規化済み）。 |
| `repositoryRoot` | 文字列 | リポジトリの最上位のフォルダ。 |
| `branch` | 文字列か `null` | 今のブランチ。ブランチ上にいない（detached HEAD）ときは `null`。 |
| `upstream` | オブジェクトか `null` | `ahead`: まだ送っていないコミットの数。`behind`: まだ取り込んでいないコミットの数（最後に fetch した時点）。上流が無いときは `null`。 |
| `changes` | オブジェクト | `git status` に出る項目の数を種類ごとに: `conflicted`（競合）、`modified`（変更。削除・名前の変更を含む）、`added`（新しくステージしたもの）、`untracked`（未追跡）、`total`（合計）。無視されたファイルは数えません。未追跡のフォルダは、`git status` と同じく 1 つと数えます。`total` は `git status --porcelain` の行の数と同じです。 |
| `hasChanges` | 真偽 | コミットできるもの（競合・変更・追加）があるか。 |
| `hasConflicts` | 真偽 | 競合したファイルが残っているか（`git stash pop` の後など、途中の操作が無くても残ることがあります）。 |
| `ongoingOperation` | 文字列か `null` | 途中の操作: `merge`、`rebase`、`cherry-pick`、`revert`、`bisect`、`am`。無ければ `null`。 |

互換性: 同じ `schemaVersion` のまま、キーを足すことがあります。知らないキーは無視してください。キーの名前・型・意味を変える、またはキーを消すときは、必ず `schemaVersion` を上げます。`ongoingOperation` の名前は増えることがあります。

`--json` を付けないと、同じ状態を人が読む形で出します。この文面はバージョンによって変わることがあるので、スクリプトでは `--json` を使ってください。

## 終了コード

| コード | 意味 |
| --- | --- |
| `0` | 成功。画面を開く命令では、用件が Terrapin に届いた（画面はその直後に開く）。`status` では状態を出した。 |
| `1` | Terrapin につながらない・起動できない、またはリポジトリの状態を答えてもらえなかった。 |
| `2` | 使い方の誤り: 知らない命令やオプション、使えない命令（`add`）、パスの数が合わない。 |
| `3` | Git のリポジトリの外、またはパスが別々のリポジトリにある（`init` では、すでにリポジトリの中）。 |

誤りは標準エラー出力に、`terrapin: ` で始めて出します。

## PATH に通す

- **Homebrew**: `brew install --cask kajisho5/tap/terrapin` で、`terrapin` が `$(brew --prefix)/bin` にリンクされます。ほかに何もしなくて使えます。
- **dmg**: Terrapin は、シェルの設定を書き換えたりリンクを作ったりを自分ではしません。Terrapin の設定の「一般」→「コマンドラインツール」に、コマンドの場所と、`~/.zshrc`（bash なら `~/.bash_profile`）に足す 1 行が出ます。「この 1 行をコピー」を押して足し、ターミナルを開き直してください。アプリが「アプリケーション」フォルダにあるときの 1 行は次のとおりです。

  ```sh
  export PATH="/Applications/Terrapin.app/Contents/Helpers:$PATH"
  ```

  アプリを移動したときは、この 1 行も書き直してください。`terrapin` のファイルをアプリの外にコピーしないでください（自分の場所からアプリを探すため）。シンボリックリンクなら使えます。

## 作り

英語の節「How it is built」を見てください（置き場所の根拠: Apple の [Placing content in a bundle](https://developer.apple.com/documentation/bundleresources/placing-content-in-a-bundle)、XcodeGen の [ProjectSpec](https://github.com/yonaskolb/XcodeGen/blob/master/Docs/ProjectSpec.md)、Homebrew の [Cask Cookbook](https://docs.brew.sh/Cask-Cookbook)）。
