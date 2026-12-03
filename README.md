# Terrapin

[日本語](README.ja.md)

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/design/logo/final/png/horizontal-dark@2x.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/design/logo/final/png/horizontal-light@2x.png">
    <img alt="Terrapin" src="docs/design/logo/final/png/horizontal-light@2x.png" width="320">
  </picture>
</p>

[![CI](https://github.com/kajisho5/Terrapin/actions/workflows/ci.yml/badge.svg)](https://github.com/kajisho5/Terrapin/actions/workflows/ci.yml)
[![License: Apache-2.0](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)

A Git client for macOS that shows Git status badges on files in Finder and lets you open Commit, Log and more from the shortcut menu.

**Language:** The app's interface is in English, Japanese, German, French, Spanish, Chinese (Simplified and Traditional), Korean, Portuguese (Brazil), Italian and Russian. It follows the language of your Mac, and on a Mac set to any other language it appears in English. The nine languages other than English and Japanese were translated by Claude and have not been reviewed by native speakers yet; improvements are welcome. To use a different language for Terrapin only, choose it in System Settings > General > Language & Region > Applications. The names of Git operations stay in English in every language (Commit, Pull and so on). How to fix a translation or add a language is in [docs/LOCALIZATION.md](docs/LOCALIZATION.md). The documents under `docs/` are in Japanese.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/en/commit-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/en/commit-light.png">
  <img alt="The Commit window on the sample repository sample-shop: the file list on the left, the diff of the selected file on the right, and the commit message field below" src="docs/screenshots/en/commit-light.png">
</picture>

The screenshots in this README are of the real app, taken on a GitHub Actions Mac runner on 2026-12-01 (run 46557611186) with the sample repository `sample-shop`. They show the English interface; on a Mac set to another language Terrapin supports, the same windows appear in that language. They switch between the light and dark appearance to match your GitHub theme. A screenshot of the Revision Graph will be added after its long branch names are no longer shortened in the screenshot.

## What it is
Terrapin shows status badges such as modified, added, conflicted and untracked on files and folders in Finder. From the shortcut menu (Control-click, or click with two fingers on a trackpad or with the secondary mouse button) or a toolbar button, you can open dedicated windows for Commit, Diff, Pull, Push, Log and more. It is a tool for using Git from Finder on a Mac, like TortoiseGit.

It consists of two parts: an app that stays in the menu bar, and a Finder extension. Git operations run the `git` installed on your Mac as is.
Terrapin takes TortoiseGit's usability as its model, but it is separate software and is not affiliated with TortoiseGit. It uses no TortoiseGit code, images, names or logos.

It is for people who want to use Git without leaving Finder, and for people who can use `git` in Terminal but prefer a graphical interface for reviewing diffs, investigating history and resolving conflicts.

## Features
These are implemented and pass the automated checks described in `docs/VERIFICATION.md`. Some things, such as actually clicking items in the Finder shortcut menu, have not been verified (see "Status" below).

| Area | Main features |
|---|---|
| Finder | Status badges (modified, added, conflicted, untracked, ignored and more), shortcut menu (Git operations, and opening or copying the link to the page of a file or folder on the remote), toolbar menu (branch and how far it is ahead of or behind its upstream) |
| Daily operations | Commit (including selecting individual hunks), Pull / Push / Fetch / Sync, Revert, Add, Stash, Clean up, Clone, Init, a notification when a long operation finishes (off until you turn it on) |
| History and diffs | Diff, Show Log, Reflog, Blame (with the history of the lines you select), Revision Graph, Repo-browser, Bisect |
| Branches and integration | Switch / Checkout, creating branches and tags, Merge, interactive Rebase, Cherry-pick, continuing or aborting an operation in progress, resolving conflicts, cleaning up merged local branches (deleted branches can be restored), undoing the last operation you ran in Terrapin after checking what comes back |
| Remotes | Adding, changing and removing remotes, entering credentials (askpass) |
| Other | Submodule, Worktree, Git LFS, creating and applying patches (also from diff text on the clipboard; a stash can be saved as a patch), Export, client-side hooks, a read-only list of the hooks Git runs |

Clone can fetch the contents of older files later (`--filter=blob:none`) and can fetch a shallow history (`--depth`). In the Performance tab of Settings you can register a repository for scheduled maintenance (`git maintenance`). Nothing is registered automatically.

Diff shows the changes of a file, unified or side by side.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/en/diff-unified-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/en/diff-unified-light.png">
  <img alt="The Diff window: the changed files on the left and the unified diff of the selected file on the right" src="docs/screenshots/en/diff-unified-light.png">
</picture>

Check for Modifications lists the changed, added and untracked files with the branch and how far it is ahead of or behind its upstream.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/en/status-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/en/status-light.png">
  <img alt="The Check for Modifications window: each file with its status, and the diff of the selected file on the right" src="docs/screenshots/en/status-light.png">
</picture>

Interactive Rebase lets you choose Pick, Squash and other actions for each commit and change their order. It can also move the branches stacked on those commits (`--update-refs`, git 2.38 or later).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/en/rebase-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/en/rebase-light.png">
  <img alt="The Rebase window: three commits of the branch, each with an action menu and buttons to move it up or down" src="docs/screenshots/en/rebase-light.png">
</picture>

Show Log lists the commits with their branch and tag labels and the branch graph. HEAD is marked with a yellow label.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/en/log-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/en/log-light.png">
  <img alt="The Log window: commits with the branch graph and labels for HEAD, main, origin/main, the v1.0 tag and feature/payment, and below them the details and diff of the selected commit" src="docs/screenshots/en/log-light.png">
</picture>

When a merge stops with conflicts, the conflict resolution window shows their side and your side for each conflict, lets you choose one or both, and shows the result below.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/en/merge-editor-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/en/merge-editor-light.png">
  <img alt="The conflict resolution window for README.md: their side and your side next to each other, buttons to choose a side for the conflict, and the result below" src="docs/screenshots/en/merge-editor-light.png">
</picture>

## Requirements
- macOS 14 or later is the target.
- `git` must be installed on your Mac (the Xcode command line tools, or git from Homebrew).
- It has been verified on macOS 15.8.2 and macOS 26.7.2 (GitHub Actions, 2026-11-29). macOS 14 has not been verified, because GitHub no longer provides runners for it.

| Environment | What was verified |
|---|---|
| macOS 26.7.2 / Xcode 26.6 | Tests, build, smoke test, UI tests (837 TerrapinCore tests, 34 TerrapinIPC tests and 68 UI tests passed) |
| macOS 15.8.2 / Xcode 16.4 | Tests, build, smoke test |
| macOS 14 | Not verified |

## Installation
Download `Terrapin-<version>.dmg` from the [latest release](https://github.com/kajisho5/Terrapin/releases/latest), open it, and drag Terrapin to the Applications folder. The app is signed with a Developer ID certificate and notarized by Apple. Then continue with "Getting started" below.

With [Homebrew](https://brew.sh): `brew install --cask kajisho5/tap/terrapin`. The tap looks for a new release once a day, so a new version can take up to a day to appear there. Installing from Homebrew has not been verified on a Mac yet.

Builds run on GitHub Actions.
- `.github/workflows/ci.yml`: package tests, app build, smoke test, stability check and UI tests.
- `.github/workflows/release.yml`: signs the app with Developer ID, has Apple notarize it, creates a dmg, and runs the smoke test on the app in that dmg (a shared workflow from [kajisho5/runway](https://github.com/kajisho5/runway)). When a change that raises the version is merged into `main`, it also publishes the GitHub release ([docs/RELEASING.md](docs/RELEASING.md)).

To build on your own Mac, you need macOS 14 or later, Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
./Scripts/generate.sh        # creates Terrapin.xcodeproj (don't edit it by hand)
./Scripts/build.sh           # produces build/Build/Products/Debug/Terrapin.app
```

## Getting started
1. Open `Terrapin.app`. A turtle icon appears in the menu bar.
2. From the icon, open Settings…. In General, click Open Extensions Settings… and turn on the Terrapin Finder extension.
3. In the Folders tab of Settings, click Add Folder… and add the folder where you keep your repositories. Badges and menus appear only inside these folders.

In the Badges tab of Settings, you can choose whether folders that contain untracked files are marked as untracked, and whether ignored files get a badge.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/en/settings-badges-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/en/settings-badges-light.png">
  <img alt="The Badges tab of the Settings window, with two switches for untracked folders and ignored files" src="docs/screenshots/en/settings-badges-light.png">
</picture>

After you move the app or replace it with a new version, open the new Terrapin once. If the location or version of the background service differs, Terrapin registers it again automatically (the same as General > Background Service > Register Again in Settings).


## Command line
In Terminal, `terrapin commit` or `terrapin log <path>` opens Terrapin's window, and `terrapin status --json` prints the branch, how far it is ahead of or behind its upstream, the number of changes and any operation in progress. The command only opens windows and reads the state; it never commits or pushes by itself. Homebrew adds it to PATH; if you installed from the dmg, Settings > General > Command Line Tool shows the line to add to PATH. See [docs/CLI.md](docs/CLI.md).

## Shortcuts
The Shortcuts app on your Mac has two Terrapin actions. Get Repository Status returns the branch, the number of changes, and how far the branch is ahead of or behind its upstream. Open Terrapin Window opens Commit, Log, Diff and other windows. Like the command, they only read the state and open windows; they never commit or push by themselves. Running them from the Shortcuts app has not been verified on a Mac yet. See [docs/SHORTCUTS.md](docs/SHORTCUTS.md).

## Services
In Finder, Control-click a file or folder and choose Services > Open Commit in Terrapin, Open Diff in Terrapin or Open Log in Terrapin. This also works in folders where the Finder badges and Terrapin's shortcut menu items don't appear, such as folders outside the watched folders. Using them from Finder has not been verified on a Mac yet.

## Programs in a repository's settings
When Terrapin reads a repository's status on its own (for the Finder badges), it does not run programs written in that repository's settings (a `core.fsmonitor` hook, `filter.<name>.clean` / `smudge` / `process`). If you trust the repository in the Performance tab of Settings, they are used; the trust is saved in Terrapin's settings. Operations you start yourself, such as Commit and Pull, behave as in Git in the terminal.

## Status
Released versions are on the [Releases page](https://github.com/kajisho5/Terrapin/releases). The manual check on a physical Mac has not been done yet. The following have not been verified:

- Actually clicking items in the Finder shortcut menu and the toolbar button
- Visually checking that the Finder badges change after switching branches or committing
- Authenticated network operations (HTTPS passwords, ssh key passphrases, host key confirmation)
- Registering the background service again after the app is moved or replaced
- Running the actions from the Shortcuts app
- Opening windows from Services in Finder
- Running on macOS 14, and long-running stability

The full list is in [docs/VERIFICATION.md](docs/VERIFICATION.md), and the steps for a person to check on a Mac are in [docs/MANUAL_CHECK.md](docs/MANUAL_CHECK.md) (both in Japanese).

## Uninstalling
1. Unregister the background service (this also quits the background service if it's running).

   ```sh
   /Applications/Terrapin.app/Contents/MacOS/Terrapin --unregister-agent
   ```
2. Turn off the Terrapin Finder extension (in the window that Open Extensions Settings… in General of Settings opens).
3. Move `Terrapin.app` to the Trash.
4. To delete the settings too: `defaults delete com.seventh-well.terrapin`

Commands for checking: `--agent-identity` (shows the location and version of the running background service, and exits with code 0 if it matches this app) and `--reregister-agent` (unregisters, then registers again).

## Network use
By default, Terrapin makes no network requests of its own. It makes one only if you turn on the new-version check, described below.

### Checking for a new version
In Settings under General > New Versions, the switch “Check for new versions automatically” is off by default. If you turn it on, Terrapin sends a plain GET request for GitHub's public release information (`https://api.github.com/repos/kajisho5/Terrapin/releases/latest`) at most once a day. While it is off, Terrapin does not send it. 「今すぐ確認」 (Check Now) sends the same request only when you press it.

- Sent: the request itself and three headers that Terrapin sets (`User-Agent: Terrapin/<version>`, `Accept`, `Accept-Language: en`). As with any request, GitHub sees your IP address. Cookies and the local cache are not used.
- Not sent: your name, the names or contents of your repositories, folder locations, information about your Mac, or any identifier of you.
- Result: if there is a newer version, Terrapin only shows a notice in the menu bar menu. It downloads and installs nothing.

### Network operations you start (done by your Mac's `git`)
Clone, Fetch, Pull, Push, Sync, updating submodules, Git LFS fetch and locks, and `git svn` are run by the `git` on your Mac when you start them in a window. The servers and the authentication follow your git, ssh and credential helper settings. Terrapin takes your password or passphrase in its own window and hands it to git, and does not store it.

Terrapin never runs Fetch or the like by itself. git connects on its own in two cases:

- In a partial clone (a repository cloned with "Fetch the contents of older files only when needed" in the Clone window), git fetches the missing contents from the remote during Blame, showing diffs, searching changed content, and switching to older commits. The Blame and Show Log windows say so.
- When you register a repository for scheduled maintenance (`git maintenance`) in the Performance tab of Settings, git runs on a schedule from launchd. When you register from Terrapin, it writes a setting that turns off the background fetch (prefetch). A repository where you have turned on `maintenance.prefetch.enabled` yourself uses the network on a schedule, and its row says so.

Three other things happen only when you press something:
- Terrapin opens the release page or an issue tracker link in your default browser. The browser makes the request.
- In the Daemon window, Terrapin starts `git daemon`. By default it listens only on this computer.
- Terrapin runs the client-side hooks you registered. What a hook does is up to the person who registered it.

### What does not exist
There is no analytics, crash reporting or usage reporting. The Finder extension runs in the sandbox and has no network permission.

### How this is checked
`Scripts/check-network-use.py` scans the Swift code and fails if a network API appears anywhere other than `App/Sources/UpdateNotifier.swift`. CI runs it on every pull request. Network traffic has not been observed on a physical Mac. Network use by macOS itself, and by the external programs that Terrapin starts (the credential helper and ssh that git calls, the login shell that Terrapin starts once after launch to read environment variables and its configuration files, and client-side hooks), is outside this check.

## License
Terrapin is licensed under the [Apache License 2.0](LICENSE). Copyright SEVENTHWELL ([NOTICE](NOTICE)). No third-party components are bundled; see [docs/THIRD_PARTY.md](docs/THIRD_PARTY.md) for details.
This license does not grant permission to use the name "Terrapin".

## Documents
- [docs/DESIGN.md](docs/DESIGN.md): detailed design document. How it is built and the rules it follows.
- [docs/VERIFICATION.md](docs/VERIFICATION.md): what has been verified and to what extent, and what hasn't been verified.
- [docs/MANUAL_CHECK.md](docs/MANUAL_CHECK.md): steps for a person to check on a physical Mac (about 20 minutes).
- [docs/RELEASE_PLAN.md](docs/RELEASE_PLAN.md): the plan up to release.
- [docs/RELEASING.md](docs/RELEASING.md): how a version is released (in English and Japanese).
- [CHANGELOG.md](CHANGELOG.md): change history.
- [CONTRIBUTING.md](CONTRIBUTING.md): how to contribute to development.
- [SECURITY.md](SECURITY.md): how to report vulnerabilities.

## Reporting bugs
Please write them in [Issues](https://github.com/kajisho5/Terrapin/issues). It helps to include your macOS version, your Terrapin version and the steps to reproduce. Don't write vulnerabilities in Issues; report them as described in [SECURITY.md](SECURITY.md).
