#!/bin/bash
# 判断模拟器是否可用。stdout 只输出一行：SIM_READY=1 或 SIM_READY=0；诊断信息走 stderr。
# SIM_READY=0 的原因常见：CoreSimulator 版本不匹配（Simulator device support disabled）、
# 无可用设备、xcodebuild 超时。[sim] 步骤在 SIM_READY=0 时必须记 SKIPPED(sim)。
set -u
DIR="$(cd "$(dirname "$0")" && pwd)"
ready=0
devices="$("$DIR/simctl.sh" 20 list devices available 2>/dev/null || true)"
udid="$(printf '%s\n' "$devices" | grep -Eo '\([0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\)' | head -1 | tr -d '()')"
if [ -n "$udid" ]; then
  dests="$(cd "$DIR/.." && "$DIR/timeout.sh" 120 xcodebuild -project Zaizhe.xcodeproj -scheme Zaizhe -showdestinations 2>/dev/null || true)"
  # 必须是「具体」模拟器目标（id 为 UDID）：模拟器支持被禁用时 xcodebuild 仍会输出
  # 占位目标 { platform:iOS Simulator, id:dvtdevice-DVTiOSDeviceSimulatorPlaceholder-...,
  # name:Any iOS Simulator Device }，宽匹配会把 SIM_READY 误判为 1（2026-12-19 Task 21 实测）。
  if printf '%s\n' "$dests" | grep -Eq 'platform:iOS Simulator,[^}]*id:[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}'; then
    ready=1
  else
    echo "xcodebuild -showdestinations 未出现具体（带 UDID）的 platform:iOS Simulator, 目标（CoreSimulator 版本不匹配?）" >&2
  fi
else
  echo "simctl 列不出带 UDID 的可用设备（超时或未创建）" >&2
fi
if [ "$ready" = 1 ]; then
  echo "SIM_READY=1"
else
  echo "SIM_READY=0"
fi
