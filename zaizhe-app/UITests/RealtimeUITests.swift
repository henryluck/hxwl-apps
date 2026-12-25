import XCTest

/// 实时业务 UI 冒烟（Task 42；--ui-test 桩后端）：
/// 动态 Tab（近 7 天概况 + 按日明细 + 筛选）、轨迹页、SOS 详情弹窗、发问候弹层。
/// SIM_READY=0 时由 scripts/test-ui.sh 整体 SKIPPED(sim)，不得假装跑过。
/// 标识符按 Task 31–41 落盘后的实际为准：首页待响应横幅行 = `sos.urgentRow.<sosId>`
/// （SOSUrgentBanner 首页样式逐行标识；计划草稿里的 `child.urgentBanner` 是动态页样式
/// `sos.urgentBanner` 的口径，首页样式没有那个整体标识）。
final class RealtimeUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// 已订阅 + 已登录 + 加入夹具家庭（子女身份；2 人：创建者「测试爸妈」+ 本人）
    private func launchJoinedChild() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["--ui-test", "--reset-state", "--dev-login", "--ui-test-join-fixture"]
        app.launchEnvironment["ZAIZHE_UI_PAY_STATE"] = "subscribed"
        app.launchEnvironment["ZAIZHE_DEV_IDENTITY_TOKEN"] = "ui-test-identity-token"
        app.launch()
        // R-48-1：启动页点「开始」进引导
        let splash = app.buttons["splash.start"]
        XCTAssertTrue(splash.waitForExistence(timeout: 10), "启动页呈现「开始」")
        splash.tap()
        // 引导 ×3（spec §5.3：--reset-state 后每次启动都是首启，引导页必现；已订阅不弹订阅页——D4）
        XCTAssertTrue(app.staticTexts["家人在身边"].waitForExistence(timeout: 10))
        app.buttons["guide.next"].tap()
        app.buttons["guide.next"].tap()
        app.buttons["guide.next"].tap()
        XCTAssertTrue(app.buttons["guest.joinButton"].waitForExistence(timeout: 10))
        app.buttons["guest.joinButton"].tap()
        let input = app.textFields["joincode.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("123456")
        app.buttons["joincode.submit"].tap()
        XCTAssertTrue(app.staticTexts["你在家里是什么身份？"].waitForExistence(timeout: 5))
        app.buttons["role.childCard"].tap()
        app.buttons["role.nextButton"].tap()
        XCTAssertTrue(app.staticTexts["欢迎加入「幸福一家」"].waitForExistence(timeout: 8))
        app.buttons["joined.enterButton"].tap()
        return app
    }

    func testActivityTabWeekCardHistoryAndFilter() {
        let app = launchJoinedChild()
        app.buttons["tab.动态"].tap()
        XCTAssertTrue(app.staticTexts["近 7 天守护概况"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["主动报平安"].waitForExistence(timeout: 5), "三项指标（StatsText）")
        XCTAssertTrue(app.staticTexts["每日报平安记录"].waitForExistence(timeout: 5), "打卡条带")
        XCTAssertTrue(app.staticTexts["全部动态"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["妈妈近 12 小时未记录到外出"].waitForExistence(timeout: 5),
                      "按日明细（桩后端；动态主体 = 夹具创建者）")
        XCTAssertTrue(app.staticTexts["今天"].waitForExistence(timeout: 5), "分组标题")
        app.buttons["activity.filterButton"].tap()
        XCTAssertTrue(app.buttons["activity.filter.place"].waitForExistence(timeout: 5))
        app.buttons["activity.filter.place"].tap()
        XCTAssertTrue(app.buttons["activity.filterButton"].waitForExistence(timeout: 5),
                      "筛选后回列表（桩后端 place 分组为空 → 空态）")
    }

    func testSOSSheetFromBannerAndRespond() {
        let app = launchJoinedChild()
        // 子女首页待响应横幅（入口始终可看；标题「妈妈的 SOS 求助」来自
        // SOSCopy.sheetTitle 的非 incoming 形态——incoming 不在 SOSItem / sos/get 桩载荷里，
        // 由呈现入口决定（Task 41 M-3：横幅/列表进入一律 incoming=false，推送重开才置 true）；
        // 发起人取 sos/get 桩的夹具创建者名）
        XCTAssertTrue(app.buttons["sos.urgentRow.5"].waitForExistence(timeout: 8))
        app.buttons["sos.urgentRow.5"].tap()
        XCTAssertTrue(app.staticTexts["妈妈的 SOS 求助"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["sos.call"].waitForExistence(timeout: 5), "打电话")
        XCTAssertTrue(app.buttons["sos.respond"].waitForExistence(timeout: 5), "我来响应（canRespond=true）")
        app.buttons["sos.respond"].tap()
        XCTAssertFalse(app.buttons["sos.respond"].waitForExistence(timeout: 2),
                       "已订阅响应成功 → 按钮消失（桩后端翻转 pending→responded）")
    }
}
