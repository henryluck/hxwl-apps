"""测试 admin 运营配置路由：X-Admin-Token 鉴权、映射表整单校验、原子落盘 + 热重载联动。"""
import json
import pathlib
import tempfile

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.routers import admin, paywall


VALID_MAP = {
    "_comment": "测试映射表",
    "default_plan": "B",
    "plans": {
        "A": {"product_id": "com.hxwl.wxdh.weekly.offer"},
        "B": {"product_id": "com.hxwl.wxdh.weekly"},
    },
    "strategy_map": {"16642": "A", "16645": "B"},
}


@pytest.fixture()
def env(tmp_path, monkeypatch):
    """隔离环境：临时映射表路径 + 固定 ADMIN_TOKEN；同步隔离 paywall 模块状态。"""
    map_path = tmp_path / "paywall_strategy_map.json"
    monkeypatch.setattr(admin, "_MAP_PATH", map_path)
    monkeypatch.setattr(paywall, "_MAP_PATH", map_path)
    monkeypatch.setattr(paywall, "_map_cache", {})
    monkeypatch.setattr(paywall, "_map_mtime", -1.0)
    monkeypatch.setenv("ADMIN_TOKEN", "test-token-123")
    return map_path


def _client() -> TestClient:
    a = FastAPI()
    a.include_router(admin.router)
    return TestClient(a)


def _put(client, content, token="test-token-123", raw=None):
    body = raw if raw is not None else json.dumps({"content": content})
    return client.put("/api/v1/admin/paywall/map", content=body.encode(),
                      headers={"X-Admin-Token": token})


# ---------------------------------------------------------------- 鉴权

def test_no_token_configured_returns_404(env, monkeypatch):
    """未配置 ADMIN_TOKEN：接口一律 404，不暴露功能存在信号。"""
    monkeypatch.setenv("ADMIN_TOKEN", "")
    c = _client()
    assert c.get("/api/v1/admin/paywall/map").status_code == 404
    assert _put(c, "{}").status_code == 404


def test_wrong_token_returns_404(env):
    c = _client()
    assert c.get("/api/v1/admin/paywall/map",
                 headers={"X-Admin-Token": "wrong"}).status_code == 404
    assert _put(c, "{}", token="").status_code == 404


def test_correct_token_passes(env):
    c = _client()
    r = c.get("/api/v1/admin/paywall/map", headers={"X-Admin-Token": "test-token-123"})
    assert r.status_code == 200
    assert r.json()["ok"] is True


# ---------------------------------------------------------------- GET

def test_get_missing_file(env):
    """文件缺失：返回 exists=False + 空 content（编辑保存即创建）。"""
    c = _client()
    r = c.get("/api/v1/admin/paywall/map", headers={"X-Admin-Token": "test-token-123"})
    body = r.json()
    assert body["ok"] is True
    assert body["result"]["exists"] is False
    assert body["result"]["content"] == ""


def test_get_returns_raw_text(env):
    env.write_text(json.dumps(VALID_MAP, ensure_ascii=False), encoding="utf-8")
    c = _client()
    r = c.get("/api/v1/admin/paywall/map", headers={"X-Admin-Token": "test-token-123"})
    body = r.json()
    assert body["result"]["exists"] is True
    assert "16642" in body["result"]["content"]  # 原文回显


# ---------------------------------------------------------------- PUT 校验（非法整单拒绝）

def test_put_creates_file_and_normalizes(env):
    c = _client()
    r = _put(c, json.dumps(VALID_MAP, ensure_ascii=False))
    assert r.json()["ok"] is True
    saved = json.loads(env.read_text(encoding="utf-8"))
    assert saved["strategy_map"]["16642"] == "A"
    assert r.json()["result"] == {"strategy_ids": 2, "plans": 2}


def test_put_rejects_invalid_json(env):
    c = _client()
    r = _put(c, "{not json")
    assert r.json()["ok"] is False
    assert "JSON 解析失败" in r.json()["message"]
    assert not env.exists()  # 整单拒绝，不落盘


def test_put_rejects_missing_content(env):
    c = _client()
    r = _put(c, None, raw=json.dumps({"other": 1}))
    assert r.json()["ok"] is False


def test_put_rejects_non_object_top(env):
    c = _client()
    r = _put(c, "[1,2,3]")
    assert r.json()["ok"] is False
    assert "object" in r.json()["message"]


def test_put_rejects_unknown_top_key(env):
    m = dict(VALID_MAP, sneaky_key=1)
    r = _put(_client(), json.dumps(m, ensure_ascii=False))
    assert r.json()["ok"] is False
    assert "未知顶层字段" in r.json()["message"]


def test_put_rejects_empty_plans(env):
    m = dict(VALID_MAP, plans={})
    r = _put(_client(), json.dumps(m))
    assert r.json()["ok"] is False


def test_put_rejects_bad_plan_code(env):
    m = dict(VALID_MAP, plans={"X": {"product_id": "p"}})
    r = _put(_client(), json.dumps(m))
    assert r.json()["ok"] is False
    assert "A/B/C/D" in r.json()["message"]


def test_put_rejects_empty_product_id(env):
    m = json.loads(json.dumps(VALID_MAP))
    m["plans"]["B"]["product_id"] = "  "
    r = _put(_client(), json.dumps(m))
    assert r.json()["ok"] is False
    assert "product_id" in r.json()["message"]


def test_put_rejects_copy_non_string(env):
    m = json.loads(json.dumps(VALID_MAP))
    m["plans"]["A"]["copy"] = {"tag": 123}
    r = _put(_client(), json.dumps(m))
    assert r.json()["ok"] is False


def test_put_rejects_strategy_to_undefined_plan(env):
    m = dict(VALID_MAP, strategy_map={"16642": "D"})  # D 不在 plans
    r = _put(_client(), json.dumps(m))
    assert r.json()["ok"] is False
    assert "未定义套餐" in r.json()["message"]


def test_put_rejects_bad_default_plan(env):
    m = dict(VALID_MAP, default_plan="Z")
    r = _put(_client(), json.dumps(m))
    assert r.json()["ok"] is False


# ---------------------------------------------------------------- 热重载联动

def test_put_triggers_paywall_hot_reload(env):
    """保存后 paywall 路由立即读到新映射（_map_mtime 置 -1 强制重载）。"""
    paywall._map_cache.clear()
    paywall._map_mtime = -1.0
    c = _client()
    assert _put(c, json.dumps(VALID_MAP)).json()["ok"] is True
    loaded = paywall._load_map()
    assert loaded["strategy_map"]["16645"] == "B"
    assert loaded["default_plan"] == "B"


def test_put_preserves_non_ascii(env):
    """中文文案落盘不转义（ensure_ascii=False），编辑框回显可读。"""
    m = json.loads(json.dumps(VALID_MAP))
    m["plans"]["B"]["copy"] = {"card_title": "新人优惠首周"}
    c = _client()
    assert _put(c, json.dumps(m, ensure_ascii=False)).json()["ok"] is True
    raw = env.read_text(encoding="utf-8")
    assert "新人优惠首周" in raw  # 非 \\uXXXX 转义
