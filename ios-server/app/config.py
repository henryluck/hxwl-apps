import logging
import os
import re
import secrets
from dataclasses import dataclass
from pathlib import Path

from dotenv import load_dotenv

from app.family.auth import APPLE_JWKS_URL

# 只加载本项目根目录的 .env，不向上级目录查找：避免误用上级目录里其他项目的 .env
load_dotenv(Path(__file__).resolve().parent.parent / ".env")

logger = logging.getLogger("edge")

_DEFAULT_LLM_MODEL = "Qwen/Qwen3.5-4B"  # SiliconFlow 默认对话模型（默认值与白名单兜底共用，防单边漂移）

_CHAT_HISTORY_MODES = ("full", "current_only")  # 对话历史模式：全量携带 / 只发当前问题


def _parse_chat_history_mode(raw: str) -> str:
    """解析对话历史模式：full（默认，全量历史）/ current_only（只发当前问题）。

    非法值一律回落 full：拼错配置时保持既有行为（携带历史），不会意外丢上下文。

    Args:
        raw: CHAT_HISTORY_MODE 原始值

    Returns:
        合法模式字符串（full 或 current_only）
    """
    v = (raw or "").strip().lower()
    return v if v in _CHAT_HISTORY_MODES else "full"


def _parse_allowed_models(default_model: str, raw: str) -> tuple:
    """解析模型白名单：逗号分隔、剔除空白，并确保默认模型始终在白名单内。

    Args:
        default_model: 默认模型名（必须始终可用，作为客户端未指定时的回落值）
        raw: SILICONFLOW_ALLOWED_MODELS 原始值（逗号分隔模型名，可为空）

    Returns:
        模型名元组（顺序保持配置顺序，默认模型追加在末尾若未显式列入）
    """
    allowed = tuple(m.strip() for m in raw.split(",") if m.strip())  # 去空白项
    if default_model not in allowed:
        allowed = allowed + (default_model,)  # 默认模型兜底加入白名单
    return allowed


@dataclass(frozen=True)
class Settings:
    """应用配置数据类（不可变）"""
    tianxu_app_key: str  # 天枢 AppKey
    tianxu_app_secret: str  # 天枢 AppSecret
    tianxu_env: str  # 环境：test/prod
    server_host: str  # 服务器监听地址
    server_port: int  # 服务器监听端口
    aes_key: str  # AES 加密密钥（需 16 字节）
    aes_iv: str  # AES 加密 IV（需 16 字节）
    access_token_refresh_lead_sec: int  # AccessToken 提前刷新秒数（避免过期）
    token_force_refresh_sec: int  # 后台强制从 provider 拉取 token 的间隔（秒）；provider 实际作废旧 token 远早于 expiresIn
    tianxu_timeout_sec: float  # 天枢 API 请求超时秒数
    log_level: str  # 日志级别
    feedback_db_path: str  # 意见反馈 SQLite 数据库路径
    docs_enabled: bool  # 是否暴露 /docs /redoc /openapi.json（默认关：仅本地开发显式开启）
    siliconflow_api_key: str  # SiliconFlow API Key（服务端持有，绝不下发给客户端）
    siliconflow_base_url: str  # SiliconFlow OpenAI 兼容 API 基础 URL
    siliconflow_model: str  # 默认对话模型（客户端未指定时使用）
    siliconflow_allowed_models: tuple  # 允许客户端使用的模型白名单（始终包含默认模型）
    siliconflow_max_tokens: int  # 单次响应 token 上限（控制上游成本）
    siliconflow_enable_thinking: bool  # 思考模式开关（false=thinking disabled，直接出答案，首字节更快）
    llm_timeout_sec: float  # LLM 流式请求读超时（秒）
    rate_limit_per_minute: int  # 每设备每分钟对话上限（0=不限）
    rate_limit_per_day: int  # 每设备每日对话上限（0=不限）
    chat_history_mode: str  # 对话历史模式：full=全量携带历史 / current_only=只发当前问题
    token_cache_path: str  # 天枢 AccessToken 共享缓存文件路径（空=仅进程内缓存）
    qweather_kid: str  # 和风天气凭证 kid（JWT 头，控制台「凭证管理」获取）
    qweather_project_id: str  # 和风项目 ID（JWT sub）
    qweather_api_host: str  # 和风 API 主机（如 api.qweather.com；专属版为各自域名）
    qweather_private_key_path: str  # Ed25519 私钥 PEM 路径（服务端持有，绝不下发）
    token_api_url: str  # Token provider 地址（如 https://qnsjgj.juliangshuke.com/api/accesstoken）
    token_api_key: str  # 向 provider 拉取 token 的 X-API-Key 鉴权密钥（空=无法刷新）
    admin_token: str  # 运营配置页令牌（空=管理接口全部 404，功能关闭）
    # —— 「在这儿吗」家庭业务（FAMILY_ENABLED=false 时整块业务关闭，不影响其他产品线） ——
    family_enabled: bool  # 是否启用家庭业务（路由挂载、DB、定时任务、APNs）
    zaizhe_prd_ids: tuple  # 「在这儿吗」的天枢产品 prdId（命中的请求响应加密为 {"enc":...}；其他产品线明文）
    encrypt_responses: bool  # 是否加密响应体（在这儿吗：客户端与服务器请求和返回都要加密）
    family_db_path: str  # 家庭业务 SQLite 路径
    session_secret: str  # 会话 JWT 签名密钥（未配置时进程内随机，重启/多 worker 会话失效——生产必须配置）
    session_ttl_days: int  # 会话有效期（天）
    apple_bundle_id: str  # Apple 登录 identityToken 的 aud
    apple_jwks_url: str  # Apple 登录公钥集（JWKS）地址；仅非 prod 联调可覆盖，prod 必须是官方地址
    apns_key_id: str  # APNs Auth Key ID（四项 APNs 配置齐全才启用推送）
    apns_team_id: str
    apns_private_key_path: str  # .p8 私钥文件路径（服务端持有，不下发）
    apns_topic: str  # 推送 topic（App 的 Bundle ID）
    demo_family_code: str  # 演示家庭邀请码（空 = 不启用）

    @property
    def tianxu_base_url(self) -> str:
        """获取天枢 API 基础 URL（优先取环境变量覆盖；按环境回落到官方生产/测试地址）"""
        if self.tianxu_env == "prod":
            return os.getenv(
                "TIANXU_BASE_URL_PROD",
                "https://open-api.yingzhongshare.com")  # 生产环境
        return os.getenv(
            "TIANXU_BASE_URL_TEST",
            "https://open-test.yingzhongshare.com")  # 测试环境

    @property
    def has_credentials(self) -> bool:
        """检查是否已配置有效的天枢凭证（非空且非 TODO_ 开头）"""
        def ok(v: str) -> bool:
            return bool(v) and not v.startswith("TODO_")
        return ok(self.tianxu_app_key) and ok(self.tianxu_app_secret)

    @property
    def apns_enabled(self) -> bool:
        """APNs 四项配置是否齐全。"""
        return bool(self.apns_key_id and self.apns_team_id and self.apns_private_key_path
                    and self.apns_topic)


def load_settings() -> Settings:
    """从环境变量加载配置并返回 Settings 实例"""
    return Settings(
        tianxu_app_key=os.getenv("TIANXU_APP_KEY", ""),  # 从环境变量读取天枢 AppKey
        tianxu_app_secret=os.getenv("TIANXU_APP_SECRET", ""),  # 从环境变量读取天枢 AppSecret
        # 环境名读取时归一化（去空白、小写）：' Prod '/'prod ' 等写法同样按 prod 校验，不再绕过 prod 规则
        tianxu_env=os.getenv("TIANXU_ENV", "test").strip().lower(),
        server_host=os.getenv("SERVER_HOST", "0.0.0.0"),  # 服务器地址（默认监听所有网卡）
        server_port=int(os.getenv("SERVER_PORT", "8000")),  # 服务器端口（默认 8000）
        aes_key=os.getenv("AES_KEY", "CHANGE_ME_AES_KEY_16"),  # AES 密钥（16 字节占位默认值，生产环境必须从环境变量读取真实密钥）
        aes_iv=os.getenv("AES_IV", "CHANGE_ME_AES_IV_16"),  # AES IV（16 字节占位默认值，生产环境必须从环境变量读取真实 IV）
        # 12-31 17:00 起 provider 返回的 expiresIn 只剩 +5~60min（此前 +24h）；lead=600 会让 ≤10min 的 token
        # 一签发就判「无效」：_load_shared_token 恒 None、_token_valid 恒 False → 多 worker 共享失效、
        # 每次转发都打 provider。真正的刷新由 TOKEN_FORCE_REFRESH_SEC（5min）负责，lead 只需防发已过期 token。
        access_token_refresh_lead_sec=int(os.getenv("ACCESS_TOKEN_REFRESH_LEAD_SEC", "30")),  # Token 提前刷新时间（秒）
        # 12-31 实测：provider 返回的 expiresIn 是 24h 后的绝对时间，但旧 token 实际 1~20 分钟就被天枢判
        # 310002 过期。按 expiresIn 判断「缓存有效」会让后台刷新器形同虚设，故后台按固定间隔强制拉取。
        # 0 = 关闭强制刷新（退回仅按 expiresIn 判断）。
        token_force_refresh_sec=int(os.getenv("TOKEN_FORCE_REFRESH_SEC", "300")),  # 后台强制拉取间隔（秒）
        tianxu_timeout_sec=float(os.getenv("TIANXU_TIMEOUT_SEC", "10")),  # 天枢 API 超时（秒）
        log_level=os.getenv("LOG_LEVEL", "INFO"),  # 日志级别
        feedback_db_path=os.getenv("FEEDBACK_DB_PATH", "data/feedback.db"),  # 意见反馈 SQLite 路径
        # API 文档开关：默认 false（非本地运行一律屏蔽 /docs /redoc /openapi.json）
        docs_enabled=os.getenv("DOCS_ENABLED", "false").strip().lower() in ("1", "true", "yes", "on"),
        siliconflow_api_key=os.getenv("SILICONFLOW_API_KEY", ""),  # SiliconFlow API Key
        siliconflow_base_url=os.getenv("SILICONFLOW_BASE_URL", "https://api.siliconflow.cn/v1"),  # 官方地址
        siliconflow_model=os.getenv("SILICONFLOW_MODEL", _DEFAULT_LLM_MODEL),  # 默认模型
        siliconflow_allowed_models=_parse_allowed_models(
            os.getenv("SILICONFLOW_MODEL", _DEFAULT_LLM_MODEL),
            os.getenv("SILICONFLOW_ALLOWED_MODELS", "")),  # 模型白名单（逗号分隔）
        siliconflow_max_tokens=int(os.getenv("SILICONFLOW_MAX_TOKENS", "2048")),  # 单响应 token 上限
        # 推理模型（如 Qwen3 系）默认先输出思考链，既拖慢首字节又占 token 预算；
        # 本场景是短问答，默认关闭思考直接出答案（与客户端收敛到代理前的行为一致）
        siliconflow_enable_thinking=os.getenv("SILICONFLOW_ENABLE_THINKING", "false").strip().lower()
        in ("1", "true", "yes", "on"),
        llm_timeout_sec=float(os.getenv("LLM_TIMEOUT_SEC", "120")),  # LLM 流式读超时（秒）
        rate_limit_per_minute=int(os.getenv("RATE_LIMIT_PER_MIN", "10")),  # 每设备每分钟对话上限
        rate_limit_per_day=int(os.getenv("RATE_LIMIT_PER_DAY", "200")),  # 每设备每日对话上限
        chat_history_mode=_parse_chat_history_mode(os.getenv("CHAT_HISTORY_MODE", "full")),  # 对话历史模式
        # 天枢 token 共享缓存：多 worker 部署下所有 worker 共用同一 AccessToken（防止
        # 一家 refresh 使其他 worker 的 token 失效互踢）；空字符串=关闭共享（仅进程内）
        token_cache_path=os.getenv("TOKEN_CACHE_PATH", "data/.tianxu_token.json"),
        # 和风天气（四项缺任一 → /api/v1/forecast/* 降级 9011 天气服务未配置）
        qweather_kid=os.getenv("QWEATHER_KID", ""),  # 凭证 kid
        qweather_project_id=os.getenv("QWEATHER_PROJECT_ID", ""),  # 项目 ID
        qweather_api_host=os.getenv("QWEATHER_API_HOST", ""),  # API 主机
        qweather_private_key_path=os.getenv("QWEATHER_PRIVATE_KEY_PATH", ""),  # 私钥 PEM 路径
        # AccessToken 集中管理：本 server 作为消费方，从 provider 拉取 token，
        # 不再自己调天枢 refresh（避免多实例互踢 310002）。
        # provider 地址 + X-API-Key 两项缺任一 → get_access_token 抛 9002。
        token_api_url=os.getenv("TOKEN_API_URL", ""),  # provider 地址
        token_api_key=os.getenv("TOKEN_API_KEY", ""),  # 鉴权密钥
        # 运营配置页：空 = admin 接口全部 404（功能关闭）；配置后经 X-Admin-Token 头鉴权
        admin_token=os.getenv("ADMIN_TOKEN", ""),
        # —— 「在这儿吗」家庭业务 ——
        # 总开关：默认关闭。开启后挂载 family 路由、建库、跑定时任务、启 APNs；
        # 关闭时这些路径 404，其余产品线完全不受影响。生产开启前必须先配 SESSION_SECRET。
        family_enabled=os.getenv("FAMILY_ENABLED", "false").strip().lower() in ("1", "true", "yes", "on"),
        # 「在这儿吗」的天枢产品 prdId（逗号分隔可多个）：命中则响应加密为 {"enc": ...}
        zaizhe_prd_ids=tuple(p.strip() for p in os.getenv("ZAIZHE_PRD_IDS", "4115211").split(",") if p.strip()),
        encrypt_responses=os.getenv("ENCRYPT_RESPONSES", "true").strip().lower() in ("1", "true", "yes", "on"),
        family_db_path=os.getenv("FAMILY_DB_PATH", "data/zaizhe.db"),
        session_secret=os.getenv("SESSION_SECRET") or secrets.token_hex(32),
        session_ttl_days=int(os.getenv("SESSION_TTL_DAYS", "30")),
        apple_bundle_id=os.getenv("APPLE_BUNDLE_ID", "com.hxwl.zaizem"),
        # 留空视为未配置（回落官方地址）；只有显式写了非空值才算「覆盖」
        apple_jwks_url=os.getenv("APPLE_JWKS_URL", "").strip() or APPLE_JWKS_URL,
        apns_key_id=os.getenv("APNS_KEY_ID", ""),
        apns_team_id=os.getenv("APNS_TEAM_ID", ""),
        apns_private_key_path=os.getenv("APNS_PRIVATE_KEY_PATH", ""),
        apns_topic=os.getenv("APNS_TOPIC", ""),
        demo_family_code=os.getenv("DEMO_FAMILY_CODE", "").strip(),
    )


# 全局配置实例（启动时加载）
settings = load_settings()


def validate_settings(s: Settings) -> None:
    """启动配置校验：不合法直接拒绝启动（带原因逐条列出），提示级问题只记 warning。

    - AES_KEY/AES_IV 必须各能解出 16 字节（与 app/crypto.py 的转换同口径）；
    - TIANXU_ENV 读取时归一化（去空白、小写）；=prod 时必须显式配置 SESSION_SECRET（load_settings
      会把空值兜底成进程内随机值，多 worker 各自随机、令牌互不认账）与天枢凭证；
      取值不是 test/prod 只记 warning（按非 prod 处理），不拦启动；
    - APPLE_JWKS_URL：prod 只认 Apple 官方公钥地址（本地假签发方仅供非 prod 联调）；
      非 prod 允许覆盖，但必须是 http:// 或 https:// 开头的地址；
    - APNs 四项配置齐全时，私钥文件必须存在且能按 PEM 解析（否则拒绝启动）；
      只配了一部分则记 warning、推送保持关闭。
    """
    from app.crypto import CryptoError, _to_bytes  # 延迟导入：crypto 又 import 本模块的 settings

    problems = []
    for field, label in (("aes_key", "AES_KEY"), ("aes_iv", "AES_IV")):
        try:
            _to_bytes(field, getattr(s, field))
        except CryptoError:
            problems.append(f"{label} 必须是 16 字节")
    if s.tianxu_env == "prod":
        if not s.token_api_url and not s.has_credentials:
            problems.append("TIANXU_ENV=prod 时必须配置天枢凭证（TIANXU_APP_KEY/TIANXU_APP_SECRET 或 TOKEN_API_URL）")
        # 家庭业务开启时才要求会话密钥：多 worker 必须用同一把，否则令牌互不认账
        if s.family_enabled and not os.getenv("SESSION_SECRET", "").strip():
            problems.append("TIANXU_ENV=prod 且 FAMILY_ENABLED=true 时必须配置 SESSION_SECRET")
        if s.family_enabled and s.apple_jwks_url != APPLE_JWKS_URL:
            problems.append("TIANXU_ENV=prod 时 APPLE_JWKS_URL 必须是 Apple 官方公钥地址"
                            "（本地假签发方仅供非 prod 联调）")
    if s.apple_jwks_url and not s.apple_jwks_url.startswith(("http://", "https://")):
        problems.append("APPLE_JWKS_URL 必须以 http:// 或 https:// 开头（覆盖仅限非 prod 联调用）")
    apns_vars = (("APNS_KEY_ID", s.apns_key_id), ("APNS_TEAM_ID", s.apns_team_id),
                 ("APNS_PRIVATE_KEY_PATH", s.apns_private_key_path), ("APNS_TOPIC", s.apns_topic))
    configured = [name for name, value in apns_vars if value]
    if s.family_enabled and configured and len(configured) < len(apns_vars):
        missing = "、".join(name for name, value in apns_vars if not value)
        logger.warning("APNs 配置不完整（缺 %s）：本次启动不推送，其余功能照常", missing)
    if s.family_enabled and len(configured) == len(apns_vars):
        try:  # 四项配齐：私钥必须存在且能按 PEM 解析（Apple .p8即 P-256 私钥）；不记日志内容
            from cryptography.hazmat.primitives.serialization import load_pem_private_key
            load_pem_private_key(Path(s.apns_private_key_path).read_bytes(), password=None)
        except Exception:  # noqa: BLE001 — 路径不存在、权限、解析失败统一按不可用处理
            problems.append("APNs 私钥不可用（路径不存在或无法解析）")
    if problems:
        raise RuntimeError("配置不合法，服务未启动：\n- " + "\n- ".join(problems))
    # —— 以下只提醒，不拦启动 ——
    if s.tianxu_env not in ("test", "prod"):
        logger.warning("TIANXU_ENV 应为 test/prod，当前值不合法：%r（按非 prod 处理，"
                       "prod 专属校验未生效）", s.tianxu_env)
    if s.tianxu_env != "prod" and s.family_enabled and not os.getenv("SESSION_SECRET", "").strip():
        logger.warning("SESSION_SECRET 未配置：会话令牌用进程内随机密钥签发，重启/多 worker 后全部失效")
    if s.aes_key == "change-me-key-16":
        logger.warning("AES_KEY 仍是 .env.example 的占位值，正式环境必须更换")
    if s.family_enabled and s.demo_family_code and not re.fullmatch(r"[0-9]{6}", s.demo_family_code):
        logger.warning("DEMO_FAMILY_CODE 应为恰好 6 位数字，当前值不合法：演示家庭不会创建")
    if s.family_enabled and not s.zaizhe_prd_ids:
        logger.warning("ZAIZHE_PRD_IDS 为空：「在这儿吗」客户端的响应不会被加密，请确认客户端协议")
