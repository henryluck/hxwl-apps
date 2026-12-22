#!/usr/bin/env python3
"""本地假 Apple 签发方：模拟器联调 Sign in with Apple 用（仅限非 prod 服务端）。

模拟器没有 Apple ID、拿不到真实 identityToken。本脚本在 127.0.0.1 上提供与 Apple 同构的
JWKS 端点，并按同样的 claims 结构签发开发用 token；服务端只有把 `APPLE_JWKS_URL` 指向这里
（非 prod 才允许）才会信任这些 token，`TIANXU_ENV=prod` 配了非官方地址会拒绝启动。

用法（在仓库根目录）：

    # 终端 1：起本地 JWKS 服务（默认 127.0.0.1:8099；首次运行自动生成 .dev/apple_dev_key.pem）
    .venv/bin/python scripts/dev_apple_auth.py serve --port 8099
    # 按启动提示把下面一行写进 .env 后重启服务端：
    #   APPLE_JWKS_URL=http://127.0.0.1:8099/.well-known/jwks.json

    # 终端 2：给两个测试账号各签一个 identityToken（sub 自取，如父母/子女各一）
    .venv/bin/python scripts/dev_apple_auth.py mint sim-parent
    .venv/bin/python scripts/dev_apple_auth.py mint sim-child
    # token 只打印到 stdout 一行（可 $(...) 取用）；说明文字走 stderr。

    # App 侧：用 --dev-login <token> 启动参数带上 token（见 README「联调」）。

纯标准库 + 既有依赖（PyJWT/cryptography），不新增依赖；密钥存 .dev/（已在 .gitignore）。
"""
import argparse
import base64
import errno
import hashlib
import json
import os
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlparse

import jwt
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa

DEFAULT_PORT = 8099
DEFAULT_KEY_DIR = ".dev"  # 相对仓库根目录（联调命令都在根目录执行）
KEY_FILE = "apple_dev_key.pem"
DEFAULT_AUD = "com.hxwl.zaizem"
APPLE_ISSUER = "https://appleid.apple.com"
JWKS_PATH = "/.well-known/jwks.json"


def _b64url(raw: bytes) -> str:
    """JWK 的 base64url（无填充）。"""
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode("ascii")


def _int_to_bytes(n: int) -> bytes:
    """非负整数 → 最短大端字节串（JWK n/e 字段编码用）。"""
    return n.to_bytes((n.bit_length() + 7) // 8 or 1, "big")


def kid_for(public_key) -> str:
    """由 RSA 公钥的 (n, e) 派生稳定 kid：同一把钥匙重启后 JWKS 不变。"""
    numbers = public_key.public_numbers()
    raw = _int_to_bytes(numbers.n) + _int_to_bytes(numbers.e)
    return hashlib.sha256(raw).hexdigest()[:16]


def _ensure_owner_only(path: Path) -> None:
    """密钥文件只应属主可读写：发现组/其他可读就往 stderr 警告并尝试收紧；失败不静默，再补一行提醒。"""
    try:
        overly_wide = bool(os.stat(path).st_mode & 0o077)
    except OSError:
        return
    if not overly_wide:
        return
    print(f"[dev-apple-auth] 警告：{path} 权限过宽（组/其他用户可读），尝试收紧为 0600", file=sys.stderr)
    try:
        os.chmod(path, 0o600)
    except OSError as e:
        print(f"[dev-apple-auth] 警告：收紧失败（{e}）：请手动 chmod 600 {path}", file=sys.stderr)


def load_or_create_key(key_dir: str = DEFAULT_KEY_DIR):
    """加载（或首次生成）开发签名私钥（PKCS#8 PEM），返回 (私钥, kid)。

    新密钥用 os.open(O_CREAT, 0o600) 一步落盘：不存在「先 0644 落盘再 chmod」的宽权限窗口；
    已有密钥权限过宽时警告并尝试收紧（umask 只会删位不会加位，0600 不会被 umask 放宽）。
    """
    key_dir = Path(key_dir)
    key_dir.mkdir(parents=True, exist_ok=True)
    path = key_dir / KEY_FILE
    if path.exists():
        private_key = serialization.load_pem_private_key(path.read_bytes(), password=None)
        if not isinstance(private_key, rsa.RSAPrivateKey):
            # 2026-12-22 前生成的旧开发密钥是 EC/P-256（ES256）；Apple 实际为 RS256，
            # 旧密钥无法按 RSA 派生 kid，直接换新并提示（开发密钥可随时重签，无兼容负担）。
            print(f"[dev-apple-auth] 旧开发密钥为 EC（ES256），已按 Apple 实际形态（RS256）重新生成：{path}",
                  file=sys.stderr)
            path.unlink(missing_ok=True)
            private_key = None
    else:
        private_key = None
    if private_key is None:
        # RS256（RSA 2048）：与 Apple 官方 JWKS 当前形态一致（kty=RSA/alg=RS256），
        # 避免本地联调用 ES256 过、线上真实 token 却因算法不匹配失败。
        private_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        pem = private_key.private_bytes(serialization.Encoding.PEM,
                                        serialization.PrivateFormat.PKCS8,
                                        serialization.NoEncryption())
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "wb") as f:
            f.write(pem)
    _ensure_owner_only(path)
    return private_key, kid_for(private_key.public_key())


def _load_key_or_exit(key_dir: str, action: str):
    """load_or_create_key 的友好包装（mint 与 serve 共用）：密钥目录不可写/不可创建时
    输出一行中文原因与可执行的修法，以退出码 1 结束，不打印 traceback。

    action 是面向用户的动作名（"启动"/"mint"），拼进失败提示。
    """
    try:
        return load_or_create_key(key_dir)
    except OSError as e:
        advice = "换一个可写目录（--key-dir）或修正目录权限后重试"
        if isinstance(e, PermissionError) and e.filename and Path(e.filename).is_file():
            reason = f"密钥文件不可读（{e.strerror}）：{e.filename}"
            advice = "修正文件权限（如 chmod 600）或换一个密钥目录（--key-dir）后重试"
        elif isinstance(e, PermissionError):
            reason = f"密钥目录不可写（{e.strerror}）：{key_dir}"
        else:  # 路径是普通文件、父路径不是目录等：目录本身立不起来
            reason = f"密钥目录不可创建或不可写（{e.strerror or e}）：{key_dir}"
        print(f"[dev-apple-auth] {action}失败：{reason}", file=sys.stderr)
        print(f"[dev-apple-auth] {advice}", file=sys.stderr)
        raise SystemExit(1) from e


def public_jwks(private_key, kid: str) -> dict:
    """私钥 → JWKS 文档（PyJWT 的 PyJWKClient 可直接消费；形态同 Apple 官方：RSA/RS256）。"""
    numbers = private_key.public_key().public_numbers()
    return {"keys": [{
        "kty": "RSA",
        "kid": kid,
        "use": "sig",
        "alg": "RS256",
        "n": _b64url(_int_to_bytes(numbers.n)),
        "e": _b64url(_int_to_bytes(numbers.e)),
    }]}


def mint_token(private_key, kid: str, sub: str, aud: str = DEFAULT_AUD,
               ttl_sec: int = 3600) -> str:
    """签发开发用 identityToken（claims 与 Apple 真实 token 同构；ttl_sec 可为负造过期）。"""
    now = int(time.time())
    return jwt.encode(
        {"iss": APPLE_ISSUER, "aud": aud, "sub": sub, "iat": now, "exp": now + int(ttl_sec)},
        private_key, algorithm="RS256", headers={"typ": "JWT", "kid": kid})


class _JWKSHandler(BaseHTTPRequestHandler):
    """只读 JWKS 端点：GET /.well-known/jwks.json，其余 404；访问日志静默。"""

    def do_GET(self):
        if urlparse(self.path).path == JWKS_PATH:
            body = json.dumps(self.server.jwks).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        else:
            self.send_error(404)

    def log_message(self, fmt, *args):  # 联调输出只保留启动提示
        pass


class _JWKSServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(self, addr, jwks):
        self.jwks = jwks
        super().__init__(addr, _JWKSHandler)


def make_jwks_server(jwks: dict, addr=("127.0.0.1", DEFAULT_PORT)) -> _JWKSServer:
    """构造未启动的 JWKS 服务（serve 与测试共用；addr 端口 0 = 随机端口）。"""
    return _JWKSServer(addr, jwks)


def serve(key_dir: str = DEFAULT_KEY_DIR, port: int = DEFAULT_PORT) -> None:
    """起本地 JWKS 服务并打印要写进 .env 的那一行（说明走 stderr）。

    启动失败（密钥目录不可写、端口被占用等）：一行中文原因 + 建议，退出码 1，不裸 traceback。
    """
    try:
        key, kid = _load_key_or_exit(key_dir, "启动")  # 密钥目录问题：一行中文原因 + 退出码 1
        server = make_jwks_server(public_jwks(key, kid), ("127.0.0.1", port))
    except OSError as e:
        if e.errno == errno.EADDRINUSE:
            reason = f"端口 {port} 被占用"
            advice = f"换一个端口再试，例如 --port {port + 1}"
        else:
            reason = f"{e}"
            advice = "请检查端口后重试"
        print(f"[dev-apple-auth] 启动失败：{reason}", file=sys.stderr)
        print(f"[dev-apple-auth] {advice}", file=sys.stderr)
        raise SystemExit(1) from e
    url = f"http://127.0.0.1:{server.server_address[1]}{JWKS_PATH}"
    print(f"[dev-apple-auth] JWKS 服务已就绪：{url}", file=sys.stderr)
    print("[dev-apple-auth] 把下面一行写进 .env（仅本地联调；TIANXU_ENV=prod 配了会拒绝启动）：",
          file=sys.stderr)
    print(f"APPLE_JWKS_URL={url}", flush=True)  # stdout 重定向时也要立刻可见
    print("[dev-apple-auth] Ctrl+C 停止", file=sys.stderr)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="本地假 Apple 签发方（仅开发联调）")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_serve = sub.add_parser("serve", help="起本地 JWKS 服务")
    p_serve.add_argument("--port", type=int, default=DEFAULT_PORT)
    p_serve.add_argument("--key-dir", default=DEFAULT_KEY_DIR)

    p_mint = sub.add_parser("mint", help="签发开发用 identityToken（stdout 只输出 token 一行）")
    p_mint.add_argument("sub", help="开发者自取的用户标识（父母/子女各签一个）")
    p_mint.add_argument("--aud", default=DEFAULT_AUD)
    p_mint.add_argument("--ttl-sec", type=int, default=3600)
    p_mint.add_argument("--key-dir", default=DEFAULT_KEY_DIR)

    args = parser.parse_args(argv)
    if args.cmd == "serve":
        serve(args.key_dir, args.port)
    else:
        key, kid = _load_key_or_exit(args.key_dir, "mint")  # 目录不可写：一行中文提示 + 退出码 1
        print(mint_token(key, kid, args.sub, args.aud, args.ttl_sec))
    return 0


if __name__ == "__main__":
    sys.exit(main())
