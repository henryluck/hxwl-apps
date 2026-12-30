"""离线契约联调（Task 46-C）：iOS 生产请求体（黄金文件）→ 服务端真实端点校验。

iOS 仓库 `Packages/GuardianCore/Tests/Fixtures/ServerContract/requests/` 下的黄金
文件由 iOS 生产请求载荷类型 + `JSONEncoder` 默认配置编码、按传输层明文信封
`{"data": …, "token": …}` 落盘（服务端解密后看到的形态），`index.json` 记录端点、
场景与预期结果码。服务端对请求体是手工校验而非 Pydantic 模型，故校验方式是：
把黄金 `data` 放进 TestClient 走**真实端点**，断言包络 ok/code 与预期一致。

黄金文件路径：环境变量 `ZAIZHE_APP_ROOT` 指定 iOS 仓库根，缺省取兄弟目录
`../zaizhe-app`；目录不存在时 skip——服务端测试套件不依赖兄弟仓库的存在。

种子数据与黄金取值对齐：登录顺序 owner=用户 1（父母/创建者）、joiner=用户 2
（子女）、second=用户 3（第二位父母）；邀请码固定 520131（monkeypatch 生成器）；
位置上报用例冻结业务时间（与导出脚本同款固定假值，令牌仍按真实时钟签发）。
黄金文件里的 token 字段是占位串，只表达「已登录请求带 token」的契约形态；
真实鉴权用这里 sign_in 签发的会话。
"""
import json
import os
from pathlib import Path

import pytest

import app.family.families as families
import app.family.routers_location as routers_location
import app.family.timeutil as timeutil
from tests.family_helpers import call, grant, sign_in

GOLDEN_CODE = "520131"
FIXED_NOW_MS = 1_800_000_000_000   # 2027-01-15 16:00 北京时间（scripts/export_contract_fixtures.py 同款）
APPLE_TOKEN = "apple-identity-token-fixture"


def _golden_root() -> Path:
    root = os.getenv("ZAIZHE_APP_ROOT") or Path(__file__).resolve().parents[2] / "zaizhe-app"
    return Path(root) / "Packages/GuardianCore/Tests/Fixtures/ServerContract/requests"


_GOLDEN_DIR = _golden_root()
if not (_GOLDEN_DIR / "index.json").is_file():
    pytest.skip("iOS 仓库黄金文件不存在（ZAIZHE_APP_ROOT 未指向 zaizhe-app 或缺生成产物）",
                allow_module_level=True)

_ENTRIES = json.loads((_GOLDEN_DIR / "index.json").read_text(encoding="utf-8"))["entries"]


def _golden(entry):
    body = json.loads((_GOLDEN_DIR / entry["file"]).read_text(encoding="utf-8"))
    return body["data"]


# —— 场景种子：返回发起黄金请求用的会话令牌（公开接口返回 None）——

def _owner_family(client, app, monkeypatch):
    """建家并固定邀请码；返回创建者令牌（用户 1，父母角色，默认「家」地点 id=1）。"""
    async def fixed_code(db):
        return GOLDEN_CODE
    monkeypatch.setattr(families, "generate_invite_code", fixed_code)
    token, _ = sign_in(client, app, sub="golden-owner", name={"familyName": "王", "givenName": "小明"})
    r = call(client, "/api/v1/family/create", {"role": "parent"}, token=token)
    assert r.json()["ok"], r.text
    return token


def _creator_granted(client, app, monkeypatch):
    """建家 + 订阅的创建者（invite/update/inactivity/places/sos 等创建者或父母接口）。"""
    token = _owner_family(client, app, monkeypatch)
    grant(client, token)
    return token


def _granted_joined_child(client, app):
    """已订阅并加入家庭的子女成员（家庭与固定邀请码须已就位）；返回子女令牌。"""
    child, _ = sign_in(client, app, sub="golden-child")
    grant(client, child)
    r = call(client, "/api/v1/family/join", {"code": GOLDEN_CODE, "role": "child"}, token=child)
    assert r.json()["ok"], r.text
    return child


def _family_and_granted_child(client, app, monkeypatch):
    """创建者（用户 1）+ 已订阅的子女成员（用户 2）；返回子女令牌。"""
    _owner_family(client, app, monkeypatch)
    return _granted_joined_child(client, app)


def _family_and_granted_nonmember(client, app, monkeypatch):
    """已订阅但**未加入**的成员（join 黄金请求的目标状态）；返回该成员令牌。"""
    _owner_family(client, app, monkeypatch)
    joiner, _ = sign_in(client, app, sub="golden-joiner")
    grant(client, joiner)
    return joiner


def _family_with_creator(client, app, monkeypatch):
    """创建者（订阅）+ 子女成员；返回**创建者**令牌（members/remove 的调用方）。"""
    _family_and_granted_child(client, app, monkeypatch)
    token, _ = sign_in(client, app, sub="golden-owner")   # 同 apple_sub → 同一用户行
    grant(client, token)
    return token


def _greet_waiting_reply(client, app, monkeypatch):
    """message/reply 黄金 messageId=1：子女先发一条问候，创建者是收件人。"""
    owner = _owner_family(client, app, monkeypatch)
    grant(client, owner)
    child = _granted_joined_child(client, app)
    r = call(client, "/api/v1/message/send", {"toUserId": 1, "text": "爸妈我今天一切都好"}, token=child)
    assert r.json()["ok"], r.text
    return owner   # 收件人回复


def _sos_pending(client, app, monkeypatch):
    """sos/respond、sos/get 黄金 sosId=1：父母（创建者）发起的待响应求助；返回子女令牌。"""
    child = _family_and_granted_child(client, app, monkeypatch)
    owner, _ = sign_in(client, app, sub="golden-owner")
    grant(client, owner)
    r = call(client, "/api/v1/sos/send", {"lat": 31.23, "lng": 121.47, "acc": 15}, token=owner)
    assert r.json()["ok"], r.text
    return child


def _location_ready(client, app, monkeypatch):
    """location/report：父母角色成员（创建者）+ 冻结业务时间（now_ms 换固定假值；
    会话令牌仍按真实时钟签发，不受冻结影响）。"""
    owner = _owner_family(client, app, monkeypatch)

    def frozen() -> int:
        return FIXED_NOW_MS
    monkeypatch.setattr(timeutil, "now_ms", frozen)
    monkeypatch.setattr(routers_location, "now_ms", frozen)
    return owner


def _delete_target_saved(client, app, monkeypatch):
    """places/delete 黄金 id=2：先由创建者保存一个非「家」地点。"""
    token = _creator_granted(client, app, monkeypatch)
    r = call(client, "/api/v1/family/places/save",
             {"name": "公园", "address": "人民公园东门", "lat": 31.24, "lng": 121.48, "radius": 300},
             token=token)
    assert r.json()["ok"], r.text
    return token


def _register_apple_token(client, app, monkeypatch):
    """登录黄金请求的 identityToken 预登记进 FakeApple。"""
    app.state.apple_verifier.tokens[APPLE_TOKEN] = "sub-golden"
    return None


SETUPS = {
    ("/api/v1/family/session", "ok"): _register_apple_token,
    ("/api/v1/family/bootstrap", "empty"): lambda c, a, mp: sign_in(c, a, sub="golden-boot")[0],
    ("/api/v1/family/create", "ok"): lambda c, a, mp: sign_in(c, a, sub="golden-create")[0],
    ("/api/v1/family/create", "with_home"): lambda c, a, mp: sign_in(c, a, sub="golden-create-home")[0],
    ("/api/v1/family/lookup", "ok"): lambda c, a, mp: _owner_family(c, a, mp) and None,
    ("/api/v1/family/join", "ok"): _family_and_granted_nonmember,
    ("/api/v1/family/invite", "empty"): _creator_granted,
    ("/api/v1/family/update", "ok"): _creator_granted,
    ("/api/v1/family/inactivity", "ok"): _creator_granted,
    ("/api/v1/family/members/me", "ok"): lambda c, a, mp: sign_in(c, a, sub="golden-me")[0],
    ("/api/v1/family/members/remove", "ok"): _family_with_creator,   # 黄金 userId=2 = 子女
    ("/api/v1/family/delete", "ok"): _creator_granted,          # 黄金 familyId=1、expectedVersion=1：建家即版本 1
    ("/api/v1/family/leave", "empty"): _family_and_granted_child,
    ("/api/v1/family/log", "page"): _family_and_granted_child,
    ("/api/v1/family/places/save", "new"): _creator_granted,
    ("/api/v1/family/places/save", "edit_home"): _creator_granted,   # 建「家」即有 id=1
    ("/api/v1/family/places/delete", "ok"): _delete_target_saved,
    ("/api/v1/location/report", "ok"): _location_ready,
    ("/api/v1/location/track", "ok"): _family_and_granted_child,     # 黄金 userId=1 = 父母
    ("/api/v1/feed/list", "ok"): _family_and_granted_child,
    ("/api/v1/activity/stats", "ok"): _family_and_granted_child,     # 黄金 userId=1 = 父母
    ("/api/v1/activity/history", "ok"): _family_and_granted_child,
    ("/api/v1/message/send", "ok"): _family_and_granted_child,       # 黄金 toUserId=1 = 创建者
    ("/api/v1/message/reply", "ok"): _greet_waiting_reply,
    ("/api/v1/sos/send", "ok"): _creator_granted,
    ("/api/v1/sos/send", "no_location"): _creator_granted,
    ("/api/v1/sos/respond", "ok"): _sos_pending,
    ("/api/v1/sos/get", "ok"): _sos_pending,
    ("/api/v1/device/register", "ok"): lambda c, a, mp: sign_in(c, a, sub="golden-device")[0],
    ("/api/v1/session/start", "empty"): lambda c, a, mp: None,
    ("/api/v1/device/union", "ok"): lambda c, a, mp: None,
    ("/api/v1/action/report", "ok"): lambda c, a, mp: None,
    ("/api/v1/install/attribute", "ok"): lambda c, a, mp: None,
    ("/api/v1/store/catalog", "ok"): lambda c, a, mp: None,
    ("/api/v1/store/order", "ok"): lambda c, a, mp: None,
    ("/api/v1/store/verify", "ok"): lambda c, a, mp: sign_in(c, a, sub="golden-verifier",
                                                             name={"familyName": "王", "givenName": "小明"})[0],
    ("/api/v1/store/restore", "ok"): lambda c, a, mp: sign_in(c, a, sub="golden-restorer")[0],
    ("/api/v1/store/state", "ok"): lambda c, a, mp: None,
    ("/api/v1/telemetry/event", "ok"): lambda c, a, mp: None,
    ("/api/v1/telemetry/profile", "ok"): lambda c, a, mp: None,
    ("/api/v1/telemetry/event/batch", "ok"): lambda c, a, mp: None,
    ("/api/v1/support/feedback", "ok"): lambda c, a, mp: None,
}


@pytest.mark.parametrize("entry", _ENTRIES, ids=lambda e: f"{e['endpoint']}[{e['scenario']}]")
def test_golden_request_passes_real_endpoint(family_app, monkeypatch, entry):
    """每条黄金请求放进真实端点：包络 ok/code 与 index.json 的预期一致。"""
    client, app = family_app
    setup = SETUPS.get((entry["endpoint"], entry["scenario"]))
    assert setup is not None, f"黄金条目缺种子场景：{entry['endpoint']} [{entry['scenario']}]"
    token = setup(client, app, monkeypatch)
    r = call(client, entry["endpoint"], _golden(entry), token=token)
    body = r.json()
    assert body["ok"] is entry["expect"]["ok"], f"{entry['file']}: {body}"
    assert body["code"] == entry["expect"]["code"], f"{entry['file']}: {body}"


def _golden_entry(endpoint):
    return next(e for e in _ENTRIES if e["endpoint"] == endpoint)


def _expected_entitlement_state(expires_at_ms: int) -> str:
    """黄金 expiresAtMs 是固定假值（2027-02-14），而 bootstrap 的权益状态用真实时钟
    判定——断言按「到期时间 vs 当前时间」推导，消除到期后必红的时间炸弹
    （Task 46 审查 Minor①；到期前 active、到期后 expired，服务端逻辑两条路径都算验证到）。"""
    import time
    return "active" if expires_at_ms > time.time() * 1000 else "expired"


def test_golden_verify_records_entitlement(family_app, monkeypatch):
    """验单黄金请求（带会话令牌）→ 服务端权益记录写入；bootstrap 按到期时间下发状态。"""
    client, app = family_app
    entry = _golden_entry("/api/v1/store/verify")
    golden = _golden(entry)
    token = SETUPS[(entry["endpoint"], entry["scenario"])](client, app, monkeypatch)
    body = call(client, entry["endpoint"], golden, token=token).json()
    assert body["ok"] is True, body
    boot = call(client, "/api/v1/family/bootstrap", {}, token=token).json()
    assert boot["result"]["entitlement"]["state"] == _expected_entitlement_state(golden["expiresAtMs"])
    assert boot["result"]["entitlement"]["expiresAt"] == golden["expiresAtMs"]
    assert boot["result"]["entitlement"]["productId"] == "guard.week"


def test_golden_restore_records_entitlement(family_app, monkeypatch):
    """恢复购买黄金请求（带会话令牌）→ 权益记录写入；bootstrap 按到期时间下发状态。"""
    client, app = family_app
    entry = _golden_entry("/api/v1/store/restore")
    golden = _golden(entry)
    token = SETUPS[(entry["endpoint"], entry["scenario"])](client, app, monkeypatch)
    body = call(client, entry["endpoint"], golden, token=token).json()
    assert body["ok"] is True, body
    boot = call(client, "/api/v1/family/bootstrap", {}, token=token).json()
    assert boot["result"]["entitlement"]["state"] == _expected_entitlement_state(golden["expiresAtMs"])
    assert boot["result"]["entitlement"]["expiresAt"] == golden["expiresAtMs"]
    assert boot["result"]["entitlement"]["productId"] == "guard.year"


def test_golden_session_uses_prejoined_name(family_app, monkeypatch):
    """登录黄金请求：name 为客户端已拼接字符串 → 服务端采用（Task 46 修复的契约口径）。"""
    client, app = family_app
    app.state.apple_verifier.tokens[APPLE_TOKEN] = "sub-golden"
    entry = _golden_entry("/api/v1/family/session")
    body = call(client, entry["endpoint"], _golden(entry)).json()
    assert body["ok"] is True, body
    assert body["result"]["user"]["displayName"] == "王小明"


def test_golden_location_report_accepts_today_points(family_app, monkeypatch):
    """位置上报黄金请求（冻结业务时间后落在「今天」）→ accepted=2。"""
    client, app = family_app
    entry = _golden_entry("/api/v1/location/report")
    token = SETUPS[(entry["endpoint"], entry["scenario"])](client, app, monkeypatch)
    body = call(client, entry["endpoint"], _golden(entry), token=token).json()
    assert body["ok"] is True, body
    assert body["result"]["accepted"] == 2


def test_golden_sos_no_location_keeps_null_keys(family_app, monkeypatch):
    """无位置 SOS 黄金请求（全 Optional 键缺省）→ ok，且响应 lat/lng/acc 为 null 键（R-iOS-11）。"""
    client, app = family_app
    entry = next(e for e in _ENTRIES if e["endpoint"] == "/api/v1/sos/send"
                 and e["scenario"] == "no_location")
    token = SETUPS[(entry["endpoint"], entry["scenario"])](client, app, monkeypatch)
    body = call(client, entry["endpoint"], _golden(entry), token=token).json()
    assert body["ok"] is True, body
    sos = body["result"]
    assert sos["hasLocation"] is False
    assert sos["lat"] is None and sos["lng"] is None and sos["acc"] is None
    assert sos["locationAt"] == 0
