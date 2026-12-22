"""家庭业务限流：按用途（登录、查邀请码、加入、消息、SOS）各自独立的分钟/日窗口。

限流器建在各 worker 进程内存里、key 用客户端自报的 deviceId：gunicorn 3 worker
部署下各 worker 独立计数（实际放行上限 ≈ 下表配置 × worker 数），客户端换一个
deviceId 也会拿到新配额——只作粗粒度防刷，不是精确配额。
"""
from app.deps import ParsedRequest
from app.errors import CODE_RATE_LIMITED, FamilyError
from app.ratelimit import SlidingWindowLimiter, build_key

# 用途 → (每分钟上限, 每日上限)
LIMITS = {
    "session": (10, 200),     # Apple 登录
    "anon": (10, 60),         # 匿名会话（公开接口、deviceId 自报：正常设备只在首次安装时调一次，
    "lookup": (20, 300),      # 查询邀请码
    "join": (10, 100),        # 加入家庭
    "register": (60, 2000),   # 设备登记
    "message": (12, 480),     # 问候/报平安的发送与回复
    "sos": (3, 60),           # SOS 求助
}


def check_rate(app_state, name: str, req: ParsedRequest) -> None:
    """超限抛 FamilyError(9007)。限流器惰性建在 app.state.family_limiters。"""
    limiters = getattr(app_state, "family_limiters", None)
    if limiters is None:
        limiters = app_state.family_limiters = {}
    limiter = limiters.get(name)
    if limiter is None:
        limiter = limiters[name] = SlidingWindowLimiter(*LIMITS[name])
    key = f"{build_key(req.adhead, req.client_ip)}:{name}"
    allowed, _ = limiter.check(key)
    if not allowed:
        raise FamilyError(CODE_RATE_LIMITED, "操作过于频繁，请稍后再试")
