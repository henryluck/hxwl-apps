#!/bin/bash
# 重新生成 Xcode 工程。工程配置唯一来源是 project.yml；Zaizhe.xcodeproj 是生成物，不提交不手改。
set -euo pipefail
cd "$(dirname "$0")/.."
xcodegen generate
