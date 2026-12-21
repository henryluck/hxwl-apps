#!/bin/bash
# spec 占位值残留检查（CI / 发版前必跑）：深合并 spec.json + spec.local.json（若存在）后，
# ① 凡字符串值包含 TODO_ 或 TODO- 子串即判残留（Task 44 修复轮 M-3：不只看开头——
#    占位可能被 URL / 邮箱包裹，如 https://TODO-PROD-HOST.example.com、
#    support@TODO-PROD-HOST.example.com；仅认这两种占位形态子串，不扩大词表），或
# ② 必填键（REQUIRED_NON_EMPTY，至少 integrations.amap.key；Task 30 修复轮 M3 后
#    占位 Key 以空串形态存在）为空字符串
# → 列出并以退出码 1 失败（发版前必须全部替换为正式值；
# 真实值只放 git 忽略的 Resources/spec.local.json，R-iOS-3）。
# 深合并口径与 GuardianCore.SpecMerger 一致：dict 递归合并、数组/标量整体覆盖。
# 安全口径：spec.local.json 只在内存里合并，脚本不打印它的任何非占位值、不落盘。
#
# 用法：check-spec.sh [base] [local]
#   缺省      = 仓库的 Resources/spec.json + Resources/spec.local.json（深合并）
#   1 个参数  = 只检查该文件本身，不做深合并（例：发版前复核产物包里的
#               scripts/check-spec.sh build/DerivedData/Build/Products/Release-iphonesimulator/Zaizhe.app/spec.json）
#   2 个参数  = base + local 深合并（local 不存在则只用 base）
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$DIR/.."
exec "$DIR/timeout.sh" 60 python3 - "${1:-Resources/spec.json}" "${2:-Resources/spec.local.json}" "$#" <<'PY'
import json, sys

# 必填键（点路径；值须为非空字符串）。新占位形态出现时在此追加，不散落判断。
REQUIRED_NON_EMPTY = [
    "integrations.amap.key",
]

argc = int(sys.argv[3])
base_path, local_path = sys.argv[1], sys.argv[2]

def load(path):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except FileNotFoundError:
        return None

def merge(base, override):
    if isinstance(base, dict) and isinstance(override, dict):
        out = dict(base)
        for k, v in override.items():
            out[k] = merge(base[k], v) if k in base else v
        return out
    return override

def pick(spec, dotted):
    cur = spec
    for part in dotted.split("."):
        if not isinstance(cur, dict) or part not in cur:
            return None, False
        cur = cur[part]
    return cur, True

spec = load(base_path)
if not isinstance(spec, dict):
    print(f"FAIL: {base_path} 不是 JSON 对象")
    sys.exit(1)
# 只给一个参数 = 检查单文件（如产物包内 spec.json），不做深合并；
# 缺省（0 个参数）与 2 个参数都做深合并——此前缺省被当成单文件，local 里的真实值不生效
if argc != 1:
    local = load(local_path)
    if local is not None:
        spec = merge(spec, local)

leftovers = []

def walk(value, path):
    if isinstance(value, dict):
        for k, v in value.items():
            walk(v, f"{path}.{k}" if path else str(k))
    elif isinstance(value, list):
        for i, v in enumerate(value):
            walk(v, f"{path}[{i}]")
    elif isinstance(value, str) and ("TODO_" in value or "TODO-" in value):
        leftovers.append(f"{path} = {value}")

walk(spec, "")
for dotted in REQUIRED_NON_EMPTY:
    value, present = pick(spec, dotted)
    if not present or not isinstance(value, str) or value.strip() == "":
        leftovers.append(f"{dotted} = <必填键缺失或为空字符串>")

if leftovers:
    print("FAIL: spec 仍含占位值/必填键空值（发版前必须替换；真实值写 spec.local.json，勿入库）：")
    for item in leftovers:
        print("  " + item)
    sys.exit(1)
print("OK: spec 无 TODO 占位残留（必填键均已就位）")
PY
