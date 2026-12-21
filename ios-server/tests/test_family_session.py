"""家庭账号：Apple 登录建号/找号、会话校验、bootstrap。"""
import asyncio
import time

from app.family import users
from app.family.session import issue_token
from tests.family_helpers import call, sign_in


def test_sign_in_creates_user_and_token(family_app):
    client, app = family_app
    token, uid = sign_in(client, app, sub="apple-sub-a", name={"givenName": "小明"})
    assert token
    r = call(client, "/api/v1/family/bootstrap", token=token)
    body = r.json()
    assert body["ok"] is True
    assert body["result"]["user"]["id"] == uid
    assert body["result"]["user"]["displayName"] == "小明"
    assert body["result"]["snapshot"] is None
    assert body["result"]["pendingSos"] == []


def test_same_apple_account_maps_to_one_user(family_app):
    client, app = family_app
    _, first = sign_in(client, app, sub="apple-sub-a")
    _, second = sign_in(client, app, sub="apple-sub-a")
    assert first == second


async def test_upsert_by_apple_sub_reuses_row_inserted_concurrently(db, monkeypatch):
    """并发首登：select 之后、insert 之前对方已建同一 apple_sub 的号 → 不抛异常，返回已有账号。"""
    sub = "race-sub"
    real_one = db.one
    competed = False

    async def one_then_compete(sql, params=()):
        nonlocal competed
        row = await real_one(sql, params)
        if not competed and row is None and sql.startswith("SELECT * FROM users WHERE apple_sub"):
            competed = True  # 模拟并发：这次查询没找到后，另一请求立刻插入了同一 sub
            await db.execute(
                "INSERT INTO users (apple_sub, display_name, created_at) VALUES (?, '对方', 1)",
                (sub,))
        return row

    monkeypatch.setattr(db, "one", one_then_compete)
    user, created = await users.upsert_by_apple_sub(db, sub, "小明", 1_000_000)
    assert created is False
    assert user["display_name"] == "对方"
    rows = await db.all("SELECT * FROM users WHERE apple_sub = ?", (sub,))
    assert len(rows) == 1


def test_sign_in_rejects_bad_identity_token(family_app):
    client, _ = family_app
    r = call(client, "/api/v1/family/session", {"identityToken": "nope"})
    assert r.json() == {"ok": False, "code": 9021, "message": "Apple 登录凭证校验失败"}


def test_bootstrap_requires_session(family_app):
    client, _ = family_app
    assert call(client, "/api/v1/family/bootstrap", {}).json()["code"] == 9021
    assert call(client, "/api/v1/family/bootstrap", {}, token="not-a-jwt").json()["code"] == 9021


def test_expired_session_token_rejected_over_http(family_app):
    """exp 在过去的会话令牌 → 9021，而不是继续放行。"""
    client, app = family_app
    _, uid = sign_in(client, app, sub="exp-user")
    secret = app.state.settings.session_secret
    expired = issue_token(secret, uid, ttl_days=1, now=int(time.time()) - 2 * 86_400)
    r = call(client, "/api/v1/family/bootstrap", {}, token=expired)
    assert r.status_code == 200 and r.json()["code"] == 9021


def test_non_string_token_returns_9021(family_app):
    """请求体里 token 是数字等非字符串 → 9021，绝不 500。"""
    client, _ = family_app
    r = call(client, "/api/v1/family/bootstrap", {}, token=12345)
    assert r.status_code == 200
    assert r.json()["code"] == 9021


def test_sign_in_binds_device_with_empty_token(family_app):
    """登录绑定设备：devices 行存在、绑到刚建的号、推送令牌为空（不覆盖登记）。"""
    client, app = family_app
    _, uid = sign_in(client, app, sub="bind-user")

    async def probe():
        return await app.state.family_db.one("SELECT * FROM devices WHERE device_id = 'dev-1'")

    row = asyncio.run(probe())
    assert row is not None
    assert row["user_id"] == uid
    assert row["push_token"] == "" and row["push_env"] == ""


def test_sign_in_defaults_display_name(family_app):
    client, app = family_app
    token, _ = sign_in(client, app, sub="apple-sub-b")
    r = call(client, "/api/v1/family/bootstrap", token=token)
    assert r.json()["result"]["user"]["displayName"] == "家人"


def test_sign_in_accepts_prejoined_name_string(family_app):
    """客户端（iOS AppleDisplayName）发的是已拼接的姓名字符串 → 直接采用（离线契约
    联调 Task 46 修复：此前只认 dict，字符串一律回退「家人」，Apple 姓名被静默丢弃）。"""
    client, app = family_app
    app.state.apple_verifier.tokens["tok-string-name"] = "sub-string-name"
    r = call(client, "/api/v1/family/session",
             {"identityToken": "tok-string-name", "name": "王小明"})
    assert r.json()["ok"] is True, r.text
    assert r.json()["result"]["user"]["displayName"] == "王小明"
    # 超 10 字截断；纯空白仍回退「家人」
    app.state.apple_verifier.tokens["tok-long-name"] = "sub-long-name"
    r = call(client, "/api/v1/family/session",
             {"identityToken": "tok-long-name", "name": "一二三四五六七八九十百千"})
    assert r.json()["result"]["user"]["displayName"] == "一二三四五六七八九十"
    app.state.apple_verifier.tokens["tok-blank-name"] = "sub-blank-name"
    r = call(client, "/api/v1/family/session",
             {"identityToken": "tok-blank-name", "name": "   "})
    assert r.json()["result"]["user"]["displayName"] == "家人"


def test_session_is_rate_limited(family_app):
    client, app = family_app
    r = None
    for i in range(12):  # 登录限流每分钟 10 次
        app.state.apple_verifier.tokens[f"tok-{i}"] = f"sub-{i}"
        r = call(client, "/api/v1/family/session", {"identityToken": f"tok-{i}"})
    assert r.json()["code"] == 9007
