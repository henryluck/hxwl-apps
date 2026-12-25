import XCTest

/// 家庭流程 UI 测试（Task 31 起）：引导 → （已订阅免订阅页）→ 未加入家庭 → 创建 → 选身份
/// →（--dev-login 已登录）→ 建家 → 骨架邀请页（Task 32 换完整页）→ 稍后邀请 → 等待页。
/// SIM_READY=0 时由 scripts/test-ui.sh 整体 SKIPPED(sim)，不得假装跑过。
final class OnboardingUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// 已订阅 + 已登录（--dev-login 走 StubURLProtocol 的 family/session）
    private func launchSignedIn(payState: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["--ui-test", "--reset-state", "--dev-login"]
        app.launchEnvironment["ZAIZHE_UI_PAY_STATE"] = payState
        app.launchEnvironment["ZAIZHE_DEV_IDENTITY_TOKEN"] = "ui-test-identity-token"
        app.launch()
        // R-48-1：启动页点「开始」进引导
        let start = app.buttons["splash.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), "启动页呈现「开始」")
        start.tap()
        return app
    }

    /// V4.11 动效版（马甲工厂 V4.11）：三张引导页为整页循环视频（guide-01~03.mp4），
    /// 照片 / 胶囊 / 眉题 / 标题 / 说明均烘进视频，应用层只绘制底部页点与主按钮。
    /// 因此页面文案不再有独立的 staticText 几何可量——读屏语义挂在背景元素 `guide.title`
    /// 上（label = 标题、value = 说明，静态文本 trait），这里断言：
    ///   · 三页标题按顺序出现（背景元素存在且 label 正确）；
    ///   · 主按钮底边距 ≥ 23 + 34（Home 指示条）——应用层控件的安全区避让；
    ///   · 顶部避让：整页素材按 440×956 设计稿等比适配，设计稿顶部留白 ≥ 9%（约 77pt @852pt
    ///     屏高）已大于异形屏状态栏底 46pt 口径——视频内容由素材保证，不再单独断言。
    /// 非异形屏（窗口高 < 800，如 SE）底边距断言按裁定 XCTSkip。
    func testGuidePagesRespectSafeAreaOnNotchedScreens() throws {
        let app = launchSignedIn(payState: "subscribed")

        let screenMaxY = app.frame.maxY
        let isNotchedDevice = app.frame.height >= 800   // 异形屏口径（简报备选：窗口高 ≥ 800）

        // 引导 1：家人在身边
        XCTAssertTrue(app.staticTexts["家人在身边"].waitForExistence(timeout: 10))
        let art = app.staticTexts["guide.title"]
        XCTAssertTrue(art.waitForExistence(timeout: 5), "整页动效背景元素可查询")
        XCTAssertEqual(art.label, "家人在身边", "背景元素读屏标题 = 页面标题")
        guard isNotchedDevice else {
            throw XCTSkip("非异形屏（窗口高 < 800，如 SE）：底边距断言按裁定 XCTSkip")
        }
        try assertNextButtonBottomMargin(app: app, screenMaxY: screenMaxY)

        // 引导 2：位置有迹可循
        app.buttons["guide.next"].tap()
        XCTAssertTrue(app.staticTexts["位置有迹可循"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["guide.title"].label, "位置有迹可循")
        try assertNextButtonBottomMargin(app: app, screenMaxY: screenMaxY)

        // 引导 3：有事及时联系
        app.buttons["guide.next"].tap()
        XCTAssertTrue(app.staticTexts["有事及时联系"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["guide.title"].label, "有事及时联系")
        try assertNextButtonBottomMargin(app: app, screenMaxY: screenMaxY)
    }

    /// 「下一步」底边距断言：距窗口底边 ≥ 57pt（23 页边距 + 34 Home 指示条）。
    /// 非异形屏机型（窗口高 < 800，如 SE 无 Home 指示条）按裁定 XCTSkip。
    private func assertNextButtonBottomMargin(app: XCUIApplication, screenMaxY: CGFloat) throws {
        let next = app.buttons["guide.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        guard app.frame.height >= 800 else {
            throw XCTSkip("非异形屏机型（窗口高 < 800，无 Home 指示条）不做底边距断言")
        }
        let margin = screenMaxY - next.frame.maxY
        XCTAssertGreaterThanOrEqual(margin, 57, "「下一步」底边距 ≥ 23 + 34（Home 指示条）")
    }

    func testCreateFamilyThroughRolePickerToWaitPage() {
        let app = launchSignedIn(payState: "subscribed")

        // 引导 ×3（已订阅不弹订阅页——D4）
        XCTAssertTrue(app.staticTexts["家人在身边"].waitForExistence(timeout: 10))
        app.buttons["guide.next"].tap()
        XCTAssertTrue(app.staticTexts["位置有迹可循"].waitForExistence(timeout: 5))
        app.buttons["guide.next"].tap()
        XCTAssertTrue(app.staticTexts["有事及时联系"].waitForExistence(timeout: 5))
        app.buttons["guide.next"].tap()

        // 未加入家庭首页 → 创建
        XCTAssertTrue(app.buttons["guest.createButton"].waitForExistence(timeout: 5))
        app.buttons["guest.createButton"].tap()

        // 选身份（创建版式；已登录无步号）
        XCTAssertTrue(app.staticTexts["你在家里是什么身份？"].waitForExistence(timeout: 5))
        app.buttons["role.parentCard"].tap()
        app.buttons["role.nextButton"].tap()

        // 建家成功（Task 31 仍是骨架邀请页；Task 32 换完整版后此断言不变——标题同名）
        XCTAssertTrue(app.staticTexts["家庭创建成功"].waitForExistence(timeout: 5))

        // 12.22 测试反馈 row=4：建家成功后直接拉订阅页，关闭后留在建家成功页
        let paywallClose = app.buttons["paywall.close"]
        if paywallClose.waitForExistence(timeout: 3) { paywallClose.tap() }

        // 稍后邀请 → 等待页（Task 32 前为骨架等待页，同名标题）
        app.buttons["invite.laterButton"].tap()
        XCTAssertTrue(app.staticTexts["等待家人加入"].waitForExistence(timeout: 5))
    }

    func testGuestJoinEntersJoinFlow() {
        let app = launchSignedIn(payState: "subscribed")
        // 引导 ×3（spec §5.3：--reset-state 后每次启动都是首启，引导页必现；已订阅不弹订阅页——D4）
        XCTAssertTrue(app.staticTexts["家人在身边"].waitForExistence(timeout: 10))
        app.buttons["guide.next"].tap()
        app.buttons["guide.next"].tap()
        app.buttons["guide.next"].tap()
        XCTAssertTrue(app.buttons["guest.createButton"].waitForExistence(timeout: 10))
        app.buttons["guest.joinButton"].tap()
        XCTAssertTrue(app.staticTexts["加入家庭"].waitForExistence(timeout: 5), "进入加入流程占位页（Task 33 换输入邀请码页）")
    }
}
