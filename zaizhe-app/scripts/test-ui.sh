#!/bin/bash
# [sim] 宿主单测 + UI 测试入口（Zaizhe.xctestplan 两 target）。
# SIM_READY=0 时直接退出（退出码 3），输出 SKIPPED(sim)——报告中如实列出，不得当作已通过。
set -u
DIR="$(cd "$(dirname "$0")" && pwd)"
ready="$("$DIR/check-sim.sh" | tail -1)"
if [ "$ready" != "SIM_READY=1" ]; then
  echo "SKIPPED(sim): check-sim.sh 输出 SIM_READY=0（模拟器不可用），本步骤未执行。" >&2
  exit 3
fi
if [ -n "${ZAIZHE_TEST_UDID:-}" ]; then
  udid="$ZAIZHE_TEST_UDID"
else
  udid="$("$DIR/simctl.sh" 20 list devices available 2>/dev/null \
    | grep -Eo '\([0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\)' \
    | head -1 | tr -d '()')"
fi
cd "$DIR/.."
exec "$DIR/timeout.sh" 1800 xcodebuild test \
  -project Zaizhe.xcodeproj \
  -scheme Zaizhe \
  -testPlan Zaizhe \
  -destination "platform=iOS Simulator,id=$udid" \
  -derivedDataPath build/DerivedData \
  ARCHS=arm64
# ARCHS=arm64 与 build.sh 同口径：SPM 合成包 target 不继承 ARCHS，x86_64 编译
# BDASignalSDK 会报 unsupported Swift architecture（见 build.sh 同注释）。
# 不传 CODE_SIGNING_ALLOWED=NO（2026-12-20 Task 47 实测）：完全未签名的 App 在模拟器上
# 访问 Keychain 报 errSecMissingEntitlement，登录/会话全挂；不传该参数走本地
# "Sign to Run Locally" 签名，无需开发者账号，Keychain 正常。
