import XCTest

/// 冷启动冒烟：splash（点「开始」，R-48-1）→ 三屏引导 →（未订阅）订阅页 → 关闭 → 主流程落地
/// （未加入家庭首页 / 家庭等待页，取决于服务端设备账号态）。
/// 无需桩后端（不传 --ui-test）；`--reset-state` 保证幂等（修复轮 D）。
/// SIM_READY=0 时由 scripts/test-ui.sh 整体 SKIPPED(sim)。
final class LaunchUITests: XCTestCase {
    func testLaunchThroughGuidesAndPaywallToUnjoinedHome() {
        let app = XCUIApplication()
        app.launchArguments += ["--reset-state"]
        app.launch()
        // R-48-1：启动页停留到点击「开始」
        let start = app.buttons["splash.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), "启动页呈现「开始」")
        start.tap()
        let next = app.buttons["guide.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 10), "点「开始」→ 引导页")
        next.tap()   // 引导 1 → 2
        XCTAssertTrue(app.staticTexts["位置有迹可循"].waitForExistence(timeout: 5))
        next.tap()   // 引导 2 → 3
        XCTAssertTrue(app.staticTexts["有事及时联系"].waitForExistence(timeout: 5))
        next.tap()   // 「继续」→ after_guide 订阅页
        XCTAssertTrue(app.buttons["paywall.close"].waitForExistence(timeout: 5), "未订阅弹订阅页（D4）")
        app.buttons["paywall.close"].tap()
        // 关闭订阅页 → 主流程落地。落地页取决于服务端设备账号态：新设备 → 未加入家庭首页；
        // 匿名设备已在家庭（同 deviceId upsert 会拿回原家庭——测试机曾建家时）→ 父母端
        // 等待页。冒烟只断「主流程就绪」，两者任一即通过；都不是才是卡加载页（bootstrap 未出结论）。
        let guestHome = app.buttons["guest.createButton"]
        let waitHome = app.scrollViews["wait.root"]
        let landed = guestHome.waitForExistence(timeout: 5) || waitHome.waitForExistence(timeout: 5)
        XCTAssertTrue(landed, "关闭 → 主流程落地（未加入首页或家庭等待页）")
    }
}
