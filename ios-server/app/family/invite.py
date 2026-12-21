"""家庭邀请码：6 位数字，全局唯一（首位不为 0，避免口头转述歧义）。"""
import re
import secrets
from typing import Callable

from app.family.db import Database

CODE_RE = re.compile(r"^\d{6}$")


def _new_code(randbelow: Callable[[int], int] = secrets.randbelow) -> str:
    return str(randbelow(900000) + 100000)


async def generate_invite_code(db: Database) -> str:
    """生成一个未被占用的邀请码；连续 50 次碰撞视为空间耗尽。"""
    for _ in range(50):
        code = _new_code()
        taken = await db.one("SELECT 1 AS x FROM families WHERE invite_code = ?", (code,))
        if taken is None:
            return code
    raise RuntimeError("邀请码空间耗尽")
