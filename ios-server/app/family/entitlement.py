"""会员权益记录：由验单/恢复购买成功后写入；家庭业务据此做服务端门控。"""
from app.family.db import Database

# 历史终身会员（非消耗型买断，2026-12-28 起下架，新购不可得）：交易无到期时间，落库统一记为永久有效
# （2100-01-01 UTC）。已购用户权益继续有效，勿删。
# 年会员 com.hxwl.zaizem.yearly 为自动续期订阅（与周会员同组），走普通 expiresAtMs 路径，无需登记。
LIFETIME_PRODUCT_IDS = {"com.hxwl.zaizem.unlimited"}
LIFETIME_EXPIRES_AT_MS = 4_102_444_800_000

# 自动续订商品：客户端上报的到期时间最多只能比现在晚这么久（最长周期为周订，另留宽限期；沿用 400 天上限）
MAX_ENTITLEMENT_SPAN_MS = 400 * 24 * 3600 * 1000


async def record(db: Database, user_id: int, product_id: str, original_transaction_id: str,
                 environment: str, expires_at_ms: int, now_ms: int) -> None:
    """写入/覆盖该用户的权益记录（一人一条，取最近一次验单结果）。"""
    await db.execute(
        """INSERT INTO entitlements (user_id, product_id, original_transaction_id, environment,
                                     expires_at, updated_at)
           VALUES (?, ?, ?, ?, ?, ?)
           ON CONFLICT(user_id) DO UPDATE SET
               product_id = excluded.product_id,
               original_transaction_id = excluded.original_transaction_id,
               environment = excluded.environment,
               expires_at = excluded.expires_at,
               updated_at = excluded.updated_at""",
        (user_id, product_id or "", original_transaction_id or "", environment or "",
         int(expires_at_ms), int(now_ms)))


async def state(db: Database, user_id: int, now_ms: int) -> dict:
    """active：未过期；expired：有过记录但已过期；none：从未验单。"""
    row = await db.one("SELECT * FROM entitlements WHERE user_id = ?", (user_id,))
    if row is None:
        return {"state": "none", "expiresAt": 0, "productId": ""}
    return {"state": "active" if row["expires_at"] > now_ms else "expired",
            "expiresAt": row["expires_at"], "productId": row["product_id"]}


async def is_active(db: Database, user_id: int, now_ms: int) -> bool:
    row = await db.one("SELECT 1 AS x FROM entitlements WHERE user_id = ? AND expires_at > ?",
                       (user_id, now_ms))
    return row is not None
