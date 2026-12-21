#!/bin/bash
# 模拟推送（[sim]）：scripts/simctl.sh push 装载 APNs 载荷到指定模拟器。
# 用法: scripts/sim-push.sh <UDID> <类型>   类型 ∈ sos|greet|join|feed（默认 sos）
# 载荷与服务端 apns.py 同构：顶层自定义键 type/sosId/messageId + aps（alert/sound/interruption-level）。
# 联调用的 sosId/messageId 与 UITestSupport 桩后端的夹具一致（sosId=5、messageId=21）。
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
UDID="${1:?用法: $0 <UDID> <sos|greet|join|feed>}"
KIND="${2:-sos}"
BUNDLE_ID="${ZAIZHE_BUNDLE_ID:-com.hxwl.zaizem}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
case "$KIND" in
  sos)
    cat > "$TMP/payload.json" <<'JSON'
{"aps":{"alert":{"title":"收到 SOS 求助","body":"测试爸妈发起了紧急求助，请及时联系"},
        "sound":"default","interruption-level":"time-sensitive"},
 "type":"sos","sosId":5}
JSON
    ;;
  greet)
    cat > "$TMP/payload.json" <<'JSON'
{"aps":{"alert":{"title":"收到家人问候","body":"测试爸妈：记得吃药"},
        "sound":"default","interruption-level":"active"},
 "type":"message","messageId":21}
JSON
    ;;
  join)
    cat > "$TMP/payload.json" <<'JSON'
{"aps":{"alert":{"title":"家庭成员加入","body":"老周加入了你创建的家庭"},
        "sound":"default","interruption-level":"active"},
 "type":"family"}
JSON
    ;;
  feed)
    cat > "$TMP/payload.json" <<'JSON'
{"aps":{"alert":{"title":"家人动态","body":"测试爸妈已回到 家"},
        "sound":"default","interruption-level":"active"},
 "type":"feed"}
JSON
    ;;
  *) echo "未知类型: ${KIND}（sos|greet|join|feed）" >&2; exit 64 ;;
esac
# 变量紧贴全角括号必须加花括号：C.UTF-8 下 bash 把后续多字节字节并入变量名，
# 报 unbound variable（2026-12-20 Task 47 实测）。
echo "向 ${UDID} 推送 ${KIND} 载荷（bundle ${BUNDLE_ID}）"
# R-47-7（Task 47 修复轮）：simctl push 需要目标 App 已获通知授权——未授权时报
# UNErrorDomain 2003「Repository could not save notification. Source is not authorized.」
# （退出码 211，必现而非偶发）。识别它并给可操作提示；其它失败原样退出。
out="$("$DIR/simctl.sh" 60 push "$UDID" "$BUNDLE_ID" "$TMP/payload.json" 2>&1)" && push_status=0 || push_status=$?
if [ "$push_status" -ne 0 ] && printf '%s' "$out" | grep -q "Source is not authorized"; then
  printf '%s\n' "$out" >&2
  echo "FAIL: 该模拟器上的 App 尚未获通知授权（Source is not authorized）：系统通知" >&2
  echo "  （横幅 / 锁屏 / 后台点击跳转）收不到。前台运行的 App 仍经 willPresent 收到" >&2
  echo "  载荷并由 App 自绘警示层——应用内 SOS 警示不受影响。" >&2
  echo "  前置：App 首次启动走完权限序列时点「允许」（或删掉 App 重装触发权限序列），" >&2
  echo "  授权后重试本脚本；也可先在系统设置里确认「通知」已允许。" >&2
  exit 211
fi
if [ "$push_status" -ne 0 ]; then
  printf '%s\n' "$out" >&2
  exit "$push_status"
fi
printf '%s\n' "$out"
echo "已推送。SIM_READY=0 时本脚本会在 simctl.sh 里超时退出。"
