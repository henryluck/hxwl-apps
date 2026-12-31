import asyncio
import json
import logging
import time
import uuid
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Optional

import httpx
from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse, Response
from fastapi.staticfiles import StaticFiles

from app.config import Settings, settings as default_settings, validate_settings
from app.crypto import CryptoError, decrypt_b64, encrypt_to_b64
from app.deps import is_sensitive_path
from app.errors import CODE_DECRYPT_FAILED, CODE_INTERNAL, FamilyError, error_response
from app.ratelimit import SlidingWindowLimiter
from app.qweather import QWeatherClient
from app.routers import (account, admin, attribution, chat, feedback, geo,
                         iap, paywall, statistics, weather)
from app.siliconflow import SiliconFlowClient
from app.storage import init_db
from app.tianxu import TianxuClient, TianxuError

logger = logging.getLogger("edge")


@asynccontextmanager
async def lifespan(app: FastAPI):
    """应用生命周期管理：启动时创建 HTTP 客户端和天枢客户端，关闭时清理资源"""
    # 先校验配置：坏配置（AES 长度不对、prod 缺关键项）在初始化任何资源前直接拒绝启动
    validate_settings(app.state.settings)
    # 测试通过 create_app(http_client=...) 注入客户端时不覆盖：注入的替身在 lifespan 之后必须仍然生效
    injected = getattr(app.state, "http", None) is not None
    if not injected:
        app.state.http = httpx.AsyncClient(timeout=app.state.settings.tianxu_timeout_sec)
        app.state.tianxu = TianxuClient(app.state.http, app.state.settings)
        app.state.siliconflow = SiliconFlowClient(app.state.http, app.state.settings)
        app.state.qweather = QWeatherClient(app.state.http, app.state.settings)
    # 意见反馈：本地 SQLite，启动时建库建表
    app.state.feedback_db_path = app.state.settings.feedback_db_path
    await init_db(app.state.settings.feedback_db_path)
    # 「在这儿吗」家庭业务：FAMILY_ENABLED=true 才初始化（默认关闭，对其他产品线零变化）
    app.state.family_db = None
    app.state.apple_verifier = None
    app.state.apns, app.state.apns_http = None, None
    app.state.jobs_task = None
    if app.state.settings.family_enabled:
        from app.family.apns import APNsClient
        from app.family.auth import AppleVerifier
        from app.family.db import Database
        from app.family import demo_family, jobs, notify
        from app.family.timeutil import now_ms

        # 家庭业务库：SQLite（WAL），启动时执行迁移
        app.state.family_db = Database(app.state.settings.family_db_path)
        await app.state.family_db.open()
        # Apple 登录校验器（按配置的 bundle id；JWKS 地址非 prod 可指向本地假签发方）
        app.state.apple_verifier = AppleVerifier(app.state.settings.apple_bundle_id,
                                                 jwks_url=app.state.settings.apple_jwks_url)
        # 定时任务（久未出门检查、清理过期数据）
        app.state.jobs_stop = asyncio.Event()
        app.state.jobs_task = asyncio.create_task(
            jobs.run_forever(app.state.family_db, f"worker-{uuid.uuid4().hex[:8]}", app.state.jobs_stop,
                             notify.dispatcher(app.state)))
        # APNs 直连：四项配置齐全才启用；未配置时 app.state.apns 为 None，推送为空操作。
        # 2026-12-26（测试表 row=31 根因）：此前未配置时**静默**降级——客户端 willPresent
        # 改了几轮都「验证不通过」，真因是从未有推送发出。这里显式告警，并把缺失项打全。
        if app.state.settings.apns_enabled:
            app.state.apns_http = httpx.AsyncClient(http2=True)
            app.state.apns = APNsClient(
                app.state.apns_http, app.state.settings.apns_key_id, app.state.settings.apns_team_id,
                Path(app.state.settings.apns_private_key_path).read_text(), app.state.settings.apns_topic)
        else:
            s = app.state.settings
            missing = [name for name, value in (
                ("APNS_KEY_ID", s.apns_key_id), ("APNS_TEAM_ID", s.apns_team_id),
                ("APNS_PRIVATE_KEY_PATH", s.apns_private_key_path),
                ("APNS_TOPIC", s.apns_topic)) if not value]
            logger.warning(
                "APNs NOT configured (missing: %s) — all push notifications are silently "
                "dropped; clients will never receive sounds/banners for messages/SOS. "
                "Create an APNs key at developer.apple.com (Keys, enable APNs) and set the "
                "four APNS_* env vars, then redeploy.", ", ".join(missing) or "unknown")
        # 演示家庭（配置了 DEMO_FAMILY_CODE 才启用）
        await demo_family.ensure(app.state.family_db, app.state.settings.demo_family_code, now_ms())
    logger.info("edge started: env=%s base=%s docs=%s family=%s",
                app.state.settings.tianxu_env, app.state.settings.tianxu_base_url,
                "on" if app.state.settings.docs_enabled else "off",
                "on" if app.state.settings.family_enabled else "off")

    # AccessToken 集中管理：本 server 作为消费方，后台每 token_force_refresh_sec（默认 5 分钟）
    # **强制**从 provider 拉取新 token。不能用 get_access_token()：它按 provider 返回的 expiresIn
    # （24h 后的绝对时间）判断缓存有效，而实测旧 token 1~20 分钟就被天枢判 310002 过期，
    # 用它后台永远不会真正刷新（12-31 日志证实：刷新只发生在 310002 重试时）。
    # 多 worker 下 force_refresh 走 flock 单飞：同一轮只有一个 worker 打 provider，其余直接采用新 token。
    token_task = None
    interval = app.state.settings.token_force_refresh_sec
    if interval > 0:
        token_task = asyncio.create_task(_token_refresher(app.state.tianxu, interval))
        logger.info("token refresher: started interval=%ss", interval)
    else:
        logger.info("token refresher: disabled (TOKEN_FORCE_REFRESH_SEC<=0)")

    yield

    # 停止后台刷新任务
    if token_task is not None:
        token_task.cancel()
        try:
            await token_task
        except asyncio.CancelledError:
            pass
    if not injected:
        await app.state.http.aclose()
    if app.state.jobs_task is not None:
        app.state.jobs_stop.set()
        await app.state.jobs_task
    if app.state.family_db is not None:
        await app.state.family_db.close()
    if app.state.apns_http is not None:
        await app.state.apns_http.aclose()


async def _token_refresher(tianxu: TianxuClient, interval_sec: int) -> None:
    """后台定时**强制**从 provider 拉取天枢 AccessToken（每 interval_sec 一次，无视缓存 expiresIn）。

    启动后先等一个间隔再刷（启动时 get_access_token 会按需拉取，无需立刻再打 provider）。
    失败不退出：日志告警后继续等下一轮（provider 不可达恢复后自动恢复）。
    """
    while True:
        await asyncio.sleep(interval_sec)
        try:
            await tianxu.force_refresh()
        except TianxuError as e:
            logger.warning("token refresher: failed code=%s msg=%s", e.code, e.msg)
        except Exception as e:  # noqa: BLE001
            logger.warning("token refresher: unexpected %s", e)


def create_app(settings: Optional[Settings] = None,
               http_client: Optional[httpx.AsyncClient] = None) -> FastAPI:
    """创建 FastAPI 应用实例，配置异常处理器和路由挂载"""
    s = settings or default_settings
    # API 文档默认屏蔽（DOCS_ENABLED=true 才暴露）：非本地运行不泄漏接口结构，与 Nginx 层 404 形成双重防护
    app = FastAPI(
        title="Edge API",
        lifespan=lifespan,
        docs_url="/docs" if s.docs_enabled else None,
        redoc_url="/redoc" if s.docs_enabled else None,
        openapi_url="/openapi.json" if s.docs_enabled else None,
    )
    app.state.settings = s
    # AI 对话限流器（内存滑动窗：deviceId 优先/IP 兜底，分钟+日双窗口）
    app.state.chat_limiter = SlidingWindowLimiter(s.rate_limit_per_minute, s.rate_limit_per_day)
    # 高程永久缓存（高程不随时间变：key=round4 坐标序列，进程内存）
    app.state.elev_cache = {}

    # 便于测试注入已构造的 client；否则 lifespan 会新建
    if http_client is not None:
        # 直接设置状态供测试使用，不关闭外部 client
        app.state.http = http_client
        app.state.tianxu = TianxuClient(http_client, s)
        app.state.siliconflow = SiliconFlowClient(http_client, s)
        app.state.qweather = QWeatherClient(http_client, s)

    # 加密异常处理器：返回 HTTP 200 + 解密失败错误码
    @app.exception_handler(CryptoError)
    async def _crypto_error_handler(request: Request, exc: CryptoError):
        """加密错误异常处理器：返回 HTTP 200 + 解密失败错误码"""
        logger.warning("decrypt failed: %s", exc)
        # 对外只给固定文案：异常原文可能含密钥长度/填充块/字段名等内部细节（信息泄露 + 指纹）
        return JSONResponse(status_code=200, content=error_response(CODE_DECRYPT_FAILED, "请求解密失败"))

    # 上游异常处理器：返回 HTTP 200 + 上游错误码（上游业务文案对客户端有意义，原样透传）
    @app.exception_handler(TianxuError)
    async def _tianxu_error_handler(request: Request, exc: TianxuError):
        """上游错误异常处理器：返回 HTTP 200 + 上游错误码"""
        logger.warning("upstream error: %s", exc.msg)
        return JSONResponse(status_code=200, content=error_response(exc.code, exc.msg))

    # 内部异常处理器：返回 HTTP 200 + 内部错误码
    @app.exception_handler(Exception)
    async def _internal_error_handler(request: Request, exc: Exception):
        """内部错误异常处理器：返回 HTTP 200 + 内部错误码"""
        logger.exception("internal error")
        # 同上：异常原文（含类名/路径/库版本）只进日志，不下发客户端
        return JSONResponse(status_code=200, content=error_response(CODE_INTERNAL, "内部错误"))

    # 家庭业务错误：返回 HTTP 200 + 业务错误码（文案面向用户，直接下发）
    @app.exception_handler(FamilyError)
    async def _family_error_handler(request: Request, exc: FamilyError):
        logger.info("[%s] family error code=%s msg=%s",
                    getattr(request.state, "rid", ""), exc.code, exc.msg)
        return JSONResponse(status_code=200, content=error_response(exc.code, exc.msg))

    def _wants_encrypted_response(request: Request) -> bool:
        """判断请求是否来自需要加密响应的 App（「在这儿吗」）。

        依据 adhead 里的 prdId（服务端唯一可靠的产品识别字段）：在 ZAIZHE_PRD_IDS 内才加密。
        其他产品线的响应保持明文，不受影响。adhead 解析失败时按不加密处理（客户端拿到的
        是 9001 明文错误包络，比拿到无法解密的 enc 包络更易定位问题）。
        """
        if not s.encrypt_responses or not s.zaizhe_prd_ids:
            return False
        auth = request.headers.get("authorization", "")
        if not auth.strip():
            return False
        try:
            adhead = decrypt_b64(auth)
        except CryptoError:
            return False
        prd_id = str(adhead.get("prdId") or "").strip() if isinstance(adhead, dict) else ""
        return prd_id in s.zaizhe_prd_ids

    # 请求关联日志中间件：为每个 /api/v1 请求生成 rid，串联「入口→天枢转发→响应」全链路，便于真机联调定位
    @app.middleware("http")
    async def _request_id_middleware(request: Request, call_next):
        rid = request.headers.get("x-request-id") or uuid.uuid4().hex[:8]  # 复用客户端 rid 或生成
        request.state.rid = rid
        if not request.url.path.startswith("/api/v1/"):  # 静态/docs 请求不记入口日志
            return await call_next(request)
        start = time.time()
        logger.info("[%s] -> %s %s", rid, request.method, request.url.path)
        response = await call_next(request)
        ms = int((time.time() - start) * 1000)
        # SSE 流式响应不做全量缓冲（否则会把 LLM 流攒成整包、破坏逐块下发），只记状态码
        if "text/event-stream" in response.headers.get("content-type", ""):
            logger.info("[%s] <- %s %sms sse-stream", rid, response.status_code, ms)
            return response
        # 读取返回给 app 端的响应体并记录；body_iterator 被消费后需重建响应再返回，否则客户端收到空体
        body = b"".join([chunk async for chunk in response.body_iterator])
        # 响应加密：「在这儿吗」客户端要求响应整体 AES 加密为 {"enc": ...}（客户端用同一密钥解密）。
        # 只对 ZAIZHE_PRD_IDS 内的 prdId 生效，其他产品线响应保持明文。
        if (_wants_encrypted_response(request)
                and response.headers.get("content-type", "").startswith("application/json")):
            try:
                envelope = json.loads(body)
            except ValueError:
                envelope = None
            if isinstance(envelope, dict):
                enc = encrypt_to_b64(envelope, key=s.aes_key, iv=s.aes_iv)
                logger.info("[%s] <- %s %sms enc-resp", rid, response.status_code, ms)
                return Response(content=json.dumps({"enc": enc}), status_code=response.status_code,
                                media_type="application/json")
        if is_sensitive_path(request.url.path):
            logger.info("[%s] <- %s %sms (家庭业务接口，不记录响应体)", rid, response.status_code, ms)
        else:
            logger.info("[%s] <- %s %sms body=%s", rid, response.status_code, ms,
                        body.decode("utf-8", "ignore"))
        return Response(content=body, status_code=response.status_code,
                        headers=dict(response.headers), media_type=response.media_type)

    # 挂载各业务路由模块
    app.include_router(account.router)
    app.include_router(admin.router)  # 运营配置（X-Admin-Token 鉴权；未配置 ADMIN_TOKEN 时全部 404）
    app.include_router(attribution.router)
    app.include_router(chat.router)
    app.include_router(feedback.router)
    app.include_router(geo.router)
    app.include_router(iap.router)
    app.include_router(paywall.router)
    app.include_router(statistics.router)
    app.include_router(weather.router)
    # 「在这儿吗」家庭业务路由：FAMILY_ENABLED=true 才挂载（关闭时这些路径 404，对其他产品线零变化）
    if s.family_enabled:
        from app.family.routers_account import router as family_account_router
        from app.family.routers_device import router as device_router
        from app.family.routers_feed import router as feed_router
        from app.family.routers_family import router as family_router
        from app.family.routers_location import router as location_router
        from app.family.routers_message import router as message_router
        from app.family.routers_place import router as place_router
        from app.family.routers_sos import router as sos_router
        app.include_router(family_account_router)
        app.include_router(family_router)
        app.include_router(place_router)
        app.include_router(device_router)
        app.include_router(location_router)
        app.include_router(message_router)
        app.include_router(sos_router)
        app.include_router(feed_router)
        # 用户头像静态目录：data/avatars/ → /avatars/<key>（key 含随机段不可枚举；文件由
        # routers_account.upload_avatar 写入）。必须先于根挂载 mount("/")，否则被根静态吃掉。
        from app.family.avatar import AvatarStore
        avatar_dir = AvatarStore(Path(s.family_db_path).parent)
        app.state.avatar_store = avatar_dir
        app.mount("/avatars", StaticFiles(directory=str(avatar_dir.dir)), name="avatars")

    # 静态 HTML：把 .html 等文件放进 app/static/，即可通过 http://<host>:8000/<文件名> 访问
    # 挂载在根路径并放在所有 API 路由之后，确保 /api/v1/* 与 /docs 等仍优先匹配；html=True 支持 / 目录索引
    static_dir = Path(__file__).resolve().parent / "static"
    if not static_dir.exists():
        static_dir.mkdir(parents=True, exist_ok=True)
    app.mount("/", StaticFiles(directory=str(static_dir), html=True), name="static")
    return app


settings = default_settings
logging.basicConfig(level=settings.log_level)
# 第三方库的请求行日志会把 URL 写进日志，而 APNs 的请求路径里有设备令牌；本服务自己的脱敏日志已覆盖推送与天枢转发
logging.getLogger("httpx").setLevel(logging.WARNING)
logging.getLogger("httpcore").setLevel(logging.WARNING)
app = create_app()
