"""APNs 直连：用 Auth Key（.p8）签 ES256 提供者令牌，经 HTTP/2 发送。不引入第三方推送 SDK。"""
import asyncio
import logging
import time
from typing import Callable, Optional

import httpx
import jwt

from app.family.db import Database

logger = logging.getLogger("edge")

HOSTS = {"production": "https://api.push.apple.com", "sandbox": "https://api.sandbox.push.apple.com"}
TOKEN_TTL_SEC = 30 * 60  # 提供者令牌缓存时长
EXPIRY_SEC = 3600        # 设备离线超过 1 小时的推送不再补发
INVALID_TOKEN_REASONS = {"BadDeviceToken", "DeviceTokenNotForTopic", "TopicDisallowed", "Unregistered"}


class APNsClient:
    """进程内的 APNs 发送器；提供者令牌缓存 30 分钟。"""

    def __init__(self, http: httpx.AsyncClient, key_id: str, team_id: str, private_key: str,
                 topic: str, now: Callable[[], float] = time.time):
        self._http = http
        self.key_id, self.team_id, self.topic = key_id, team_id, topic
        self._private_key = private_key
        self._now = now
        self._token, self._token_at = "", 0.0

    def provider_token(self) -> str:
        """ES256 提供者令牌（JWT）。"""
        if not (self._token and self._now() - self._token_at < TOKEN_TTL_SEC):
            self._token = jwt.encode({"iss": self.team_id, "iat": int(self._now())}, self._private_key,
                                     algorithm="ES256", headers={"kid": self.key_id})
            self._token_at = self._now()
        return self._token

    async def send(self, device_token: str, env: str, title: str, body: str,
                   data: Optional[dict] = None, interruption: str = "active") -> Optional[str]:
        """发一条推送。返回 None 表示 APNs 已受理；否则返回失败原因。"""
        payload = {"aps": {"alert": {"title": title, "body": body}, "sound": "default",
                           "interruption-level": interruption}}
        if data:
            payload.update(data)
        resp = await self._http.post(
            f"{HOSTS[env]}/3/device/{device_token}", json=payload,
            headers={"authorization": f"bearer {self.provider_token()}", "apns-topic": self.topic,
                     "apns-push-type": "alert", "apns-priority": "10",
                     "apns-expiration": str(int(self._now()) + EXPIRY_SEC)})
        if resp.status_code == 200:
            return None
        try:
            return resp.json().get("reason") or f"HTTP {resp.status_code}"
        except ValueError:
            return f"HTTP {resp.status_code}"


async def notify_members(db: Database, client: Optional[APNsClient], family_id: int, title: str,
                         body: str, data: Optional[dict] = None, exclude=(), roles=None,
                         interruption: str = "active", only=None) -> int:
    """给家庭成员的设备发推送，返回受理条数。

    exclude：不发这些用户；roles：只发这些身份的成员（如 ("child",)）；only：只发这些用户。
    client 为 None（未配置 APNs）时是空操作。APNs 明确拒收的失效令牌顺手清掉；发送异常只记日志。
    """
    if client is None:
        return 0
    rows = await db.all(
        "SELECT d.device_id, d.push_token, d.push_env, d.user_id, m.role FROM devices d "
        "JOIN members m ON m.user_id = d.user_id "
        "WHERE m.family_id = ? AND d.push_token != ''", (family_id,))
    targets = [r for r in rows if r["user_id"] not in exclude
               and (roles is None or r["role"] in roles)
               and (only is None or r["user_id"] in only)]
    return await _send_all(db, client, targets, title, body, data, interruption)


async def notify_users(db: Database, client: Optional[APNsClient], user_ids, title: str, body: str,
                       data: Optional[dict] = None, interruption: str = "active") -> int:
    """给指定用户的全部有效设备发推送（不要求仍在家庭——失权/解散等告知用）。"""
    if client is None or not user_ids:
        return 0
    ids = list(user_ids)
    placeholders = ",".join("?" * len(ids))
    rows = await db.all(
        f"SELECT device_id, push_token, push_env, user_id FROM devices "
        f"WHERE push_token != '' AND user_id IN ({placeholders})", ids)
    return await _send_all(db, client, rows, title, body, data, interruption)


async def _send_all(db: Database, client: APNsClient, targets: list, title: str, body: str,
                    data: Optional[dict], interruption: str) -> int:
    if not targets:
        return 0

    async def one(row: dict) -> Optional[str]:
        try:
            reason = await client.send(row["push_token"], row["push_env"], title, body, data,
                                       interruption)
        except httpx.HTTPError as e:
            logger.warning("apns send error device=%s %s", row["device_id"], e)
            return "error"
        if reason in INVALID_TOKEN_REASONS:
            await db.execute("UPDATE devices SET push_token = '' WHERE device_id = ?",
                             (row["device_id"],))
        return reason

    results = await asyncio.gather(*(one(r) for r in targets))
    return sum(1 for x in results if x is None)
