#!/bin/bash
# 配布用のビルド。runway の mac-notarize.yml から呼ばれ、このあと runway が Developer ID で署名し直して公証する。
# 必要な環境変数: APPLE_TEAM_ID（runway が設定する）
set -euo pipefail
cd "$(dirname "$0")/.."
: "${APPLE_TEAM_ID:?APPLE_TEAM_ID が無い}"

EXTRA=()
# リリースのタグ名。手動実行で渡されたもの（RELEASE_TAG。release.yml の prepare が形を確かめる）を先に見て、
# 無ければ、タグを付けて始めたときのタグ名を使う。
TAG="${RELEASE_TAG:-}"
if [ -z "$TAG" ] && [ "${GITHUB_REF_TYPE:-}" = "tag" ]; then TAG="${GITHUB_REF_NAME}"; fi
if [ -n "$TAG" ]; then
  # アプリのバージョンは「数字をピリオドで区切った形」だけにする（Apple の決まり）。
  # 試験用のタグ（v0.0.1-test など）のハイフン以降は、アプリのバージョンには入れない。
  VERSION="${TAG#v}"
  VERSION="${VERSION%%-*}"
  case "$VERSION" in
    *[!0-9.]*|"") echo "::error::タグからバージョンを読めない: ${TAG}"; exit 1 ;;
  esac
  EXTRA+=("MARKETING_VERSION=${VERSION}")
fi
EXTRA+=("CURRENT_PROJECT_VERSION=${GITHUB_RUN_NUMBER:-1}")

command -v xcodegen > /dev/null || brew install xcodegen
./Scripts/generate.sh
# ここでは仮署名のまま、名前（App Group・Mach Service）にだけ Team ID を入れる。
# デバッグ用の権限（get-task-allow）は公証で拒否されるので入れない。
./Scripts/build.sh Release \
  "TERRAPIN_TEAM_PREFIX=${APPLE_TEAM_ID}." \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
  "${EXTRA[@]}"

APP="build/Build/Products/Release/Terrapin.app"
# runway は本体アプリの権限を「entitlements 入力のファイル」から付けるので、ビルド結果から書き出しておく。
codesign -d --entitlements - --xml "$APP" > build/host.entitlements
plutil -lint build/host.entitlements

# Team ID が名前に入ったかを確かめる（値そのものは表示しない）。
SERVICE=$(/usr/libexec/PlistBuddy -c "Print :XPCMachServiceName" "$APP/Contents/Info.plist")
case "$SERVICE" in
  "${APPLE_TEAM_ID}.com.seventh-well.terrapin.shared.xpc") echo "Mach Service 名: <Team ID>.com.seventh-well.terrapin.shared.xpc" ;;
  *) echo "::error::Mach Service 名に Team ID が入っていない"; exit 1 ;;
esac
grep -q "${APPLE_TEAM_ID}.com.seventh-well.terrapin.shared.xpc" "$APP/Contents/Library/LaunchAgents/com.seventh-well.terrapin.agent.plist" \
  || { echo "::error::LaunchAgent の plist に Team ID 付きの名前が無い"; exit 1; }
for target in "$APP" "$APP/Contents/PlugIns/TerrapinFinderSync.appex"; do
  codesign -d --entitlements - --xml "$target" 2>/dev/null | plutil -convert json -o - - | python3 -c '
import json, os, sys
e = json.load(sys.stdin)
groups = e.get("com.apple.security.application-groups", [])
team = os.environ["APPLE_TEAM_ID"]
assert groups == [team + ".com.seventh-well.terrapin.shared"], "App Group に Team ID が入っていない"
assert "com.apple.security.get-task-allow" not in e, "get-task-allow が残っている"
print("権限 OK:", sorted(k for k in e))
'
done
