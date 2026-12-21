"""联调工具：用与客户端相同的 Key/IV 加密请求，发往本 server 并打印解密后的响应。

用法:
    python scripts/make_request.py --url http://127.0.0.1:8000/api/v1/session/start --data '{}'
    PRD_ID=4115210 python scripts/make_request.py --url http://127.0.0.1:8000/api/v1/family/lookup --data '{"code":"000000"}'
    PRD_ID=4115210 python scripts/make_request.py --url http://127.0.0.1:8000/api/v1/family/bootstrap --token <会话令牌>

- 加密 Key/IV 取自环境变量 AES_KEY / AES_IV（仓库根目录有 .env 时自动加载）。
- prdId 从环境变量 PRD_ID 读取，默认 `4115205`（本 server 共用的产品线：4115205 / 4115206 /
  「在这儿吗」4115210），与 App spec.json integrations.edge.prdId 保持一致。
- 响应为 {"enc": ...} 包裹时自动解密（「在这儿吗」开启响应加密时），打印明文包络。
"""
import argparse
import json
import os
import sys
import urllib.error
import urllib.request
from pathlib import Path

# 把项目根目录加入 import 路径（导入 app.crypto 时会顺带加载 .env）
project_root = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(project_root))

from app.crypto import decrypt_b64, encrypt_to_b64  # noqa: E402

DEFAULT_PRD_ID = "4115205"  # 本产品线 prdId（另一产品线为 4115206，「在这儿吗」为 4115210）


def build_adhead(user_id: str | None = None, prd_id: str = "") -> dict:
    """构造天枢上报所需的 adheader（设备信息与渠道参数）。

    Args:
        user_id: 天枢登录（/api/v1/session/start）返回的数字 ID；登录接口本身不传。
        prd_id: 天枢产品 ID（从 adhead 透传给天枢；服务端按它识别产品线并决定是否加密响应）。
    """
    adhead = {
        "phone": "iPhone15,2", "model": "iPhone15,2", "sys": "17.0", "sysVersion": "17.0",
        "platform": "iOS", "phoneType": "iOS", "manufacturer": "Apple",
        "deviceId": "test-device-id", "prdId": prd_id, "currentChannel": 61,
        "appVersion": "1.0.0", "appVersionCode": 1, "version": "3.0.6.5", "versionCode": 3065,
        "packageName": os.getenv("BUNDLE_ID", "com.yourcompany.appname"),  # 与 App 的 Bundle ID 一致
        "phoneId": "00000000-0000-0000-0000-000000000000",
        "activityChannel": 0, "digitalUnionId": "none", "timestamp": "0",
    }
    if user_id is not None:
        adhead["userId"] = user_id  # 登录后的数字 userId（login 返回）
    return adhead


def decode_response(raw: str) -> dict:
    """服务端开启响应加密时返回 {"enc": ...}，这里还原成明文包络；否则原样解析。"""
    body = json.loads(raw)
    if isinstance(body, dict) and "enc" in body:
        return decrypt_b64(body["enc"])
    return body


def main(argv: list[str] | None = None) -> int:
    """命令行入口：解析参数、加密请求体、发送到目标接口并输出解密后的响应。"""
    ap = argparse.ArgumentParser(description="iOS→天枢 server 联调工具（多产品线共用）")
    ap.add_argument("--url", required=True,
                    help="目标接口 URL，如 http://127.0.0.1:8000/api/v1/session/start")
    ap.add_argument("--data", default="{}", help="data 字段的 JSON，默认 {}")
    ap.add_argument("--user-id", default=None, help="adheader.userId（天枢登录返回；登录接口不传）")
    ap.add_argument("--token", default=None, help="家庭业务会话令牌（/api/v1/family/session 返回）")
    ap.add_argument("--prd-id", default=None,
                    help="天枢产品 ID（默认取环境变量 PRD_ID，再回落 4115205）")
    args = ap.parse_args(argv)

    prd_id = (args.prd_id or os.getenv("PRD_ID", "")).strip() or DEFAULT_PRD_ID
    payload = {"data": json.loads(args.data)}
    if args.token:
        payload["token"] = args.token
    auth = encrypt_to_b64(build_adhead(args.user_id, prd_id))
    body = encrypt_to_b64(payload)

    req = urllib.request.Request(
        args.url, data=body.encode("utf-8"), method="POST",
        headers={"Content-Type": "application/json", "Authorization": auth})
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            print("HTTP", resp.status)
            print(json.dumps(decode_response(resp.read().decode("utf-8")), ensure_ascii=False, indent=2))
            return 0
    except urllib.error.HTTPError as e:
        print("HTTP", e.code, file=sys.stderr)
        print(e.read().decode("utf-8"), file=sys.stderr)
        return 1
    except urllib.error.URLError as e:
        print("连接失败:", e, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
