"""测试请求解析依赖：验证请求头与请求体的解密、IP提取、空body处理及data数组透传。"""
import logging
import time

from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.crypto import encrypt_to_b64
from app.deps import ParsedRequest, parse_request


def _app():
    """构造带有parse_request依赖的测试FastAPI应用。"""
    app = FastAPI()

    @app.post("/probe")
    async def probe(parsed: ParsedRequest = Depends_parse()):
        return {"adhead": parsed.adhead, "data": parsed.data, "ip": parsed.client_ip}

    return app


def Depends_parse():
    """FastAPI依赖注入工厂：返回parse_request依赖。"""
    from fastapi import Depends
    return Depends(parse_request)


def test_parse_decrypts_header_and_body():
    """验证parse_request能正确解密请求头与请求体，并提取客户端IP。"""
    adhead = {"deviceId": "dev1", "platform": "android"}
    body = encrypt_to_b64({"data": {"commodityId": "c1", "commoditNum": "1"}})
    client = TestClient(_app())
    r = client.post("/probe", content=body,
                    headers={"Authorization": encrypt_to_b64(adhead),
                             "Content-Type": "application/json",
                             "X-Forwarded-For": "203.0.113.7, 10.0.0.1"})
    assert r.status_code == 200
    body_json = r.json()
    assert body_json["adhead"] == adhead
    assert body_json["data"] == {"commodityId": "c1", "commoditNum": "1"}
    assert body_json["ip"] == "203.0.113.7"


def test_parse_empty_body_yields_empty_data():
    """验证空请求体会被解析为空data字典。"""
    client = TestClient(_app())
    r = client.post("/probe", content="",
                    headers={"Authorization": encrypt_to_b64({"deviceId": "d"}),
                             "Content-Type": "application/json"})
    assert r.status_code == 200
    assert r.json()["data"] == {}


def test_parse_list_data_passthrough():
    """验证data为数组时能正确透传。"""
    client = TestClient(_app())
    body = encrypt_to_b64({"data": [{"key": "digital_union_id", "val": "DU1"}]})
    r = client.post("/probe", content=body,
                    headers={"Authorization": encrypt_to_b64({}),
                             "Content-Type": "application/json"})
    assert r.json()["data"] == [{"key": "digital_union_id", "val": "DU1"}]


def test_parse_extracts_session_token():
    """请求体带 token 时解析到 ParsedRequest.token；不带时为空串。"""
    app = FastAPI()

    @app.post("/probe-token")
    async def probe(parsed: ParsedRequest = Depends_parse()):
        return {"token": parsed.token}

    client = TestClient(app)
    body = encrypt_to_b64({"data": {"a": 1}, "token": "sess-123"})
    r = client.post("/probe-token", content=body, headers={"Content-Type": "application/json"})
    assert r.json()["token"] == "sess-123"
    body = encrypt_to_b64({"data": {"a": 1}})
    r = client.post("/probe-token", content=body, headers={"Content-Type": "application/json"})
    assert r.json()["token"] == ""


def test_sensitive_path_does_not_log_params(caplog):
    """家庭业务接口的请求参数（位置、电话）不得进入日志。"""
    import logging

    app = FastAPI()

    @app.post("/api/v1/location/report")
    async def report(parsed: ParsedRequest = Depends_parse()):
        return {"ok": True}

    client = TestClient(app)
    body = encrypt_to_b64({"data": {"points": [{"lat": 31.2, "lng": 121.4}]}})
    with caplog.at_level(logging.INFO, logger="edge"):
        client.post("/api/v1/location/report", content=body, headers={"Content-Type": "application/json"})
    assert "31.2" not in caplog.text
    assert "/api/v1/location/report" in caplog.text


def test_feed_and_activity_paths_are_sensitive(caplog):
    """动态与统计接口属于家庭业务敏感路径：入参和响应体同样不进日志。"""
    app = FastAPI()

    @app.post("/api/v1/feed/list")
    async def feed_list(parsed: ParsedRequest = Depends_parse()):
        return {"ok": True}

    @app.post("/api/v1/activity/stats")
    async def stats(parsed: ParsedRequest = Depends_parse()):
        return {"ok": True}

    @app.post("/api/v1/activity/history")
    async def history(parsed: ParsedRequest = Depends_parse()):
        return {"ok": True}

    client = TestClient(app)
    with caplog.at_level(logging.INFO, logger="edge"):
        client.post("/api/v1/feed/list", content=encrypt_to_b64({"data": {"limit": 3}}),
                    headers={"Content-Type": "application/json"})
        client.post("/api/v1/activity/stats", content=encrypt_to_b64({"data": {"userId": 2}}),
                    headers={"Content-Type": "application/json"})
        client.post("/api/v1/activity/history", content=encrypt_to_b64({"data": {"types": ["place"]}}),
                    headers={"Content-Type": "application/json"})
    assert "limit" not in caplog.text and "userId" not in caplog.text and "place" not in caplog.text
    for path in ("/api/v1/feed/list", "/api/v1/activity/stats", "/api/v1/activity/history"):
        assert path in caplog.text
