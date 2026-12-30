"""用户头像：上传 / 更换 / 清除 / 快照下发 / 静态读 / 校验。"""
import base64

import pytest

from app.errors import CODE_BUSINESS_INVALID, CODE_UNAUTHENTICATED, FamilyError
from app.family import families, users
from app.family.avatar import AVATAR_MAX_BYTES, AvatarStore
from tests.family_helpers import call, grant, make_user, sign_in

JPEG = b"\xff\xd8\xff\xe0" + b"\x00" * 64 + b"\xff\xd9"          # 带魔数的伪 JPEG
PNG = b"\x89PNG\r\n\x1a\n" + b"\x00" * 64                          # 带魔数的伪 PNG
GIF = b"GIF89a" + b"\x00" * 32                                     # 不支持的格式


def b64(data: bytes) -> str:
    return base64.b64encode(data).decode()


async def test_public_avatar_url_from_key(db):
    uid = await make_user(db, name="小明")
    assert users.public(await users.get_user(db, uid))["avatarUrl"] == ""   # 无头像 = 空串
    await users.set_avatar_key(db, uid, "7-1700000000000-deadbeef.jpg")
    assert users.public(await users.get_user(db, uid))["avatarUrl"] == \
        "/avatars/7-1700000000000-deadbeef.jpg?v=1700000000000"


async def test_avatar_store_decode_validates_format_and_size(tmp_path):
    store = AvatarStore(str(tmp_path))
    raw, ext = store.decode(b64(JPEG))
    assert (raw, ext) == (JPEG, "jpg")
    assert store.decode("data:image/png;base64," + b64(PNG))[1] == "png"   # 容忍 data URL 前缀
    assert store.decode(b64(JPEG)[:20] + "\n" + b64(JPEG)[20:])[1] == "jpg"   # 容忍换行
    for bad in ("", "not-base64!!", b64(GIF)):
        with pytest.raises(FamilyError) as ei:
            store.decode(bad)
        assert ei.value.code == CODE_BUSINESS_INVALID
    with pytest.raises(FamilyError) as ei:
        store.decode(b64(b"\xff\xd8\xff" + b"\x00" * AVATAR_MAX_BYTES))   # 超体积
    assert ei.value.code == CODE_BUSINESS_INVALID and "过大" in ei.value.msg


async def test_avatar_store_write_is_atomic_and_delete_is_safe(tmp_path):
    store = AvatarStore(str(tmp_path))
    key = store.write(7, 1_700_000_000_000, JPEG, "jpg")
    assert key.startswith("7-1700000000000-") and key.endswith(".jpg")
    assert (store.dir / key).read_bytes() == JPEG
    assert not list(store.dir.glob("*.tmp"))            # 临时文件已 rename 走
    store.delete(key)                                   # 正常删
    assert not (store.dir / key).exists()
    store.delete(key)                                   # 再删不报错
    store.delete("../../etc/passwd")                    # 路径穿越形状的 key 被拒绝
    store.delete("")                                    # 空 key 静默
    assert AvatarStore.version("7-1700000000000-deadbeef.jpg") == "1700000000000"
    assert AvatarStore.version("weird") == "weird"


def test_upload_avatar_end_to_end(family_app):
    client, app = family_app
    token, _ = sign_in(client, app, sub="u-avatar")
    # 上传
    r = call(client, "/api/v1/family/members/me/avatar", {"image": b64(JPEG)}, token).json()
    assert r["ok"], r
    url = r["result"]["avatarUrl"]
    assert url.startswith("/avatars/") and "?v=" in url
    # 静态读：走挂载的 /avatars，无需会话
    resp = client.get(url)
    assert resp.status_code == 200 and resp.content == JPEG
    # bootstrap 下发 me.avatarUrl
    boot = call(client, "/api/v1/family/bootstrap", {}, token).json()
    assert boot["result"]["user"]["avatarUrl"] == url
    # 再传一张（换头像）：旧文件被删、新文件可读、URL 变化
    old_path = url.split("?")[0]
    r2 = call(client, "/api/v1/family/members/me/avatar", {"image": b64(PNG)}, token).json()
    assert r2["ok"] and r2["result"]["avatarUrl"].endswith(".png?v=" + r2["result"]["avatarUrl"].split("?v=")[1])
    assert r2["result"]["avatarUrl"] != url
    assert client.get(r2["result"]["avatarUrl"]).content == PNG
    assert client.get(old_path).status_code == 404
    # 清除：members/me 传 avatar: ""
    r3 = call(client, "/api/v1/family/members/me", {"avatar": ""}, token).json()
    assert r3["ok"] and r3["result"]["avatarUrl"] == ""
    assert client.get(r2["result"]["avatarUrl"].split("?")[0]).status_code == 404


def test_upload_avatar_rejects_bad_input(family_app):
    client, app = family_app
    token, _ = sign_in(client, app, sub="u-avatar-bad")
    for body in ({}, {"image": 123}, {"image": ""}, {"image": b64(GIF)}, {"image": "%%%"}):
        r = call(client, "/api/v1/family/members/me/avatar", body, token).json()
        assert r["code"] == CODE_BUSINESS_INVALID, (body, r)
    # 未登录
    r = call(client, "/api/v1/family/members/me/avatar", {"image": b64(JPEG)}).json()
    assert r["code"] == CODE_UNAUTHENTICATED


def test_snapshot_members_carry_avatar_url(family_app):
    client, app = family_app
    token, _ = sign_in(client, app, sub="u-owner")
    call(client, "/api/v1/family/create", {"role": "child", "name": "幸福一家"}, token)
    r = call(client, "/api/v1/family/members/me/avatar", {"image": b64(JPEG)}, token).json()
    url = r["result"]["avatarUrl"]
    snap = call(client, "/api/v1/family/bootstrap", {}, token).json()["result"]["snapshot"]
    me = [m for m in snap["members"] if m["isSelf"]][0]
    assert me["avatarUrl"] == url and snap["me"]["avatarUrl"] == url


async def test_deleting_user_row_removes_avatar_key(db):
    """users 行删除（如合规人工清理）后 avatar_key 随之消失；孤儿文件由 jobs 清理（此处只验库）。"""
    uid = await make_user(db, name="小明")
    await users.set_avatar_key(db, uid, "5-1700000000000-cafebabe.jpg")
    await db.execute("DELETE FROM users WHERE id = ?", (uid,))
    assert await users.get_user(db, uid) is None


def test_sos_and_feed_carry_avatar_url(family_app):
    """SOS 详情 / 待响应列表 / 首页动态 / 历史动态都带发起人头像 URL。"""
    client, app = family_app
    owner_token, _ = sign_in(client, app, sub="o2", name={"givenName": "小明"})
    code = call(client, "/api/v1/family/create", {"role": "child", "name": "幸福一家"},
                token=owner_token).json()["result"]["family"]["inviteCode"]
    parent_token, pid = sign_in(client, app, sub="p2", name={"givenName": "妈妈"})
    grant(client, parent_token)
    call(client, "/api/v1/family/join", {"code": code, "role": "parent"}, token=parent_token)
    grant(client, owner_token)
    url = call(client, "/api/v1/family/members/me/avatar", {"image": b64(JPEG)},
               token=parent_token).json()["result"]["avatarUrl"]
    assert url

    sos = call(client, "/api/v1/sos/send", {}, token=parent_token).json()["result"]
    assert sos["userAvatarUrl"] == url
    sid = sos["id"]
    got = call(client, "/api/v1/sos/get", {"sosId": sid}, token=owner_token).json()["result"]
    assert got["userAvatarUrl"] == url
    boot = call(client, "/api/v1/family/bootstrap", {}, token=owner_token).json()["result"]
    pend = boot["pendingSos"]
    assert pend and pend[0]["userAvatarUrl"] == url
    call(client, "/api/v1/sos/respond", {"sosId": sid}, token=owner_token)

    home = call(client, "/api/v1/feed/list", {}, token=owner_token).json()["result"]
    items = home["items"] if isinstance(home, dict) and "items" in home else home
    sos_items = [i for i in items if i["kind"] == "sos"]
    assert sos_items and all(i["whoAvatarUrl"] == url for i in sos_items)
    # 自己（无头像）发问候 → whoAvatarUrl 为空串
    call(client, "/api/v1/message/send", {"toUserId": pid, "text": "妈，早上好"}, token=owner_token)
    hist = call(client, "/api/v1/activity/history", {"kinds": ["greet"]}, token=owner_token).json()["result"]
    hist_items = hist["groups"][0]["items"]   # 历史按日期分组
    assert hist_items and hist_items[0]["whoAvatarUrl"] == ""


def test_sos_and_feed_carry_avatar_url(family_app):
    """SOS 详情 / 待响应列表 / 首页动态 / 历史动态都带发起人头像 URL。"""
    client, app = family_app
    owner_token, _ = sign_in(client, app, sub="o2", name={"givenName": "小明"})
    code = call(client, "/api/v1/family/create", {"role": "child", "name": "幸福一家"},
                token=owner_token).json()["result"]["family"]["inviteCode"]
    parent_token, pid = sign_in(client, app, sub="p2", name={"givenName": "妈妈"})
    grant(client, parent_token)
    call(client, "/api/v1/family/join", {"code": code, "role": "parent"}, token=parent_token)
    grant(client, owner_token)
    url = call(client, "/api/v1/family/members/me/avatar", {"image": b64(JPEG)},
               token=parent_token).json()["result"]["avatarUrl"]
    assert url

    sos = call(client, "/api/v1/sos/send", {}, token=parent_token).json()["result"]
    assert sos["userAvatarUrl"] == url
    sid = sos["id"]
    got = call(client, "/api/v1/sos/get", {"sosId": sid}, token=owner_token).json()["result"]
    assert got["userAvatarUrl"] == url
    boot = call(client, "/api/v1/family/bootstrap", {}, token=owner_token).json()["result"]
    pend = boot["pendingSos"]
    assert pend and pend[0]["userAvatarUrl"] == url
    call(client, "/api/v1/sos/respond", {"sosId": sid}, token=owner_token)

    home = call(client, "/api/v1/feed/list", {}, token=owner_token).json()["result"]
    items = home["items"] if isinstance(home, dict) and "items" in home else home
    sos_items = [i for i in items if i["kind"] == "sos"]
    assert sos_items and all(i["whoAvatarUrl"] == url for i in sos_items)
    # 自己（无头像）发问候 → whoAvatarUrl 为空串
    call(client, "/api/v1/message/send", {"toUserId": pid, "text": "妈，早上好"}, token=owner_token)
    hist = call(client, "/api/v1/activity/history", {"kinds": ["greet"]}, token=owner_token).json()["result"]
    hist_items = hist["groups"][0]["items"]   # 历史按日期分组
    assert hist_items and hist_items[0]["whoAvatarUrl"] == ""
