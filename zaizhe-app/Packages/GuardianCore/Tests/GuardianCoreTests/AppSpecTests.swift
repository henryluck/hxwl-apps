import XCTest
@testable import GuardianCore

/// Task 26：spec.json 全字段解码（字段表 = 计划 A -a3.md Step 9a；夹具值全部占位/测试专用）。
final class AppSpecTests: XCTestCase {

    /// 与 Resources/spec.json 逐字段一致（占位值）。
    private static let fixture = """
    {
      "revision": 1,
      "default_tab": "home",
      "identity": {
        "id": "zaizhema",
        "name": "在这儿吗",
        "bundle_id": "com.hxwl.zaizem",
        "version": "1.0.0",
        "build": 1
      },
      "brand": {
        "accent": "765CC4"
      },
      "onboarding": {
        "guide_pages": ["GuideFamily", "GuideLocation", "GuideCare"],
        "continue_label": "继续",
        "last_page_label": "开始使用"
      },
      "integrations": {
        "zhongtai": {
          "prdId": "TODO_PRD_ID",
          "baseURL": "http://127.0.0.1:8000",
          "baseURLProd": "https://TODO-PROD-HOST.example.com",
          "aesKey": "0123456789abcdef",
          "aesIv": "abcdef0123456789",
          "encryptedResponses": true,
          "channel": 61
        },
        "amap": {
          "key": ""
        },
        "ads": {
          "gdt": {
            "actionSetId": "TODO_GDT_ACTION_SET_ID",
            "secretKey": "TODO_GDT_SECRET_KEY"
          }
        }
      },
      "monetization": {
        "subscription_name": "在这儿吗守护会员",
        "weekly_product_id": "com.hxwl.zaizem.weekly",
        "weekly_renew_price": 48,
        "weekly_intro_price": 8,
        "yearly_product_id": "com.hxwl.zaizem.yearly",
        "yearly_price": 198,
        "lifetime_product_id": "com.hxwl.zaizem.unlimited"
      },
      "compliance": {
        "privacy_url": "https://TODO-PROD-HOST.example.com/privacy.html",
        "terms_url": "https://TODO-PROD-HOST.example.com/terms.html",
        "support_email": "support@TODO-PROD-HOST.example.com",
        "legal": {
          "privacy": { "source": "", "html": "" },
          "terms": { "source": "", "html": "" }
        }
      },
      "support": {
        "feedback": { "enabled": true }
      }
    }
    """

    private func decode(_ json: String) throws -> AppSpec {
        try JSONDecoder().decode(AppSpec.self, from: Data(json.utf8))
    }

    func testDecodeFullSpec() throws {
        let spec = try decode(Self.fixture)
        XCTAssertEqual(spec.revision, 1)
        XCTAssertEqual(spec.default_tab, "home")
        XCTAssertEqual(spec.identity.id, "zaizhema")
        XCTAssertEqual(spec.identity.name, "在这儿吗")
        XCTAssertEqual(spec.identity.bundle_id, "com.hxwl.zaizem")
        XCTAssertEqual(spec.identity.version, "1.0.0")
        XCTAssertEqual(spec.identity.build, 1, "build 必须 Int（ASC 唯一要求 Int 的地方）")
        XCTAssertEqual(spec.brand?.accent, "765CC4")
        XCTAssertEqual(spec.onboarding?.guide_pages, ["GuideFamily", "GuideLocation", "GuideCare"])
        XCTAssertEqual(spec.onboarding?.continue_label, "继续")
        XCTAssertEqual(spec.onboarding?.last_page_label, "开始使用")
        let zt = try XCTUnwrap(spec.integrations?.zhongtai)
        XCTAssertEqual(zt.prdId, "TODO_PRD_ID")
        XCTAssertEqual(zt.baseURL, "http://127.0.0.1:8000")
        XCTAssertEqual(zt.baseURLProd, "https://TODO-PROD-HOST.example.com")
        XCTAssertEqual(zt.aesKey, "0123456789abcdef")
        XCTAssertEqual(zt.aesIv, "abcdef0123456789")
        XCTAssertTrue(zt.encryptedResponses)
        XCTAssertEqual(zt.channel, 61)
        // M3 口径：接真实 Key 前 spec.json 的 amap.key 是空串（空串解码无碍，门控停占位）
        XCTAssertEqual(spec.integrations?.amap?.key, "")
        XCTAssertEqual(spec.integrations?.ads?.gdt?.actionSetId, "TODO_GDT_ACTION_SET_ID")
        XCTAssertEqual(spec.integrations?.ads?.gdt?.secretKey, "TODO_GDT_SECRET_KEY")
        let money = try XCTUnwrap(spec.monetization)
        XCTAssertEqual(money.subscription_name, "在这儿吗守护会员")
        XCTAssertEqual(money.weekly_product_id, "com.hxwl.zaizem.weekly")
        XCTAssertEqual(money.weekly_renew_price, 48)
        XCTAssertEqual(money.weekly_intro_price, 8, accuracy: 1e-9)
        XCTAssertEqual(money.yearly_product_id, "com.hxwl.zaizem.yearly")
        XCTAssertEqual(money.yearly_price, 198)
        XCTAssertEqual(money.lifetime_product_id, "com.hxwl.zaizem.unlimited")
        let compliance = try XCTUnwrap(spec.compliance)
        XCTAssertEqual(compliance.privacy_url, "https://TODO-PROD-HOST.example.com/privacy.html")
        XCTAssertEqual(compliance.terms_url, "https://TODO-PROD-HOST.example.com/terms.html")
        XCTAssertEqual(compliance.support_email, "support@TODO-PROD-HOST.example.com")
        XCTAssertNotNil(compliance.legal?.privacy)
        XCTAssertNotNil(compliance.legal?.terms)
        XCTAssertEqual(spec.support?.feedback?.enabled, true)
    }

    /// 缺段缺键 → 默认值，不崩（App工厂字段契约：可选字段默认值）。
    func testDecodeMinimalSpecUsesDefaults() throws {
        let spec = try decode(#"{"identity": {"id": "zaizhema", "name": "在这儿吗", "bundle_id": "com.hxwl.zaizem", "version": "1.0.0", "build": 1}}"#)
        XCTAssertEqual(spec.revision, 0)
        XCTAssertEqual(spec.default_tab, "home")
        XCTAssertNil(spec.integrations)
        XCTAssertNil(spec.monetization)
        XCTAssertNil(spec.compliance)
        XCTAssertNil(spec.support)
    }

    /// spec.local.json 深合并后仍可解码（merger 输出是合法 AppSpec JSON）。
    func testMergedSpecDecodes() throws {
        let local = """
        {"integrations": {"zhongtai": {"prdId": "LOCAL_PRD", "aesKey": "LOCALKEY16BYTES00", "aesIv": "LOCALIV16BYTES000"}}}
        """
        let mergedData = try SpecMerger.merge(baseData: Data(Self.fixture.utf8), localData: Data(local.utf8))
        let spec = try JSONDecoder().decode(AppSpec.self, from: mergedData)
        XCTAssertEqual(spec.integrations?.zhongtai?.prdId, "LOCAL_PRD")
        XCTAssertEqual(spec.integrations?.zhongtai?.aesKey, "LOCALKEY16BYTES00")
        XCTAssertEqual(spec.integrations?.zhongtai?.baseURL, "http://127.0.0.1:8000", "未覆盖键保留 base")
    }

    /// baseURL 按构建配置二选一（GuardianCore 不写编译条件，调用方传 isDebug）。
    func testBaseURLSelection() throws {
        let spec = try decode(Self.fixture)
        let zt = try XCTUnwrap(spec.integrations?.zhongtai)
        XCTAssertEqual(zt.baseURL(isDebug: true), "http://127.0.0.1:8000")
        XCTAssertEqual(zt.baseURL(isDebug: false), "https://TODO-PROD-HOST.example.com")
    }
}
