import XCTest

/// 家庭设置与我的（Task 35）：join 夹具家庭 → 子女端首页 → 家庭设置三段式与改称呼 → 我的（已订阅态）。
/// SIM_READY=0 时由 scripts/test-ui.sh 整体 SKIPPED(sim)，不得假装跑过。
final class SettingsUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// 已订阅 + 已登录 + 加入夹具家庭（创建者妈妈；本人 child 加入后 2 人）→ 子女端首页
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

    func testSettingsSectionsAndEditDisplayName() {
        let app = launchJoinedChild()

        // 子女端首页 → 齿轮进家庭设置
        XCTAssertTrue(app.staticTexts["幸福一家"].waitForExistence(timeout: 8))
        app.buttons["child.settingsButton"].tap()

        // 三段式
        XCTAssertTrue(app.staticTexts["个人信息"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["家庭成员"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["家庭设置"].waitForExistence(timeout: 5))
        // 成员计数徽标（夹具家庭只有创建者妈妈 1 人；本人加入后的计数见 HomeUITests）
        XCTAssertTrue(app.staticTexts["1 / 6"].waitForExistence(timeout: 5), "成员计数徽标")

        // 改称呼
        app.buttons["settings.editName"].tap()
        XCTAssertTrue(app.staticTexts["如何显示我"].waitForExistence(timeout: 5))
        let field = app.textFields["settings.editField"]
        field.tap()
        field.typeText("小明")
        app.buttons["settings.saveEdit"].tap()
        XCTAssertTrue(app.staticTexts["已更新称呼"].waitForExistence(timeout: 8), "保存成功 toast")
    }

    func testProfileVipCardSubscribedState() {
        let app = launchJoinedChild()

        // 首页 → 我的 Tab
        XCTAssertTrue(app.staticTexts["幸福一家"].waitForExistence(timeout: 8))
        app.buttons["tab.我的"].tap()

        // 个人名片 + 会员卡（已订阅态：状态胶囊「已订阅」、主按钮「会员权益」）
        XCTAssertTrue(app.staticTexts["守护会员"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["已订阅"].waitForExistence(timeout: 5))
        app.buttons["profile.vipPrimary"].tap()
        // 收尾 Task 43：已订阅点「会员权益」不再弹 alert，呈现正式弹层 MemberBenefitsSheet
        XCTAssertTrue(app.otherElements["benefits.root"].waitForExistence(timeout: 5), "已订阅点开权益说明")
        app.buttons["benefits.close"].tap()

        // 隐私与协议 / 支持与关于入口
        XCTAssertTrue(app.staticTexts["隐私政策"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["客服反馈"].waitForExistence(timeout: 5))
        // V4.12.5 P 组（G01）：产品无应用账号，「我的」不再有注销入口——断言入口**不存在**
        XCTAssertFalse(app.buttons["profile.deleteAccount"].exists, "V4.12.5：注销账号入口已废止")
        XCTAssertFalse(app.staticTexts["注销账号"].exists, "V4.12.5：注销账号文案已废止")
    }

    /// [sim] 收尾 Task 43（修复轮补登，计划 -a4.md Step 15a）：我的页四个正式弹层走查。
    /// 标识符对应 MemberBenefitsSheet/SubscriptionManageSheet/FeedbackSheet/VersionInfoSheet
    /// 的 accessibilityIdentifier；路由级 sheet 在可达性树里通常落 otherElements——
    /// 真机树形不符时按计划注③改文本断言（本机 SIM_READY=0 时运行 SKIPPED(sim)）。
    func testWrapupSheetsFromProfile() {
        let app = launchJoinedChild()

        // 首页 → 我的 Tab
        XCTAssertTrue(app.staticTexts["幸福一家"].waitForExistence(timeout: 8))
        app.buttons["tab.我的"].tap()

        // 会员权益（已订阅态主按钮）
        XCTAssertTrue(app.buttons["profile.vipPrimary"].waitForExistence(timeout: 5))
        app.buttons["profile.vipPrimary"].tap()
        XCTAssertTrue(app.otherElements["benefits.root"].waitForExistence(timeout: 5))
        app.buttons["benefits.close"].tap()

        // 订阅管理（已订阅态次按钮）
        XCTAssertTrue(app.buttons["profile.vipSecondary"].waitForExistence(timeout: 5))
        app.buttons["profile.vipSecondary"].tap()
        XCTAssertTrue(app.otherElements["manage.root"].waitForExistence(timeout: 5))
        app.buttons["manage.close"].tap()

        // 客服反馈
        app.staticTexts["客服反馈"].tap()
        XCTAssertTrue(app.otherElements["feedback.root"].waitForExistence(timeout: 5))
        app.buttons["feedback.close"].tap()

        // 关于在这儿吗（V4.12.2 03：入口由「版本信息」改名）
        app.staticTexts["关于在这儿吗"].tap()
        XCTAssertTrue(app.otherElements["about.root"].waitForExistence(timeout: 5))
    }
}
