"""启动配置校验：坏配置在 lifespan 里直接拒绝启动；提示级问题记 warning 不拦启动。

家庭业务（「在这儿吗」）相关校验只在 FAMILY_ENABLED=true 时生效：关闭时这些变量
配不配、配得对不对都不影响启动，保证共用本 server 的其他产品线零变化。
"""
import dataclasses
import logging
import uuid

import httpx
import pytest
from fastapi.testclient import TestClient

import app.config as cfg
from app.config import load_settings, validate_settings

from tests.conftest import _no_network_transport


def _settings(**over):
    """以测试环境变量为底，按需覆盖字段（绕过 load_settings 的随机 SESSION_SECRET 兜底）。"""
    return dataclasses.replace(load_settings(), **over)


def _boot_app(monkeypatch, tmp_path, family: bool = False):
    """与 conftest.family_app 同构：临时库 + 注入不外呼的天枢替身（lifespan 会执行校验）。"""
    from app.main import create_app
    monkeypatch.setenv("FAMILY_ENABLED", "true" if family else "false")
    monkeypatch.setenv("FAMILY_DB_PATH", str(tmp_path / f"family-{uuid.uuid4().hex}.db"))
    monkeypatch.setenv("FEEDBACK_DB_PATH", str(tmp_path / f"feedback-{uuid.uuid4().hex}.db"))
    monkeypatch.setenv("TOKEN_CACHE_PATH", "")
    return create_app(settings=cfg.load_settings(),
                      http_client=httpx.AsyncClient(transport=_no_network_transport()))


# ---- 家庭业务关闭（默认）：相关变量不参与校验 ----


def test_family_checks_skipped_when_disabled():
    """FAMILY_ENABLED=false：prod + 空 SESSION_SECRET + 非官方 JWKS + 坏 APNs 私钥都不拦启动。"""
    s = _settings(tianxu_env="prod", session_secret="", tianxu_app_key="k", tianxu_app_secret="s",
                  apple_jwks_url="http://127.0.0.1:8099/.well-known/jwks.json",
                  apns_key_id="K", apns_team_id="T", apns_private_key_path="/nonexistent/no.p8",
                  apns_topic="com.example.app")
    validate_settings(s)  # 不抛即通过


def test_family_routes_absent_when_disabled(monkeypatch, tmp_path):
    """关闭时 /api/v1/family/* 不挂载：访问落到根路径静态挂载（405/404），不会因缺 family_db 报 500。"""
    app = _boot_app(monkeypatch, tmp_path)
    with TestClient(app) as client:
        r = client.post("/api/v1/family/lookup", content=encrypt({"data": {"code": "000000"}}))
    # StaticFiles(html=True) 对 POST 返回 405；关键断言是没有命中任何业务路由（非 200、无 ok 包络）
    assert r.status_code in (404, 405)
    assert "ok" not in r.text


def test_family_db_not_initialized_when_disabled(monkeypatch, tmp_path):
    with TestClient(_boot_app(monkeypatch, tmp_path)):
        pass
    # lifespan 跑完 family_db 仍是 None（由 family_app 夹具开启时才建库）
    # 这里通过再次进入关闭态 app 验证 state
    app = _boot_app(monkeypatch, tmp_path)
    with TestClient(app) as _:
        assert app.state.family_db is None


# ---- 家庭业务开启：prod 必填项 ----


def test_prod_with_empty_session_secret_is_invalid_when_family_enabled():
    """prod + FAMILY_ENABLED=true 必须显式配置 SESSION_SECRET（随机兜底会让多 worker 互不认账）。"""
    s = _settings(tianxu_env="prod", family_enabled=True, session_secret="",
                  tianxu_app_key="k", tianxu_app_secret="s")
    with pytest.raises(RuntimeError) as ei:
        validate_settings(s)
    assert "SESSION_SECRET" in str(ei.value)


def test_prod_without_tianxu_credentials_is_invalid():
    """prod 环境没有天枢凭证（key/secret 与外部 token provider 都空）→ 拒绝启动。"""
    s = _settings(tianxu_env="prod", session_secret="x" * 40, tianxu_app_key="",
                  tianxu_app_secret="", token_api_url="")
    with pytest.raises(RuntimeError) as ei:
        validate_settings(s)
    assert "天枢凭证" in str(ei.value)


def test_bad_aes_length_is_invalid_even_in_test_env():
    """AES_KEY 不是 16 字节 → 任何环境都拒绝启动。"""
    s = _settings(aes_key="k" * 20)
    with pytest.raises(RuntimeError) as ei:
        validate_settings(s)
    assert "AES_KEY 必须是 16 字节" in str(ei.value)
    s = _settings(aes_iv="v" * 15)
    with pytest.raises(RuntimeError) as ei:
        validate_settings(s)
    assert "AES_IV 必须是 16 字节" in str(ei.value)


def test_problems_are_listed_together():
    """多个问题逐条列出在同一个 RuntimeError 里。"""
    s = _settings(tianxu_env="prod", family_enabled=True, session_secret="", aes_key="short",
                  tianxu_app_key="", tianxu_app_secret="", token_api_url="")
    with pytest.raises(RuntimeError) as ei:
        validate_settings(s)
    msg = str(ei.value)
    assert "配置不合法，服务未启动" in msg
    assert "AES_KEY 必须是 16 字节" in msg and "SESSION_SECRET" in msg and "天枢凭证" in msg


def test_valid_test_settings_pass():
    validate_settings(_settings())  # 不抛即通过


def test_lifespan_rejects_prod_without_session_secret_when_family_enabled(monkeypatch, tmp_path):
    """端到端：prod + FAMILY_ENABLED=true + 空 SESSION_SECRET → lifespan 抛 RuntimeError，服务起不来。"""
    monkeypatch.setenv("TIANXU_ENV", "prod")
    monkeypatch.setenv("SESSION_SECRET", "")
    with pytest.raises(RuntimeError, match="SESSION_SECRET"):
        with TestClient(_boot_app(monkeypatch, tmp_path, family=True)):
            pass


def test_lifespan_accepts_prod_without_session_secret_when_family_disabled(monkeypatch, tmp_path):
    """端到端：prod + FAMILY_ENABLED=false + 空 SESSION_SECRET → 正常启动（现有部署不受影响）。"""
    monkeypatch.setenv("TIANXU_ENV", "prod")
    monkeypatch.setenv("SESSION_SECRET", "")
    with TestClient(_boot_app(monkeypatch, tmp_path, family=False)):
        pass


def test_lifespan_rejects_bad_aes_key_in_test_env(monkeypatch, tmp_path):
    """端到端：非 prod 但 AES_KEY 长度不对 → 同样拒绝启动。"""
    monkeypatch.setenv("AES_KEY", "k" * 20)
    with pytest.raises(RuntimeError, match="AES_KEY"):
        with TestClient(_boot_app(monkeypatch, tmp_path)):
            pass


def test_lifespan_warns_on_empty_session_secret_in_test_env(monkeypatch, tmp_path, caplog):
    """非 prod + FAMILY_ENABLED=true + 未配置 SESSION_SECRET → 可以启动，但记 warning。"""
    monkeypatch.setenv("SESSION_SECRET", "")
    with caplog.at_level(logging.WARNING, logger="edge"):
        with TestClient(_boot_app(monkeypatch, tmp_path, family=True)):
            pass
    assert any("SESSION_SECRET" in r.message for r in caplog.records)


def test_lifespan_no_session_warning_when_family_disabled(monkeypatch, tmp_path, caplog):
    """家庭业务关闭时不记 SESSION_SECRET warning（该项无关紧要，避免误导运维）。"""
    monkeypatch.setenv("SESSION_SECRET", "")
    with caplog.at_level(logging.WARNING, logger="edge"):
        with TestClient(_boot_app(monkeypatch, tmp_path, family=False)):
            pass
    assert not any("SESSION_SECRET" in r.message for r in caplog.records)


def test_lifespan_warns_on_placeholder_aes_key(monkeypatch, tmp_path, caplog):
    """AES_KEY 还是 .env.example 的占位值 → 可以启动，但记 warning。"""
    monkeypatch.setenv("AES_KEY", "change-me-key-16")
    with caplog.at_level(logging.WARNING, logger="edge"):
        with TestClient(_boot_app(monkeypatch, tmp_path)):
            pass
    assert any("AES_KEY" in r.message for r in caplog.records)


def _p256_key_pem() -> bytes:
    """生成一把即抛的 P-256 私钥（Apple .p8 同构：PKCS#8 PEM），只存在于测试进程内存。"""
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric import ec
    key = ec.generate_private_key(ec.SECP256R1())
    return key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                             serialization.NoEncryption())


def test_partial_apns_config_only_warns(monkeypatch, caplog):
    """APNs 四项只配了一部分 → 记 warning 点名缺失的变量，不拦启动（推送保持关闭）。"""
    for name in ("APNS_KEY_ID", "APNS_TEAM_ID", "APNS_PRIVATE_KEY_PATH", "APNS_TOPIC"):
        monkeypatch.delenv(name, raising=False)  # 清掉本机环境/.env 的同名变量，任何环境下结果稳定
    s = _settings(family_enabled=True, apns_key_id="KID123", apns_topic="com.example.app")
    with caplog.at_level(logging.WARNING, logger="edge"):
        validate_settings(s)  # 不抛即通过
    joined = "".join(r.getMessage() for r in caplog.records)
    assert "APNS_TEAM_ID" in joined and "APNS_PRIVATE_KEY_PATH" in joined


def test_complete_apns_with_unusable_key_refuses_to_start(tmp_path):
    """APNs 四项配齐但私钥文件不存在/无法解析 → 校验拒绝启动并给出命名原因（不再裸抛 FileNotFoundError）。"""
    s = _settings(family_enabled=True, apns_key_id="KID123", apns_team_id="TEAM",
                  apns_private_key_path=str(tmp_path / "no.p8"), apns_topic="com.example.app")
    with pytest.raises(RuntimeError) as ei:
        validate_settings(s)
    assert "APNs 私钥不可用（路径不存在或无法解析）" in str(ei.value)
    broken = tmp_path / "broken.p8"
    broken.write_text("not a pem", encoding="utf-8")
    s = _settings(family_enabled=True, apns_key_id="KID123", apns_team_id="TEAM",
                  apns_private_key_path=str(broken), apns_topic="com.example.app")
    with pytest.raises(RuntimeError) as ei:
        validate_settings(s)
    assert "APNs 私钥不可用（路径不存在或无法解析）" in str(ei.value)


def test_complete_apns_with_valid_p256_key_passes(tmp_path):
    """APNs 四项配齐 + 可解析的私钥（测试即抛的临时 P-256 密钥）→ 校验通过。"""
    key = tmp_path / "key.p8"
    key.write_bytes(_p256_key_pem())
    s = _settings(family_enabled=True, apns_key_id="KID123", apns_team_id="TEAM",
                  apns_private_key_path=str(key), apns_topic="com.example.app")
    validate_settings(s)  # 不抛即通过


def test_demo_family_code_shape(caplog):
    """DEMO_FAMILY_CODE 非 6 位数字 → 只警告不拦启动；恰好 6 位数字 → 无该警告。"""
    with caplog.at_level(logging.WARNING, logger="edge"):
        validate_settings(_settings(family_enabled=True, demo_family_code="12345"))
    assert any("DEMO_FAMILY_CODE" in r.getMessage() for r in caplog.records)
    # 文案必须如实：ensure() 有格式守卫，非法码不会创建演示家庭（不会留下无法加入的死数据）
    msg = next(r.getMessage() for r in caplog.records if "DEMO_FAMILY_CODE" in r.getMessage())
    assert "不会创建" in msg
    assert "仍会创建" not in msg
    caplog.clear()
    with caplog.at_level(logging.WARNING, logger="edge"):
        validate_settings(_settings(family_enabled=True, demo_family_code="123456"))
    assert not any("DEMO_FAMILY_CODE" in r.getMessage() for r in caplog.records)


# ---- TIANXU_ENV：读取时归一化（去空白、小写）；未知取值只警告 ----


def test_tianxu_env_value_is_normalized(monkeypatch):
    """读取时归一化：' Prod ' / ' prod ' → 'prod'，'TEST' → 'test'。"""
    monkeypatch.setenv("TIANXU_ENV", " Prod ")
    assert load_settings().tianxu_env == "prod"
    monkeypatch.setenv("TIANXU_ENV", "prod ")
    assert load_settings().tianxu_env == "prod"
    monkeypatch.setenv("TIANXU_ENV", "TEST")
    assert load_settings().tianxu_env == "test"


def test_tianxu_env_case_and_space_treated_as_prod(monkeypatch):
    """'Prod'、' prod ' 都按 prod 校验，不再绕过 prod 必填项。"""
    monkeypatch.setenv("SESSION_SECRET", "")
    monkeypatch.setenv("FAMILY_ENABLED", "true")
    for raw in (" Prod ", " prod ", "PROD\t"):
        monkeypatch.setenv("TIANXU_ENV", raw)
        with pytest.raises(RuntimeError) as ei:
            validate_settings(load_settings())
        assert "SESSION_SECRET" in str(ei.value)


def test_unknown_tianxu_env_only_warns(monkeypatch, caplog):
    """TIANXU_ENV=staging（非 test/prod）→ 记 warning 不拒启（向后兼容）。"""
    monkeypatch.setenv("TIANXU_ENV", "staging")
    with caplog.at_level(logging.WARNING, logger="edge"):
        validate_settings(_settings())  # 不抛即通过
    assert any("TIANXU_ENV" in r.getMessage() for r in caplog.records)


# ---- APPLE_JWKS_URL：prod 只认 Apple 官方地址；非 prod 可指向本地假签发方 ----


def _clear_host_env(monkeypatch):
    """清掉宿主环境/.env 可能带进 load_settings 的可选变量，守卫测试只依赖自身设置。"""
    for name in ("APNS_KEY_ID", "APNS_TEAM_ID", "APNS_PRIVATE_KEY_PATH", "APNS_TOPIC",
                 "APPLE_JWKS_URL", "DEMO_FAMILY_CODE"):
        monkeypatch.delenv(name, raising=False)
    monkeypatch.setenv("AES_KEY", "0123456789abcdef")
    monkeypatch.setenv("AES_IV", "abcdef0123456789")


def test_prod_with_non_apple_jwks_url_refuses_to_start(monkeypatch):
    """prod + FAMILY_ENABLED=true + 非官方 JWKS 地址 → 拒绝启动（开发旁路不允许进 prod）。"""
    monkeypatch.setenv("SESSION_SECRET", "s" * 40)
    s = _settings(tianxu_env="prod", family_enabled=True, tianxu_app_key="k", tianxu_app_secret="s",
                  apple_jwks_url="http://127.0.0.1:8099/.well-known/jwks.json")
    with pytest.raises(RuntimeError) as ei:
        validate_settings(s)
    assert "APPLE_JWKS_URL" in str(ei.value)


def test_prod_with_default_jwks_url_passes(monkeypatch):
    """prod + 默认官方地址 → 校验通过（显式清掉环境覆盖，验证默认即官方）。"""
    _clear_host_env(monkeypatch)
    monkeypatch.setenv("SESSION_SECRET", "s" * 40)
    validate_settings(_settings(tianxu_env="prod", family_enabled=True,
                                tianxu_app_key="k", tianxu_app_secret="s"))


def test_dev_jwks_url_override_allowed_outside_prod(monkeypatch):
    """test 环境 + 本地 http 地址 → 允许覆盖（模拟器联调旁路）。"""
    _clear_host_env(monkeypatch)
    monkeypatch.setenv("TIANXU_ENV", "test")
    monkeypatch.setenv("APPLE_JWKS_URL", "http://127.0.0.1:8099/.well-known/jwks.json")
    validate_settings(_settings())
    assert load_settings().apple_jwks_url == "http://127.0.0.1:8099/.well-known/jwks.json"


def test_jwks_url_without_http_scheme_refuses_to_start(monkeypatch):
    """非 prod + 非 http(s) 地址 → 同样拒绝启动。"""
    monkeypatch.setenv("APPLE_JWKS_URL", "file:///tmp/jwks.json")
    with pytest.raises(RuntimeError) as ei:
        validate_settings(_settings())
    assert "APPLE_JWKS_URL" in str(ei.value)


# ---- ZAIZHE_PRD_IDS：默认值 + 可覆盖 ----


def test_zaizhe_prd_ids_default():
    assert load_settings().zaizhe_prd_ids == ("4115211",)


def test_zaizhe_prd_ids_parses_list_and_trims(monkeypatch):
    monkeypatch.setenv("ZAIZHE_PRD_IDS", " 4115211 , 9999 ,")
    assert load_settings().zaizhe_prd_ids == ("4115211", "9999")


def encrypt(payload):
    from app.crypto import encrypt_to_b64
    return encrypt_to_b64(payload)
