import Foundation

// MARK: - 请求模型（字段与服务端入参 JSON 同名；Optional 为 nil 时键缺省 = 服务端"未提供"）

// —— 家庭业务 ——

/// Apple 登录（/family/session）
public struct SessionStartFamilyRequest: Encodable, Equatable {
    public var identityToken: String
    public var name: String?
    public init(identityToken: String, name: String? = nil) {
        self.identityToken = identityToken
        self.name = name
    }
}

/// 凭邀请码查家庭（/family/lookup，公开）
public struct LookupRequest: Encodable, Equatable {
    public var code: String
    public init(code: String) { self.code = code }
}

/// 建家（/family/create；home 缺省 = 「家」待设置）
public struct HomeCoordinate: Encodable, Equatable {
    public var lat: Double
    public var lng: Double
    public init(lat: Double, lng: Double) { self.lat = lat; self.lng = lng }
}

public struct CreateFamilyRequest: Encodable, Equatable {
    public var role: String          // "parent" | "child"
    public var home: HomeCoordinate?
    public var group: String?     // 头像分类 mother/father/son/daughter（V4.12.2，可选）
    public init(role: String, home: HomeCoordinate?, group: String? = nil) {
        self.role = role; self.home = home; self.group = group
    }
}

/// 加入家庭（/family/join）
public struct JoinFamilyRequest: Encodable, Equatable {
    public var code: String
    public var role: String          // "parent" | "child"
    public var group: String?        // 头像分类（V4.12.2，可选）
    public init(code: String, role: String, group: String? = nil) {
        self.code = code; self.role = role; self.group = group
    }
}

/// 改家庭名（/family/update）
public struct UpdateFamilyRequest: Encodable, Equatable {
    public var name: String
    public init(name: String) { self.name = name }
}

/// 久未出门提醒设置（/family/inactivity；hours 取 8/12/24/36）
public struct InactivitySettingsRequest: Encodable, Equatable {
    public var enabled: Bool
    public var hours: Int
    public var sendMessage: Bool
    public var message: String
    public init(enabled: Bool, hours: Int, sendMessage: Bool, message: String) {
        self.enabled = enabled; self.hours = hours
        self.sendMessage = sendMessage; self.message = message
    }
}

/// 更新称呼/电话（/family/members/me；nil 字段不改）
public struct UpdateMeRequest: Encodable, Equatable {
    public var displayName: String?
    public var phone: String?
    /// 传 "" = 恢复默认头像；nil = 不改（Optional 键缺省）
    public var avatar: String?
    public init(displayName: String?, phone: String?, avatar: String? = nil) {
        self.displayName = displayName
        self.phone = phone
        self.avatar = avatar
    }
}

/// 上传我的头像（/family/members/me/avatar；image = 图片 base64，不带 data URL 前缀）
public struct UploadAvatarRequest: Encodable, Equatable {
    public var image: String
    public init(image: String) { self.image = image }
}

/// 移出成员（/family/members/remove）
public struct RemoveMemberRequest: Encodable, Equatable {
    public var userId: Int
    public init(userId: Int) { self.userId = userId }
}

/// 删除家庭（/family/delete；V4.12.5 G 组）：不可变家庭 ID + 快照版本号 + 本次操作幂等键。
/// 幂等键由调用方在弹确认窗时生成（UUID），重试 / 重复点击复用同一键 → 服务端返回同一结果。
public struct FamilyDeleteRequest: Encodable, Equatable {
    public var familyId: Int
    public var expectedVersion: Int
    public var idempotencyKey: String
    public init(familyId: Int, expectedVersion: Int, idempotencyKey: String) {
        self.familyId = familyId
        self.expectedVersion = expectedVersion
        self.idempotencyKey = idempotencyKey
    }
}

/// 家庭消息分页（/family/log；before = createdAt 毫秒游标，严格小于才命中）
public struct FamilyLogRequest: Encodable, Equatable {
    public var before: Int64?
    public var limit: Int?
    public init(before: Int64?, limit: Int?) { self.before = before; self.limit = limit }
}

/// 地点保存（/family/places/save；带 id 为编辑；radius 取 100/200/300/500）
public struct PlaceSaveRequest: Encodable, Equatable {
    public var id: Int?
    public var name: String
    public var address: String
    public var lat: Double?
    public var lng: Double?
    public var radius: Int?
    public init(id: Int?, name: String, address: String, lat: Double?, lng: Double?, radius: Int?) {
        self.id = id; self.name = name; self.address = address
        self.lat = lat; self.lng = lng; self.radius = radius
    }
}

/// 地点删除（/family/places/delete）
public struct PlaceDeleteRequest: Encodable, Equatable {
    public var id: Int
    public init(id: Int) { self.id = id }
}

/// 位置点（/location/report）
public struct ReportPoint: Encodable, Equatable {
    public var lat: Double
    public var lng: Double
    public var acc: Double
    public var ts: Int64
    /// 运动证据（V4.12.3；nil 不序列化——服务端缺失按空处理，退回坐标推断）
    public var motion: String?
    public init(lat: Double, lng: Double, acc: Double, ts: Int64, motion: String? = nil) {
        self.lat = lat; self.lng = lng; self.acc = acc; self.ts = ts; self.motion = motion
    }
}

public struct LocationReportRequest: Encodable, Equatable {
    public var points: [ReportPoint]
    public init(points: [ReportPoint]) { self.points = points }
}

/// 父母端系统定位开关上报（/location/status；表 row 60）
public struct LocationStatusRequest: Encodable, Equatable {
    public var enabled: Bool
    public init(enabled: Bool) { self.enabled = enabled }
}

/// /location/status 响应
public struct LocationStatusResult: Decodable, Equatable {
    public var enabled: Bool
    public init(enabled: Bool) { self.enabled = enabled }
}

/// 今日轨迹（/location/track；目标必须是父母成员）
public struct TrackRequest: Encodable, Equatable {
    public var userId: Int
    public init(userId: Int) { self.userId = userId }
}

/// 首页动态（/feed/list；默认 3、最大 100）
public struct FeedListRequest: Encodable, Equatable {
    public var limit: Int?
    public init(limit: Int?) { self.limit = limit }
}

/// 守护概况（/activity/stats；目标必须是父母成员）
public struct StatsRequest: Encodable, Equatable {
    public var userId: Int
    public init(userId: Int) { self.userId = userId }
}

/// 历史动态（/activity/history；types ∈ place/greet/peace/inactivity/sos）
public struct HistoryRequest: Encodable, Equatable {
    public var userId: Int?
    public var types: [String]?
    public var before: Int64?
    public var limit: Int?
    public init(userId: Int?, types: [String]?, before: Int64?, limit: Int?) {
        self.userId = userId; self.types = types; self.before = before; self.limit = limit
    }
}

/// 发消息（/message/send；父母→报平安、子女→问候由服务端按身份定）
public struct MessageSendRequest: Encodable, Equatable {
    public var toUserId: Int
    public var text: String
    /// 客户端判定的模板 id（可选；与服务端判定不一致时 9028「消息已更新，请重新选择」）
    public var templateId: String?
    public init(toUserId: Int, text: String, templateId: String? = nil) {
        self.toUserId = toUserId; self.text = text; self.templateId = templateId
    }
}

/// 回复候选（/message/options；仅收件人，打开回复弹层时调用）
public struct MessageOptionsRequest: Encodable, Equatable {
    public var messageId: Int
    public init(messageId: Int) { self.messageId = messageId }
}

/// 候选项（服务端按发送时冻结的 templateId 下发）
public struct ReplyOption: Decodable, Equatable, Identifiable {
    /// 形如 "G03.2"（模板编号.序号）
    public let optionId: String
    public let text: String
    public var id: String { optionId }
}

/// 候选响应（/message/options）
public struct MessageOptionsResult: Decodable, Equatable {
    public let messageId: Int
    public let templateId: String
    public let templateVersion: Int
    /// 已回复时为空数组
    public let options: [ReplyOption]
    public let replied: Bool
    public let reply: String
    public let replyOptionId: String
    public let repliedAt: Millis
    /// 原消息快照（V4.12.2 点通知直达回复弹层用；旧服务端不带）
    public let kind: String?
    public let senderId: Int?
    public let senderName: String?
    public let body: String?
    public let createdAt: Millis?

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        messageId = try c.decode(Int.self, forKey: .messageId)
        templateId = try c.decode(String.self, forKey: .templateId)
        templateVersion = try c.decode(Int.self, forKey: .templateVersion)
        options = try c.decodeIfPresent([ReplyOption].self, forKey: .options) ?? []
        replied = try c.decodeIfPresent(Bool.self, forKey: .replied) ?? false
        reply = try c.decodeIfPresent(String.self, forKey: .reply) ?? ""
        replyOptionId = try c.decodeIfPresent(String.self, forKey: .replyOptionId) ?? ""
        repliedAt = try c.decodeIfPresent(Millis.self, forKey: .repliedAt) ?? 0
        kind = try c.decodeIfPresent(String.self, forKey: .kind)
        senderId = try c.decodeIfPresent(Int.self, forKey: .senderId)
        senderName = try c.decodeIfPresent(String.self, forKey: .senderName)
        body = try c.decodeIfPresent(String.self, forKey: .body)
        createdAt = try c.decodeIfPresent(Millis.self, forKey: .createdAt)
    }

    enum CodingKeys: String, CodingKey {
        case messageId, templateId, templateVersion, options, replied, reply, replyOptionId, repliedAt
        case kind, senderId, senderName, body, createdAt
    }
}

/// 回复（/message/reply；仅收件人；首回唯一）
public struct MessageReplyRequest: Encodable, Equatable {
    public var messageId: Int
    /// 所选候选 id（如 "G03.1"）；服务端按发送时快照取文案
    public var optionId: String?
    /// 兼容旧路径的自由文本（候选不可用时兜底）
    public var text: String?
    public init(messageId: Int, optionId: String? = nil, text: String? = nil) {
        self.messageId = messageId; self.optionId = optionId; self.text = text
    }
}

/// 发起 SOS（/sos/send；拿不到定位则 lat/lng/acc 全部 nil）
public struct SOSSendRequest: Encodable, Equatable {
    public var lat: Double?
    public var lng: Double?
    public var acc: Double?
    public var ts: Int64?
    public init(lat: Double?, lng: Double?, acc: Double?, ts: Int64?) {
        self.lat = lat; self.lng = lng; self.acc = acc; self.ts = ts
    }
}

/// sosId 类请求（/sos/respond、/sos/get）
public struct SOSIdRequest: Encodable, Equatable {
    public var sosId: Int
    public init(sosId: Int) { self.sosId = sosId }
}

/// 登记推送令牌（/device/register；pushEnv ∈ sandbox/production）
public struct DeviceRegisterRequest: Encodable, Equatable {
    public var pushToken: String
    public var pushEnv: String
    public var model: String
    public var systemVersion: String
    public var appVersion: String
    public init(pushToken: String, pushEnv: String, model: String,
                systemVersion: String, appVersion: String) {
        self.pushToken = pushToken; self.pushEnv = pushEnv; self.model = model
        self.systemVersion = systemVersion; self.appVersion = appVersion
    }
}

// —— 天枢代理 ——

/// 商品列表（/store/catalog；自动续期类传 TYPE_AUTO_RENEWAL）
public struct StoreCatalogRequest: Encodable, Equatable {
    public var commodityProperty: String?
    public init(commodityProperty: String?) { self.commodityProperty = commodityProperty }
}

/// 创建订单（/store/order；type=3；"commoditNum" 是天枢约定拼写非笔误；identifier = 天枢 userId）
public struct StoreOrderRequest: Encodable, Equatable {
    public var type: Int
    public var commodityId: String
    public var commoditNum: String
    public var identifier: Int64?
    public init(type: Int, commodityId: String, commoditNum: String, identifier: Int64?) {
        self.type = type; self.commodityId = commodityId
        self.commoditNum = commoditNum; self.identifier = identifier
    }
}

/// 验单 V2（/store/verify；simulatesAskToBuyInSandbox 必填布尔——服务端校验；
/// expiresAtMs/productId/originalTransactionId/environment 只用于服务端记录权益，不转发天枢）
public struct StoreVerifyRequest: Encodable, Equatable {
    public var transactionId: String
    public var simulatesAskToBuyInSandbox: Bool
    public var receiptData: String?
    public var identifier: String?
    public var uuidString: String?
    public var orderId: String?
    public var expiresAtMs: Int64?
    public var productId: String?
    public var originalTransactionId: String?
    public var environment: String?
    public init(transactionId: String, simulatesAskToBuyInSandbox: Bool, receiptData: String? = nil,
                identifier: String? = nil, uuidString: String? = nil, orderId: String? = nil,
                expiresAtMs: Int64? = nil, productId: String? = nil,
                originalTransactionId: String? = nil, environment: String? = nil) {
        self.transactionId = transactionId
        self.simulatesAskToBuyInSandbox = simulatesAskToBuyInSandbox
        self.receiptData = receiptData; self.identifier = identifier; self.uuidString = uuidString
        self.orderId = orderId; self.expiresAtMs = expiresAtMs
        self.productId = productId; self.originalTransactionId = originalTransactionId
        self.environment = environment
    }
}

/// 恢复购买（/store/restore；orderInfoList 元数据来自 AppStore.sync() 的交易）
public struct StoreRestoreOrder: Encodable, Equatable {
    public var transactionId: String
    public var originTransactionId: String?
    public init(transactionId: String, originTransactionId: String?) {
        self.transactionId = transactionId
        self.originTransactionId = originTransactionId
    }
}

public struct StoreRestoreRequest: Encodable, Equatable {
    public var orderInfoList: [StoreRestoreOrder]
    public var expiresAtMs: Int64?
    public var productId: String?
    public var originalTransactionId: String?
    public var environment: String?
    public init(orderInfoList: [StoreRestoreOrder], expiresAtMs: Int64?,
                productId: String?, originalTransactionId: String?, environment: String?) {
        self.orderInfoList = orderInfoList; self.expiresAtMs = expiresAtMs
        self.productId = productId; self.originalTransactionId = originalTransactionId
        self.environment = environment
    }
}

/// 支付状态上报（/store/state；orderState ∈ PAY_SUCCESS/PAY_FAILURE）
public struct StoreStateRequest: Encodable, Equatable {
    public var orderState: String
    public var orderId: String?
    public var tranId: String?
    public var oriTranId: String?
    public var uuidString: String?
    public init(orderState: String, orderId: String?, tranId: String?,
                oriTranId: String?, uuidString: String?) {
        self.orderState = orderState; self.orderId = orderId; self.tranId = tranId
        self.oriTranId = oriTranId; self.uuidString = uuidString
    }
}

/// 神策事件（/telemetry/event）
public struct TelemetryEventRequest: Encodable, Equatable {
    public var eventName: String
    public var params: JSONValue
    public init(eventName: String, params: JSONValue) {
        self.eventName = eventName; self.params = params
    }
}

/// 神策用户属性（/telemetry/profile）
public struct TelemetryProfileRequest: Encodable, Equatable {
    public var params: JSONValue
    public var create: Bool
    public init(params: JSONValue, create: Bool) { self.params = params; self.create = create }
}

/// 神策批量事件（/telemetry/event/batch；线格式 {eventName, offset(毫秒), params}）
public struct TelemetryEventBatchRequest: Encodable, Equatable {
    public var sensorList: [JSONValue]
    public init(sensorList: [JSONValue]) { self.sensorList = sensorList }
}

/// 关键行为回传（/action/report）
public struct BehaviorReportRequest: Encodable, Equatable {
    public var code: Int
    public var value: Int
    public init(code: Int, value: Int) { self.code = code; self.value = value }
}

/// 数盟 CDID 上报（/device/union；body 为 [DigitalUnionItem] 数组）
public struct DigitalUnionItem: Encodable, Equatable {
    public var key: String
    public var val: String
    public init(key: String, val: String) { self.key = key; self.val = val }
}

/// 归因上报（/install/attribute；oceanengineAttr/newAttribution/installTime 由服务端补；
/// zgxMap 随 body 上报（官方 SDK QTData.zgxMap 口径），header 里另有兜底拷贝）
public struct AttributionRequest: Encodable, Equatable {
    public var idfv: String
    public var isVpn: Bool
    public var isSimCardReady: Bool
    public var riskExtras: JSONValue        // RiskExtras.collect() 的 JSON 化结果
    public var uaWeb: String?
    public var idfa: String?
    public var idfaDigitalUnion: String?
    public var adsToken: String?
    public var zgxMap: JSONValue?
    public init(idfv: String, isVpn: Bool, isSimCardReady: Bool, riskExtras: JSONValue,
                uaWeb: String?, idfa: String?, idfaDigitalUnion: String?,
                adsToken: String?, zgxMap: JSONValue?) {
        self.idfv = idfv; self.isVpn = isVpn; self.isSimCardReady = isSimCardReady
        self.riskExtras = riskExtras; self.uaWeb = uaWeb; self.idfa = idfa
        self.idfaDigitalUnion = idfaDigitalUnion; self.adsToken = adsToken; self.zgxMap = zgxMap
    }
}

/// 意见反馈（/support/feedback；fields 为动态字段键值）
public struct FeedbackRequest: Encodable, Equatable {
    public var fields: [String: String]
    public var appVersion: String
    public var deviceModel: String
    public var systemVersion: String
    public init(fields: [String: String], appVersion: String,
                deviceModel: String, systemVersion: String) {
        self.fields = fields; self.appVersion = appVersion
        self.deviceModel = deviceModel; self.systemVersion = systemVersion
    }
}
