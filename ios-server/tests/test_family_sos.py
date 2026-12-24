"""SOS 求助：仅父母可发起、位置可缺、响应状态机、订阅门槛；查看限定本家庭、响应原子切换、发起限流。"""
import pytest

from app.errors import CODE_BUSINESS_INVALID, CODE_SOS_NOT_PENDING, FamilyError
from app.family import families, sos
from tests.family_helpers import HOME, call, family_with_parent, grant, make_user, sign_in


async def test_send_requires_parent_role_and_location_is_optional(db):
    owner, parent, fid = await family_with_parent(db)
    with pytest.raises(FamilyError) as ei:
        await sos.send(db, owner, {}, 10)
    assert ei.value.code == CODE_BUSINESS_INVALID
    r = await sos.send(db, parent, {}, 20)  # 发起时没拿到定位
    assert (r["state"], r["hasLocation"], r["lat"], r["isSelf"], r["canRespond"], r["userName"]) == (
        "pending", False, None, True, False, "妈妈")
    r = await sos.send(db, parent, {"lat": 31.23, "lng": 121.47, "acc": 15, "ts": 19}, 21)
    assert (r["hasLocation"], r["lat"], r["acc"], r["locationAt"], r["createdAt"]) == (
        True, 31.23, 15.0, 19, 21)
    with pytest.raises(FamilyError) as ei:  # 只给了一个坐标
        await sos.send(db, parent, {"lat": 31.23}, 22)
    assert ei.value.code == CODE_BUSINESS_INVALID


async def test_respond_state_machine(db):
    owner, parent, fid = await family_with_parent(db)
    s = await sos.send(db, parent, {}, 20)
    for bad_user, bad_id in ((parent, s["id"]), (owner, 999)):  # 发起人不能响应自己；不存在的求助
        with pytest.raises(FamilyError) as ei:
            await sos.respond(db, bad_user, bad_id, 21)
        assert ei.value.code == CODE_BUSINESS_INVALID
    r = await sos.respond(db, owner, s["id"], 22)
    assert (r["state"], r["responderId"], r["responderName"], r["respondedAt"], r["canRespond"]) == (
        "responded", owner, "小明", 22, False)
    with pytest.raises(FamilyError) as ei:  # 已响应的求助不能再响应
        await sos.respond(db, owner, s["id"], 23)
    assert ei.value.code == CODE_SOS_NOT_PENDING
    assert await sos.pending(db, fid) == []
    with pytest.raises(FamilyError):
        await sos.get(db, 999, owner)


def test_sos_over_http(family_app):
    client, app = family_app
    owner_token, _ = sign_in(client, app, sub="owner", name={"givenName": "小明"})
    code = call(client, "/api/v1/family/create", {"role": "child", "home": HOME},
                token=owner_token).json()["result"]["family"]["inviteCode"]
    parent_token, _ = sign_in(client, app, sub="parent", name={"givenName": "妈妈"})
    grant(client, parent_token)
    r = call(client, "/api/v1/family/join", {"code": code, "role": "parent"}, token=parent_token).json()["result"]
    parent_name = r["me"]["nickname"]  # V4.12.2：系统分配的家庭昵称（用户X1Y2Z 格式）
    assert parent_name.startswith("用户")
    # 发起需要订阅：创建者未订阅时是 9020，订阅后子女身份是 9028
    assert call(client, "/api/v1/sos/send", {}, token=owner_token).json()["code"] == 9020
    grant(client, owner_token)
    assert call(client, "/api/v1/sos/send", {}, token=owner_token).json()["code"] == 9028
    r = call(client, "/api/v1/sos/send", {}, token=parent_token).json()["result"]
    sos_id = r["id"]
    pending = call(client, "/api/v1/family/bootstrap", token=owner_token).json()["result"]["pendingSos"]
    assert [(p["id"], p["userName"], p["state"], p["canRespond"]) for p in pending] == [
        (sos_id, parent_name, "pending", True)]
    # 让创建者的权益过期（验单写入一个过去的到期时间）
    call(client, "/api/v1/store/verify", {"transactionId": "t-exp", "simulatesAskToBuyInSandbox": True,
                                          "productId": "guard.week", "expiresAtMs": 1000}, token=owner_token)
    # 查看求助位置不需要订阅；响应需要订阅
    g = call(client, "/api/v1/sos/get", {"sosId": sos_id}, token=owner_token).json()["result"]
    assert (g["hasLocation"], g["canRespond"], g["userName"]) == (False, True, parent_name)
    assert call(client, "/api/v1/sos/respond", {"sosId": sos_id}, token=owner_token).json()["code"] == 9020
    grant(client, owner_token)
    r = call(client, "/api/v1/sos/respond", {"sosId": sos_id}, token=owner_token).json()["result"]
    assert r["state"] == "responded" and r["responderName"].startswith("用户")
    assert call(client, "/api/v1/family/bootstrap", token=owner_token).json()["result"]["pendingSos"] == []
    assert call(client, "/api/v1/sos/respond", {"sosId": sos_id}, token=owner_token).json()["code"] == 9027


async def test_get_is_scoped_to_the_family(db):
    owner, parent, fid = await family_with_parent(db)
    s = await sos.send(db, parent, {}, 20)
    other = await make_user(db, name="路人", now=30)
    await families.create_family(db, other, "child", None, None, 31)  # 另一个家庭
    loner = await make_user(db, name="独行者", now=32)  # 没有任何家庭
    for viewer in (other, loner):  # 越权查看与「求助不存在」必须不可区分（同码同文案）
        with pytest.raises(FamilyError) as ei:
            await sos.get(db, 999, viewer)
        missing = (ei.value.code, ei.value.msg)
        with pytest.raises(FamilyError) as ei:
            await sos.get(db, s["id"], viewer)
        assert (ei.value.code, ei.value.msg) == missing
    r = await sos.get(db, s["id"], owner)  # 同家庭无订阅也能看（订阅门在路由层，服务层不设）
    assert (r["id"], r["userName"], r["isSelf"], r["canRespond"]) == (s["id"], "妈妈", False, True)


async def test_respond_loses_race_when_already_responded(db, monkeypatch):
    """A 已响应后 B 才走到写入：过期的 pending 读不能让 B 翻盘，输赢由按行数的条件 UPDATE 判定。"""
    owner, parent, fid = await family_with_parent(db)
    s = await sos.send(db, parent, {}, 20)
    member_a = await make_user(db, name="成员甲", now=30)
    code = (await families.get_family(db, fid))["invite_code"]
    await families.join_family(db, member_a, code, "child", 31)
    await db.execute("UPDATE sos SET state = 'responded', responder_id = ?, responded_at = ? "
                     "WHERE id = ?", (member_a, 35, s["id"]))
    real_one = db.one

    async def stale_pending_snapshot(sql, params=()):
        row = await real_one(sql, params)
        # 无论读发生在事务外（修复前的读法，拿到 A 响应提交前的旧值）还是事务内
        # （模拟另一 worker 已提交响应、本地快照仍旧），都返回这条过期的 pending：
        # 这样修复前是无条件 UPDATE 翻盘（测试红），修复后只能靠 rowcount 守卫判负（测试绿）
        if sql == "SELECT * FROM sos WHERE id = ?" and row is not None:
            row = dict(row)
            row.update(state="pending", responder_id=None, responded_at=0)
        return row

    monkeypatch.setattr(db, "one", stale_pending_snapshot)
    with pytest.raises(FamilyError) as ei:
        await sos.respond(db, owner, s["id"], 40)
    assert ei.value.code == CODE_SOS_NOT_PENDING
    stored = await db.one("SELECT state, responder_id, responded_at FROM sos WHERE id = ?", (s["id"],))
    assert (stored["state"], stored["responder_id"], stored["responded_at"]) == (
        "responded", member_a, 35)


def test_sos_send_is_rate_limited(family_app):
    client, app = family_app  # 每个用例全新 app：limiter 计数从零开始（同设备键 dev-1）
    owner_token, _ = sign_in(client, app, sub="owner", name={"givenName": "小明"})
    code = call(client, "/api/v1/family/create", {"role": "child", "home": HOME},
                token=owner_token).json()["result"]["family"]["inviteCode"]
    parent_token, _ = sign_in(client, app, sub="parent", name={"givenName": "妈妈"})
    grant(client, parent_token)
    call(client, "/api/v1/family/join", {"code": code, "role": "parent"}, token=parent_token)
    for _ in range(3):  # sos 用途每分钟 3 次：前三次发起成功
        assert call(client, "/api/v1/sos/send", {}, token=parent_token).json()["ok"] is True
    assert call(client, "/api/v1/sos/send", {}, token=parent_token).json()["code"] == 9007
