# Security

[日本語](#セキュリティ)

## Reporting a vulnerability
If you find a vulnerability in Terrapin, don't write it in a public issue. Use GitHub's private reporting feature (Private vulnerability reporting) instead.

1. Open the "Security" tab of this repository.
2. Click "Report a vulnerability", describe the steps to reproduce and the impact, and send it.

Reports reach only the repository's administrators.

## Scope
The Terrapin app, the Finder extension, the background service, and the communication between them. Report vulnerabilities in `git` itself, which Terrapin runs, to the Git project.

## Network behavior
By default, Terrapin makes no network requests of its own. The only request it can make by itself is the new-version check, and only if you turn it on (see "Network use" in the README). If you see Terrapin send anything else that you did not start, report it the same way as a vulnerability.

## Supported versions
No version has been released yet. After release, only the latest version will be supported.

## Responses
Terrapin is developed by an individual, and replies may take time. No deadline can be promised.

---

# セキュリティ

[English](#security)

## 脆弱性の報告
Terrapin の脆弱性を見つけたときは、公開の Issue には書かず、GitHub の非公開の報告機能（Private vulnerability reporting）を使ってください。

1. このリポジトリの「Security」タブを開く。
2. 「Report a vulnerability」を押し、再現の手順と影響を書いて送る。

報告はリポジトリの管理者だけに届きます。

## 対象
Terrapin 本体アプリ、Finder 拡張、常駐サービス、それらの通信の部分です。Terrapin が呼ぶ `git` 自体の脆弱性は、Git のプロジェクトへ報告してください。

## 通信の動き
Terrapin は初期設定では自分から通信しません。自分から行える通信は、利用者がオンにしたときの新しいバージョンの確認だけです（README の「通信について」）。利用者が操作していないのに、これ以外の通信が出ているのを見つけたときも、脆弱性と同じ方法で報告してください。

## 対応するバージョン
まだ公開したバージョンはありません。公開後は最新のバージョンだけを対象にします。

## 返事について
個人で開発しており、返事までに時間がかかることがあります。期限は約束できません。
