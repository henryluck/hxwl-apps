"""家庭业务测试工具：构造加密请求、登录拿令牌、直接建用户。"""
import uuid

from app.crypto import encrypt_to_b64
from app.family import families
from app.family.timeutil import now_ms

ADHEAD = {"deviceId": "dev-1", "prdId": "1", "model": "iPhone15,2", "sysVersion": "17.0",
          "appVersion": "1.0.0"}


def call(client, path, data=None, token=None, adhead=None):
    """发加密 POST，返回响应（测试环境关闭响应加密，响应为明文包络）。"""
    payload = {"data": {} if data is None else data}
    if token:
        payload["token"] = token
    return client.post(path, content=encrypt_to_b64(payload),
                       headers={"Authorization": encrypt_to_b64(adhead or ADHEAD),
                                "Content-Type": "application/json"})


def sign_in(client, app, sub="user-a", name=None, adhead=None):
    """登记一个 Apple sub 并登录，返回 (token, user_id)。adhead 可指定设备（默认 ADHEAD）。"""
    app.state.apple_verifier.tokens[f"tok-{sub}"] = sub
    data = {"identityToken": f"tok-{sub}"}
    if name:
        data["name"] = name
    r = call(client, "/api/v1/family/session", data, adhead=adhead)
    assert r.status_code == 200 and r.json()["ok"], r.text
    result = r.json()["result"]
    return result["token"], result["user"]["id"]


def anon_sign_in(client, adhead=None):
    """匿名会话登录，返回 (token, user_id)。"""
    r = call(client, "/api/v1/family/session/anonymous", {}, adhead=adhead)
    assert r.status_code == 200 and r.json()["ok"], r.text
    result = r.json()["result"]
    return result["token"], result["user"]["id"]


def device(n: int) -> dict:
    """第 n 台设备的 adhead（deviceId 不同，其余同 ADHEAD）。"""
    return {**ADHEAD, "deviceId": f"dev-{n}"}


async def make_user(db, name="小明", sub=None, now=1_000_000):
    """服务层单测直接建用户，返回 user_id。"""
    return await db.execute(
        "INSERT INTO users (apple_sub, display_name, created_at) VALUES (?, ?, ?)",
        (sub or f"sub-{uuid.uuid4().hex}", name, now))


DAY = 86_400_000
HOME = {"lat": 31.23, "lng": 121.47}


def grant(client, token):
    """通过验单接口写入权益记录（模拟已订阅 30 天）。"""
    r = call(client, "/api/v1/store/verify",
             {"transactionId": f"tx-{token[-10:]}", "simulatesAskToBuyInSandbox": True,
              "productId": "guard.week", "expiresAtMs": now_ms() + 30 * DAY}, token=token)
    assert r.json()["ok"] is True, r.text


async def set_nickname(db, family_id: int, user_id: int, nickname: str):
    """服务层单测直接改家庭昵称（绕过接口校验；HTTP 用例请走 /family/members/me/nickname）。"""
    from app.family import profile_rules
    await db.execute(
        "UPDATE members SET nickname = ?, nickname_key = ?, nickname_source = 'manual' "
        "WHERE family_id = ? AND user_id = ?",
        (nickname, profile_rules.name_key(nickname), family_id, user_id))


async def rename_nickname(client, token, nickname: str, expected_revision=None) -> dict:
    """HTTP：本人改家庭昵称，返回快照。"""
    data = {"nickname": nickname}
    if expected_revision is not None:
        data["expectedRevision"] = expected_revision
    r = call(client, "/api/v1/family/members/me/nickname", data, token=token)
    assert r.status_code == 200 and r.json()["ok"], r.text
    return r.json()["result"]


async def family_with_parent(db, now=1_000_000):
    """创建者（子女，昵称小明）+ 一位父母成员（昵称妈妈，「家」在 HOME，半径 200 米）。
    返回 (owner, parent, family_id)。"""
    owner = await make_user(db, name="小明", now=now)
    snap = await families.create_family(db, owner, "child", None, HOME, now, group="son")
    parent = await make_user(db, name="妈妈", now=now + 1)
    await families.join_family(db, parent, snap["family"]["inviteCode"], "parent", now + 2, group="mother")
    await set_nickname(db, snap["family"]["id"], owner, "小明")
    await set_nickname(db, snap["family"]["id"], parent, "妈妈")
    return owner, parent, snap["family"]["id"]
