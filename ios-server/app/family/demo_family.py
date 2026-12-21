"""演示家庭（可选）：配置 DEMO_FAMILY_CODE 后，启动时确保存在一个带示例数据的家庭，供体验与审核。"""
import logging
import re
from typing import Optional

from app.family import location
from app.family.db import Database
from app.family.timeutil import bjt_day_start_ms

logger = logging.getLogger("edge")

OWNER_SUB, PARENT_SUB = "demo:owner", "demo:parent"  # 不是真实的 Apple sub，任何人都无法用它登录
HOME = {"lat": 31.2301, "lng": 121.47}
CARE_MESSAGE = "爸妈，今天天气不错，方便的话下楼散散步，或者点一下报平安呀～"


async def ensure(db: Database, code: str, now: int) -> Optional[int]:
    """确保演示家庭存在；已存在（按邀请码）则原样返回其 id。

    码不是恰好 6 位数字时记一条 warning 并返回 None，不建任何行：畸形码建出的家庭
    无法按 6 位邀请码加入，只会留下没人能用的死数据。
    """
    if not code:
        return None
    if not re.fullmatch(r"[0-9]{6}", code):  # [0-9] 而非 \d：不放行全角等 Unicode 数字
        logger.warning("DEMO_FAMILY_CODE %r 不合法（应为恰好 6 位数字）：演示家庭不会创建", code)
        return None
    fam = await db.one("SELECT id FROM families WHERE invite_code = ?", (code,))
    if fam is not None:
        return fam["id"]
    async with db.transaction():
        owner = await db.execute(
            "INSERT INTO users (apple_sub, display_name, created_at) VALUES (?, '小明', ?)", (OWNER_SUB, now))
        parent = await db.execute(
            "INSERT INTO users (apple_sub, display_name, created_at) VALUES (?, '妈妈', ?)", (PARENT_SUB, now))
        fid = await db.execute(
            "INSERT INTO families (name, invite_code, owner_user_id, inactivity_message, created_at) "
            "VALUES ('演示家庭', ?, ?, ?, ?)", (code, owner, CARE_MESSAGE, now))
        await db.execute("INSERT INTO members (family_id, user_id, role, joined_at) VALUES (?, ?, 'child', ?)",
                         (fid, owner, now))
        await db.execute("INSERT INTO members (family_id, user_id, role, joined_at) VALUES (?, ?, 'parent', ?)",
                         (fid, parent, now + 1))
        await db.execute(
            "INSERT INTO places (family_id, name, address, lat, lng, radius_m, is_home, created_at) "
            "VALUES (?, '家', '演示小区 1 号', ?, ?, 200, 1, ?)", (fid, HOME["lat"], HOME["lng"], now))
        await db.execute(
            "INSERT INTO messages (family_id, sender_id, recipient_id, kind, body, origin, reply_body, "
            "replied_at, created_at) VALUES (?, ?, ?, 'greet', '记得吃药', 'manual', '吃过啦', ?, ?)",
            (fid, owner, parent, now - 60_000, now - 120_000))
    # 今天的示例轨迹：从 08:00 起每小时一个点，最晚不晚于现在；走正常上报流程，保证最新位置与围栏状态一致
    ts = bjt_day_start_ms(now) + 8 * 3_600_000
    points = []
    while ts <= now and len(points) < 16:
        points.append({"lat": HOME["lat"], "lng": HOME["lng"], "acc": 10, "ts": ts})
        ts += 3_600_000
    await location.report_points(db, parent, {"points": points}, now)
    return fid
