import AuthenticationServices
import CoreKit
import Foundation
import GuardianCore
import Security

// MARK: - Apple 登录（spec §5.8 登录弹层的数据面；UI 见 GuardianKit.AppleLoginSheet）
// 链路：随机 nonce（SecRandomCopyBytes）→ SHA256 进授权请求 → identityToken + 姓名
// → POST /api/v1/family/session → SessionStore.signIn；启动时 getCredentialState 复核。

@MainActor
public final class AccountService: ObservableObject {
    private let api: GuardianCore.EncryptedAPIClient
    private let session: SessionStore
    /// 当前授权请求的 nonce 原始串（只存内存；摘要发给 Apple，不落日志）
    private var pendingNonceRaw: String?
    /// Apple `sub` 的 Keychain 键（启动复核 getCredentialState 用）
    private static let appleSubKey = "zaizhe.appleSub"

    /// 是否已绑定 Apple 账号（Keychain 有 appleSub）。「我的」页绑定入口的已绑/未绑两态用。
    public var isAppleLinked: Bool {
        guard let sub = KeychainStore.get(Self.appleSubKey) else { return false }
        return !sub.isEmpty
    }

    public init(api: GuardianCore.EncryptedAPIClient, session: SessionStore) {
        self.api = api
        self.session = session
    }

    /// 32 字节随机数的小写十六进制串（SHA256 摘要可测部分在 GuardianCore.AppleNonce）
    public static func makeNonce() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "SecRandomCopyBytes 失败")
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// SignInWithAppleButton 的 onRequest 入口：注入 nonce 摘要与 fullName scope
    public func prepare(_ request: inout ASAuthorizationAppleIDRequest) {
        let raw = Self.makeNonce()
        pendingNonceRaw = raw
        request.requestedScopes = [.fullName]
        request.nonce = AppleNonce.sha256(of: raw)
    }

    /// SignInWithAppleButton 的 onCompletion 入口：取 identityToken + 姓名 → family/session。
    /// 成功返回 User；失败抛 APIError（`message` 供登录弹层错误框展示）
    public func completeSignIn(_ result: Result<ASAuthorization, Error>) async throws -> User {
        guard case .success(let authorization) = result,
              let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let tokenData = credential.identityToken else {
            // 用户取消系统授权框 / 凭证缺失：统一可重试文案（原始错误不透出）
            throw APIError(code: 9000, message: "Apple 登录未完成，请重试")
        }
        let identityToken = String(decoding: tokenData, as: UTF8.self)
        let name = AppleDisplayName.from(
            familyName: credential.fullName?.familyName,
            givenName: credential.fullName?.givenName)
        return try await signIn(identityToken: identityToken, name: name, appleSub: credential.user)
    }

    /// family/session 往返 → SessionStore.signIn（host 测试经 URLProtocol 桩覆盖本方法）。
    /// appleSub 传 nil = 不记录（R-iOS-38：`--dev-login` 用假身份换来的会话没有真实
    /// Apple sub，写进 Keychain 后启动复核必得 .notFound，会把刚登进去的开发会话清掉）
    @discardableResult
    public func signIn(identityToken: String, name: String?, appleSub: String?) async throws -> User {
        let result = try await api.postPublic(
            APIEndpoint.familySession,
            body: SessionStartFamilyRequest(identityToken: identityToken, name: name),
            as: SessionResult.self)
        session.signIn(token: result.token, user: result.user)
        if let appleSub, !appleSub.isEmpty {
            KeychainStore.set(appleSub, for: Self.appleSubKey)
        }
        return result.user
    }

    /// 匿名会话（方案 A，2026-12-22）：无令牌启动时按设备身份换会话。
    /// 不写 appleSub（未绑定 Apple，启动复核不介入）；服务端按 adhead deviceId 查/建用户。
    /// 失败原样抛出（调用方 SessionStore.bootstrap 决定留在 .unknown 还是 .notLoggedIn）。
    @discardableResult
    public func signInAnonymously() async throws -> User {
        let result = try await api.postPublic(APIEndpoint.familySessionAnonymous,
                                              body: EmptyBody(), as: SessionResult.self)
        // resolveState=false：状态停 .unknown，由 SessionStore.bootstrap 紧接着拉快照定结论
        //（同设备匿名登录拿回的是同一账号，可能已有家庭；先落 .noFamily 会闪创建页，row=21）
        session.signIn(token: result.token, user: result.user, resolveState: false)
        return result.user
    }

    /// 启动复核：Keychain 有 appleSub 时 getCredentialState——revoked / notFound /
    /// transferred 都清会话登出（R-iOS-37：`.transferred` = 设备上换了 Apple ID，
    /// 旧会话属于前一个账号，必须按新用户处理，计划原文「transferred 保留」是缺陷；
    /// authorized 保留；复核失败不阻塞启动，下次启动再查）
    public func verifyAppleCredentialOnLaunch() async {
        guard let appleSub = KeychainStore.get(Self.appleSubKey), !appleSub.isEmpty else { return }
        do {
            let state = try await ASAuthorizationAppleIDProvider().credentialState(forUserID: appleSub)
            switch state {
            case .revoked, .notFound, .transferred:
                // 三种失效态统一登出后换匿名会话（方案 A）：令牌与快照随 signOut() 清空，
                // appleSub 一并移除；bootstrap 的无令牌路径会拿回设备匿名身份，
                // 用户仍可用（功能受订阅门控制），需要时再去「我的」重新绑定 Apple。
                // reestablish（非 signOut）：状态回 .unknown，根视图停加载页，不闪创建页（row=21）。
                // 不在此处 bootstrap——调用方（AppContainer.boot）紧接着调 session.bootstrap()，
                // 在同一次调用里完成匿名登录 + 拉快照；这里多做一次只会多一跳 .noFamily。
                session.reestablish()
                KeychainStore.remove(Self.appleSubKey)
            case .authorized:
                break
            @unknown default:
                break
            }
        } catch {
            // F5：只记 localizedDescription（与 devLoginIfRequested 同口径），不透原始错误
            Log.warn("[Account] Apple 凭证复核失败: \(error.localizedDescription)")
        }
    }

    #if DEBUG
    /// 契约 §9：`--dev-login` + 环境变量 `ZAIZHE_DEV_IDENTITY_TOKEN` 跳过 Apple 授权弹层
    /// 直接走 family/session；Release 不编译本段（服务端「非 prod 才允许」的开发 JWKS 覆盖配套）。
    /// R-iOS-38：appleSub 传 nil（不写 Keychain）并先移除残留值，避免启动复核
    /// `.notFound` 把刚登进去的开发会话清掉；失败打 warn 后原样抛出
    /// （日志只含 localizedDescription，不得出现 identityToken）。
    @discardableResult
    public func devLoginIfRequested() async throws -> Bool {
        let processInfo = ProcessInfo.processInfo
        guard processInfo.arguments.contains("--dev-login"),
              let token = processInfo.environment["ZAIZHE_DEV_IDENTITY_TOKEN"],
              !token.isEmpty else { return false }
        KeychainStore.remove(Self.appleSubKey)
        do {
            _ = try await signIn(identityToken: token, name: nil, appleSub: nil)
            // R-47-6（Task 47 修复轮）：成功分支补一行 info 日志——e2e.sh 启动后以
            // 「[Account] 开发登录成功」为开发登录已完成的断言锚点（Debug 编译本段独有，
            // 不影响 Release；不含令牌）。
            Log.info("[Account] 开发登录成功")
            return true
        } catch {
            Log.warn("[Account] 开发登录失败: \(error.localizedDescription)")
            throw error
        }
    }
    #endif
}
