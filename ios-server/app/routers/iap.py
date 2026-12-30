import logging
import time
from typing import Any

from fastapi import APIRouter, Depends, Request

from app.adheader import build_tianxu_adheader
from app.deps import ParsedRequest, get_tianxu, parse_request
from app.errors import CODE_INVALID_REQUEST, error_response
from app.family.timeutil import now_ms
from app.tianxu import TianxuClient

logger = logging.getLogger("edge")

router = APIRouter()

# 应用自己的权益字段：只用于服务端记录订阅状态，不转发天枢（「在这儿吗」家庭业务用）
APP_ENTITLEMENT_FIELDS = ("expiresAtMs", "productId", "originalTransactionId", "environment")
PRODUCT_ID_MAX_LEN = 64  # 落库限长：productId 来自客户端，写权益前截断
ORIGINAL_TX_ID_MAX_LEN = 128  # 落库限长：originalTransactionId 来自客户端，写权益前截断


def _ad(req: ParsedRequest) -> dict:
    """构建天枢请求头：包含客户端 IP 和当前时间戳"""
    return build_tianxu_adheader(req.adhead, req.client_ip, int(time.time() * 1000))


def _split_app_fields(data: Any) -> tuple:
    """把应用自己的权益字段从转发数据里摘出来（天枢不认识这些字段）。返回 (应用字段, 转发数据)。

    对不带这些字段的请求（其他产品线）原样返回，不做任何改动。
    """
    if not isinstance(data, dict):
        return {}, data
    meta = {k: data[k] for k in APP_ENTITLEMENT_FIELDS if k in data}
    return meta, {k: v for k, v in data.items() if k not in APP_ENTITLEMENT_FIELDS}


async def _sync_entitlement(state, req: ParsedRequest, meta: dict, result: dict) -> None:
    """验单/恢复购买成功且带会话令牌时，写入服务端权益记录。

    权益字段口径：
    - 终身会员（非消耗型买断，entitlement.LIFETIME_PRODUCT_IDS）：无到期时间，统一记为永久有效
      （忽略客户端上报的 expiresAtMs，也不受 400 天上限约束）；
    - 自动续订商品：必须带 expiresAtMs，且不得晚于现在 + MAX_ENTITLEMENT_SPAN_MS。

    任何失败（令牌无效、到期时间非法、写库异常、family_db 未启用）都只记 warning 日志并返回，
    本函数不向外抛异常，保证已成功的转发结果原样返回给客户端（写权益失败不得影响转发结果）。
    """
    if not result.get("ok") or not req.token:
        return
    db = getattr(state, "family_db", None)
    if db is None:
        return
    try:
        from app.family import entitlement  # 延迟导入：family 为可选业务，未启用时不影响其他产品线
        from app.family.entitlement import MAX_ENTITLEMENT_SPAN_MS
        from app.family.session import parse_token

        product_id = str(meta.get("productId") or "")
        now = now_ms()
        if product_id in entitlement.LIFETIME_PRODUCT_IDS:
            expires_at = entitlement.LIFETIME_EXPIRES_AT_MS
        elif "expiresAtMs" in meta:
            expires_at = int(meta["expiresAtMs"])
            if expires_at > now + MAX_ENTITLEMENT_SPAN_MS:
                # 到期时间是客户端上报的，只信合理范围：比现在晚超过上限视为异常数据，
                # 拒绝记录（已过期的到期时间不受影响，照常记录）
                logger.warning("[%s] 权益到期时间超出上限，拒绝记录（不影响验单/恢复结果）", req.rid)
                return
        else:
            return
        user_id = parse_token(state.settings.session_secret, req.token)
        await entitlement.record(db, user_id, product_id[:PRODUCT_ID_MAX_LEN],
                                 str(meta.get("originalTransactionId") or "")[:ORIGINAL_TX_ID_MAX_LEN],
                                 str(meta.get("environment") or ""), expires_at, now)
    except Exception as e:  # noqa: BLE001  # 权益写入失败只记日志，不影响验单/恢复结果
        logger.warning("[%s] 权益记录写入失败（不影响验单/恢复结果）: %s: %s",
                       req.rid, type(e).__name__, e)


@router.post("/api/v1/store/catalog")
async def products(req: ParsedRequest = Depends(parse_request),
                   tianxu: TianxuClient = Depends(get_tianxu)):
    """获取商品列表：转发到天枢 commerce_pay_service/api/purchase/goodsList，原样转发 data"""
    return await tianxu.forward("commerce_pay_service/api/purchase/goodsList", _ad(req), req.data, rid=req.rid)


@router.post("/api/v1/store/order")
async def order(req: ParsedRequest = Depends(parse_request),
                tianxu: TianxuClient = Depends(get_tianxu)):
    """创建订单：转发到天枢 commerce_pay_service/api/purchase/addOrder，原样转发 data"""
    return await tianxu.forward("commerce_pay_service/api/purchase/addOrder", _ad(req), req.data, rid=req.rid)


@router.post("/api/v1/store/restore")
async def restore(request: Request, req: ParsedRequest = Depends(parse_request),
                  tianxu: TianxuClient = Depends(get_tianxu)):
    """恢复购买：转发到天枢 commerce_pay_service/api/purchase/recover（应用权益字段不转发），成功后记录权益"""
    meta, data = _split_app_fields(req.data)
    result = await tianxu.forward("commerce_pay_service/api/purchase/recover", _ad(req), data, rid=req.rid)
    await _sync_entitlement(request.app.state, req, meta, result)
    return result


@router.post("/api/v1/store/verify")
async def verify(request: Request, req: ParsedRequest = Depends(parse_request),
                 tianxu: TianxuClient = Depends(get_tianxu)):
    """验单（V2）：转发到天枢 commerce_pay_service/api/purchase/iosVerifyOrderV2（应用权益字段不转发），成功后记录权益
    V2 纯 transactionId 验单入参：transactionId + simulatesAskToBuyInSandbox + identifier + uuidString（+ 可选 receiptData）

    12.30 实测：按产品侧指示临时改回 V1 verifyOrder 探针验证——不带 receiptData 报
    「参数校验错误:must not be blank」（V1 必须有 App 收据）；补 receiptData 后仍「验证签名失败」，
    与 V2 同错。换接口不解决，恢复 V2。根因在天枢侧 4115211 的验签配置。
    """
    if (not isinstance(req.data, dict)
            or not isinstance(req.data.get("simulatesAskToBuyInSandbox"), bool)):
        return error_response(CODE_INVALID_REQUEST, "simulatesAskToBuyInSandbox 必须为布尔值")
    meta, data = _split_app_fields(req.data)
    result = await tianxu.forward(
        "commerce_pay_service/api/purchase/iosVerifyOrderV2", _ad(req), data, rid=req.rid)
    await _sync_entitlement(request.app.state, req, meta, result)
    return result


@router.post("/api/v1/store/state")
async def pay_state(req: ParsedRequest = Depends(parse_request),
                    tianxu: TianxuClient = Depends(get_tianxu)):
    """上报支付状态：转发到天枢 commerce_pay_service/api/purchase/reportState，补 platform 字段（默认 apple）"""
    return await tianxu.forward(
        "commerce_pay_service/api/purchase/reportState", _ad(req), _enrich_pay_state(req.data), rid=req.rid)


def _enrich_pay_state(data: Any) -> Any:
    """补全支付状态数据：添加 platform 字段，默认值为 apple"""
    if isinstance(data, dict):
        out = dict(data)
        # 补平台字段，默认值为 apple
        out.setdefault("platform", "apple")
        return out
    return data
