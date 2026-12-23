import Foundation

/// 服务端时间戳一律毫秒 Int64。
public typealias Millis = Int64

// MARK: - 用户与权益（users.public / entitlement.state）

public struct User: Decodable, Equatable {
    public let id: Int
    public let displayName: String
    public let phone: String
    /// 头像 URL（相对路径；空 = 未设置）
    public let avatarUrl: String
    public let createdAt: Millis

    public init(id: Int, displayName: String, phone: String, avatarUrl: String = "",
                createdAt: Millis) {
        self.id = id; self.displayName = displayName; self.phone = phone
        self.avatarUrl = avatarUrl; self.createdAt = createdAt
    }

    // 服务端旧版本不下发 avatarUrl：解码缺失时取空串
    enum CodingKeys: String, CodingKey {
        case id, displayName, phone, avatarUrl, createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        displayName = try c.decode(String.self, forKey: .displayName)
        phone = try c.decode(String.self, forKey: .phone)
        avatarUrl = try c.decodeIfPresent(String.self, forKey: .avatarUrl) ?? ""
        createdAt = try c.decode(Millis.self, forKey: .createdAt)
    }
}

/// none=从未验单；active=未过期；expired=有过记录但已过期
public struct EntitlementState: Decodable, Equatable {
    public let state: String
    public let expiresAt: Millis
    public let productId: String
}

// MARK: - 家庭快照（families.snapshot）

public struct InactivitySettings: Decodable, Equatable {
    public let enabled: Bool
    public let hours: Int
    public let sendMessage: Bool
    public let message: String
}

public struct FamilyInfo: Decodable, Equatable {
    public let id: Int
    public let name: String
    /// 邀请码仅对创建者下发（非创建者恒为空串）
    public let inviteCode: String
    public let memberCount: Int
    public let isOwner: Bool
    /// "parent" | "child"
    public let myRole: String
    public let createdAt: Millis
    public let inactivity: InactivitySettings
}

public struct Place: Decodable, Equatable {
    public let id: Int
    public let name: String
    public let address: String
    /// 「家」未设置坐标时为 null
    public let lat: Double?
    public let lng: Double?
    /// 米（100/200/300/500）
    public let radius: Int
    public let isHome: Bool
}

/// 父母成员的最新位置（子女成员恒 null）
public struct MemberLatest: Decodable, Equatable {
    public let lat: Double
    public let lng: Double
    public let accuracy: Double
    public let ts: Millis
    /// 当前所在的地点 id 列表
    public let insidePlaceIds: [Int]
}

public struct Member: Decodable, Equatable {
    public let userId: Int
    public let displayName: String
    public let phone: String
    /// 头像 URL（相对路径 /avatars/<key>?v=<ts>；空 = 未设置，客户端用默认插画）
    public let avatarUrl: String
    /// "parent" | "child"
    public let role: String
    public let joinedAt: Millis
    public let isOwner: Bool
    public let isSelf: Bool
    /// 仅父母成员且已有位置上报时非 nil
    public let latest: MemberLatest?

    public init(userId: Int, displayName: String, phone: String, avatarUrl: String = "",
                role: String, joinedAt: Millis, isOwner: Bool, isSelf: Bool,
                latest: MemberLatest? = nil) {
        self.userId = userId
        self.displayName = displayName
        self.phone = phone
        self.avatarUrl = avatarUrl
        self.role = role
        self.joinedAt = joinedAt
        self.isOwner = isOwner
        self.isSelf = isSelf
        self.latest = latest
    }

    // 服务端旧版本不下发 avatarUrl：解码缺失时取空串（默认头像），不致整页解码失败
    enum CodingKeys: String, CodingKey {
        case userId, displayName, phone, avatarUrl, role, joinedAt, isOwner, isSelf, latest
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        userId = try c.decode(Int.self, forKey: .userId)
        displayName = try c.decode(String.self, forKey: .displayName)
        phone = try c.decode(String.self, forKey: .phone)
        avatarUrl = try c.decodeIfPresent(String.self, forKey: .avatarUrl) ?? ""
        role = try c.decode(String.self, forKey: .role)
        joinedAt = try c.decode(Millis.self, forKey: .joinedAt)
        isOwner = try c.decode(Bool.self, forKey: .isOwner)
        isSelf = try c.decode(Bool.self, forKey: .isSelf)
        latest = try c.decodeIfPresent(MemberLatest.self, forKey: .latest)
    }
}

/// 未加入家庭时 snapshot 为 null（bootstrap 口径）
public struct FamilySnapshot: Decodable, Equatable {
    public let serverTime: Millis
    public let me: User
    public let family: FamilyInfo
    public let places: [Place]
    public let members: [Member]
}

// MARK: - 会话与启动（routers_account）

public struct SessionResult: Decodable, Equatable {
    /// 30 天有效的 JWT，存 Keychain；所有家庭业务调用放入请求体 token 字段
    public let token: String
    public let user: User
}

public struct BootstrapResult: Decodable, Equatable {
    public let user: User
    /// 未加入家庭时为 null
    public let snapshot: FamilySnapshot?
    /// 待响应 SOS（公开对象数组；feed/list 的 pendingSos 是 sosId 整数数组——README 注意项）
    public let pendingSos: [SOSItem]
    public let entitlement: EntitlementState
}

// MARK: - SOS（sos.to_public）

public struct SOSItem: Decodable, Equatable {
    public let id: Int
    public let userId: Int
    public let userName: String
    /// hasLocation=false 时三者为 null（README「不下发」实指 null）；acc 对应服务端 accuracy
    public let lat: Double?
    public let lng: Double?
    public let acc: Double?
    /// 无位置时为 0
    public let locationAt: Millis
    public let hasLocation: Bool
    /// "pending" | "responded"
    public let state: String
    public let createdAt: Millis
    public let responderId: Int?
    public let responderName: String?
    public let respondedAt: Millis
    /// 相对查看者而言
    public let isSelf: Bool
    public let canRespond: Bool
    /// 发起人头像（"/avatars/…" 相对路径；无头像为 ""。旧服务端不下发时按 "" 处理）
    public let userAvatarUrl: String

    enum CodingKeys: String, CodingKey {
        case id, userId, userName, lat, lng, acc, locationAt, hasLocation, state, createdAt
        case responderId, responderName, respondedAt, isSelf, canRespond, userAvatarUrl
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        userId = try c.decode(Int.self, forKey: .userId)
        userName = try c.decode(String.self, forKey: .userName)
        lat = try c.decodeIfPresent(Double.self, forKey: .lat)
        lng = try c.decodeIfPresent(Double.self, forKey: .lng)
        acc = try c.decodeIfPresent(Double.self, forKey: .acc)
        locationAt = try c.decodeIfPresent(Millis.self, forKey: .locationAt) ?? 0
        hasLocation = try c.decode(Bool.self, forKey: .hasLocation)
        state = try c.decode(String.self, forKey: .state)
        createdAt = try c.decode(Millis.self, forKey: .createdAt)
        responderId = try c.decodeIfPresent(Int.self, forKey: .responderId)
        responderName = try c.decodeIfPresent(String.self, forKey: .responderName)
        respondedAt = try c.decodeIfPresent(Millis.self, forKey: .respondedAt) ?? 0
        isSelf = try c.decode(Bool.self, forKey: .isSelf)
        canRespond = try c.decode(Bool.self, forKey: .canRespond)
        userAvatarUrl = try c.decodeIfPresent(String.self, forKey: .userAvatarUrl) ?? ""
    }

    /// Task 24 起补充的公开构造（FeedMerge 合并与测试夹具构造用；字段与服务端 JSON 键一致）
    public init(id: Int, userId: Int, userName: String, lat: Double?, lng: Double?, acc: Double?,
                locationAt: Millis, hasLocation: Bool, state: String, createdAt: Millis,
                responderId: Int?, responderName: String?, respondedAt: Millis,
                isSelf: Bool, canRespond: Bool, userAvatarUrl: String = "") {
        self.id = id
        self.userId = userId
        self.userName = userName
        self.userAvatarUrl = userAvatarUrl
        self.lat = lat
        self.lng = lng
        self.acc = acc
        self.locationAt = locationAt
        self.hasLocation = hasLocation
        self.state = state
        self.createdAt = createdAt
        self.responderId = responderId
        self.responderName = responderName
        self.respondedAt = respondedAt
        self.isSelf = isSelf
        self.canRespond = canRespond
    }
}

// MARK: - 动态（feed.compose / feed.home / feed.history）

/// 地点进出载荷（kind=place 时存在）
public struct FeedPlace: Decodable, Equatable {
    public let placeId: Int
    public let placeName: String
    /// "in" | "out"
    public let action: String
    public let isHome: Bool
}

/// 动态条目（五类共用一个结构；按 kind 取用对应字段，缺省字段容忍）
public struct FeedItem: Decodable, Equatable {
    public let id: String              // "evt-1" | "msg-3" | "sos-2"
    public let refId: Int
    /// "place" | "greet" | "peace" | "inactivity" | "sos"
    public let kind: String
    public let at: Millis
    public let updatedAt: Millis
    public let whoId: Int
    public let whoName: String
    public let isSelf: Bool
    /// 服务端拼好的展示文案（动作人是查看者本人时已省称呼）
    public let text: String
    public let state: String?
    // kind == "place"
    public let place: FeedPlace?
    // kind == "greet" / "peace"
    public let messageId: Int?
    public let body: String?
    public let replied: Bool?
    /// greet/peace 条目：查看者是收件人且未回复（服务端 Task S2 起两类条目都下发）
    public let canReply: Bool?
    // kind == "inactivity"
    public let hours: Int?
    /// 附带关怀消息时存在
    public let careMessageId: Int?
    public let careBody: String?
    // kind == "sos"
    public let sosId: Int?
    public let sosState: String?
    public let hasLocation: Bool?
    /// 动作人头像（"/avatars/…" 相对路径；无头像或旧服务端不下发为 nil）
    public let whoAvatarUrl: String?

    /// Task 24 起补充的公开构造（FeedMerge 由 SOSItem 合成条目、测试夹具构造用；字段与服务端 JSON 键一致）
    public init(id: String, refId: Int, kind: String, at: Millis, updatedAt: Millis,
                whoId: Int, whoName: String, isSelf: Bool, text: String, state: String?,
                place: FeedPlace? = nil, messageId: Int? = nil, body: String? = nil,
                replied: Bool? = nil, canReply: Bool? = nil, hours: Int? = nil,
                careMessageId: Int? = nil, careBody: String? = nil,
                sosId: Int? = nil, sosState: String? = nil, hasLocation: Bool? = nil,
                whoAvatarUrl: String? = nil) {
        self.whoAvatarUrl = whoAvatarUrl
        self.id = id
        self.refId = refId
        self.kind = kind
        self.at = at
        self.updatedAt = updatedAt
        self.whoId = whoId
        self.whoName = whoName
        self.isSelf = isSelf
        self.text = text
        self.state = state
        self.place = place
        self.messageId = messageId
        self.body = body
        self.replied = replied
        self.canReply = canReply
        self.hours = hours
        self.careMessageId = careMessageId
        self.careBody = careBody
        self.sosId = sosId
        self.sosState = sosState
        self.hasLocation = hasLocation
    }
}

/// 首页动态：待响应 SOS（任意日期）置顶 + 北京时间今天的动态；pendingSos 是 sosId 整数数组
public struct FeedListResult: Decodable, Equatable {
    public let items: [FeedItem]
    public let pendingSos: [Int]
    public let serverTime: Millis
}

public struct HistoryGroup: Decodable, Equatable {
    /// 北京时间日期键 "YYYY-MM-DD"
    public let date: String
    /// "今天" | "昨天" | "M月D日"
    public let label: String
    public let items: [FeedItem]
}

public struct HistoryResult: Decodable, Equatable {
    public let groups: [HistoryGroup]
    public let serverTime: Millis
}

// MARK: - 统计（feed.stats）

public struct StatsRange: Decodable, Equatable {
    public let startMs: Millis
    public let endMs: Millis
    /// 形如 "12.13 – 12.19"（北京时间近 7 天含今天）
    public let label: String
}

public struct StatsMetrics: Decodable, Equatable {
    public let peaceDays: Int
    public let outingDays: Int
    /// 该父母**收到**的问候数（「问候已回复 x/y」里的 y；字段名仅为接口稳定保留——README）
    public let greetSent: Int
    /// 从没收到过问候时为 null
    public let greetReplied: Int?
}

public struct StatsDay: Decodable, Equatable {
    public let date: String
    public let label: String
    public let peaceCount: Int
}

public struct StatsResult: Decodable, Equatable {
    public let range: StatsRange
    public let metrics: StatsMetrics
    public let daily: [StatsDay]
    public let serverTime: Millis
}

// MARK: - 轨迹（location.track / report）

public struct TrackPoint: Codable, Equatable {
    public let ts: Millis
    public let lat: Double
    public let lng: Double
    public let acc: Double

    /// Task 24 起改为 Codable 并补充公开构造（PointQueue 文件持久化与测试夹具构造用）
    public init(ts: Millis, lat: Double, lng: Double, acc: Double) {
        self.ts = ts
        self.lat = lat
        self.lng = lng
        self.acc = acc
    }
}

public struct TrackLatest: Decodable, Equatable {
    public let lat: Double
    public let lng: Double
    public let acc: Double
    public let ts: Millis
    /// 在所有围栏之外为空串（README 注意项）
    public let placeName: String
}

/// 无位置记录时 latest 为 null；segments = 相邻点间隔超过 30 分钟分段
public struct TrackResult: Decodable, Equatable {
    public let latest: TrackLatest?
    public let points: [TrackPoint]
    public let segments: [[TrackPoint]]
    public let serverTime: Millis
}

/// 位置上报响应：accepted < points.length 表示触发了单成员单日 2000 点上限
public struct LocationReportResult: Decodable, Equatable {
    public let accepted: Int
}

// MARK: - 消息（messages.to_public + canReply）

public struct Message: Decodable, Equatable {
    public let id: Int
    /// "greet"（子女发出）| "peace"（父母发出）
    public let kind: String
    public let senderId: Int
    public let recipientId: Int
    public let body: String
    /// "manual" | "auto_care"
    public let origin: String
    /// 未回复为空串
    public let reply: String
    /// 未回复为 0
    public let repliedAt: Millis
    public let createdAt: Millis
    /// send/reply 响应里表示「你是收件人」（README 注意项；缺省容忍）
    public let canReply: Bool?
}

// MARK: - 家庭消息（families.list_log）

public struct FamilyLogItem: Decodable, Equatable {
    public let id: Int
    public let title: String
    public let detail: String
    public let createdAt: Millis
}

// MARK: - 家庭其他结果（families）

/// /family/lookup（公开；登录前校验）
public struct LookupResult: Decodable, Equatable {
    public let familyName: String
    public let memberCount: Int
}

/// /family/invite（创建者取邀请码与人数）
public struct InviteResult: Decodable, Equatable {
    public let code: String
    public let memberCount: Int
}

// MARK: - 天枢代理结果（remap 后的 result；字段对齐 Capabilities.TianxuModels 但属 GuardianCore）

/// /session/start（天枢登录；userId 写入 adhead）
public struct SessionStartResult: Decodable, Equatable {
    public let userId: Int64?
    public let newUser: Bool?
    /// 天枢业务 token（客户端存而不用）
    public let accessToken: String?
    public let prdId: String?
    public let tongdunTimeout: Int?
}

/// /install/attribute
public struct AttributionResult: Decodable, Equatable {
    public let activityChannel: Int?
    public let isNatureChannel: Bool?
    public let marketingPlatform: String?
    /// false = 暂未匹配/自然量，回前台补调归因直至成功
    public let isAttributionSuccess: Bool?
    public let city: String?
    public let province: String?
    /// 自定义回传 code 白名单（AnchorReporter 门控）
    public let customizeCodeList: [Int]?
}

/// /store/catalog 的商品条目
public struct StoreProduct: Decodable, Equatable, Identifiable {
    public var id: String { commodityId ?? iosProductId ?? UUID().uuidString }
    public let commodityId: String?
    /// ASC 商品 id（Product.products(for:) 用）
    public let iosProductId: String?
    /// TYPE_COMSUMABLE / TYPE_AUTO_RENEWAL …
    public let commodityProperty: String?
    public let unitPrice: Double?
}

public struct StoreProductsResult: Decodable, Equatable {
    public let purchaseCommodities: [StoreProduct]?
}

/// /store/order
public struct CreateOrderResult: Decodable, Equatable {
    public let orderId: String?
}

/// /support/feedback
public struct FeedbackResult: Decodable, Equatable {
    public let id: Int

    /// Task 25 起补充的公开构造（宿主测试的假 ZhongtaiService 夹具构造用；字段与服务端 JSON 键一致，
    /// 同 SOSItem/FeedItem/TrackPoint 的 Task 24 先例）。
    public init(id: Int) {
        self.id = id
    }
}
