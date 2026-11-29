#!/bin/bash
# ビルド済み Info.plist から Mach Service 名を読み、LaunchAgent の plist をアプリ内に書き出す。
set -euo pipefail
INFO="${TARGET_BUILD_DIR}/${INFOPLIST_PATH}"
SERVICE=$(/usr/libexec/PlistBuddy -c "Print :XPCMachServiceName" "$INFO")
OUT_DIR="${TARGET_BUILD_DIR}/${CONTENTS_FOLDER_PATH}/Library/LaunchAgents"
OUT="${OUT_DIR}/com.seventh-well.terrapin.agent.plist"
mkdir -p "$OUT_DIR"
sed "s/__MACH_SERVICE__/${SERVICE}/" "${SRCROOT}/App/Resources/LaunchAgent.plist.template" > "$OUT"
plutil -lint "$OUT"
