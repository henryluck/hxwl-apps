"""会话令牌：HS256 JWT，sub 为 App 用户 ID。"""
import time

import jwt

from app.errors import CODE_UNAUTHENTICATED, FamilyError

SESSION_TTL_DAYS = 30


def issue_token(secret: str, user_id: int, ttl_days: int = SESSION_TTL_DAYS,
                now: int | None = None) -> str:
    """签发会话令牌；now 为秒级时间戳（测试可注入）。"""
    now = int(time.time()) if now is None else now
    return jwt.encode({"sub": str(user_id), "iat": now, "exp": now + int(ttl_days) * 86400},
                      secret, algorithm="HS256")


def parse_token(secret: str, token: str) -> int:
    """校验令牌并返回 user_id；无效或过期抛 FamilyError(9021)。"""
    try:
        claims = jwt.decode(token, secret, algorithms=["HS256"])
        return int(claims["sub"])
    except (jwt.PyJWTError, KeyError, TypeError, ValueError) as e:
        raise FamilyError(CODE_UNAUTHENTICATED, "登录已失效，请重新登录") from e
