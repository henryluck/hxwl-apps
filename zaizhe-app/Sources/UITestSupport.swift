#if DEBUG
import Capabilities
import CoreKit
import Foundation
import GuardianCore
import GuardianKit

/// UI 测试支撑（Task 26 落盘地基；Task 27 的 OnboardingUITests 建立在其上）。
/// --ui-test 启动参数下：AppContainer 把 StubURLProtocol 装进 ephemeral URLSession——
/// 客户端代码路径（AES 信封/包络/解密）与真实环境完全一致，只是后端被脚本化；
/// 同时关闭天枢运行时、数盟、ATT、广点通、巨量的真实调用（AppContainer 装配分支）。
/// --reset-state：清引导与登录状态（finishedOnboarding / Keychain 会话令牌 / 两步授权
/// 状态机 zaizhe.location.auth.v1，Task 37 修复轮 I-2）。
/// 后续任务按需在 StubURLProtocol.handlers 继续补路由。
enum UITestSupport {
    /// 判据单一源（Task 44 6g-2）：值与判读都来自 CoreKit.UITestMode
    static let launchArg = UITestMode.launchArg
    static let resetArg = "--reset-state"
    /// 假权益三态的环境变量键（Task 28 的 Capabilities.FakePayService 默认参数消费）
    static let payStateEnv = "ZAIZHE_UI_PAY_STATE"

    static var isActive: Bool { UITestMode.isActive }
    static var shouldResetState: Bool { ProcessInfo.processInfo.arguments.contains(resetArg) }

    /// 每次测试启动重置桩后端（handler 注册表是静态的，状态机按次清零）。
    static func installIfNeeded(spec: AppSpec) {
        StubURLProtocol.configure(
            aesKey: spec.integrations?.zhongtai?.aesKey ?? "0123456789abcdef",
            aesIv: spec.integrations?.zhongtai?.aesIv ?? "abcdef0123456789")
        StubURLProtocol.reset()
    }

    /// @MainActor：SessionStore 是 @MainActor 类，其 static tokenKey 在 Swift 6 语言模式下
    /// 隔离到主 actor——调用方 AppContainer.boot() 本就跑在主 actor，收紧无害。
    @MainActor
    static func resetStateIfNeeded() {
        guard shouldResetState else { return }
        UserDefaults.standard.removeObject(forKey: "finishedOnboarding")
        // I-2（Task 37 修复轮）：两步授权状态机一并清掉——上次非 UI 测试运行留下的
        // 状态（如 declined）不能串进本次用例（guideNeeded 必须从 false 起步）。
        UserDefaults.standard.removeObject(forKey: LocationPermissionCoordinator.defaultsKey)
        KeychainStore.remove(SessionStore.tokenKey)
    }

    // MARK: - 弹层样式走查捷径（12.23）：`--ui-test-open-sheet <name>` 进入主流程后自动弹指定路由级弹层

    /// 启动参数 `--ui-test-open-sheet` 的值（紧随其后的一个参数）；无则 nil。
    /// 只在 --ui-test 下生效，且只认固定几种路由级弹层——用于不走 XCUITest 直接
    /// `simctl launch … && simctl io screenshot` 走查弹层高度/留白（xcodebuild 的
    /// test plan 在本机 Xcode 26.1 下读不到，UI 测试跑不起来时的替代路径）。
    static var openSheetName: String? {
        guard isActive else { return nil }
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "--ui-test-open-sheet"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// 启动参数 `--ui-test-tab <home|activity|profile>`：进入主流程后切到指定 Tab
    /// （与 --ui-test-open-sheet 同款走查捷径，用于 `simctl` 截图走查各 Tab 页面）。
    static var tabShortcut: AppTab? {
        guard isActive else { return nil }
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "--ui-test-tab"), i + 1 < args.count else { return nil }
        switch args[i + 1] {
        case "home": return .home
        case "activity": return .activity
        case "profile": return .profile
        default: return nil
        }
    }

    /// `--ui-test-tab` 走查夹具：与 open-sheet 相同，预置「已入家庭的子女端」并直达主流程。
    @MainActor
    static func prepareTabShortcutIfNeeded() {
        guard tabShortcut != nil else { return }
        prepareFamilyFixture()
    }

    /// 走查捷径要直达主流程：把引导完成态置 true（boot 的 restoredBootState 在
    /// resetStateIfNeeded 之后读它，所以这里在 boot 开头一并写），并把桩后端预置成
    /// 「已加入夹具家庭（妈妈 + 我，子女身份）」——弹层走查要在已入家庭的首页上看。
    /// 仅 --ui-test-open-sheet 存在时。
    @MainActor
    static func prepareOpenShortcutIfNeeded() {
        guard openSheetName != nil else { return }
        prepareFamilyFixture()
    }

    /// 桩后端预置「已加入夹具家庭（妈妈 + 我，子女身份）+ 已订阅」+ 引导完成态。
    @MainActor
    private static func prepareFamilyFixture() {
        UserDefaults.standard.set(true, forKey: "finishedOnboarding")
        // installIfNeeded 已经 reset() 过；这里直接写状态，bootstrap/session 桩会照此应答
        let state = StubURLProtocol.State.shared
        state.familyName = "幸福一家"
        state.familyCode = "123456"
        state.ownerRole = "parent"
        state.members = [StubURLProtocol.StubMember(id: 1, role: "parent", name: "妈妈"),
                         StubURLProtocol.StubMember(id: 2, role: "child", name: "测试我")]
        state.deviceMemberId = 2
        state.deviceInFamily = true
        state.payState = "subscribed"
    }

    /// 测试反馈（12.24 表 row=21）验证夹具 `--ui-test-expired-token`：老用户（引导已完成）、
    /// 设备已在夹具家庭、但 Keychain 里是一枚**过期令牌**——启动 bootstrap 桩按 requireToken
    /// 回 9021，走「reestablish → 匿名登录 → 再拉快照」这条真实路径，用来录屏核对
    /// 整段启动过程**不闪「创建我的家庭」首页**。须与 --reset-state 同用（先清后写）。
    @MainActor
    static func prepareExpiredTokenIfNeeded() {
        guard isActive, ProcessInfo.processInfo.arguments.contains("--ui-test-expired-token") else { return }
        UserDefaults.standard.set(true, forKey: "finishedOnboarding")
        let state = StubURLProtocol.State.shared
        state.familyName = "幸福一家"
        state.familyCode = "123456"
        state.ownerRole = "parent"
        state.members = [StubURLProtocol.StubMember(id: 1, role: "parent", name: "妈妈"),
                         StubURLProtocol.StubMember(id: 2, role: "child", name: "测试我")]
        state.deviceMemberId = 2
        state.deviceInFamily = true
        state.payState = "subscribed"
        // 关键：令牌与桩不一致 → 首次 bootstrap 9021。state.token 保持 reset 后的 nil。
        state.token = nil
        KeychainStore.set("expired-token-from-previous-install", for: SessionStore.tokenKey)
    }

    /// 测试反馈（12.22/12.24 表 row=16）验证夹具 `--ui-test-pending-sos`：冷启动时服务端
    /// 已有一条**新鲜**（30 秒前）且非本人发起的待响应求助——用来录屏核对全屏警示层
    /// 是否弹出（修复前首次建立基线无条件 return，只留首页横幅）。须与 --reset-state 同用。
    @MainActor
    static func preparePendingSOSIfNeeded() {
        guard isActive, ProcessInfo.processInfo.arguments.contains("--ui-test-pending-sos") else { return }
        UserDefaults.standard.set(true, forKey: "finishedOnboarding")
        let state = StubURLProtocol.State.shared
        state.familyName = "幸福一家"
        state.familyCode = "123456"
        state.ownerRole = "parent"
        state.members = [StubURLProtocol.StubMember(id: 1, role: "parent", name: "妈妈"),
                         StubURLProtocol.StubMember(id: 2, role: "child", name: "测试我")]
        state.deviceMemberId = 2
        state.deviceInFamily = true
        state.payState = "subscribed"
        state.token = "ui-test-session-token"
        state.pendingSOSItems = [StubURLProtocol.StubPendingSOS(id: 5, userName: "妈妈", ageMs: 30_000)]
    }

    /// 把名字映射成路由级弹层（RootView 在 bootState 进入 .main 时调用一次）
    @MainActor
    static func debugSheet(named name: String) -> AppSheet? {
        switch name {
        case "sosDetail": return .sosDetail(sosId: 5, incoming: false)
        case "sosPick": return .sosPick([SOSPickRow(sosId: 5, title: "妈妈的 SOS 求助"),
                                         SOSPickRow(sosId: 6, title: "爸爸的 SOS 求助")])
        case "placeCard": return .placeCard(PlaceCardContext(name: "昆仑御一期", latitude: nil,
                                                             longitude: nil, radiusMeters: nil))
        case "locationExplain": return .locationExplain(.whenInUse)
        case "dial": return .dial(DialContext(name: "妈妈", phone: "13800000000", style: .child))
        case "noPhone": return .noPhone(NoPhoneContext(name: "妈妈", style: .child))
        case "subscriptionManage": return .subscriptionManage
        case "memberBenefits": return .memberBenefits
        case "statsInfo": return .statsInfo
        case "about": return .about
        default: return nil
        }
    }
}

/// 脚本化后端：按路径注册 handler；请求体用 TianxAES 解密、响应用同一 AES 加密成 {"enc":…} 包络。
final class StubURLProtocol: URLProtocol {
    struct Request {
        let path: String
        let data: JSONValue    // 解密后的 body.data
        let token: String?     // body.token（公开接口为 nil）
    }
    struct StubError: Error {
        let code: Int
        let message: String
    }
    typealias Handler = (Request) throws -> JSONValue

    // MARK: 路由注册表（后续任务继续补路由；未注册路径 → 占位成功包络）

    static var handlers: [String: Handler] = [
        APIEndpoint.sessionStart: handleSessionStart,
        APIEndpoint.installAttribute: handleInstallAttribute,
        APIEndpoint.actionReport: handleOK,
        APIEndpoint.telemetryEvent: handleOK,
        APIEndpoint.telemetryProfile: handleOK,
        APIEndpoint.telemetryEventBatch: handleOK,
        APIEndpoint.familySession: handleFamilySession,
        // 方案 A：无令牌启动自动换匿名会话；桩与 Apple 登录同款应答（设备身份 = 测试我）
        APIEndpoint.familySessionAnonymous: handleFamilySession,
        APIEndpoint.familyBootstrap: handleFamilyBootstrap,
        APIEndpoint.familyLookup: handleFamilyLookup,
        APIEndpoint.familyCreate: handleFamilyCreate,
        APIEndpoint.familyJoin: handleFamilyJoin,
        APIEndpoint.familyInvite: handleFamilyInvite,
        APIEndpoint.supportFeedback: handleFeedbackSubmit,
        APIEndpoint.feedList: handleFeedList,
        APIEndpoint.sosSend: handleSOSSend,
        APIEndpoint.familyMembersMe: handleMembersMe,
        APIEndpoint.familyUpdate: handleFamilyUpdate,
        APIEndpoint.familyMembersRemove: handleMembersRemove,
        APIEndpoint.familyDelete: handleFamilyDelete,
        APIEndpoint.familyInactivity: handleInactivity,
        APIEndpoint.familyPlacesSave: handlePlacesSave,
        APIEndpoint.familyPlacesDelete: handlePlacesDelete,
        APIEndpoint.familyLog: handleFamilyLog,
        APIEndpoint.locationTrack: handleLocationTrack,
        APIEndpoint.activityStats: handleActivityStats,
        APIEndpoint.activityHistory: handleActivityHistory,
        APIEndpoint.messageSend: handleMessageSend,
        APIEndpoint.messageReply: handleMessageReply,
        APIEndpoint.sosGet: handleSOSGet,
        APIEndpoint.sosRespond: handleSOSRespond,
        APIEndpoint.deviceRegister: handleDeviceRegister,
    ]

    // MARK: 内存状态机（每次 UI 测试启动 reset()；夹具值全部假值）

    /// 桩内存地点小结构（Task 36；镜像 Place 模型的必要字段，id 1 = 「家」）。
    /// 真实服务端建家即写入「家」（地址空串、坐标待设置、半径 200），编辑/删除按 id 处理。
    struct StubPlace {
        var id: Int
        var name: String
        var address: String
        var lat: Double?
        var lng: Double?
        var radius: Int
        var isHome: Bool

        static func home(id: Int = 1) -> StubPlace {
            StubPlace(id: id, name: "家", address: "", lat: nil, lng: nil,
                      radius: 200, isHome: true)
        }
    }

    /// 桩成员小结构（R-rt-12）：`id` 即快照 `userId`（创建者 1，加入者 max+1），
    /// 成员被移出后其余成员的 id 不漂移（真实服务端口径）。
    struct StubMember {
        var id: Int
        var role: String
        var name: String
    }

    /// 桩待响应求助（测试反馈 12.22/12.24 表 row=16 夹具：冷启动时已有一条新鲜求助）
    struct StubPendingSOS {
        var id: Int
        var userName: String
        /// 距当前时间多少毫秒前创建（用来构造「新鲜」/「不新鲜」两种形态）
        var ageMs: Int64
    }

    final class State {
        static let shared = State()
        private init() {}
        var token: String?
        /// bootstrap 的 pendingSos（默认空；--ui-test-pending-sos 夹具预置一条）
        var pendingSOSItems: [StubPendingSOS] = []
        var familyName: String?
        var familyCode: String?
        var ownerRole: String?
        /// 成员表（首位是创建者）；设备成员以 id 定位，不再靠角色字符串找下标
        var members: [StubMember] = []
        /// V4.12.5：家庭版本号（镜像 families.version；成员增减 +1；删除确认窗的并发令牌）
        var familyVersion = 1
        /// 已删除家庭时记录幂等键：同键重试返回 DELETED（镜像 family_deletions）
        var deletedFamilyKey: String?
        /// V4.12.5 L 组夹具 `--ui-test-guardian-location`：给非本人成员下发一份有效 latest
        ///（默认 false → latest=null → 子女端首页走 LocationUnavailableCard，L01/L02）
        var guardianHasLocation = ProcessInfo.processInfo.arguments.contains("--ui-test-guardian-location")
        /// 本机登录设备的成员 id（登录/建家/加入登记；reset()/注销清空）
        var deviceMemberId: Int?
        /// 设备成员（bootstrap 的 myRole、members/me 回显、remove 的「删自己」判定都用它）
        var deviceMember: StubMember? { members.first(where: { $0.id == deviceMemberId }) }
        /// 本机登录设备是否已是家庭成员（Task 33）。
        /// 桩后端「家庭存在」与「本机在家庭里」本是一回事（familyName != nil 即返回快照）；
        /// `--ui-test-join-fixture` 预置的服务端家庭属于「妈妈」，登录设备是待加入的第二人——
        /// 该标志把两者拆开：夹具置 false，create/join 成功置 true。bootstrap 只在本机是
        /// 成员时返回快照，否则登录设备会被误判成已加入、进不了未加入首页。
        var deviceInFamily = true
        /// ZAIZHE_UI_PAY_STATE：subscribed | unsubscribed | expired（默认 unsubscribed）
        var payState = "unsubscribed"
        /// 消息 id 序列（message/send 演示）与 SOS 响应翻转状态（sos/respond）
        var messageSeq = 21
        var sosResponded = false
        /// 桩内存地点（Task 36；「家」恒在——与真实服务端一致，家庭不存在时快照不会被取用）。
        /// reset() / 注销后重置为仅「家」，防止上一用例保存的地点残留。
        var places: [StubPlace] = [StubPlace.home()]
        /// 久未出门提醒设置（Task 36；镜像 families 表默认值 enabled=1 / hours=12 / sendMessage=1，
        /// 不再只存摘要字符串——设置页摘要按这三项渲染，保存后立即生效）。
        var inactivityEnabled = true
        var inactivityHours = 12
        var inactivitySendMessage = true
        var signedIn: Bool { token != nil }

        func reset() {
            token = nil
            pendingSOSItems = []
            familyName = nil
            familyCode = nil
            ownerRole = nil
            members = []
            deviceMemberId = nil
            deviceInFamily = true
            places = [StubPlace.home()]
            inactivityEnabled = true
            inactivityHours = 12
            inactivitySendMessage = true
            messageSeq = 21
            sosResponded = false
            payState = ProcessInfo.processInfo.environment[UITestSupport.payStateEnv] ?? "unsubscribed"
            if ProcessInfo.processInfo.arguments.contains("--ui-test-join-fixture") {
                familyName = "幸福一家"
                familyCode = "123456"
                ownerRole = "parent"
                members = [StubMember(id: 1, role: "parent", name: "妈妈")]
                deviceInFamily = false
            }
        }
    }

    private static var aesKey = "0123456789abcdef"
    private static var aesIv = "abcdef0123456789"

    static func configure(aesKey: String, aesIv: String) {
        self.aesKey = aesKey
        self.aesIv = aesIv
    }

    static func reset() {
        State.shared.reset()
    }

    // MARK: URLProtocol

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let body = Self.requestBody(request)
        var payload: [String: Any] = [:]
        if let cipher = String(data: body, encoding: .utf8),
           // TianxAES：GuardianCore 权威实现（收尾 Task 44 已删除 Capabilities 的同名遗留件）
           let decoded = try? TianxAES.decryptBase64(cipher, key: Self.aesKey, iv: Self.aesIv),
           let dict = decoded as? [String: Any] {
            payload = dict
        }
        let dataJSON = (try? JSONDecoder().decode(JSONValue.self,
                                                  from: JSONSerialization.data(withJSONObject: payload["data"] ?? [:])))
            ?? .object([:])
        let request0 = Request(path: url.path, data: dataJSON, token: payload["token"] as? String)

        let handler = Self.handlers[url.path] ?? Self.handleOK
        let envelope: [String: Any]
        do {
            let result = try handler(request0)
            envelope = ["ok": true, "code": 0, "message": "", "result": Self.anyToJSONObject(result)]
        } catch let error as StubError {
            envelope = ["ok": false, "code": error.code, "message": error.message]
        } catch {
            Log.warn("[Stub] 桩后端内部错误 path=\(url.path) error=\(error)")
            envelope = ["ok": false, "code": 9000, "message": "桩后端内部错误"]
        }
        let cipher = (try? TianxAES.encryptToBase64(envelope, key: Self.aesKey, iv: Self.aesIv)) ?? ""
        let responseBody = try? JSONSerialization.data(withJSONObject: ["enc": cipher])
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: responseBody ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    /// httpBody 为 nil 时兜底读流（URLProtocol 常见口径）。
    private static func requestBody(_ request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 16 * 1024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }

    /// JSONValue → JSONSerialization 可编码对象（包络组装用）。
    private static func anyToJSONObject(_ value: JSONValue) -> Any {
        let data = (try? JSONEncoder().encode(value)) ?? Data("{}".utf8)
        return (try? JSONSerialization.jsonObject(with: data)) ?? [:]
    }

    private static func str(_ value: JSONValue, _ key: String) -> String? {
        value.objectValue?[key]?.stringValue
    }
    // MARK: Handlers

    private static func handleOK(_: Request) throws -> JSONValue { .object([:]) }

    private static func handleSessionStart(_: Request) throws -> JSONValue {
        .object(["userId": .number(42), "newUser": .bool(true),
                 "accessToken": .string("ui-test-tianxu-token"),
                 "prdId": .string("ui-test-prd"), "tongdunTimeout": .number(10)])
    }

    private static func handleInstallAttribute(_: Request) throws -> JSONValue {
        .object(["activityChannel": .number(0), "isNatureChannel": .bool(true),
                 "marketingPlatform": .string(""), "isAttributionSuccess": .bool(true),
                 "city": .string(""), "province": .string(""), "customizeCodeList": .array([])])
    }

    private static func userJSON(id: Int, name: String) -> JSONValue {
        .object(["id": .number(Double(id)), "displayName": .string(name),
                 "phone": .string(""), "createdAt": .number(1_700_000_000_000)])
    }

    private static func entitlementJSON() -> JSONValue {
        switch State.shared.payState {
        case "subscribed":
            // 年会员（自动续期）：到期时间取 now+300 天（在服务端 400 天上限内）。
            // 取整：Double 带小数时客户端 Int64(Millis) 解码必败（bootstrap 9000 → 永停加载页，
            // UI 测试偶发「导览后 guest.createButton 不出现」的根因，2026-12-30）。
            let expires = Int64(Date().addingTimeInterval(300 * 86400).timeIntervalSince1970 * 1000)
            return .object(["state": .string("active"),
                            "expiresAt": .number(Double(expires)),
                            "productId": .string("com.hxwl.zaizem.yearly")])
        case "expired":
            return .object(["state": .string("expired"), "expiresAt": .number(1_700_000_000_000),
                            "productId": .string("com.hxwl.zaizem.weekly")])
        default:
            return .object(["state": .string("none"), "expiresAt": .number(0), "productId": .string("")])
        }
    }

    /// 家庭快照（FamilySnapshot 形状；成员首位是创建者）。R-rt-12：userId 即 StubMember.id。
    private static func snapshotJSON(myRole: String) -> JSONValue {
        let state = State.shared
        let members: [JSONValue] = state.members.map { member in
            .object([
                "userId": .number(Double(member.id)), "displayName": .string(member.name),
                "phone": .string(""), "role": .string(member.role),
                "joinedAt": .number(1_700_000_000_000),
                "isOwner": .bool(member.id == state.members.first?.id),
                "isSelf": .bool(member.id == state.deviceMemberId),
                "latest": (state.guardianHasLocation && member.id != state.deviceMemberId)
                    ? .object(["lat": .number(30.0), "lng": .number(120.0), "accuracy": .number(10),
                               "ts": .number(Double(Int64(Date().timeIntervalSince1970 * 1000))),
                               "insidePlaceIds": .array([])])
                    : .null,
            ])
        }
        return .object([
            "serverTime": .number(1_700_000_000_000),
            "me": userJSON(id: state.deviceMemberId ?? 1,
                           name: state.deviceMember?.name ?? (myRole == "parent" ? "测试爸妈" : "测试我")),
            "family": .object([
                "id": .number(1), "name": .string(state.familyName ?? "幸福一家"),
                "inviteCode": .string(state.familyCode ?? "123456"),
                "memberCount": .number(Double(state.members.count)),
                "version": .number(Double(state.familyVersion)),
                "isOwner": .bool(state.ownerRole == myRole), "myRole": .string(myRole),
                "createdAt": .number(1_700_000_000_000),
                "inactivity": .object(["enabled": .bool(state.inactivityEnabled),
                                       "hours": .number(Double(state.inactivityHours)),
                                       "sendMessage": .bool(state.inactivitySendMessage),
                                       "message": .string("好久没出门了，注意安全")]),
            ]),
            "places": .array(state.places.map { place in
                .object(["id": .number(Double(place.id)), "name": .string(place.name),
                         "address": .string(place.address),
                         "lat": place.lat.map { .number($0) } ?? .null,
                         "lng": place.lng.map { .number($0) } ?? .null,
                         "radius": .number(Double(place.radius)), "isHome": .bool(place.isHome)])
            }),
            "members": .array(members),
        ])
    }

    /// 9 处裸调用仅取其鉴权副作用（收尾 Task 44 6f-2 加 @discardableResult，消未使用结果警告）
    @discardableResult
    private static func requireToken(_ request: Request) throws -> String {
        guard let token = request.token, !token.isEmpty, token == State.shared.token else {
            throw StubError(code: 9021, message: "未登录或会话失效")
        }
        return token
    }

    private static func handleFamilySession(_: Request) throws -> JSONValue {
        let state = State.shared
        state.token = "ui-test-session-token"
        // 夹具模式下服务端家庭属于「妈妈」、登录设备是第二人：不动成员表（保留夹具
        // 家庭的成员身份，供查码人数/加入后快照使用）；其余口径照旧以「测试我」重建。
        if state.familyName == nil || state.deviceInFamily {
            state.members = [StubMember(id: 1, role: "child", name: "测试我")]
            state.deviceMemberId = 1
        }
        return .object(["token": .string(state.token!),
                        "user": userJSON(id: 1, name: "测试我")])
    }

    private static func handleFamilyBootstrap(_ request: Request) throws -> JSONValue {
        _ = try requireToken(request)
        let state = State.shared
        let snapshot: JSONValue = state.familyName != nil && state.deviceInFamily
            ? snapshotJSON(myRole: state.deviceMember?.role ?? state.ownerRole ?? "child")
            : .null
        return .object(["user": userJSON(id: 1, name: state.members.first?.name ?? "测试我"),
                        "snapshot": snapshot,
                        "pendingSos": .array(state.pendingSOSItems.map { sos in
                            let now = Int64(Date().timeIntervalSince1970 * 1000)
                            return .object([
                                "id": .number(Double(sos.id)),
                                "userId": .number(1),
                                "userName": .string(sos.userName),
                                "lat": .null, "lng": .null, "acc": .null,
                                "locationAt": .number(0),
                                "hasLocation": .bool(false),
                                "state": .string("pending"),
                                "createdAt": .number(Double(now - sos.ageMs)),
                                "responderId": .null, "responderName": .null,
                                "respondedAt": .number(0),
                                "isSelf": .bool(false),
                                "canRespond": .bool(true),
                            ])
                        }),
                        "entitlement": entitlementJSON()])
    }

    private static func handleFamilyLookup(_ request: Request) throws -> JSONValue {
        let state = State.shared
        guard let code = str(request.data, "code"), code == state.familyCode else {
            throw StubError(code: 9023, message: "邀请码无效")
        }
        return .object(["familyName": .string(state.familyName ?? "幸福一家"),
                        "memberCount": .number(Double(state.members.count))])
    }

    private static func handleFamilyCreate(_ request: Request) throws -> JSONValue {
        _ = try requireToken(request)
        let state = State.shared
        guard state.familyName == nil else {
            throw StubError(code: 9024, message: "已在家庭中")
        }
        let role = str(request.data, "role") ?? "child"
        state.familyName = "幸福一家"
        state.familyCode = "123456"
        state.ownerRole = role
        state.members = [StubMember(id: 1, role: role, name: role == "parent" ? "测试爸妈" : "测试我")]
        state.deviceMemberId = 1
        state.deviceInFamily = true
        return snapshotJSON(myRole: role)
    }

    /// /family/join（Task 33：码校验 + 满员分支；夹具模式下家庭已存在）。
    /// Task 33 修复轮 M-1：原块的 9024「你已在这个家庭中」演示分支已删——它要求传入一个
    /// 与 `familyCode` 不同的特殊码，而上一行守卫已要求码必须等于 `familyCode`，两条件恒
    /// 不可同时成立，是不可达死代码（9024 的客户端路径由真实服务端行为覆盖）。
    private static func handleFamilyJoin(_ request: Request) throws -> JSONValue {
        _ = try requireToken(request)
        let state = State.shared
        guard state.payState == "subscribed" else {
            throw StubError(code: 9020, message: "需要有效订阅")
        }
        guard state.familyName != nil else {
            throw StubError(code: 9023, message: "邀请码无效")
        }
        guard state.members.count < 6 else {
            throw StubError(code: 9026, message: "家庭成员已满（最多 6 人）")
        }
        let role = str(request.data, "role") ?? "child"
        let code = str(request.data, "code") ?? ""
        guard code == state.familyCode else {
            throw StubError(code: 9023, message: "邀请码无效")
        }
        let newId = (state.members.map(\.id).max() ?? 0) + 1
        state.members.append(StubMember(id: newId, role: role,
                                        name: role == "parent" ? "测试爸妈" : "测试我"))   // M-7：与 create 口径一致
        state.deviceMemberId = newId
        state.deviceInFamily = true
        return snapshotJSON(myRole: role)
    }

    private static func handleFamilyInvite(_ request: Request) throws -> JSONValue {
        _ = try requireToken(request)
        let state = State.shared
        guard state.ownerRole != nil, state.payState == "subscribed" else {
            throw StubError(code: 9020, message: "需要有效订阅")
        }
        return .object(["code": .string(state.familyCode ?? "123456"),
                        "memberCount": .number(Double(state.members.count))])
    }

    /// /feed/list（Task 42 版：在既有演示动态上补 SOS 置顶与久未出门条目；家庭成员 > 1
    /// 才给数据）。动态主体保持 Task 34 桩的不变量：说的是「别的家人」= 夹具家庭创建者
    /// （成员首位；join 夹具下本机是第二位成员）。文案格式照 feed.py::compose：
    /// 「已回到 」带尾随空格（f"{who}已回到 {place}"）、「近 N 小时未记录到外出」、
    /// 「发起了 SOS 求助」；保持「待响应 SOS 置顶 + 今天动态倒序」口径。
    private static func handleFeedList(_: Request) throws -> JSONValue {
        let count = State.shared.members.count
        guard count > 1 else {
            return .object(["items": .array([]), "pendingSos": .array([]),
                            "serverTime": .number(1_700_000_300_000)])
        }
        let other = State.shared.members.first?.name ?? "妈妈"
        func item(_ id: String, kind: String, at: Double, text: String, state: String,
                  extra: [String: JSONValue] = [:]) -> JSONValue {
            var dict: [String: JSONValue] = [
                "id": .string(id), "refId": .number(1), "kind": .string(kind),
                "at": .number(at), "updatedAt": .number(at),
                "whoId": .number(1), "whoName": .string(other), "isSelf": .bool(false),
                "text": .string(text), "state": .string(state),
                "place": .null, "messageId": .null, "body": .null, "replied": .null,
                "canReply": .null, "hours": .null, "careMessageId": .null, "careBody": .null,
                "sosId": .null, "sosState": .null, "hasLocation": .null,
            ]
            for (key, value) in extra { dict[key] = value }
            return .object(dict)
        }
        return .object([
            "items": .array([
                item("sos-5", kind: "sos", at: 1_700_000_250_000,
                     text: "\(other)发起了 SOS 求助", state: "待响应",
                     extra: ["sosId": .number(5), "sosState": .string("pending"),
                             "hasLocation": .bool(true)]),
                item("evt-92", kind: "place", at: 1_700_000_250_000,
                     text: "\(other)已回到 家", state: "",
                     extra: ["place": .object(["placeId": .number(1), "placeName": .string("家"),
                                               "action": .string("in"), "isHome": .bool(true)])]),
                item("evt-91", kind: "inactivity", at: 1_700_000_240_000,
                     text: "\(other)近 12 小时未记录到外出", state: "久未出门提醒",
                     extra: ["hours": .number(12)]),
            ]),
            "pendingSos": .array([.number(5)]),
            "serverTime": .number(1_700_000_300_000),
        ])
    }

    /// /sos/send（Task 34：无位置形态——lat/lng/acc 为 null、hasLocation=false，与
    /// SOSItem 字段同名；壳层 sosLocation 闭包本阶段传 nil，走「无位置」分支）。
    private static func handleSOSSend(_ request: Request) throws -> JSONValue {
        try requireToken(request)
        return .object(["id": .number(5), "userId": .number(1),
                        "userName": .string("测试爸妈"),
                        "lat": .null, "lng": .null, "acc": .null,
                        "locationAt": .number(0), "hasLocation": .bool(false),
                        "state": .string("pending"), "createdAt": .number(1_700_000_250_000),
                        "responderId": .null, "responderName": .null, "respondedAt": .number(0),
                        "isSelf": .bool(true), "canRespond": .bool(false)])
    }

    // MARK: Task 42（实时业务桩路由：轨迹 / 概况 / 历史 / 消息 / SOS 查看与响应 / 设备登记）

    private static func handleDeviceRegister(_ request: Request) throws -> JSONValue {
        try requireToken(request)
        return .object([:])
    }

    /// 今日轨迹：在家停留 15 分钟 → 外出移动 15 分钟 → 回家 5 分钟（V4.12.3：带 sections / strokes）。
    /// 时间跨度按口径自洽：stay ≥15min、observation <15min（不显示时长）；行程按 end 倒序：
    /// 回家位置记录（最上）→ 移动 → 在家停留（最下）。
    private static func handleLocationTrack(_: Request) throws -> JSONValue {
        func point(_ ts: Double, _ lat: Double, _ lng: Double) -> JSONValue {
            .object(["ts": .number(ts), "lat": .number(lat), "lng": .number(lng), "acc": .number(10)])
        }
        // 每 5 分钟一个点：t0..t3 在家（15min stay），t3..t6 在外移动（15min move），t6..t7 回家（5min observation）
        let m5 = 300_000.0
        let t0 = 1_700_000_000_000.0
        let t1 = t0 + m5, t2 = t0 + 2 * m5, t3 = t0 + 3 * m5
        let t4 = t0 + 4 * m5, t5 = t0 + 5 * m5, t6 = t0 + 6 * m5, t7 = t0 + 7 * m5
        let pts: [JSONValue] = [
            point(t0, 30.0, 120.0), point(t1, 30.0, 120.0), point(t2, 30.0, 120.0),   // 在家停留 3 点
            point(t3, 30.0005, 120.0005), point(t4, 30.001, 120.001),                 // 外出
            point(t5, 30.0015, 120.0015), point(t6, 30.002, 120.002),
            point(t7, 30.0, 120.0),                                                    // 回家
        ]
        func edge(_ from: Double, _ to: Double, _ a: (Double, Double), _ b: (Double, Double),
                  level: Int) -> JSONValue {
            .object(["from": .string("\(Int64(from))"), "to": .string("\(Int64(to))"),
                     "level": .number(Double(level)),
                     "fromTs": .number(from), "toTs": .number(to),
                     "fromLat": .number(a.0), "fromLng": .number(a.1),
                     "toLat": .number(b.0), "toLng": .number(b.1)])
        }
        func stroke(_ from: Double, _ to: Double, _ a: (Double, Double), _ b: (Double, Double),
                    level: Int, color: String) -> JSONValue {
            .object(["from": .number(from), "to": .number(to), "level": .number(Double(level)),
                     "stroke": .string(color), "width": .number(3),
                     "fromLat": .number(a.0), "fromLng": .number(a.1),
                     "toLat": .number(b.0), "toLng": .number(b.1)])
        }
        return .object([
            "latest": .object(["lat": .number(30.0), "lng": .number(120.0), "acc": .number(10),
                               "ts": .number(t7), "placeName": .string("家")]),
            "points": .array(pts),
            "segments": .array([.array(pts)]),
            "sections": .array([
                .object(["kind": .string("stay"), "start": .number(t0), "end": .number(t3),
                         "durationMs": .number(t3 - t0), "anchorTs": .number(t0),
                         "anchorLat": .number(30.0), "anchorLng": .number(120.0), "pointCount": .number(3)]),
                .object(["kind": .string("move"), "start": .number(t3), "end": .number(t6),
                         "durationMs": .number(t6 - t3), "anchorTs": .null,
                         "anchorLat": .null, "anchorLng": .null, "pointCount": .number(4)]),
                .object(["kind": .string("observation"), "start": .number(t6), "end": .number(t7),
                         "durationMs": .number(t7 - t6), "anchorTs": .number(t7),
                         "anchorLat": .number(30.0), "anchorLng": .number(120.0), "pointCount": .number(2)]),
            ]),
            "strokes": .array([
                stroke(t3, t4, (30.0005, 120.0005), (30.001, 120.001), level: 1, color: "#B09ADE"),
                stroke(t4, t5, (30.001, 120.001), (30.0015, 120.0015), level: 1, color: "#B09ADE"),
                stroke(t5, t6, (30.0015, 120.0015), (30.002, 120.002), level: 1, color: "#B09ADE"),
                // 回程与去程几何重叠 → 第二次经过，用第二色
                stroke(t6, t7, (30.002, 120.002), (30.0, 120.0), level: 2, color: "#9276CE"),
            ]),
            "breaks": .array([]),
            "rejected": .number(0),
            "stops": .array([.object(["lat": .number(30.0), "lng": .number(120.0),
                                      "arriveAt": .number(t0), "leaveAt": .number(t3), "pointCount": .number(3)])]),
            // V4.12.6 今日行程 · 地点汇总：家（15 min）+ 回家（t6–t7 只有 5 min 不成行 → 不列）
            "visits": .array([
                .object(["id": .string("stay/\(Int64(t0))"), "kind": .string("stay"), "name": .string("家"),
                         "start": .number(t0), "end": .number(t3), "durationMs": .number(t3 - t0),
                         "firstId": .string("\(Int64(t0))"), "lastId": .string("\(Int64(t3))"),
                         "lat": .number(30.0), "lng": .number(120.0)]),
            ]),
            "itineraryStatus": .string("ok"),
            "itineraryEdges": .array([
                edge(t3, t4, (30.0005, 120.0005), (30.001, 120.001), level: 1),
                edge(t4, t5, (30.001, 120.001), (30.0015, 120.0015), level: 1),
                edge(t5, t6, (30.0015, 120.0015), (30.002, 120.002), level: 1),
                edge(t6, t7, (30.002, 120.002), (30.0, 120.0), level: 2),
            ]),
            "itineraryBreaks": .number(0),
            "serverTime": .number(t7 + 60_000),
        ])
    }

    /// 本机时区当天 0 点的毫秒值（桩内生成 now 相对日期用；客户端 TimeText 同口径）
    private static func startOfDayMs(_ ts: Double) -> Double {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let start = calendar.startOfDay(for: Date(timeIntervalSince1970: ts / 1000))
        return start.timeIntervalSince1970 * 1000
    }

    /// 「YYYY-MM-DD」日期键（北京时间；客户端 TimeText.dayKey / 服务端 bjt_day_key 同口径）
    private static func dayKeyMs(_ ts: Double) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let comps = calendar.dateComponents([.year, .month, .day],
                                            from: Date(timeIntervalSince1970: ts / 1000))
        return String(format: "%04d-%02d-%02d", comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
    }

    /// 近 7 天概况：三项指标 + 7 天 daily（最后一天=今天，有报平安）。
    /// 日期/区间必须按 now 相对生成——真实服务端的窗口与 _day_label 都以「服务端今天」
    /// 为基准，固定日期会随日期漂移失真（2026-12-20 Task 47 模拟器实测）。
    private static func handleActivityStats(_: Request) throws -> JSONValue {
        // serverTime 必须取整毫秒：Millis 解码是 Int64，带小数的 Double（Date()*1000）
        // 会让整包 decode 失败 → 客户端 loadFailed（Task 47 实测教训，下同）。
        let now = Double(Int64(Date().timeIntervalSince1970 * 1000))
        let todayStart = startOfDayMs(now)
        func day(_ index: Int, _ peace: Int) -> JSONValue {
            let dayStart = todayStart - Double(6 - index) * 86_400_000
            let key = dayKeyMs(dayStart + 12 * 3_600_000)
            let month = Int(key.dropFirst(5).prefix(2)) ?? 12
            let dayNum = Int(key.suffix(2)) ?? 1
            return .object(["date": .string(key),
                            "label": .string("\(month)月\(dayNum)日"),
                            "peaceCount": .number(Double(peace))])
        }
        let firstKey = dayKeyMs(todayStart - 6 * 86_400_000 + 12 * 3_600_000)
        let lastKey = dayKeyMs(todayStart + 12 * 3_600_000)
        func dot(_ key: String) -> String {
            let month = Int(key.dropFirst(5).prefix(2)) ?? 1
            let dayNum = key.suffix(2)
            return "\(month).\(dayNum)"
        }
        return .object([
            "range": .object(["startMs": .number(todayStart - 6 * 86_400_000),
                              "endMs": .number(todayStart + 86_400_000),
                              "label": .string("\(dot(firstKey)) – \(dot(lastKey))")]),
            "metrics": .object(["peaceDays": .number(1), "outingDays": .number(1),
                                "greetSent": .number(2), "greetReplied": .number(1)]),
            "daily": .array([day(0, 0), day(1, 0), day(2, 0),
                             day(3, 0), day(4, 0), day(5, 0),
                             day(6, 1)]),
            "serverTime": .number(now),
        ])
    }

    /// 按日明细：今天一组（久未出门 + 地点离开）+ 问候条目（canReply=true 收件人）。
    /// 动态主体同 feedList 桩口径：夹具创建者（本机视角「别的家人」）。
    /// 条目时间戳必须按 now 相对生成（今天正午/昨天正午）：客户端分组标签由
    /// TimeText.dayLabel(updatedAt, now) 现算——固定旧时间戳会渲染成「M月d日」，
    /// 「今天/昨天」分组永不出现（2026-12-20 Task 47 模拟器实测）。取正午保证
    /// dayKey 稳定落在对应日（不受运行时刻与零点边界影响）。
    private static func handleActivityHistory(_ request: Request) throws -> JSONValue {
        let other = State.shared.members.first?.name ?? "妈妈"
        let todayNoon = startOfDayMs(Date().timeIntervalSince1970 * 1000) + 12 * 3_600_000
        let yesterdayNoon = todayNoon - 24 * 3_600_000
        func item(_ id: String, kind: String, at: Double, text: String,
                  extra: [String: JSONValue] = [:]) -> JSONValue {
            var dict: [String: JSONValue] = [
                "id": .string(id), "refId": .number(1), "kind": .string(kind),
                "at": .number(at), "updatedAt": .number(at),
                "whoId": .number(1), "whoName": .string(other), "isSelf": .bool(false),
                "text": .string(text), "state": .string(""),
                "place": .null, "messageId": .null, "body": .null, "replied": .null,
                "canReply": .null, "hours": .null, "careMessageId": .null, "careBody": .null,
                "sosId": .null, "sosState": .null, "hasLocation": .null,
            ]
            for (key, value) in extra { dict[key] = value }
            return .object(dict)
        }
        return .object([
            "groups": .array([
                .object(["date": .string(dayKeyMs(todayNoon)), "label": .string("今天"), "items": .array([
                    item("evt-91", kind: "inactivity", at: todayNoon,
                         text: "\(other)近 12 小时未记录到外出",
                         extra: ["hours": .number(12),
                                 "careMessageId": .number(31),
                                 "careBody": .string("好久没出门了，注意安全")]),
                    item("evt-92", kind: "place", at: todayNoon + 60_000,
                         text: "\(other)已回到 家",
                         extra: ["place": .object(["placeId": .number(1), "placeName": .string("家"),
                                                   "action": .string("in"), "isHome": .bool(true)])]),
                ])]),
                .object(["date": .string(dayKeyMs(yesterdayNoon)), "label": .string("昨天"), "items": .array([
                    item("msg-71", kind: "greet", at: yesterdayNoon,
                         text: "\(other)向你发了问候：记得吃药",
                         extra: ["messageId": .number(21), "body": .string("记得吃药"),
                                 "replied": .bool(false), "canReply": .bool(true),
                                 "state": .string("等待回复")]),
                ])]),
            ]),
            "serverTime": .number(Double(Int64(Date().timeIntervalSince1970 * 1000))),
        ])
    }

    private static func handleMessageSend(_ request: Request) throws -> JSONValue {
        try requireToken(request)
        State.shared.messageSeq += 1
        let toUserId = request.data.objectValue?["toUserId"]?.numberValue ?? 0
        let text = request.data.objectValue?["text"]?.stringValue ?? ""
        return .object(["id": .number(Double(State.shared.messageSeq)), "kind": .string("greet"),
                        "senderId": .number(1), "recipientId": .number(toUserId),
                        "body": .string(text), "origin": .string("manual"),
                        "reply": .string(""), "repliedAt": .number(0),
                        "createdAt": .number(1_700_000_260_000), "canReply": .bool(false)])
    }

    private static func handleMessageReply(_ request: Request) throws -> JSONValue {
        try requireToken(request)
        let id = request.data.objectValue?["messageId"]?.numberValue ?? 21
        let text = request.data.objectValue?["text"]?.stringValue ?? ""
        return .object(["id": .number(id), "kind": .string("greet"),
                        "senderId": .number(2), "recipientId": .number(1),
                        "body": .string("记得吃药"), "origin": .string("manual"),
                        "reply": .string(text), "repliedAt": .number(1_700_000_270_000),
                        "createdAt": .number(1_700_000_100_000), "canReply": .bool(false)])
    }

    private static func handleSOSGet(_: Request) throws -> JSONValue {
        sosItem(sosResponded: State.shared.sosResponded, viewerIsSelf: false,
                canRespond: !State.shared.sosResponded)
    }

    private static func handleSOSRespond(_ request: Request) throws -> JSONValue {
        try requireToken(request)
        guard !State.shared.sosResponded else {
            throw StubError(code: 9027, message: "这条求助已响应")
        }
        State.shared.sosResponded = true
        return sosItem(sosResponded: true, viewerIsSelf: false, canRespond: false)
    }

    /// SOS 公开形态（README：hasLocation=false 时 lat/lng/acc 为 null、locationAt=0；
    /// canRespond/isSelf 相对查看者；响应后带响应人）。发起人取夹具家庭的创建者名
    /// （join 夹具下即本机视角的「别的家人」），与 feedList 桩的动态主体一致。
    private static func sosItem(sosResponded: Bool, viewerIsSelf: Bool, canRespond: Bool) -> JSONValue {
        .object(["id": .number(5), "userId": .number(1),
                 "userName": .string(State.shared.members.first?.name ?? "妈妈"),
                 "lat": .number(30.0), "lng": .number(120.0), "acc": .number(10),
                 "locationAt": .number(1_700_000_250_000), "hasLocation": .bool(true),
                 "state": .string(sosResponded ? "responded" : "pending"),
                 "createdAt": .number(1_700_000_250_000),
                 "responderId": sosResponded ? .number(2) : .null,
                 "responderName": sosResponded ? .string("测试我") : .null,
                 "respondedAt": sosResponded ? .number(1_700_000_280_000) : .number(0),
                 "isSelf": .bool(viewerIsSelf), "canRespond": .bool(canRespond)])
    }

    /// /family/members/me（Task 35：改称呼/电话；修复轮 I-3）。
    /// nil 字段不改（UpdateMeRequest 口径）：displayName 缺省回落**设备成员**的现值
    /// （R-rt-12：按 deviceMemberId 定位，不再按角色字符串找下标），不再无条件顶成角色
    /// 默认名。电话只对本次响应回显（userJSON 固定空电话，不改它，避免影响其它用例对
    /// 「未设置电话」的断言）。
    private static func handleMembersMe(_ request: Request) throws -> JSONValue {
        try requireToken(request)
        let state = State.shared
        let name = str(request.data, "displayName")
        let phone = str(request.data, "phone")
        let me = state.deviceMember
        let id = me?.id ?? 1
        let currentName = me?.name
        let fallbackRole = me?.role ?? state.ownerRole ?? "child"
        let resolvedName = name ?? currentName ?? (fallbackRole == "parent" ? "测试爸妈" : "测试我")
        var user = userJSON(id: id, name: resolvedName)
        if let phone {
            var fields = user.objectValue ?? [:]
            fields["phone"] = .string(phone)
            user = .object(fields)
        }
        return user
    }

    /// /family/update（Task 35：改家庭名；未入家庭给 9028）。
    private static func handleFamilyUpdate(_ request: Request) throws -> JSONValue {
        try requireToken(request)
        let state = State.shared
        guard state.familyName != nil else {
            throw StubError(code: 9028, message: "请先创建或加入家庭")
        }
        if let name = str(request.data, "name"), !name.isEmpty {
            state.familyName = name
        }
        return snapshotJSON(myRole: state.deviceMember?.role ?? state.ownerRole ?? "child")
    }

    /// /family/members/remove（Task 35：移出成员；修复轮 I-2）。
    /// R-rt-12：按请求体 userId 直接在 members 里定位删除（id 稳定不漂移，不再下标换算）。
    /// 成员不存在与删除本机成员都按真实服务端语义给 9028（移出自己走退出家庭/注销账号，
    /// 不经本端点）。
    private static func handleMembersRemove(_ request: Request) throws -> JSONValue {
        try requireToken(request)
        let state = State.shared
        let userId = Int(request.data.objectValue?["userId"]?.numberValue ?? 0)
        guard let index = state.members.firstIndex(where: { $0.id == userId }) else {
            throw StubError(code: 9028, message: "该成员不在家庭中")
        }
        if userId == state.deviceMemberId {
            throw StubError(code: 9028, message: "该成员不在家庭中")
        }
        state.members.remove(at: index)
        state.familyVersion += 1
        return snapshotJSON(myRole: state.deviceMember?.role ?? state.ownerRole ?? "child")
    }

    /// /family/delete（V4.12.5 G 组；镜像 families.delete_family 四态）：
    /// 非创建者 / familyId≠1 → DENIED；仍有其他成员 → MEMBERS_REMAIN；版本不符 → RELOAD；
    /// 仅剩本人且版本一致 → DELETED，清家庭状态（地点与久未出门回默认，与 reset 同款），
    /// 同幂等键重试仍回 DELETED。
    private static func handleFamilyDelete(_ request: Request) throws -> JSONValue {
        try requireToken(request)
        let state = State.shared
        let familyId = Int(request.data.objectValue?["familyId"]?.numberValue ?? 0)
        let expected = Int(request.data.objectValue?["expectedVersion"]?.numberValue ?? -1)
        let key = str(request.data, "idempotencyKey") ?? ""
        if state.familyName == nil {
            if let deleted = state.deletedFamilyKey, deleted == key, familyId == 1 {
                return .object(["result": .string("DELETED"), "home": .string("guest"),
                                "billingMutation": .bool(false)])
            }
            return .object(["result": .string("DENIED")])
        }
        let myRole = state.deviceMember?.role ?? state.ownerRole ?? "child"
        guard familyId == 1, state.ownerRole == myRole else {
            return .object(["result": .string("DENIED")])
        }
        if state.members.count > 1 {
            return .object(["result": .string("MEMBERS_REMAIN"),
                            "memberCount": .number(Double(state.members.count))])
        }
        guard expected == state.familyVersion else {
            return .object(["result": .string("RELOAD"),
                            "version": .number(Double(state.familyVersion))])
        }
        state.familyName = nil
        state.familyCode = nil
        state.ownerRole = nil
        state.members = []
        state.deviceMemberId = nil
        state.places = [StubPlace.home()]
        state.inactivityEnabled = true
        state.inactivityHours = 12
        state.inactivitySendMessage = true
        state.deletedFamilyKey = key
        return .object(["result": .string("DELETED"), "home": .string("guest"),
                        "billingMutation": .bool(false)])
    }

    // MARK: Task 36（地点 / 久未出门 / 家庭消息）

    /// /family/inactivity（按请求存 enabled/hours/sendMessage 三项，快照按状态渲染——
    /// 设置页摘要保存后立即生效；镜像 families.py 的字段名，hours/message 校验由客户端先行）。
    private static func handleInactivity(_ request: Request) throws -> JSONValue {
        _ = try requireToken(request)
        let state = State.shared
        guard state.familyName != nil else {
            throw StubError(code: 9028, message: "请先创建或加入家庭")
        }
        state.inactivityEnabled = request.data.objectValue?["enabled"]?.boolValue ?? true
        state.inactivityHours = (request.data.objectValue?["hours"]?.numberValue).map { Int($0) } ?? 12
        state.inactivitySendMessage = request.data.objectValue?["sendMessage"]?.boolValue ?? true
        return snapshotJSON(myRole: state.deviceMember?.role ?? state.ownerRole ?? "child")
    }

    /// /family/places/save（镜像 places.py 口径：带 id 找不到 → 9028「地点不存在」；
    /// 同名 → 「已有同名地点，请换个名称」；第 6 个 → 「常用地点最多 5 个」；
    /// 新建未带坐标 → 「请在地图上选择地点位置」；编辑未带坐标沿用原坐标；
    /// 「家」只改地址/位置/半径，名称固定）。
    private static func handlePlacesSave(_ request: Request) throws -> JSONValue {
        _ = try requireToken(request)
        let state = State.shared
        guard state.familyName != nil else {
            throw StubError(code: 9028, message: "请先创建或加入家庭")
        }
        let requestedId = request.data.objectValue?["id"]?.numberValue.map { Int($0) }
        let existing = requestedId.flatMap { id in state.places.first(where: { $0.id == id }) }
        // R-47 修复轮：绑定改为比较判断——`if let requestedId` 的绑定值未被使用，
        // Debug 构建报 immutable value never used（Task 47 修复轮必修 3）。
        if requestedId != nil, existing == nil {
            throw StubError(code: 9028, message: "地点不存在")
        }
        let lat = request.data.objectValue?["lat"]?.numberValue
        let lng = request.data.objectValue?["lng"]?.numberValue
        let radius = (request.data.objectValue?["radius"]?.numberValue).map { Int($0) }
            ?? existing?.radius ?? 200
        let name = existing?.isHome == true
            ? existing!.name
            : (str(request.data, "name") ?? "")
        let address = existing?.isHome == true
            ? (str(request.data, "address") ?? existing!.address)
            : (str(request.data, "address") ?? "")
        if state.places.contains(where: { $0.name == name && $0.id != existing?.id }) {
            throw StubError(code: 9028, message: "已有同名地点，请换个名称")
        }
        if let existing {
            var updated = existing
            updated.name = name
            updated.address = address
            updated.radius = radius
            if let lat, let lng {
                updated.lat = lat
                updated.lng = lng
            }
            state.places = state.places.map { $0.id == existing.id ? updated : $0 }
        } else {
            guard let lat, let lng else {
                throw StubError(code: 9028, message: "请在地图上选择地点位置")
            }
            guard state.places.count < 5 else {
                throw StubError(code: 9028, message: "常用地点最多 5 个")
            }
            let nextId = (state.places.map(\.id).max() ?? 1) + 1
            state.places.append(StubPlace(id: nextId, name: name, address: address,
                                          lat: lat, lng: lng, radius: radius, isHome: false))
        }
        return snapshotJSON(myRole: state.deviceMember?.role ?? state.ownerRole ?? "child")
    }

    /// /family/places/delete（镜像 places.py：不存在的 id → 9028「地点不存在」；
    /// 「家」→ 9028「「家」不能删除，可以修改位置和范围」；其余按 id 删除，不误删全部）。
    private static func handlePlacesDelete(_ request: Request) throws -> JSONValue {
        _ = try requireToken(request)
        let state = State.shared
        let id = request.data.objectValue?["id"]?.numberValue.map { Int($0) } ?? 0
        guard let place = state.places.first(where: { $0.id == id }) else {
            throw StubError(code: 9028, message: "地点不存在")
        }
        if place.isHome {
            throw StubError(code: 9028, message: "「家」不能删除，可以修改位置和范围")
        }
        state.places.removeAll(where: { $0.id == id })
        return snapshotJSON(myRole: state.deviceMember?.role ?? state.ownerRole ?? "child")
    }

    /// /family/log（Task 36：两页演示——第一页 50 条满页可续拉，第二页 3 条后到底）。
    private static func handleFamilyLog(_ request: Request) throws -> JSONValue {
        _ = try requireToken(request)
        // 两页演示：第一页 50 条（页满），第二页 3 条后到底
        let before = request.data.objectValue?["before"]?.numberValue ?? 0
        var items: [JSONValue] = []
        if before == 0 {
            for index in (0..<50).reversed() {
                items.append(.object(["id": .number(Double(100 - index)),
                                      "title": .string("第 \(100 - index) 条家庭消息"),
                                      "detail": .string("幸福一家"),
                                      "createdAt": .number(1_700_000_100_000 + Double(index) * 1_000)]))
            }
        } else {
            for index in (0..<3).reversed() {
                items.append(.object(["id": .number(Double(10 - index)),
                                      "title": .string("第 \(10 - index) 条家庭消息"),
                                      "detail": .string("幸福一家"),
                                      "createdAt": .number(1_690_000_000_000 + Double(index) * 1_000)]))
            }
        }
        return .array(items)
    }

    /// 意见反馈：显式返回 id（默认 handleOK 的空 result 也能走通，但显式桩可断言提交载荷）
    private static func handleFeedbackSubmit(_ request: Request) throws -> JSONValue {
        let fields = request.data.objectValue?["fields"]?.objectValue ?? [:]
        guard let content = fields["content"]?.stringValue, !content.isEmpty else {
            throw StubError(code: 9028, message: "反馈内容不能为空")
        }
        return .object(["id": .number(1)])
    }
}
#endif
