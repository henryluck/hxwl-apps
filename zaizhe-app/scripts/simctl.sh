#!/bin/bash
# simctl 安全包装。本机 Xcode 27.3 与系统 CoreSimulator 版本不匹配：
# `xcrun simctl`、`xcodebuild -runFirstLaunch`、`-downloadPlatform` 会无限挂起，一律禁止调用。
# 直连系统自带 simctl 二进制，外层套 scripts/timeout.sh（默认 30 秒）。
# 用法: scripts/simctl.sh [超时秒数] <simctl 参数...>   （第一个参数为纯数字时按超时秒数处理）
set -u
DIR="$(cd "$(dirname "$0")" && pwd)"
SIMCTL="/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl"
if [ ! -x "$SIMCTL" ]; then
  echo "simctl 不存在: $SIMCTL" >&2
  exit 1
fi
if [ $# -ge 1 ] && [ "$1" -eq "$1" ] 2>/dev/null; then
  TIMEOUT="$1"
  shift
else
  TIMEOUT=30
fi
exec "$DIR/timeout.sh" "$TIMEOUT" "$SIMCTL" "$@"
