"""动态：由 messages（问候/报平安）+ events（地点进出/久未出门）+ sos 合成，不单独存一份。

文案在服务端拼好：动作人是查看者本人时省略称呼。时间戳原样下发，由客户端按北京时间格式化。
"""
import json
from typing import Any, Optional

from app.errors import CODE_BUSINESS_INVALID, FamilyError
from app.family import families, timeutil, users
from app.family.db import Database

KINDS = ("place", "greet", "peace", "inactivity", "sos")
RETENTION_MS = 90 * 86_400_000     # 动态、消息、SOS 保留 90 天
DAY_MS = 86_400_000
HOME_LIMIT = 3
HISTORY_LIMIT, HISTORY_MAX = 50, 100


def place_verb(action: str, is_home: bool) -> str:
    """进出地点的动词（动词后保留一个空格，与原型一致）。"""
    return "已离开 " if action == "out" else ("已回到 " if is_home else "已到达 ")


def _in(values: list, params: list) -> str:
    params.extend(values)
    return "(" + ",".join("?" * len(values)) + ")"


async def _rows(db: Database, family_id: int, since: int, kinds: Optional[list],
                subject_id: Optional[int]) -> list:
    """三类来源合成统一的条目行。kinds / subject_id 为空表示不过滤。

    显示名统一取家庭昵称 members.nickname（V4.12.2；老数据回落 users.display_name）。
    """
    kinds = [k for k in (kinds or KINDS) if k in KINDS]
    rows = []
    if "place" in kinds or "inactivity" in kinds:
        params = [family_id, since]
        sql = ("SELECT 'evt' AS src, e.id, e.type AS kind, e.subject_id AS who_id, "
               "COALESCE(NULLIF(sm.nickname, ''), u.display_name) AS who_name, u.avatar_key AS who_avatar_key, sm.avatar_id AS who_avatar_id, sm.placeholder_slot AS who_slot, "
               "e.payload, e.created_at AS at, e.created_at AS updated "
               "FROM events e JOIN users u ON u.id = e.subject_id "
               "LEFT JOIN members sm ON sm.user_id = e.subject_id AND sm.family_id = e.family_id "
               "WHERE e.family_id = ? AND e.created_at >= ? AND e.type IN "
               + _in([k for k in kinds if k in ("place", "inactivity")], params))
        if subject_id is not None:
            sql += " AND e.subject_id = ?"
            params.append(subject_id)
        rows += await db.all(sql, params)
    if "greet" in kinds or "peace" in kinds:
        params = [family_id, since]
        sql = ("SELECT 'msg' AS src, m.id, m.kind, m.sender_id AS who_id, "
               "COALESCE(NULLIF(ss.nickname, ''), su.display_name) AS who_name, su.avatar_key AS who_avatar_key, ss.avatar_id AS who_avatar_id, ss.placeholder_slot AS who_slot, "
               "m.recipient_id AS to_id, COALESCE(NULLIF(rs.nickname, ''), ru.display_name) AS to_name, "
               "m.body, m.reply_body, m.replied_at, m.template_id, m.reply_option_id, "
               "m.created_at AS at, CASE WHEN m.replied_at > m.created_at THEN m.replied_at "
               "ELSE m.created_at END AS updated "
               "FROM messages m JOIN users su ON su.id = m.sender_id "
               "LEFT JOIN members ss ON ss.user_id = m.sender_id AND ss.family_id = m.family_id "
               "LEFT JOIN users ru ON ru.id = m.recipient_id "
               "LEFT JOIN members rs ON rs.user_id = m.recipient_id AND rs.family_id = m.family_id "
               "WHERE m.family_id = ? AND m.created_at >= ? AND m.origin = 'manual' AND m.kind IN "
               + _in([k for k in kinds if k in ("greet", "peace")], params))
        if subject_id is not None:
            sql += " AND (m.sender_id = ? OR m.recipient_id = ?)"
            params += [subject_id, subject_id]
        rows += await db.all(sql, params)
    if "sos" in kinds:
        params = [family_id, since]
        sql = ("SELECT 'sos' AS src, s.id, 'sos' AS kind, s.user_id AS who_id, "
               "COALESCE(NULLIF(ss.nickname, ''), su.display_name) AS who_name, su.avatar_key AS who_avatar_key, ss.avatar_id AS who_avatar_id, ss.placeholder_slot AS who_slot, "
               "s.lat, s.state, s.responder_id, "
               "COALESCE(NULLIF(rr.nickname, ''), ru.display_name) AS responder_name, s.created_at AS at, "
               "CASE WHEN s.responded_at > 0 THEN s.responded_at ELSE s.created_at END AS updated "
               "FROM sos s JOIN users su ON su.id = s.user_id "
               "LEFT JOIN members ss ON ss.user_id = s.user_id AND ss.family_id = s.family_id "
               "LEFT JOIN users ru ON ru.id = s.responder_id "
               "LEFT JOIN members rr ON rr.user_id = s.responder_id AND rr.family_id = s.family_id "
               "WHERE s.family_id = ? AND s.created_at >= ?")
        if subject_id is not None:
            sql += " AND s.user_id = ?"
            params.append(subject_id)
        rows += await db.all(sql, params)
    return rows


async def _with_care(db: Database, rows: list) -> list:
    """给带关怀消息的久未出门条目附上那条消息（row['care']）。"""
    ids = []
    for r in rows:
        if r["kind"] == "inactivity":
            cid = json.loads(r["payload"]).get("careMessageId")
            if cid:
                ids.append(cid)
    if not ids:
        return rows
    params = []
    cares = {c["id"]: c for c in await db.all(
        "SELECT id, body, reply_body, replied_at, recipient_id FROM messages WHERE id IN "
        + _in(ids, params), params)}
    for r in rows:
        if r["kind"] == "inactivity":
            r["care"] = cares.get(json.loads(r["payload"]).get("careMessageId"))
    return rows


def _sorted(rows: list) -> list:
    """按事件时间（有更新用更新时间）倒序。"""
    return sorted(rows, key=lambda r: (r["updated"], r["at"], r["src"], r["id"]), reverse=True)


def compose(row: dict, viewer_id: int, care: Optional[dict] = None) -> dict:
    """把一行合成动态条目：动作人是查看者本人时省略称呼。"""
    who = "" if row["who_id"] == viewer_id else (row["who_name"] or "家人")
    kind = row["kind"]
    item = {"id": f"{row['src']}-{row['id']}", "refId": row["id"], "kind": kind, "at": row["at"],
            "updatedAt": row["updated"], "whoId": row["who_id"], "whoName": row["who_name"],
            "isSelf": row["who_id"] == viewer_id, "text": "", "state": "",
            "whoAvatarUrl": users.avatar_url({"avatar_key": row.get("who_avatar_key")}),
            "whoAvatarId": row.get("who_avatar_id") or None,
            "whoPlaceholderSlot": row.get("who_slot") or 0}
    if kind == "place":
        p = json.loads(row["payload"])
        item.update(text=who + place_verb(p["action"], p["isHome"]) + (p["placeName"] or "常用地点"),
                    place={"placeId": p["placeId"], "placeName": p["placeName"],
                           "action": p["action"], "isHome": p["isHome"]})
    elif kind == "peace":
        to = row["to_name"] or "家人"
        item.update(messageId=row["id"], body=row["body"], replied=bool(row["reply_body"]),
                    templateId=row.get("template_id") or "",
                    canReply=row["to_id"] == viewer_id and not row["reply_body"])
        item["text"] = (f"向{to}报平安：{row['body']}" if row["who_id"] == viewer_id
                        else f"{who}发来报平安：{row['body']}")
        if row["reply_body"]:
            if row["to_id"] == viewer_id:
                item["state"] = "你回复：" + row["reply_body"]
            elif row["who_id"] == viewer_id:
                item["state"] = f"{to}回复：" + row["reply_body"]
            else:
                item["state"] = f"{to}回复了{who}：" + row["reply_body"]
        else:
            item["state"] = "待你回复" if row["to_id"] == viewer_id else "等待回复"
    elif kind == "greet":
        to = row["to_name"] or "家人"
        item.update(messageId=row["id"], body=row["body"], replied=bool(row["reply_body"]),
                    templateId=row.get("template_id") or "",
                    canReply=row["to_id"] == viewer_id and not row["reply_body"])
        if row["who_id"] == viewer_id:
            item["text"] = f"向{to}发了问候：{row['body']}"
        elif row["to_id"] == viewer_id:
            item["text"] = f"收到{who}的问候：{row['body']}"
        else:
            item["text"] = f"{who}向{to}发了问候：{row['body']}"
        if row["reply_body"]:
            # 回复人永远是收件人（/message/reply 仅收件人可回）：查看者是收件人 →「你回复：」；
            # 查看者是发件人 →「{收件人}回复：」；第三方 →「{收件人}回复了{发件人}」
            if row["to_id"] == viewer_id:
                item["state"] = "你回复：" + row["reply_body"]
            elif row["who_id"] == viewer_id:
                item["state"] = f"{to}回复：" + row["reply_body"]
            else:
                item["state"] = f"{to}回复了{who}：" + row["reply_body"]
        else:
            item["state"] = "待你回复" if row["to_id"] == viewer_id else "等待回复"
    elif kind == "inactivity":
        p = json.loads(row["payload"])
        item.update(text=f"{who}近 {p['hours']} 小时未记录到外出", hours=p["hours"],
                    state="久未出门提醒")
        if care:
            item["careMessageId"], item["careBody"] = care["id"], care["body"]
            item["careReplied"] = bool(care["reply_body"])
            item["canReplyCare"] = not care["reply_body"] and care["recipient_id"] == viewer_id
            if care["reply_body"]:
                item["state"] = "你回复了「" + care["reply_body"] + "」" if care["recipient_id"] == viewer_id \
                    else who + f"回复了「{care['reply_body']}」"
            else:
                item["state"] = "家庭关怀已自动发送 · 等待回复"
    else:  # sos
        item.update(sosId=row["id"], sosState=row["state"], hasLocation=row["lat"] is not None,
                    text=f"{who}发起了 SOS 求助",
                    canRespond=row["state"] == "pending" and row["who_id"] != viewer_id)
        if row["state"] == "pending":
            item["state"] = "待响应"
        else:
            name = "" if row["responder_id"] == viewer_id else (row["responder_name"] or "家人")
            item["state"] = f"{name}已响应"
    return item


def _day_label(day_key: str, now: int) -> str:
    if day_key == timeutil.bjt_day_key(now):
        return "今天"
    if day_key == timeutil.bjt_day_key(timeutil.bjt_day_start_ms(now) - 1):
        return "昨天"
    _, month, day = day_key.split("-")
    return f"{int(month)}月{int(day)}日"


async def _items(db: Database, user_id: int, m: dict, since: int, kinds: Optional[list],
                 subject_id: Optional[int]) -> list:
    rows = _sorted(await _with_care(db, await _rows(db, m["family_id"], since, kinds, subject_id)))
    return [compose(r, user_id, r.get("care")) for r in rows]


def _opt_int(value: Any) -> Optional[int]:
    try:
        return int(value)
    except (TypeError, ValueError):
        return None


async def _pending_sos_items(db: Database, user_id: int, m: dict, since: int) -> list:
    """待响应的 SOS（仅 `since` 之后发起的，按发起时间倒序）：单独查询，首页不必回看 90 天。

    测试反馈（12.28 表 row=55 第 1 条）：守护页「今日动态」不呈现非今日的动态——
    此前待响应 SOS 按任意日期置顶，昨天的待响应求助会混进今日列表。
    """
    rows = await db.all(
        "SELECT 'sos' AS src, s.id, 'sos' AS kind, s.user_id AS who_id, "
        "COALESCE(NULLIF(ss.nickname, ''), su.display_name) AS who_name, su.avatar_key AS who_avatar_key, "
        "s.lat, s.state, s.responder_id, "
        "COALESCE(NULLIF(rr.nickname, ''), ru.display_name) AS responder_name, s.created_at AS at, "
        "CASE WHEN s.responded_at > 0 THEN s.responded_at ELSE s.created_at END AS updated "
        "FROM sos s JOIN users su ON su.id = s.user_id "
        "LEFT JOIN members ss ON ss.user_id = s.user_id AND ss.family_id = s.family_id "
        "LEFT JOIN users ru ON ru.id = s.responder_id "
        "LEFT JOIN members rr ON rr.user_id = s.responder_id AND rr.family_id = s.family_id "
        "WHERE s.family_id = ? AND s.state = 'pending' AND s.created_at >= ?",
        (m["family_id"], since))
    return [compose(r, user_id) for r in _sorted(rows)]


async def home(db: Database, user_id: int, now: int, limit: int = HOME_LIMIT) -> dict:
    """首页动态：北京时间当天的动态（含待响应 SOS 置顶），最多 limit 条。

    测试反馈（12.29 表 row=45/46）：当天部分按**事件发生时间**（at）倒序，不按 updated——
    SOS 被响应 / 问候被回复后 updated 跳到最前，会把真正的最新动态挤到后面，
    守护页看起来「排序不对」。history 页的游标仍是 updated（不动）。
    测试反馈（12.28 表 row=55 第 1 条）：待响应 SOS 同样限定当天，非今日的一律不出。
    """
    m = await families.require_membership(db, user_id)
    day_start = timeutil.bjt_day_start_ms(now)
    pending = await _pending_sos_items(db, user_id, m, day_start)
    rest = await _items(db, user_id, m, day_start, None, None)
    rest = [i for i in rest if not (i["kind"] == "sos" and i["sosState"] == "pending")]
    rest.sort(key=lambda i: (i["at"], i["id"]), reverse=True)
    limit = max(1, min(_opt_int(limit) or HOME_LIMIT, HISTORY_MAX))
    return {"items": (pending + rest)[:limit], "pendingSos": [i["sosId"] for i in pending],
            "serverTime": now}


async def history(db: Database, user_id: int, payload: Any, now: int) -> dict:
    """历史动态：按北京时间分日分组，倒序；types 筛选、before 游标、limit 条数。"""
    m = await families.require_membership(db, user_id)
    p = payload if isinstance(payload, dict) else {}
    kinds = p.get("types") if isinstance(p.get("types"), list) else None
    before = _opt_int(p.get("before")) or now + 1
    limit = max(1, min(_opt_int(p.get("limit")) or HISTORY_LIMIT, HISTORY_MAX))
    items = [i for i in await _items(db, user_id, m, now - RETENTION_MS, kinds, _opt_int(p.get("userId")))
             if i["updatedAt"] < before][:limit]
    groups = []
    for item in items:
        key = timeutil.bjt_day_key(item["updatedAt"])
        if not groups or groups[-1]["date"] != key:
            groups.append({"date": key, "label": _day_label(key, now), "items": []})
        groups[-1]["items"].append(item)
    return {"groups": groups, "serverTime": now}


async def stats(db: Database, viewer_id: int, target_id: Any, now: int) -> dict:
    """某位父母成员近 7 天（含今天，北京时间）的守护概况。"""
    m = await families.require_membership(db, viewer_id)
    target = _opt_int(target_id) or 0
    member = await db.one("SELECT role FROM members WHERE family_id = ? AND user_id = ?",
                          (m["family_id"], target))
    if member is None or member["role"] != "parent":
        raise FamilyError(CODE_BUSINESS_INVALID, "只能查看父母成员的守护概况")
    start = timeutil.bjt_day_start_ms(now) - 6 * DAY_MS
    end = start + 7 * DAY_MS
    fid = m["family_id"]
    peace = await db.all(
        "SELECT created_at FROM messages WHERE family_id = ? AND sender_id = ? AND kind = 'peace' "
        "AND origin = 'manual' AND created_at >= ? AND created_at < ?", (fid, target, start, end))
    outings = await db.all(
        "SELECT created_at, payload FROM events WHERE family_id = ? AND subject_id = ? AND type = 'place' "
        "AND created_at >= ? AND created_at < ?", (fid, target, start, end))
    greets = await db.all(
        "SELECT replied_at FROM messages WHERE family_id = ? AND recipient_id = ? AND kind = 'greet' "
        "AND origin = 'manual' AND created_at >= ? AND created_at < ?", (fid, target, start, end))
    peace_days = {timeutil.bjt_day_key(r["created_at"]) for r in peace}
    outing_days = {timeutil.bjt_day_key(r["created_at"]) for r in outings
                   if (lambda p: p.get("isHome") and p.get("action") == "out")(json.loads(r["payload"]))}
    daily = []
    for i in range(7):
        day_start = start + i * DAY_MS
        key = timeutil.bjt_day_key(day_start)
        daily.append({"date": key, "label": _day_label(key, now),
                      "peaceCount": sum(1 for r in peace if timeutil.bjt_day_key(r["created_at"]) == key)})
    label = f"{daily[0]['date'][5:].replace('-', '.')} – {daily[-1]['date'][5:].replace('-', '.')}"
    return {"range": {"startMs": start, "endMs": end, "label": label},
            "metrics": {"peaceDays": len(peace_days), "outingDays": len(outing_days),
                        "greetSent": len(greets),
                        "greetReplied": sum(1 for r in greets if r["replied_at"] > 0) if greets else None},
            "daily": daily, "serverTime": now}
