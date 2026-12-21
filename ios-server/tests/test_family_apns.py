"""APNs 直连：提供者令牌、请求形态、沙盒/生产地址、失效令牌清理、按家庭成员群发。"""
import json
import logging

import httpx
import jwt
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec

from app.family import apns, users
from tests.family_helpers import ADHEAD, family_with_parent

_KEY = ec.generate_private_key(ec.SECP256R1())  # 测试专用密钥，每次运行生成
PEM = _KEY.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                         serialization.NoEncryption()).decode()
PUBLIC = _KEY.public_key()


def _client(handler):
    http = httpx.AsyncClient(transport=httpx.MockTransport(handler))
    return apns.APNsClient(http, "KEY123", "TEAM456", PEM, "com.hxwl.zaizem", now=lambda: 1_000_000.0)


def test_provider_token_is_es256_jwt_and_cached():
    client = _client(lambda req: httpx.Response(200))
    token = client.provider_token()
    assert jwt.get_unverified_header(token) == {"alg": "ES256", "typ": "JWT", "kid": "KEY123"}
    claims = jwt.decode(token, PUBLIC, algorithms=["ES256"], issuer="TEAM456")
    assert claims["iat"] == 1_000_000
    assert client.provider_token() == token


async def test_send_uses_env_host_and_interruption_level():
    seen = []

    def handler(request):
        seen.append(request)
        return httpx.Response(200)

    client = _client(handler)
    assert await client.send("tok-1", "sandbox", "收到 SOS 求助", "妈妈发起了紧急求助，请及时联系",
                             {"sosId": 7}, interruption="time-sensitive") is None
    req = seen[0]
    assert str(req.url) == "https://api.sandbox.push.apple.com/3/device/tok-1"
    assert req.headers["apns-topic"] == "com.hxwl.zaizem"
    assert req.headers["apns-push-type"] == "alert" and req.headers["apns-priority"] == "10"
    assert req.headers["apns-expiration"] == str(1_000_000 + apns.EXPIRY_SEC)
    assert req.headers["authorization"].startswith("bearer ")
    assert json.loads(req.content) == {"aps": {
        "alert": {"title": "收到 SOS 求助", "body": "妈妈发起了紧急求助，请及时联系"},
        "sound": "default", "interruption-level": "time-sensitive"}, "sosId": 7}
    await client.send("tok-1", "production", "标题", "正文")
    assert str(seen[1].url) == "https://api.push.apple.com/3/device/tok-1"
    assert json.loads(seen[1].content)["aps"]["interruption-level"] == "active"


async def test_send_reports_failure_reason():
    client = _client(lambda req: httpx.Response(410, json={"reason": "Unregistered"}))
    assert await client.send("tok-old", "production", "标题", "正文") == "Unregistered"
    client = _client(lambda req: httpx.Response(500, text="oops"))
    assert await client.send("tok-1", "production", "标题", "正文") == "HTTP 500"


async def test_notify_members_filters_roles_and_clears_dead_tokens(db):
    owner, parent, fid = await family_with_parent(db)
    now = 1_000_000
    await users.register_device(db, {**ADHEAD, "deviceId": "d-owner"}, owner,
                                {"pushToken": "tok-owner", "pushEnv": "production"}, now)
    await users.register_device(db, {**ADHEAD, "deviceId": "d-parent"}, parent,
                                {"pushToken": "tok-parent", "pushEnv": "sandbox"}, now)
    seen = []

    def handler(request):
        seen.append(str(request.url))
        if "tok-parent" in seen[-1]:
            return httpx.Response(410, json={"reason": "Unregistered"})
        return httpx.Response(200)

    # 只发给子女身份成员：父母收不到
    assert await apns.notify_members(db, _client(handler), fid, "收到家人问候", "小明：记得吃饭",
                                     roles=("child",)) == 1
    assert len(seen) == 1 and "tok-owner" in seen[0]
    # 发给全体：父母的令牌被 APNs 拒收 → 清掉；之后再发就只剩创建者一台设备
    assert await apns.notify_members(db, _client(handler), fid, "标题", "正文") == 1
    token = await db.one("SELECT push_token FROM devices WHERE device_id = 'd-parent'")
    assert token["push_token"] == ""
    assert await apns.notify_members(db, _client(handler), fid, "标题", "正文", exclude=(owner,)) == 0
    # 三次群发累计 1 + 2 + 0 = 3 个请求
    assert len(seen) == 3
    assert await apns.notify_members(db, None, fid, "标题", "正文") == 0  # 未配置 APNs：空操作


async def test_push_never_logs_device_token(db):
    """推送全程不得把设备令牌写进日志：httpx 请求行含完整 URL（路径里有令牌），
    由应用导入时的 logging 配置静音；本服务自己的 INFO 日志不受影响。"""
    import app.main  # 触发应用导入时的 logging 配置（与生产完全一致）

    owner, _parent, fid = await family_with_parent(db)
    await users.register_device(db, {**ADHEAD, "deviceId": "d-log"}, owner,
                                {"pushToken": "tok-log-secret", "pushEnv": "production"}, 1_000_000)
    records = []

    class _Capture(logging.Handler):
        def emit(self, record):
            records.append(self.format(record))

    root = logging.getLogger()
    capture = _Capture()
    capture.setLevel(logging.INFO)
    old_level = root.level
    root.setLevel(logging.INFO)
    root.addHandler(capture)
    try:
        logging.getLogger("edge").info("edge-info-marker")  # 本服务 INFO 日志仍应可见
        assert await apns.notify_members(db, _client(lambda req: httpx.Response(200)), fid,
                                         "标题", "正文") == 1
    finally:
        root.removeHandler(capture)
        root.setLevel(old_level)

    assert any("edge-info-marker" in m for m in records)  # 捕获在工作、静音只针对第三方请求行
    assert not any("tok-log-secret" in m for m in records)


def test_provider_token_refreshes_after_ttl():
    clock = {"t": 1_000_000.0}
    http = httpx.AsyncClient(transport=httpx.MockTransport(lambda req: httpx.Response(200)))
    client = apns.APNsClient(http, "KEY123", "TEAM456", PEM, "com.hxwl.zaizem",
                             now=lambda: clock["t"])
    first = client.provider_token()
    assert jwt.get_unverified_header(first) == {"alg": "ES256", "typ": "JWT", "kid": "KEY123"}
    clock["t"] += 10  # TTL 内：缓存复用同一令牌
    assert client.provider_token() == first
    clock["t"] += apns.TOKEN_TTL_SEC  # 越过缓存时长：重新签发，iat 前进
    second = client.provider_token()
    assert second != first
    assert jwt.get_unverified_header(second) == {"alg": "ES256", "typ": "JWT", "kid": "KEY123"}
    claims = jwt.decode(second, PUBLIC, algorithms=["ES256"], issuer="TEAM456")
    assert claims["iat"] == 1_000_000 + 10 + apns.TOKEN_TTL_SEC
