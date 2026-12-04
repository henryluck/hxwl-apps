import CoreKit
import Foundation

/// 产品说明书（App 定义）—— 包内 spec.json 解码。
/// 字段契约见《产品定义规范》；plugins 段在 M2 起用于装配。
struct AppSpec: Decodable {
    struct Identity: Decodable {
        let id: String
        let name: String
        let bundle_id: String
        let version: String
        let build: Int
    }

    struct Brand: Decodable {
        let accent: String
        let plus_name: String
        let theme_pack: String?
    }

    struct PluginRef: Decodable {
        let id: String
        let config: [String: JSONValue]?
    }

    struct Content: Decodable {
        let catalog: String
    }

    struct Monetization: Decodable {
        let strategy: String          // 订阅策略：intro_price(首期低价) | free_trial(免费试用N天)
        let weekly_intro: Int
        let weekly_renew: Int
        let trial_days: Int           // 免费试用天数（仅 free_trial 策略）
        let product_id: String
        let subscription_name: String     // 订阅名称（审核 3.1.2 要求应用内明示；空则付费墙回退「{App名} {Plus名}」）
        let paywall_copy: QingliPaywallCopy
        // 挽留套餐（诱导页）：订阅页关闭后弹更低价挽留页
        let retention_enabled: Bool
        let retention_price: Int
        let retention_product_id: String
        // 渠道低价墙（广点通首周 ¥1.8，独立订阅组；移植文档 §3）：
        // sale_product_id 为空 = 功能整体关闭（旧配置包零影响）
        let sale_weekly_intro: Double    // Double：1.8 非整数
        let sale_product_id: String
        let sale_platforms: [String]

        struct QingliPaywallCopy: Decodable {
            let welcome: String
            let features: [String]
            let button_label: String?        // 订阅主按钮文字（空=默认「立即解锁权益」）
            let show_privacy: Bool?          // 显示「隐私政策」入口（默认 true）
            let show_terms: Bool?            // 显示「用户协议」入口（默认 true）
            let show_restore: Bool?          // 显示「恢复购买」（默认 true）
        }

        /// 渠道低价墙是否启用（移植文档 §3：product_id 非空且价 > 0 且平台非空）
        var isSaleEnabled: Bool {
            !sale_product_id.isEmpty && sale_weekly_intro > 0 && !sale_platforms.isEmpty
        }

        // 自定义 init 需要显式声明 CodingKeys（否则编译器不会自动合成）
        private enum CodingKeys: String, CodingKey {
            case strategy, weekly_intro, weekly_renew, trial_days, product_id, subscription_name, paywall_copy
            case retention_enabled, retention_price, retention_product_id
            case sale_weekly_intro, sale_product_id, sale_platforms
        }

        // 兼容旧 spec.json（无 strategy/trial_days/subscription_name/retention_*/sale_*）→ 默认值。
        // ⚠️ 必须在自定义 init(from:) 里 decodeIfPresent（移植文档 §3）——
        // 写成带默认值的 `let sale_weekly_intro: Double = 0` 会让编译器豁免解码，
        // 缺字段时崩溃而非取默认。
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            strategy = try c.decodeIfPresent(String.self, forKey: .strategy) ?? "intro_price"
            weekly_intro = try c.decodeIfPresent(Int.self, forKey: .weekly_intro) ?? 0
            weekly_renew = try c.decodeIfPresent(Int.self, forKey: .weekly_renew) ?? 0
            trial_days = try c.decodeIfPresent(Int.self, forKey: .trial_days) ?? 0
            product_id = try c.decodeIfPresent(String.self, forKey: .product_id) ?? ""
            subscription_name = try c.decodeIfPresent(String.self, forKey: .subscription_name) ?? ""
            paywall_copy = try c.decodeIfPresent(QingliPaywallCopy.self, forKey: .paywall_copy)
                ?? QingliPaywallCopy(welcome: "解锁全部会员内容", features: ["全部内容", "专属功能", "无广告", "持续更新"],
                               button_label: nil, show_privacy: nil, show_terms: nil, show_restore: nil)
            retention_enabled = try c.decodeIfPresent(Bool.self, forKey: .retention_enabled) ?? false
            retention_price = try c.decodeIfPresent(Int.self, forKey: .retention_price) ?? 0
            retention_product_id = try c.decodeIfPresent(String.self, forKey: .retention_product_id) ?? ""
            sale_weekly_intro = try c.decodeIfPresent(Double.self, forKey: .sale_weekly_intro) ?? 0
            sale_product_id = try c.decodeIfPresent(String.self, forKey: .sale_product_id) ?? ""
            sale_platforms = try c.decodeIfPresent([String].self, forKey: .sale_platforms) ?? []
        }
    }

    struct Compliance: Decodable {
        let privacy_url: String
        let terms_url: String
        let support_email: String
        let legal: Legal?

        struct Legal: Decodable {
            struct Doc: Decodable {
                let source: String?        // template | ai | uploaded
                let html: String?          // 完整正文（离线浏览用）
            }
            let privacy: Doc?
            let terms: Doc?
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            privacy_url = try c.decodeIfPresent(String.self, forKey: .privacy_url) ?? ""
            terms_url = try c.decodeIfPresent(String.self, forKey: .terms_url) ?? ""
            support_email = try c.decodeIfPresent(String.self, forKey: .support_email) ?? ""
            legal = try c.decodeIfPresent(Legal.self, forKey: .legal)
        }
        private enum CodingKeys: String, CodingKey { case privacy_url, terms_url, support_email, legal }
    }

    /// 我的页 6 项配置（spec.support；缺省=全部走兜底/不显示）。
    struct Support: Decodable {
        struct Field: Decodable {
            let key: String
            let label: String
            let kind: String             // "text" | "picker"
            let options: [String]?
            let required: Bool?
        }
        struct Feedback: Decodable {
            let enabled: Bool?
            let fields: [Field]?
        }
        struct FAQItem: Decodable { let q: String; let a: String }
        struct FAQ: Decodable { let enabled: Bool?; let items: [FAQItem]? }
        struct About: Decodable {
            let enabled: Bool?
            let intro: String?
            let features: [String]?
            let contact_email: String?
        }
        struct Rate: Decodable {
            let enabled: Bool?
            let app_store_url: String?
        }
        let feedback: Feedback?
        let faq: FAQ?
        let about: About?
        let rate: Rate?

        var feedbackEnabled: Bool { feedback?.enabled ?? false }
        var faqEnabled: Bool { faq?.enabled ?? false }
        var aboutEnabled: Bool { about?.enabled ?? false }
        var rateEnabled: Bool { rate?.enabled ?? false }
    }

    struct Onboarding: Decodable {
        let splash: String?       // 开机加载页图片（assets 相对路径）
        let splash_video: String? // 开机加载页视频（assets 相对路径，如 assets/splash.mp4）；与 splash 无缝拼接
        let pages: [String]?      // 引导页图片序列
        let paywall_bg: String?   // 订阅页背景图
        let continue_label: String?   // 引导页底部「继续」按钮文字（空=默认「继续」）
    }

    /// 第三方集成配置。
    ///
    /// 新契约（provider + config）：每个能力声明用哪家厂商 + 该厂商的配置参数。
    /// 厂商实现是独立可选适配包，按 provider 选择链接哪个包（见 integration-registry.yml）。
    /// 能力缺省 = 不打包该能力（Null 兜底）；provider 是自由字符串，装配侧用
    /// `#if canImport(<能力><厂家>)` 路由到对应实现。
    struct Integrations: Decodable {
        /// 中台网关代理配置（走 ios-server AES 代理，spec.integrations.edge 段）。
        /// baseURL=代理地址；aesKey/aesIv 各 16 字节；channel=渠道号（默认 61）。
        /// prdId 是**唯一权威来源**：服务端只透传、不覆盖，缺失时服务端本地拦截 9004。
        struct Zhongtai: Decodable {
            let prdId: String
            let baseURL: String
            let aesKey: String
            let aesIv: String
            let channel: Int

            private enum CodingKeys: String, CodingKey {
                case prdId, baseURL, aesKey, aesIv, channel
            }

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                prdId = try c.decodeIfPresent(String.self, forKey: .prdId) ?? ""
                baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? ""
                let key = try c.decodeIfPresent(String.self, forKey: .aesKey) ?? ""
                aesKey = key
                // 默认 IV = Key（历史约定；本包 spec.json 显式配置了独立 IV）
                aesIv = try c.decodeIfPresent(String.self, forKey: .aesIv) ?? key
                channel = try c.decodeIfPresent(Int.self, forKey: .channel) ?? 61
            }
        }
        /// 单个第三方能力的配置：provider（厂家）+ 透传给适配包的参数。
        struct ProviderConfig: Decodable {
            let provider: String            // 厂家标识，如 "sensors"/"umeng"/"jpush"/"bugly"
            let config: [String: String]?   // 该厂家所需参数（serverURL/token/appKey...）
        }
        let zhongtai: Zhongtai?
        let attribution: ProviderConfig?    // 第三方归因（oceanengine/gdt/both，文档 8.4.2）
        let analytics: ProviderConfig?      // 埋点
        let push: ProviderConfig?           // 推送
        let crash: ProviderConfig?          // 崩溃上报

        // 兼容老格式（按厂商分字段 sensors/jpush/bugly）的影子结构
        private struct SensorsLegacy: Decodable { let serverURL: String; let token: String }
        private struct JPushLegacy: Decodable { let appKey: String; let masterSecret: String }
        private struct BuglyLegacy: Decodable { let appId: String; let appKey: String }

        private enum CodingKeys: String, CodingKey {
            case zhongtai, edge, attribution, analytics, push, crash
            case sensors, jpush, bugly      // 老格式字段
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            // 新键 edge（与 spec.json 命名一致）；zhongtai 保留兼容旧装配
            if let v = try? c.decodeIfPresent(Zhongtai.self, forKey: .edge) {
                zhongtai = v
            } else {
                zhongtai = try? c.decodeIfPresent(Zhongtai.self, forKey: .zhongtai)
            }

            attribution = try? c.decodeIfPresent(ProviderConfig.self, forKey: .attribution)

            // 新格式优先；缺失时回退到老格式按厂商字段，归一化成 ProviderConfig
            if let v = try c.decodeIfPresent(ProviderConfig.self, forKey: .analytics) {
                analytics = v
            } else if let s = try c.decodeIfPresent(SensorsLegacy.self, forKey: .sensors) {
                analytics = ProviderConfig(provider: "sensors", config: ["serverURL": s.serverURL, "token": s.token])
            } else {
                analytics = nil
            }

            if let v = try c.decodeIfPresent(ProviderConfig.self, forKey: .push) {
                push = v
            } else if let j = try c.decodeIfPresent(JPushLegacy.self, forKey: .jpush) {
                push = ProviderConfig(provider: "jpush", config: ["appKey": j.appKey, "masterSecret": j.masterSecret])
            } else {
                push = nil
            }

            if let v = try c.decodeIfPresent(ProviderConfig.self, forKey: .crash) {
                crash = v
            } else if let b = try c.decodeIfPresent(BuglyLegacy.self, forKey: .bugly) {
                crash = ProviderConfig(provider: "bugly", config: ["appId": b.appId, "appKey": b.appKey])
            } else {
                crash = nil
            }
        }
    }

    let revision: Int?              // 装配版本号（每次 assemble 不同；引导页据此重置，nil 兼容旧包）
    let identity: Identity
    let brand: Brand
    let plugins: [PluginRef]
    let content: Content
    let monetization: Monetization
    let compliance: Compliance
    let onboarding: Onboarding?
    let support: Support?
    let integrations: Integrations?

    static func load() -> AppSpec {
        guard let url = Bundle.main.url(forResource: "spec", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let spec = try? JSONDecoder().decode(AppSpec.self, from: data) else {
            fatalError("spec.json 缺失或格式错误，无法启动装配")
        }
        return spec
    }
}
