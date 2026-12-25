import GuardianKit
import XCTest

/// 测试反馈 12.25 表 row=29 / 12.22 表 row=24：SOS 与消息的**状态变更信号**。
///
/// 首页/动态页的 15 秒轮询太慢：响应 SOS 或回复消息后，卡片仍显示「待响应 / 待回复」，
/// 用户再点一次发现候选为空（服务端已处理），表现为「有时能回复有时不能」。
/// 修复点是 `AppRouter` 的两个版本号信号——页面 `onChange(of:)` 观察到递增即刷新 feed。
///
/// 本套断言信号本身的契约：bump 后版本号必须变化（`onChange` 才会触发），且两个信号
/// 互不干扰（回复消息不应误触发 SOS 刷新，反之亦然）。
@MainActor
final class StateSignalHostTests: XCTestCase {

    func testMessageStateVersionIncrementsOnNotify() {
        let router = AppRouter()
        let before = router.messageStateVersion
        router.notifyMessageStateChanged()
        XCTAssertNotEqual(router.messageStateVersion, before,
                          "回复成功后版本号必须递增，否则页面 onChange 不触发、feed 不刷新")
    }

    func testSOSStateVersionIncrementsOnNotify() {
        let router = AppRouter()
        let before = router.sosStateVersion
        router.notifySOSStateChanged()
        XCTAssertNotEqual(router.sosStateVersion, before,
                          "SOS 响应后版本号必须递增，否则待响应横幅不即时翻转")
    }

    func testTwoSignalsAreIndependent() {
        // 回复消息不应误触发 SOS 刷新；SOS 响应不应误触发消息刷新
        let router = AppRouter()
        let sosBefore = router.sosStateVersion
        let messageBefore = router.messageStateVersion
        router.notifyMessageStateChanged()
        XCTAssertEqual(router.sosStateVersion, sosBefore, "消息信号不得污染 SOS 版本号")
        XCTAssertNotEqual(router.messageStateVersion, messageBefore)
        router.notifySOSStateChanged()
        XCTAssertEqual(router.sosStateVersion, sosBefore + 1)
    }

    func testRepeatedNotifyKeepsIncrementing() {
        // 连续两次回复（不同消息）都要能触发刷新——版本号必须单调递增而非 toggle
        let router = AppRouter()
        let base = router.messageStateVersion
        router.notifyMessageStateChanged()
        router.notifyMessageStateChanged()
        XCTAssertEqual(router.messageStateVersion, base + 2,
                       "版本号应单调递增，否则第二次回复不会触发 onChange")
    }
}
