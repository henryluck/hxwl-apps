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

    /// R-48-17（最终小修 A1）：异形屏（刘海 / 灵动岛）上引导页内容避让状态栏与 Home 指示条。
    /// 引导 1 最上方内容 = 拱顶照片卡（`guide.photoCard`）、引导 2 = 「LOCATION」眉题：
    /// `frame.minY` 不小于状态栏底。本环境 `app.statusBars` 取不到（快照无匹配，2026-12-20
    /// 实测），按简报备选口径：窗口高 ≥ 800 的机型要求 minY ≥ 46（依据：异形屏安全区上
    /// 最小 44pt + 引导 1 的 4pt 留白 = 48；修复前为 24 / 32——50 是按 18 Pro ≈59 标定的，
    /// 会在安全区 44pt 的机型上误判正确布局），否则（SE，无刘海、无 Home 指示条）XCTSkip。
    /// 三页「下一步」距窗口底边 ≥ 23 + 34；无 Home 指示条机型该断言 XCTSkip。
    /// 默认套件跑在 iPhone 18 Pro（异形屏）上。
    func testGuidePagesRespectSafeAreaOnNotchedScreens() throws {
        let app = launchSignedIn(payState: "subscribed")

        let screenMaxY = app.frame.maxY
        let isNotchedDevice = app.frame.height >= 800   // 异形屏口径（简报备选：窗口高 ≥ 800）
        let topGuardY: CGFloat = 46

        // 引导 1：照片卡在状态栏下方（弧顶卡不再顶到屏幕上缘）
        XCTAssertTrue(app.staticTexts["家人在身边"].waitForExistence(timeout: 10))
        let photoCard = app.otherElements["guide.photoCard"]
        XCTAssertTrue(photoCard.waitForExistence(timeout: 5), "拱顶照片卡容器可查询")
        guard isNotchedDevice else {
            throw XCTSkip("非异形屏（窗口高 < 800，如 SE）：避让与底边距断言按裁定 XCTSkip")
        }
        XCTAssertGreaterThanOrEqual(photoCard.frame.minY, topGuardY,
                                    "引导 1 照片卡 minY 不得高于状态栏底（≥ 46）")
        try assertNextButtonBottomMargin(app: app, screenMaxY: screenMaxY)

        // 引导 2：LOCATION 眉题在状态栏下方
        app.buttons["guide.next"].tap()
        XCTAssertTrue(app.staticTexts["位置有迹可循"].waitForExistence(timeout: 5))
        let kicker = app.staticTexts["LOCATION"]
        XCTAssertTrue(kicker.waitForExistence(timeout: 5), "引导 2 眉题可查询")
        XCTAssertGreaterThanOrEqual(kicker.frame.minY, topGuardY,
                                    "引导 2 眉题 minY 不得高于状态栏底（≥ 46）")
        try assertNextButtonBottomMargin(app: app, screenMaxY: screenMaxY)

        // 引导 3：照片按设计意图全出血到屏幕上缘（不做顶部断言），只守按钮底边
        app.buttons["guide.next"].tap()
        XCTAssertTrue(app.staticTexts["有事及时联系"].waitForExistence(timeout: 5))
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
