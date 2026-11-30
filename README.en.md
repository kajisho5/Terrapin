# Terrapin

<p align="center"><img src="docs/design/icons/final/app-128.png" width="96" height="96" alt="Terrapin icon"></p>

[![CI](https://github.com/kajisho5/Terrapin/actions/workflows/ci.yml/badge.svg)](https://github.com/kajisho5/Terrapin/actions/workflows/ci.yml)
[![License: Apache-2.0](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)

A Git client for macOS that adds Git status badges and a right-click menu to Finder (in development, not yet released).

[日本語](README.md)

This is a short summary of the Japanese [README](README.md). The documentation under `docs/` is in Japanese.

## What it is
Terrapin shows status badges (modified, added, conflicted, untracked, ignored) on files and folders in Finder, and opens windows such as Commit, Diff, Pull, Push and Log from the right-click menu or the Finder toolbar. It is made of a menu bar app and a Finder extension, and it runs the `git` installed on your Mac.

It takes TortoiseGit's usability as a model, but it is a separate piece of software and is not affiliated with TortoiseGit. It contains no TortoiseGit code, images, names or logos.

## Features
Daily operations (Commit including per-hunk selection, Pull / Push / Fetch / Sync, Stash, Clone, Init), history and diff (Diff, Log, Reflog, Blame, Revision Graph, Bisect), branches and merging (Switch, Merge, interactive Rebase, Cherry-pick, conflict resolution), remotes, Submodule, Worktree, Git LFS, patches. See the Japanese README for the full list.

## Requirements
- macOS 14 or later is the target.
- `git` must be installed (Xcode command line tools or Homebrew).
- Verified on macOS 15.8.2 and macOS 26.7.2 (GitHub Actions, 2026-11-29). macOS 14 is not verified.

## Installation
Not released yet; there is no download. To build it yourself you need macOS 14 or later, Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```sh
brew install xcodegen
./Scripts/generate.sh
./Scripts/build.sh
```

## Status
Version 0.1.0 is being prepared and has not been tagged or published. Not yet verified: clicking the Finder context menu and toolbar on a real Mac, authenticated network operations (HTTPS password, ssh passphrase, host key prompt), re-registering the background service after moving the app, macOS 14, and long-running stability. See [docs/VERIFICATION.md](docs/VERIFICATION.md) and [docs/MANUAL_CHECK.md](docs/MANUAL_CHECK.md) (Japanese).

## Network
The only network access Terrapin makes by itself is a check for a new version: at most once a day it sends a plain GET to GitHub's public release information and sends no user or repository information. It can be turned off in Settings. Git network operations are done by your Mac's `git`.

## License
[Apache License 2.0](LICENSE). Copyright SEVENTHWELL ([NOTICE](NOTICE)). The name "Terrapin" is not licensed for use.

## Contributing and reporting
See [CONTRIBUTING.md](CONTRIBUTING.md). Report bugs in [Issues](https://github.com/kajisho5/Terrapin/issues). Report security problems as described in [SECURITY.md](SECURITY.md).
