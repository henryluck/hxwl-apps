"""Apple 登录（Sign in with Apple）凭证校验。"""
import asyncio
import http.client

import jwt
from jwt import PyJWKClient

from app.errors import (CODE_NO_CREDENTIALS, CODE_UNAUTHENTICATED, CODE_UPSTREAM_UNREACHABLE,
                        FamilyError)

APPLE_ISSUER = "https://appleid.apple.com"
APPLE_JWKS_URL = "https://appleid.apple.com/auth/keys"
MAX_DISPLAY_NAME = 10


class AppleVerifier:
    """校验 Apple identityToken（ES256 JWT）：签名、aud、iss、exp。"""

    def __init__(self, bundle_id: str, jwks_url: str = APPLE_JWKS_URL):
        self._bundle_id = bundle_id
        self._jwks = PyJWKClient(jwks_url, cache_keys=True) if bundle_id else None

    def verify(self, identity_token: str) -> dict:
        """返回 claims（含 sub）。校验失败抛 FamilyError：令牌问题 9021，未配置 bundle id 9002，
        Apple 公钥不可达 9003。"""
        if self._jwks is None:
            raise FamilyError(CODE_NO_CREDENTIALS, "未配置 APPLE_BUNDLE_ID")
        if not isinstance(identity_token, str) or not identity_token:
            raise FamilyError(CODE_UNAUTHENTICATED, "缺少 Apple 登录凭证")
        try:
            signing_key = self._jwks.get_signing_key_from_jwt(identity_token)
        except jwt.PyJWTError as e:
            raise FamilyError(CODE_UNAUTHENTICATED, "Apple 登录凭证校验失败") from e
        except (OSError, http.client.HTTPException) as e:
            raise FamilyError(CODE_UPSTREAM_UNREACHABLE, "Apple 登录服务暂不可用，请稍后重试") from e
        try:
            return jwt.decode(identity_token, signing_key.key, algorithms=["ES256"],
                              audience=self._bundle_id, issuer=APPLE_ISSUER)
        except jwt.PyJWTError as e:
            raise FamilyError(CODE_UNAUTHENTICATED, "Apple 登录凭证校验失败") from e

    async def verify_async(self, identity_token: str) -> dict:
        """在线程里执行校验：PyJWKClient 首次用 urllib 拉公钥，会阻塞事件循环。"""
        return await asyncio.to_thread(self.verify, identity_token)


def display_name_from_apple(name) -> str:
    """登录姓名 → 家庭内称呼；取不到用「家人」。两种客户端形态都收（离线契约联调
    Task 46 修复：iOS 生产请求发的是已按同口径拼好的字符串，此前只认 dict 会把
    Apple 姓名静默丢弃、人人显示「家人」）：
    - Apple 原始姓名对象（dict：familyName/givenName）→ 服务端拼接；
    - 客户端已拼接的字符串（iOS AppleDisplayName：拼接、去空白、截 10 字）→ 直接采用。
    """
    if isinstance(name, str):
        return name.strip()[:MAX_DISPLAY_NAME] or "家人"
    if not isinstance(name, dict):
        return "家人"
    full = "".join(str(name.get(k) or "") for k in ("familyName", "givenName")).strip()
    return full[:MAX_DISPLAY_NAME] or "家人"
