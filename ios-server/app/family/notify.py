"""业务事件 → APNs 推送。未配置 APNs 时是空操作；发送失败只记日志，不影响主流程。"""
import logging

from app.family import apns, feed

logger = logging.getLogger("edge")


async def push(app_state, family_id: int, exclude=(), roles=None, only=None, *, title: str, body: str,
               data: dict = None, interruption: str = "active") -> None:
    """给一个家庭的成员发推送。exclude / roles / only 见 apns.notify_members。"""
    try:
        client = getattr(app_state, "apns", None)
        if client is None:
            # row=31 根因留痕：APNs 未配置时每次推送都被静默丢弃——此前完全无日志，
            # 排查时只看到客户端「没有提示音」，误以为是前台呈现选项的问题。
            logger.warning("push DROPPED (APNs not configured) family=%s title=%s", family_id, title)
            return
        sent = await apns.notify_members(
            app_state.family_db, client, family_id, title, body, data,
            tuple(exclude), roles, interruption, only)
        logger.info("push family=%s title=%s accepted=%s", family_id, title, sent)
    except Exception:
        logger.exception("push failed family=%s title=%s", family_id, title)


def dispatcher(app_state):
    """给定时任务用的推送函数（签名同 push，但 app_state 已绑定）。"""
    async def notify(family_id, exclude=(), roles=None, only=None, *, title, body, data=None,
                     interruption="active"):
        await push(app_state, family_id, exclude, roles, only, title=title, body=body, data=data,
                   interruption=interruption)
    return notify


async def push_users(app_state, user_ids, *, title: str, body: str, data: dict = None,
                     interruption: str = "active") -> None:
    """给指定用户（不要求仍在家庭）的全部设备发推送——失权 / 解散等告知用。"""
    try:
        sent = await apns.notify_users(
            app_state.family_db, getattr(app_state, "apns", None), tuple(user_ids), title, body,
            data, interruption)
        logger.info("push users=%s title=%s accepted=%s", list(user_ids), title, sent)
    except Exception:
        logger.exception("push users failed title=%s", title)


def place_body(name: str, place_name: str, action: str, is_home: bool) -> str:
    """进出围栏的推送正文（与动态文案一致：动词后保留一个空格）。"""
    return f"{name}{feed.place_verb(action, is_home)}{place_name or '常用地点'}"
