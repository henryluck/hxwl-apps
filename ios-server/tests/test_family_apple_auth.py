"""Apple identityToken 校验：ES256 签名、aud、exp；未配置 bundle id。"""
import time

import jwt
import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec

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
    """真 EC 密钥签 token，JWKS 拉取换成替身（不外呼）。"""
    key = ec.generate_private_key(ec.SECP256R1())
    monkeypatch.setattr(auth_mod, "PyJWKClient", lambda url, cache_keys: _FakeJWKS(key.public_key()))
    return AppleVerifier(AUD), key


def _token(key, sub="apple-sub-1", aud=AUD, exp_offset=3600):
    now = int(time.time())
    return jwt.encode({"iss": "https://appleid.apple.com", "aud": aud, "sub": sub,
                       "iat": now, "exp": now + exp_offset}, key, algorithm="ES256",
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


def test_verify_requires_bundle_id():
    with pytest.raises(FamilyError) as ei:
        AppleVerifier("").verify("x.y.z")
    assert ei.value.code == CODE_NO_CREDENTIALS


def test_display_name_from_apple():
    assert display_name_from_apple({"familyName": "张", "givenName": "小明"}) == "张小明"
    assert display_name_from_apple({"givenName": "小明"}) == "小明"
    assert display_name_from_apple({"familyName": "一个非常非常非常长的姓氏"}) == "一个非常非常非常长的"
    assert display_name_from_apple({}) == "家人"
    assert display_name_from_apple(None) == "家人"
