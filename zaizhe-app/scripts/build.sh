#!/bin/bash
# 主验证：xcodegen generate + 模拟器 SDK 构建（无签名）。成功标准：输出 ** BUILD SUCCEEDED **。
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR/.."
if [ ! -f Packages/AMapKit/Frameworks/AMapSDKs.xcframework/ios-arm64/AMapSDKs.a ] \
   || [ ! -f Packages/AMapKit/Frameworks/AMapSDKs.xcframework/ios-arm64-sim/AMapSDKs.a ]; then
  "$DIR/fetch-vendor.sh"
fi
xcodegen generate
xcodebuild -project Zaizhe.xcodeproj \
  -scheme Zaizhe \
  -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO \
  ARCHS=arm64 build
# ARCHS=arm64 必须走命令行覆盖：SPM 合成的包 target 不继承 app/project 级 ARCHS，
# x86_64 编译 BDASignalSDK 必挂（其预编 Swift 头只有 arm64 分支 → unsupported Swift
# architecture；且模拟器切片的 Swift 模块本就只有 arm64，x86_64 从来链不出来）。
