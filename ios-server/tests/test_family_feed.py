"""动态与统计：首页置顶待响应 SOS、第一人称文案、历史分日分组与筛选、近 7 天统计。"""
import json

import pytest

from app.errors import CODE_BUSINESS_INVALID, FamilyError
from app.family import families, feed, inactivity, location, messages, sos
from app.family.timeutil import bjt_day_key, bjt_day_start_ms, now_ms
from tests.family_helpers import HOME, call, family_with_parent, grant, make_user, set_nickname, sign_in

DAY_START = bjt_day_start_ms(1_764_300_000_000)
NOW = DAY_START + 12 * 3_600_000
T0 = DAY_START + 8 * 3_600_000


async def _seed(db):
    """昨天的报平安；今天的离家、问候与回复、久未出门、待响应 SOS。"""
    owner, parent, fid = await family_with_parent(db)
    await messages.send(db, parent, {"toUserId": owner, "text": "天凉注意添衣"}, DAY_START - 3_600_000)
    await location.report_points(db, parent, {"points": [{"lat": 31.2301, "lng": 121.47, "acc": 5, "ts": T0}]}, NOW)
    await location.report_points(db, parent, {"points": [{"lat": 31.2330, "lng": 121.47, "acc": 5, "ts": T0 + 60_000}]}, NOW)
    g = await messages.send(db, owner, {"toUserId": parent, "text": "记得吃药"}, T0 + 120_000)
    await messages.reply(db, parent, {"messageId": g["id"], "text": "吃过啦"}, T0 + 180_000)
    await db.execute("INSERT INTO events (family_id, actor_id, subject_id, type, payload, created_at) "
                     "VALUES (?, 0, ?, 'inactivity', ?, ?)", (fid, parent, json.dumps({"hours": 12}), T0 + 240_000))
    s = await sos.send(db, parent, {}, T0 + 300_000)
    return owner, parent, fid, s["id"]


async def test_home_pins_pending_sos_and_shows_today_only(db):
    owner, parent, fid, sid = await _seed(db)
    r = await feed.home(db, owner, NOW)
    assert r["pendingSos"] == [sid] and r["serverTime"] == NOW
    assert [(i["kind"], i["text"], i["state"]) for i in r["items"]] == [
        ("sos", "妈妈发起了 SOS 求助", "待响应"),
        ("inactivity", "妈妈近 12 小时未记录到外出", "久未出门提醒"),
        ("greet", "向妈妈发了问候：记得吃药", "妈妈回复：吃过啦")]
    assert (r["items"][1]["isSelf"], r["items"][2]["isSelf"], r["items"][2]["canReply"]) == (False, True, False)
    assert [i["kind"] for i in (await feed.home(db, owner, NOW, 50))["items"]] == ["sos", "inactivity", "greet", "place"]


async def test_compose_uses_first_person_and_recipient_wording(db):
    owner, parent, fid, sid = await _seed(db)
    items = {i["id"]: i for i in (await feed.home(db, parent, NOW, 50))["items"]}
    assert items[f"sos-{sid}"]["text"] == "发起了 SOS 求助"
    greet = next(i for i in items.values() if i["kind"] == "greet")
    assert (greet["text"], greet["state"], greet["canReply"]) == ("收到小明的问候：记得吃药", "你回复：吃过啦", False)
    place = next(i for i in items.values() if i["kind"] == "place")
    assert (place["text"], place["place"]) == ("已离开 家", {"placeId": 1, "placeName": "家", "action": "out", "isHome": True})
    assert next(i for i in items.values() if i["kind"] == "inactivity")["text"] == "近 12 小时未记录到外出"
    # 查看者是发起人自己：不能响应自己的求助
    assert items[f"sos-{sid}"]["canRespond"] is False
    # 没发起的家人看同一条待响应求助：可以响应
    owner_items = {i["id"]: i for i in (await feed.home(db, owner, NOW, 50))["items"]}
    assert owner_items[f"sos-{sid}"]["canRespond"] is True


async def test_home_orders_today_by_event_time_not_updated(db):
    """12.29 表 row=46：当天部分按事件发生时间 at 倒序——SOS 被响应后 updated 跳到最前，
    不能把它排到真正更新的报平安前面（守护页「排序不对」根因）。"""
    owner, parent, fid, sid = await _seed(db)
    await sos.respond(db, owner, sid, NOW)   # 响应后该 SOS updated = NOW（最晚）
    await messages.send(db, parent, {"toUserId": owner, "text": "今天挺好的"}, T0 + 400_000)   # 父母 → peace
    kinds = [(i["kind"], i["at"]) for i in (await feed.home(db, owner, NOW, 50))["items"]]
    # at 倒序：peace(T0+400s) > sos(T0+300s) > inactivity(T0+240s) > greet(T0+120s) > place(T0+60s)
    # ——已响应的 SOS 虽 updated 最晚（NOW），仍按发起时间排在中间，不被顶到最前
    assert [k for k, _ in kinds] == ["peace", "sos", "inactivity", "greet", "place"]
    assert [a for _, a in kinds] == sorted([a for _, a in kinds], reverse=True)


async def test_home_only_loads_todays_items(db, monkeypatch):
    """首页动态：非 SOS 部分只加载北京时间当天（不再回看 90 天）。

    测试反馈（12.28 表 row=55 第 1 条）：待响应 SOS 同样限定当天——守护页「今日动态」
    不呈现非今日的动态，昨天的待响应求助不再置顶混入。
    """
    owner, parent, fid, sid = await _seed(db)
    old = await sos.send(db, parent, {}, DAY_START - 3_600_000)  # 昨天发起、至今待响应
    calls = []
    real_items = feed._items

    async def spy(db_, user_id, m, since, kinds, subject_id):
        calls.append(since)
        return await real_items(db_, user_id, m, since, kinds, subject_id)

    monkeypatch.setattr(feed, "_items", spy)
    r = await feed.home(db, owner, NOW)
    assert calls == [bjt_day_start_ms(NOW)]
    assert r["pendingSos"] == [sid]  # 昨天那条待响应 SOS 不再进今日列表与横幅
    assert [i["kind"] for i in r["items"][:2]] == ["sos", "inactivity"]
    assert r["items"][0]["refId"] == sid
    # 历史动态页仍能看到昨天的待响应求助（history 口径不变）
    h = await feed.history(db, owner, {}, NOW)
    assert f"sos-{old['id']}" in [i["id"] for g in h["groups"] for i in g["items"]]


async def test_compose_covers_every_viewer_and_state_branch(db):
    """逐个定格客户端要硬编码的文案分支：问候三方/收件人未回复、报平安非本人、SOS 已响应（含自己响应）、
    久未出门条目带/不带关怀消息。"""
    owner, parent, fid = await family_with_parent(db)
    code = (await db.one("SELECT invite_code FROM families WHERE id = ?", (fid,)))["invite_code"]
    rain = await make_user(db, name="小雨", now=1_000_002)
    await families.join_family(db, rain, code, "child", 1_000_003)
    await set_nickname(db, fid, rain, "小雨")
    g3 = await messages.send(db, owner, {"toUserId": rain, "text": "记得吃药"}, T0 + 10_000)
    g1 = await messages.send(db, owner, {"toUserId": parent, "text": "多喝水"}, T0 + 20_000)
    p1 = await messages.send(db, parent, {"toUserId": owner, "text": "今天挺好的"}, T0 + 30_000)
    sid = (await sos.send(db, parent, {}, T0 + 40_000))["id"]
    await sos.respond(db, owner, sid, T0 + 50_000)
    items = {i["id"]: i for i in (await feed.home(db, parent, NOW, 50))["items"]}
    assert (items[f"msg-{g3['id']}"]["text"], items[f"msg-{g3['id']}"]["state"],
            items[f"msg-{g3['id']}"]["canReply"]) == ("小明向小雨发了问候：记得吃药", "等待回复", False)
    assert (items[f"msg-{g1['id']}"]["text"], items[f"msg-{g1['id']}"]["canReply"]) == (
        "收到小明的问候：多喝水", True)  # 收件人还没回复：可以回复
    rain_items = {i["id"]: i for i in (await feed.home(db, rain, NOW, 50))["items"]}
    assert (rain_items[f"msg-{p1['id']}"]["text"], rain_items[f"msg-{p1['id']}"]["state"]) == (
        "妈妈发来报平安：今天挺好的", "等待回复")  # V4.12.2：收件人「待你回复」/ 其余人「等待回复」
    assert (rain_items[f"sos-{sid}"]["state"], rain_items[f"sos-{sid}"]["canRespond"]) == ("小明已响应", False)
    own_items = {i["id"]: i for i in (await feed.home(db, owner, NOW, 50))["items"]}
    assert own_items[f"sos-{sid}"]["state"] == "已响应"  # 响应人是查看者本人：省略称呼
    # 久未出门：带关怀消息（真实触发流程产生）与不带（直接插事件）两种形态
    late = T0 + 9 * 3_600_000
    await families.set_inactivity(db, owner, {"enabled": True, "hours": 8, "sendMessage": True,
                                              "message": "下楼散散步吧"}, T0)
    await location.report_points(db, parent, {"points": [
        {"lat": 31.2301, "lng": 121.47, "acc": 5, "ts": T0 + 40 * 60_000 + i * 3_600_000} for i in range(9)]}, late)
    assert await inactivity.check_family(db, fid, late) == [parent]
    await db.execute("INSERT INTO events (family_id, actor_id, subject_id, type, payload, created_at) "
                     "VALUES (?, 0, ?, 'inactivity', ?, ?)",
                     (fid, parent, json.dumps({"hours": 12}), T0 + 60_000))
    late_items = {i["id"]: i for i in (await feed.home(db, rain, late, 50))["items"]}
    with_care = next(i for i in late_items.values()
                     if i["kind"] == "inactivity" and i["updatedAt"] == late)
    care = await db.one("SELECT id FROM messages WHERE origin = 'auto_care'")
    assert (with_care["careMessageId"], with_care["careBody"], with_care["state"]) == (
        care["id"], "下楼散散步吧", "家庭关怀已自动发送 · 等待回复")
    without = next(i for i in late_items.values()
                   if i["kind"] == "inactivity" and i["updatedAt"] == T0 + 60_000)
    assert (without["text"], without["state"]) == ("妈妈近 12 小时未记录到外出", "久未出门提醒")
    assert "careMessageId" not in without and "careBody" not in without


async def test_peace_item_can_reply_recipient_only(db):
    """报平安条目下发 canReply：收件人未回复时 True；发送者与第三人 False；回复后所有人都 False。"""
    owner, parent, fid = await family_with_parent(db)
    code = (await db.one("SELECT invite_code FROM families WHERE id = ?", (fid,)))["invite_code"]
    third = await make_user(db, name="小雨", now=1_000_002)
    await families.join_family(db, third, code, "child", 1_000_003)
    await set_nickname(db, fid, third, "小雨")
    p = await messages.send(db, parent, {"toUserId": owner, "text": "今天挺好的"}, T0 + 10_000)

    async def peace_item(viewer):
        items = {i["id"]: i for i in (await feed.home(db, viewer, NOW, 50))["items"]}
        return items[f"msg-{p['id']}"]

    assert (await peace_item(owner))["canReply"] is True  # 收件人还没回复
    assert (await peace_item(parent))["canReply"] is False
    assert (await peace_item(third))["canReply"] is False
    await messages.reply(db, owner, {"messageId": p["id"], "text": "收到啦"}, T0 + 60_000)
    # 回复文案按查看者视角（V4.12.2）：收件人「你回复：」/ 发件人「{收件人}回复：」
    # / 第三方「{收件人}回复了{发件人}：」——回复人是收件人，不再错写成发件人回复
    expected = {owner: "你回复：收到啦", parent: "小明回复：收到啦", third: "小明回复了妈妈：收到啦"}
    for viewer in (owner, parent, third):
        item = await peace_item(viewer)
        assert (item["canReply"], item["replied"], item["state"]) == (False, True, expected[viewer])
    assert (await peace_item(parent))["state"] == "小明回复：收到啦"


async def test_history_labels_and_empty_greet_stats(db):
    """早于昨天的历史分组用「M月D日」标签；目标没收到过问候时 stats 的 greetReplied 为 null。"""
    owner, parent, fid = await family_with_parent(db)
    old_at = DAY_START - 3 * 86_400_000 + 9 * 3_600_000  # 三天前 09:00
    await db.execute("INSERT INTO events (family_id, actor_id, subject_id, type, payload, created_at) "
                     "VALUES (?, ?, ?, 'place', ?, ?)",
                     (fid, parent, parent,
                      json.dumps({"placeId": 1, "placeName": "家", "action": "out", "isHome": True}), old_at))
    r = await feed.history(db, owner, {}, NOW)
    assert [(g["date"], g["label"], [i["kind"] for i in g["items"]]) for g in r["groups"]] == [
        ("2025-11-25", "11月25日", ["place"])]
    owner2, parent2, fid2 = await family_with_parent(db)
    r2 = await feed.stats(db, owner2, parent2, NOW)
    assert r2["metrics"] == {"peaceDays": 0, "outingDays": 0, "greetSent": 0, "greetReplied": None}


async def test_history_groups_filters_and_cursor(db):
    owner, parent, fid, sid = await _seed(db)
    r = await feed.history(db, owner, {}, NOW)
    # 无筛选：昨天的报平安 + 今天的全部动态 → 今天、昨天两组
    assert [(g["label"], g["date"], [i["kind"] for i in g["items"]]) for g in r["groups"]] == [
        ("今天", bjt_day_key(NOW), ["sos", "inactivity", "greet", "place"]),
        ("昨天", bjt_day_key(DAY_START - 3_600_000), ["peace"])]
    r = await feed.history(db, owner, {"types": ["place", "sos"]}, NOW)
    assert [i["kind"] for i in r["groups"][0]["items"]] == ["sos", "place"]
    r = await feed.history(db, owner, {"limit": 2}, NOW)
    assert [i["kind"] for i in r["groups"][0]["items"]] == ["sos", "inactivity"]
    r = await feed.history(db, owner, {"limit": 2, "before": r["groups"][0]["items"][-1]["updatedAt"]}, NOW)
    assert [i["kind"] for i in r["groups"][0]["items"]] == ["greet", "place"]
    assert (await feed.history(db, owner, {"userId": 999}, NOW))["groups"] == []


async def test_stats_counts_days_and_reply_ratio(db):
    owner, parent, fid, sid = await _seed(db)
    for offset in (-2, -1):  # 前天、昨天各离一次家
        await db.execute("INSERT INTO events (family_id, actor_id, subject_id, type, payload, created_at) "
                         "VALUES (?, ?, ?, 'place', ?, ?)",
                         (fid, parent, parent, json.dumps({"placeId": 1, "placeName": "家", "action": "out",
                                                            "isHome": True}),
                          DAY_START + offset * 86_400_000 + 9 * 3_600_000))
    await messages.send(db, owner, {"toUserId": parent, "text": "在忙吗"}, T0 + 200_000)
    r = await feed.stats(db, owner, parent, NOW)
    assert r["metrics"] == {"peaceDays": 1, "outingDays": 3, "greetSent": 2, "greetReplied": 1}
    assert [d["label"] for d in r["daily"]][-2:] == ["昨天", "今天"]
    assert [d["peaceCount"] for d in r["daily"]] == [0, 0, 0, 0, 0, 1, 0]
    mmdd = lambda ms: bjt_day_key(ms)[5:].replace("-", ".")
    assert r["range"]["label"] == f"{mmdd(DAY_START - 6 * 86_400_000)} – {mmdd(DAY_START)}"
    with pytest.raises(FamilyError) as ei:  # 只统计父母成员
        await feed.stats(db, owner, owner, NOW)
    assert ei.value.code == CODE_BUSINESS_INVALID


def _grant_expired(client, token):
    """写入一条已过期的权益记录（有过订阅、现已过期）。"""
    r = call(client, "/api/v1/store/verify",
             {"transactionId": f"tx-exp-{token[-10:]}", "simulatesAskToBuyInSandbox": True,
              "productId": "guard.week", "expiresAtMs": now_ms() - 1_000}, token=token)
    assert r.json()["ok"] is True, r.text


def test_feed_over_http(family_app):
    client, app = family_app
    token, _ = sign_in(client, app)
    call(client, "/api/v1/family/create", {"role": "child", "home": HOME}, token=token)
    grant(client, token)
    r = call(client, "/api/v1/feed/list", {}, token=token).json()["result"]
    assert r["items"] == [] and r["pendingSos"] == []
    assert isinstance(r["serverTime"], int) and r["serverTime"] > 0
    assert call(client, "/api/v1/activity/history", {}, token=token).json()["result"]["groups"] == []


def test_feed_readable_without_or_after_subscription(family_app):
    """权益过期不清家庭数据：首页动态 / 近 7 天概况 / 历史动态不要求订阅，过期照常可读。

    互动环节（查看轨迹等）仍走 9020——此处只断言轨迹门没被一并放开。"""
    client, app = family_app
    token, _ = sign_in(client, app)
    call(client, "/api/v1/family/create", {"role": "child", "home": HOME}, token=token)
    readable = ("/api/v1/feed/list", "/api/v1/activity/stats", "/api/v1/activity/history")
    for state in ("none", "expired"):
        if state == "expired":
            _grant_expired(client, token)
            boot = call(client, "/api/v1/family/bootstrap", {}, token=token).json()["result"]
            assert boot["entitlement"]["state"] == "expired"
        for path in readable:
            body = call(client, path, {}, token=token).json()
            # 订阅门已放开：成功或至多是业务校验（9028 如「只能查看父母成员」），绝不是 9020
            assert body["code"] != 9020, (state, path, body)
        assert call(client, "/api/v1/feed/list", {}, token=token).json()["ok"] is True
        assert call(client, "/api/v1/activity/history", {}, token=token).json()["ok"] is True
        # 快照仍在：家庭成员没被清掉
        snap = call(client, "/api/v1/family/bootstrap", {}, token=token).json()["result"]["snapshot"]
        assert snap is not None and snap["family"]["name"]
        # 查看轨迹是互动环节：过期仍 9020
        assert call(client, "/api/v1/location/track", {"userId": 0}, token=token).json()["code"] == 9020
