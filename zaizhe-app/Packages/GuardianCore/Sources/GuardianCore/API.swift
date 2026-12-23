import Foundation

// MARK: - 统一响应包络（服务端 app/errors.py：{ok, code, message, result}）
// 成功：ok=true、code=0、message=""、result=业务数据；失败：ok=false、code=<码>、message=<说明>、无 result。
// 上游（天枢）的 {success, code, msg, data} 已由服务端 remap 成本形状，客户端只认这一种。

public struct APIEnvelope<Result: Decodable>: Decodable {
    public let ok: Bool
    public let code: Int?
    public let message: String?
    public let result: Result?
}

/// 「任意 JSON」占位结果：吞掉任意 result（leave、device/register、埋点上报等不关心数据的接口）。
public struct APIAny: Decodable {
    public init() {}
    public init(from _: Decoder) throws {}
}

// MARK: - 业务错误（HTTP 恒 200，按包络判断；语义判断供调用方分支）

public struct APIError: Error, Decodable, CustomStringConvertible, LocalizedError {
    public let code: Int
    public let message: String

    public init(code: Int, message: String) {
        self.code = code
        self.message = message
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decode(Int.self, forKey: .code)
        message = try c.decodeIfPresent(String.self, forKey: .message) ?? ""
    }

    private enum CodingKeys: String, CodingKey { case code, message }

    public var description: String { "APIError(code=\(code), message=\(message))" }

    /// R-47-5（Task 47 修复轮）：localizedDescription 带上服务端文案与错误码
    /// （「登录已失效，请重新登录［9021］」），全仓约 20 处 `\(error.localizedDescription)`
    /// 日志不再显示成同一句「The operation couldn't be completed…」。
    /// 仅日志消费：错误码不进任何用户可见文案（UI 一律用 `message`）；
    /// 令牌 / 密钥 / 原始响应体不在此出现。
    public var errorDescription: String? {
        message.isEmpty ? "［\(code)］" : "\(message)［\(code)］"
    }

    // 语义判断（README 错误码表）
    /// 9020 需要有效订阅
    public var isSubscriptionRequired: Bool { code == 9020 }
    /// 9021 未登录或会话失效
    public var isUnauthenticated: Bool { code == 9021 }
    /// 9007 限流
    public var isRateLimited: Bool { code == 9007 }
    /// 9023 邀请码无效
    public var isInviteCodeInvalid: Bool { code == 9023 }
    /// 9024 已在家庭中
    public var isAlreadyInFamily: Bool { code == 9024 }
    /// 9025 无权限（仅家庭创建者可操作）
    public var isForbidden: Bool { code == 9025 }
    /// 9026 家庭已满
    public var isFamilyFull: Bool { code == 9026 }
    /// 9027 SOS 已不是待响应状态
    public var isSOSNotPending: Bool { code == 9027 }
    /// 9028 参数业务校验失败
    public var isBusinessInvalid: Bool { code == 9028 }
    /// 9000–9004 内部错误/解密失败/未配置上游凭证/上游不可达/参数类型错误
    public var isServerError: Bool { (9000...9004).contains(code) }
}
// MARK: - 加密 API 客户端（全部服务端调用的唯一通道；业务代码不自己拼请求，契约 §5）

/// 空 body 占位（bootstrap、invite、leave 等无入参接口）。
public struct EmptyBody: Encodable {
    public init() {}
}

public final class EncryptedAPIClient {
    public struct Config {
        public let baseURL: URL
        public let aesKey: String
        public let aesIv: String

        public init(baseURL: URL, aesKey: String, aesIv: String) {
            self.baseURL = baseURL
            self.aesKey = aesKey
            self.aesIv = aesIv
        }
    }

    private let config: Config
    /// 服务根地址（头像等静态资源的相对路径以此拼接；只读）
    public var baseURL: URL { config.baseURL }
    private let adhead: AdheadBuilder
    private let session: URLSession
    private let tokenProvider: () -> String?

    /// `session` 可注入（测试用 URLProtocol 打桩）；`tokenProvider` 返回会话令牌
    /// （AccountService 登录后写入 Keychain，闭包读取）。
    public init(config: Config, adhead: AdheadBuilder, session: URLSession = .shared,
                tokenProvider: @escaping () -> String? = { nil }) {
        self.config = config
        self.adhead = adhead
        self.session = session
        self.tokenProvider = tokenProvider
    }

    // MARK: 会话调用（body 带 token）

    public func post<Body: Encodable, Result: Decodable>(
        _ endpoint: String, body: Body = EmptyBody(), as type: Result.Type
    ) async throws -> Result {
        guard let token = tokenProvider(), !token.isEmpty else {
            throw APIError(code: 9021, message: "尚未登录")   // 本地拦截：无令牌不发网络请求
        }
        return try await perform(endpoint, data: try toJSONObject(body), authenticated: true,
                                 token: token, as: type)
    }

    // MARK: 公开调用（body 不带 token 键；/family/session、/family/lookup、/session/start）

    public func postPublic<Body: Encodable, Result: Decodable>(
        _ endpoint: String, body: Body = EmptyBody(), as type: Result.Type
    ) async throws -> Result {
        try await perform(endpoint, data: try toJSONObject(body), authenticated: false,
                          token: nil, as: type)
    }

    // MARK: 会话可选调用（已登录带 token、未登录保持公开形态）
    //
    // 天枢代理里唯一要写「按用户」服务端状态的端点（store/verify、store/restore）用：
    // 服务端把 expiresAtMs 等权益字段记到请求体 token 的用户上（README：家庭业务身份
    // 只认请求体令牌），未登录（引导后先购买的 after_guide 场景）没有会话可带，
    // 保持公开形态——服务端跳过权益记录，等登录后的补单/恢复购买再记。

    public func postWithOptionalSession<Body: Encodable, Result: Decodable>(
        _ endpoint: String, body: Body = EmptyBody(), as type: Result.Type
    ) async throws -> Result {
        if let token = tokenProvider(), !token.isEmpty {
            return try await perform(endpoint, data: try toJSONObject(body), authenticated: true,
                                     token: token, as: type)
        }
        return try await perform(endpoint, data: try toJSONObject(body), authenticated: false,
                                 token: nil, as: type)
    }

    // MARK: 任意可 JSON 序列化载荷（数盟数组上报、riskExtras 等非 Encodable 结构）
    //
    // 当前无生产调用方（Task 46b 登记：数盟上报已改走 Encodable 的 DigitalUnionItem
    // 数组路径）——按闲置依赖口径保留，供任意可 JSON 序列化载荷（非 Encodable 结构、
    // 运行时拼装的字段）使用。

    public func postRaw<Result: Decodable>(
        _ endpoint: String, data: Any, as type: Result.Type, authenticated: Bool = true
    ) async throws -> Result {
        if authenticated {
            guard let token = tokenProvider(), !token.isEmpty else {
                throw APIError(code: 9021, message: "尚未登录")
            }
            return try await perform(endpoint, data: data, authenticated: true, token: token, as: type)
        }
        return try await perform(endpoint, data: data, authenticated: false, token: nil, as: type)
    }

    // MARK: 传输

    private func perform<Result: Decodable>(
        _ endpoint: String, data: Any, authenticated: Bool, token: String?, as type: Result.Type
    ) async throws -> Result {
        let adheadDict = adhead.makeAdhead()
        let auth = try TianxAES.encryptToBase64(adheadDict, key: config.aesKey, iv: config.aesIv)
        var payload: [String: Any] = ["data": data]
        if authenticated { payload["token"] = token }
        let bodyCipher = try TianxAES.encryptToBase64(payload, key: config.aesKey, iv: config.aesIv)

        guard let url = URL(string: config.baseURL.absoluteString + endpoint) else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(auth, forHTTPHeaderField: "Authorization")
        request.httpBody = Data(bodyCipher.utf8)

        let (raw, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try decodeEnvelope(raw, as: type)
    }

    /// 响应外层：{"enc": base64(AES(包络))} 时解密；否则按明文包络解析（ENCRYPT_RESPONSES=false 联调用）。
    private func decodeEnvelope<Result: Decodable>(_ raw: Data, as type: Result.Type) throws -> Result {
        let envelopeData: Data
        if let outer = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
           let enc = outer["enc"] as? String {
            envelopeData = try TianxAES.decryptBase64ToData(enc, key: config.aesKey, iv: config.aesIv)
        } else {
            envelopeData = raw
        }
        let envelope: APIEnvelope<Result>
        do {
            envelope = try JSONDecoder().decode(APIEnvelope<Result>.self, from: envelopeData)
        } catch {
            throw APIError(code: 9000, message: "响应解析失败")   // 不透出内部细节
        }
        guard envelope.ok else {
            throw APIError(code: envelope.code ?? 9000, message: envelope.message ?? "")
        }
        if Result.self == APIAny.self {
            return APIAny() as! Result
        }
        guard let result = envelope.result else {
            throw APIError(code: 9000, message: "响应缺少 result")
        }
        return result
    }

    /// Encodable 载荷 → JSONSerialization 对象（JSONEncoder 输出经 JSONSerialization 还原；
    /// Optional 键在合成编码里缺省不写）。
    private func toJSONObject(_ body: some Encodable) throws -> Any {
        let encoded = try JSONEncoder().encode(body)
        return try JSONSerialization.jsonObject(with: encoded)
    }
}
