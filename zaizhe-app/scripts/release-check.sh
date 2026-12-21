#!/bin/bash
# Release 配置构建 + du.framework 存根壳复验（ASC dSYM 雷）。
# 成功标准：** BUILD SUCCEEDED ** 且产物 Frameworks/ 无 du.framework。
# 归档（xcodebuild archive）需要签名证书，本机验证一律用本脚本的 build 口径。
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR/.."
if [ ! -f Packages/AMapKit/Frameworks/AMapSDKs.xcframework/ios-arm64/AMapSDKs.a ] \
   || [ ! -f Packages/AMapKit/Frameworks/AMapSDKs.xcframework/ios-arm64-sim/AMapSDKs.a ]; then
  "$DIR/fetch-vendor.sh"
fi
xcodegen generate
"$DIR/timeout.sh" 2400 xcodebuild -project Zaizhe.xcodeproj \
  -scheme Zaizhe \
  -configuration Release \
  -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO \
  ARCHS=arm64 build
APP="build/DerivedData/Build/Products/Release-iphonesimulator/Zaizhe.app"
if [ -d "$APP/Frameworks/du.framework" ]; then
  echo "FAIL: Release 产物仍含 du.framework 存根（${APP}/Frameworks/du.framework）——" >&2
  echo "postBuildScript 未生效或 rm 被拦。此包 ASC 上传会索要 dSYM，禁止交付。" >&2
  exit 1
fi
echo "OK: Release 产物无 du.framework 存根（${APP}）"
