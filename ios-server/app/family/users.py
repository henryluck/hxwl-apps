"""用户表与设备绑定。"""
import sqlite3
from typing import Optional

from app.errors import CODE_BUSINESS_INVALID, CODE_UNAUTHENTICATED, FamilyError
from app.family.db import Database

DEFAULT_DISPLAY_NAME = "家人"
MAX_DEVICE_ID_LEN = 128  # 设备号上限（adhead 来自客户端，进库前限长）


def public(user: dict) -> dict:
    """对外只暴露安全字段。"""
    return {"id": user["id"], "displayName": user["display_name"], "phone": user["phone"],
            "createdAt": user["created_at"]}


async def get_user(db: Database, user_id: int) -> Optional[dict]:
    return await db.one("SELECT * FROM users WHERE id = ?", (user_id,))


async def upsert_by_apple_sub(db: Database, apple_sub: str, display_name: str, now: int) -> tuple:
    """按 Apple sub 找号；找不到则建号。返回 (user, created)。

    两个请求并发首登同一 Apple 账号时会撞 UNIQUE(apple_sub)：输了的一方
    复用对方刚建的号（返回 (user, False)），而不是把唯一约束冲突漏成 9000。
    """
    user = await db.one("SELECT * FROM users WHERE apple_sub = ?", (apple_sub,))
    if user:
        return user, False
    try:
        user_id = await db.execute(
            "INSERT INTO users (apple_sub, display_name, phone, created_at) VALUES (?, ?, '', ?)",
            (apple_sub, display_name or DEFAULT_DISPLAY_NAME, now))
    except sqlite3.IntegrityError:
        user = await db.one("SELECT * FROM users WHERE apple_sub = ?", (apple_sub,))
        if user is None:
            raise  # 不是并发建号（号又被并发删了等）：按原样抛给上层
        return user, False
    return await get_user(db, user_id), True


async def bind_device(db: Database, adhead: dict, user_id: int, now: int) -> None:
    """登录时把设备号绑到当前用户（不覆盖已登记的推送 token）。"""
    device_id = str((adhead or {}).get("deviceId") or "").strip()
    if not device_id or len(device_id) > MAX_DEVICE_ID_LEN:
        return  # 超长设备号视同无效，登录绑定静默跳过、不报错
    await db.execute(
        """INSERT INTO devices (device_id, user_id, push_token, push_env, model, system_version,
                                  app_version, last_seen_at)
           VALUES (?, ?, '', '', '', '', '', ?)
           ON CONFLICT(device_id) DO UPDATE SET user_id = excluded.user_id,
                                                last_seen_at = excluded.last_seen_at""",
        (device_id, user_id, now))


async def update_me(db: Database, user_id: int, display_name: Optional[str],
                    phone: Optional[str]) -> dict:
    """更新称呼/电话（传 None 的字段不改）。"""
    sets, params = [], []
    if display_name is not None:
        name = str(display_name).strip()
        if not 1 <= len(name) <= 10:
            raise FamilyError(CODE_BUSINESS_INVALID, "称呼需为 1–10 个字")
        sets.append("display_name = ?")
        params.append(name)
    if phone is not None:
        value = str(phone).strip()
        if len(value) > 16:
            raise FamilyError(CODE_BUSINESS_INVALID, "电话号码不能超过 16 位")
        sets.append("phone = ?")
        params.append(value)
    if sets:
        params.append(user_id)
        await db.execute(f"UPDATE users SET {', '.join(sets)} WHERE id = ?", params)
    user = await get_user(db, user_id)
    if user is None:
        raise FamilyError(CODE_UNAUTHENTICATED, "登录已失效，请重新登录")
    return user


async def register_device(db: Database, adhead: dict, user_id: int, payload: Optional[dict],
                          now: int) -> None:
    """登记推送令牌与设备信息（登录后、通知权限有结果后调用）。令牌为空表示清除。"""
    adhead = adhead or {}
    device_id = str(adhead.get("deviceId") or "").strip()
    if not device_id:
        raise FamilyError(CODE_BUSINESS_INVALID, "缺少设备标识")
    if len(device_id) > MAX_DEVICE_ID_LEN:
        raise FamilyError(CODE_BUSINESS_INVALID, "设备标识不合法")
    p = payload if isinstance(payload, dict) else {}

    def _field(key: str, limit: int, default: str = "") -> str:
        value = str(p.get(key) or "").strip()
        if len(value) > limit:
            raise FamilyError(CODE_BUSINESS_INVALID, "设备信息过长")
        # 兜底值同样来自客户端 adhead：去空格并截断到上限，只截断不报错
        return value or str(default).strip()[:limit]

    token = _field("pushToken", 256)
    env = _field("pushEnv", 16, "production")
    if env not in ("sandbox", "production"):
        raise FamilyError(CODE_BUSINESS_INVALID, "推送环境取值不合法")
    async with db.transaction():
        await db.execute(
            """INSERT INTO devices (device_id, user_id, push_token, push_env, model,
                                      system_version, app_version, last_seen_at)
               VALUES (?, ?, ?, ?, ?, ?, ?, ?)
               ON CONFLICT(device_id) DO UPDATE SET user_id = excluded.user_id,
                                                    push_token = excluded.push_token,
                                                    push_env = excluded.push_env,
                                                    model = excluded.model,
                                                    system_version = excluded.system_version,
                                                    app_version = excluded.app_version,
                                                    last_seen_at = excluded.last_seen_at""",
            (device_id, user_id, token, env if token else "",
             _field("model", 50, str(adhead.get("model") or "")),
             _field("systemVersion", 50, str(adhead.get("sysVersion") or "")),
             _field("appVersion", 50, str(adhead.get("appVersion") or "")), now))
        if token:
            # 一个令牌只对应一台设备：换设备登记后，旧设备行不再持有该令牌
            await db.execute(
                "UPDATE devices SET push_token = '' WHERE push_token = ? AND device_id != ?",
                (token, device_id))
