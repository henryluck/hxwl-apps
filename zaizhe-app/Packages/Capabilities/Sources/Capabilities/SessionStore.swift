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

    public init(client: EncryptedAPIClient) {
        self.client = client
    }

    public var hasToken: Bool {
        guard let token = KeychainStore.get(Self.tokenKey) else { return false }
        return !token.isEmpty
    }

    /// 启动 bootstrap：无令牌 → notLoggedIn（不发请求）；9021 → 清令牌 → notLoggedIn；
    /// 其他错误保持现状不打断启动（网络恢复后由调用方再试）。
    /// 请求进行中时再次调用直接返回（修复轮 E3）。
    public func bootstrap() async {
        guard !isBootstrapping else { return }
        guard hasToken else {
            state = .notLoggedIn
            return
        }
        isBootstrapping = true
        defer { isBootstrapping = false }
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
        } catch let error as APIError where error.isUnauthenticated {
            signOut()
        } catch {
            Log.warn("[Session] bootstrap 失败（保持当前状态）: \(error.localizedDescription)")
        }
    }

    /// Task 29 AccountService 登录成功后调用：令牌入 Keychain。
    public func signIn(token: String, user: User) {
        KeychainStore.set(token, for: Self.tokenKey)
        self.user = user
        snapshot = nil
        state = .noFamily
    }

    /// 清令牌回未登录（9021 / 用户登出）。
    public func signOut() {
        KeychainStore.remove(Self.tokenKey)
        user = nil
        snapshot = nil
        state = .notLoggedIn
    }

    /// Task 29 FamilyService 拿到快照后调用（建家/加入/成员变动）。
    public func apply(snapshot: FamilySnapshot) {
        user = snapshot.me
        self.snapshot = snapshot
        state = .inFamily(role: FamilyRole(rawValue: snapshot.family.myRole) ?? .child)
    }

    /// 修复轮 F2：资料单点更新写入口（apply(snapshot:)/signOut() 之外的第三个写入口）。
    /// /family/members/me 返回新资料后由 FamilyService 调用——只写 user，
    /// 快照与会话状态不动（快照 members 里的称呼由下次 bootstrap/快照刷新）。
    public func apply(user newUser: User) {
        user = newUser
    }
}
