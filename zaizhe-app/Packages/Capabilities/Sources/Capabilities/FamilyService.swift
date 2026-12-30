import Combine
import CoreKit
import Foundation
import GuardianCore

// MARK: - 家庭业务类型化客户端（路由与入参/出参逐字对应 ios-server README 两表）
// 快照单一事实源是 SessionStore（R-iOS-26）：RootView 读 session.snapshot/session.state，
// 本服务不自持 snapshot/me 副本——所有返回快照的接口与 bootstrap/apply 都写穿
// session.apply(snapshot:)，updateMe 写穿 session.apply(user:)（F2）。9021 →
// session.signOut()；9020 → entitlement?.refresh() 后原样重抛（修复轮 F1：refresh 返回
// 即完成同步，抛错后调用方读 EntitlementReading.status 已是新值；是否拉订阅页由路由按
// LockPolicy 决定，契约 §5）；其余错误原样重抛（业务提示用服务端 message，契约 §5）。

@MainActor
public final class FamilyService: ObservableObject {
    // MARK: 状态

    /// 快照/我的用户读 SessionStore（计算属性，唯一事实源）
    public var snapshot: FamilySnapshot? { session.snapshot }
    public var me: User? { session.user }
    /// 待响应 SOS（bootstrap 下发的公开 SOS 对象数组；feed/list 的 id 数组不入这里，页面直接用返回值）
    @Published public private(set) var pendingSos: [SOSItem] = []
    /// 服务端权益记录（bootstrap 下发；9020 复核展示用）
    @Published public private(set) var entitlement: EntitlementState?

    private let api: GuardianCore.EncryptedAPIClient
    private let session: SessionStore
    /// 9020 复核用（F1：要 EntitlementRefreshing 而非 PayService——前者 refresh 返回即新值）。
    /// 私有存储名不能叫 entitlement：类里已有计划定义的 @Published entitlement: EntitlementState?，
    /// init 形参按裁定保持 entitlement:，落存储时改名。
    private let entitlementRefresher: (any EntitlementRefreshing)?

    public init(api: GuardianCore.EncryptedAPIClient,
                session: SessionStore,
                entitlement: (any EntitlementRefreshing)? = nil) {
        self.api = api
        self.session = session
        self.entitlementRefresher = entitlement
        // 冷启动的 bootstrap 走 SessionStore.bootstrap()（含匿名登录/9021 重试），结果经
        // 旁路回调回填 pendingSos/entitlement——否则这两个字段要等第一次 FamilyService.bootstrap()
        // 才有值，冷启动时待响应 SOS 不显示（测试反馈 12.22/12.24 表 row=16）。
        session.onBootstrapResult { [weak self] result in
            self?.pendingSos = result.pendingSos
            self?.entitlement = result.entitlement
        }
    }

    // MARK: 便捷查询（读 session.snapshot，真值在 GuardianCore.SnapshotQueries）

    public var myRole: FamilyRole? {
        snapshot.flatMap { SnapshotQueries.myRole(in: $0) }
    }

    public var isOwner: Bool {
        snapshot.map { SnapshotQueries.isOwner(in: $0) } ?? false
    }

    public var parentMembers: [Member] {
        snapshot.map { SnapshotQueries.parentMembers(in: $0) } ?? []
    }

    public var childMembers: [Member] {
        snapshot.map { SnapshotQueries.childMembers(in: $0) } ?? []
    }

    public var homePlace: Place? {
        snapshot.flatMap { SnapshotQueries.homePlace(in: $0) }
    }

    public func member(userId: Int) -> Member? {
        snapshot.flatMap { SnapshotQueries.member(userId: userId, in: $0) }
    }

    // MARK: 统一发送与 9020/9021

    private func send<Body: Encodable & Sendable, Result: Decodable & Sendable>(
        _ endpoint: String, body: Body, as type: Result.Type
    ) async throws -> Result {
        do {
            return try await api.post(endpoint, body: body, as: type)
        } catch let error as APIError {
            if error.isUnauthenticated {
                // 9021：清令牌后立即换匿名会话（方案 A：令牌失效 ≠ 回到未登录，设备仍有
                // 匿名身份；无令牌路径走 anonymousSignIn）。
                // 原错误照常抛出——本次请求已失败，调用方的 catch/文案不变。
                // reestablish（非 signOut）：状态回 .unknown 不闪「创建家庭」页（row=21）。
                session.reestablish()
                await session.bootstrap()
            } else if error.isSubscriptionRequired {
                // 9020：先刷新一次权益再重抛（契约 §5）。refresh 返回即完成同步（F1）：
                // 抛错传到调用方 catch 时读 status 已是刷新后的值，不再有入队慢一拍
                await entitlementRefresher?.refresh()
                // R-46-1 自愈：本机已订阅（未登录先购买、服务端权益缺失）→ 静默补报一次
                // 权益（storeRestore 口径、不调 AppStore.sync()），然后原请求重试一次。
                // 重试不经本方法（防自愈循环，一次请求最多重试一次）；重试仍 9020/网络错
                // → 直接抛出走既有分支（R-iOS-5 后续处理不变）。补报失败不阻塞：
                // 判定为不重试，照原样重抛，下次 9020 或手动恢复购买再报。
                let reported = await entitlementRefresher?.reportEntitlementIfSubscribed() ?? false
                if ServerGateSelfHeal.shouldRetryOriginalRequest(
                    localStatus: entitlementRefresher?.status ?? .unsubscribed,
                    entitlementReported: reported) {
                    // 修复轮 I-1：重试发生在 catch 块内，重试返回的 9021 不会再经过外层
                    // catch（那里捕获的是第一次的 9020）——「9021 → signOut 单点处理」
                    // 不变量必须在这里补上：只处理 9021、**不重入自愈**（无 refresh/补报/
                    // 再重试）；重试仍 9020 / 网络错误照旧直接抛出，语义不变。
                    do {
                        return try await api.post(endpoint, body: body, as: type)
                    } catch let retryError as APIError where retryError.isUnauthenticated {
                        session.reestablish()   // 9021：单点处理（与上方一致：换匿名会话；.unknown 不闪创建页）
                        await session.bootstrap()
                        throw retryError
                    }
                }
            }
            throw error
        }
    }

    private func send<Result: Decodable>(_ endpoint: String, as type: Result.Type) async throws -> Result {
        try await send(endpoint, body: GuardianCore.EmptyBody(), as: type)
    }

    // MARK: 启动引导（/family/bootstrap：会话，不要求订阅）
    //
    // 冷启动的首次 bootstrap 由 AppContainer.boot() 经 session.bootstrap() 完成（C 流程，
    // -c13.md）；本方法用于登录后与手动刷新：同一端点调一次，快照写穿 session.apply(snapshot:)，
    // pendingSos/entitlement 由本服务自持。

    @discardableResult
    public func bootstrap() async throws -> BootstrapResult {
        let result = try await send(APIEndpoint.familyBootstrap, as: BootstrapResult.self)
        if let snap = result.snapshot {
            session.apply(snapshot: snap)
        } else if session.snapshot != nil {
            // 服务端已无家庭（如被移出后刷新）：重放 session.bootstrap 让状态落 noFamily
            await session.bootstrap()
        }
        pendingSos = result.pendingSos
        entitlement = result.entitlement
        return result
    }

    /// 实时轮询用：仅刷新快照（family/bootstrap；写穿 session.apply(snapshot:)，语义同 bootstrap()）。
    public func sessionBootstrap() async {
        await session.bootstrap()
    }

    /// 统一快照写穿（bootstrap 与全部返回 snapshot 的接口都走这里）
    public func apply(snapshot newSnapshot: FamilySnapshot) {
        session.apply(snapshot: newSnapshot)
    }

    // MARK: 家庭（建家 / 查码 / 加入 / 邀请 / 改名 / 久未出门）

    /// /family/create（会话，未加入家庭；home 为 nil = 「家」待设置）
    @discardableResult
    public func createFamily(role: FamilyRole, home: HomeCoordinate?,
                            group: String? = nil) async throws -> FamilySnapshot {
        let snap = try await send(APIEndpoint.familyCreate,
                                  body: CreateFamilyRequest(role: role.rawValue, home: home, group: group),
                                  as: FamilySnapshot.self)
        session.apply(snapshot: snap)
        return snap
    }

    /// /family/lookup（公开，限流；登录前校验邀请码）
    public func lookup(code: String) async throws -> LookupResult {
        try await api.postPublic(APIEndpoint.familyLookup, body: LookupRequest(code: code),
                                 as: LookupResult.self)
    }

    /// /family/join（订阅；9020 由 send 统一处理）
    @discardableResult
    public func joinFamily(code: String, role: FamilyRole, group: String? = nil) async throws -> FamilySnapshot {
        let snap = try await send(APIEndpoint.familyJoin,
                                  body: JoinFamilyRequest(code: code, role: role.rawValue, group: group),
                                  as: FamilySnapshot.self)
        session.apply(snapshot: snap)
        return snap
    }

    /// /family/invite（创建者，订阅；返回邀请码与人数）
    @discardableResult
    public func invite() async throws -> InviteResult {
        try await send(APIEndpoint.familyInvite, as: InviteResult.self)
    }

    /// /family/update（创建者，订阅；家庭名 ≤12 字由页面校验）
    @discardableResult
    public func updateFamily(name: String) async throws -> FamilySnapshot {
        let snap = try await send(APIEndpoint.familyUpdate,
                                  body: UpdateFamilyRequest(name: name),
                                  as: FamilySnapshot.self)
        session.apply(snapshot: snap)
        return snap
    }

    /// /family/inactivity（创建者，订阅；hours 取 8/12/24/36）
    @discardableResult
    public func setInactivity(_ settings: InactivitySettingsRequest) async throws -> FamilySnapshot {
        let snap = try await send(APIEndpoint.familyInactivity, body: settings,
                                  as: FamilySnapshot.self)
        session.apply(snapshot: snap)
        return snap
    }

    // MARK: 成员（改我 / 移出 / 退出 / 注销）

    /// /family/members/me（会话；displayName/phone 均可 nil = 不改）。
    /// 返回值即新用户资料，并写穿 session.apply(user:)（修复轮 F2：资料页保存后
    /// 读 session.user 立即见新称呼，不用等下次快照/登录）；快照里成员列表的称呼
    /// 仍由下次 bootstrap/快照刷新。
    @discardableResult
    public func updateMe(displayName: String?, phone: String?, avatar: String? = nil) async throws -> User {
        let newMe = try await send(APIEndpoint.familyMembersMe,
                                   body: UpdateMeRequest(displayName: displayName, phone: phone, avatar: avatar),
                                   as: User.self)
        session.apply(user: newMe)
        return newMe
    }

    /// 头像等静态资源的服务根地址（avatarUrl 是 "/avatars/…" 相对路径，由页面拼绝对 URL）
    public var baseURL: URL { api.baseURL }

    /// 把服务端下发的相对 avatarUrl 拼成可加载的绝对 URL；空串/已是绝对地址原样处理。
    public func avatarURL(_ path: String) -> URL? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let absolute = URL(string: trimmed), absolute.scheme != nil { return absolute }
        return URL(string: api.baseURL.absoluteString + trimmed)
    }

    /// /family/members/me/avatar（会话）：image 为 JPEG/PNG 的 base64（不带 data URL 前缀，
    /// 服务端限 400KB）。返回新用户资料并写穿 session.apply(user:)。
    @discardableResult
    public func updateAvatar(base64Image: String) async throws -> User {
        let newMe = try await send(APIEndpoint.familyMembersMeAvatar,
                                   body: UploadAvatarRequest(image: base64Image),
                                   as: User.self)
        session.apply(user: newMe)
        return newMe
    }

    /// 恢复默认头像（/family/members/me 传 avatar: ""，服务端删文件并清 key）
    @discardableResult
    public func clearAvatar() async throws -> User {
        try await updateMe(displayName: nil, phone: nil, avatar: "")
    }

    /// /family/members/remove（创建者，订阅；成员回到未加入状态）
    @discardableResult
    public func removeMember(userId: Int) async throws -> FamilySnapshot {
        let snap = try await send(APIEndpoint.familyMembersRemove,
                                  body: RemoveMemberRequest(userId: userId),
                                  as: FamilySnapshot.self)
        session.apply(snapshot: snap)
        return snap
    }

    /// /family/leave（会话；成功后重放 session.bootstrap → 服务端 snapshot=nil → noFamily）
    public func leaveFamily() async throws {
        _ = try await send(APIEndpoint.familyLeave, as: APIAny.self)
        await session.bootstrap()
        pendingSos = []
    }

    /// /family/delete（V4.12.5 G 组）：创建者删除仅剩本人的家庭。四种结果都是正常回包；
    /// 仅 DELETED 时重放 bootstrap（服务端 snapshot=nil → noFamily，回未加入家庭首页）。
    public func deleteFamily(familyId: Int, expectedVersion: Int,
                             idempotencyKey: String) async throws -> FamilyDeleteResponse {
        let resp = try await send(APIEndpoint.familyDelete,
                                  body: FamilyDeleteRequest(familyId: familyId, expectedVersion: expectedVersion,
                                                            idempotencyKey: idempotencyKey),
                                  as: FamilyDeleteResponse.self)
        if resp.result == .deleted {
            await session.bootstrap()
            pendingSos = []
        }
        return resp
    }

    /// /family/log（会话；before = createdAt 毫秒游标，严格小于才命中；limit 默认 50 最大 100）
    public func familyLog(before: Int64?, limit: Int?) async throws -> [FamilyLogItem] {
        try await send(APIEndpoint.familyLog,
                       body: FamilyLogRequest(before: before, limit: limit),
                       as: [FamilyLogItem].self)
    }

    // MARK: 地点（常用地点与围栏；创建者，订阅）

    /// /family/places/save（带 id 为编辑；radius 取 100/200/300/500）
    @discardableResult
    public func savePlace(_ request: PlaceSaveRequest) async throws -> FamilySnapshot {
        let snap = try await send(APIEndpoint.familyPlacesSave, body: request,
                                  as: FamilySnapshot.self)
        session.apply(snapshot: snap)
        return snap
    }

    /// /family/places/delete（「家」不可删，9028 由服务端给文案）
    @discardableResult
    public func deletePlace(id: Int) async throws -> FamilySnapshot {
        let snap = try await send(APIEndpoint.familyPlacesDelete,
                                  body: PlaceDeleteRequest(id: id),
                                  as: FamilySnapshot.self)
        session.apply(snapshot: snap)
        return snap
    }

    // MARK: SOS（发起/响应需订阅；查看不需订阅）

    /// /sos/send（父母身份，订阅，限流；拿不到定位传 nil 三连）
    @discardableResult
    public func sendSOS(lat: Double?, lng: Double?, acc: Double?, ts: Int64?) async throws -> SOSItem {
        try await send(APIEndpoint.sosSend,
                       body: SOSSendRequest(lat: lat, lng: lng, acc: acc, ts: ts),
                       as: SOSItem.self)
    }

    /// /sos/respond（订阅，非发起人；9027 = 已不是待响应状态）
    /// 测试反馈（12.22 表 row=24）：响应成功后立即把该条从 `pendingSos` 移除——首页 /
    /// 动态页的待响应横幅、SOS 卡片状态即时翻转，不等 15 秒轮询。
    @discardableResult
    public func respondSOS(sosId: Int) async throws -> SOSItem {
        let item = try await send(APIEndpoint.sosRespond, body: SOSIdRequest(sosId: sosId),
                                  as: SOSItem.self)
        pendingSos.removeAll { $0.id == sosId }
        return item
    }

    /// /sos/get（会话；不要求订阅——待响应入口与求助位置始终可看）
    public func getSOS(sosId: Int) async throws -> SOSItem {
        try await send(APIEndpoint.sosGet, body: SOSIdRequest(sosId: sosId), as: SOSItem.self)
    }

    // MARK: 动态 / 统计 / 历史 / 轨迹（均订阅）

    /// /feed/list（首页动态；pendingSos 是 sosId 整数数组——README 注意项）
    public func feedList(limit: Int?) async throws -> FeedListResult {
        try await send(APIEndpoint.feedList, body: FeedListRequest(limit: limit),
                       as: FeedListResult.self)
    }

    /// /activity/stats（目标必须是父母成员；greetSent 统计「收到」的问候数）
    public func activityStats(userId: Int) async throws -> StatsResult {
        try await send(APIEndpoint.activityStats, body: StatsRequest(userId: userId),
                       as: StatsResult.self)
    }

    /// /activity/history（types ∈ place/greet/peace/inactivity/sos；before = updatedAt 游标）
    public func activityHistory(userId: Int?, types: [String]?, before: Int64?, limit: Int?) async throws -> HistoryResult {
        try await send(APIEndpoint.activityHistory,
                       body: HistoryRequest(userId: userId, types: types, before: before, limit: limit),
                       as: HistoryResult.self)
    }

    /// /location/track（目标必须是父母成员；只含今天的点，30 分钟分段）
    public func locationTrack(userId: Int) async throws -> TrackResult {
        try await send(APIEndpoint.locationTrack, body: TrackRequest(userId: userId),
                       as: TrackResult.self)
    }

    // MARK: 设备（会话，限流）

    /// /device/register（登录后与通知权限变化后调用；pushEnv ∈ sandbox/production）
    public func registerDevice(_ request: DeviceRegisterRequest) async throws {
        _ = try await send(APIEndpoint.deviceRegister, body: request, as: APIAny.self)
    }

    // MARK: 消息（问候/报平安；订阅，限流）

    /// /message/send（父母 → 报平安、子女 → 问候由服务端按发送者身份决定）
    @discardableResult
    public func sendMessage(toUserId: Int, text: String, templateId: String? = nil) async throws -> Message {
        try await send(APIEndpoint.messageSend,
                       body: MessageSendRequest(toUserId: toUserId, text: text, templateId: templateId),
                       as: Message.self)
    }

    /// /message/reply（订阅，仅收件人；首回唯一，第二次提交回读现状不覆盖）
    @discardableResult
    public func replyMessage(messageId: Int, optionId: String? = nil, text: String? = nil) async throws -> Message {
        try await send(APIEndpoint.messageReply,
                       body: MessageReplyRequest(messageId: messageId, optionId: optionId, text: text),
                       as: Message.self)
    }

    /// /message/options（V4.12.2：打开回复弹层时拉 3 条候选；已回复返回空候选并带回读）
    public func messageOptions(messageId: Int) async throws -> MessageOptionsResult {
        try await send(APIEndpoint.messageOptions,
                       body: MessageOptionsRequest(messageId: messageId),
                       as: MessageOptionsResult.self)
    }
}
