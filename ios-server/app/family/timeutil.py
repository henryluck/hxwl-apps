"""时间工具：统一毫秒时间戳；「当天」按北京时间（UTC+8）。"""
import time
from datetime import datetime, timedelta, timezone

BJT = timezone(timedelta(hours=8))


def now_ms() -> int:
    return int(time.time() * 1000)


def bjt_day_start_ms(ts_ms: int) -> int:
    """北京时间当天 0 点的毫秒时间戳。"""
    day = datetime.fromtimestamp(ts_ms / 1000, BJT).date()
    return int(datetime(day.year, day.month, day.day, tzinfo=BJT).timestamp() * 1000)


def bjt_day_key(ts_ms: int) -> str:
    """北京时间日期键，如 2026-12-18。"""
    return datetime.fromtimestamp(ts_ms / 1000, BJT).strftime("%Y-%m-%d")
