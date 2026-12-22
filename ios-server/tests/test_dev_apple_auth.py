"""开发用假 Apple 签发方脚本：JWKS 文档、mint、以及 AppleVerifier 走真实 PyJWKClient 的端到端校验。

密钥全部运行时生成，只存在于 tmp_path 与测试进程内存；JWKS 服务起在 127.0.0.1 随机端口，不外呼。
"""
import importlib.util
import threading
from pathlib import Path

import pytest
from cryptography.hazmat.primitives.asymmetric import rsa

from app.errors import CODE_UNAUTHENTICATED, FamilyError
from app.family.auth import APPLE_ISSUER, AppleVerifier

_SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "dev_apple_auth.py"
AUD = "com.hxwl.zaizem"


def _load():
    """scripts/ 不是包：按文件位置加载脚本模块，复用其纯函数。"""
    spec = importlib.util.spec_from_file_location("dev_apple_auth", _SCRIPT)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


class _LocalJWKS:
    """测试内的本地 JWKS 服务（脚本同款 server；127.0.0.1、随机端口，用完即关）。"""

    def __init__(self, mod, key, kid):
        self._mod = mod
        self.server = mod.make_jwks_server(mod.public_jwks(key, kid), ("127.0.0.1", 0))
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    @property
    def url(self) -> str:
        host, port = self.server.server_address[:2]
        return f"http://{host}:{port}{self._mod.JWKS_PATH}"

    def close(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=5)


def test_jwks_document_shape(tmp_path):
    """JWKS 文档形态同 Apple 官方：kid/kty=RSA/alg=RS256/n/e（PyJWKClient 可直接消费）。"""
    mod = _load()
    key, kid = mod.load_or_create_key(str(tmp_path))
    entry = mod.public_jwks(key, kid)["keys"][0]
    assert entry["kid"] == kid
    assert entry["kty"] == "RSA" and entry["alg"] == "RS256"
    assert entry["n"] and entry["e"]


def test_kid_is_stable_across_reloads(tmp_path):
    """同一把钥匙（重复加载 PEM）派生的 kid 不变，重启服务后 JWKS 不换。"""
    mod = _load()
    _, kid1 = mod.load_or_create_key(str(tmp_path))
    _, kid2 = mod.load_or_create_key(str(tmp_path))
    assert kid1 == kid2


def test_minted_token_verifies_against_local_jwks(tmp_path):
    """端到端：脚本 serve 同款 JWKS 服务 + mint 的 token → AppleVerifier 校验通过拿到 sub。"""
    mod = _load()
    key, kid = mod.load_or_create_key(str(tmp_path))
    svc = _LocalJWKS(mod, key, kid)
    try:
        token = mod.mint_token(key, kid, "sim-parent-1", AUD, 3600)
        claims = AppleVerifier(AUD, jwks_url=svc.url).verify(token)
        assert claims["sub"] == "sim-parent-1"
        assert claims["iss"] == APPLE_ISSUER
        assert claims["aud"] == AUD
    finally:
        svc.close()


def test_token_signed_by_unknown_key_rejected(tmp_path):
    """kid 与 JWKS 一致但 token 由另一把钥匙签 → 9021。"""
    mod = _load()
    key, kid = mod.load_or_create_key(str(tmp_path))
    svc = _LocalJWKS(mod, key, kid)
    try:
        rogue = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        token = mod.mint_token(rogue, kid, "sim-rogue", AUD, 3600)
        with pytest.raises(FamilyError) as ei:
            AppleVerifier(AUD, jwks_url=svc.url).verify(token)
        assert ei.value.code == CODE_UNAUTHENTICATED
    finally:
        svc.close()


def test_expired_token_rejected(tmp_path):
    """过期的 mint token → 9021。"""
    mod = _load()
    key, kid = mod.load_or_create_key(str(tmp_path))
    svc = _LocalJWKS(mod, key, kid)
    try:
        token = mod.mint_token(key, kid, "sim-old", AUD, -60)
        with pytest.raises(FamilyError) as ei:
            AppleVerifier(AUD, jwks_url=svc.url).verify(token)
        assert ei.value.code == CODE_UNAUTHENTICATED
    finally:
        svc.close()


# ---- 健壮性：密钥文件权限、serve 的异常路径 ----


def test_created_key_file_is_owner_only(tmp_path):
    """新生成的密钥文件应为属主私享（组/其他无任何权限位）。"""
    mod = _load()
    mod.load_or_create_key(str(tmp_path))
    path = tmp_path / mod.KEY_FILE
    assert path.exists()
    assert not (path.stat().st_mode & 0o077)


def test_existing_wide_key_perms_warned_and_tightened(tmp_path, capsys):
    """加载已有但权限过宽的密钥 → stderr 警告并收紧到 0600。"""
    mod = _load()
    mod.load_or_create_key(str(tmp_path))
    path = tmp_path / mod.KEY_FILE
    path.chmod(0o664)
    mod.load_or_create_key(str(tmp_path))  # 再次加载：应警告并收紧
    assert not (path.stat().st_mode & 0o077)
    assert "权限过宽" in capsys.readouterr().err


def test_serve_exits_cleanly_when_port_taken(tmp_path, capsys):
    """端口被占用 → 一行中文原因 + 建议、退出码 1，不裸 traceback。"""
    mod = _load()
    key, kid = mod.load_or_create_key(str(tmp_path))
    blocker = mod.make_jwks_server(mod.public_jwks(key, kid), ("127.0.0.1", 0))
    port = blocker.server_address[1]
    try:
        with pytest.raises(SystemExit) as ei:
            mod.serve(str(tmp_path), port)
    finally:
        blocker.server_close()
    assert ei.value.code == 1
    assert "启动失败" in capsys.readouterr().err


def test_serve_exits_cleanly_when_key_dir_unwritable(tmp_path, capsys):
    """密钥目录不可写 → 一行中文原因 + 建议、退出码 1，不裸 traceback。"""
    mod = _load()
    ro = tmp_path / "ro"
    ro.mkdir()
    ro.chmod(0o500)
    try:
        with pytest.raises(SystemExit) as ei:
            mod.serve(str(ro), 0)
    finally:
        ro.chmod(0o700)
    assert ei.value.code == 1
    assert "启动失败" in capsys.readouterr().err


def test_mint_friendly_error_when_key_dir_is_a_file(tmp_path, capsys):
    """mint 的 --key-dir 指向普通文件（必然不可作目录用）→ 一行中文原因 + 建议、
    退出码 1，不裸 traceback；serve 共用同一加载函数，行为一致。"""
    mod = _load()
    blocker = tmp_path / "occupied"
    blocker.write_text("not a directory", encoding="utf-8")
    with pytest.raises(SystemExit) as ei:
        mod.main(["mint", "sim-x", "--key-dir", str(blocker)])
    assert ei.value.code == 1
    err = capsys.readouterr().err
    assert "密钥目录" in err
    assert "--key-dir" in err
    assert "Traceback" not in err


def test_mint_friendly_error_when_key_file_unreadable(tmp_path, capsys):
    """密钥文件本身不可读（000 权限）→ 提示指向密钥文件（而非误导成目录不可写）、退出码 1。"""
    mod = _load()
    mod.load_or_create_key(str(tmp_path))
    path = tmp_path / mod.KEY_FILE
    path.chmod(0o000)
    try:
        with pytest.raises(SystemExit) as ei:
            mod.main(["mint", "sim-x", "--key-dir", str(tmp_path)])
    finally:
        path.chmod(0o600)  # 还原权限，便于 tmp 目录清理
    assert ei.value.code == 1
    err = capsys.readouterr().err
    assert "密钥文件" in err
    assert "Traceback" not in err
