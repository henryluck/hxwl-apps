"""设备登记：推送令牌、环境校验、令牌只属于一台设备。"""
import pytest

from app.errors import CODE_BUSINESS_INVALID, FamilyError
from app.family import users
from tests.family_helpers import ADHEAD, call, make_user, sign_in


async def _device(db, device_id):
    return await db.one("SELECT * FROM devices WHERE device_id = ?", (device_id,))


async def test_register_device_upserts_and_moves_token(db):
    now = 1_000_000
    uid = await make_user(db, now=now)
    payload = {"pushToken": "tok-a", "pushEnv": "sandbox", "model": "iPhone15,2",
               "systemVersion": "17.0", "appVersion": "1.0.0"}
    await users.register_device(db, {**ADHEAD, "deviceId": "dev-1"}, uid, payload, now)
    row = await _device(db, "dev-1")
    assert (row["user_id"], row["push_token"], row["push_env"], row["last_seen_at"]) == (
        uid, "tok-a", "sandbox", now)
    await users.register_device(db, {**ADHEAD, "deviceId": "dev-2"}, uid, payload, now + 1)
    assert (await _device(db, "dev-1"))["push_token"] == ""  # 令牌被新设备接管
    assert (await _device(db, "dev-2"))["push_token"] == "tok-a"
    await users.register_device(db, {**ADHEAD, "deviceId": "dev-2"}, uid, {"pushToken": ""}, now + 2)
    row = await _device(db, "dev-2")  # 空令牌即清除；设备信息缺省取 adhead
    assert (row["push_token"], row["push_env"], row["last_seen_at"]) == ("", "", now + 2)
    assert (row["model"], row["system_version"], row["app_version"]) == ("iPhone15,2", "17.0", "1.0.0")


async def test_register_device_validates(db):
    now = 1_000_000
    uid = await make_user(db, now=now)
    for adhead, payload in (({"deviceId": " "}, {}), (ADHEAD, {"pushToken": "tok", "pushEnv": "dev"}),
                            (ADHEAD, {"pushToken": "t" * 257})):
        with pytest.raises(FamilyError) as ei:
            await users.register_device(db, adhead, uid, payload, now)
        assert ei.value.code == CODE_BUSINESS_INVALID
    assert await _device(db, "dev-1") is None  # 校验失败不留半截记录


def test_register_over_http(family_app):
    client, app = family_app
    assert call(client, "/api/v1/device/register", {"pushToken": "tok"}).json()["code"] == 9021
    token, _ = sign_in(client, app)
    r = call(client, "/api/v1/device/register",
             {"pushToken": "tok-1", "pushEnv": "production", "model": "iPhone15,2",
              "systemVersion": "17.0", "appVersion": "1.0.0"}, token=token)
    assert r.json() == {"ok": True, "code": 0, "message": "", "result": None}


async def test_register_device_bounds_adhead_defaults(db):
    """adhead 兜底的设备信息去空格并截断到 50 字；显式 payload 值优先。"""
    now = 1_000_000
    uid = await make_user(db, now=now)
    long = "m" * 60
    adhead = {**ADHEAD, "model": f"  {long}  ", "sysVersion": f"  {long}  ",
              "appVersion": f"  {long}  "}
    await users.register_device(db, adhead, uid, {"pushToken": "tok-a"}, now)
    expected = long[:50]
    row = await _device(db, "dev-1")
    assert (row["model"], row["system_version"], row["app_version"]) == (expected, expected, expected)
    await users.register_device(db, adhead, uid, {"pushToken": "tok-a", "model": "iPad13,4"}, now + 1)
    row = await _device(db, "dev-1")
    assert (row["model"], row["system_version"], row["app_version"]) == ("iPad13,4", expected, expected)


async def test_register_device_rejects_long_payload_fields(db):
    """payload 显式给出的 model/systemVersion/appVersion 超过 50 字 → 9028，且不留记录。"""
    now = 1_000_000
    uid = await make_user(db, now=now)
    for key in ("model", "systemVersion", "appVersion"):
        with pytest.raises(FamilyError) as ei:
            await users.register_device(db, ADHEAD, uid, {"pushToken": "tok-a", key: "x" * 51}, now)
        assert ei.value.code == CODE_BUSINESS_INVALID
    assert await _device(db, "dev-1") is None


async def test_device_id_length_bound(db):
    """设备号最长 128 字：128 字正常登记；129 字 register 报 9028，bind 静默跳过。"""
    now = 1_000_000
    uid = await make_user(db, now=now)
    ok_id = "d" * 128
    await users.bind_device(db, {**ADHEAD, "deviceId": ok_id}, uid, now)
    assert await _device(db, ok_id) is not None
    await users.register_device(db, {**ADHEAD, "deviceId": ok_id}, uid, {"pushToken": "tok-a"}, now)
    assert await _device(db, ok_id) is not None
    long_id = "d" * 129
    with pytest.raises(FamilyError) as ei:
        await users.register_device(db, {**ADHEAD, "deviceId": long_id}, uid,
                                    {"pushToken": "tok-b"}, now)
    assert ei.value.code == CODE_BUSINESS_INVALID
    assert await _device(db, long_id) is None
    await users.bind_device(db, {**ADHEAD, "deviceId": long_id}, uid, now)  # 不抛错、不写行
    assert await _device(db, long_id) is None
