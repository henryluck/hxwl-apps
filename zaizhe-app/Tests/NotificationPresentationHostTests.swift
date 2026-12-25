import Capabilities
import CoreKit
import GuardianCore
import UIKit
import UserNotifications
import XCTest

/// 测试反馈 12.24 表 row=31「接收信息时没有提示音」——端到端验证**真实 delegate 方法**
/// 交给系统的呈现选项。不走桩重实现：用 `UNUserNotificationCenter.add()` **真实投递**一条
/// 本地通知（userInfo 带服务端同款自定义键），系统真实回调 `willPresent`，由 DelegateSpy
/// 转发给真实 `NotificationService` 并截获 completionHandler 实际收到的
/// `UNNotificationPresentationOptions`。（`UNNotification` 是系统类不可直接构造。）
///
/// 这是本机能做到的最接近真机的验证：模拟器收不到真实 APNs，但 willPresent →
/// completionHandler(options) 这段就是系统决定「响不响 / 弹不弹横幅」的唯一输入。
@MainActor
final class NotificationPresentationHostTests: XCTestCase {

    private var service: NotificationService!
    private var receivedPlans: [ForegroundNoticePlan] = []

    override func setUp() {
        super.setUp()
        receivedPlans = []
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [URLProtocol.self]
        let sessionStore = SessionStore(client: makeAPI())
        let family = FamilyService(api: makeAPI(), session: sessionStore)
        service = NotificationService(familyService: family, deviceProfile: profile)
        service.handlers.onNoticePlan = { [weak self] plan, _, _ in
            self?.receivedPlans.append(plan)
        }
    }

    // MARK: 真实系统投递（UNNotification 不可直接构造，经 center.add 走真实 delegate）

    /// 通过 `UNUserNotificationCenter.add()` 真实投递一条 1 秒后的本地通知（userInfo 带
    /// 服务端同款自定义键），由系统真实回调 `willPresent`，截获 completionHandler 收到的
    /// options。模拟器收不到 APNs，但本地通知与远程通知走同一条 delegate 路径。
    private func presentedOptions(code: String?, type: String?) throws -> UNNotificationPresentationOptions {
        let center = UNUserNotificationCenter.current()
        // 真实投递前提：本机已授权。全套跑时前序用例可能已让授权落定为拒绝（模拟器无交互
        // 弹窗），此时 add() 静默失败、willPresent 永不回调——按 XCTSkip 跳过而非超时失败，
        // 单独跑本套（授权未落定 / 已允许）仍走真实验证路径。
        // 不在这里主动 requestAuthorization：宿主测试进程里系统弹框无人应答，回调永久挂起。
        // 授权留给真机首次启动 / UI 测试启动路径去落定。
        let authStatus = awaitAuthorizationStatus(center)
        guard authStatus == .authorized || authStatus == .provisional else {
            throw XCTSkip("通知授权状态 \(authStatus == .notDetermined ? "notDetermined" : "denied")，系统不会投递本地通知；请单独跑本套或重置模拟器授权")
        }
        let spy = DelegateSpy(real: service) { [weak self] options in
            Task { @MainActor in
                self?.capturedOptions = options
                self?.presentedExpectation?.fulfill()
            }
        }
        center.delegate = spy   // 转发给真实 service，并截获 completionHandler 收到的 options
        let content = UNMutableNotificationContent()
        content.title = "测试标题"
        content.body = "测试正文"
        content.sound = .default
        var info: [String: Any] = [:]
        if let type { info["type"] = type }
        if let code { info["code"] = code }
        content.userInfo = info
        let id = "verify-\(UUID().uuidString)"
        // 投递结果也要确认：add 失败（未授权/被限制）时同样跳过
        var addError: Error?
        let addExp = expectation(description: "add completed")
        center.add(UNNotificationRequest(identifier: id, content: content,
                                         trigger: UNTimeIntervalNotificationTrigger(timeInterval: 0.5,
                                                                                    repeats: false))) { error in
            addError = error
            addExp.fulfill()
        }
        wait(for: [addExp], timeout: 3)
        if let addError { throw XCTSkip("系统拒绝投递本地通知：\(addError.localizedDescription)") }
        // 等待真实回调（投递 0.5s + 余量）
        let exp = expectation(description: "willPresent called for \(code ?? type ?? "-")")
        capturedOptions = nil
        presentedExpectation = exp
        wait(for: [exp], timeout: 5)
        center.removePendingNotificationRequests(withIdentifiers: [id])
        return capturedOptions ?? []
    }

    private func awaitAuthorizationStatus(_ center: UNUserNotificationCenter) -> UNAuthorizationStatus {
        let exp = expectation(description: "auth settings")
        var status: UNAuthorizationStatus = .notDetermined
        center.getNotificationSettings { settings in
            status = settings.authorizationStatus
            exp.fulfill()
        }
        wait(for: [exp], timeout: 3)
        return status
    }


    private var capturedOptions: UNNotificationPresentationOptions?
    private var presentedExpectation: XCTestExpectation?

    // MARK: 用例

    func testP2GreetingPlaysSoundWhileInForeground() throws {
        let options = try presentedOptions(code: "M01", type: "message")
        XCTAssertTrue(options.contains(.sound), "App 在前台收到问候必须交系统播放提示音，实际 \(options.rawValue)")
        XCTAssertFalse(options.contains(.banner), "P2 不叠系统横幅（App 自绘轻提示）")
        XCTAssertEqual(receivedPlans.first, .toast, "App 自绘轻提示照常")
    }

    func testP1BannerPlaysSound() throws {
        let options = try presentedOptions(code: "L05", type: "feed")
        XCTAssertTrue(options.contains(.sound), "P1 横幅级别也要响")
        XCTAssertEqual(receivedPlans.first, .banner)
    }

    func testP0SOSPlaysSoundAndSystemBanner() throws {
        let options = try presentedOptions(code: "S04", type: "sos")
        XCTAssertTrue(options.contains(.sound))
        XCTAssertTrue(options.contains(.banner), "P0 求助在 App 内也要系统级横幅")
    }

    func testSilentLevelHandsNothingToSystem() throws {
        let options = try presentedOptions(code: "X99", type: nil)
        XCTAssertEqual(options, [], "静默级别不打扰")
        XCTAssertEqual(receivedPlans.first, .silentRefresh)
    }

    func testLegacyPayloadWithoutCodeStillSounds() throws {
        let options = try presentedOptions(code: nil, type: "message")
        XCTAssertTrue(options.contains(.sound), "无 code 的旧载荷按 type=message 也要响")
    }

    /// 转发代理：把系统的 willPresent 调用交给**真实** NotificationService，并截获它回传给
    /// 系统的 options。不替换、不重实现被测逻辑——service 收到的是真实 UNNotification。
    private final class DelegateSpy: NSObject, UNUserNotificationCenterDelegate {
        // nonisolated：系统在后台线程回调，与 @MainActor 测试类隔离

        private let real: NotificationService
        private let capture: (UNNotificationPresentationOptions) -> Void

        init(real: NotificationService, capture: @escaping (UNNotificationPresentationOptions) -> Void) {
            self.real = real
            self.capture = capture
        }

        nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                   willPresent notification: UNNotification,
                                   withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
            real.userNotificationCenter(center, willPresent: notification) { options in
                self.capture(options)
                completionHandler(options)
            }
        }

        nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                   didReceive response: UNNotificationResponse,
                                   withCompletionHandler completionHandler: @escaping () -> Void) {
            completionHandler()
        }
    }

    // MARK: 装配

    private var profile: DeviceProfile {
        DeviceProfile(phone: "iPhone15,2", model: "iPhone", systemVersion: "17.0.0",
                      deviceId: "00000000-0000-0000-0000-000000000001", appVersion: "1.0.0",
                      appVersionCode: 1, prdId: "TEST_PRD_ID", channel: 61,
                      packageName: "com.hxwl.zaizem", idfa: "", digitalUnionId: "none")
    }

    private func makeAPI() -> GuardianCore.EncryptedAPIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [URLProtocol.self]
        let adhead = AdheadBuilder(profile: profile)
        let config = GuardianCore.EncryptedAPIClient.Config(
            baseURL: URL(string: "http://127.0.0.1:1")!,
            aesKey: "0123456789abcdef", aesIv: "abcdef0123456789")
        return GuardianCore.EncryptedAPIClient(config: config, adhead: adhead,
                                               session: URLSession(configuration: configuration),
                                               tokenProvider: { nil })
    }
}
