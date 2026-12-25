import XCTest

/// 两端首页外壳（Task 34）：子女端地图态/成员条/今日动态与锁态；父母端联系卡/SOS/动态。
/// --ui-test-join-fixture 预置「幸福一家」（创建者妈妈 1 人）——join 后成 2 人。
/// SIM_READY=0 时由 scripts/test-ui.sh 整体 SKIPPED(sim)，不得假装跑过。
final class HomeUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// 已订阅 + 已登录 + 加入夹具家庭（fixture：创建者妈妈）；join 后本人以 child 入家（2 人）
    private func launchJoinedChild() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["--ui-test", "--reset-state", "--dev-login", "--ui-test-join-fixture"]
        app.launchEnvironment["ZAIZHE_UI_PAY_STATE"] = "subscribed"
        app.launchEnvironment["ZAIZHE_DEV_IDENTITY_TOKEN"] = "ui-test-identity-token"
        app.launch()
        let app0 = app
        // R-48-1：启动页点「开始」进引导
        let splash = app0.buttons["splash.start"]
        XCTAssertTrue(splash.waitForExistence(timeout: 10), "启动页呈现「开始」")
        splash.tap()
        // 引导 ×3（spec §5.3：--reset-state 后每次启动都是首启，引导页必现；已订阅不弹订阅页——D4）
        XCTAssertTrue(app0.staticTexts["家人在身边"].waitForExistence(timeout: 10))
        app0.buttons["guide.next"].tap()
        app0.buttons["guide.next"].tap()
        app0.buttons["guide.next"].tap()
        XCTAssertTrue(app0.buttons["guest.joinButton"].waitForExistence(timeout: 10))
        app0.buttons["guest.joinButton"].tap()
        let input = app0.textFields["joincode.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("123456")
        app0.buttons["joincode.submit"].tap()
        XCTAssertTrue(app0.staticTexts["你在家里是什么身份？"].waitForExistence(timeout: 5))
        app0.buttons["role.childCard"].tap()
        // 加入版式：选身份后点「继续」（V4.12.2 二选一头像默认取该身份第一个分类，无需再选）
        app0.buttons["role.nextButton"].tap()
        XCTAssertTrue(app0.staticTexts["欢迎加入「幸福一家」"].waitForExistence(timeout: 8))
        app0.buttons["joined.enterButton"].tap()
        return app0
    }

    func testChildHomeGuardianMapAndFeed() {
        let app = launchJoinedChild()

        // 子女端首页（选中妈妈 → 地图态占位 + 状态胶囊）
        XCTAssertTrue(app.staticTexts["幸福一家"].waitForExistence(timeout: 8), "家庭名顶栏")
        XCTAssertTrue(app.staticTexts["暂无位置记录"].waitForExistence(timeout: 5),
                      "妈妈无位置上报 → 兜底胶囊")
        XCTAssertTrue(app.staticTexts["快速联系妈妈"].waitForExistence(timeout: 5), "快捷联系卡")
        XCTAssertTrue(app.staticTexts["今日动态"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["妈妈已回到 家"].waitForExistence(timeout: 5), "动态条目（桩后端）")
        XCTAssertTrue(app.buttons["tab.动态"].waitForExistence(timeout: 5), "三 Tab 底栏")

        // 轨迹页地图控件（Task 48 收尾修复 C-1）：三个真按钮存在 + 准星点按冒烟
        //（桩环境地图是占位、指令空转——冒烟口径 = 点后不崩、页面仍在；真机缩放/回中见
        // docs/device-verification.md 走查项）
        let trackButton = app.buttons["child.trackButton"]
        XCTAssertTrue(trackButton.waitForExistence(timeout: 5), "「查看轨迹」入口")
        trackButton.tap()
        XCTAssertTrue(app.buttons["track.back"].waitForExistence(timeout: 8), "轨迹页已打开")
        XCTAssertTrue(app.buttons["track.zoomIn"].waitForExistence(timeout: 5), "放大钮")
        XCTAssertTrue(app.buttons["track.zoomOut"].waitForExistence(timeout: 5), "缩小钮")
        let recenter = app.buttons["track.recenter"]
        XCTAssertTrue(recenter.waitForExistence(timeout: 5), "回到家人最新位置钮")
        recenter.tap()
        XCTAssertTrue(app.buttons["track.back"].waitForExistence(timeout: 5),
                      "点按回中后页面仍在（点按冒烟）")
        app.buttons["track.back"].tap()
        XCTAssertTrue(app.buttons["child.trackButton"].waitForExistence(timeout: 5), "返回首页")
    }

    /// 未订阅加入门控（R-fam-14 用实名）：未订阅用户提交邀请码 → joinFamily 被 9020 挡住
    /// → 拉订阅页（PaywallSource.joinFamily(.codeInput)）；关闭订阅页回输入码页并提示。
    /// 父母端多成员首页的 `[sim]` 验证以 UI 冒烟走查为准（模拟器无法同帐号切换父母身份；
    /// ParentHomeView 的锁态与 SOS 行为由 LockPolicy/SOSPressMachine 的 swift test 与代码审查覆盖）。
    func testUnsubscribedJoinGatedByPaywall() {
        let app = XCUIApplication()
        app.launchArguments += ["--ui-test", "--reset-state", "--dev-login", "--ui-test-join-fixture"]
        app.launchEnvironment["ZAIZHE_UI_PAY_STATE"] = "unsubscribed"
        app.launchEnvironment["ZAIZHE_DEV_IDENTITY_TOKEN"] = "ui-test-identity-token"
        app.launch()
        // R-48-1：启动页点「开始」进引导
        let splash = app.buttons["splash.start"]
        XCTAssertTrue(splash.waitForExistence(timeout: 10), "启动页呈现「开始」")
        splash.tap()
        // 引导 ×3 + 订阅页关闭（spec §5.3 首启必现引导；未订阅走完引导弹 after_guide 订阅页）
        XCTAssertTrue(app.staticTexts["家人在身边"].waitForExistence(timeout: 10))
        app.buttons["guide.next"].tap()
        app.buttons["guide.next"].tap()
        app.buttons["guide.next"].tap()
        XCTAssertTrue(app.buttons["paywall.close"].waitForExistence(timeout: 5), "未订阅弹订阅页（D4）")
        app.buttons["paywall.close"].tap()
        XCTAssertTrue(app.buttons["guest.joinButton"].waitForExistence(timeout: 10))
        app.buttons["guest.joinButton"].tap()
        let input = app.textFields["joincode.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("123456")
        app.buttons["joincode.submit"].tap()
        XCTAssertTrue(app.buttons["paywall.close"].waitForExistence(timeout: 8),
                      "未订阅先拉订阅页（joinFamily(.codeInput)）")
        app.buttons["paywall.close"].tap()
        XCTAssertTrue(app.staticTexts["未完成订阅，已返回加入家庭页"].waitForExistence(timeout: 5),
                      "关闭回本页并提示")
    }
}
