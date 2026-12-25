import XCTest

/// Task 48 第一步：App 关键页面截图导览。只做「走到某个页面 → 截图」，不写业务断言
/// （走到即可；找元素照常等待）。不进默认测试套件：ZaizheScreens.xctestplan +
/// scripts/snap-screens.sh 的 -only-testing 专用。计划层面的排除（xctestplan 的
/// skippedTests / skippedTestIdentifiers 键）在本机 Xcode 27 的 xcodebuild 上双向实测
/// 均被无视，默认套件（scripts/test-ui.sh）的排除靠下方环境变量守卫 XCTSkip 兜底
/// （简报预案②）——默认套件至多多出 11 条 skipped，不多跑、不失败、不截图。
///
/// 文件名与原型清单 /tmp/zaizhe-visual/prototype/manifest.json 一一对应
/// （`NN-页面名[-变体].png`，变体后缀 -未订阅 / -会员过期 / -普通成员 / -已登录）；
/// App 独有、原型清单没有的页面用 X- 前缀。页内需要滚动才看得到的下半屏另截 `-下` 后缀。
/// 截图写到环境变量 ZAIZHE_SCREENSHOT_DIR 指定的目录（不存在时 snap 空转）——
/// scripts/snap-screens.sh 经 TEST_RUNNER_ 前缀注入。
///
/// 够不到的页面不硬凑（桩后端不支持的状态如实缺文件，由脚本结尾清点报缺）：
/// 父母身份的普通成员（14/16/17-普通成员）、子女端创建者的多成员首页（19 基础态）、
/// 看其他子女（20，桩夹具家庭只有「妈妈」）、未订阅/过期进多成员家庭（18/28/29，
/// stub join 对非 subscribed 一律 9020）、已订阅态的订阅页（27 基础态，无入口）、
/// 推送驱动的 36/38/39（--ui-test 短路远程通知注册，通知授权无法自动化）。
/// 启动参数与环境变量配方照抄既有测试类（launch…() 都是 private，本文件重写一份）。
final class ScreenshotTourUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        // 兜底（简报预案②）：计划层面的排除在本机 xcodebuild 上不生效（默认计划仍纳入
        // 本类），无截图目录的运行整类跳过——默认套件至多多出 11 条 skipped，
        // 不会多跑、不会截图、不会失败。经 scripts/snap-screens.sh 运行时目录必注入。
        try XCTSkipUnless(shotDir != nil,
                          "截图导览只经 scripts/snap-screens.sh（ZaizheScreens 计划）运行")
    }

    private let shotDir = ProcessInfo.processInfo.environment["ZAIZHE_SCREENSHOT_DIR"]

    // MARK: - 截图辅助

    /// 截图前等 1 秒（动画结束、界面稳定；只服务截图，不影响断言）
    private func snap(_ name: String) {
        guard let dir = shotDir else { return }
        Thread.sleep(forTimeInterval: 1.0)
        writeShot(name, dir: dir)
    }

    /// 无等待版（闪屏 / toast 等时序敏感画面）
    private func snapNow(_ name: String) {
        guard let dir = shotDir else { return }
        writeShot(name, dir: dir)
    }

    private func writeShot(_ name: String, dir: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? png.write(to: URL(fileURLWithPath: dir + "/\(name).png"))
    }

    /// 滚到下半屏再截，然后回到页首（后续常要点页首/顶栏元素——-swipeUp 后的
    /// 元素 tap 命中的是视口外坐标，实测会把导航点丢；2026-12-20 试跑实证）
    private func scrollAndSnap(_ app: XCUIApplication, _ name: String) {
        app.swipeUp()
        snap(name)
        app.swipeDown()
    }

    /// 长行程下滑收起弹层后等 1 秒。不用 app.swipeDown()：它起手在屏幕中线、行程短，
    /// 高屏（18 Pro）上能不能勾住弹层随速度与起点漂移，实测两次成功一次抓空
    /// （抓空时弹层还开着，后续 tap 全被吞）；这里从弹层上部按住、向下拖到屏幕下沿，
    /// 方向与行程都确定（v1 曾把方向写反成上拖，弹层纹丝不动——已对账订正）。
    /// 收起动画未落定时紧接着 tap 也会被吞，末尾统一等 1 秒。
    private func dismissSheetBySwipe(_ app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.92))
        start.press(forDuration: 0.05, thenDragTo: end)
        Thread.sleep(forTimeInterval: 1.0)
    }

    /// 元素不可点时先滚一下（列表下半部的行按钮）
    private func tapAfterScroll(_ app: XCUIApplication, _ element: XCUIElement) {
        if element.isHittable {
            element.tap()
        } else {
            app.swipeUp()
            element.tap()
        }
    }

    // MARK: - 启动辅助（配方与既有测试类一致）

    /// --ui-test + --reset-state 基底；devLogin 加 --dev-login 与令牌；fixture 加夹具家庭
    private func launch(payState: String, devLogin: Bool, fixture: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments = ["--ui-test", "--reset-state"]
        if devLogin { arguments += ["--dev-login"] }
        if fixture { arguments += ["--ui-test-join-fixture"] }
        app.launchArguments += arguments
        app.launchEnvironment["ZAIZHE_UI_PAY_STATE"] = payState
        if devLogin {
            app.launchEnvironment["ZAIZHE_DEV_IDENTITY_TOKEN"] = "ui-test-identity-token"
        }
        app.launch()
        return app
    }

    private func launchSignedInSubscribed() -> XCUIApplication {
        launch(payState: "subscribed", devLogin: true, fixture: false)
    }

    /// 启动页停留到点击「开始」（R-48-1）：截图导览统一走这里放行。
    private func passSplash(_ app: XCUIApplication) {
        let start = app.buttons["splash.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), "启动页呈现「开始」")
        start.tap()
    }

    /// 引导 ×3 前两跳（spec §5.3：--reset-state 后每次启动都是首启，引导页必现）；
    /// 第三页留给调用方截图后再走「下一步 / 继续」。先点启动页「开始」（R-48-1）。
    private func passGuidesToThird(_ app: XCUIApplication) {
        passSplash(app)
        XCTAssertTrue(app.staticTexts["家人在身边"].waitForExistence(timeout: 10))
        app.buttons["guide.next"].tap()
        XCTAssertTrue(app.staticTexts["位置有迹可循"].waitForExistence(timeout: 5))
        app.buttons["guide.next"].tap()
        XCTAssertTrue(app.staticTexts["有事及时联系"].waitForExistence(timeout: 5))
    }

    /// 第三页「下一步」落到未加入家庭首页；unsubscribed 会先弹 after_guide 订阅页（关闭）
    private func finishGuidesToGuestHome(_ app: XCUIApplication, payState: String) {
        app.buttons["guide.next"].tap()
        if payState != "subscribed" {
            XCTAssertTrue(app.buttons["paywall.close"].waitForExistence(timeout: 5),
                          "未订阅/过期走完引导弹订阅页（D4）")
            app.buttons["paywall.close"].tap()
        }
        XCTAssertTrue(app.buttons["guest.createButton"].waitForExistence(timeout: 10))
    }

    /// 加入夹具家庭（幸福一家 · 码 123456），在加入版式选身份前返回（供截图后再选）
    private func joinFixtureToRolePicker(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["guest.joinButton"].waitForExistence(timeout: 10))
        app.buttons["guest.joinButton"].tap()
        let input = app.textFields["joincode.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("123456")
        app.buttons["joincode.submit"].tap()
        XCTAssertTrue(app.staticTexts["你在家里是什么身份？"].waitForExistence(timeout: 5))
    }

    /// 建家（已登录）：选身份卡 → 下一步 → 等到建家成功页。
    /// 12.22 测试反馈 row=4：建家成功后直接拉订阅页，关闭后留在建家成功页——这里统一关掉，
    /// 让调用方随后的建家页截图 / 「稍后邀请」都作用在真实建家页上。
    private func createFamily(_ app: XCUIApplication, parent: Bool) {
        XCTAssertTrue(app.buttons["guest.createButton"].waitForExistence(timeout: 10))
        app.buttons["guest.createButton"].tap()
        XCTAssertTrue(app.staticTexts["你在家里是什么身份？"].waitForExistence(timeout: 5))
        if parent {
            app.buttons["role.parentCard"].tap()
        } else {
            app.buttons["role.childCard"].tap()
        }
        app.buttons["role.nextButton"].tap()
        XCTAssertTrue(app.staticTexts["家庭创建成功"].waitForExistence(timeout: 8))
        let paywallClose = app.buttons["paywall.close"]
        if paywallClose.waitForExistence(timeout: 3) { paywallClose.tap() }
        XCTAssertTrue(app.buttons["invite.laterButton"].waitForExistence(timeout: 5), "关闭订阅页后留在建家成功页")
    }

    // MARK: - 01–04 + 27-未订阅 + 05-未订阅（未登录首启：闪屏 / 引导 ×3 / 订阅页 / 游客首页）

    func testTour01SplashGuidesPaywall() {
        let app = launch(payState: "unsubscribed", devLogin: false, fixture: false)
        // 01 启动页：R-48-1 起停留到点击「开始」，画面稳定（先截再放行）
        snapNow("01-启动页")
        passSplash(app)
        XCTAssertTrue(app.staticTexts["家人在身边"].waitForExistence(timeout: 10))
        snap("02-引导 · 家人在身边")
        app.buttons["guide.next"].tap()
        XCTAssertTrue(app.staticTexts["位置有迹可循"].waitForExistence(timeout: 5))
        snap("03-引导 · 位置有迹可循")
        app.buttons["guide.next"].tap()
        XCTAssertTrue(app.staticTexts["有事及时联系"].waitForExistence(timeout: 5))
        snap("04-引导 · 有事及时联系")
        app.buttons["guide.next"].tap()
        // 未订阅：引导走完弹订阅页（after_guide）
        XCTAssertTrue(app.buttons["paywall.close"].waitForExistence(timeout: 5))
        snap("27-会员订阅-未订阅")
        app.buttons["paywall.close"].tap()
        XCTAssertTrue(app.buttons["guest.createButton"].waitForExistence(timeout: 5))
        snap("05-未加入家庭-未订阅")
    }

    // MARK: - 05 + 06 + 09（未登录已订阅：游客首页 / 创建选身份 / 输入邀请码）
    // 原型 07「通过 Apple 登录」在方案 A（2026-12-22 匿名设备身份）后不再是建家流程的一步，
    // AppleLoginSheet 当前无呈现入口（presentLogin 无调用方）——该页暂无对应截图，清单项保留待产品定夺。

    func testTourGuestSignedOut() {
        let app = launch(payState: "subscribed", devLogin: false, fixture: false)
        passGuidesToThird(app)
        app.buttons["guide.next"].tap()   // 已订阅不弹订阅页（D4）
        XCTAssertTrue(app.buttons["guest.createButton"].waitForExistence(timeout: 10))
        snap("05-未加入家庭")
        scrollAndSnap(app, "05-未加入家庭-下")

        // 创建选身份（未登录版式带步号）
        app.buttons["guest.createButton"].tap()
        XCTAssertTrue(app.staticTexts["你在家里是什么身份？"].waitForExistence(timeout: 5))
        snap("06-选择身份 · 创建 1／2")

        // 输入邀请码页（未登录）
        app.buttons["role.backButton"].tap()
        XCTAssertTrue(app.buttons["guest.joinButton"].waitForExistence(timeout: 5))
        app.buttons["guest.joinButton"].tap()
        XCTAssertTrue(app.textFields["joincode.input"].waitForExistence(timeout: 5))
        snap("09-扫码或输入邀请码")
    }

    // MARK: - 08 + 13 + 17（已登录已订阅父母创建者：二维码页 / 等待页 / 我的）

    func testTourCreateFamilyParent() {
        let app = launchSignedInSubscribed()
        passGuidesToThird(app)
        app.buttons["guide.next"].tap()
        createFamily(app, parent: true)
        snap("08-创建成功与邀请 · 2／2")
        app.buttons["invite.laterButton"].tap()
        XCTAssertTrue(app.staticTexts["等待家人加入"].waitForExistence(timeout: 8))
        snap("13-父母端 · 等待家人加入")
        XCTAssertTrue(app.buttons["wait.profileButton"].waitForExistence(timeout: 5))
        app.buttons["wait.profileButton"].tap()
        XCTAssertTrue(app.staticTexts["守护会员"].waitForExistence(timeout: 5))
        snap("17-父母端 · 我的")
        scrollAndSnap(app, "17-父母端 · 我的-下")
    }

    // MARK: - 12 + 23 + 26（已登录已订阅子女创建者：等待页 / 家庭设置（创建者版式）/ 我的）

    func testTourCreateFamilyChild() {
        let app = launchSignedInSubscribed()
        passGuidesToThird(app)
        app.buttons["guide.next"].tap()
        createFamily(app, parent: false)
        app.buttons["invite.laterButton"].tap()
        XCTAssertTrue(app.staticTexts["等待家人加入"].waitForExistence(timeout: 8))
        snap("12-子女端 · 等待家人加入")
        // 家庭设置（创建者视角；单人等待期入口——R-fam-20）
        XCTAssertTrue(app.buttons["wait.settingsButton"].waitForExistence(timeout: 5))
        app.buttons["wait.settingsButton"].tap()
        XCTAssertTrue(app.staticTexts["个人信息"].waitForExistence(timeout: 5))
        snap("23-子女端 · 家庭设置")
        scrollAndSnap(app, "23-子女端 · 家庭设置-下")
        app.navigationBars.buttons.firstMatch.tap()
        // 我的（子女端三 Tab 外壳在等待期照常可用）
        XCTAssertTrue(app.buttons["tab.我的"].waitForExistence(timeout: 5))
        app.buttons["tab.我的"].tap()
        XCTAssertTrue(app.staticTexts["守护会员"].waitForExistence(timeout: 5))
        snap("26-子女端 · 我的")
        scrollAndSnap(app, "26-子女端 · 我的-下")
    }

    // MARK: - 10 + 11 + 19-普通成员 + 21 + 22 + 37 + 23/26-普通成员 + X（子女端夹具家庭）

    func testTourJoinedChild() {
        let app = launch(payState: "subscribed", devLogin: true, fixture: true)
        passGuidesToThird(app)
        app.buttons["guide.next"].tap()
        joinFixtureToRolePicker(app)
        snap("10-选择身份 · 加入路径")
        app.buttons["role.childCard"].tap()
        app.buttons["role.nextButton"].tap()
        XCTAssertTrue(app.staticTexts["欢迎加入「幸福一家」"].waitForExistence(timeout: 8))
        snap("11-加入成功")
        app.buttons["joined.enterButton"].tap()
        XCTAssertTrue(app.staticTexts["幸福一家"].waitForExistence(timeout: 8))
        snap("19-子女端守护首页 · 看父母-普通成员")
        scrollAndSnap(app, "19-子女端守护首页 · 看父母-普通成员-下")

        // 位置与今日轨迹（--ui-test 下地图为「地图服务未就绪」占位，照截）
        let trackButton = app.buttons["child.trackButton"]
        XCTAssertTrue(trackButton.waitForExistence(timeout: 5))
        trackButton.tap()
        XCTAssertTrue(app.buttons["track.back"].waitForExistence(timeout: 8))
        snap("21-位置与今日轨迹")
        scrollAndSnap(app, "21-位置与今日轨迹-下")
        app.buttons["track.back"].tap()

        // 动态 Tab（近 7 天概况 + 打卡条带 + 全部动态）
        XCTAssertTrue(app.buttons["tab.动态"].waitForExistence(timeout: 5))
        app.buttons["tab.动态"].tap()
        XCTAssertTrue(app.staticTexts["近 7 天守护概况"].waitForExistence(timeout: 8))
        snap("22-动态 · 近 7 天概况")
        scrollAndSnap(app, "22-动态 · 近 7 天概况-下")
        // X：统计口径弹层（走到则截）
        if app.buttons["activity.statsInfo"].waitForExistence(timeout: 3) {
            app.buttons["activity.statsInfo"].tap()
            if app.buttons["statsinfo.close"].waitForExistence(timeout: 5) {
                snap("X-统计口径弹层")
                app.buttons["statsinfo.close"].tap()
            }
        }
        // X：地点卡片弹层（R-48-8 起行内「查看地点 ›」链接已按原型行模板移除；
        // 地点条目整行可点 → 同一弹层。按行文案的稳定前导短语定位（收尾 M-2：
        // 不与桩文案尾段硬耦合），滚到可见才截）
        app.swipeUp()
        let placeRow = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS '已回到'")).firstMatch
        if placeRow.waitForExistence(timeout: 3) {
            placeRow.tap()
            if app.buttons["placecard.close"].waitForExistence(timeout: 5) {
                snap("X-地点卡片弹层")
                app.buttons["placecard.close"].tap()
            }
        }
        // X：回复问候弹层（行内「回复 ›」同上已移除；问候条目整行可点 → 回复弹层，
        // 不点发送。稳定前导短语「发了问候」定位，滚到可见才截）
        let greetRow = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS '发了问候'")).firstMatch
        if greetRow.waitForExistence(timeout: 3) {
            greetRow.tap()
            if app.buttons["reply.send"].waitForExistence(timeout: 5) {
                snap("X-回复问候弹层")
                dismissSheetBySwipe(app)
            }
        }

        // 回守护 Tab：SOS 待响应横幅 → 求助详情弹窗（X）→ 无号码拨号弹层（37）
        XCTAssertTrue(app.buttons["tab.守护"].waitForExistence(timeout: 5))
        app.buttons["tab.守护"].tap()
        XCTAssertTrue(app.staticTexts["幸福一家"].waitForExistence(timeout: 8))
        let urgentRow = app.buttons["sos.urgentRow.5"]
        if !urgentRow.waitForExistence(timeout: 8) {
            // 首页 feed 刷新偶发一拍未到（桩后端瞬时失败即「动态加载失败」空态）——
            // 下拉刷新兜底一拍再等（试跑实证 18 Pro 上出现过一次）
            app.swipeDown()
            _ = urgentRow.waitForExistence(timeout: 6)
        }
        XCTAssertTrue(urgentRow.waitForExistence(timeout: 2))
        urgentRow.tap()
        XCTAssertTrue(app.buttons["sos.call"].waitForExistence(timeout: 8))
        snap("X-SOS求助详情")
        // 桩成员无电话 → 无号码弹层（DialCenter 口径）
        app.buttons["sos.call"].tap()
        XCTAssertTrue(app.buttons["nophone.close"].waitForExistence(timeout: 5))
        snap("37-没有电话号码")
        app.buttons["nophone.close"].tap()
        // 回求助详情（弹层关闭动画内紧 tap 会找不到元素——等待 + 下滑兜底）
        let sosClose = app.buttons["sos.close"]
        if sosClose.waitForExistence(timeout: 5) {
            sosClose.tap()
        } else {
            app.swipeDown()
        }
        XCTAssertTrue(app.buttons["child.trackButton"].waitForExistence(timeout: 5))

        // X：发问候弹层（快捷联系卡；不点发送，下滑收起）
        let greet = app.buttons["child.greetButton"]
        if greet.waitForExistence(timeout: 3) {
            greet.tap()
            if app.buttons["greet.send"].waitForExistence(timeout: 5) {
                snap("X-发问候弹层")
                dismissSheetBySwipe(app)
            }
        }

        // 家庭设置（普通成员只读版式）与我的
        XCTAssertTrue(app.buttons["child.settingsButton"].waitForExistence(timeout: 5))
        app.buttons["child.settingsButton"].tap()
        XCTAssertTrue(app.staticTexts["个人信息"].waitForExistence(timeout: 5))
        snap("23-子女端 · 家庭设置-普通成员")
        scrollAndSnap(app, "23-子女端 · 家庭设置-普通成员-下")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["tab.我的"].waitForExistence(timeout: 5))
        app.buttons["tab.我的"].tap()
        XCTAssertTrue(app.staticTexts["守护会员"].waitForExistence(timeout: 5))
        snap("26-子女端 · 我的-普通成员")
    }

    // MARK: - 14 + 15 + 16 + 24 + 25 + 34 + 35 + X（父母端夹具家庭，创建者视角）

    func testTourJoinedParent() {
        let app = launch(payState: "subscribed", devLogin: true, fixture: true)
        passGuidesToThird(app)
        app.buttons["guide.next"].tap()
        joinFixtureToRolePicker(app)
        app.buttons["role.parentCard"].tap()
        app.buttons["role.nextButton"].tap()
        XCTAssertTrue(app.staticTexts["欢迎加入「幸福一家」"].waitForExistence(timeout: 8))
        app.buttons["joined.enterButton"].tap()
        XCTAssertTrue(app.staticTexts["幸福一家"].waitForExistence(timeout: 8))
        snap("14-父母端守护首页")
        scrollAndSnap(app, "14-父母端守护首页-下")

        // 父母端 · 全部动态。R-48-15 落地后 feedSection 容器已显式 .contain 收拢，
        // 「查看全部」按钮以自己的 parent.feedMore 标识符暴露（改回直接点按钮）。
        let feedMore = app.buttons["parent.feedMore"]
        XCTAssertTrue(feedMore.waitForExistence(timeout: 5), "「查看全部」")
        feedMore.tap()
        XCTAssertTrue(app.buttons["parentfeed.back"].waitForExistence(timeout: 8))
        snap("15-父母端 · 全部动态")
        scrollAndSnap(app, "15-父母端 · 全部动态-下")
        app.buttons["parentfeed.back"].tap()

        // X：报平安弹层（联系卡「报平安」；不点发送，下滑收起）
        let peace = app.buttons["parent.greetButton"]
        if peace.waitForExistence(timeout: 3) {
            peace.tap()
            if app.buttons["peace.send"].waitForExistence(timeout: 5) {
                snap("X-报平安弹层")
                dismissSheetBySwipe(app)
            }
        }

        // 父母端 · 家庭设置
        XCTAssertTrue(app.buttons["parent.settingsButton"].waitForExistence(timeout: 5))
        app.buttons["parent.settingsButton"].tap()
        XCTAssertTrue(app.staticTexts["个人信息"].waitForExistence(timeout: 5))
        snap("16-父母端 · 家庭设置")
        scrollAndSnap(app, "16-父母端 · 家庭设置-下")

        // 常用地点与围栏 + X：地点编辑（新增 / 编辑「家」）
        XCTAssertTrue(app.buttons["settings.fenceRow"].waitForExistence(timeout: 5))
        app.buttons["settings.fenceRow"].tap()
        XCTAssertTrue(app.staticTexts["已设置地点"].waitForExistence(timeout: 5))
        snap("24-常用地点与围栏")
        tapAfterScroll(app, app.buttons["fences.addPlace"])
        XCTAssertTrue(app.navigationBars["添加常用地点"].waitForExistence(timeout: 5))
        snap("X-地点编辑 · 新增地点")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["已设置地点"].waitForExistence(timeout: 5))
        tapAfterScroll(app, app.buttons["fences.edit.1"])   // id 1 = 「家」
        XCTAssertTrue(app.navigationBars["编辑常用地点"].waitForExistence(timeout: 5))
        snap("X-地点编辑 · 编辑家")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["已设置地点"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["个人信息"].waitForExistence(timeout: 5))

        // 久未出门提醒 + X：保存成功提示（toast 4 秒自动消失，尽快截）
        XCTAssertTrue(app.buttons["settings.inactRow"].waitForExistence(timeout: 5))
        tapAfterScroll(app, app.buttons["settings.inactRow"])
        XCTAssertTrue(app.staticTexts["开启久未出门提醒"].waitForExistence(timeout: 5))
        snap("25-久未出门提醒")
        app.buttons["inactivity.hours.24"].tap()
        app.buttons["inactivity.save"].tap()
        if app.staticTexts["已保存久未出门提醒设置"].waitForExistence(timeout: 8) {
            snapNow("X-久未出门保存成功提示")
        }

        // 家庭消息
        XCTAssertTrue(app.buttons["settings.messagesRow"].waitForExistence(timeout: 5))
        tapAfterScroll(app, app.buttons["settings.messagesRow"])
        XCTAssertTrue(app.staticTexts["成员加入、退出与家庭设置变动"].waitForExistence(timeout: 5))
        snap("35-家庭消息")
        scrollAndSnap(app, "35-家庭消息-下")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["个人信息"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["幸福一家"].waitForExistence(timeout: 5))

        // 从家庭内再次邀请（邀请面板）
        let inviteChip = app.buttons["parent.inviteChip"]
        XCTAssertTrue(inviteChip.waitForExistence(timeout: 5))
        inviteChip.tap()
        XCTAssertTrue(app.buttons["invite.panelClose"].waitForExistence(timeout: 8))
        snap("34-从家庭内再次邀请")
        app.buttons["invite.panelClose"].tap()

        // 我的页弹层（X：成员权益 / 订阅管理 / 反馈表单 / 版本信息；17 基础态已在建家链路截过）
        XCTAssertTrue(app.buttons["parent.profileButton"].waitForExistence(timeout: 5))
        app.buttons["parent.profileButton"].tap()
        XCTAssertTrue(app.buttons["profile.vipPrimary"].waitForExistence(timeout: 5))
        app.buttons["profile.vipPrimary"].tap()
        XCTAssertTrue(app.otherElements["benefits.root"].waitForExistence(timeout: 5))
        snap("X-成员权益")
        app.buttons["benefits.close"].tap()
        XCTAssertTrue(app.buttons["profile.vipSecondary"].waitForExistence(timeout: 5))
        app.buttons["profile.vipSecondary"].tap()
        XCTAssertTrue(app.otherElements["manage.root"].waitForExistence(timeout: 5))
        snap("X-订阅管理")
        app.buttons["manage.close"].tap()
        XCTAssertTrue(app.staticTexts["客服反馈"].waitForExistence(timeout: 5))
        app.staticTexts["客服反馈"].tap()
        XCTAssertTrue(app.otherElements["feedback.root"].waitForExistence(timeout: 5))
        snap("X-反馈表单")
        app.buttons["feedback.close"].tap()
        // V4.12.2 03：入口由「版本信息」改名「关于在这儿吗」
        XCTAssertTrue(app.staticTexts["关于在这儿吗"].waitForExistence(timeout: 5))
        app.staticTexts["关于在这儿吗"].tap()
        XCTAssertTrue(app.otherElements["about.root"].waitForExistence(timeout: 5))
        snap("X-版本信息")
        // 版本信息内「隐私政策」行（登记关闭后动作 → 弹层关闭后呈现协议页）
        let privacyRow = app.buttons["version.隐私政策"]
        if privacyRow.waitForExistence(timeout: 3) {
            privacyRow.tap()
            if app.otherElements["legal.root"].waitForExistence(timeout: 8) {
                snap("X-隐私政策页")
                app.buttons["legal.close"].tap()
            }
        }
    }

    // MARK: - 08-未订阅 + 30 + 26-未订阅（未订阅子女创建者：邀请页遮罩态 / 家庭设置锁态 / 我的）

    func testTourUnsubscribedLocked() {
        let app = launch(payState: "unsubscribed", devLogin: true, fixture: false)
        passGuidesToThird(app)
        app.buttons["guide.next"].tap()
        XCTAssertTrue(app.buttons["paywall.close"].waitForExistence(timeout: 5))
        app.buttons["paywall.close"].tap()
        createFamily(app, parent: false)
        // 邀请页遮罩态（锁标 + 订阅按钮；容器型标识符在这台 Xcode 上查不到，等页内按钮）
        XCTAssertTrue(app.buttons["invite.payButton"].waitForExistence(timeout: 5))
        snap("08-创建成功与邀请 · 2／2-未订阅")
        app.buttons["invite.laterButton"].tap()
        XCTAssertTrue(app.staticTexts["等待家人加入"].waitForExistence(timeout: 8))
        // 家庭设置区块轻量锁态（成员 / 规则两段遮罩）
        XCTAssertTrue(app.buttons["wait.settingsButton"].waitForExistence(timeout: 5))
        app.buttons["wait.settingsButton"].tap()
        XCTAssertTrue(app.staticTexts["个人信息"].waitForExistence(timeout: 5))
        snap("30-家庭设置 · 区块轻量锁态")
        scrollAndSnap(app, "30-家庭设置 · 区块轻量锁态-下")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["tab.我的"].waitForExistence(timeout: 5))
        app.buttons["tab.我的"].tap()
        XCTAssertTrue(app.staticTexts["守护会员"].waitForExistence(timeout: 5))
        snap("26-子女端 · 我的-未订阅")
    }

    // MARK: - 17-未订阅（未订阅父母创建者：等待页 → 我的）

    func testTourProfileParentUnsubscribed() {
        let app = launch(payState: "unsubscribed", devLogin: true, fixture: false)
        passGuidesToThird(app)
        app.buttons["guide.next"].tap()
        XCTAssertTrue(app.buttons["paywall.close"].waitForExistence(timeout: 5))
        app.buttons["paywall.close"].tap()
        createFamily(app, parent: true)
        app.buttons["invite.laterButton"].tap()
        XCTAssertTrue(app.staticTexts["等待家人加入"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["wait.profileButton"].waitForExistence(timeout: 5))
        app.buttons["wait.profileButton"].tap()
        XCTAssertTrue(app.staticTexts["守护会员"].waitForExistence(timeout: 5))
        snap("17-父母端 · 我的-未订阅")
    }

    // MARK: - 27-会员过期 + 17-会员过期（过期父母创建者：引导后订阅页 / 我的过期态）

    func testTourExpiredParent() {
        let app = launch(payState: "expired", devLogin: true, fixture: false)
        passGuidesToThird(app)
        app.buttons["guide.next"].tap()
        XCTAssertTrue(app.buttons["paywall.close"].waitForExistence(timeout: 5))
        snap("27-会员订阅-会员过期")
        app.buttons["paywall.close"].tap()
        createFamily(app, parent: true)
        app.buttons["invite.laterButton"].tap()
        XCTAssertTrue(app.staticTexts["等待家人加入"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["wait.profileButton"].waitForExistence(timeout: 5))
        app.buttons["wait.profileButton"].tap()
        XCTAssertTrue(app.staticTexts["守护会员"].waitForExistence(timeout: 5))
        snap("17-父母端 · 我的-会员过期")
    }

    // MARK: - 26-会员过期（过期子女创建者：等待页外壳 → 我的）

    func testTourProfileChildExpired() {
        let app = launch(payState: "expired", devLogin: true, fixture: false)
        passGuidesToThird(app)
        app.buttons["guide.next"].tap()
        XCTAssertTrue(app.buttons["paywall.close"].waitForExistence(timeout: 5))
        app.buttons["paywall.close"].tap()
        createFamily(app, parent: false)
        app.buttons["invite.laterButton"].tap()
        XCTAssertTrue(app.staticTexts["等待家人加入"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["tab.我的"].waitForExistence(timeout: 5))
        app.buttons["tab.我的"].tap()
        XCTAssertTrue(app.staticTexts["守护会员"].waitForExistence(timeout: 5))
        snap("26-子女端 · 我的-会员过期")
    }

    // MARK: - 31 + 32 + 33 + X-扫码加入弹层（已登录游客三态）

    func testTourSignedInGuestStates() {
        let app = launch(payState: "subscribed", devLogin: true, fixture: true)
        passGuidesToThird(app)
        app.buttons["guide.next"].tap()
        XCTAssertTrue(app.buttons["guest.createButton"].waitForExistence(timeout: 10))
        snap("31-已登录 · 未加入家庭")
        scrollAndSnap(app, "31-已登录 · 未加入家庭-下")

        // 已登录创建选身份（无步号）
        app.buttons["guest.createButton"].tap()
        XCTAssertTrue(app.staticTexts["你在家里是什么身份？"].waitForExistence(timeout: 5))
        snap("32-已登录 · 创建家庭")
        app.buttons["role.backButton"].tap()
        XCTAssertTrue(app.buttons["guest.joinButton"].waitForExistence(timeout: 5))

        // X：扫码加入弹层（--ui-test 下相机是 Null 服务，照截当前形态；不点手动输入）。
        // 在输入邀请码页先截（提交查码后本页就离开了）。
        let scanEntry = app.buttons["joincode.scanEntry"]
        if !scanEntry.waitForExistence(timeout: 3) {
            app.buttons["guest.joinButton"].tap()
            XCTAssertTrue(scanEntry.waitForExistence(timeout: 5))
        }
        scanEntry.tap()
        if app.buttons["scan.close"].waitForExistence(timeout: 5) {
            snap("X-扫码加入弹层")
            app.buttons["scan.close"].tap()
        }

        // 33「已登录 · 加入家庭」：原型 33 是加入路径的身份选择页（R-48-14 更正导览映射——
        // 此前误截邀请码输入页，与 09 逐字节相同）。查码走到加入版式选身份页再截。
        let joinInput = app.textFields["joincode.input"]
        XCTAssertTrue(joinInput.waitForExistence(timeout: 5))
        joinInput.tap()
        joinInput.typeText("123456")
        app.buttons["joincode.submit"].tap()
        XCTAssertTrue(app.staticTexts["你在家里是什么身份？"].waitForExistence(timeout: 8))
        snap("33-已登录 · 加入家庭")
    }
}
