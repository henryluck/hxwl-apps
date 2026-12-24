"""成员资料规则：默认昵称生成（user-code-v1）与系统头像分配（V4.12.2 增量）。

来源：增量开发包 03-开发资源/nickname-rule.json、family-rules.js（纯函数参考实现）。

昵称：「用户」+ 5 位 A–Z / 0–9（至少各 1 位，字符可重复），共 7 个字符。随机码只用于显示，
不得取自真实 UID / 电话 / 邀请码。家庭内按 nicknameKey（trim + NFKC + 小写）去重，
不同家庭可重名。每轮最多尝试 32 串，全部被占用 → NAME_RETRY_LIMIT 回滚。

头像：四类素材池（mother / father → parent；son / daughter → child），每类 3 张。建家或入家
成功时在同一事务内分配一次，同家庭内 avatarId 不重复；同类池耗尽或分类缺失时走文字占位
（avatarSource=placeholder，占位序号由服务端从本家庭空闲位分配并持久化）。换机、重登、改名
不重新抽取。
"""
import secrets
import unicodedata
from typing import Any, Callable, Optional

NICKNAME_RULE_VERSION = "user-code-v1"
NICKNAME_PREFIX = "用户"
NICKNAME_ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
NICKNAME_SUFFIX_LENGTH = 5
NICKNAME_MAX_ATTEMPTS = 32
NICKNAME_MAX_LEN = 10  # 用户手改上限（按用户感知字符计）

# 头像素材清单：与客户端 Resources/FamilyAvatars.xcassets 的 imageset 名一致
AVATAR_GROUPS = ("mother", "father", "son", "daughter")
GROUP_BY_ROLE = {"parent": ("mother", "father"), "child": ("son", "daughter")}
ROLE_BY_GROUP = {"mother": "parent", "father": "parent", "son": "child", "daughter": "child"}
AVATARS = {
    "mother": ("family_mother_01", "family_mother_02", "family_mother_03"),
    "father": ("family_father_01", "family_father_02", "family_father_03"),
    "son": ("family_son_01", "family_son_02", "family_son_03"),
    "daughter": ("family_daughter_01", "family_daughter_02", "family_daughter_03"),
}


class RuleError(Exception):
    """规则层错误：code 见类属性。调用方映射成 FamilyError 或回滚。"""
    INVALID_NAME = "INVALID_NAME"
    TOO_LONG = "TOO_LONG"
    NAME_TAKEN = "NAME_TAKEN"
    NAME_RULE_INVALID = "NAME_RULE_INVALID"
    NAME_RETRY_LIMIT = "NAME_RETRY_LIMIT"
    GROUP_UNKNOWN = "GROUP_UNKNOWN"
    GROUP_EXHAUSTED = "GROUP_EXHAUSTED"
    FAMILY_FULL = "FAMILY_FULL"

    def __init__(self, code: str, detail: str = ""):
        self.code = code
        self.detail = detail
        super().__init__(f"{code}: {detail}" if detail else code)


def _has_letter_and_digit(code: str) -> bool:
    return any(c.isalpha() for c in code) and any(c.isdigit() for c in code)


def name_key(value: Any) -> str:
    """昵称比较键：去首尾空白 → NFKC 标准化 → 小写。"""
    return unicodedata.normalize("NFKC", str(value or "").strip()).lower()


def visible_len(text: str) -> int:
    """按用户感知字符计数（字素簇近似：mark 类字符与前后 controlling 字符不单独计数）。"""
    n = 0
    for c in text:
        if unicodedata.category(c) in ("Mn", "Me", "Cf"):
            continue
        n += 1
    return n


def _is_valid_name(nickname: str) -> bool:
    if not nickname:
        return False
    # 拒绝控制符、换行、零宽与双向控制字符
    if any(unicodedata.category(c) in ("Cc", "Cf", "Zl", "Zp") for c in nickname):
        return False
    return any(unicodedata.category(c) not in ("Zs", "Cc", "Cf", "Mn", "Me") for c in nickname)


def validate_name(input_value: Any, taken_keys: set, reject_duplicate: bool = True) -> dict:
    """校验用户手改昵称；返回 {nickname, nicknameKey}。

    去首尾空白后 1–10 个可见字符；拒绝空白、仅不可见字符、控制符、换行；家庭内重名拒绝
    （按 nicknameKey 比较，大小写与全半角不敏感）。
    """
    if not isinstance(input_value, str):
        raise RuleError(RuleError.INVALID_NAME)
    nickname = input_value.strip()
    if not _is_valid_name(nickname):
        raise RuleError(RuleError.INVALID_NAME)
    if visible_len(nickname) > NICKNAME_MAX_LEN:
        raise RuleError(RuleError.TOO_LONG)
    key = name_key(nickname)
    if reject_duplicate and key in taken_keys:
        raise RuleError(RuleError.NAME_TAKEN)
    return {"nickname": nickname, "nicknameKey": key}


def next_name(taken_keys: set, rng: Optional[Callable[[], float]] = None) -> dict:
    """生成「用户A2D34」格式的家庭内不重名昵称。返回 {nickname, nicknameKey}。

    rng 为 [0,1) 均匀分布的可选随机源（测试注入；生产用 secrets）。
    """
    for _ in range(NICKNAME_MAX_ATTEMPTS):
        if rng is None:
            code = "".join(secrets.choice(NICKNAME_ALPHABET) for _ in range(NICKNAME_SUFFIX_LENGTH))
        else:
            code = "".join(NICKNAME_ALPHABET[int(rng() * len(NICKNAME_ALPHABET)) % len(NICKNAME_ALPHABET)]
                           for _ in range(NICKNAME_SUFFIX_LENGTH))
        if not _has_letter_and_digit(code):
            continue
        nickname = NICKNAME_PREFIX + code
        key = name_key(nickname)
        if key in taken_keys:
            continue
        return {"nickname": nickname, "nicknameKey": key}
    raise RuleError(RuleError.NAME_RETRY_LIMIT)


def pick_avatar(group: Optional[str], taken: set, rng: Optional[Callable[[], float]] = None) -> dict:
    """从同类池里排除已占用后等概率随机。返回 {avatarId, avatarGroup, avatarSource}。

    group 为 None / 非法 → GROUP_UNKNOWN；同类 3 张全被占 → GROUP_EXHAUSTED。
    调用方（families.assign_profile）决定是否走文字占位；这两个原因码不能被映射成
    「家庭已满」或「入家失败」。
    """
    pool = AVATARS.get(group or "", ())
    available = [a for a in pool if a not in taken]
    if not available:
        raise RuleError(RuleError.GROUP_UNKNOWN if not pool else RuleError.GROUP_EXHAUSTED)
    if rng is None:
        avatar_id = secrets.choice(available)
    else:
        avatar_id = available[int(rng() * len(available)) % len(available)]
    return {"avatarId": avatar_id, "avatarGroup": group, "avatarSource": "catalog"}


def placeholder_slot(active: list) -> int:
    """文字占位序号：本家庭 1–6 中首个未占用位。active 为 members 行（键为 SQL 列名 placeholder_slot）。"""
    used = {(m.get("placeholder_slot") if "placeholder_slot" in m else m.get("placeholderSlot")) or 0
            for m in active}
    for i in range(1, 7):
        if i not in used:
            return i
    return 0


def pick_avatar_with_fallback(group: Optional[str], taken: set, active: list,
                              rng: Optional[Callable[[], float]] = None) -> dict:
    """分配头像；分类缺失或同类池耗尽时走文字占位（产品裁定 2026-12-24）。"""
    try:
        return pick_avatar(group, taken, rng)
    except RuleError as e:
        if e.code in (RuleError.GROUP_UNKNOWN, RuleError.GROUP_EXHAUSTED):
            return {"avatarId": None, "avatarGroup": None, "avatarSource": "placeholder",
                    "placeholderSlot": placeholder_slot(active), "avatarReason": e.code}
    raise


def map_group(role: str, group: Optional[str]) -> Optional[str]:
    """校验 role 与 group 匹配（mother/father 只对应 parent，son/daughter 只对应 child）。

    不匹配或 group 为空 → None（由上层按 GROUP_UNKNOWN 走文字占位）。
    """
    if not group or group not in AVATAR_GROUPS:
        return None
    if ROLE_BY_GROUP[group] != role:
        return None
    return group
