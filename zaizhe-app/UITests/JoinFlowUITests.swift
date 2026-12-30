import XCTest

/// 加入链路 UI 测试（Task 33）：--ui-test-join-fixture 预置「幸福一家」家庭（创建者妈妈），
/// 已订阅已登录的第二台视角走 输入邀请码 → 查码 → 加入版式 → join → 欢迎加入 → 进入家庭。
/// SIM_READY=0 时由 scripts/test-ui.sh 整体 SKIPPED(sim)，不得假装跑过。
final class JoinFlowUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["--ui-test", "--reset-state", "--dev-login", "--ui-test-join-fixture"]
        app.launchEnvironment["ZAIZHE_UI_PAY_STATE"] = "subscribed"
        app.launchEnvironment["ZAIZHE_DEV_IDENTITY_TOKEN"] = "ui-test-identity-token"
        app.launch()
        // R-48-1：启动页点「开始」进引导
        let start = app.buttons["splash.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), "启动页呈现「开始」")
        start.tap()
        return app
    }

    func testJoinByCodeThroughRolePickerToJoined() {
        let app = launchApp()

        XCTAssertTrue(app.staticTexts["家人在身边"].waitForExistence(timeout: 10))
        app.buttons["guide.next"].tap()
        app.buttons["guide.next"].tap()
        app.buttons["guide.next"].tap()

        XCTAssertTrue(app.buttons["guest.joinButton"].waitForExistence(timeout: 5))
        app.buttons["guest.joinButton"].tap()

        // 输入邀请码页。夹具预置的服务端家庭（创建者妈妈）与本机登录态无绑定——
        // 本机是待加入的第二人，join 校验码后成功，进欢迎加入页（不会命中 9024）。
        XCTAssertTrue(app.staticTexts["加入家庭"].waitForExistence(timeout: 5))
        let input = app.textFields["joincode.input"]
        input.tap()
        input.typeText("123456")
        app.buttons["joincode.submit"].tap()

        // 加入版式选身份（语境含家庭名）
        XCTAssertTrue(app.staticTexts["你在家里是什么身份？"].waitForExistence(timeout: 5))
        app.buttons["role.childCard"].tap()
        app.buttons["role.nextButton"].tap()

        // 欢迎加入页
        XCTAssertTrue(app.staticTexts["欢迎加入「幸福一家」"].waitForExistence(timeout: 8))
        app.buttons["joined.enterButton"].tap()
        XCTAssertTrue(app.staticTexts["今日家庭动态"].waitForExistence(timeout: 8), "进入家庭后直达首页")
    }
}
