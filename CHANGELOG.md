# Changelog

[日本語](#変更履歴)

This file records the changes in each released version. Versions follow [SemVer](https://semver.org/). While the version is 0.x, settings and behavior may change.

## 0.1.3 (2026-12-10)

### Features
- When an SSH connection fails, the advice under the operation log now names the cause: the key is not registered with the remote, the password was rejected, the host key is not trusted yet or has changed, the host name cannot be found, the host cannot be reached, or ssh could not open the window that asks for the passphrase. Terrapin tells these apart from the messages of OpenSSH; when the message matches none of them, the advice stays as before ([#58](https://github.com/kajisho5/Terrapin/issues/58)).
- Check for Modifications: the shortcut menu of a row has "Delete from Git…" for files Git tracks, which opens the Delete from Git window with that file, and "Move to Trash…" for untracked and ignored files, which asks first. The list reloads when the Delete from Git window closes. Conflicted files have neither item. In Cleanup, when "Include the inside of submodules" is on, the confirmation now says that files inside submodules are included ([#38](https://github.com/kajisho5/Terrapin/issues/38), [#47](https://github.com/kajisho5/Terrapin/issues/47)).
- Switching and rewriting from the history views. Reflog's shortcut menu has "Switch Here…" and, when a local branch points at the entry, "Switch to Branch “…”…". In Revision Graph, a node's shortcut menu can switch to the branch on it, or create a local branch from a remote branch and switch to it. In History, the shortcut menu adds "Rebase onto This Commit…" and "Squash into Previous Commit…", and the details show the commit's children among the commits shown (click one to go to it). Each one opens the existing Switch / Checkout or Rebase window, which asks before it changes anything ([#43](https://github.com/kajisho5/Terrapin/issues/43), [#44](https://github.com/kajisho5/Terrapin/issues/44), [#52](https://github.com/kajisho5/Terrapin/issues/52)).
- Merge and Rebase: Merge has collapsed "Advanced Options (Merge Strategy)" to choose the strategy (`-s`: ort, resolve, ours, subtree) and a strategy option (`-X`: ours, theirs, ignore-space-change, ignore-all-space, renormalize, diff-algorithm=patience); choices that discard changes are explained in orange before you merge. Rebase can keep merges (`--rebase-merges`) and starts from the `rebase.rebaseMerges` setting on git 2.41 or later ([#41](https://github.com/kajisho5/Terrapin/issues/41), [#42](https://github.com/kajisho5/Terrapin/issues/42)).

## 0.1.2 (2026-12-04)

### Features
- Finder's Services menu: "Open Commit in Terrapin", "Open Diff in Terrapin" and "Open Log in Terrapin". They work where the Finder extension's badges and shortcut menu do not appear, such as some synced folders ([#81](https://github.com/kajisho5/Terrapin/issues/81)).

### Fixes
- Reflog: "Create Branch Here…" in the shortcut menu did nothing. It now asks for a name and creates the branch at that entry, without switching to it, as History does.

## 0.1.1 (2026-12-01)

### Fixes
- Deleting a branch that has an upstream: when the branch was merged into HEAD but not into its upstream, Git refuses to delete it, and Terrapin showed Git's error instead of asking whether to delete it anyway. It now asks, as it does for other unmerged branches. In Browse All Refs, every branch with an upstream showed "Unavailable" instead of how far it is ahead of or behind its upstream; it now shows the numbers ([#107](https://github.com/kajisho5/Terrapin/issues/107)).

## 0.1.0 (2026-12-01)

The first version. It was released before the manual check on a physical Mac (`docs/MANUAL_CHECK.md`) was done. What has not been verified is listed under "Known limitations".

A Git client for the Mac that adds Git status badges and a shortcut menu to Finder. It consists of an app that stays in the menu bar and a Finder extension. Git operations run the `git` installed on your Mac.

### Features
- Finder: status badges (modified, added, conflicted, untracked, ignored and more), shortcut menu, toolbar menu (branch and how far it is ahead of or behind its upstream).
- Daily operations: Commit (including selecting individual hunks), Diff, Pull / Push / Fetch / Sync, Revert, Add, Stash, Clean up, Clone, Init.
- History: Show Log, Reflog, Blame, Revision Graph, Repo-browser, Bisect.
- Branches and refs: Switch / Checkout, creating branches and tags, Merge, interactive Rebase, Cherry-pick, continuing or aborting an operation in progress, resolving conflicts.
- Other: Submodule, Worktree, Git LFS, creating and applying patches, Export, Remotes, client-side hooks, entering credentials (askpass).
- Interface in English and Japanese, following the language of your Mac. This covers the app, the Finder extension's menus and the system permission text ([#27](https://github.com/kajisho5/Terrapin/issues/27)).
- Nine more interface languages: German, French, Spanish, Chinese (Simplified and Traditional), Korean, Portuguese (Brazil), Italian and Russian. Claude translated them, and no native speaker has reviewed them yet. Improvements to the translations are welcome (see `docs/LOCALIZATION.md`). On a Mac set to any other language, the interface is in English.
- Conflict preview: before you run Merge, Cherry-pick, Revert or Rebase, the window says whether conflicts look likely and lists the files, without touching the working tree or the index (`git merge-tree --write-tree`). It is an estimate. Merge needs git 2.38 or later; Cherry-pick, Revert and Rebase need git 2.40 or later (the git in the Xcode command line tools of macOS 14 and 15 is 2.39, so those three show nothing there). With an older git, or when the check fails or takes too long, nothing is shown.
- Command line: the `terrapin` command, inside the app. `terrapin commit`, `terrapin log <path>`, `terrapin diff <path>` and the other shortcut menu actions open Terrapin's windows from the terminal, and `terrapin status --json` prints the branch, upstream, number of changes and any operation in progress. It only opens windows and reads the state; it never commits or pushes by itself. Homebrew adds it to PATH; for the dmg, Settings > General shows the line to add. Messages are in English only for now. See `docs/CLI.md`.
- Large repositories: in the Performance tab of Settings you can turn on Git's built-in file system monitor (`core.fsmonitor`) for a repository, to read the status faster. It is off for every repository until you turn it on, and it writes the setting into that repository's Git configuration.
- Stash Save from Finder with files selected can stash only the selected files (`git stash push -- <path>`). Other changes stay in the working tree. With "Include untracked files", only the selected untracked files are stashed ([#76](https://github.com/kajisho5/Terrapin/issues/76)).
- Reset has a Keep mode (`git reset --keep`). It moves the branch tip and keeps uncommitted changes. If files with those changes also differ between the current commit and the target, it stops without changing anything and lists those files ([#78](https://github.com/kajisho5/Terrapin/issues/78)).
- Show Log can search the changes themselves. "Added/Removed (-S)" finds commits that changed the number of occurrences of a text, and "Changed Lines (-G)" finds commits whose added or removed lines match a regular expression. This can take a while in a large repository, so you can stop it ([#77](https://github.com/kajisho5/Terrapin/issues/77)).
- In Show Log, the shortcut menus of a commit and of a changed file can open its page on the remote (origin) or copy the link. GitHub, GitLab, Bitbucket and self-hosted GitHub and GitLab are supported. Terrapin only builds an https link (without any credentials from the remote URL) and passes it to your browser; it makes no request itself ([#79](https://github.com/kajisho5/Terrapin/issues/79)).
- In Finder, with one file or folder selected, the Terrapin submenu of the shortcut menu has "Open Remote Page" and "Copy Remote Link". The link points at the current commit (HEAD) by its hash, not at the branch. Opened on the empty area of a folder, the items apply to that folder. They do not appear when the host of the remote (origin) is not recognized, for untracked or ignored items, or with two or more items selected. As in Show Log, Terrapin only builds an https link and passes it to your browser or the clipboard; it makes no request itself ([#79](https://github.com/kajisho5/Terrapin/issues/79)).
- Rebase can also move the branches stacked on the commits being rebased ("Also move branches stacked on these commits", `git rebase --update-refs`). The window lists the branches that will move before you run it, and the confirmation names them. It works together with Squash, Reword and reordering. It needs git 2.38 or later; with an older git the checkbox is disabled and says why. The checkbox starts from your `rebase.updateRefs` setting ([#85](https://github.com/kajisho5/Terrapin/issues/85)).
- Apply Patch has "From Clipboard". It takes diff text you copied (for example from a chat) without saving it to a file first. Stash List has "Save as Patch…". It writes a stash as a patch that `git apply` can apply, including untracked files and binary files, and the stash stays in the list ([#83](https://github.com/kajisho5/Terrapin/issues/83)).
- Blame can show the history of the lines you select. Click a line, Shift-click another line to select a range, and press "History of Selected Lines". Show Log opens with only the commits that changed those lines, and its diff shows only the changes inside the range (`git log -L`). In that window you cannot switch the range of branches, search by hash, paths or changed content, or open statistics, because `git log -L` walks from a single commit and cannot be combined with path limits; the window says so. Lines that have uncommitted changes cannot be traced, and Blame says why ([#87](https://github.com/kajisho5/Terrapin/issues/87)).
- Terrapin can send a macOS notification when a Clone, Fetch, Pull, Push or Sync that took 30 seconds or longer finishes while its window is not in front. It is off by default, and macOS asks for permission only when you turn it on in Settings (General). Clicking the notification brings that window to the front. The notification shows only the operation name and the repository's folder name, never the remote URL. If notifications are not allowed, Settings says so and tells you where to allow them ([#84](https://github.com/kajisho5/Terrapin/issues/84)).
- The Clone window has "Clone Options". "Fetch the contents of older files only when needed" (`git clone --filter=blob:none`) fetches the current files and the whole history, and leaves out the contents of older files. "Shallow history" (`--depth`) fetches only the given number of commits. git ignores these options when the remote does not support them, and when you clone from a local path that is not a `file://` URL; in that case the window says after the Clone that they did not take effect. In a partial clone, the Blame and Show Log windows say that they use the network to fetch the missing contents ([#82](https://github.com/kajisho5/Terrapin/issues/82)).
- In the Performance tab of Settings you can register a repository for scheduled maintenance (`git maintenance`) and unregister it. Registering writes the repository to `maintenance.repo` in your user Git settings (global), places three plist files in `~/Library/LaunchAgents` and registers them with launchd (`git maintenance start`). Terrapin never registers anything by itself, and it asks for confirmation after you press the button. By default git also fetches in the background (prefetch); when you register from Terrapin, it writes `maintenance.prefetch.enabled=false` so that this does not use the network ([#91](https://github.com/kajisho5/Terrapin/issues/91)). If registering with launchd fails, Terrapin undoes what the attempt wrote: the entry in `maintenance.repo`, the settings it added and, when no plist file was there before, the plist files git had already written. Plist files that were there before are left alone ([#104](https://github.com/kajisho5/Terrapin/issues/104)).
- The Hooks tab of Settings has a new section, "Hooks Git Runs". Pick a repository and it lists the hooks Git itself runs there: where they are (`.git/hooks`, or the folder `core.hooksPath` points to, with the scope of that setting), which hooks run, which hooks Git ignores because they are not executable, and how many sample files (`*.sample`) there are. With git 2.54 or later it also lists hooks written in the Git config (`hook.<name>.command`). The list is read-only: Terrapin never changes or runs these files, and reading them does not run any program written in the repository's settings ([#88](https://github.com/kajisho5/Terrapin/issues/88)).
- In Show Log, the three menus in the top bar (range, what to search in, search mode) are now as wide as the name they show, so the range is no longer cut off ("Current Bra…"). A long branch name is shortened in the middle, and pointing at the menu shows the whole name. In languages with longer words, the search options now stay in the bar; before, at the usual window width, they all moved into the More menu and left the bar half empty.
- In the Performance tab of Settings you can register a repository for scheduled maintenance (`git maintenance`) and unregister it. Registering writes the repository to `maintenance.repo` in your user Git settings (global), places three plist files in `~/Library/LaunchAgents` and registers them with launchd (`git maintenance start`). Terrapin never registers anything by itself, and it asks for confirmation after you press the button. By default git also fetches in the background (prefetch); when you register from Terrapin, it writes `maintenance.prefetch.enabled=false` so that this does not use the network ([#91](https://github.com/kajisho5/Terrapin/issues/91)).
- Shortcuts: two actions for the Shortcuts app and Spotlight. "Get Repository Status" returns the branch, the number of changes, and how far the branch is ahead of or behind its upstream, with the same values as `terrapin status --json`. "Open Terrapin Window" opens Commit, Log, Diff, Check for Modifications, Push, Pull or Fetch for a file or folder. They only read the state and open windows; they never commit or push by themselves, and they make no network request. Running them from the Shortcuts app has not been verified on a Mac yet. See `docs/SHORTCUTS.md` ([#90](https://github.com/kajisho5/Terrapin/issues/90)).
- Clean Up Branches lists the local branches that are reachable from a base (by default the upstream of the current branch) and deletes the ones you select together. Only local branches are deleted, and nothing on the remote changes. The current branch, branches checked out in another worktree and branches with unmerged commits are left out, with the reason shown. Branches whose upstream is gone and that are not reachable from the base (they may have been squash-merged) are listed but not checked at first. Terrapin records each tip hash and upstream setting before deleting, so "Restore" in the same window brings a branch back. The recorded commits are kept under `refs/terrapin/undo/`. These refs do not appear in branch lists or in "All Branches" of Show Log, and Push with "Send all branches" does not send them. In a repository that has a mirror remote (`remote.<name>.mirror`), the commits are not kept under these refs, because a push to a mirror remote sends every ref; the window then says that a branch may not be restorable after Git's cleanup (about two weeks). Open it from the Finder shortcut menu, Browse All Refs, the menu bar, or `terrapin branch-cleanup` ([#86](https://github.com/kajisho5/Terrapin/issues/86)).
- Undo Last Operation puts the repository back to how it was before the last operation you ran in a Terrapin window. It covers Commit (including Amend), Reset, Merge, Rebase, deleting local branches (including Clean Up Branches) and dropping a stash. The window shows what comes back (branch tips with their hashes, the number of commits, the files that were uncommitted) and what does not, and nothing changes until you press Undo. Only the last operation can be undone, and there is no redo. Terrapin refuses, and says why, when the branch has moved since the operation (for example after a commit made in the terminal), when another operation is in progress, or when the last operation was a push or a deletion on the remote. If the undo would overwrite your current uncommitted changes, they are stashed first; with that checkbox off, Undo is unavailable. A merge or rebase that stopped on conflicts and was finished later, and Pull, are not recorded, so they cannot be undone here. To make this possible, Terrapin records the positions of your branches before and after these operations (in `~/Library/Application Support/Terrapin/undo/`), and before Reset (Hard) it also keeps your uncommitted changes as a commit under `refs/terrapin/undo/`. Open it from the Finder shortcut menu (under Show Reflog), the menu bar, or `terrapin undo-last` ([#89](https://github.com/kajisho5/Terrapin/issues/89)).

### Safety
- "Mark as resolved" in the conflict window checks the file for leftover conflict markers (`<<<<<<<`, `=======`, `>>>>>>>`, and `|||||||` in the diff3 style) and shows which lines still have them before running `git add`. You can still choose to mark the file as resolved anyway. Binary files and lines that only look like markers (such as a `=======` underline outside a conflict) are not stopped. Taking your side or their side is not affected.
- When Terrapin reads a repository's status on its own (for the Finder badges), it does not run programs written in that repository's settings: a `core.fsmonitor` hook and `filter.<name>.clean` / `smudge` / `process`, including those in submodules and in files read with `include.path`. The built-in file system monitor (`core.fsmonitor=true`) and your own global settings are still used. The Performance tab of Settings shows when a repository has such settings, and you can trust the repository (saved in Terrapin's settings, not in the repository) to use them. Operations you start yourself (Commit, Diff, Pull, and so on) behave as in Git in the terminal.
- When git refuses a folder because a different user owns it ("detected dubious ownership", `safe.directory`), the error now explains why and shows the command that adds only that folder as an exception. In Finder, the Terrapin menu of such a folder shows the reason and "Trust This Folder (safe.directory)...". It asks for confirmation and then adds that one folder to your global Git settings. Terrapin never adds it by itself and never uses `*`. `terrapin status` reports the same reason ([#80](https://github.com/kajisho5/Terrapin/issues/80)).

### Network use
- The check for a new version is off by default. Terrapin makes no network requests of its own until you turn it on in Settings (General). "Check now" asks only when you press it.
- The new-version check is the only place where Terrapin can make a request on its own. A CI check (`Scripts/check-network-use.py`) fails if a network API appears anywhere in the Swift code other than `App/Sources/UpdateNotifier.swift`.
- There is no analytics, crash reporting or usage reporting.

### License
- Apache-2.0.

### Requirements
- Verified on macOS 15 and later. macOS 14 has not been verified (the app's minimum is macOS 14).
- Git is required (the Xcode command line tools, or git from Homebrew).

### Known limitations
These are the items from "What hasn't been verified automatically" in `docs/VERIFICATION.md` that affect users.
- Actually clicking items in the Finder shortcut menu and the toolbar button has not been verified.
- Visually checking that the Finder badges change after switching branches or committing has not been done.
- Authenticated network operations (HTTPS passwords, ssh key passphrases, host key confirmation) have not been verified.
- Registering the background service again after the app is moved or replaced has not been verified.
- Git LFS locking has been verified against a test server on a Mac runner, but not against a real LFS server. Working with a real SVN server, the Daemon window's interactions, and the look of image diffs have not been verified.
- The English interface has not been looked at on a physical Mac. Installing from Homebrew, and how the app looks next to Dropbox or iCloud folders, have not been verified.
- Stability over a long time has not been verified. A test of about 300 operations passed on a Mac runner, and the memory of the background service and the extension did not grow.
- Running from a signed and notarized dmg has not been checked again with the app that has the current features.
- Running on macOS 14 has not been verified.
- Network traffic has not been observed on a physical Mac.
- There is no automatic update. The notice about a new version appears only if you turn it on in Settings. Replace the app with the one from the new dmg and open it once (it registers the background service again automatically).

---

# 変更履歴

[English](#changelog)

このファイルは公開したバージョンごとの変更を記録します。バージョンの付け方は [SemVer](https://semver.org/) です。0.x の間は設定や動きが変わることがあります。

## 0.1.3（2026-12-10）

### できること
- SSH での接続に失敗したとき、操作の出力の下の案内に原因を出すようにした。鍵がリモートに登録されていない、パスワードが受け付けられない、ホストの鍵をまだ信頼していない・鍵が変わった、ホスト名が見つからない、ホストにつながらない、パスフレーズを聞く窓を ssh が開けない、を OpenSSH の文面から見分ける。どれにも当たらないときの案内は今までどおり（[#58](https://github.com/kajisho5/Terrapin/issues/58)）。
- Check for Modifications の行のショートカットメニューに、Git が管理しているファイルには「Git から削除...」を、未追跡と無視されたファイルには「ゴミ箱に入れる...」を足した。「Git から削除...」はそのファイルを入れた「Git から削除」の窓を開き、窓が閉じると一覧を読み直す。「ゴミ箱に入れる...」は確認してからゴミ箱に入れる。競合しているファイルにはどちらも出ない。Cleanup で「サブモジュールの中も対象にする」を入れたときは、確認の文にサブモジュールの中のものも含むことを書くようにした（[#38](https://github.com/kajisho5/Terrapin/issues/38)、[#47](https://github.com/kajisho5/Terrapin/issues/47)）。
- 履歴の画面から、切り替えと書き換えを始められるようにした。Reflog のショートカットメニューに「ここへ Switch...」と、その記録のコミットを手元のブランチが指していれば「ブランチ “…” へ Switch...」を足した。Revision Graph では、節のショートカットメニューから節に付いたブランチへ切り替えられる（リモートのブランチなら、手元のブランチを作って切り替える）。履歴のショートカットメニューに「このコミットを載せ替え先にして Rebase...」と「ひとつ前のコミットとまとめる（Squash）...」を足し、詳細の欄には表示中のコミットの中の子を出す（押すとそのコミットへ移る）。どれも既存の Switch / Checkout か Rebase の窓を開き、書き換える前にそこで確かめる（[#43](https://github.com/kajisho5/Terrapin/issues/43)、[#44](https://github.com/kajisho5/Terrapin/issues/44)、[#52](https://github.com/kajisho5/Terrapin/issues/52)）。
- Merge と Rebase: Merge の窓に、畳んだ「詳しいオプション（マージのやり方）」を足した。戦略（`-s`: ort・resolve・ours・subtree）と戦略のオプション（`-X`: ours・theirs・ignore-space-change・ignore-all-space・renormalize・diff-algorithm=patience）を選べる。変更を捨てる選択では、何が起きるかを橙色の文で出す。Rebase の窓で「マージを保つ」（`--rebase-merges`）を選べるようにした。git 2.41 以上では、設定 `rebase.rebaseMerges` を初めの値にする（[#41](https://github.com/kajisho5/Terrapin/issues/41)、[#42](https://github.com/kajisho5/Terrapin/issues/42)）。

## 0.1.2（2026-12-04）

### できること
- Finder の「サービス」に「Terrapin で Commit を開く」「Terrapin で Diff を開く」「Terrapin で Log を開く」を足した。Finder 拡張のバッジやショートカットメニューが出ない場所（一部の同期フォルダなど）でも使える（[#81](https://github.com/kajisho5/Terrapin/issues/81)）。

### 直したこと
- Reflog: ショートカットメニューの「ここからブランチを作成...」を押しても何も起きなかった。名前を聞いて、その行のコミットにブランチを作るようにした（履歴と同じく、切り替えはしない）。

## 0.1.1（2026-12-01）

### 直したこと
- 上流があるブランチの削除: HEAD には取り込み済みでも上流に取り込まれていないブランチは、git が削除を断ります。このとき Terrapin は強制的に削除するかを尋ねずに git のエラーをそのまま出していました。いまはほかのマージされていないブランチと同じく、確認を出します。また Browse All Refs では、上流があるブランチの上流との差がいつも「取得できません」になっていました。いまは進んでいる数と遅れている数を出します（[#107](https://github.com/kajisho5/Terrapin/issues/107)）。

## 0.1.0（2026-12-01）

最初のバージョンです。Mac の実機での手動確認（`docs/MANUAL_CHECK.md`）は、公開の時点では済んでいません。確かめられていないことは「既知の制限」にあります。

Finder に Git の状態バッジとショートカットメニューを足す、Mac 用の Git クライアントです。メニューバーに常駐する本体アプリと、Finder 拡張でできています。Git の操作は Mac に入っている `git` を呼びます。

### できること
- Finder: 状態のバッジ（変更・追加・競合・未追跡・無視など）、ショートカットメニュー、ツールバーのメニュー（ブランチと上流との差）。
- 日々の操作: Commit（ハンク単位の選択を含む）、Diff、Pull / Push / Fetch / Sync、Revert、Add、Stash、Clean up、Clone、Init。
- 履歴: Show Log、Reflog、Blame、Revision Graph、Repo-browser、Bisect。
- ブランチと参照: Switch / Checkout、ブランチ・タグの作成、Merge、対話式の Rebase、Cherry-pick、途中の操作の続行・中止、競合の解決。
- そのほか: Submodule、Worktree、Git LFS、パッチの作成と適用、Export、Remotes、クライアント側フック、認証の入力（askpass）。
- 画面の言葉は英語と日本語。Mac の言語に合わせて切り替わります。アプリ、Finder 拡張のメニュー、システムの許可の説明まで含みます（[#27](https://github.com/kajisho5/Terrapin/issues/27)）。
- 画面の言葉に 9 言語を足しました。ドイツ語、フランス語、スペイン語、中国語（簡体・繁体）、韓国語、ポルトガル語（ブラジル）、イタリア語、ロシア語です。訳は Claude が書いたもので、その言語を母語とする人の確認はまだです。訳の改善を歓迎します（`docs/LOCALIZATION.md`）。ここに無い言語の Mac では英語で出ます。
- 合わせる前の競合の見込み: Merge・Cherry-pick・Revert・Rebase を実行する前に、競合しそうかとそのファイルを、作業ツリーと索引に触れずに出す（`git merge-tree --write-tree`）。見込みであって約束ではない。Merge は git 2.38 以降、Cherry-pick・Revert・Rebase は git 2.40 以降が必要（macOS 14 と 15 の Xcode のコマンドラインツールの git は 2.39 なので、そこではこの 3 つに何も出ない）。古い git のとき、調べるのに失敗したとき、時間がかかりすぎたときは何も出さない。
- コマンドライン: アプリの中に `terrapin` コマンド。`terrapin commit`、`terrapin log <パス>`、`terrapin diff <パス>` などショートカットメニューの操作で、ターミナルから Terrapin の画面を開ける。`terrapin status --json` で、ブランチ・上流との差・変更の数・途中の操作を出す。画面を開くのと状態を読むのだけで、自分でコミットや Push はしない。Homebrew なら PATH に入る。dmg なら設定の「一般」に足す 1 行が出る。文言はいまは英語だけ。`docs/CLI.md` を参照。
- 大きなリポジトリ: 設定の「高速化」タブで、リポジトリごとに git 組み込みのファイル監視（`core.fsmonitor`）をオンにして、状態の読み取りを速くできます。どのリポジトリもオンにするまではオフです。オンにすると、そのリポジトリの git の設定に書き込みます。
- Finder でファイルを選んで Stash Save を開くと、選んだファイルの変更だけを退避できます（`git stash push -- <パス>`）。ほかの変更は手元に残ります。「未追跡ファイルも含める」を選ぶと、未追跡のファイルも選んだものだけを退避します（[#76](https://github.com/kajisho5/Terrapin/issues/76)）。
- Reset に Keep（`git reset --keep`）を足しました。ブランチの先端を動かし、コミットしていない変更は残します。その変更のあるファイルが戻す先との差と重なるときは、何も変えずに止まり、重なったファイルを出します（[#78](https://github.com/kajisho5/Terrapin/issues/78)）。
- Show Log で変更の中身を探せます。「増減した文字（-S）」はその文字の数が変わったコミットを、「変更行の正規表現（-G）」は追加・削除した行が正規表現に当たるコミットを探します。大きなリポジトリでは時間がかかるので、途中で止められます（[#77](https://github.com/kajisho5/Terrapin/issues/77)）。
- Show Log のコミットの行と変更ファイルのショートカットメニューから、リモート（origin）のページを開くか、リンクをコピーできます。GitHub・GitLab・Bitbucket と、自前のホストの GitHub・GitLab に対応します。Terrapin は https のリンク（リモートの URL に入った資格情報は除く）を作ってブラウザに渡すだけで、自分では通信しません（[#79](https://github.com/kajisho5/Terrapin/issues/79)）。
- Finder でファイルかフォルダを 1 つ選ぶと、ショートカットメニューの「Terrapin」に「リモートのページを開く」と「リモートのリンクをコピー」が出ます。リンクはいまのコミット（HEAD）のハッシュで指すので、後でブランチが動いても同じ中身を指します。フォルダの空白部分でメニューを開いたときは、開いているフォルダが対象です。リモート（origin）のホストが分からないとき、未追跡・無視のものを選んだとき、2 つ以上選んだときは出ません。Show Log と同じく、Terrapin は https のリンクを作ってブラウザかクリップボードに渡すだけで、自分では通信しません（[#79](https://github.com/kajisho5/Terrapin/issues/79)）。
- Rebase で、載せ替えるコミットの上に積んだブランチも一緒に動かせます（「この上に作ったブランチも動かす」、`git rebase --update-refs`）。動くブランチの名前は、実行する前に画面と確認に出ます。Squash・Reword・並べ替えと一緒に使えます。git 2.38 以降が要ります。それより古い git では選べず、理由が出ます。選択肢の初めの値は、利用者の設定 `rebase.updateRefs` です（[#85](https://github.com/kajisho5/Terrapin/issues/85)）。
- 「パッチの適用」に「クリップボードから」を足しました。コピーした差分の文字（チャットで受け取ったものなど）を、ファイルに保存せずに当てられます。Stash の一覧には「パッチとして保存…」を足しました。`git apply` で当て直せるパッチになり、未追跡のファイルとバイナリも入ります。Stash は一覧に残ります（[#83](https://github.com/kajisho5/Terrapin/issues/83)）。
- Blame で、選んだ行の履歴を見られます。行をクリックし、Shift を押しながら別の行をクリックして範囲を選び、「選んだ行の履歴」を押します。Show Log が開き、その行を変えたコミットだけが並びます。差分も範囲の中の変更だけです（`git log -L`）。この履歴では表示範囲の切り替え、ハッシュ・変更パス・変更の中身での検索、統計は使えません。`git log -L` は起点が 1 つで、パスの指定と一緒には使えないためで、画面にもそう出ます。コミットしていない変更のある行は辿れず、Blame に理由が出ます（[#87](https://github.com/kajisho5/Terrapin/issues/87)）。
- Clone・Fetch・Pull・Push・Sync が 30 秒以上かかり、その画面が手前にないときに終わると、macOS の通知で知らせます。初めはオフです。設定の「一般」でオンにしたときに、macOS が通知の許可を尋ねます。通知を押すと、その画面が手前に出ます。通知に出すのは操作の名前とリポジトリのフォルダの名前だけで、リモートの URL は出しません。通知が許可されていないときは、設定にそのことと直し方が出ます（[#84](https://github.com/kajisho5/Terrapin/issues/84)）。
- Clone の画面に「取り方」を足しました。「過去のファイルの中身は、必要になったときに取る」（`git clone --filter=blob:none`）を選ぶと、いまのファイルと履歴の全部を取り、過去のファイルの中身は省きます。「履歴を浅く取る」（`--depth`）を選ぶと、指定した数のコミットだけを取ります。リモートが対応していないときと、`file://` でない手元のパスから Clone したときは、git がこの指定を無視します。そのときは Clone のあとで効かなかったことを知らせます。部分クローンのリポジトリでは Blame と Show Log の画面に、足りない中身を取るために通信が起きることを出します（[#82](https://github.com/kajisho5/Terrapin/issues/82)）。
- 設定の「高速化」タブで、リポジトリを定期的な手入れ（`git maintenance`）に登録したり、登録を外したりできます。登録すると、利用者の git の設定（global）の `maintenance.repo` にそのリポジトリを書き、`~/Library/LaunchAgents` に 3 つの plist を置いて launchd に登録します（`git maintenance start`）。Terrapin が自分から登録することはなく、ボタンを押したあとにも確認を出します。git の既定では裏で Fetch（prefetch）もしますが、Terrapin から登録したときは、通信しないよう `maintenance.prefetch.enabled=false` を書きます（[#91](https://github.com/kajisho5/Terrapin/issues/91)）。launchd への登録に失敗したときは、その登録が書いたものを元に戻します。`maintenance.repo` に足した行と、足した設定を消します。登録の前に plist が 1 つも無かったときは、git が先に書いた plist も消します。前からあった plist には触りません（[#104](https://github.com/kajisho5/Terrapin/issues/104)）。
- 設定の「フック」タブに「git が動かすフック」の節を足しました。リポジトリを選ぶと、そのリポジトリで git 自身が動かすフックを並べます。置き場所（`.git/hooks`、または `core.hooksPath` の指す先と、その設定の範囲）、実行されるフック、実行権がなく git に無視されるフック、見本のファイル（`*.sample`）の数が分かります。git 2.54 以降では git の設定に書いたフック（`hook.<名前>.command`）も並べます。見るだけの一覧で、Terrapin はこれらのファイルを書き換えず、実行もしません。読むときに、リポジトリの設定に書かれたプログラムを動かすこともありません（[#88](https://github.com/kajisho5/Terrapin/issues/88)）。
- Show Log の上の帯にある 3 つのメニュー（表示範囲・検索の対象・検索語の解釈）の幅を、表示している名前に合わせました。表示範囲の名前が「すべてのブラ…」のように途中で切れなくなります。長いブランチ名は中間を省略し、メニューにポインタを置くと名前の全体が出ます。言葉の長い言語でも、検索の細かい指定が帯に残るようになりました。これまでは、通常の窓の幅でも全部が「ほかの項目」のメニューへ移り、帯の半分が空いていました。
- 設定の「高速化」タブで、リポジトリを定期的な手入れ（`git maintenance`）に登録したり、登録を外したりできます。登録すると、利用者の git の設定（global）の `maintenance.repo` にそのリポジトリを書き、`~/Library/LaunchAgents` に 3 つの plist を置いて launchd に登録します（`git maintenance start`）。Terrapin が自分から登録することはなく、ボタンを押したあとにも確認を出します。git の既定では裏で Fetch（prefetch）もしますが、Terrapin から登録したときは、通信しないよう `maintenance.prefetch.enabled=false` を書きます（[#91](https://github.com/kajisho5/Terrapin/issues/91)）。
- ショートカット: ショートカット App と Spotlight に出るアクションを 2 つ足しました。「リポジトリの状態を取得」はブランチ、変更の数、上流との差を返します（値は `terrapin status --json` と同じ）。「Terrapin の画面を開く」はファイルやフォルダについて Commit・Log・Diff・Check for Modifications・Push・Pull・Fetch の画面を開きます。するのは状態を読むことと画面を開くことだけで、自分でコミットや Push はせず、通信もしません。ショートカット App からの実行はまだ Mac で確かめていません。`docs/SHORTCUTS.md`（[#90](https://github.com/kajisho5/Terrapin/issues/90)）。
- 取り込み済みのブランチの掃除（Clean Up Branches）: 手元のブランチのうち、取り込み先（既定は現在のブランチの上流）から辿れるものを並べ、選んだものをまとめて削除します。消すのは手元のブランチだけで、リモート側は変えません。現在のブランチ、別の作業ツリーで使用中のブランチ、取り込まれていないコミットのあるブランチは、理由を出して候補から外します。上流が消えていて取り込み先から辿れないブランチ（まとめて 1 個のコミットにして取り込まれた可能性のあるもの）は候補に出しますが、初めはチェックを入れません。消す前に先端のハッシュと上流の設定を控えるので、同じ窓の「元に戻す」で戻せます。控えたコミットは `refs/terrapin/undo/` の参照に結んで残します。この参照はブランチの一覧と Log の「すべてのブランチ」に出さず、Push の「すべてのブランチを送る」でも送りません。mirror のリモート（`remote.<名前>.mirror`）があるリポジトリでは、この参照を作りません（mirror のリモートへの Push は参照を全部送るため）。その場合は、git の掃除（約 2 週間あと）が済むと元に戻せないことがある、と窓に出します。Finder のショートカットメニュー、Browse All Refs、メニューバー、`terrapin branch-cleanup` から開けます（[#86](https://github.com/kajisho5/Terrapin/issues/86)）。
- 直前の操作の取り消し（Undo Last Operation）: Terrapin の画面で行った直前の操作を、行う前の状態に戻します。対象は Commit（Amend を含む）、Reset、Merge、Rebase、手元のブランチの削除（Clean Up Branches を含む）、Stash の破棄です。窓に、戻るもの（ブランチの先端のハッシュ、コミットの数、コミットしていなかったファイル）と戻らないものを出します。「取り消す」を押すまで何も変えません。取り消せるのは直前の 1 件だけで、やり直しはありません。操作のあとにブランチが動いていたとき（ターミナルでコミットした、など）、途中の操作があるとき、直前の操作が Push やリモート側の削除だったときは、理由を出して取り消しません。取り消しがいまのコミットしていない変更を上書きするときは、先に Stash に退避します。そのチェックを外すと取り消せません。競合で止まり、あとから終えた Merge や Rebase と、Pull は控えないので、ここでは取り消せません。このために、これらの操作の前後でブランチの位置を控えます（`~/Library/Application Support/Terrapin/undo/`）。Reset（Hard）の前には、コミットしていない変更もコミットの形にして `refs/terrapin/undo/` に残します。Finder のショートカットメニュー（Show Reflog の下）、メニューバー、`terrapin undo-last` から開けます（[#89](https://github.com/kajisho5/Terrapin/issues/89)）。

### 安全
- 競合の画面の「解決済みにする」は `git add` の前にファイルに競合の印（`<<<<<<<`・`=======`・`>>>>>>>`、diff3 形式の `|||||||`）が残っていないかを確かめ、残っていれば何行目かを出します。それでも解決済みにすることもできます。バイナリのファイルと、印に見えるだけの行（競合の外の `=======` の下線など）では止めません。「自分側を採用」「相手側を採用」は変わりません。
- Terrapin が自分で状態を読むとき（Finder のバッジのため）は、そのリポジトリの設定に書かれたプログラム（`core.fsmonitor` のフック、`filter.<名前>.clean` / `smudge` / `process`。サブモジュールの設定と `include.path` で読ませたファイルのものも）を動かしません。組み込みのファイル監視（`core.fsmonitor=true`）と、利用者自身の global の設定はそのまま使います。設定の「高速化」タブに、そうした設定のあるリポジトリを出し、リポジトリを信頼すれば（Terrapin の設定に保存。リポジトリの中には書きません）使うようにできます。自分で押した操作（Commit、Diff、Pull など）は、ターミナルの git と同じ動きです。
- フォルダの持ち主が今の利用者と違うために git が断ったとき（"detected dubious ownership"、`safe.directory`）、エラーの欄に理由と、そのフォルダだけを例外に足すコマンドを出します。Finder では、そのフォルダの Terrapin のメニューに理由と「Trust This Folder (safe.directory)...」が出ます。押すと確認が出て、そのフォルダ 1 つだけを利用者の Git の設定（global）に足します。Terrapin が自動で足すことはなく、`*` は使いません。`terrapin status` も同じ理由を出します（[#80](https://github.com/kajisho5/Terrapin/issues/80)）。

### 通信
- 新しいバージョンの確認は初期設定でオフです。設定の「一般」でオンにするまで、Terrapin は自分から通信しません。「今すぐ確認」は押したときだけ問い合わせます。
- Terrapin が自分から通信できる箇所は、新しいバージョンの確認だけです。通信の API が `App/Sources/UpdateNotifier.swift` のほかに現れると、CI の検査（`Scripts/check-network-use.py`）が失敗します。
- アクセス解析、クラッシュの報告、利用状況の送信はありません。

### ライセンス
- Apache-2.0。

### 動く環境
- macOS 15 以降で確認しています。macOS 14 は未確認です（アプリの対応下限は macOS 14）。
- Git が必要です（Xcode のコマンドラインツール、または Homebrew の git）。

### 既知の制限
`docs/VERIFICATION.md` の「自動では確かめられていないこと」から、利用者に関係するものです。
- Finder のショートカットメニューとツールバーのボタンを実際に押す操作は、未確認です。
- ブランチの切り替えやコミットのあと、Finder のバッジが変わる様子の目視は、未確認です。
- 認証つきの通信（HTTPS のパスワード、ssh の鍵のパスフレーズ、ホスト鍵の確認）は、未確認です。
- アプリを移動・置き換えたときの、常駐サービスの登録し直しは、未確認です。
- Git LFS のロックは Mac の実行機でテスト用のサーバーを相手に確かめましたが、実際の LFS サーバーでは未確認です。実際の SVN サーバー相手の動作、Daemon の画面操作、画像の差分の見た目も未確認です。
- 英語の画面を Mac の実機で見た確認はしていません。Homebrew からのインストールと、Dropbox や iCloud のフォルダと並べたときの見え方も、未確認です。
- 長い時間の安定性は未確認です。約 300 回の操作を続けるテストは Mac の実行機で通り、常駐サービスと拡張のメモリは増えませんでした。
- 署名・公証をした dmg での動作は、今の機能がそろったアプリでは再確認していません。
- macOS 14 での動作は未確認です。
- Mac の実機で、通信を観測した確認はしていません。
- 自動アップデートの仕組みはありません。新しいバージョンの知らせは設定でオンにしたときだけ出ます。新しい dmg のアプリで置き換え、一度開いてください（常駐サービスを自動で登録し直します）。
