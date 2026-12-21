#!/bin/bash
# 两台模拟器端到端联调（spec §7「模拟器联调」口径）：
#   父母机（模拟器 1）用 GPX 模拟定位并上报位置 → 子女机（模拟器 2）看轨迹/动态/SOS。
# 前置（脚本自检，缺一项即退出并给出手工步骤）：
#   1) SIM_READY=1（scripts/check-sim.sh）→ 不满足退出码 3
#   2) 本地 server 已起（http://127.0.0.1:8000，含 dev_apple_auth.py 旁路：APPLE_JWKS_URL 指向假签发方）
#      → 不可达退出码 3
#   3) 有两台可用模拟器（不足 → 退出码 4，列出创建命令）
#   4) 开发令牌（R-47-6，Task 47 修复轮）：
#      - 环境变量 ZAIZHE_DEV_TOKEN_PARENT / ZAIZHE_DEV_TOKEN_CHILD 提供时，先校验
#        JWT 载荷里的 exp（base64url 解码，无需密钥）：过期或缺 exp → 退出码 6；
#      - 未提供时：若找到服务端仓库（环境变量 ZAIZHE_SERVER_ROOT，缺省仓库兄弟目录
#        ../ios-server）且有 scripts/dev_apple_auth.py，则现场签发（mint sim-parent /
#        sim-child，默认有效期 3600 秒——跑完即弃，不回显、不落盘）；
#      - 两者都不行 → 退出码 6。
#   5) 启动后断言：每台机等待并读取 App 日志，必须出现「[Account] 开发登录成功」
#      （见「开发登录失败」或 60 秒超时 → 退出码 7）——R-47-6 防空心绿。
set -u
DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
BUNDLE_ID="${ZAIZHE_BUNDLE_ID:-com.hxwl.zaizem}"
SERVER_URL="${ZAIZHE_SERVER_URL:-http://127.0.0.1:8000}"

ready="$("$DIR/check-sim.sh" | tail -1)"
if [ "$ready" != "SIM_READY=1" ]; then
  echo "SKIPPED(sim): check-sim.sh 输出 SIM_READY=0，端到端无法执行。" >&2
  echo "手工步骤（模拟器可用后）：" >&2
  echo "  1. 起 server + dev_apple_auth.py serve（见 ios-server/README「模拟器联调登录」）" >&2
  echo "  2. mint sim-parent / sim-child 两个 token" >&2
  echo "  3. 父母机/子女机: --dev-login 启动参数 + ZAIZHE_DEV_IDENTITY_TOKEN 环境变量（两者都要，simctl 下环境变量带 SIMCTL_CHILD_ 前缀）" >&2
  echo "  4. scripts/simctl.sh location <父母机UDID> set 30.0,120.0 后观察子女机轨迹页（人工走查：首次安装停在启动页，先点「开始」进引导——回访启动自动进入）" >&2
  exit 3
fi

# 0. 本地服务端可达性前置自检（R-47-6：连接失败直接退出，不再往下装机）
if ! "$DIR/timeout.sh" 10 curl -s -o /dev/null -m 6 "$SERVER_URL/"; then
  echo "FAIL: 本地服务端不可达（$SERVER_URL）。先起服务：" >&2
  echo "  cd <ios-server> && APPLE_JWKS_URL=http://127.0.0.1:8099/.well-known/jwks.json \\" >&2
  echo "    .venv/bin/uvicorn app.main:app --host 127.0.0.1 --port 8000" >&2
  echo "  并另起假签发方：.venv/bin/python scripts/dev_apple_auth.py serve --port 8099" >&2
  exit 3
fi

DEVICES=()
while IFS= read -r udid; do
  [ -n "$udid" ] && DEVICES+=("$udid")
done < <("$DIR/simctl.sh" 20 list devices available 2>/dev/null \
  | grep -Eo '\([0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\)' \
  | tr -d '()' | sort -u)
# 角色覆盖（Task 48 收尾修复）：ZAIZHE_PARENT_UDID / ZAIZHE_CHILD_UDID 设了就用——
# 机器上多台模拟器并存时，默认的「排序取前两台」会让父母/子女角色随 UDID 漂移；
# 未设变量保持既有行为。给定的 UDID 必须在可用列表里（防手误拼错后拿空机跑）。
if [ -n "${ZAIZHE_PARENT_UDID:-}" ] || [ -n "${ZAIZHE_CHILD_UDID:-}" ]; then
  for pick in "${ZAIZHE_PARENT_UDID:-}" "${ZAIZHE_CHILD_UDID:-}"; do
    if [ -n "$pick" ] && ! printf '%s\n' "${DEVICES[@]:-}" | grep -qx "$pick"; then
      echo "FAIL: 指定的角色 UDID 不在可用模拟器列表：$pick" >&2
      exit 4
    fi
  done
  PARENT_UDID="${ZAIZHE_PARENT_UDID:-${DEVICES[0]}}"
  CHILD_UDID="${ZAIZHE_CHILD_UDID:-${DEVICES[1]}}"
  if [ "$PARENT_UDID" = "$CHILD_UDID" ]; then
    echo "FAIL: 父母机与子女机是同一台（ZAIZHE_PARENT_UDID / ZAIZHE_CHILD_UDID）。" >&2
    exit 4
  fi
else
  if [ "${#DEVICES[@]}" -lt 2 ]; then
    echo "FAIL: 可用模拟器不足 2 台（当前 ${#DEVICES[@]} 台）。" >&2
    echo "创建第二台后再跑：xcodebuild 未接管的创建口径 = 用 Simulator.app 手动创建（本机 CoreSimulator 版本受限），" >&2
    echo "或 simctl.sh create 'Zaizhe-Child' com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro com.apple.CoreSimulator.SimRuntime.iOS-27-2" >&2
    echo "也可用 ZAIZHE_PARENT_UDID / ZAIZHE_CHILD_UDID 指定两台角色机。" >&2
    exit 4
  fi
  PARENT_UDID="${DEVICES[0]}"
  CHILD_UDID="${DEVICES[1]}"
fi
echo "父母机: $PARENT_UDID / 子女机: $CHILD_UDID / server: $SERVER_URL"

# 0b. 开发令牌解析（R-47-6）：env 提供则校验 exp；未提供则现场签发。
# JWT 载荷 exp 校验：base64url 解第二段（无需密钥）；缺 exp / 已过期 → 退出码 6。
token_expired() {  # $1 = JWT；输出 expired|missing|ok（stderr 打印原因）
  python3 - "$1" <<'PY'
import base64, json, sys, time
try:
    part = sys.argv[1].split(".")[1]
    part += "=" * (-len(part) % 4)
    payload = json.loads(base64.urlsafe_b64decode(part))
except Exception:
    print("missing")
    raise SystemExit
exp = payload.get("exp")
if not isinstance(exp, int) or exp <= 0:
    print("missing")
elif exp <= int(time.time()):
    print("expired")
else:
    print("ok")
PY
}

SERVER_ROOT="${ZAIZHE_SERVER_ROOT:-$(cd "$ROOT/.." && pwd)/ios-server}"
resolve_token() {  # $1 = 环境变量名，$2 = mint sub（sim-parent / sim-child）
  local env_token="${!1:-}"
  if [ -n "$env_token" ]; then
    case "$(token_expired "$env_token")" in
      ok) printf '%s' "$env_token"; return 0 ;;
      expired)
        echo "FAIL: $1 已过期（dev_apple_auth.py mint 默认有效期 3600 秒）。重新签发：" >&2
        echo "  .venv/bin/python $SERVER_ROOT/scripts/dev_apple_auth.py mint ${2#sim-}" >&2
        exit 6 ;;
      *)
        echo "FAIL: $1 不是可解析的 JWT（缺 exp 载荷）。请用 dev_apple_auth.py mint ${2#sim-} 重新签发。" >&2
        exit 6 ;;
    esac
  fi
  if [ ! -f "$SERVER_ROOT/scripts/dev_apple_auth.py" ]; then
    echo "FAIL: 未提供 $1，且找不到 $SERVER_ROOT/scripts/dev_apple_auth.py（可用 ZAIZHE_SERVER_ROOT 指定服务端仓库）。" >&2
    echo "  签发：.venv/bin/python $SERVER_ROOT/scripts/dev_apple_auth.py mint ${2#sim-}" >&2
    exit 6
  fi
  local py="python3"
  [ -x "$SERVER_ROOT/.venv/bin/python" ] && py="$SERVER_ROOT/.venv/bin/python"
  # 必须在服务端仓库目录里执行 mint：dev_apple_auth.py 的密钥目录默认是 CWD 相对的
  # .dev/——从 App 仓库跑会生成另一把密钥，签出的令牌与假签发方（serve 起在
  # 服务端仓库）的 JWKS kid 不一致，/family/session 校验必 9021（R-47-6 实测踩坑）。
  (cd "$SERVER_ROOT" && "$DIR/timeout.sh" 30 "$py" scripts/dev_apple_auth.py mint "$2" 2>/dev/null)
}
PARENT_TOKEN="$(resolve_token ZAIZHE_DEV_TOKEN_PARENT sim-parent)"
CHILD_TOKEN="$(resolve_token ZAIZHE_DEV_TOKEN_CHILD sim-child)"
if [ -z "$PARENT_TOKEN" ] || [ -z "$CHILD_TOKEN" ]; then
  echo "FAIL: 开发令牌签发失败（空输出）。" >&2
  exit 6
fi

# 1. 构建产物（本地 "Sign to Run Locally" 签名，无需开发者账号；不传
#    CODE_SIGNING_ALLOWED=NO——完全未签名的 App 在模拟器上 Keychain 不可用，
#    dev-login 写不进会话令牌（2026-12-20 Task 47 实测）。只装模拟器。）
cd "$ROOT"
"$DIR/timeout.sh" 900 xcodebuild -project Zaizhe.xcodeproj -scheme Zaizhe \
  -sdk iphonesimulator -destination "generic/platform=iOS Simulator" \
  -derivedDataPath build/DerivedData ARCHS=arm64 build \
  || { echo "FAIL: 构建失败" >&2; exit 5; }
APP="build/DerivedData/Build/Products/Debug-iphonesimulator/Zaizhe.app"

# 2. 装机并启动（--dev-login + 环境变量 ZAIZHE_DEV_IDENTITY_TOKEN 换会话——Task 29 契约）
"$DIR/simctl.sh" 60 bootstatus "$PARENT_UDID" -b >/dev/null 2>&1 || true
"$DIR/simctl.sh" 60 bootstatus "$CHILD_UDID" -b >/dev/null 2>&1 || true
"$DIR/simctl.sh" 60 install "$PARENT_UDID" "$APP"
"$DIR/simctl.sh" 60 install "$CHILD_UDID" "$APP"

# 开发登录断言（R-47-6）：启动后轮询该模拟器的 App 日志，必须出现
# 「[Account] 开发登录成功」（AccountService.devLoginIfRequested 成功分支的 info 行，
# Debug 构建独有）；先见「开发登录失败」或 60 秒超时 → 退出码 7。防空心绿。
assert_dev_login() {  # $1 = UDID，$2 = 角色名，$3 = 启动时刻
  local udid="$1" role="$2" started="$3" waited=0 logs=""
  while [ "$waited" -lt 60 ]; do
    logs="$("$DIR/simctl.sh" 20 spawn "$udid" log show --start "$started" --info \
      --predicate 'process == "Zaizhe"' 2>/dev/null || true)"
    if printf '%s\n' "$logs" | grep -q "开发登录失败"; then
      printf '%s\n' "$logs" | grep "开发登录失败" | head -1
      echo "FAIL: ${role}开发登录失败（上行日志；检查令牌是否过期 / 服务端 dev 旁路配置）" >&2
      exit 7
    fi
    if printf '%s\n' "$logs" | grep -q "开发登录成功"; then
      printf '%s\n' "$logs" | grep "开发登录成功" | head -1
      return 0
    fi
    sleep 3
    waited=$((waited + 3))
  done
  echo "FAIL: ${role} 60 秒内未见「[Account] 开发登录成功」日志行（--dev-login 是否生效？）" >&2
  exit 7
}

# 开发登录（R-rt-5 / Task 29 契约）：启动参数 `--dev-login` + 环境变量 `ZAIZHE_DEV_IDENTITY_TOKEN`
# 两者都要（devLoginIfRequested 同时校验）；经 simctl 启动时环境变量必须以
# `SIMCTL_CHILD_` 前缀注入到 **simctl 进程自身**（simctl 把自己环境里的 SIMCTL_CHILD_*
# 变量去掉前缀传给 App）——所以赋值要写在命令前面，不能作为 launch 的参数
# （写成参数会被原样传成 App 的启动参数字符串，App 读不到环境变量）。
# Debug 构建默认连本地 `http://127.0.0.1:8000`（spec.json 口径），如需改地址用
# git 忽略的 spec.local.json，App 不读 ZAIZHE_SERVER_URL。
# 父母身份建家（首次）或直接进父母端首页；子女机进未加入首页后人工输入邀请码（桩外走真 server）
PARENT_STARTED="$(date '+%Y-%m-%d %H:%M:%S')"
SIMCTL_CHILD_ZAIZHE_DEV_IDENTITY_TOKEN="$PARENT_TOKEN" \
  "$DIR/simctl.sh" 60 launch "$PARENT_UDID" "$BUNDLE_ID" --dev-login >/dev/null
assert_dev_login "$PARENT_UDID" "父母机" "$PARENT_STARTED"
CHILD_STARTED="$(date '+%Y-%m-%d %H:%M:%S')"
SIMCTL_CHILD_ZAIZHE_DEV_IDENTITY_TOKEN="$CHILD_TOKEN" \
  "$DIR/simctl.sh" 60 launch "$CHILD_UDID" "$BUNDLE_ID" --dev-login >/dev/null
assert_dev_login "$CHILD_UDID" "子女机" "$CHILD_STARTED"

# 3. GPX 定位：父母机设到 (30.0, 120.0)，每 30 秒挪一次（Coverage 口径的三个点）
"$DIR/simctl.sh" 60 location "$PARENT_UDID" set 30.0,120.0
sleep 30
"$DIR/simctl.sh" 60 location "$PARENT_UDID" set 30.001,120.001
sleep 30
"$DIR/simctl.sh" 60 location "$PARENT_UDID" set 30.0,120.0

# 4. 子女机截图留档（轨迹页需人工进入；截图仅证明 App 在跑、UI 冒烟走查人工完成）
"$DIR/simctl.sh" 60 io "$CHILD_UDID" screenshot "$ROOT/build/e2e-child.png" >/dev/null 2>&1 || true
"$DIR/simctl.sh" 60 io "$PARENT_UDID" screenshot "$ROOT/build/e2e-parent.png" >/dev/null 2>&1 || true

echo "E2E 完成（R-47-6）：脚本已证实——双机装机与启动、两台机开发登录成功（上方日志行）、父母机三个 GPX 点已设。"
echo "  留待人工走查：父母机首启停在启动页 → 点「开始」→ 引导三屏与位置授权两步（首次走查点「允许」；回访启动自动进入）后采样上报入库；子女机输码加入（服务端演示家庭邀请码见库）后位置卡/轨迹/动态/SOS 详情。"
echo "  父母机：长按 SOS 3 秒 → 子女机全屏警示层；报平安 → 子女机轻提示条。"
echo "  推送演练：scripts/sim-push.sh $CHILD_UDID sos（需 App 已获通知授权，见 sim-push.sh 提示）。"
echo "（脚本只做装配、数据流引导与开发登录断言；业务断言由 RealtimeUITests 的桩后端用例承担。）"
