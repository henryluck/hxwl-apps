import XCTest
@testable import GuardianCore

/// adhead 字段全集以参考实现 makeAdhead()（$R ZhongtaiService.swift:201-232）与服务端
/// app/adheader.py 的读取为准；设备信息与时间由 DeviceProfile / now 注入。
final class AdheadBuilderTests: XCTestCase {
    private func makeProfile(idfa: String = "", digitalUnionId: String = "none") -> DeviceProfile {
        DeviceProfile(phone: "iPhone15,2", model: "iPhone", systemVersion: "17.0",
                      deviceId: "device-uuid-1", appVersion: "1.0.0", appVersionCode: 1,
                      prdId: "1", channel: 61, packageName: "com.hxwl.zaizem",
                      idfa: idfa, digitalUnionId: digitalUnionId)
    }

    func testFieldsComplete() {
        let builder = AdheadBuilder(profile: makeProfile(), now: { 1_700_000_000_000 })
        let adhead = builder.makeAdhead()
        XCTAssertEqual(adhead["phone"] as? String, "iPhone15,2")
        XCTAssertEqual(adhead["model"] as? String, "iPhone")
        XCTAssertEqual(adhead["sys"] as? String, "17.0")
        XCTAssertEqual(adhead["sysVersion"] as? String, "17.0")
        XCTAssertEqual(adhead["platform"] as? String, "iOS")
        XCTAssertEqual(adhead["phoneType"] as? String, "iOS")
        XCTAssertEqual(adhead["manufacturer"] as? String, "Apple")
        XCTAssertEqual(adhead["deviceId"] as? String, "device-uuid-1")
        XCTAssertEqual(adhead["prdId"] as? String, "1")
        XCTAssertEqual(adhead["currentChannel"] as? Int, 61)
        XCTAssertEqual(adhead["appVersion"] as? String, "1.0.0")
        XCTAssertEqual(adhead["appVersionCode"] as? Int, 1)
        XCTAssertEqual(adhead["version"] as? String, "3.0.6.5")       // 天枢文档固定值
        XCTAssertEqual(adhead["sdk_version"] as? String, "3.0.6.5")
        XCTAssertEqual(adhead["versionCode"] as? Int, 3065)           // 天枢文档固定值
        XCTAssertEqual(adhead["packageName"] as? String, "com.hxwl.zaizem")
        XCTAssertEqual(adhead["phoneId"] as? String, "")              // 未授权 IDFA 为空串
        XCTAssertEqual(adhead["imei"] as? String, "")                 // 文档 §5：imei 同 phoneId
        XCTAssertEqual(adhead["activityChannel"] as? Int, 0)
        XCTAssertEqual(adhead["digitalUnionId"] as? String, "none")   // 数盟 CDID 默认 "none"
        XCTAssertEqual(adhead["timestamp"] as? Int64, 1_700_000_000_000)
        XCTAssertNil(adhead["userId"])      // 未登录
        XCTAssertNil(adhead["zgxMap"])      // 未装配 CAID
    }

    func testLoginOmitsUserIdButNormalCarriesIt() {
        let builder = AdheadBuilder(profile: makeProfile(), now: { 1_700_000_000_000 })
        builder.userId = 42
        XCTAssertNil(builder.makeAdhead(forceNoUserId: true)["userId"], "login 请求绝不带 userId")
        XCTAssertEqual(builder.makeAdhead()["userId"] as? Int64, 42)
    }

    func testIdfaAndDigitalUnionAndZgxMapInjected() {
        let builder = AdheadBuilder(profile: makeProfile(idfa: "IDFA-VALUE-1",
                                                         digitalUnionId: "CDID-VALUE-1"),
                                    now: { 0 })
        builder.zgxMap = ["caid": "CAID-1"]
        let adhead = builder.makeAdhead()
        XCTAssertEqual(adhead["phoneId"] as? String, "IDFA-VALUE-1")
        XCTAssertEqual(adhead["imei"] as? String, "IDFA-VALUE-1")
        XCTAssertEqual(adhead["digitalUnionId"] as? String, "CDID-VALUE-1")
        XCTAssertEqual((adhead["zgxMap"] as? [String: Any])?["caid"] as? String, "CAID-1")
    }

    func testActivityChannelRefilledByAttribution() {
        let builder = AdheadBuilder(profile: makeProfile(), now: { 0 })
        builder.activityChannel = 61
        XCTAssertEqual(builder.makeAdhead()["activityChannel"] as? Int, 61)
    }
}
