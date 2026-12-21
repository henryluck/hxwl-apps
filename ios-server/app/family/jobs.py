"""进程内定时任务：用数据库租约保证多 worker 下同一时刻只有一个执行。

每个任务有各自的间隔；租约到期前，任何 worker（包括自己）都不会再跑它。
"""
import asyncio
import logging

from app.family import feed, inactivity, timeutil
from app.family.db import Database

logger = logging.getLogger("edge")

MINUTE_MS = 60_000
PURGE_DELAY_MS = 10 * MINUTE_MS  # 北京时间 00:10 之后才清除前一天的位置点
# (任务名, 间隔毫秒)
JOBS = (("inactivity", 10 * MINUTE_MS), ("purge_points", 10 * MINUTE_MS),
        ("purge_feed", 24 * 3_600_000))


async def acquire_lease(db: Database, name: str, owner: str, now: int, interval_ms: int) -> bool:
    """抢租约：没人持有或租约已到期才成功。成功后 `interval_ms` 内不再被任何人执行。"""
    return await db.execute_rowcount(
        "INSERT INTO job_leases (name, owner, until) VALUES (?, ?, ?) "
        "ON CONFLICT(name) DO UPDATE SET owner = excluded.owner, until = excluded.until "
        "WHERE job_leases.until <= ?",
        (name, owner, now + interval_ms, now)) > 0


async def run_job(db: Database, name: str, now: int, notify=None) -> None:
    if name == "inactivity":
        await inactivity.check_all(db, now, notify)
    elif name == "purge_points":
        # 位置点到北京时间次日 00:10 清除：往前推一个执行周期再取当天 0 点
        await db.execute("DELETE FROM location_points WHERE ts < ?",
                         (timeutil.bjt_day_start_ms(now - PURGE_DELAY_MS),))
    elif name == "purge_feed":
        cutoff = now - feed.RETENTION_MS
        for table in ("events", "messages", "sos"):
            await db.execute(f"DELETE FROM {table} WHERE created_at < ?", (cutoff,))


async def run_once(db: Database, now: int, owner: str, notify=None) -> dict:
    """跑一轮到期的任务，返回 {任务名: 是否成功}（只含本次执行了的）。"""
    done = {}
    for name, interval in JOBS:
        if not await acquire_lease(db, name, owner, now, interval):
            continue
        try:
            await run_job(db, name, now, notify)
            done[name] = True
        except Exception:
            logger.exception("job %s failed", name)  # 单个任务失败不影响其他任务
            done[name] = False
    return done


async def run_forever(db: Database, owner: str, stop: asyncio.Event, notify=None,
                      interval_sec: int = 60) -> None:
    """每分钟看一次有没有到期的任务，直到 stop 被置位。启动后先等一个周期再跑第一轮。"""
    while not stop.is_set():
        try:
            await asyncio.wait_for(stop.wait(), timeout=interval_sec)
            break  # stop 已置位
        except asyncio.TimeoutError:
            pass
        try:
            await run_once(db, timeutil.now_ms(), owner, notify)
        except Exception:
            logger.exception("jobs tick failed")
