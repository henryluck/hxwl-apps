"""北京时间口径：当天 0 点与日期键。"""
from app.family.timeutil import bjt_day_key, bjt_day_start_ms

# 2026-12-18 00:00:00 北京时间
BJT_MIDNIGHT = 1_797_523_200_000


def test_day_start_is_beijing_midnight():
    assert bjt_day_start_ms(BJT_MIDNIGHT + 1) == BJT_MIDNIGHT
    assert bjt_day_start_ms(BJT_MIDNIGHT + 86_400_000 - 1) == BJT_MIDNIGHT
    # 北京时间 23:59:59 与下一天 00:00:00 分属两天
    assert bjt_day_start_ms(BJT_MIDNIGHT + 86_400_000) == BJT_MIDNIGHT + 86_400_000


def test_day_key_uses_beijing_date():
    assert bjt_day_key(BJT_MIDNIGHT + 3_600_000) == "2026-12-18"
    assert bjt_day_key(BJT_MIDNIGHT - 1) == "2026-12-17"
