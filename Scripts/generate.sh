#!/bin/bash
# Xcode プロジェクトを project.yml から作り直す。
set -euo pipefail
cd "$(dirname "$0")/.."
xcodegen generate
