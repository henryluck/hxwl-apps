import XCTest

/// 1207 回归：压缩页「重新选择」时相册内回显已选照片、可取消选中。
/// 实现说明：选择器已从系统 PHPicker 换成自建 QingliMediaPicker——
/// iOS 26.1+ 系统预选勾选不显示（Apple 论坛 thread/807678 系统级 bug），
/// 不传 photoLibrary 时系统不给 assetIdentifier（首次选中全是临时项）。
/// 用例流程：压缩 Tab → 添加照片 → 自建选择器勾 2 张 → 完成
/// → 重新选择 → 断言勾选回显（isSelected trait + 完成(N) 计数）
/// → 取消勾选 1 张 → 完成 → 断言已选数变为 1。
final class CompressRepickEchoTests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    @MainActor
    func testRepickEchoesSelectionAndAllowsDeselect() throws {
        let app = XCUIApplication()
        // 1208：-uitest-photo-granted 让压缩页添加入口绕过相册权限检查（xcodebuild test
        // 每次重装 App 重置 TCC，模拟器权限面板自动化不可靠；选择器本身用 PHAsset
        // fetch 读库，权限重置后 limited/authorized 语义由系统保证——模拟器上
        // addmedia 灌的图在 reset 后 fetch 返回空会 XCTSkip，不影响断言环境）。
        app.launchArguments = ["-uitest-reset-onboarding", "-uitest-skip-onboarding", "-uitest-pro",
                               "-uitest-photo-granted"]
        app.launch()

        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["允许", "Allow", "好", "OK"] {
            let btn = springboard.buttons[label]
            if btn.waitForExistence(timeout: 2) { btn.tap(); break }
        }

        _ = app.buttons["home.primaryAction"].waitForExistence(timeout: 12)
        // 1208：测试重装后相册权限被重置 → App 内弹「需要访问照片权限」alert，
        // 点「去设置」会跳出 App（设置页无法自动化返回），改点「取消」，
        // 由外部预先 simctl privacy grant photos 兜底（重装后需重新 grant）。
        if app.alerts["需要访问照片权限"].waitForExistence(timeout: 3) {
            app.alerts["需要访问照片权限"].buttons["取消"].tap()
            sleep(1)
        }
        // 归因门 3s 超时会补弹订阅墙/挽留页，循环清干净（与其他用例同口径）
        let size = app.frame.size
        for _ in 0..<3 {
            if app.buttons["flashSale.close"].waitForExistence(timeout: 2) {
                app.buttons["flashSale.close"].tap()
                sleep(2)
                continue
            }
            if app.staticTexts["会员权益"].exists || app.buttons["立即解锁权益"].exists {
                app.coordinate(withNormalizedOffset: CGVector(dx: 35.0 / size.width,
                                                              dy: 80.0 / size.height)).tap()
                sleep(2)
                let later = app.buttons["我再想想"]
                if later.waitForExistence(timeout: 4) { later.tap(); sleep(2) }
                continue
            }
            break
        }
        sleep(6)

        // 进压缩 Tab，确认在照片分段
        guard app.buttons["tab.压缩"].waitForExistence(timeout: 6) else {
            snap(app, "e0-找不到压缩Tab"); XCTFail("找不到压缩 Tab"); return
        }
        app.buttons["tab.压缩"].tap()
        _ = app.buttons["compress.segment.照片压缩"].waitForExistence(timeout: 5)
        if app.buttons["compress.segment.照片压缩"].exists {
            app.buttons["compress.segment.照片压缩"].tap()
        }
        guard app.buttons["compress.addPhoto"].waitForExistence(timeout: 6) else {
            snap(app, "e1-找不到添加区"); XCTFail("找不到照片添加区"); return
        }
        app.buttons["compress.addPhoto"].tap()
        sleep(2)
        // 1208：权限钩子 -uitest-photo-granted 已让添加入口直接放行；若仍弹
        // 「需要访问照片权限」alert 说明钩子未生效（构建/参数问题），直接失败。
        if app.alerts["需要访问照片权限"].waitForExistence(timeout: 2) {
            app.alerts["需要访问照片权限"].buttons["取消"].tap()
            snap(app, "e1b-权限alert出现")
            XCTFail("-uitest-photo-granted 钩子未生效，检查 launchArguments")
            return
        }

        // ---- 第一次选择：勾 2 张（自建选择器：picker.confirm 出现即面板已开）----
        guard app.buttons["picker.confirm"].waitForExistence(timeout: 8) else {
            snap(app, "e2-选择器未打开"); XCTFail("自建选择器未打开"); return
        }
        snap(app, "e3-选择器已开")
        let cells = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'picker.asset.'")).allElementsBoundByIndex
        guard cells.count >= 2 else {
            snap(app, "e4-相册照片不足"); throw XCTSkip("模拟器相册不足 2 张照片，跳过")
        }
        cells[0].tap(); sleep(1)
        cells[1].tap(); sleep(1)
        let confirm1 = app.buttons["picker.confirm"]
        XCTAssertTrue(confirm1.label.contains("2"), "勾 2 张后完成按钮应显示计数 2，实际: \(confirm1.label)")
        snap(app, "e5-已勾2张")
        confirm1.tap()
        sleep(2)

        // 断言已选态出现（预估卡文案「原照片」或开始压缩按钮）
        let startBtn = app.buttons["开始压缩"]
        XCTAssertTrue(startBtn.waitForExistence(timeout: 6), "选完照片后应出现开始压缩按钮")
        // 1208：多选预览轮播回归——多选时右下角应有「1/2」页码角标（定宽大图轮播；
        // 旧实现 maxWidth:.infinity 在横向 ScrollView 里塌缩成碎条，无角标）。
        let pageBadge = app.staticTexts["1/2"]
        XCTAssertTrue(pageBadge.waitForExistence(timeout: 4),
                      "多选预览应显示页码角标 1/2（定宽轮播布局标志）")
        snap(app, "e6-已选2张回到压缩页")

        // ---- 重新选择：断言回显 ----
        let repick = app.buttons["compress.repick"]
        guard repick.waitForExistence(timeout: 5) else {
            snap(app, "e7-找不到重新选择"); XCTFail("找不到重新选择按钮"); return
        }
        repick.tap()
        sleep(2)
        guard app.buttons["picker.confirm"].waitForExistence(timeout: 8) else {
            snap(app, "e8-重选面板未打开"); XCTFail("重新选择面板未打开"); return
        }
        snap(app, "e9-重选面板已开")

        // 回显断言①：完成按钮计数仍为 2
        let confirm2 = app.buttons["picker.confirm"]
        XCTAssertTrue(confirm2.label.contains("2"),
                      "重选时回显应显示 2 张已勾选，实际完成按钮: \(confirm2.label)")

        // 回显断言②：有两张 cell 带 isSelected trait
        let selectedCells = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'picker.asset.' AND isSelected == true"))
        XCTAssertEqual(selectedCells.count, 2,
                       "重选面板应有 2 张照片带勾选态，实际 \(selectedCells.count)")
        snap(app, "e10-回显2张勾选")

        // ---- 取消选中一张 → 完成 → 已选变 1 ----
        selectedCells.allElementsBoundByIndex[0].tap()
        sleep(1)
        let confirm3 = app.buttons["picker.confirm"]
        XCTAssertTrue(confirm3.label.contains("1"), "取消一张后完成按钮应显示 1，实际: \(confirm3.label)")
        confirm3.tap()
        sleep(2)

        // 回到压缩页：点开始压缩前的已选数可以通过重开选择器验证（列表只剩 1 张预览也算过）
        // 直接断言：重新进入选择器，计数为 1
        let repick2 = app.buttons["compress.repick"]
        XCTAssertTrue(repick2.waitForExistence(timeout: 5), "完成选择后重新选择按钮应存在")
        repick2.tap()
        _ = app.buttons["picker.confirm"].waitForExistence(timeout: 8)
        let confirm4 = app.buttons["picker.confirm"]
        XCTAssertTrue(confirm4.exists && confirm4.label.contains("1"),
                      "取消选中 1 张后再次进入选择器应只回显 1 张，实际: \(confirm4.label)")
        snap(app, "e11-取消后回显1张")
        app.buttons["picker.cancel"].tap()
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
