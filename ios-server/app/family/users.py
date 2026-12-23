"""用户表与设备绑定。"""
import sqlite3
from typing import Optional

from app.errors import CODE_BUSINESS_INVALID, CODE_UNAUTHENTICATED, FamilyError
from app.family.db import Database

DEFAULT_DISPLAY_NAME = "家人"
MAX_DEVICE_ID_LEN = 128  # 设备号上限（adhead 来自客户端，进库前限长）
# 头像 URL 前缀（StaticFiles 挂在 /avatars；见 main.py）。相对路径——客户端按 baseURL 拼。
AVATAR_URL_PREFIX = "/avatars/"


def avatar_url(user: dict) -> str:
    """有头像 key 才给 URL；带 ?v=<ts> 版本参数穿透 URLCache/CDN。无头像返回空串（客户端用默认插画）。"""
    key = user.get("avatar_key") or ""
    if not key:
        return ""
    from app.family.avatar import AvatarStore
    return f"{AVATAR_URL_PREFIX}{key}?v={AvatarStore.version(key)}"


def public(user: dict) -> dict:
    """对外只暴露安全字段。"""
    return {"id": user["id"], "displayName": user["display_name"], "phone": user["phone"],
            "avatarUrl": avatar_url(user), "createdAt": user["created_at"]}


async def get_user(db: Database, user_id: int) -> Optional[dict]:
    return await db.one("SELECT * FROM users WHERE id = ?", (user_id,))


async def resolve_apple_login(db: Database, apple_sub: str, display_name: str,
                              device_user_id: str, now: int) -> tuple:
    """Apple 登录的用户归属（匿名会话改造的核心规则）。

    记 B = 该 Apple sub 已绑定的用户，A = 该设备当前的匿名用户（device_user_id 命中且 apple_sub 为空）。
    原则：**身份跟着 Apple ID 走，设备归属跟着最新登录走**。
      1. B 存在 → 复用 B；若设备不归 B，把 device_user_id 挪到 B（原持有者失去设备归属，
         但它若有 apple_sub 仍可通过 Apple 登录找回；若是空壳匿名号则不再被命中）。
      2. B 不存在、A 存在 → apple_sub 绑到 A（匿名期间买的权益、建过的家庭全部保留）。
      3. B 不存在、A 不存在或 A 已绑别的 Apple 账号（同设备切换 Apple ID）→ 新建 C，
         device_user_id 挪到 C（同规则 1 的挪法）。
    返回 (user, created)。
    """
    b = await db.one("SELECT * FROM users WHERE apple_sub = ?", (apple_sub,))
    if b is not None:
        created = False
        target = b  # 老用户称呼可能是自填的，不用本次 Apple 姓名覆盖
    else:
        a = (await db.one("SELECT * FROM users WHERE device_user_id = ?", (device_user_id,))
             if device_user_id else None)
        if a is not None and not a.get("apple_sub"):
            # Apple 没给姓名（仅首次授权才返回 fullName）→ 保留匿名期间用户自填的称呼
            await db.execute("UPDATE users SET apple_sub = ?, display_name = ? WHERE id = ?",
                             (apple_sub, display_name or a["display_name"] or DEFAULT_DISPLAY_NAME,
                              a["id"]))
            return await get_user(db, a["id"]), False
        created = True
        name = display_name or DEFAULT_DISPLAY_NAME
        try:
            new_id = await db.execute(
                "INSERT INTO users (apple_sub, display_name, phone, created_at) VALUES (?, ?, '', ?)",
                (apple_sub, name, now))
        except sqlite3.IntegrityError:
            # 并发首登同一 sub：对方刚建了号 → 复用（与 upsert_by_apple_sub 同款保护）
            b = await db.one("SELECT * FROM users WHERE apple_sub = ?", (apple_sub,))
            if b is None:
                raise
            created, new_id = False, b["id"]
        target = {"id": new_id}
    if device_user_id and target.get("device_user_id") != device_user_id:
        await _move_device(db, device_user_id, target["id"])
    return await get_user(db, target["id"]), created


async def _move_device(db: Database, device_user_id: str, user_id: int) -> None:
    """把 device_user_id 的归属挪到 user_id（先清原持有者，避免 UNIQUE 冲突）。"""
    await db.execute("UPDATE users SET device_user_id = NULL WHERE device_user_id = ? AND id != ?",
                     (device_user_id, user_id))
    await db.execute("UPDATE users SET device_user_id = ? WHERE id = ?", (device_user_id, user_id))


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


def device_user_id_from(adhead: dict) -> str:
    """从 adhead 取设备匿名 ID（去空白、限长；无效返回空串）。"""
    value = str((adhead or {}).get("deviceId") or "").strip()
    return value if 0 < len(value) <= MAX_DEVICE_ID_LEN else ""


async def upsert_anonymous(db: Database, device_user_id: str, now: int) -> tuple:
    """按设备匿名 ID 找号；找不到则建号（apple_sub 为空，未绑定 Apple）。返回 (user, created)。

    与 upsert_by_apple_sub 同款并发保护：撞 UNIQUE(device_user_id) 的一方复用对方的号。
    """
    user = await db.one("SELECT * FROM users WHERE device_user_id = ?", (device_user_id,))
    if user:
        return user, False
    try:
        user_id = await db.execute(
            "INSERT INTO users (apple_sub, device_user_id, display_name, phone, created_at) "
            "VALUES (NULL, ?, ?, '', ?)", (device_user_id, DEFAULT_DISPLAY_NAME, now))
    except sqlite3.IntegrityError:
        user = await db.one("SELECT * FROM users WHERE device_user_id = ?", (device_user_id,))
        if user is None:
            raise
        return user, False
    # 测试反馈 12.23 row=10：匿名进来所有人称呼都是「家人」分不清——建号后按 id 回填
    # 「家人{id}」（用户在设置里可随时改）。
    name = f"{DEFAULT_DISPLAY_NAME}{user_id}"
    await db.execute("UPDATE users SET display_name = ? WHERE id = ?", (name, user_id))
    return await get_user(db, user_id), True


async def bind_apple_sub(db: Database, user_id: int, apple_sub: str) -> Optional[dict]:
    """把 Apple sub 绑到已有用户（匿名用户首次 Apple 登录时调用；权益/家庭/位置随之继承）。

    返回更新后的用户行；该 apple_sub 已绑在别的用户上时返回 None（调用方应改走
        upsert_by_apple_sub 复用那个号，并把当前设备切过去）。
    """
    try:
        changed = await db.execute_rowcount(
            "UPDATE users SET apple_sub = ? WHERE id = ?", (apple_sub, user_id))
    except sqlite3.IntegrityError:
        return None
    if not changed:
        return None
    return await get_user(db, user_id)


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


async def set_avatar_key(db: Database, user_id: int, key: str) -> dict:
    """写入头像 key（空串 = 清除）。文件由调用方（routers_account）经 AvatarStore 管理。"""
    await db.execute("UPDATE users SET avatar_key = ? WHERE id = ?", (key, user_id))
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
