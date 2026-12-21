"""响应加密：仅「在这儿吗」（ZAIZHE_PRD_IDS 内的 prdId）且 ENCRYPT_RESPONSES=true 时，
/api/v1 响应为 {"enc": ...}；其他产品线或关闭时为明文包络。"""
import logging
import time

import httpx
from fastapi.testclient import TestClient

import app.config as cfg
from app.crypto import decrypt_b64, encrypt_to_b64
from app.main import create_app

ZAIZHE_PRD_ID = "4115210"  # 「在这儿吗」
OTHER_PRD_ID = "4115206"   # 智能卫星导航（共用本 server 的另一产品线）


def _app(monkeypatch, enabled: str):
    monkeypatch.setenv("ENCRYPT_RESPONSES", enabled)
    # conftest 置空了 TOKEN_API_URL（不配置时 token 刷新在发 HTTP 前就失败），
    # 这里与 test_main.py 同一模式：让 token provider 与业务请求都走 MockTransport
    monkeypatch.setenv("TOKEN_API_URL", "https://provider.example.com/api/accesstoken")
    monkeypatch.setenv("TOKEN_API_KEY", "provider-api-key")

    def handler(request: httpx.Request) -> httpx.Response:
        if request.url.path == "/api/accesstoken":
            return httpx.Response(200, json={"success": True, "code": 0, "data": {
                "accessToken": "TOK", "expiresIn": int(time.time() * 1000) + 86400000}})
        return httpx.Response(200, json={"success": True, "code": 0, "data": {"u": 1}})

    return create_app(settings=cfg.load_settings(),
                      http_client=httpx.AsyncClient(transport=httpx.MockTransport(handler)))


def _post(client, path="/api/v1/session/start", prd_id=ZAIZHE_PRD_ID, adhead=None):
    head = adhead if adhead is not None else {"deviceId": "d", "prdId": prd_id}
    return client.post(path, content=encrypt_to_b64({"data": {}}),
                       headers={"Authorization": encrypt_to_b64(head),
                                "Content-Type": "application/json"})


def test_zaizhe_response_is_encrypted_when_enabled(monkeypatch):
    client = TestClient(_app(monkeypatch, "true"))
    r = _post(client)
    assert r.status_code == 200
    assert set(r.json()) == {"enc"}
    assert decrypt_b64(r.json()["enc"]) == {"ok": True, "code": 0, "message": "", "result": {"u": 1}}


def test_other_product_response_stays_plaintext(monkeypatch):
    """另外两个产品线（prdId 不在 ZAIZHE_PRD_IDS 内）即使全局开着加密也保持明文。"""
    client = TestClient(_app(monkeypatch, "true"))
    r = _post(client, prd_id=OTHER_PRD_ID)
    assert r.json() == {"ok": True, "code": 0, "message": "", "result": {"u": 1}}


def test_no_prd_id_response_stays_plaintext(monkeypatch):
    """没带 prdId 的请求（会被 9004 拦截）保持明文，客户端能直接看到错误码。"""
    client = TestClient(_app(monkeypatch, "true"))
    r = _post(client, adhead={"deviceId": "d"})
    assert r.json()["code"] == 9004
    assert "enc" not in r.json()


def test_zaizhe_error_envelope_is_encrypted_too(monkeypatch):
    """adhead 解不出（无法识别产品）时返回明文 9001：客户端能直接定位问题。"""
    client = TestClient(_app(monkeypatch, "true"))
    r = client.post("/api/v1/session/start", content="!!!not ciphertext!!!",
                    headers={"Authorization": encrypt_to_b64({"deviceId": "d", "prdId": ZAIZHE_PRD_ID}),
                             "Content-Type": "application/json"})
    assert set(r.json()) == {"enc"}
    assert decrypt_b64(r.json()["enc"])["code"] == 9001


def test_undecodable_adhead_error_stays_plaintext(monkeypatch):
    client = TestClient(_app(monkeypatch, "true"))
    r = client.post("/api/v1/session/start", content="!!!not ciphertext!!!",
                    headers={"Authorization": "!!!bad!!!", "Content-Type": "application/json"})
    assert r.json()["code"] == 9001


def test_response_is_plaintext_when_disabled(monkeypatch):
    client = TestClient(_app(monkeypatch, "false"))
    assert _post(client).json() == {"ok": True, "code": 0, "message": "", "result": {"u": 1}}


def test_encryption_off_when_zaizhe_prd_ids_empty(monkeypatch):
    """ZAIZHE_PRD_IDS 显式置空 = 加密功能关闭（兜底开关）。"""
    monkeypatch.setenv("ZAIZHE_PRD_IDS", "")
    client = TestClient(_app(monkeypatch, "true"))
    assert _post(client).json()["ok"] is True


def test_sensitive_response_body_not_logged(monkeypatch, caplog):
    """关闭加密时，家庭业务接口的响应体也不进日志。"""
    app = _app(monkeypatch, "false")

    # /api/v1/sos/get 已是真实路由（create_app 里注册、依赖 family_db），这里改用同前缀下
    # 不存在的路径探测：仍在敏感前缀内，验证的同样是家庭业务响应体的日志脱敏
    @app.post("/api/v1/sos/logcheck")
    async def get_sos():
        return {"ok": True, "code": 0, "message": "", "result": {"lat": 31.23}}

    # create_app 末尾挂载的 StaticFiles("/") 会先于其后动态注册的路由匹配（POST 拿到 405），
    # 把新路由移到 mount 之前才能真正执行，验证的是真实业务响应的日志脱敏
    app.router.routes.insert(-1, app.router.routes.pop())

    client = TestClient(app)
    with caplog.at_level(logging.INFO, logger="edge"):
        resp = client.post("/api/v1/sos/logcheck", content=encrypt_to_b64({"data": {}}),
                           headers={"Content-Type": "application/json"})
    assert resp.status_code == 200  # 断言路由真的执行了，上面的脱敏检查才不是空转
    assert "31.23" not in caplog.text
    assert "/api/v1/sos/logcheck" in caplog.text
