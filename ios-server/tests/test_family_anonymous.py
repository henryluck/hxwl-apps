"""匿名会话（方案 A，2026-12-22）：设备匿名身份建号/找号；Apple 登录与匿名身份的归属合并。

规则（users.resolve_apple_login）：
  1. Apple sub 已有账号 B → 复用 B，并把设备挪到 B（匿名身份 A 让位）
  2. 无 B、设备有匿名身份 A → apple_sub 绑到 A（权益/家庭继承）
  3. 都没有 → 新建（apple_sub + device_user_id 同时写入）
"""
import asyncio

from app.errors import CODE_BUSINESS_INVALID
from app.family import entitlement, users
from app.family.timeutil import now_ms
from tests.family_helpers import anon_sign_in, call, device, sign_in

DAY = 86_400_000


def _user_row(app, uid):
    async def probe():
        return await app.state.family_db.one("SELECT * FROM users WHERE id = ?", (uid,))
    return asyncio.run(probe())


def _grant_direct(app, uid, expires_ms):
    """直接写权益记录（绕过 store/verify 的天枢转发）。"""
    from app.family.timeutil import now_ms

    async def probe():
        await entitlement.record(app.state.family_db, uid, "guard.week", f"tx-{uid}", "prod",
                                 now_ms() + expires_ms, now_ms())
    asyncio.run(probe())


# ---- 匿名会话接口 ----

def test_anonymous_session_creates_user_without_apple(family_app):
    client, app = family_app
    token, uid = anon_sign_in(client)
    assert token
    row = _user_row(app, uid)
    assert row["apple_sub"] is None
    assert row["device_user_id"] == "dev-1"
    assert row["display_name"] == f"家人{uid}"   # 匿名建号默认「家人{id}」（12.23 row=10）
    r = call(client, "/api/v1/family/bootstrap", token=token)
    assert r.json()["ok"] is True
    assert r.json()["result"]["user"]["id"] == uid


def test_same_device_maps_to_one_anonymous_user(family_app):
    """同一设备重复匿名登录 → 同一个用户（冷启动/重装不清 Keychain 时不会重复建号）。"""
    client, _ = family_app
    _, first = anon_sign_in(client)
    _, second = anon_sign_in(client)
    assert first == second


def test_different_devices_map_to_different_users(family_app):
    client, _ = family_app
    _, a = anon_sign_in(client, adhead=device(1))
    _, b = anon_sign_in(client, adhead=device(2))
    assert a != b


def test_anonymous_session_requires_device_id(family_app):
    """deviceId 缺失 → 参数不合法（9028），不建号。"""
    client, app = family_app
    r = call(client, "/api/v1/family/session/anonymous", {},
             adhead={"prdId": "1", "model": "iPhone"})
    assert r.json()["ok"] is False
    assert r.json()["code"] == CODE_BUSINESS_INVALID

    async def count():
        return (await app.state.family_db.one("SELECT COUNT(*) AS n FROM users"))["n"]
    assert asyncio.run(count()) == 0


def test_anonymous_session_rejects_overlong_device_id(family_app):
    client, _ = family_app
    r = call(client, "/api/v1/family/session/anonymous", {},
             adhead=device(1) | {"deviceId": "x" * 129})
    assert r.json()["code"] == CODE_BUSINESS_INVALID


def test_anonymous_session_binds_device_row(family_app):
    client, app = family_app
    _, uid = anon_sign_in(client)
    row = asyncio.run(app.state.family_db.one("SELECT * FROM devices WHERE device_id = 'dev-1'"))
    assert row["user_id"] == uid and row["push_token"] == ""


def test_anonymous_session_is_rate_limited(family_app):
    client, _ = family_app
    r = None
    for _ in range(12):  # anon 限流每分钟 10 次
        r = call(client, "/api/v1/family/session/anonymous", {})
    assert r.json()["code"] == 9007


# ---- Apple 登录与匿名身份的归属 ----

def test_apple_login_on_anonymous_device_inherits_user(family_app):
    """规则 2：设备先匿名建号 A，再 Apple 登录（该 sub 从未见过）→ 绑到 A，不新建。"""
    client, app = family_app
    _, anon_uid = anon_sign_in(client)
    token, uid = sign_in(client, app, sub="new-apple", name="小明")
    assert uid == anon_uid
    row = _user_row(app, uid)
    assert row["apple_sub"] == "new-apple"
    assert row["device_user_id"] == "dev-1"
    assert row["display_name"] == "小明"  # Apple 姓名覆盖默认「家人」


def test_apple_login_keeps_anonymous_entitlement(family_app):
    """规则 2 的价值：匿名期间买的权益在绑定 Apple 后仍有效（服务端权益按 user_id 存）。"""
    client, app = family_app
    _, anon_uid = anon_sign_in(client)
    _grant_direct(app, anon_uid, 30 * DAY)
    _, uid = sign_in(client, app, sub="buyer-apple")
    assert uid == anon_uid

    async def active():
        from app.family.timeutil import now_ms
        return await entitlement.is_active(app.state.family_db, uid, now_ms())
    assert asyncio.run(active()) is True


def test_apple_login_reuses_existing_account_and_moves_device(family_app):
    """规则 1：Apple sub 已绑在 B（另一台设备）；在设备 2 上用同一 Apple ID 登录 → 复用 B，
    设备 2 挪到 B，设备 2 原来的匿名身份 A 失去 device_user_id。"""
    client, app = family_app
    _, b = sign_in(client, app, sub="shared-apple", adhead=device(1))
    assert _user_row(app, b)["device_user_id"] == "dev-1"
    _, a = anon_sign_in(client, adhead=device(2))
    assert a != b
    _, uid = sign_in(client, app, sub="shared-apple", adhead=device(2))
    assert uid == b
    assert _user_row(app, b)["device_user_id"] == "dev-2"
    assert _user_row(app, a)["device_user_id"] is None
    assert _user_row(app, a)["apple_sub"] is None


def test_apple_login_without_anonymous_still_creates_user(family_app):
    """规则 3：设备没有匿名身份、sub 也未见过 → 新建，apple_sub 与 device_user_id 同时写入。"""
    client, app = family_app
    _, uid = sign_in(client, app, sub="fresh-apple")
    row = _user_row(app, uid)
    assert row["apple_sub"] == "fresh-apple"
    assert row["device_user_id"] == "dev-1"


def test_apple_login_same_device_same_apple_is_idempotent(family_app):
    client, app = family_app
    _, first = sign_in(client, app, sub="idem-apple")
    _, second = sign_in(client, app, sub="idem-apple")
    assert first == second
    assert _user_row(app, first)["device_user_id"] == "dev-1"


def test_anonymous_after_apple_login_returns_same_user(family_app):
    """已绑定 Apple 的设备再走匿名接口（客户端无令牌时）→ 命中同一用户，不另建。"""
    client, app = family_app
    _, apple_uid = sign_in(client, app, sub="both-apple")
    _, anon_uid = anon_sign_in(client)
    assert anon_uid == apple_uid


def test_switch_apple_id_on_same_device_creates_new_user_and_moves_device(family_app):
    """规则 3：设备已绑 Apple 甲，再用 Apple 乙登录 → 新建用户 C，设备归属挪到 C；
    甲保留 apple_sub（可凭 Apple 登录找回）但失去 device_user_id。"""
    client, app = family_app
    _, first = sign_in(client, app, sub="apple-one")
    assert _user_row(app, first)["device_user_id"] == "dev-1"
    _, second = sign_in(client, app, sub="apple-two")
    assert second != first
    assert _user_row(app, second)["apple_sub"] == "apple-two"
    assert _user_row(app, second)["device_user_id"] == "dev-1"
    assert _user_row(app, first)["apple_sub"] == "apple-one"
    assert _user_row(app, first)["device_user_id"] is None
    # 这台设备之后匿名登录命中乙；甲凭 Apple 登录仍能回来并把设备再挪回去
    _, anon_uid = anon_sign_in(client)
    assert anon_uid == second
    _, back = sign_in(client, app, sub="apple-one")
    assert back == first
    assert _user_row(app, first)["device_user_id"] == "dev-1"


def test_deleted_anonymous_user_is_recreated_fresh(family_app):
    """注销（删 users 行）后再匿名登录 → 新 id，旧权益不复活。"""
    client, app = family_app
    token, uid = anon_sign_in(client)
    _grant_direct(app, uid, 30 * DAY)
    r = call(client, "/api/v1/family/account/delete", {}, token=token)
    assert r.json()["ok"] is True
    _, new_uid = anon_sign_in(client)
    assert new_uid != uid

    async def active():
        from app.family.timeutil import now_ms
        return await entitlement.is_active(app.state.family_db, new_uid, now_ms())
    assert asyncio.run(active()) is False


# ---- 服务层：resolve_apple_login 的并发与边界 ----

async def test_resolve_apple_login_reuses_row_inserted_concurrently(db, monkeypatch):
    """并发首登同一 sub：select 未命中后对方已建号 → 复用，不抛。"""
    sub = "race-apple"
    real_one = db.one
    competed = False

    async def one_then_compete(sql, params=()):
        nonlocal competed
        row = await real_one(sql, params)
        if not competed and row is None and sql.startswith("SELECT * FROM users WHERE apple_sub"):
            competed = True
            await db.execute(
                "INSERT INTO users (apple_sub, device_user_id, display_name, created_at) "
                "VALUES (?, 'dev-race', '对方', 1)", (sub,))
        return row

    monkeypatch.setattr(db, "one", one_then_compete)
    user, created = await users.resolve_apple_login(db, sub, "小明", "dev-race", 1_000_000)
    assert created is False
    assert user["display_name"] == "对方"
    assert user["device_user_id"] == "dev-race"


async def test_resolve_apple_login_blank_display_name_keeps_default(db):
    """Apple 没给姓名（空串）→ 匿名用户已有称呼保留；新用户用「家人」。"""
    anon = await users.upsert_anonymous(db, "dev-nn", 1)
    await db.execute("UPDATE users SET display_name = '爸爸' WHERE id = ?", (anon[0]["id"],))
    user, _ = await users.resolve_apple_login(db, "sub-nn", "", "dev-nn", 2)
    assert user["display_name"] == "爸爸"

    fresh, _ = await users.resolve_apple_login(db, "sub-nn2", "", "dev-nn2", 3)
    assert fresh["display_name"] == "家人"


async def test_upsert_anonymous_concurrent_insert_reuses_row(db, monkeypatch):
    """并发匿名首登同一设备：撞 UNIQUE(device_user_id) 的一方复用。"""
    real_one = db.one
    competed = False

    async def one_then_compete(sql, params=()):
        nonlocal competed
        row = await real_one(sql, params)
        if not competed and row is None and sql.startswith("SELECT * FROM users WHERE device_user_id"):
            competed = True
            await db.execute(
                "INSERT INTO users (apple_sub, device_user_id, display_name, created_at) "
                "VALUES (NULL, 'dev-race2', '对方', 1)")
        return row

    monkeypatch.setattr(db, "one", one_then_compete)
    user, created = await users.upsert_anonymous(db, "dev-race2", 1_000_000)
    assert created is False
    assert user["display_name"] == "对方"
