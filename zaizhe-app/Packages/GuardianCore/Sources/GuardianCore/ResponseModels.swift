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
    /// 家庭昵称（V4.12.2：系统生成「用户A2D34」或本人手改；家庭内唯一）。仅 snapshot.me 下发；
    /// 未加入家庭或旧服务端为 nil，调用方回落 displayName。
    public let nickname: String?
    public let nicknameRevision: Int?
    /// 系统头像（V4.12.2）：avatarId = FamilyAvatars.xcassets 的 imageset 名；avatarSource 为
    /// "catalog"（有图）/ "placeholder"（文字占位）/ ""（未分配）。自选照片仍走 avatarUrl。
    public let avatarId: String?
    public let avatarGroup: String?
    public let avatarSource: String?
    public let placeholderSlot: Int?

    public init(id: Int, displayName: String, phone: String, avatarUrl: String = "",
                createdAt: Millis, nickname: String? = nil, nicknameRevision: Int? = nil,
                avatarId: String? = nil, avatarGroup: String? = nil, avatarSource: String? = nil,
                placeholderSlot: Int? = nil) {
        self.id = id; self.displayName = displayName; self.phone = phone
        self.avatarUrl = avatarUrl; self.createdAt = createdAt
        self.nickname = nickname; self.nicknameRevision = nicknameRevision
        self.avatarId = avatarId; self.avatarGroup = avatarGroup; self.avatarSource = avatarSource
        self.placeholderSlot = placeholderSlot
    }

    // 服务端旧版本不下发 avatarUrl / 昵称头像字段：解码缺失时取空值，不致整页解码失败
    enum CodingKeys: String, CodingKey {
        case id, displayName, phone, avatarUrl, createdAt
        case nickname, nicknameRevision, avatarId, avatarGroup, avatarSource, placeholderSlot
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        displayName = try c.decode(String.self, forKey: .displayName)
        phone = try c.decode(String.self, forKey: .phone)
        avatarUrl = try c.decodeIfPresent(String.self, forKey: .avatarUrl) ?? ""
        createdAt = try c.decode(Millis.self, forKey: .createdAt)
        nickname = try c.decodeIfPresent(String.self, forKey: .nickname)
        nicknameRevision = try c.decodeIfPresent(Int.self, forKey: .nicknameRevision)
        avatarId = try c.decodeIfPresent(String.self, forKey: .avatarId)
        avatarGroup = try c.decodeIfPresent(String.self, forKey: .avatarGroup)
        avatarSource = try c.decodeIfPresent(String.self, forKey: .avatarSource)
        placeholderSlot = try c.decodeIfPresent(Int.self, forKey: .placeholderSlot)
    }

    /// 展示称呼：家庭昵称优先，其次账号称呼（V4.12.2）。
    public var displayTitle: String { nickname.flatMap { $0.isEmpty ? nil : $0 } ?? displayName }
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
    /// V4.12.5：家庭版本号（删除家庭确认窗的乐观并发令牌；成员/资料/规则变更 +1）。
    /// 旧服务端 / UI 测试桩不下发 → 0
    public let version: Int

    public init(id: Int, name: String, inviteCode: String, memberCount: Int, isOwner: Bool,
                myRole: String, createdAt: Millis, inactivity: InactivitySettings, version: Int = 0) {
        self.id = id
        self.name = name
        self.inviteCode = inviteCode
        self.memberCount = memberCount
        self.isOwner = isOwner
        self.myRole = myRole
        self.createdAt = createdAt
        self.inactivity = inactivity
        self.version = version
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        inviteCode = try c.decodeIfPresent(String.self, forKey: .inviteCode) ?? ""
        memberCount = try c.decode(Int.self, forKey: .memberCount)
        isOwner = try c.decode(Bool.self, forKey: .isOwner)
        myRole = try c.decode(String.self, forKey: .myRole)
        createdAt = try c.decode(Millis.self, forKey: .createdAt)
        inactivity = try c.decode(InactivitySettings.self, forKey: .inactivity)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 0
    }

    enum CodingKeys: String, CodingKey {
        case id, name, inviteCode, memberCount, isOwner, myRole, createdAt, inactivity, version
    }
}

/// /family/delete 回包（V4.12.5 G 组）：result 四态都是 ok 回包，客户端据此分流。
public enum FamilyDeleteResult: String, Decodable, Equatable {
    /// 不属于该家庭 / 不是创建者 / familyId 不一致
    case denied = "DENIED"
    /// 仍有其他成员（memberCount 附带）
    case membersRemain = "MEMBERS_REMAIN"
    /// 版本号已变（version 附带）→ 重新拉快照后重新确认
    case reload = "RELOAD"
    case deleted = "DELETED"
}

public struct FamilyDeleteResponse: Decodable, Equatable {
    public let result: FamilyDeleteResult
    public let memberCount: Int?
    public let version: Int?
    public let home: String?
    public let billingMutation: Bool?

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        result = try c.decode(FamilyDeleteResult.self, forKey: .result)
        memberCount = try c.decodeIfPresent(Int.self, forKey: .memberCount)
        version = try c.decodeIfPresent(Int.self, forKey: .version)
        home = try c.decodeIfPresent(String.self, forKey: .home)
        billingMutation = try c.decodeIfPresent(Bool.self, forKey: .billingMutation)
    }

    enum CodingKeys: String, CodingKey { case result, memberCount, version, home, billingMutation }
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
    /// 家庭昵称（V4.12.2：系统生成或本人手改；家庭内唯一）。旧服务端不下发 → nil，回落 displayName。
    public let nickname: String?
    public let nicknameRevision: Int?
    /// 系统头像（V4.12.2）：avatarId = FamilyAvatars.xcassets 的 imageset 名；avatarSource 为
    /// "catalog" / "placeholder" / ""。自选照片仍走 avatarUrl（优先级最高）。
    public let avatarId: String?
    public let avatarGroup: String?
    public let avatarSource: String?
    public let placeholderSlot: Int?

    public init(userId: Int, displayName: String, phone: String, avatarUrl: String = "",
                role: String, joinedAt: Millis, isOwner: Bool, isSelf: Bool,
                latest: MemberLatest? = nil, nickname: String? = nil, nicknameRevision: Int? = nil,
                avatarId: String? = nil, avatarGroup: String? = nil, avatarSource: String? = nil,
                placeholderSlot: Int? = nil) {
        self.userId = userId
        self.displayName = displayName
        self.phone = phone
        self.avatarUrl = avatarUrl
        self.role = role
        self.joinedAt = joinedAt
        self.isOwner = isOwner
        self.isSelf = isSelf
        self.latest = latest
        self.nickname = nickname
        self.nicknameRevision = nicknameRevision
        self.avatarId = avatarId
        self.avatarGroup = avatarGroup
        self.avatarSource = avatarSource
        self.placeholderSlot = placeholderSlot
    }

    /// 用新资料替换本人条目（SessionStore.apply(user:)；测试反馈 12.22 row=27）：
    /// 保留原成员条目的角色 / 入家时间 / 创建者 / 位置字段，只覆盖资料面。
    public init(replacing old: Member, with user: User) {
        self.init(userId: user.id, displayName: user.displayName, phone: user.phone,
                  avatarUrl: user.avatarUrl, role: old.role, joinedAt: old.joinedAt,
                  isOwner: old.isOwner, isSelf: old.isSelf, latest: old.latest,
                  nickname: user.nickname, nicknameRevision: user.nicknameRevision,
                  avatarId: user.avatarId, avatarGroup: user.avatarGroup,
                  avatarSource: user.avatarSource, placeholderSlot: user.placeholderSlot)
    }

    // 服务端旧版本不下发 avatarUrl / 昵称头像字段：解码缺失时取空值，不致整页解码失败
    enum CodingKeys: String, CodingKey {
        case userId, displayName, phone, avatarUrl, role, joinedAt, isOwner, isSelf, latest
        case nickname, nicknameRevision, avatarId, avatarGroup, avatarSource, placeholderSlot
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
        nickname = try c.decodeIfPresent(String.self, forKey: .nickname)
        nicknameRevision = try c.decodeIfPresent(Int.self, forKey: .nicknameRevision)
        avatarId = try c.decodeIfPresent(String.self, forKey: .avatarId)
        avatarGroup = try c.decodeIfPresent(String.self, forKey: .avatarGroup)
        avatarSource = try c.decodeIfPresent(String.self, forKey: .avatarSource)
        placeholderSlot = try c.decodeIfPresent(Int.self, forKey: .placeholderSlot)
    }

    /// 展示称呼：家庭昵称优先，其次账号称呼（V4.12.2）。
    public var displayTitle: String { nickname.flatMap { $0.isEmpty ? nil : $0 } ?? displayName }
}

/// 未加入家庭时 snapshot 为 null（bootstrap 口径）
public struct FamilySnapshot: Decodable, Equatable {
    public let serverTime: Millis
    public let me: User
    public let family: FamilyInfo
    public let places: [Place]
    public let members: [Member]

    public init(serverTime: Millis, me: User, family: FamilyInfo, places: [Place], members: [Member]) {
        self.serverTime = serverTime
        self.me = me
        self.family = family
        self.places = places
        self.members = members
    }

    /// 用新资料替换本人（SessionStore.apply(user:)；测试反馈 12.22 row=27：换头像后
    /// 页面仍显示旧图——所有页面读 snapshot.me / members[]，只写 session.user 不刷新）。
    public func replacingMe(with user: User) -> FamilySnapshot {
        FamilySnapshot(serverTime: serverTime, me: user, family: family, places: places,
                       members: members.map { $0.isSelf ? Member(replacing: $0, with: user) : $0 })
    }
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
    /// 发起人系统头像（V4.12.2）：avatarId = FamilyAvatars imageset 名；placeholderSlot 文字占位序号（0 = 无）
    public let userAvatarId: String?
    public let userPlaceholderSlot: Int?

    enum CodingKeys: String, CodingKey {
        case id, userId, userName, lat, lng, acc, locationAt, hasLocation, state, createdAt
        case responderId, responderName, respondedAt, isSelf, canRespond, userAvatarUrl
        case userAvatarId, userPlaceholderSlot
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
        userAvatarId = try c.decodeIfPresent(String.self, forKey: .userAvatarId)
        userPlaceholderSlot = try c.decodeIfPresent(Int.self, forKey: .userPlaceholderSlot)
    }

    /// Task 24 起补充的公开构造（FeedMerge 合并与测试夹具构造用；字段与服务端 JSON 键一致）
    public init(id: Int, userId: Int, userName: String, lat: Double?, lng: Double?, acc: Double?,
                locationAt: Millis, hasLocation: Bool, state: String, createdAt: Millis,
                responderId: Int?, responderName: String?, respondedAt: Millis,
                isSelf: Bool, canRespond: Bool, userAvatarUrl: String = "",
                userAvatarId: String? = nil, userPlaceholderSlot: Int? = nil) {
        self.id = id
        self.userId = userId
        self.userName = userName
        self.userAvatarUrl = userAvatarUrl
        self.userAvatarId = userAvatarId
        self.userPlaceholderSlot = userPlaceholderSlot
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
    /// 动作人系统头像（V4.12.2）：avatarId = FamilyAvatars imageset 名；placeholderSlot 文字占位序号（0 = 无）
    public let whoAvatarId: String?
    public let whoPlaceholderSlot: Int?
    /// greet/peace 条目：发送时冻结的回复模板 id（V4.12.2；自由文本为 ""）
    public let templateId: String?
    /// inactivity 条目：关怀消息是否已回复 / 查看者能否回复（V4.12.2）
    public let careReplied: Bool?
    public let canReplyCare: Bool?

    private enum CodingKeys: String, CodingKey {
        case id, refId, kind, at, updatedAt, whoId, whoName, isSelf, text, state, place
        case messageId, body, replied, canReply, hours, careMessageId, careBody
        case sosId, sosState, hasLocation, whoAvatarUrl
        case whoAvatarId, whoPlaceholderSlot, templateId, careReplied, canReplyCare
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        refId = try c.decode(Int.self, forKey: .refId)
        kind = try c.decode(String.self, forKey: .kind)
        at = try c.decode(Millis.self, forKey: .at)
        updatedAt = try c.decode(Millis.self, forKey: .updatedAt)
        whoId = try c.decode(Int.self, forKey: .whoId)
        whoName = try c.decode(String.self, forKey: .whoName)
        isSelf = try c.decode(Bool.self, forKey: .isSelf)
        text = try c.decode(String.self, forKey: .text)
        state = try c.decodeIfPresent(String.self, forKey: .state)
        place = try c.decodeIfPresent(FeedPlace.self, forKey: .place)
        messageId = try c.decodeIfPresent(Int.self, forKey: .messageId)
        body = try c.decodeIfPresent(String.self, forKey: .body)
        replied = try c.decodeIfPresent(Bool.self, forKey: .replied)
        canReply = try c.decodeIfPresent(Bool.self, forKey: .canReply)
        hours = try c.decodeIfPresent(Int.self, forKey: .hours)
        careMessageId = try c.decodeIfPresent(Int.self, forKey: .careMessageId)
        careBody = try c.decodeIfPresent(String.self, forKey: .careBody)
        sosId = try c.decodeIfPresent(Int.self, forKey: .sosId)
        sosState = try c.decodeIfPresent(String.self, forKey: .sosState)
        hasLocation = try c.decodeIfPresent(Bool.self, forKey: .hasLocation)
        whoAvatarUrl = try c.decodeIfPresent(String.self, forKey: .whoAvatarUrl)
        whoAvatarId = try c.decodeIfPresent(String.self, forKey: .whoAvatarId)
        whoPlaceholderSlot = try c.decodeIfPresent(Int.self, forKey: .whoPlaceholderSlot)
        templateId = try c.decodeIfPresent(String.self, forKey: .templateId)
        careReplied = try c.decodeIfPresent(Bool.self, forKey: .careReplied)
        canReplyCare = try c.decodeIfPresent(Bool.self, forKey: .canReplyCare)
    }

    /// Task 24 起补充的公开构造（FeedMerge 由 SOSItem 合成条目、测试夹具构造用；字段与服务端 JSON 键一致）
    public init(id: String, refId: Int, kind: String, at: Millis, updatedAt: Millis,
                whoId: Int, whoName: String, isSelf: Bool, text: String, state: String?,
                place: FeedPlace? = nil, messageId: Int? = nil, body: String? = nil,
                replied: Bool? = nil, canReply: Bool? = nil, hours: Int? = nil,
                careMessageId: Int? = nil, careBody: String? = nil,
                sosId: Int? = nil, sosState: String? = nil, hasLocation: Bool? = nil,
                whoAvatarUrl: String? = nil, whoAvatarId: String? = nil, whoPlaceholderSlot: Int? = nil,
                templateId: String? = nil, careReplied: Bool? = nil, canReplyCare: Bool? = nil) {
        self.whoAvatarUrl = whoAvatarUrl
        self.whoAvatarId = whoAvatarId
        self.whoPlaceholderSlot = whoPlaceholderSlot
        self.templateId = templateId
        self.careReplied = careReplied
        self.canReplyCare = canReplyCare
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

/// 定位点附带的运动证据（V4.12.3 今日轨迹专项）：服务端据此判相邻点是「移动」还是「静止」，
/// 不再单靠坐标位移推断。nil = 无法判定（旧版客户端 / 证据不足），服务端按 unknown 断开。
public enum PointMotion: String, Codable, Equatable {
    case moving
    case quiet
}

public struct TrackPoint: Codable, Equatable {
    public let ts: Millis
    public let lat: Double
    public let lng: Double
    public let acc: Double
    /// 运动证据（V4.12.3）。旧队列文件无此键 → 解码为 nil（兼容，上报时不带该字段）
    public let motion: PointMotion?

    /// Task 24 起改为 Codable 并补充公开构造（PointQueue 文件持久化与测试夹具构造用）
    public init(ts: Millis, lat: Double, lng: Double, acc: Double, motion: PointMotion? = nil) {
        self.ts = ts
        self.lat = lat
        self.lng = lng
        self.acc = acc
        self.motion = motion
    }

    private enum CodingKeys: String, CodingKey { case ts, lat, lng, acc, motion }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ts = try c.decode(Millis.self, forKey: .ts)
        lat = try c.decode(Double.self, forKey: .lat)
        lng = try c.decode(Double.self, forKey: .lng)
        acc = try c.decode(Double.self, forKey: .acc)
        motion = try c.decodeIfPresent(PointMotion.self, forKey: .motion)
    }

    /// nil 的 motion 不输出键（与旧队列文件格式一致，不写 `"motion":null`）
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ts, forKey: .ts)
        try c.encode(lat, forKey: .lat)
        try c.encode(lng, forKey: .lng)
        try c.encode(acc, forKey: .acc)
        try c.encodeIfPresent(motion, forKey: .motion)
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

/// 行程分段类型（V4.12.3 TR07）：stay 停留 / move 移动 / observation 位置记录（未满 15 分钟）
public enum TrackSectionKind: String, Decodable, Equatable {
    case stay, move, observation
}

/// 行程分段（服务端 trajectory.project 的 sections[]；正序，底部列表按 end 倒序展示）
public struct TrackSection: Decodable, Equatable, Hashable {
    public let kind: TrackSectionKind
    public let start: Millis
    public let end: Millis
    /// observation 为 nil（不显示停留时长）
    public let durationMs: Millis?
    /// 停留中心（move 为 nil）
    public let anchorTs: Millis?
    public let anchorLat: Double?
    public let anchorLng: Double?
    public let pointCount: Int

    public init(kind: TrackSectionKind, start: Millis, end: Millis, durationMs: Millis?,
                anchorTs: Millis?, anchorLat: Double?, anchorLng: Double?, pointCount: Int) {
        self.kind = kind
        self.start = start
        self.end = end
        self.durationMs = durationMs
        self.anchorTs = anchorTs
        self.anchorLat = anchorLat
        self.anchorLng = anchorLng
        self.pointCount = pointCount
    }
}

/// 重复路段着色级别（V4.12.3 TR05）：1 首次浅紫 / 2 第二次加深 / 3 第三次起固定
public enum TrackStrokeLevel: Int, Decodable, Equatable {
    case first = 1, second = 2, thirdAndAfter = 3

    public var colorHex: String {
        switch self {
        case .first: return "B09ADE"
        case .second: return "9276CE"
        case .thirdAndAfter: return "765CC4"
        }
    }
}

/// 一条已证实的非零移动边（服务端 strokes[]；几何重叠不合并业务记录）
public struct TrackStroke: Decodable, Equatable {
    public let from: Millis
    public let to: Millis
    public let level: TrackStrokeLevel
    public let width: Double
    public let fromLat: Double
    public let fromLng: Double
    public let toLat: Double
    public let toLng: Double

    public init(from: Millis, to: Millis, level: TrackStrokeLevel, width: Double,
                fromLat: Double, fromLng: Double, toLat: Double, toLng: Double) {
        self.from = from
        self.to = to
        self.level = level
        self.width = width
        self.fromLat = fromLat
        self.fromLng = fromLng
        self.toLat = toLat
        self.toLng = toLng
    }
}

/// 断开原因（V4.12.3 TR06）：interrupted 明确中断 / gap 超 30 分钟 /
/// unconfirmed 关系无法确认 / outsideAnchor 超出停留半径
public enum TrackBreakReason: String, Decodable, Equatable {
    case interrupted, gap, unconfirmed, outsideAnchor
}

public struct TrackBreak: Decodable, Equatable {
    public let from: Millis
    public let to: Millis
    public let reason: TrackBreakReason
}

/// 停留记录（V4.12.3：由 sections 的 stay 段派生；固定中心 30 m / ≥ 15 分钟）
public struct TrackStop: Decodable, Equatable {
    public let lat: Double
    public let lng: Double
    public let arriveAt: Millis
    public let leaveAt: Millis
    public let pointCount: Int
}

/// 无位置记录时 latest 为 null；segments = 相邻点间隔超过 30 分钟分段（旧字段，兼容保留）
public struct TrackResult: Decodable, Equatable {
    public let latest: TrackLatest?
    public let points: [TrackPoint]
    public let segments: [[TrackPoint]]
    public let serverTime: Millis
    public let stops: [TrackStop]
    /// V4.12.3：行程分段 / 重复着色边 / 断开原因（旧服务端不带 → 空）
    public let sections: [TrackSection]
    public let strokes: [TrackStroke]
    public let breaks: [TrackBreak]
    /// V4.12.6 今日行程 · 地点汇总：停留 / 连续活动（≥ 10 分钟成行，按开始时间倒序）；
    /// 旧服务端不带 → 空，页面退回 V4.12.5 的 sections 渲染
    public let visits: [TrackVisit]
    /// V4.12.6：服务端行程状态 ok / empty / unavailable / denied / invalid
    public let itineraryStatus: String?
    /// V4.12.6：带重复着色级别的移动边（地图可信路线；替代旧 strokes 口径）
    public let itineraryEdges: [TrackItineraryEdge]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        latest = try c.decodeIfPresent(TrackLatest.self, forKey: .latest)
        points = try c.decode([TrackPoint].self, forKey: .points)
        segments = try c.decode([[TrackPoint]].self, forKey: .segments)
        serverTime = try c.decode(Millis.self, forKey: .serverTime)
        stops = try c.decodeIfPresent([TrackStop].self, forKey: .stops) ?? []
        sections = try c.decodeIfPresent([TrackSection].self, forKey: .sections) ?? []
        strokes = try c.decodeIfPresent([TrackStroke].self, forKey: .strokes) ?? []
        breaks = try c.decodeIfPresent([TrackBreak].self, forKey: .breaks) ?? []
        visits = try c.decodeIfPresent([TrackVisit].self, forKey: .visits) ?? []
        itineraryStatus = try c.decodeIfPresent(String.self, forKey: .itineraryStatus)
        itineraryEdges = try c.decodeIfPresent([TrackItineraryEdge].self, forKey: .itineraryEdges) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case latest, points, segments, serverTime, stops, sections, strokes, breaks
        case visits, itineraryStatus, itineraryEdges, itineraryBreaks
    }
}

// MARK: - V4.12.6 今日行程 · 地点汇总

/// 行程行类型：stay 停留 / activity 连续活动（可信小区散步）
public enum TrackVisitKind: String, Decodable, Equatable {
    case stay, activity
}

/// 一行有意义的行程（服务端 itinerary.project 的 visits[]；倒序 = 开始时间新 → 旧）。
/// 只按本数组渲染列表；以 id 为界面键，不按名称合并同名行。
public struct TrackVisit: Decodable, Equatable, Hashable, Identifiable {
    public let id: String
    public let kind: TrackVisitKind
    public let name: String
    public let start: Millis
    public let end: Millis
    public let durationMs: Millis
    public let firstId: String
    public let lastId: String
    /// 聚焦用代表位置（停留 = 固定锚点 = 首个可靠点；活动 = 起点）
    public let lat: Double
    public let lng: Double

    public init(id: String, kind: TrackVisitKind, name: String, start: Millis, end: Millis,
                durationMs: Millis, firstId: String, lastId: String, lat: Double, lng: Double) {
        self.id = id
        self.kind = kind
        self.name = name
        self.start = start
        self.end = end
        self.durationMs = durationMs
        self.firstId = firstId
        self.lastId = lastId
        self.lat = lat
        self.lng = lng
    }
}

/// 带重复着色级别的移动边（服务端 itineraryEdges[]；第 1 / 2 / 3 次及以上分别浅 → 深）
public struct TrackItineraryEdge: Decodable, Equatable {
    public let from: String
    public let to: String
    public let level: TrackStrokeLevel
    public let fromTs: Millis
    public let toTs: Millis
    public let fromLat: Double
    public let fromLng: Double
    public let toLat: Double
    public let toLng: Double

    public init(from: String, to: String, level: TrackStrokeLevel, fromTs: Millis, toTs: Millis,
                fromLat: Double, fromLng: Double, toLat: Double, toLng: Double) {
        self.from = from
        self.to = to
        self.level = level
        self.fromTs = fromTs
        self.toTs = toTs
        self.fromLat = fromLat
        self.fromLng = fromLng
        self.toLat = toLat
        self.toLng = toLng
    }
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
    /// 发送时冻结的回复模板 id（V4.12.2；自由文本为 ""）
    public let templateId: String?
    public let templateVersion: Int?
    /// 已回复时所选候选 id（如 "G03.2"）
    public let replyOptionId: String?

    private enum CodingKeys: String, CodingKey {
        case id, kind, senderId, recipientId, body, origin, reply, repliedAt, createdAt, canReply
        case templateId, templateVersion, replyOptionId
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        kind = try c.decode(String.self, forKey: .kind)
        senderId = try c.decode(Int.self, forKey: .senderId)
        recipientId = try c.decode(Int.self, forKey: .recipientId)
        body = try c.decode(String.self, forKey: .body)
        origin = try c.decode(String.self, forKey: .origin)
        reply = try c.decode(String.self, forKey: .reply)
        repliedAt = try c.decode(Millis.self, forKey: .repliedAt)
        createdAt = try c.decode(Millis.self, forKey: .createdAt)
        canReply = try c.decodeIfPresent(Bool.self, forKey: .canReply)
        templateId = try c.decodeIfPresent(String.self, forKey: .templateId)
        templateVersion = try c.decodeIfPresent(Int.self, forKey: .templateVersion)
        replyOptionId = try c.decodeIfPresent(String.self, forKey: .replyOptionId)
    }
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
