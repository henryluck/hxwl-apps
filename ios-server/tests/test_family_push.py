"""推送接入：加入、进出围栏、问候/报平安/回复、SOS、久未出门的标题、正文与收件人。"""
from types import SimpleNamespace

from app.family import families, inactivity, location, users
from app.family import notify
from app.family.timeutil import bjt_day_start_ms, now_ms
from tests.family_helpers import ADHEAD, HOME, call, family_with_parent, grant, sign_in


class FakeAPNs:
    """记录 send 调用的 APNs 替身。"""

    def __init__(self):
        self.sent = []

    async def send(self, device_token, env, title, body, data=None, interruption="active"):
        self.sent.append((device_token, title, body, data, interruption))
        return None


def _setup(client, app):
    """三人家庭：创建者小明（子女）、妈妈（父母）、小雨（子女），各自登记一台设备（令牌 tok-<身份>）。

    创建者的设备先登记：加入推送在 join 发生时发给创建者，之后登记就收不到那两条。
    """
    owner_token, owner_id = sign_in(client, app, sub="owner", name={"givenName": "小明"})
    code = call(client, "/api/v1/family/create", {"role": "child", "home": HOME},
                token=owner_token).json()["result"]["family"]["inviteCode"]
    grant(client, owner_token)
    fake = FakeAPNs()
    app.state.apns = fake
    call(client, "/api/v1/device/register", {"pushToken": "tok-owner", "pushEnv": "sandbox"},
         token=owner_token, adhead={**ADHEAD, "deviceId": "dev-owner"})
    others = {}
    for sub, name, role in (("mom", "妈妈", "parent"), ("rain", "小雨", "child")):
        token, uid = sign_in(client, app, sub=sub, name={"givenName": name})
        grant(client, token)
        call(client, "/api/v1/family/join", {"code": code, "role": role}, token=token)
        call(client, "/api/v1/device/register", {"pushToken": f"tok-{sub}", "pushEnv": "sandbox"},
             token=token, adhead={**ADHEAD, "deviceId": f"dev-{sub}"})
        others[sub] = (token, uid)
    return fake, (owner_token, owner_id), others


def test_push_on_join_messages_and_sos(family_app):
    client, app = family_app
    fake, (owner_token, owner_id), others = _setup(client, app)
    mom_token, mom_id = others["mom"]
    joins = [s for s in fake.sent if s[1] == "家庭成员加入"]
    assert [(s[0], s[2], s[3]) for s in joins] == [
        ("tok-owner", "妈妈加入了你创建的家庭", {"type": "family"}),
        ("tok-owner", "小雨加入了你创建的家庭", {"type": "family"})]
    fake.sent.clear()
    # 问候 → 收件人；回复 → 发送人；报平安 → 收件人
    r = call(client, "/api/v1/message/send", {"toUserId": mom_id, "text": "记得吃药"},
             token=owner_token).json()["result"]
    assert fake.sent == [("tok-mom", "收到家人问候", "小明：记得吃药",
                          {"type": "message", "messageId": r["id"]}, "active")]
    call(client, "/api/v1/message/reply", {"messageId": r["id"], "text": "吃过啦"}, token=mom_token)
    assert fake.sent[-1][:3] == ("tok-owner", "家人回复了你", "妈妈：吃过啦")
    call(client, "/api/v1/message/send", {"toUserId": owner_id, "text": "今天挺好的"}, token=mom_token)
    assert fake.sent[-1][:3] == ("tok-owner", "收到报平安", "妈妈：今天挺好的")
    # SOS：其他成员都收到（time-sensitive）；响应后发起人收到
    sos_id = call(client, "/api/v1/sos/send", {}, token=mom_token).json()["result"]["id"]
    sos_pushes = [x for x in fake.sent if x[1] == "收到 SOS 求助"]
    assert sorted(x[0] for x in sos_pushes) == ["tok-owner", "tok-rain"]
    assert sos_pushes[0][2:] == ("妈妈发起了紧急求助，请及时联系", {"type": "sos", "sosId": sos_id},
                                 "time-sensitive")
    call(client, "/api/v1/sos/respond", {"sosId": sos_id}, token=owner_token)
    assert fake.sent[-1][:3] == ("tok-mom", "家人已响应你的求助", "小明已响应你的 SOS 求助")


def test_push_on_place_changes(family_app):
    client, app = family_app
    fake, (owner_token, owner_id), others = _setup(client, app)
    mom_token, _ = others["mom"]
    fake.sent.clear()
    now = bjt_day_start_ms(now_ms())  # 当天 0 点起算：点总落在当天开头，不晚于服务器 +5 分钟
    inside = {"lat": 31.2301, "lng": 121.47, "acc": 5, "ts": now + 10_000}
    call(client, "/api/v1/location/report", {"points": [inside]}, token=mom_token)  # 首点只记状态
    assert fake.sent == []
    call(client, "/api/v1/location/report", {"points": [{**inside, "ts": now + 20_000},
                                                        {**inside, "lat": 31.2330, "ts": now + 30_000}]},
         token=mom_token)
    assert sorted((x[0], x[2]) for x in fake.sent) == [("tok-owner", "妈妈已离开 家"),
                                                       ("tok-rain", "妈妈已离开 家")]
    back = {"lat": 31.2301, "lng": 121.47, "acc": 5, "ts": now + 40_000}
    call(client, "/api/v1/location/report", {"points": [back, {**back, "ts": now + 50_000}]},
         token=mom_token)
    assert sorted((x[0], x[2]) for x in fake.sent[2:]) == [("tok-owner", "妈妈已回到 家"),
                                                           ("tok-rain", "妈妈已回到 家")]


async def test_push_on_inactivity(db):
    owner, parent, fid = await family_with_parent(db)
    day, h = bjt_day_start_ms(1_764_300_000_000), 3_600_000
    t0, now = day + 8 * h, day + 17 * h
    await families.set_inactivity(
        db, owner, {"enabled": True, "hours": 8, "sendMessage": True, "message": "下楼散散步吧"}, t0)
    for uid, dev in ((owner, "d-owner"), (parent, "d-parent")):
        await users.register_device(db, {**ADHEAD, "deviceId": dev}, uid,
                                    {"pushToken": f"tok-{dev}", "pushEnv": "sandbox"}, t0)
    await location.report_points(db, parent, {"points": [
        {"lat": 31.2301, "lng": 121.47, "acc": 5, "ts": t0 + 40 * 60_000 + i * h} for i in range(9)]}, now)
    fake = FakeAPNs()
    await inactivity.check_family(db, fid, now, notify.dispatcher(SimpleNamespace(family_db=db, apns=fake)))
    assert [s[:3] for s in fake.sent] == [("tok-d-owner", "久未出门提醒", "妈妈近 8 小时未记录到外出"),
                                          ("tok-d-parent", "收到家人问候", "小明：下楼散散步吧")]


async def test_push_never_raises(db):
    """推送失败不影响主流程。"""
    class Broken:
        async def send(self, *args, **kwargs):
            raise RuntimeError("boom")

    owner, parent, fid = await family_with_parent(db)
    state = SimpleNamespace(family_db=db, apns=Broken())
    await notify.push(state, fid, title="标题", body="正文")  # 没有设备也不抛
    await users.register_device(db, {**ADHEAD, "deviceId": "d1"}, owner, {"pushToken": "tok", "pushEnv": "sandbox"}, 1)
    await notify.push(state, fid, title="标题", body="正文")  # 发送抛错只记日志
