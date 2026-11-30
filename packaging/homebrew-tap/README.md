# homebrew-tap

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/kajisho5/Terrapin/main/docs/design/logo/final/png/horizontal-dark%402x.png">
    <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/kajisho5/Terrapin/main/docs/design/logo/final/png/horizontal-light%402x.png">
    <img alt="Terrapin" src="https://raw.githubusercontent.com/kajisho5/Terrapin/main/docs/design/logo/final/png/horizontal-light%402x.png" width="320">
  </picture>
</p>

[Homebrew](https://brew.sh) tap for [Terrapin](https://github.com/kajisho5/Terrapin), a Git client for the Mac that shows Git status badges and shortcut menus in Finder.

This tap is not part of Homebrew's official repositories. Terrapin is distributed here as a signed and notarized `.dmg` taken from the [GitHub Releases](https://github.com/kajisho5/Terrapin/releases) of Terrapin.

Requires macOS 14 (Sonoma) or later.

## Install

Install directly (Homebrew adds the tap automatically):

```sh
brew install --cask kajisho5/tap/terrapin
```

Homebrew requires explicit trust for taps that are not official, and installing directly trusts only the one package you install. If you prefer to add the tap first and trust all of it:

```sh
brew tap kajisho5/tap
brew trust --tap kajisho5/tap
brew install --cask terrapin
```

(Trust the whole tap only when you accept every cask in it. Homebrew's own documentation on this is linked below.)

After installing, open Terrapin once and turn on its Finder extension. See the [Terrapin README](https://github.com/kajisho5/Terrapin#readme) for the steps.

## Update

```sh
brew update
brew upgrade --cask terrapin
```

A GitHub Actions workflow in this repository ([update-cask.yml](.github/workflows/update-cask.yml)) checks once a day for a new public release of Terrapin, and rewrites `Casks/terrapin.rb` (version and SHA-256) if there is one. Drafts and pre-releases are ignored.

## Uninstall

```sh
brew uninstall --cask terrapin
```

This unregisters Terrapin's background service and quits the app before removing it. To also delete the files Terrapin created (settings and the files Terrapin keeps in `~/Library/Application Support/Terrapin`):

```sh
brew uninstall --cask --zap terrapin
```

Turning off the Finder extension is done in System Settings, not by Homebrew.

## Files in this repository

| Path | Purpose |
|---|---|
| `Casks/terrapin.rb` | The cask |
| `.github/workflows/update-cask.yml` | Daily update workflow |
| `scripts/update-cask.py` | Does the actual rewrite (standard library only) |
| `tests/` | Tests for the script (`python3 -m unittest discover -s tests -v`) |

## Sources

Written following Homebrew's documentation (checked 2026-11-30):

- Tap structure, naming, install and trust: https://docs.brew.sh/How-to-Create-and-Maintain-a-Tap
- Cask syntax (`depends_on`, `uninstall`, `zap`, `livecheck`): https://docs.brew.sh/Cask-Cookbook
- `livecheck` and the `github_latest` strategy: https://docs.brew.sh/Brew-Livecheck
- `desc` wording: https://docs.brew.sh/Description-Guidelines
- `actions/checkout` versions: https://github.com/actions/checkout/releases

Not yet confirmed on a Mac: `brew audit`, `brew style`, and an actual install and uninstall. See `docs/RELEASE_PLAN.md` in the Terrapin repository.

---

# homebrew-tap（日本語）

Mac 用の Git クライアント [Terrapin](https://github.com/kajisho5/Terrapin)（Finder にバッジとショートカットメニューを出します）を入れるための [Homebrew](https://brew.sh) の tap です。

公式の tap ではありません。Terrapin の [GitHub Releases](https://github.com/kajisho5/Terrapin/releases) にある、署名と公証の済んだ `.dmg` を入れます。macOS 14（Sonoma）以降が必要です。

## 入れ方

直接入れる方法（tap は自動で追加されます）:

```sh
brew install --cask kajisho5/tap/terrapin
```

公式でない tap は、Homebrew の既定では明示的な信頼の操作が要ります。直接入れる方法では、入れる 1 つだけが信頼されます。先に tap を追加して、tap ごと信頼する方法:

```sh
brew tap kajisho5/tap
brew trust --tap kajisho5/tap
brew install --cask terrapin
```

（tap ごとの信頼は、その中のすべての Cask を信頼してよいときだけにしてください。）

入れたあと、Terrapin を一度開いて、Finder の拡張機能を有効にします。手順は [Terrapin の README](https://github.com/kajisho5/Terrapin#readme) にあります。

## 更新

```sh
brew update
brew upgrade --cask terrapin
```

このリポジトリのワークフロー（[update-cask.yml](.github/workflows/update-cask.yml)）が 1 日 1 回、Terrapin の新しい公開リリースを探し、あれば `Casks/terrapin.rb` の version と SHA-256 を書き換えます。下書きと試験的なリリースは対象外です。

## アンインストール

```sh
brew uninstall --cask terrapin
```

常駐サービスの登録を外し、アプリを終了してから削除します。Terrapin が作ったファイル（設定と、`~/Library/Application Support/Terrapin` に置いているファイル）も消すときは次のとおりです。

```sh
brew uninstall --cask --zap terrapin
```

Finder の拡張機能を切る操作は、Homebrew ではなく「システム設定」で行います。

## 根拠

上の「Sources」の URL（Homebrew の公式の説明、2026-11-30 に確認）に沿って書いています。Mac での `brew audit`・`brew style`・実際の入れる／消す操作は、まだ確かめていません。
