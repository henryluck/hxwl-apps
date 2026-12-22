"""Apple identityToken 校验：RS256 签名（Apple 官方 JWKS 当前全为 RSA）、aud、exp；未配置 bundle id。

2026-12-22 真机登录排障：此前测试用 EC/ES256 签 token，与 Apple 实际 RS256 签名不一致，
线上 PyJWT prepare_key 收到 RSAPublicKey 抛 TypeError（非 PyJWTError）→ 不打 warning、
被通用处理器接住、客户端只见 9021。本文件已改为 RS256 复现真实形态。
"""
import time

import jwt
import pytest
from cryptography.hazmat.primitives.asymmetric import rsa

from app.errors import CODE_NO_CREDENTIALS, CODE_UNAUTHENTICATED, FamilyError
from app.family import auth as auth_mod
from app.family.auth import AppleVerifier, display_name_from_apple

AUD = "com.hxwl.zaizem"


class _FakeKey:
    def __init__(self, key):
        self.key = key


class _FakeJWKS:
    def __init__(self, public_key):
        self._public_key = public_key

    def get_signing_key_from_jwt(self, token):
        return _FakeKey(self._public_key)


def _verifier(monkeypatch):
    """真 RSA 密钥签 token（与 Apple 一致），JWKS 拉取换成替身（不外呼）。"""
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    monkeypatch.setattr(auth_mod, "PyJWKClient", lambda url, cache_keys: _FakeJWKS(key.public_key()))
    return AppleVerifier(AUD), key


def _token(key, sub="apple-sub-1", aud=AUD, exp_offset=3600, alg="RS256"):
    now = int(time.time())
    return jwt.encode({"iss": "https://appleid.apple.com", "aud": aud, "sub": sub,
                       "iat": now, "exp": now + exp_offset}, key, algorithm=alg,
                      headers={"kid": "test-kid"})


def test_verify_returns_claims(monkeypatch):
    verifier, key = _verifier(monkeypatch)
    assert verifier.verify(_token(key))["sub"] == "apple-sub-1"


def test_verify_rejects_wrong_audience(monkeypatch):
    verifier, key = _verifier(monkeypatch)
    with pytest.raises(FamilyError) as ei:
        verifier.verify(_token(key, aud="com.other.app"))
    assert ei.value.code == CODE_UNAUTHENTICATED


def test_verify_rejects_expired_token(monkeypatch):
    verifier, key = _verifier(monkeypatch)
    with pytest.raises(FamilyError) as ei:
        verifier.verify(_token(key, exp_offset=-60))
    assert ei.value.code == CODE_UNAUTHENTICATED


def test_verify_maps_key_type_mismatch_to_9021(monkeypatch):
    """回归：签名算法与公钥类型不匹配时 PyJWT 抛 TypeError（非 PyJWTError），
    必须映射成 9021 并打 warning，不能漏到通用 500 处理器。"""
    from cryptography.hazmat.primitives.asymmetric import ec

    verifier, _ = _verifier(monkeypatch)
    # 用 EC 私钥签 ES256，但 JWKS 替身返回 RSA 公钥 → prepare_key TypeError
    ec_key = ec.generate_private_key(ec.SECP256R1())
    token = jwt.encode({"iss": "https://appleid.apple.com", "aud": AUD, "sub": "s",
                        "iat": int(time.time()), "exp": int(time.time()) + 3600},
                       ec_key, algorithm="ES256", headers={"kid": "test-kid"})
    with pytest.raises(FamilyError) as ei:
        verifier.verify(token)
    assert ei.value.code == CODE_UNAUTHENTICATED


def test_verify_requires_bundle_id():
    with pytest.raises(FamilyError) as ei:
        AppleVerifier("").verify("x.y.z")
    assert ei.value.code == CODE_NO_CREDENTIALS


def test_verify_maps_jwks_connection_error_to_upstream_unreachable(monkeypatch):
    """拉 Apple 公钥网络失败是 PyJWKClientConnectionError（PyJWTError 子类），应报 9003 而非 9021。"""
    from app.errors import CODE_UPSTREAM_UNREACHABLE

    class _FailingJWKS:
        def get_signing_key_from_jwt(self, token):
            raise jwt.PyJWKClientConnectionError("connection refused")

    monkeypatch.setattr(auth_mod, "PyJWKClient", lambda url, cache_keys: _FailingJWKS())
    verifier = AppleVerifier(AUD)
    with pytest.raises(FamilyError) as ei:
        verifier.verify("a.b.c")
    assert ei.value.code == CODE_UPSTREAM_UNREACHABLE


def test_display_name_from_apple():
    assert display_name_from_apple({"familyName": "张", "givenName": "小明"}) == "张小明"
    assert display_name_from_apple({"givenName": "小明"}) == "小明"
    assert display_name_from_apple({"familyName": "一个非常非常非常长的姓氏"}) == "一个非常非常非常长的"
    assert display_name_from_apple({}) == "家人"
    assert display_name_from_apple(None) == "家人"
