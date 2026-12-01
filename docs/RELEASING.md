# Releasing

[日本語](#リリースの手順)

How a version of Terrapin gets published. The short form: **merge a pull request that raises the version into `main`, and that version is published automatically.** Nobody pushes a tag or presses a publish button.

The owner decided on 2026-12-01 to publish automatically (before that, every release was created as a draft and the owner published it by hand; see chapter 0 of [RELEASE_PLAN.md](RELEASE_PLAN.md), in Japanese).

## What happens

1. A pull request that changes `MARKETING_VERSION` in `Config/Base.xcconfig` is merged into `main`.
2. The `release` workflow (`.github/workflows/release.yml`) starts by itself and runs four jobs in order:
   1. **prepare** (`Scripts/release-prepare.py`): reads the version, checks that neither a published release nor a tag `v<version>` exists yet, and checks that `CHANGELOG.md` has a dated section for the version. If the release already exists, the run ends here successfully without building anything.
   2. **sign and notarize**: builds the app, signs it with Developer ID, has Apple notarize it and makes `Terrapin-<version>.dmg` (the shared workflow in `kajisho5/runway`).
   3. **verify**: opens the notarized dmg on a Mac runner, checks the notarization and Gatekeeper, and runs the smoke test on the app inside it. Nothing is published unless this job succeeds.
   4. **publish** (`Scripts/release-publish.py`): creates the GitHub release with the dmg attached. GitHub creates the tag `v<version>` on the commit that was built. The release notes are the section for that version in `CHANGELOG.md`, in English and Japanese.
3. The Homebrew tap (`kajisho5/homebrew-tap`) looks for a new published release once a day and rewrites its cask. Terrapin holds no key that can write to the tap.

In the rehearsal on 2026-11-30 (run 46536792347), the four jobs took about 23 minutes in total.

## Releasing a new version

1. While you work, write the changes under `## Unreleased` (English half) and `## 未公開` (Japanese half) at the top of `CHANGELOG.md`. If the sections are not there, create them:

   ```sh
   python3 Scripts/bump-version.py --start-unreleased
   ```
2. When the changes are ready to ship, prepare the release on a branch:

   ```sh
   python3 Scripts/bump-version.py 0.2.0            # the date defaults to today (UTC); --date YYYY-MM-DD sets it
   python3 Scripts/release-notes.py 0.2.0           # prints the release notes, to read them before publishing
   python3 -m unittest discover -s Scripts/tests
   ```

   `bump-version.py` changes `MARKETING_VERSION`, turns the unreleased sections of `CHANGELOG.md` into `## 0.2.0 (YYYY-MM-DD)` and `## 0.2.0（YYYY-MM-DD）`, and sets `version` and `status` in `site/src/content/release.json`. It only edits files; it does not commit or publish.
3. Open a pull request with those changes and merge it into `main`. **Merging is publishing.** Do not merge until the version should go out.
4. Watch the `release` run in the Actions tab. When it is green, check the [Releases page](https://github.com/kajisho5/Terrapin/releases): the release is there, it is marked Latest, and the attached file is named `Terrapin-0.2.0.dmg`.
5. The tap picks the release up at its next daily run (19:23 UTC). To have it sooner, run the `update-cask` workflow by hand in the Actions tab of `kajisho5/homebrew-tap`.

## The first release (0.1.0)

`MARKETING_VERSION` is already `0.1.0`, so the first release does not change `Config/Base.xcconfig` and the automatic trigger does not fire. It is published with one manual run:

1. Remove the "unreleased" marks, without changing the version:

   ```sh
   python3 Scripts/bump-version.py --release-current
   ```

   This dates the `0.1.0` sections of `CHANGELOG.md`, sets `status` to `released` in `site/src/content/release.json` (the website then shows a Download link to the latest release), and rewrites the sentences in `README.md`, `README.ja.md`, `CONTRIBUTING.md`, `SECURITY.md` and `CHANGELOG.md` that say Terrapin has not been released.
2. Merge those changes into `main`.
3. Start the workflow on `main` with the tag and with publishing turned on:

   ```sh
   gh api -X POST repos/kajisho5/Terrapin/actions/workflows/release.yml/dispatches \
     -f ref=main -f 'inputs[release_tag]=v0.1.0' -f 'inputs[publish]=true'
   ```

   In the browser: Actions > release > Run workflow, branch `main`, `release_tag` = `v0.1.0`, `publish` checked.
4. After the release is published, put the current `packaging/homebrew-tap/` contents into `kajisho5/homebrew-tap` (the cask with the `binary` line, and `update-cask.yml` with the daily schedule turned on), then run `update-cask` there once and check that `Casks/terrapin.rb` now has version `0.1.0`.

Between steps 2 and 3 the website and the README already link to the latest release, which does not exist until the run finishes. Start step 3 right after the merge.

## The three triggers

| Trigger | When | Result |
|---|---|---|
| Automatic | A push to `main` that changes `Config/Base.xcconfig` | Publishes `v<MARKETING_VERSION>` if it has neither a published release nor a tag. Otherwise ends successfully without building. |
| Manual | Actions > release > Run workflow | `release_tag` empty: builds, notarizes and verifies, and leaves the dmg in the run's Artifacts. `release_tag` set: also creates a draft release. `release_tag` set and `publish` checked: publishes. |
| Tag push | Someone pushes a tag `v*` | Creates a draft release for that tag. A person publishes it in the browser. |

Tags with a hyphen (`v0.0.1-test`) are for trials. Their releases are marked as pre-releases, are never marked Latest, and the tap ignores them.

## What stops a release

`prepare` fails, before anything is built, when:

- the tag does not look like `v0.1.0` or `v0.0.1-test`;
- publishing is requested and the tag's version (the part before a hyphen) differs from `MARKETING_VERSION`;
- publishing is requested from a branch other than `main`;
- publishing is requested and the `CHANGELOG.md` section for the version is still marked unreleased, is missing, is empty, or differs between English and Japanese;
- the tag already exists on a different commit (manual publishing only).

On the automatic trigger, a `MARKETING_VERSION` with a hyphen is not published (the run ends with a warning).

`publish` does not create a second release for a tag that already has a published one. It also fails if the dmg from the build is not named `Terrapin-<tag without v>.dmg`, because the cask downloads the file by that name.

Only one `release` run works at a time. A second one waits for the first to finish.

## When a run fails

Nothing is published and no tag is created until the last job succeeds, so a failed run leaves nothing to clean up in most cases.

| State | What to do |
|---|---|
| The build, the notarization or the verification failed for a passing reason (Apple's service, a runner) | In the Actions tab, open the run and choose "Re-run failed jobs". |
| The code needs a fix | Merge the fix into `main`. The automatic trigger does not fire again (the version file did not change), so start the workflow by hand on `main` with `release_tag` = `v<version>` and `publish` checked (the command in "The first release", with the version replaced). |
| A draft release for the tag is left over (from a trial or an earlier manual run) | Nothing. The next run that reaches `publish` deletes the draft of the same tag and creates the release again. |
| The tag exists but there is no release | The automatic trigger does not publish in this state (it ends with a warning). If the tag is on the commit at the head of `main`, start the workflow by hand with `publish` checked. If it is on another commit, the owner deletes the tag (see "Withdrawing a release") and then starts the workflow by hand. |
| The release was published but is wrong | A published release is never overwritten. Either ship the fix as the next version (`python3 Scripts/bump-version.py 0.2.1`), or withdraw the release (below) and publish again. |

## Withdrawing a release

Only the owner can do this, in the browser. Claude's working environment cannot delete releases or tags (HTTP 403).

1. Open <https://github.com/kajisho5/Terrapin/releases>. Next to the release, click the trash icon (Delete), then **Delete this release**.
2. Deleting a release does not delete its tag. Open <https://github.com/kajisho5/Terrapin/tags>, open the menu (…) of the tag and choose **Delete tag**.
3. Revert the pull request that prepared the release, so that `CHANGELOG.md`, the README and the website no longer say the version is released. While `main` still has a dated section for a version without a release, the next change to `Config/Base.xcconfig` publishes that version again.
4. If the tap already picked the release up, `Casks/terrapin.rb` in `kajisho5/homebrew-tap` points to a file that no longer exists. Revert that commit in the tap.

## Permissions and safety

- The workflow's token is read-only except in the `publish` job, which has `contents: write` to create the release and the tag.
- Workflow inputs and branch names reach the scripts through environment variables, not by being pasted into shell commands. The tag is checked against a fixed pattern (letters, digits, periods and hyphens) before it is used.
- A release and its tag created by the workflow's own token do not start another workflow run (GitHub's rule), so publishing does not trigger the tag-push path.

## Not verified yet

These can only be checked on GitHub Actions, and have not been run yet:

- The automatic trigger itself: that a push to `main` changing only other files does not start the workflow, and that tag pushes still start it with `paths` set.
- Publishing: that `gh release create` without `--draft` creates the tag on the built commit, and marks the release Latest.
- Replacing a leftover draft, and the list of releases including drafts as seen by the workflow's token.
- The labels of the buttons for deleting a tag in the browser (the steps for deleting a release are from GitHub's documentation).

---

# リリースの手順

[English](#releasing)

Terrapin のバージョンを公開する手順です。要点は 1 つです。**バージョンを上げるプルリクエストを `main` にマージすると、そのバージョンが自動で公開されます**。タグを送る人も、公開のボタンを押す人もいません。

自動で公開することは、持ち主が 2026-12-01 に決めました。それまでは、リリースを必ず下書きで作り、持ち主が手で公開する決まりでした（[RELEASE_PLAN.md](RELEASE_PLAN.md) の 0 章）。

## 起きること

1. `Config/Base.xcconfig` の `MARKETING_VERSION` を変えるプルリクエストが `main` にマージされる。
2. `release` のワークフロー（`.github/workflows/release.yml`）がひとりでに始まり、4 つのジョブを順に動かす。
   1. **タグ名を決める**（`Scripts/release-prepare.py`）: バージョンを読み、公開済みのリリースもタグ `v<バージョン>` もまだ無いことと、`CHANGELOG.md` にそのバージョンの日付つきの節があることを確かめる。リリースが既にあれば、何もビルドせず、ここで成功として終わる。
   2. **署名と公証**: アプリをビルドし、Developer ID で署名し、Apple の公証を受けて、`Terrapin-<バージョン>.dmg` を作る（`kajisho5/runway` の共通ワークフロー）。
   3. **署名済みアプリの疎通確認**: 公証済みの dmg を Mac の実行機で開き、公証と Gatekeeper の判定を確かめ、中のアプリで疎通確認を行う。このジョブが成功しないかぎり、何も公開されない。
   4. **リリースに添付**（`Scripts/release-publish.py`）: dmg を添付した GitHub のリリースを作る。タグ `v<バージョン>` は、ビルドしたコミットに GitHub が作る。リリースの本文は `CHANGELOG.md` のそのバージョンの節（英語と日本語）から作る。
3. Homebrew の tap（`kajisho5/homebrew-tap`）が 1 日 1 回、新しい公開リリースを探し、Cask を書き換える。Terrapin の側には tap に書き込める鍵を置いていない。

2026-11-30 の予行演習（実行 46536792347）では、4 つのジョブの合計が約 23 分でした。

## 新しいバージョンを出す

1. 作業のあいだ、変更は `CHANGELOG.md` の先頭の `## Unreleased`（英語の半分）と `## 未公開`（日本語の半分）に書きためる。節が無ければ作る。

   ```sh
   python3 Scripts/bump-version.py --start-unreleased
   ```
2. 出す準備ができたら、ブランチで公開の準備をする。

   ```sh
   python3 Scripts/bump-version.py 0.2.0            # 日付は省くと今日（UTC）。--date YYYY-MM-DD で指定できる
   python3 Scripts/release-notes.py 0.2.0           # リリースの本文を出す（公開の前に読むため）
   python3 -m unittest discover -s Scripts/tests
   ```

   `bump-version.py` は `MARKETING_VERSION` を変え、`CHANGELOG.md` の未公開の節を `## 0.2.0 (YYYY-MM-DD)` と `## 0.2.0（YYYY-MM-DD）` にし、`site/src/content/release.json` の `version` と `status` を直す。ファイルを直すだけで、コミットも公開もしない。
3. その変更でプルリクエストを作り、`main` にマージする。**マージが公開です**。出してよくなるまで、マージしない。
4. Actions タブで `release` の実行を見る。緑になったら、[Releases のページ](https://github.com/kajisho5/Terrapin/releases)で、リリースがあること、Latest の印が付いていること、添付の名前が `Terrapin-0.2.0.dmg` であることを確かめる。
5. tap は次の毎日の実行（19:23 UTC）でリリースを拾う。早く拾わせたいときは、`kajisho5/homebrew-tap` の Actions タブで `update-cask` を手動で実行する。

## 最初の公開（0.1.0）

`MARKETING_VERSION` は既に `0.1.0` なので、最初の公開では `Config/Base.xcconfig` が変わらず、自動のきっかけは動きません。手動の実行 1 回で公開します。

1. バージョンを変えずに、「未公開」の印を外す。

   ```sh
   python3 Scripts/bump-version.py --release-current
   ```

   `CHANGELOG.md` の `0.1.0` の節に日付が入り、`site/src/content/release.json` の `status` が `released` になる（紹介サイトのダウンロードが、最新のリリースへのリンクになる）。`README.md`・`README.ja.md`・`CONTRIBUTING.md`・`SECURITY.md`・`CHANGELOG.md` の「まだ公開していない」という文も、公開後の文に変わる。
2. その変更を `main` にマージする。
3. `main` で、タグ名を入れ、公開をオンにしてワークフローを始める。

   ```sh
   gh api -X POST repos/kajisho5/Terrapin/actions/workflows/release.yml/dispatches \
     -f ref=main -f 'inputs[release_tag]=v0.1.0' -f 'inputs[publish]=true'
   ```

   画面から行うときは、Actions → release → Run workflow で、ブランチを `main`、`release_tag` を `v0.1.0` にし、`publish` にチェックを入れる。
4. リリースが公開されたら、`packaging/homebrew-tap/` の今の中身を `kajisho5/homebrew-tap` に置く（`binary` の行のある Cask と、毎日の実行を有効にした `update-cask.yml`）。そのあと tap で `update-cask` を 1 回実行し、`Casks/terrapin.rb` のバージョンが `0.1.0` になったことを確かめる。

2 と 3 のあいだは、紹介サイトと README が最新のリリースへリンクしていますが、そのリリースは実行が終わるまでありません。マージしたら、すぐに 3 を始めてください。

## 3 つのきっかけ

| きっかけ | いつ | 結果 |
|---|---|---|
| 自動 | `Config/Base.xcconfig` を変える変更が `main` に入ったとき | `v<MARKETING_VERSION>` に公開済みのリリースもタグも無ければ、公開する。あれば、ビルドせずに成功として終わる。 |
| 手動 | Actions → release → Run workflow | `release_tag` が空: ビルド・公証・疎通確認をして、dmg を実行の Artifacts に置く。`release_tag` を入れる: 下書きのリリースも作る。`release_tag` を入れて `publish` にチェック: 公開する。 |
| タグの push | 人が `v*` のタグを送ったとき | そのタグの下書きのリリースを作る。公開は、人が画面で行う。 |

ハイフン入りのタグ（`v0.0.1-test`）は試験用です。リリースには試験用の印（pre-release）が付き、Latest にはならず、tap も拾いません。

## 公開を止める確認

次のどれかに当たると、「タグ名を決める」が、ビルドの前に失敗します。

- タグ名が `v0.1.0` や `v0.0.1-test` の形でない。
- 公開を頼んだのに、タグのバージョン（ハイフンの前まで）が `MARKETING_VERSION` と食い違う。
- `main` でないブランチから公開を頼んだ。
- 公開を頼んだのに、`CHANGELOG.md` のそのバージョンの節が、未公開のまま・無い・本文が空・英語と日本語で食い違う、のどれかになっている。
- タグが別のコミットに既にある（手動の公開のときだけ）。

自動のきっかけでは、ハイフン入りの `MARKETING_VERSION` は公開しません（警告を出して終わります）。

「リリースに添付」は、公開済みのリリースがあるタグに、2 つ目のリリースを作りません。ビルドでできた dmg の名前が `Terrapin-<タグから v を除いたもの>.dmg` でないときも失敗します。Cask がこの名前でダウンロードするためです。

`release` の実行は同時に 1 つしか進みません。2 つ目は、1 つ目が終わるまで待ちます。

## 失敗したときのやり直し

最後のジョブが成功するまで、何も公開されず、タグも作られません。そのため、失敗した実行のあとに片づけるものは、たいていありません。

| 状態 | やること |
|---|---|
| ビルド・公証・疎通確認が、一時的な理由（Apple の側、実行機）で失敗した | Actions タブでその実行を開き、「Re-run failed jobs」を選ぶ。 |
| コードを直す必要がある | 直しを `main` にマージする。自動のきっかけは、もう動かない（バージョンのファイルが変わっていないため）。`main` で、`release_tag` を `v<バージョン>`、`publish` をオンにして手動で始める（「最初の公開」のコマンドの、バージョンを置き換えたもの）。 |
| そのタグの下書きのリリースが残っている（試験や、前の手動の実行の残り） | 何もしない。次に「リリースに添付」まで進んだ実行が、同じタグの下書きを消して作り直す。 |
| タグだけがあり、リリースが無い | この状態では、自動のきっかけは公開しない（警告を出して終わる）。タグが `main` の先頭のコミットにあるなら、`publish` をオンにして手動で始める。別のコミットにあるなら、持ち主がタグを消し（下の「リリースを取り下げる」）、そのあと手動で始める。 |
| 公開したリリースに誤りがある | 公開済みのリリースは、上書きしない。直しを次のバージョンとして出す（`python3 Scripts/bump-version.py 0.2.1`）か、リリースを取り下げて（下）公開し直す。 |

## リリースを取り下げる

持ち主だけが GitHub の画面でできます。Claude の作業環境からは、リリースもタグも消せません（HTTP 403）。

1. <https://github.com/kajisho5/Terrapin/releases> を開く。そのリリースの横のごみ箱のアイコン（Delete）を押し、**Delete this release** を押す。
2. リリースを消しても、タグは残る。<https://github.com/kajisho5/Terrapin/tags> を開き、そのタグのメニュー（…）から **Delete tag** を選ぶ。
3. 公開の準備をしたプルリクエストを取り消す（revert）。`CHANGELOG.md`・README・紹介サイトが「公開済み」と言わないようにするため。リリースの無いバージョンの日付つきの節が `main` に残っていると、次に `Config/Base.xcconfig` が変わったとき、そのバージョンがもう一度公開される。
4. tap がそのリリースを既に拾っていたら、`kajisho5/homebrew-tap` の `Casks/terrapin.rb` はもう無いファイルを指している。tap でそのコミットを取り消す。

## 権限と安全

- ワークフローのトークンは読むだけ。「リリースに添付」のジョブだけが、リリースとタグを作るための `contents: write` を持つ。
- ワークフローの入力とブランチ名は、シェルのコマンドに貼り付けず、環境変数でスクリプトに渡す。タグ名は、使う前に、決まった形（英数字・ピリオド・ハイフン）かどうかを確かめる。
- ワークフロー自身のトークンで作ったリリースとタグは、別のワークフローの実行を始めない（GitHub の決まり）。そのため、公開しても、タグの push の経路は動かない。

## まだ確かめていないこと

GitHub Actions の上でしか確かめられず、まだ動かしていないものです。

- 自動のきっかけそのもの。ほかのファイルだけを変える `main` への push ではワークフローが始まらないこと。`paths` を書いても、タグの push では始まること。
- 公開。`--draft` を付けない `gh release create` がビルドしたコミットにタグを作り、リリースに Latest の印を付けること。
- 残っていた下書きの置き換え。ワークフローのトークンで読むリリースの一覧に、下書きが入ること。
- 画面でタグを消すボタンの名前（リリースを消す手順は、GitHub の文書で確かめた）。
