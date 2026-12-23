"""用户头像：上传（base64 JPEG/PNG 内嵌加密信封）→ 落盘 data/avatars/<key> → 经 StaticFiles 公开读。

设计要点：
- 不解析像素、不引入 Pillow：客户端已压到 ≤ AVATAR_MAX_BYTES，服务端只校验魔数 + 大小 +
  base64 合法性。图片处理在 iOS 端（UIGraphicsImageRenderer 缩到 512×512 JPEG q0.8）。
- key = <user_id>-<ts_ms>-<8 位随机 hex>：含用户 id 便于排查、随机段不可枚举；ts 兼作版本号
  （客户端拼 URL 带 ?v=<ts> 穿透 URLCache / CDN）。
- 换头像：先写新文件再删旧文件再更新库；三步任一失败不会留下「库指已删文件」的悬挂引用
  （先删旧再写新才会）。注销账号的物理文件由 jobs 清理（avatar_key 随 users 级联删后成孤儿）。
"""
import base64
import binascii
import os
import re
import secrets
from pathlib import Path
from typing import Optional, Tuple

from app.errors import CODE_BUSINESS_INVALID, FamilyError

AVATAR_MAX_BYTES = 400 * 1024        # 解码后上限（客户端压后约 80–200 KB，留足余量）
AVATAR_BASE64_MAX = (AVATAR_MAX_BYTES + 2) // 3 * 4 + 16   # base64 文本长度上限（含 padding）
AVATAR_DIR_NAME = "avatars"
_KEY_RE = re.compile(r"^\d{1,12}-\d{13}-[0-9a-f]{8}\.(jpg|png)$")

# 魔数：JPEG FFD8FF / PNG 89504E470D0A1A0A
_JPEG_MAGIC = b"\xff\xd8\xff"
_PNG_MAGIC = b"\x89PNG\r\n\x1a\n"


class AvatarStore:
    """头像文件存储（根目录 = settings.family_db_path 的同级 avatars/）。"""

    def __init__(self, data_dir: str):
        self.dir = Path(data_dir) / AVATAR_DIR_NAME
        self.dir.mkdir(parents=True, exist_ok=True)

    def decode(self, b64: str) -> Tuple[bytes, str]:
        """校验并解码 base64 图片。返回 (bytes, 扩展名)。非法抛 9023。"""
        text = "".join(b64.split())
        if not text:
            raise FamilyError(CODE_BUSINESS_INVALID, "头像数据为空")
        if text.startswith("data:"):   # 容忍 data URL 前缀
            _, _, text = text.partition(",")
        if len(text) > AVATAR_BASE64_MAX:
            raise FamilyError(CODE_BUSINESS_INVALID, "头像图片过大，请压缩后重试")
        try:
            raw = base64.b64decode(text, validate=True)
        except (binascii.Error, ValueError) as e:
            raise FamilyError(CODE_BUSINESS_INVALID, "头像数据不是合法的 base64") from e
        if len(raw) > AVATAR_MAX_BYTES:
            raise FamilyError(CODE_BUSINESS_INVALID, "头像图片过大，请压缩后重试")
        if raw.startswith(_JPEG_MAGIC):
            return raw, "jpg"
        if raw.startswith(_PNG_MAGIC):
            return raw, "png"
        raise FamilyError(CODE_BUSINESS_INVALID, "头像仅支持 JPG / PNG 图片")

    def write(self, user_id: int, now_ms: int, data: bytes, ext: str) -> str:
        """写入新文件，返回 key。"""
        key = f"{user_id}-{now_ms}-{secrets.token_hex(4)}.{ext}"
        tmp = self.dir / (key + ".tmp")
        tmp.write_bytes(data)
        os.replace(tmp, self.dir / key)   # 原子落盘：读者不会看到半截文件
        return key

    def delete(self, key: Optional[str]) -> None:
        """删除旧文件（key 非法或文件不存在时静默）。"""
        if not key or not _KEY_RE.match(key):
            return
        try:
            (self.dir / key).unlink()
        except FileNotFoundError:
            pass

    @staticmethod
    def version(key: str) -> str:
        """从 key 取时间戳版本（<uid>-<ts>-<rand>.ext → ts）；格式不符返回整串作兜底。"""
        parts = key.split("-")
        return parts[1] if len(parts) == 3 and parts[1].isdigit() else key
