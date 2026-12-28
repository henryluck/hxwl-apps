import Foundation

// MARK: - spec.json 契约（Task 26；字段表见计划 A -a3.md Step 9a，只增不改名不删）
//
// 参考 Sources/AppSpec.swift 的解码范式（可选字段 + init(from:) 默认值）；
// 属性名与 JSON 键逐字相同（default_tab 用 CodingKeys 映射，属既有字段名约定）。
// baseURL 按构建配置二选一：调用方传 isDebug（Debug=baseURL 测试环境 / Release=baseURLProd），
// GuardianCore 内不写编译条件（契约：纯逻辑包不碰 #if）。

public struct AppSpec: Decodable, Equatable {
    public struct Identity: Decodable, Equatable {
        public let id: String
        public let name: String
        public let bundle_id: String
        public let version: String
        /// ASC 唯一要求 Int 的地方（版本号三处同步口径见计划 A）
        public let build: Int
    }

    public struct Brand: Decodable, Equatable {
        /// hex（不带 #，如 "765CC4"）
        public let accent: String
    }

    public struct Onboarding: Decodable, Equatable {
        /// 引导图 Asset 名（Assets.xcassets imageset 名）
        public let guide_pages: [String]
        public let continue_label: String
        public let last_page_label: String
    }

    public struct Zhongtai: Decodable, Equatable {
        public let prdId: String
        /// 测试环境（Debug 用）
        public let baseURL: String
        /// 正式环境（Release 用；上线前占位）
        public let baseURLProd: String
        public let aesKey: String
        public let aesIv: String
        public let encryptedResponses: Bool
        public let channel: Int

        /// Debug 连测试环境、Release 连正式环境（spec §5.1）；编译条件由壳层判定传入。
        public func baseURL(isDebug: Bool) -> String { isDebug ? baseURL : baseURLProd }
    }

    public struct AMap: Decodable, Equatable {
        public let key: String
    }

    public struct AdsGDT: Decodable, Equatable {
        public let actionSetId: String
        public let secretKey: String
    }

    public struct Ads: Decodable, Equatable {
        public let gdt: AdsGDT?
    }

    public struct Integrations: Decodable, Equatable {
        public let zhongtai: Zhongtai?
        public let amap: AMap?
        public let ads: Ads?
    }

    public struct Monetization: Decodable, Equatable {
        public let subscription_name: String
        /// 周会员（自动续期订阅）ASC 商品 id
        public let weekly_product_id: String
        /// 续费价（元）
        public let weekly_renew_price: Double
        /// 首周优惠价（元）
        public let weekly_intro_price: Double
        /// 年会员（自动续期订阅，与周卡同订阅组）ASC 商品 id
        public let yearly_product_id: String
        /// 年会员年价（元）
        public let yearly_price: Double
        /// 终身会员（非消耗型买断，2026-12-28 起下架）ASC 商品 id——保留供历史买断用户权益识别；
        /// 缺省为空串。
        public let lifetime_product_id: String?
    }

    public struct LegalDoc: Decodable, Equatable {
        public let source: String
        /// 完整正文（离线浏览）；空串 = 回退外链
        public let html: String
    }

    public struct Legal: Decodable, Equatable {
        public let privacy: LegalDoc?
        public let terms: LegalDoc?
    }

    public struct Compliance: Decodable, Equatable {
        public let privacy_url: String
        public let terms_url: String
        public let support_email: String
        public let legal: Legal?
    }

    public struct Support: Decodable, Equatable {
        /// 反馈表单字段（spec.support.feedback.fields；客户端按此渲染动态表单，
        /// 提交时按 key 组装 `data.fields` 键值 dict——服务端 save_feedback 的 fields 口径）
        public struct FeedbackField: Decodable, Equatable {
            public let key: String
            public let label: String
            /// "text"（文本输入）| "picker"（options 单选）；其它值按 text 兜底
            public let kind: String
            public let options: [String]?
            public let required: Bool?
        }

        public struct Feedback: Decodable, Equatable {
            public let enabled: Bool
            public let fields: [FeedbackField]?
        }
        public let feedback: Feedback?
    }

    public let revision: Int
    public let default_tab: String
    public let identity: Identity
    public let brand: Brand?
    public let onboarding: Onboarding?
    public let integrations: Integrations?
    public let monetization: Monetization?
    public let compliance: Compliance?
    public let support: Support?

    private enum CodingKeys: String, CodingKey {
        case revision, default_tab, identity, brand, onboarding, integrations, monetization, compliance, support
    }

    /// 全字段可选 + 默认值（App工厂字段契约：只增不改名不删，旧包兼容）。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        revision = try c.decodeIfPresent(Int.self, forKey: .revision) ?? 0
        default_tab = try c.decodeIfPresent(String.self, forKey: .default_tab) ?? "home"
        identity = try c.decodeIfPresent(Identity.self, forKey: .identity)
            ?? Identity(id: "", name: "", bundle_id: "", version: "", build: 0)
        brand = try c.decodeIfPresent(Brand.self, forKey: .brand)
        onboarding = try c.decodeIfPresent(Onboarding.self, forKey: .onboarding)
        integrations = try c.decodeIfPresent(Integrations.self, forKey: .integrations)
        monetization = try c.decodeIfPresent(Monetization.self, forKey: .monetization)
        compliance = try c.decodeIfPresent(Compliance.self, forKey: .compliance)
        support = try c.decodeIfPresent(Support.self, forKey: .support)
    }

    public init(revision: Int, default_tab: String, identity: Identity, brand: Brand?,
                onboarding: Onboarding?, integrations: Integrations?, monetization: Monetization?,
                compliance: Compliance?, support: Support?) {
        self.revision = revision
        self.default_tab = default_tab
        self.identity = identity
        self.brand = brand
        self.onboarding = onboarding
        self.integrations = integrations
        self.monetization = monetization
        self.compliance = compliance
        self.support = support
    }
}
