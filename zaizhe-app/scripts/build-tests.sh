#!/bin/bash
# 编译验证测试靶（不运行）：build-for-testing 同时构建 App + Tests/ + UITests/。
# 用途：模拟器不可用（SIM_READY=0）时让宿主测试/UITest 代码也能得到编译验证，
# 错误不攒到模拟器可用那天（Task 25 起建立；运行仍走 scripts/test-ui.sh）。
# 成功标准：** TEST BUILD SUCCEEDED **（App 链接已显式带上 AVFoundation/AudioToolbox，
# 见 project.yml OTHER_LDFLAGS 注释——build-for-testing 的链接序列与普通 build 不同，
# 缺显式声明会报 AMapNaviKit 的 undefined symbols）。
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR/.."
# 与 build.sh 同款前置：先按 project.yml 重新生成工程（全新 checkout 才能直接跑）
xcodegen generate
"$DIR/timeout.sh" 1500 xcodebuild build-for-testing \
  -project Zaizhe.xcodeproj \
  -scheme Zaizhe \
  -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO \
  ARCHS=arm64
