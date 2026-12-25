import XCTest

/// 围栏 / 久未出门 / 家庭消息（Task 36）：join 夹具家庭 → 设置 → 围栏列表与地点编辑 →
/// 久未出门保存 → 家庭消息分页。SIM_READY=0 时整体 SKIPPED(sim)，不得假装跑过。
final class FamilyPagesUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// 已订阅 + 已登录 + 加入夹具家庭（选「我是父母」卡）→ 父母端首页 → 设置页。
    /// 选父母卡的原因：围栏/久未出门的编辑与保存是创建者专属（原型 family.html 同款只读态），
    /// 而桩后端按「与夹具家庭创建者同角色即 isOwner」的简化口径下发快照（snapshotJSON 的
    /// `ownerRole == myRole`，Task 34 起的既有口径）——以父母身份加入才能走创建者路径
    /// （fences 添加/编辑、inactivity 保存）；子女卡加入只能验证只读态，由代码审查覆盖。
    private func launchIntoSettings() -> XCUIApplication {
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
        app.buttons["role.parentCard"].tap()
        app.buttons["role.nextButton"].tap()
        XCTAssertTrue(app.staticTexts["欢迎加入「幸福一家」"].waitForExistence(timeout: 8))
        app.buttons["joined.enterButton"].tap()
        XCTAssertTrue(app.staticTexts["幸福一家"].waitForExistence(timeout: 8))
        app.buttons["parent.settingsButton"].tap()
        XCTAssertTrue(app.staticTexts["个人信息"].waitForExistence(timeout: 5))
        return app
    }

    func testFencesListAndPlaceEditValidation() {
        let app = launchIntoSettings()
        app.buttons["settings.fenceRow"].tap()
        XCTAssertTrue(app.staticTexts["已设置地点"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["1 / 5"].waitForExistence(timeout: 5), "默认只有「家」")

        // 新增地点：校验 toast（两栏为空保存）
        app.buttons["fences.addPlace"].tap()
        XCTAssertTrue(app.staticTexts["添加常用地点"].waitForExistence(timeout: 5))
        app.buttons["placeedit.save"].tap()
        XCTAssertTrue(app.staticTexts["请填写地点名称和详细地址"].waitForExistence(timeout: 5),
                      "原型校验 toast")

        // R-47-1：填了名称与地址但未选点保存 → 「请在地图上选择地点位置」（服务端
        // places.py:89 文案逐字）——--ui-test 下地图是占位选不了点，结果确定；
        // 不得落到初始中心占位（否则围栏建在北京市中心）。
        let nameField = app.textFields["placeedit.nameField"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText("小区门口超市")
        let addressField = app.textFields["placeedit.addressField"]
        addressField.tap()
        addressField.typeText("青松路 8 号院门口")
        app.buttons["placeedit.save"].tap()
        XCTAssertTrue(app.staticTexts["请在地图上选择地点位置"].waitForExistence(timeout: 5),
                      "未选点保存 → 客户端拦截（R-47-1）")
    }

    func testInactivitySaveAndPreview() {
        let app = launchIntoSettings()
        app.buttons["settings.inactRow"].tap()
        XCTAssertTrue(app.staticTexts["开启久未出门提醒"].waitForExistence(timeout: 5))
        app.buttons["inactivity.hours.24"].tap()
        XCTAssertTrue(app.staticTexts["触发 24 小时提醒时，将同步发给妈妈/爸爸："].waitForExistence(timeout: 5),
                      "实时预览引导语联动")
        app.buttons["inactivity.save"].tap()
        XCTAssertTrue(app.staticTexts["已保存久未出门提醒设置"].waitForExistence(timeout: 8), "保存 toast")
    }

    func testFamilyMessagesPaging() {
        let app = launchIntoSettings()
        app.buttons["settings.messagesRow"].tap()
        XCTAssertTrue(app.staticTexts["成员加入、退出与家庭设置变动"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["messages.loadMore"].waitForExistence(timeout: 8), "首页 50 条满页可续拉")
        // Minor-9：按钮在 50 条列表底部，先滚动到可点再点（上限 6 次防死循环）
        let loadMore = app.buttons["messages.loadMore"]
        var attempts = 0
        while !loadMore.isHittable, attempts < 6 {
            app.swipeUp()
            attempts += 1
        }
        loadMore.tap()
        XCTAssertTrue(app.staticTexts["第 10 条家庭消息"].waitForExistence(timeout: 8), "第二页到底")
        XCTAssertFalse(app.buttons["messages.loadMore"].exists, "不足一页 = 到底（按钮消失）")
    }

    /// R-fam-20：单人等待页（建家后、家人加入前）也能进家庭设置与「我的」。
    /// 建家路径：guest 创建 → 父母身份 → 稍后邀请 → 等待页（与上面「父母卡加入」路径互补
    /// ——那条测的是已有多位成员时的创建者，这条测创建者在等待期就有的入口，两条都通）。
    func testCreatorWaitHomeOpensSettingsAndProfile() {
        let app = XCUIApplication()
        app.launchArguments += ["--ui-test", "--reset-state", "--dev-login"]
        app.launchEnvironment["ZAIZHE_UI_PAY_STATE"] = "subscribed"
        app.launchEnvironment["ZAIZHE_DEV_IDENTITY_TOKEN"] = "ui-test-identity-token"
        app.launch()
        // R-48-1：启动页点「开始」进引导
        let splash = app.buttons["splash.start"]
        XCTAssertTrue(splash.waitForExistence(timeout: 10), "启动页呈现「开始」")
        splash.tap()

        // 引导 ×3（已订阅不弹订阅页）
        XCTAssertTrue(app.staticTexts["家人在身边"].waitForExistence(timeout: 10))
        app.buttons["guide.next"].tap()
        XCTAssertTrue(app.staticTexts["位置有迹可循"].waitForExistence(timeout: 5))
        app.buttons["guide.next"].tap()
        XCTAssertTrue(app.staticTexts["有事及时联系"].waitForExistence(timeout: 5))
        app.buttons["guide.next"].tap()

        // 建家（单人、父母身份）→ 稍后邀请 → 等待页
        XCTAssertTrue(app.buttons["guest.createButton"].waitForExistence(timeout: 5))
        app.buttons["guest.createButton"].tap()
        XCTAssertTrue(app.staticTexts["你在家里是什么身份？"].waitForExistence(timeout: 5))
        app.buttons["role.parentCard"].tap()
        app.buttons["role.nextButton"].tap()
        XCTAssertTrue(app.staticTexts["家庭创建成功"].waitForExistence(timeout: 8))
        // 12.22 测试反馈 row=4：建家成功后直接拉订阅页，关闭后留在建家成功页
        let paywallClose = app.buttons["paywall.close"]
        if paywallClose.waitForExistence(timeout: 3) { paywallClose.tap() }
        app.buttons["invite.laterButton"].tap()
        XCTAssertTrue(app.staticTexts["等待家人加入"].waitForExistence(timeout: 8), "单人等待页")

        // 等待页头部 → 家庭设置（R-fam-20）
        XCTAssertTrue(app.buttons["wait.settingsButton"].waitForExistence(timeout: 5))
        app.buttons["wait.settingsButton"].tap()
        XCTAssertTrue(app.staticTexts["个人信息"].waitForExistence(timeout: 5), "家庭设置页可达")

        // 返回等待页 → 「我的」
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["wait.profileButton"].waitForExistence(timeout: 5), "回到等待页")
        app.buttons["wait.profileButton"].tap()
        XCTAssertTrue(app.staticTexts["守护会员"].waitForExistence(timeout: 5), "我的页可达")
    }
}
