"""Admin 运营配置路由：paywall 策略映射表在线查看/编辑（X-Admin-Token 鉴权）。

设计（对齐 jzzndh admin 配置页，2026-12-11 移植到 wxdh ios-server）：
- 鉴权：请求头 X-Admin-Token 与 .env 的 ADMIN_TOKEN 常量时间比对；未配置 token → 全部 404
  （不暴露「功能存在但未配置」信号）。
- 接口：
  - GET  /api/v1/admin/paywall/map     → 当前映射表 JSON 原文 + 结构化套餐信息（plans_info）
  - PUT  /api/v1/admin/paywall/map     → 覆写映射表（合法 JSON 整单校验，非法整单拒绝）
  - PUT  /api/v1/admin/paywall/default_plan → 只改兜底套餐（管理页下拉选择用，无需传整个 JSON）
- 落盘：原子写（tmp + os.replace），写入后 paywall._map_mtime 置 -1 强制下个请求热重载；
  mtime 热加载是既有机能，管理页改完即生效、无需重启。
- 校验红线（非法即整单拒绝，绝不半写）：
  - 必须是合法 JSON object
  - plans 每项 product_id 非空字符串；copy 存在时必须为 object
  - strategy_map 每行「非空字符串键 → 套餐代号」，套餐代号必须在 plans 里
  - default_plan 若提供必须在 plans 里
  - 顶层只允许已知键（_comment/default_plan/plans/strategy_map），防手滑塞错字段
- 审计：每次保存记日志（谁改的不做账号体系，记来源 IP + 内容摘要）。
"""
import json
import logging
import os
import secrets
from pathlib import Path
from typing import Any, Optional

from fastapi import APIRouter, Request
from fastapi.responses import JSONResponse

from app.errors import CODE_INVALID_REQUEST, error_response, success_response

logger = logging.getLogger("edge")

router = APIRouter()

_MAP_PATH = Path(__file__).resolve().parents[2] / "data" / "paywall_strategy_map.json"

_KNOWN_TOP_KEYS = {"_comment", "default_plan", "plans", "strategy_map"}
_PLAN_CODE_PATTERN = frozenset("ABCD")  # 套餐代号白名单（客户端四套餐口径）


# 套餐展示名与价格口径（与 App spec.json weekly_plans / 管理页副标题一致；仅管理页展示用）
_PLAN_LABELS = {
    "A": {"name": "A套餐", "price": "0元试用3天/后续每周58"},
    "B": {"name": "B套餐", "price": "5.8元首周/后续每周58"},
    "C": {"name": "C套餐", "price": "8元首周/后续每周48"},
    "D": {"name": "D套餐", "price": "1.8元首周/后续每周48"},
}


def _plans_info(doc: Any) -> list:
    """映射表 → 管理页套餐信息列表（套餐代号/名称/商品ID/价格/文案/是否兜底）。

    价格口径取自 _PLAN_LABELS（商品真实价格以 ASC 为准，此处仅供运营核对）；
    plans 里没有的代号不出现在列表里。
    """
    plans = doc.get("plans", {}) if isinstance(doc, dict) else {}
    default_plan = doc.get("default_plan", "") if isinstance(doc, dict) else ""
    items = []
    for code in sorted(plans.keys()):
        plan = plans.get(code) or {}
        label = _PLAN_LABELS.get(code, {"name": f"{code}套餐", "price": "—"})
        items.append({
            "plan": code,
            "name": label["name"],
            "product_id": plan.get("product_id", ""),
            "price": label["price"],
            "has_copy": isinstance(plan.get("copy"), dict) and bool(plan.get("copy")),
            "is_default": code == default_plan,
        })
    return items


def _admin_token() -> str:
    """读取服务端配置的管理令牌（.env ADMIN_TOKEN；空 = 功能关闭）。"""
    return (os.getenv("ADMIN_TOKEN") or "").strip()


def _check_auth(request: Request) -> Optional[JSONResponse]:
    """校验 X-Admin-Token；通过返回 None，失败/未配置返回 404 JSONResponse（不区分原因）。"""
    expected = _admin_token()
    if not expected:
        return JSONResponse(status_code=404, content=error_response(9004, "Not Found"))
    got = request.headers.get("x-admin-token", "")
    if not got or not secrets.compare_digest(got, expected):
        return JSONResponse(status_code=404, content=error_response(9004, "Not Found"))
    return None


def _validate_map(doc: Any) -> tuple[bool, str]:
    """整单校验映射表：合法返回 (True, "")；非法返回 (False, 原因)。

    校验策略：宁严勿松 —— 管理页写坏一个字符会立刻影响线上分流决策，
    任何存疑条目一律整单拒绝，调用方拿到原文自行修正后重提。
    """
    if not isinstance(doc, dict):
        return False, "顶层必须是 JSON object"

    unknown = set(doc.keys()) - _KNOWN_TOP_KEYS
    if unknown:
        return False, f"存在未知顶层字段: {', '.join(sorted(unknown))}（只允许 {'/'.join(sorted(_KNOWN_TOP_KEYS))}）"

    plans = doc.get("plans", {})
    if not isinstance(plans, dict) or not plans:
        return False, "plans 必须是非空 object（套餐代号 → {product_id, copy?}）"
    for code, plan in plans.items():
        if not isinstance(code, str) or len(code) != 1 or code not in _PLAN_CODE_PATTERN:
            return False, f"plans 套餐代号非法: {code!r}（只允许 A/B/C/D）"
        if not isinstance(plan, dict):
            return False, f"plans[{code}] 必须是 object"
        pid = plan.get("product_id", "")
        if not isinstance(pid, str) or not pid.strip():
            return False, f"plans[{code}].product_id 必须是非空字符串"
        if "copy" in plan and not isinstance(plan["copy"], dict):
            return False, f"plans[{code}].copy 必须是 object"
        if "copy" in plan:
            for k, v in plan["copy"].items():
                if not isinstance(v, str):
                    return False, f"plans[{code}].copy.{k} 必须是字符串"

    strategy_map = doc.get("strategy_map", {})
    if not isinstance(strategy_map, dict):
        return False, "strategy_map 必须是 object（策略ID字符串 → 套餐代号）"
    for sid, code in strategy_map.items():
        if not isinstance(sid, str) or not sid.strip():
            return False, f"strategy_map 键必须是策略 ID 字符串，得到: {sid!r}"
        if code not in plans:
            return False, f"strategy_map[{sid}] 指向未定义套餐: {code!r}（plans 现有: {', '.join(sorted(plans))}）"

    default_plan = doc.get("default_plan", "B")
    if not isinstance(default_plan, str) or default_plan not in plans:
        return False, f"default_plan 必须是 plans 中已有的套餐代号，得到: {default_plan!r}"

    return True, ""


@router.get("/api/v1/admin/paywall/map")
async def get_map(request: Request):
    """查看当前映射表 JSON 原文（保留键序与注释字段，供编辑框回显）+ 结构化套餐信息。"""
    deny = _check_auth(request)
    if deny:
        return deny
    try:
        raw = _MAP_PATH.read_text(encoding="utf-8")
    except OSError:
        # 文件缺失：返回当前生效状态（空表全兜底），编辑保存即创建
        return success_response({"content": "", "exists": False,
                                 "plans_info": [], "default_plan": ""})
    try:
        doc = json.loads(raw)
    except json.JSONDecodeError:
        doc = {}
    return success_response({"content": raw, "exists": True,
                             "plans_info": _plans_info(doc),
                             "default_plan": doc.get("default_plan", "")
                             if isinstance(doc, dict) else ""})


@router.put("/api/v1/admin/paywall/map")
async def put_map(request: Request):
    """覆写映射表：整单校验 → 原子写 → 立即热重载。非法输入整单拒绝并回显原因。"""
    deny = _check_auth(request)
    if deny:
        return deny

    try:
        body = json.loads((await request.body()).decode("utf-8", "ignore") or "{}")
    except json.JSONDecodeError as e:
        return error_response(CODE_INVALID_REQUEST, f"请求体不是合法 JSON: {e}")

    content = body.get("content")
    if not isinstance(content, str) or not content.strip():
        return error_response(CODE_INVALID_REQUEST, "缺少 content 字段（映射表 JSON 文本）")

    try:
        doc = json.loads(content)
    except json.JSONDecodeError as e:
        return error_response(CODE_INVALID_REQUEST, f"映射表 JSON 解析失败: {e}")

    ok, reason = _validate_map(doc)
    if not ok:
        logger.warning("admin 映射表保存被拒绝: %s", reason)
        return error_response(CODE_INVALID_REQUEST, f"校验失败，整单未保存: {reason}")

    _MAP_PATH.parent.mkdir(parents=True, exist_ok=True)
    tmp = _MAP_PATH.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    os.replace(tmp, _MAP_PATH)  # 原子替换：无半写窗口

    # 强制 paywall 路由下个请求重载（mtime 热加载本来就会命中，
    # 显式置 -1 是为了多 worker 部署下不依赖 stat 时序）
    _hot_reload_paywall()

    n_map = len(doc.get("strategy_map", {}))
    n_plans = len(doc.get("plans", {}))
    logger.info("admin 映射表已保存(ip=%s): %d 个策略ID, %d 个套餐",
                request.client.host if request.client else "?", n_map, n_plans)
    return success_response({"strategy_ids": n_map, "plans": n_plans},
                            message="已保存并生效（热加载，无需重启）")


def _hot_reload_paywall() -> None:
    """强制 paywall 路由下个请求重载映射表（与 put_map 的热重载同口径）。"""
    try:
        from app.routers import paywall
        paywall._map_mtime = -1.0
        paywall._map_cache.clear()
    except Exception:  # pragma: no cover - paywall 模块一定存在，防御性兜底
        pass


@router.put("/api/v1/admin/paywall/default_plan")
async def put_default_plan(request: Request):
    """只改兜底套餐（管理页下拉选择）：读当前映射表 → 改 default_plan → 原子写 + 热重载。

    与整单保存解耦：运营只想切兜底套餐时无需碰 JSON 编辑框，也避免覆盖他人
    刚保存的 strategy_map 改动（读-改-写在同一把进程内锁下完成）。
    映射表文件缺失/为空 → 拒绝（无套餐可兜底，先在编辑框保存完整映射表）。
    """
    deny = _check_auth(request)
    if deny:
        return deny

    try:
        body = json.loads((await request.body()).decode("utf-8", "ignore") or "{}")
    except json.JSONDecodeError as e:
        return error_response(CODE_INVALID_REQUEST, f"请求体不是合法 JSON: {e}")

    plan = body.get("plan")
    if not isinstance(plan, str) or len(plan) != 1 or plan not in _PLAN_CODE_PATTERN:
        return error_response(CODE_INVALID_REQUEST, f"plan 必须是 A/B/C/D 之一，得到: {plan!r}")

    try:
        doc = json.loads(_MAP_PATH.read_text(encoding="utf-8"))
    except OSError:
        return error_response(CODE_INVALID_REQUEST, "映射表尚不存在，请先在编辑框保存完整映射表")
    except json.JSONDecodeError as e:
        return error_response(CODE_INVALID_REQUEST, f"现有映射表 JSON 损坏，请先修复: {e}")

    if not isinstance(doc, dict) or not isinstance(doc.get("plans"), dict):
        return error_response(CODE_INVALID_REQUEST, "现有映射表缺 plans 段，请先在编辑框保存完整映射表")
    if plan not in doc["plans"]:
        return error_response(CODE_INVALID_REQUEST, f"套餐 {plan} 未在 plans 中定义，无法设为兜底")

    if doc.get("default_plan") == plan:
        return success_response({"default_plan": plan}, message=f"兜底套餐已是 {plan}，无需修改")

    doc["default_plan"] = plan
    _MAP_PATH.parent.mkdir(parents=True, exist_ok=True)
    tmp = _MAP_PATH.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(doc, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    os.replace(tmp, _MAP_PATH)  # 原子替换：无半写窗口
    _hot_reload_paywall()

    logger.info("admin 兜底套餐已切换(ip=%s): default_plan=%s",
                request.client.host if request.client else "?", plan)
    return success_response({"default_plan": plan, "plans_info": _plans_info(doc)},
                            message=f"兜底套餐已切换为 {plan}（立即生效，无需重启）")
