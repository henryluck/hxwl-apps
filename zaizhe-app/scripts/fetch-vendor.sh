#!/bin/bash
# 从参考工程补齐不进 git 的高德大文件（AMapSDKs.a 两个切片；>GitHub 100MB 硬限）。
# 其余 Vendor 二进制（GDTAction / BDASignalRequestLib / du 的 xcframework）随 git 走，无需补。
# 恢复方法与自建归档口径见 docs/SDK-BINARIES.md 与 Packages/AMapKit/SDK-BINARIES.md。
set -euo pipefail
SRC="${QNZNDH_APP_DIR:-/Users/a1/app-dev/juliang/全能智能导航/github/qnzndh-app}"
DST="$(cd "$(dirname "$0")/.." && pwd)/Packages/AMapKit/Frameworks/AMapSDKs.xcframework"
for slice in ios-arm64 ios-arm64-sim; do
  src="$SRC/Packages/AMapKit/Frameworks/AMapSDKs.xcframework/$slice/AMapSDKs.a"
  dst="$DST/$slice/AMapSDKs.a"
  if [ -f "$dst" ]; then
    echo "已存在: $dst"
    continue
  fi
  if [ ! -f "$src" ]; then
    echo "参考工程缺文件: ${src}（设 QNZNDH_APP_DIR 指向 qnzndh-app 后重试）" >&2
    exit 1
  fi
  mkdir -p "$DST/$slice"
  cp "$src" "$dst"
  echo "已复制: $src -> $dst"
done

# 来源校验：AMapSDKs.a 必须已预删 MAMapKit 直接成员（参考工程归档用
# `ar d … MAMapKit-arm64-master.o` 删除，见 docs/SDK-BINARIES.md；含该成员的归档
# 在 -ObjC 全局强载下会引爆 MAMapKit×NaviKit 约 2727 个重复符号）。
# ⚠️ 按成员名前缀 ^MAMapKit 匹配，不能用 MAMapKit 子串——`libPods-MAMapKit.a-arm64-master.o`
# 是两个切片都合法存在的 CocoaPods 占位归档成员，子串匹配会误报（2026-12-19 实测）。
for slice in ios-arm64 ios-arm64-sim; do
  dst="$DST/$slice/AMapSDKs.a"
  if [ ! -f "$dst" ]; then
    echo "缺文件: ${dst}（来源校验无法进行）" >&2
    exit 1
  fi
  if ar t "$dst" | grep -q '^MAMapKit'; then
    echo "AMapSDKs.a（$slice）仍含 MAMapKit 成员：$(ar t "$dst" | grep '^MAMapKit' | head -1)——-ObjC 下会重复符号，禁止使用（见 docs/SDK-BINARIES.md）" >&2
    exit 1
  fi
  echo "来源校验通过: $slice 不含 MAMapKit 直接成员"
done
