import Combine
import CoreKit
import Foundation
import GuardianCore

/// 会话令牌与家庭会话状态（Task 26；契约 §9）。
/// 令牌存 Keychain（键 zaizhe.session.token）；9021 → 清令牌回未登录（契约 §5）。
/// bootstrap 的映射：snapshot == nil → noFamily；有快照 → inFamily(role:)；
/// AccountService（Task 29）登录成功后调 signIn。
/// 本类型是家庭快照的唯一事实源（跨计划裁定）：`apply(snapshot:)`/`signOut()` 是快照的
/// 唯二写入口，`apply(user:)`（修复轮 F2）是资料单点更新入口；Task 29 的 FamilyService
/// 持有本类型并写穿（调用 apply/signOut），自己不再发布 snapshot/me；
/// RootView 与各页面继续读 `session.snapshot`/`session.state`。
@MainActor
public final class SessionStore: ObservableObject {
    /// Keychain 键（EncryptedAPIClient.tokenProvider 直接读它，避免构造环）
    public static let tokenKey = "zaizhe.session.token"

    /// 供 EncryptedAPIClient(tokenProvider:) 注入：直接读 Keychain（无构造环）。
    public static let keychainTokenProvider: () -> String? = { KeychainStore.get(tokenKey) }

    @Published public private(set) var state: SessionState = .unknown
    @Published public private(set) var user: User?
    /// 最近一次家庭快照（apply/bootstrap 写入；signOut 清空）
    @Published public private(set) var snapshot: FamilySnapshot?

    private let client: EncryptedAPIClient
    /// 修复轮 E3：重入防护（启动与网络恢复重试并发时不再发第二个请求）。
    private var isBootstrapping = false
    /// 匿名会话提供者（方案 A，2026-12-22）：无令牌时调它换会话；nil = 不支持匿名（回到 .notLoggedIn）。
    /// 由 AppContainer 注入 AccountService.signInAnonymously——SessionStore 不能直接持有
    /// AccountService（后者持有本类型，会构造环）。
    public var anonymousSignIn: (() async throws -> User)?

    /// bootstrap 结果的旁路订阅（测试反馈 12.22/12.24 表 row=16）：`fetchSnapshot()` 成功后
    /// 把整个 `BootstrapResult` 交给订阅者——`FamilyService` 用它回填 `pendingSos` /
    /// `entitlement`。此前冷启动只走 `SessionStore.bootstrap()`，这两个字段要等第一次
    /// `FamilyService.bootstrap()`（登录后或手动刷新）才有值，导致**冷启动时待响应 SOS
    /// 不显示、全屏警示层不弹**。SessionStore 不直接持有 FamilyService（构造环），走回调。
    private var bootstrapObservers: [(BootstrapResult) -> Void] = []

    /// 订阅 bootstrap 结果（幂等：同一闭包标识重复注册不叠加；FamilyService init 时挂一次）
    public func onBootstrapResult(_ handler: @escaping (BootstrapResult) -> Void) {
        bootstrapObservers.append(handler)
    }

    public init(client: EncryptedAPIClient) {
        self.client = client
    }

    public var hasToken: Bool {
        guard let token = KeychainStore.get(Self.tokenKey) else { return false }
        return !token.isEmpty
    }

    /// 启动 bootstrap：无令牌 → 匿名会话 → 拉快照；9021 → reestablish()（清令牌、状态回
    /// .unknown 不闪创建页）→ 同样走匿名；网络失败保持现状不打断启动（恢复后由调用方再试）。
    /// 请求进行中时再次调用直接返回（修复轮 E3）。
    ///
    /// 测试反馈（12.24 表 row=21「打开 App 闪一下创建页再跳到我的家庭」）：此前匿名登录后
    /// 状态先落 `.noFamily`（根视图渲染「创建我的家庭」首页），要等调用方再调一次 bootstrap
    /// 才切 `.inFamily`。匿名会话按 deviceId upsert，同一设备拿回的是同一账号——登录成功
    /// 后**同一次调用内**接着拉快照，结论（noFamily / inFamily）落地前状态保持 `.unknown`
    /// （根视图停中性加载页）。
    public func bootstrap() async {
        guard !isBootstrapping else { return }
        isBootstrapping = true
        defer { isBootstrapping = false }
        if !hasToken {
            guard await signInAnonymously() else { return }
        }
        await fetchSnapshot()
    }

    /// 带令牌拉家庭快照：snapshot → .inFamily；无 → .noFamily；9021 → 换匿名后重拉一次。
    private func fetchSnapshot() async {
        do {
            let result = try await client.post(APIEndpoint.familyBootstrap,
                                               body: EmptyBody(),
                                               as: BootstrapResult.self)
            user = result.user
            if let snapshot = result.snapshot {
                apply(snapshot: snapshot)
            } else {
                snapshot = nil
                state = .noFamily
            }
            // 旁路通知（FamilyService 回填 pendingSos/entitlement；见 bootstrapObservers 注释）
            for observer in bootstrapObservers { observer(result) }
        } catch let error as APIError where error.isUnauthenticated {
            reestablish()
            if await signInAnonymously() { await fetchSnapshot() }
        } catch {
            Log.warn("[Session] bootstrap 失败（保持当前状态）: \(error.localizedDescription)")
        }
    }

    /// 换匿名会话（登录部分）。成功 true；状态回 `.unknown` 等快照结论——不把 signIn()
    /// 置的 `.noFamily` 泄漏给根视图。失败落 `.notLoggedIn`（根视图落未加入家庭首页，
    /// 网络恢复后 AppContainer 的重试判据会再调 bootstrap）；服务端拒绝（9028 缺设备号等）
    /// 同样 `.notLoggedIn` 并记日志。
    private func signInAnonymously() async -> Bool {
        guard let signIn = anonymousSignIn else {
            state = .notLoggedIn
            return false
        }
        do {
            _ = try await signIn()
            state = .unknown
            return true
        } catch {
            Log.warn("[Session] 匿名会话失败: \(error.localizedDescription)")
            state = .notLoggedIn
            return false
        }
    }

    /// Task 29 AccountService 登录成功后调用：令牌入 Keychain。
    /// `resolveState: false`（匿名会话路径）：状态回 `.unknown` 由紧随其后的 bootstrap 拉
    /// 快照定结论——不先落 `.noFamily`（根视图会闪一帧「创建我的家庭」，测试反馈 row=21）。
    public func signIn(token: String, user: User, resolveState: Bool = true) {
        KeychainStore.set(token, for: Self.tokenKey)
        self.user = user
        snapshot = nil
        state = resolveState ? .noFamily : .unknown
    }

    /// 清令牌回未登录（用户登出 / 注销账号）。
    public func signOut() {
        KeychainStore.remove(Self.tokenKey)
        user = nil
        snapshot = nil
        state = .notLoggedIn
    }

    /// 令牌失效（9021 / Apple 凭证失效）**立即换匿名会话**时用：同样清令牌与快照，但状态
    /// 回 `.unknown` 而不是 `.notLoggedIn`——根视图在 `.unknown` 期间渲染中性加载页。
    /// 测试反馈（12.24 表 row=21「打开 App 闪退直达我的家庭」）：此前这里调 signOut()，
    /// 状态先落 `.notLoggedIn`（根视图切「创建我的家庭」首页一帧），bootstrap 再切
    /// `.noFamily`，随后真正快照到位 `.inFamily`——已有家庭的用户看到的是「闪一下
    /// 创建页再跳到家庭页」。`.unknown` 让根视图整段停在加载页，结论落地再切。
    public func reestablish() {
        KeychainStore.remove(Self.tokenKey)
        user = nil
        snapshot = nil
        state = .unknown
    }

    /// Task 29 FamilyService 拿到快照后调用（建家/加入/成员变动）。
    public func apply(snapshot: FamilySnapshot) {
        user = snapshot.me
        self.snapshot = snapshot
        state = .inFamily(role: FamilyRole(rawValue: snapshot.family.myRole) ?? .child)
    }

    /// 修复轮 F2：资料单点更新写入口（apply(snapshot:)/signOut() 之外的第三个写入口）。
    /// /family/members/me 与 /avatar 返回新资料后由 FamilyService 调用。
    /// 测试反馈（12.22 表 row=27）：换头像后提示成功但页面仍显示旧图——所有页面读的是
    /// `snapshot.me` / `snapshot.members[]`，只写 `user` 不会刷新它们。这里同步把快照里
    /// 本人条目替换掉（members 里 isSelf 的那条 + me），页面即时重绘。
    public func apply(user newUser: User) {
        user = newUser
        if let snap = snapshot {
            snapshot = snap.replacingMe(with: newUser)
        }
    }
}
