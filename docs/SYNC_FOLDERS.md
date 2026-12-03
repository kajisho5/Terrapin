# 同期アプリ（iCloud Drive・Dropbox など）のフォルダと Terrapin

Issue #35「Dropbox・iCloud Drive など他アプリのバッジと重なる場合の扱い」を調べた結果と、Terrapin での扱いです。
調べた日: 2026-11-30。書いてあることは、下の資料で確かめた事実だけです。確かめられなかったことは「未確認」に分けました。

## 1. 分かったこと

### 1-1. Finder Sync 拡張が同じフォルダを受け持つとき
- Finder Sync 拡張は、自分が受け持つフォルダ（監視フォルダ）を登録し、その中の項目にバッジとショートカットメニューを出す仕組みです。
  Apple は「ローカルのフォルダをリモートと同期するアプリのためのもので、Finder の見た目を変える汎用の道具ではない」と書いています。
  - https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/Finder.html
- **2 つの拡張が同じフォルダを受け持つと、Finder はどちらか 1 つを選ぶだけで、もう片方は働きません。** 選び方は決まっている（でたらめではない）が、重なれば必ずどちらかが壊れる、と Apple の技術者（DTS）が答えています（2024 年 10 月）。
  - https://developer.apple.com/forums/thread/766680
- 片方の拡張の監視フォルダが、もう片方の監視フォルダの中にある（入れ子）場合も同じで、「Finder はこれを考慮しないので、入れ子の中では片方が働かない」と Apple の技術者が答えています（2025 年 11 月）。
  - https://developer.apple.com/forums/thread/806607
- iCloud Drive は Finder Sync 拡張そのものではないが、「明らかに自分のものと言えるフォルダ」ではないので、そこに拡張を向けると「おかしなことが起きる」と Apple の技術者が答えています（2024 年 6 月）。
  - https://developer.apple.com/forums/thread/737283

### 1-2. File Provider と Finder Sync
- 1 つのフォルダの「持ち主」は 1 つだけなので、File Provider（複製型）と Finder Sync は競合する、と Apple の技術者が答えています（2026 年 1 月）。
  そのうえで「試してはいないが、File Provider が Finder Sync より優先され、Finder Sync 拡張は読み込まれても見えない・役に立たない形になっても驚かない」とも書いています。
  - https://developer.apple.com/forums/thread/811180
- 「同期」をするアプリにとって、Finder Sync はほぼ File Provider（複製型）に置き換わった、と Apple の技術者が書いています（2025 年 11 月）。
  - https://developer.apple.com/forums/thread/806607
- 1 つのアプリが Finder Sync と File Provider の両方を使うことはできない、と Apple の技術者が答えています（2022 年 10 月）。
  - https://developer.apple.com/forums/thread/718381

### 1-3. 各同期アプリの今の作り
| アプリ | Finder との統合 | 置き場所 | 資料 |
|---|---|---|---|
| Dropbox | File Provider。macOS 12.5 以降が必要。 | `~/Library/CloudStorage`。File Provider を使う Dropbox では場所を変えられない。 | https://help.dropbox.com/installs/macos-support-for-expected-changes |
| Dropbox（File Provider に移る前） | 資料に書いていない | 「ユーザフォルダの中」（`~/Dropbox`）。移したり、仕事用と個人用をつないだりすると、別の場所や別の名前になる。実際の場所は `~/.dropbox/info.json` に書かれる。 | https://help.dropbox.com/installs/locate-dropbox-folder |
| OneDrive | File Provider（macOS で使える Files On-Demand はこれだけ）。以前は Finder Sync 拡張でアイコンを出していたが、今はアイコンも File Provider が出す。 | `~/Library/CloudStorage/OneDrive-Personal` のような場所。変えられない。設定で選んだ場所（例 `~/OneDrive`）にはそこへのシンボリックリンクが作られる。 | https://techcommunity.microsoft.com/blog/onedriveblog/inside-the-new-files-on-demand-experience-on-macos/3058922 / https://support.microsoft.com/office/save-disk-space-with-onedrive-files-on-demand-for-mac-529f6d53-e572-4922-a585-e7a318c135f0 |
| Google Drive | ストリーミングでは File Provider（macOS 12.1 以降）。 | `~/Library/CloudStorage`。変えられない。 | https://support.google.com/drive/answer/12178485 |
| iCloud Drive | macOS の機能 | `~/Library/Mobile Documents`（下の「未確認」を参照） | — |

- iCloud Drive の「デスクトップと書類フォルダ」を入れると、`~/Desktop` と `~/Documents` の中身が iCloud Drive に保存されます。ほかのクラウドがこの 2 つを同期・管理しているなら、それを止める必要がある、と Apple は書いています。
  - https://support.apple.com/109344

### 1-4. macOS 15 / 26 での変化
- macOS 15.0 では、システム設定から Finder Sync 拡張を入切する画面が意図せず無くなった。Apple の技術者は「Finder Sync 拡張は廃止されておらず、macOS 15.0 でも完全に使える」と答え、macOS 15.2 beta 2 で画面が戻ったと書いています。
  - https://developer.apple.com/forums/thread/756711
- macOS 26 で、同期アプリの扱いが変わったという Apple の資料は見つかりませんでした（未確認）。

### 1-5. 同期フォルダの中に Git のリポジトリを置くこと
- Git の公式の FAQ は「Git のリポジトリのどの部分も、クラウドの同期サービスで同期しないこと」と書いています。
  オブジェクトの欠落、ファイルの変化や追加、壊れた参照などが起きうる。同期サービスはファイルを 1 つずつ同期し続け、リポジトリの作りを理解しない。更新の途中で同期されるとデータを失いやすい、という理由です。
  別の Mac とそろえるには push / pull を使うよう勧めています。
  - https://git-scm.com/docs/gitfaq （「How do I sync a working tree across systems?」）
- Dropbox は、特定のファイルやフォルダを同期しない「無視」の設定を案内しています（File Provider を使う Dropbox とそれ以前とで、付ける拡張属性の名前が違う。チームのアカウントでは使えない）。`.git` を名指しした案内は見つかりませんでした。
  - https://help.dropbox.com/sync/ignored-files

## 2. Terrapin での扱い（おすすめ）

**おすすめ: 監視フォルダが同期アプリのフォルダと重なるとき、設定の一覧でその行に短い注意を出すだけにする（追加は止めない）。**

理由:
- 重なると Finder がどちらか 1 つしか働かせないのは Apple の説明どおりで、Terrapin の側では直せない。どちらが選ばれるかは Apple も明かしていないので、「必ず出ない」とも言えない。だから止めずに「出ないことがある」と知らせるのが事実に合う。
- File Provider の中で Finder Sync 拡張が見えなくなる、というのは Apple の技術者の見込み（試していない）なので、拒否する根拠にはしない。
- Git の公式の FAQ がはっきり勧めていないことなので、同期フォルダの中では一言添える価値がある。
- 今の監視フォルダの決まり（入れ子は追加させない、`WatchedFolderRules`）と同じく、判定はパスだけで行う純粋な関数にでき、Linux でもテストできる。

作ったもの:
- `Packages/TerrapinCore/Sources/TerrapinCore/SyncFolderRules.swift`: パスがホームの `Library/Mobile Documents`、`Library/CloudStorage/<名前>`、`Dropbox` の中か、それらを中に含むかを返す。大文字小文字は区別しない。シンボリックリンクは呼び出し側の正規化（`PathKey.normalize`）で解決した先で判定する。
- 設定の「フォルダ」タブの各行の下に注意（`settings-folder-sync-note-<パス>`）。
- Finder Sync 拡張が働かないフォルダでも Commit・Diff・Log を開ける Finder の「サービス」（Issue #81、`docs/DESIGN.md` の 2.6）。

やらなかったこと（事実が足りないため）:
- Issue の案にある「重なっているフォルダでも、ショートカットメニューは使える」という案内。File Provider の中では Finder Sync 拡張そのものが働かない見込みとの説明があり、メニューだけ使えるという資料は見つからなかった。
- Desktop・Documents の iCloud 同期の判定。パスが変わらないので、この関数では見分けられない。
- `~/.dropbox/info.json` を読んで、移した Dropbox の場所を知ること。Finder の表示との関係が確かめられていないため。

## 3. 未確認
- iCloud Drive の置き場所 `~/Library/Mobile Documents`（iCloud Drive 本体は `com~apple~CloudDocs`）は、Apple の今の公式の資料では確かめられませんでした。Apple の開発者フォーラムの利用者の投稿や、第三者の記事にあるだけです。Apple の資料は「場所に頼らず `NSMetadataQuery` などで探すこと」と書いています（https://developer.apple.com/library/archive/technotes/tn2348/_index.html）。
- 2 つの拡張が重なったとき、Finder が**どちらを選ぶか**の決まり。
- File Provider のフォルダ（`~/Library/CloudStorage` の中）で、ほかのアプリの Finder Sync 拡張のバッジやショートカットメニューが実際に出るか（Apple の技術者も「試していない」）。
- File Provider に移る前の Dropbox が Finder Sync 拡張を使っていたか（Dropbox の資料に書いていない）。
- 仕事用と個人用をつないだときの、従来の Dropbox のフォルダの名前（例「Dropbox (…)」）。今の判定では `~/Dropbox` だけを見る。
- macOS 26 での変化。
- 実際に並べたときの見え方は、`docs/MANUAL_CHECK.md` の「14. 同期アプリと重なるとき」で確かめる。
