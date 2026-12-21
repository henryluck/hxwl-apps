"""联调脚本：响应为 {"enc": ...} 时解密成明文包络，明文 JSON 原样解析。"""
import importlib.util
import json
from pathlib import Path

from app.crypto import encrypt_to_b64

_SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "make_request.py"


def _load():
    spec = importlib.util.spec_from_file_location("make_request", _SCRIPT)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def test_decode_response_unwraps_encrypted_envelope():
    envelope = {"ok": False, "code": 9023, "message": "邀请码无效，请核对后重试"}
    assert _load().decode_response(json.dumps({"enc": encrypt_to_b64(envelope)})) == envelope


def test_decode_response_passes_plain_json_through():
    assert _load().decode_response('{"ok": true, "code": 0, "message": "", "result": null}') == {
        "ok": True, "code": 0, "message": "", "result": None}
