"""权益记录与订阅门控：验单成功记录权益、到期判定、应用字段不转发天枢。"""
from types import SimpleNamespace

from app.deps import ParsedRequest
from app.family import entitlement
from app.family.session import issue_token
from app.family.timeutil import now_ms
from app.routers import iap
from tests.family_helpers import call, make_user, sign_in

DAY = 86_400_000
MAX_SPAN = entitlement.MAX_ENTITLEMENT_SPAN_MS  # 400 天（年订 + 宽限期）


async def test_record_and_state(db):
    now = 1_000_000
    uid = await make_user(db, now=now)
    assert await entitlement.is_active(db, uid, now) is False
    assert await entitlement.state(db, uid, now) == {"state": "none", "expiresAt": 0, "productId": ""}
    await entitlement.record(db, uid, "guard.week", "otx-1", "sandbox", now + 7 * DAY, now)
    assert await entitlement.is_active(db, uid, now) is True
    assert await entitlement.is_active(db, uid, now + 7 * DAY) is False  # 到期那一刻即失效
    assert await entitlement.state(db, uid, now + 8 * DAY) == {
        "state": "expired", "expiresAt": now + 7 * DAY, "productId": "guard.week"}


async def test_record_overwrites_previous(db):
    now = 1_000_000
    uid = await make_user(db, now=now)
    await entitlement.record(db, uid, "guard.week", "otx-1", "sandbox", now + 7 * DAY, now)
    await entitlement.record(db, uid, "guard.year", "otx-1", "sandbox", now + 365 * DAY, now)
    assert await entitlement.state(db, uid, now + 30 * DAY) == {
        "state": "active", "expiresAt": now + 365 * DAY, "productId": "guard.year"}


def _verify(client, token, **extra):
    data = {"transactionId": "tx-1", "simulatesAskToBuyInSandbox": True, "productId": "guard.week",
            "environment": "sandbox", "expiresAtMs": now_ms() + 7 * DAY}
    data.update(extra)
    return call(client, "/api/v1/store/verify", data, token=token)


def test_verify_records_entitlement(family_app):
    client, app = family_app
    token, _ = sign_in(client, app)
    assert _verify(client, token).json()["ok"] is True
    ent = call(client, "/api/v1/family/bootstrap", token=token).json()["result"]["entitlement"]
    assert ent["state"] == "active" and ent["productId"] == "guard.week"


def test_verify_without_token_or_expiry_records_nothing(family_app):
    client, app = family_app
    token, _ = sign_in(client, app)
    call(client, "/api/v1/store/verify", {"transactionId": "tx-1", "simulatesAskToBuyInSandbox": True,
                                          "expiresAtMs": now_ms() + DAY})
    call(client, "/api/v1/store/verify", {"transactionId": "tx-2", "simulatesAskToBuyInSandbox": True},
         token=token)
    ent = call(client, "/api/v1/family/bootstrap", token=token).json()["result"]["entitlement"]
    assert ent["state"] == "none"


def test_app_fields_are_not_forwarded_to_tianxu(family_app):
    """expiresAtMs 等应用字段只用于权益记录，不发给天枢。"""
    client, app = family_app
    seen = []

    async def fake_forward(path, adheader, data, rid=""):
        seen.append(dict(data))
        return {"ok": True, "code": 0, "message": "", "result": {}}

    async def fake_token():
        return "TOK"

    app.state.tianxu.forward = fake_forward
    app.state.tianxu.get_access_token = fake_token
    token, _ = sign_in(client, app)
    _verify(client, token, originalTransactionId="otx-9")
    assert seen[0] == {"transactionId": "tx-1", "simulatesAskToBuyInSandbox": True}


def test_restore_records_entitlement(family_app):
    client, app = family_app
    token, _ = sign_in(client, app)
    r = call(client, "/api/v1/store/restore",
             {"orderInfoList": [{"transactionId": "t1", "originTransactionId": "o1"}],
              "productId": "guard.year", "expiresAtMs": now_ms() + 365 * DAY}, token=token)
    assert r.json()["ok"] is True
    ent = call(client, "/api/v1/family/bootstrap", token=token).json()["result"]["entitlement"]
    assert ent["state"] == "active" and ent["productId"] == "guard.year"


def test_verify_records_lifetime_entitlement_without_expiry(family_app):
    """终身买断（非消耗型）交易无 expiresAtMs：按商品 id 记为永久有效。"""
    client, app = family_app
    token, _ = sign_in(client, app)
    r = call(client, "/api/v1/store/verify",
             {"transactionId": "tx-life-1", "simulatesAskToBuyInSandbox": True,
              "productId": "com.hxwl.zaizem.unlimited", "environment": "sandbox",
              "originalTransactionId": "otx-life-1"}, token=token)
    assert r.json()["ok"] is True
    ent = call(client, "/api/v1/family/bootstrap", token=token).json()["result"]["entitlement"]
    assert ent["state"] == "active"
    assert ent["productId"] == "com.hxwl.zaizem.unlimited"
    assert ent["expiresAt"] == entitlement.LIFETIME_EXPIRES_AT_MS


def test_verify_lifetime_ignores_client_expiry(family_app, monkeypatch):
    """终身买断忽略客户端上报的 expiresAtMs（即使超过 400 天上限也照常记为永久有效）。"""
    client, app = family_app
    fixed_now = now_ms()
    monkeypatch.setattr(iap, "now_ms", lambda: fixed_now)
    token, _ = sign_in(client, app)
    r = call(client, "/api/v1/store/verify",
             {"transactionId": "tx-life-2", "simulatesAskToBuyInSandbox": True,
              "productId": "com.hxwl.zaizem.unlimited", "environment": "sandbox",
              "expiresAtMs": fixed_now + MAX_SPAN + DAY}, token=token)
    assert r.json()["ok"] is True
    ent = call(client, "/api/v1/family/bootstrap", token=token).json()["result"]["entitlement"]
    assert ent["state"] == "active"
    assert ent["expiresAt"] == entitlement.LIFETIME_EXPIRES_AT_MS


def test_restore_records_lifetime_entitlement(family_app):
    """恢复购买上报终身买断（无 expiresAtMs）：记为永久有效。"""
    client, app = family_app
    token, _ = sign_in(client, app)
    r = call(client, "/api/v1/store/restore",
             {"orderInfoList": [{"transactionId": "t1", "originTransactionId": "o1"}],
              "productId": "com.hxwl.zaizem.unlimited", "environment": "sandbox"}, token=token)
    assert r.json()["ok"] is True
    ent = call(client, "/api/v1/family/bootstrap", token=token).json()["result"]["entitlement"]
    assert ent["state"] == "active"
    assert ent["productId"] == "com.hxwl.zaizem.unlimited"
    assert ent["expiresAt"] == entitlement.LIFETIME_EXPIRES_AT_MS


def test_verify_subscription_without_expiry_records_nothing(family_app):
    """非终身商品缺少 expiresAtMs → 不记录权益（原有校验口径保持）。"""
    client, app = family_app
    token, _ = sign_in(client, app)
    call(client, "/api/v1/store/verify",
         {"transactionId": "tx-3", "simulatesAskToBuyInSandbox": True,
          "productId": "com.hxwl.zaizem.weekly"}, token=token)
    ent = call(client, "/api/v1/family/bootstrap", token=token).json()["result"]["entitlement"]
    assert ent["state"] == "none"


def test_verify_still_succeeds_when_entitlement_write_fails(family_app, monkeypatch):
    """权益写入抛异常时，验单转发结果不受影响（写权益失败不得影响转发结果）。"""
    client, app = family_app
    token, _ = sign_in(client, app)

    async def boom(*args, **kwargs):
        raise RuntimeError("权益写入失败")

    monkeypatch.setattr(entitlement, "record", boom)
    r = _verify(client, token)
    assert r.json()["ok"] is True and r.json()["code"] == 0
    ent = call(client, "/api/v1/family/bootstrap", token=token).json()["result"]["entitlement"]
    assert ent["state"] == "none"


def test_verify_rejects_expiry_beyond_bound(family_app, monkeypatch):
    """客户端上报的到期时间比现在晚超过 400 天 → 不记录；验单结果原样返回。"""
    client, app = family_app
    fixed_now = now_ms()
    monkeypatch.setattr(iap, "now_ms", lambda: fixed_now)
    token, _ = sign_in(client, app)
    r = call(client, "/api/v1/store/verify",
             {"transactionId": "tx-1", "simulatesAskToBuyInSandbox": True, "productId": "guard.week",
              "environment": "sandbox", "expiresAtMs": fixed_now + MAX_SPAN + 1}, token=token)
    assert r.json() == {"ok": True, "code": 0, "message": "ok", "result": {}}
    ent = call(client, "/api/v1/family/bootstrap", token=token).json()["result"]["entitlement"]
    assert ent["state"] == "none"


def test_verify_records_expiry_exactly_at_bound(family_app, monkeypatch):
    """到期时间恰好在上限（now + 400 天）→ 照常记录。"""
    client, app = family_app
    fixed_now = now_ms()
    monkeypatch.setattr(iap, "now_ms", lambda: fixed_now)
    token, _ = sign_in(client, app)
    r = call(client, "/api/v1/store/verify",
             {"transactionId": "tx-1", "simulatesAskToBuyInSandbox": True, "productId": "guard.year",
              "environment": "sandbox", "expiresAtMs": fixed_now + MAX_SPAN}, token=token)
    assert r.json()["ok"] is True
    ent = call(client, "/api/v1/family/bootstrap", token=token).json()["result"]["entitlement"]
    assert ent["state"] == "active"
    assert ent["expiresAt"] == fixed_now + MAX_SPAN and ent["productId"] == "guard.year"


def test_verify_records_past_expiry(family_app, monkeypatch):
    """已过期的到期时间照常记录（只限制「晚于现在太多」）。"""
    client, app = family_app
    fixed_now = now_ms()
    monkeypatch.setattr(iap, "now_ms", lambda: fixed_now)
    token, _ = sign_in(client, app)
    r = call(client, "/api/v1/store/verify",
             {"transactionId": "tx-1", "simulatesAskToBuyInSandbox": True, "productId": "guard.week",
              "environment": "sandbox", "expiresAtMs": fixed_now - DAY}, token=token)
    assert r.json()["ok"] is True
    ent = call(client, "/api/v1/family/bootstrap", token=token).json()["result"]["entitlement"]
    assert ent["state"] == "expired"
    assert ent["expiresAt"] == fixed_now - DAY and ent["productId"] == "guard.week"


async def test_sync_entitlement_truncates_long_ids(db):
    """productId/originalTransactionId 落库前限长（64/128 字）。"""
    uid = await make_user(db)
    secret = "unit-test-session-secret-0123456789abcdef"
    state = SimpleNamespace(settings=SimpleNamespace(session_secret=secret), family_db=db)
    token = issue_token(secret, uid)
    req = ParsedRequest(adhead={}, data={}, client_ip="", rid="rid-1", token=token)
    await iap._sync_entitlement(state, req,
                                {"expiresAtMs": now_ms() + DAY, "productId": "p" * 70,
                                 "originalTransactionId": "o" * 130, "environment": "sandbox"},
                                {"ok": True})
    row = await db.one("SELECT * FROM entitlements WHERE user_id = ?", (uid,))
    assert row["product_id"] == "p" * 64
    assert row["original_transaction_id"] == "o" * 128
