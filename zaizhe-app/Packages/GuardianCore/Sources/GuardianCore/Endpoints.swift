import Foundation

/// 服务端端点路径常量（README「接口」两表逐条；全部 POST）。
public enum APIEndpoint {
    // —— 天枢代理（ios-server 转发天枢，客户端不直连）——
    /// 登录（设备级账号）
    public static let sessionStart = "/api/v1/session/start"
    /// 设备合并（数盟 CDID）
    public static let deviceUnion = "/api/v1/device/union"
    /// 行为上报（关键行为回传）
    public static let actionReport = "/api/v1/action/report"
    /// 安装归因（appStartNew）
    public static let installAttribute = "/api/v1/install/attribute"
    /// 商品列表
    public static let storeCatalog = "/api/v1/store/catalog"
    /// 创建订单
    public static let storeOrder = "/api/v1/store/order"
    /// 验单（iosVerifyOrderV2；expiresAtMs 等权益字段只用于服务端记录）
    public static let storeVerify = "/api/v1/store/verify"
    /// 恢复购买
    public static let storeRestore = "/api/v1/store/restore"
    /// 支付状态上报
    public static let storeState = "/api/v1/store/state"
    /// 神策事件
    public static let telemetryEvent = "/api/v1/telemetry/event"
    /// 神策用户属性
    public static let telemetryProfile = "/api/v1/telemetry/profile"
    /// 神策批量事件
    public static let telemetryEventBatch = "/api/v1/telemetry/event/batch"
    /// 意见反馈
    public static let supportFeedback = "/api/v1/support/feedback"

    // —— 家庭业务（身份只认请求体 token；「订阅」= 服务端要求有效权益否则 9020）——
    /// Apple 登录（公开，限流）。方案 A 后语义是「绑定 Apple 账号」：设备匿名身份已存在时
    /// 服务端把 apple_sub 绑到它上面（权益/家庭继承），否则复用该 Apple 账号已有的号
    public static let familySession = "/api/v1/family/session"
    /// 匿名会话（公开，限流）：按 adhead deviceId 查/建用户并签发令牌。启动时无令牌即调
    public static let familySessionAnonymous = "/api/v1/family/session/anonymous"
    /// 启动引导（会话，不要求订阅）
    public static let familyBootstrap = "/api/v1/family/bootstrap"
    /// 创建家庭（会话，未加入家庭）
    public static let familyCreate = "/api/v1/family/create"
    /// 凭邀请码查家庭名与人数（公开，限流）
    public static let familyLookup = "/api/v1/family/lookup"
    /// 加入家庭（订阅）
    public static let familyJoin = "/api/v1/family/join"
    /// 取邀请码与人数（创建者，订阅）
    public static let familyInvite = "/api/v1/family/invite"
    /// 改家庭名（创建者，订阅）
    public static let familyUpdate = "/api/v1/family/update"
    /// 久未出门提醒设置（创建者，订阅）
    public static let familyInactivity = "/api/v1/family/inactivity"
    /// 更新称呼/电话（会话）
    public static let familyMembersMe = "/api/v1/family/members/me"
    /// 上传我的头像（会话；body.image = JPEG/PNG base64，≤400KB）
    public static let familyMembersMeAvatar = "/api/v1/family/members/me/avatar"
    /// 移出成员（创建者，订阅）
    public static let familyMembersRemove = "/api/v1/family/members/remove"
    /// 退出家庭（会话）
    public static let familyLeave = "/api/v1/family/leave"
    /// 删除家庭（V4.12.5；创建者、仅剩本人；不要求订阅）
    public static let familyDelete = "/api/v1/family/delete"
    /// 家庭消息（会话）
    public static let familyLog = "/api/v1/family/log"
    /// 新建/编辑地点（创建者，订阅）
    public static let familyPlacesSave = "/api/v1/family/places/save"
    /// 删除地点（创建者，订阅）
    public static let familyPlacesDelete = "/api/v1/family/places/delete"
    /// 位置上报（会话，父母身份）
    public static let locationReport = "/api/v1/location/report"
    /// 父母端系统定位开关上报（会话，父母身份；表 row 60）
    public static let locationStatus = "/api/v1/location/status"
    /// 今日轨迹（订阅）
    public static let locationTrack = "/api/v1/location/track"
    /// 首页动态（订阅）
    public static let feedList = "/api/v1/feed/list"
    /// 近 7 天守护概况（订阅）
    public static let activityStats = "/api/v1/activity/stats"
    /// 历史动态（订阅）
    public static let activityHistory = "/api/v1/activity/history"
    /// 发问候/报平安（订阅，限流）
    public static let messageSend = "/api/v1/message/send"
    /// 回复（订阅，收件人）
    public static let messageReply = "/api/v1/message/reply"
    /// 回复候选（V4.12.2；按原消息 ID 下发 3 条贴合原意的候选）
    public static let messageOptions = "/api/v1/message/options"
    /// 发起 SOS（父母身份，订阅，限流）
    public static let sosSend = "/api/v1/sos/send"
    /// 响应 SOS（订阅，非发起人）
    public static let sosRespond = "/api/v1/sos/respond"
    /// 查看求助（会话；不要求订阅）
    public static let sosGet = "/api/v1/sos/get"
    /// 登记推送令牌（会话，限流）
    public static let deviceRegister = "/api/v1/device/register"
}
