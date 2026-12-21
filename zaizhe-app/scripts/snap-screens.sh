#!/bin/bash
# [sim] 截图导览入口（Task 48 第一步）：只跑 ZaizheScreens 测试计划里的截图导览用例
# （ScreenshotTourUITests），与默认套件（Zaizhe.xctestplan，scripts/test-ui.sh）互不影响。
# 输出 PNG 与原型清单 ../docs/superpowers/notes/visual-review-2026-12-21/prototype-reference/manifest.json 同名配对
# （NN-页面名[-变体].png；App 独有页面 X- 前缀），结束时清点并报缺。
# 用法: scripts/snap-screens.sh <输出目录> [模拟器 UDID]
#   UDID 缺省取第一台可用模拟器；输出目录缺省 build/screens/app/。
# SIM_READY=0 时输出 SKIPPED(sim) 并退出（不得假装跑过）。
set -u
DIR="$(cd "$(dirname "$0")" && pwd)"
OUT_ARG="${1:-}"
UDID_ARG="${2:-}"

ready="$("$DIR/check-sim.sh" | tail -1)"
if [ "$ready" != "SIM_READY=1" ]; then
  echo "SKIPPED(sim): check-sim.sh 输出 SIM_READY=0（模拟器不可用），本步骤未执行。" >&2
  exit 3
fi

if [ -z "$UDID_ARG" ]; then
  UDID_ARG="$("$DIR/simctl.sh" 20 list devices available 2>/dev/null \
    | grep -Eo '\([0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\)' \
    | head -1 | tr -d '()')"
fi
if [ -z "$UDID_ARG" ]; then
  echo "SKIPPED(sim): 列不出带 UDID 的可用模拟器。" >&2
  exit 3
fi

# 输出目录绝对化并预创建（测试进程直接往里写 PNG）
if [ -z "$OUT_ARG" ]; then
  OUT_ABS="$(cd "$DIR/.." && pwd)/build/screens/app"
else
  case "$OUT_ARG" in
    /*) OUT_ABS="$OUT_ARG" ;;
    *) OUT_ABS="$(cd "$DIR/.." && pwd)/$OUT_ARG" ;;
  esac
fi
mkdir -p "${OUT_ABS}"

# 状态栏固定成 9:41 / Wi-Fi 满格 / 电池 100% 已充满（与原型参考图一致）；结束后清除覆盖。
# 先确保设备已启动（未启动时 override 会失败）。
"$DIR/simctl.sh" 120 boot "$UDID_ARG" >/dev/null 2>&1 || true
"$DIR/simctl.sh" 180 bootstatus "$UDID_ARG" -b >/dev/null 2>&1 || true
"$DIR/simctl.sh" 30 status_bar "$UDID_ARG" override \
  --time "9:41" --wifiBars 3 --batteryState charged --batteryLevel 100 >/dev/null 2>&1 \
  || echo "[snap] 状态栏 override 失败（继续截图，仅状态栏与原型不一致）" >&2

cd "$DIR/.."
# TEST_RUNNER_ 前缀：xcodebuild 去前缀后转发给测试运行器进程（截图落盘目录）。
# -only-testing 只跑截图导览类：本机 Xcode 27 的 xcodebuild 不认 xctestplan 的
# skippedTests/skippedTestIdentifiers 键（两种写法双向实测都被无视，2026-12-20），
# 测试计划层面的过滤不可用，用 CLI 约束兜底（默认套件的排除靠用例类里的
# ZAIZHE_SCREENSHOT_DIR 守卫 XCTSkip，见 UITests/ScreenshotTourUITests.swift）。
TEST_RUNNER_ZAIZHE_SCREENSHOT_DIR="$OUT_ABS" \
  "$DIR/timeout.sh" 3000 xcodebuild test \
  -project Zaizhe.xcodeproj \
  -scheme Zaizhe \
  -testPlan ZaizheScreens \
  -only-testing "ZaizheUITests/ScreenshotTourUITests" \
  -destination "platform=iOS Simulator,id=$UDID_ARG" \
  -derivedDataPath build/DerivedData \
  ARCHS=arm64
RC=$?

"$DIR/simctl.sh" 30 status_bar "$UDID_ARG" clear >/dev/null 2>&1 || true

# ---- 清点与报缺（目标清单 = 原型 manifest.json 的 53 张，逐字同文件名）----
EXPECTED="01-启动页.png
02-引导 · 家人在身边.png
03-引导 · 位置有迹可循.png
04-引导 · 有事及时联系.png
05-未加入家庭.png
05-未加入家庭-未订阅.png
06-选择身份 · 创建 1／2.png
07-通过 Apple 登录.png
08-创建成功与邀请 · 2／2.png
08-创建成功与邀请 · 2／2-未订阅.png
09-扫码或输入邀请码.png
10-选择身份 · 加入路径.png
11-加入成功.png
12-子女端 · 等待家人加入.png
13-父母端 · 等待家人加入.png
14-父母端守护首页.png
14-父母端守护首页-普通成员.png
15-父母端 · 全部动态.png
16-父母端 · 家庭设置.png
16-父母端 · 家庭设置-普通成员.png
17-父母端 · 我的.png
17-父母端 · 我的-未订阅.png
17-父母端 · 我的-会员过期.png
17-父母端 · 我的-普通成员.png
18-父母首页 · 未订阅预览.png
19-子女端守护首页 · 看父母.png
19-子女端守护首页 · 看父母-普通成员.png
20-子女端首页 · 看其他子女.png
21-位置与今日轨迹.png
22-动态 · 近 7 天概况.png
23-子女端 · 家庭设置.png
23-子女端 · 家庭设置-普通成员.png
24-常用地点与围栏.png
25-久未出门提醒.png
26-子女端 · 我的.png
26-子女端 · 我的-未订阅.png
26-子女端 · 我的-会员过期.png
26-子女端 · 我的-普通成员.png
27-会员订阅.png
27-会员订阅-未订阅.png
27-会员订阅-会员过期.png
28-子女首页 · 未订阅预览.png
29-动态 · 区块轻量锁态.png
30-家庭设置 · 区块轻量锁态.png
31-已登录 · 未加入家庭.png
32-已登录 · 创建家庭.png
33-已登录 · 加入家庭.png
34-从家庭内再次邀请.png
35-家庭消息.png
36-收到 SOS 求助.png
37-没有电话号码.png
38-收到问候.png
39-家人加入通知.png"

echo "----"
echo "输出目录: ${OUT_ABS}"
found=$(ls -1 "${OUT_ABS}" 2>/dev/null | wc -l | tr -d ' ')
xcount=$(ls -1 "${OUT_ABS}" 2>/dev/null | grep -c '^X-')
echo "截到文件数: ${found}（其中 X- 前缀 App 独有页面 ${xcount} 张）"
missing=0
while IFS= read -r f; do
  [ -n "$f" ] || continue
  if [ ! -f "${OUT_ABS}/${f}" ]; then
    echo "缺失: ${f}"
    missing=$((missing + 1))
  fi
done <<EOF2
${EXPECTED}
EOF2
echo "目标清单 53 张，缺 ${missing} 张（X- 前缀与 -下 后缀不在目标清单内）。"
exit $RC
