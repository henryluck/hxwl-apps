"""久未出门：定时检查每位父母成员是否连续在家超过阈值。四条件缺一不触发。"""
import json
import logging
from typing import Callable, Optional

from app.family import messages
from app.family.db import Database

logger = logging.getLogger("edge")

FRESH_MS = 30 * 60_000  # 最近 30 分钟内有上报才算有可靠定位


async def check_family(db: Database, family_id: int, now: int,
                       notify: Optional[Callable] = None) -> list:
    """检查一个家庭，返回本次触发的成员 id。notify 为推送回调（签名见 jobs.run_once）。"""
    fam = await db.one("SELECT * FROM families WHERE id = ?", (family_id,))
    if not fam["inactivity_enabled"]:
        return []
    home = await db.one("SELECT 1 AS x FROM places WHERE family_id = ? AND is_home = 1 "
                        "AND lat IS NOT NULL AND lng IS NOT NULL", (family_id,))
    if home is None:
        return []  # 「家」还没设置坐标
    rows = await db.all(
        "SELECT m.user_id, l.ts, l.home_since_at, l.inactivity_triggered_at "
        "FROM members m JOIN member_location l ON l.user_id = m.user_id "
        "WHERE m.family_id = ? AND m.role = 'parent'", (family_id,))
    hours = fam["inactivity_hours"]
    owner = await db.one("SELECT display_name FROM users WHERE id = ?", (fam["owner_user_id"],))
    triggered = []
    for r in rows:
        if now - r["ts"] > FRESH_MS or not r["home_since_at"]:
            continue  # 没有可靠定位，或当前不在家
        if now - r["home_since_at"] < hours * 3_600_000:
            continue  # 在家时间还不够长
        if r["inactivity_triggered_at"] >= r["home_since_at"]:
            continue  # 这段在家已经提醒过
        care_id = None
        async with db.transaction():  # 触发的三笔写入原子生效：崩溃时不留半个触发（重复事件/重复推送）
            # 闩锁在事务里复查（读的是已提交的最新行）：并发 worker 先触发过就跳过，不重复提醒
            latch = await db.one("SELECT home_since_at, inactivity_triggered_at FROM member_location "
                                 "WHERE user_id = ?", (r["user_id"],))
            if latch is None or latch["inactivity_triggered_at"] >= latch["home_since_at"]:
                continue
            if fam["inactivity_send_msg"] and fam["inactivity_message"]:
                care_id = await messages.send_care(db, family_id, fam["owner_user_id"], r["user_id"],
                                                   fam["inactivity_message"], now)
            await db.execute(
                "INSERT INTO events (family_id, actor_id, subject_id, type, payload, created_at) "
                "VALUES (?, 0, ?, 'inactivity', ?, ?)",
                (family_id, r["user_id"], json.dumps({"hours": hours, "careMessageId": care_id}), now))
            await db.execute("UPDATE member_location SET inactivity_triggered_at = ? WHERE user_id = ?",
                             (now, r["user_id"]))
        triggered.append(r["user_id"])
        name = await db.one("SELECT display_name FROM users WHERE id = ?", (r["user_id"],))
        if notify is not None:  # 推送在事务提交之后（回调里可能发 APNs 请求，不能持有事务锁）
            await notify(family_id, exclude=(r["user_id"],), roles=("child",), title="久未出门提醒",
                         body=f"{name['display_name']}近 {hours} 小时未记录到外出", data={"type": "feed"})
            if care_id is not None:
                await notify(family_id, only=(r["user_id"],), title="收到家人问候",
                             body=f"{owner['display_name']}：{fam['inactivity_message']}",
                             data={"type": "message", "messageId": care_id})
    return triggered


async def check_all(db: Database, now: int, notify: Optional[Callable] = None) -> dict:
    """检查所有家庭。返回 {family_id: [触发的成员 id]}（只含有触发的家庭）。
    单个家庭检查失败只记日志并跳过，不影响其余家庭本轮检查。"""
    out = {}
    for fam in await db.all("SELECT id FROM families"):
        try:
            ids = await check_family(db, fam["id"], now, notify)
        except Exception as e:  # noqa: BLE001
            logger.exception("inactivity check failed: family=%s error=%s", fam["id"], e)
            continue
        if ids:
            out[fam["id"]] = ids
    return out
