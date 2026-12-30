"""测试配置：为测试环境提供默认的凭证与加密密钥，避免因环境变量缺失而报错。"""
import os

# 测试环境默认提供占位凭证（避免测试因凭证缺失而报错）
os.environ.setdefault("TIANXU_APP_KEY", "test_key")
os.environ.setdefault("TIANXU_APP_SECRET", "test_secret")
os.environ.setdefault("TIANXU_ENV", "test")
os.environ.setdefault("AES_KEY", "7JkKJHW075iEdXbH")
os.environ.setdefault("AES_IV", "7JkKJHW075iEdXbH")
# LLM 对话测试默认值（覆盖本地 .env 的真实 Key，测试绝不外呼）
os.environ.setdefault("SILICONFLOW_API_KEY", "test_sk")
os.environ.setdefault("SILICONFLOW_MODEL", "Qwen/Qwen3.5-4B")
# 天枢 token 共享缓存测试隔离：置空（仅进程内缓存），需要验证共享行为的用例自行启用
os.environ["TOKEN_CACHE_PATH"] = ""
# Token provider 测试隔离：置空本地 .env 的真实配置，避免测试外呼真实 provider；
# 需要验证 provider 链路的用例自行 monkeypatch
os.environ["TOKEN_API_URL"] = ""
os.environ["TOKEN_API_KEY"] = ""
# 和风天气测试隔离：置空本地 .env 的真实配置（置空而非删除——load_dotenv 不覆盖已存在的变量），
# 「默认未配置」类用例不受影响；需要配置的用例自建 Settings
for _k in ("QWEATHER_KID", "QWEATHER_PROJECT_ID", "QWEATHER_API_HOST",
           "QWEATHER_PRIVATE_KEY_PATH"):
    os.environ[_k] = ""
# 「在这儿吗」家庭业务测试隔离：默认关闭（与生产默认一致），family 用例自行开启；
# 响应加密默认关闭：保持既有用例的明文断言，加密专项用例自行开启。
os.environ["FAMILY_ENABLED"] = "false"
os.environ["ENCRYPT_RESPONSES"] = "false"
# 本地 .env 若配了 SESSION_SECRET，load_dotenv 会在 import app.config 时把它灌回 os.environ，
# 而 validate_settings 是运行时实时读 os.getenv 的 —— 这里强制置空，需要配置的用例自行 setenv
os.environ["SESSION_SECRET"] = ""
# APNs 同理：pop 后 load_dotenv 会把本地 .env 的四项灌回来，而 validate_settings 在四项配齐时
# 要求 .p8 可读（本机 .env 指向 keys/AuthKey_*.p8，测试机常缺此文件）→ 整个 family_app
# fixture 启动失败。置空而非 pop：测试不推送，APNs 专项用例自建配置。
for _k in ("FAMILY_DB_PATH", "SESSION_TTL_DAYS", "APPLE_JWKS_URL",
           "APPLE_BUNDLE_ID", "DEMO_FAMILY_CODE", "ZAIZHE_PRD_IDS"):
    os.environ.pop(_k, None)
for _k in ("APNS_KEY_ID", "APNS_TEAM_ID", "APNS_PRIVATE_KEY_PATH", "APNS_TOPIC"):
    os.environ[_k] = ""

import time  # noqa: E402

import httpx  # noqa: E402
import pytest  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402


class FakeApple:
    """Apple identityToken 校验替身：预置 token → Apple sub 映射。"""
    def __init__(self):
        self.tokens = {}

    def verify(self, token):
        from app.errors import CODE_UNAUTHENTICATED, FamilyError
        if not isinstance(token, str) or token not in self.tokens:
            raise FamilyError(CODE_UNAUTHENTICATED, "Apple 登录凭证校验失败")
        return {"sub": self.tokens[token]}

    async def verify_async(self, token):
        return self.verify(token)


def _no_network_transport():
    """家庭业务测试用天枢替身：token provider 与业务接口都返回成功，绝不外呼。"""
    def handler(request: httpx.Request) -> httpx.Response:
        if request.url.path.endswith("/api/accesstoken"):
            return httpx.Response(200, json={"success": True, "code": 0, "msg": "ok", "data": {
                "accessToken": "TOK-TEST", "expiresIn": int(time.time() * 1000) + 86_400_000}})
        return httpx.Response(200, json={"success": True, "code": 0, "msg": "ok", "data": {}})
    return httpx.MockTransport(handler)


@pytest.fixture
async def db(tmp_path):
    """独立临时库（家庭业务服务层单测用）。"""
    from app.family.db import Database
    database = Database(str(tmp_path / "unit.db"))
    await database.open()
    yield database
    await database.close()


@pytest.fixture
def family_app(tmp_path, monkeypatch):
    """带家庭业务的完整应用（临时库 + 假 Apple 校验器 + 不外呼的天枢替身）。产出 (client, app)。"""
    import app.config as cfg
    from app.main import create_app
    monkeypatch.setenv("FAMILY_ENABLED", "true")
    monkeypatch.setenv("FAMILY_DB_PATH", str(tmp_path / "family.db"))
    monkeypatch.setenv("FEEDBACK_DB_PATH", str(tmp_path / "feedback.db"))
    monkeypatch.setenv("TOKEN_CACHE_PATH", "")
    monkeypatch.setenv("TOKEN_API_URL", "https://provider.example.com/api/accesstoken")
    monkeypatch.setenv("TOKEN_API_KEY", "provider-api-key")
    app = create_app(settings=cfg.load_settings(),
                     http_client=httpx.AsyncClient(transport=_no_network_transport()))
    with TestClient(app) as client:
        app.state.apple_verifier = FakeApple()
        yield client, app
