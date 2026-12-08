import EventKit
import XCTest

/// 1205 功能调整回归：压缩一级 Tab + 百宝箱新布局 + 日历日程清理。
/// 三条主链路各一条用例（-uitest-pro 跳订阅门；跳过引导直达主界面）。
final class RestructureVerifyTests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    /// 需求1：底部 4 Tab（首页/压缩/百宝箱/个人中心）；压缩 Tab 顶部标题 +
    /// 照片/视频分段切换；百宝箱不再有照片压缩/视频压缩宫格。
    @MainActor
    func testCompressIsTopLevelTab() throws {
        let app = launch()
        snap(app, "r0-主界面-4tab")

        // 4 个 Tab 都在
        for tab in ["首页", "压缩", "百宝箱", "个人中心"] {
            XCTAssertTrue(app.buttons["tab.\(tab)"].waitForExistence(timeout: 6),
                          "缺少 tab.\(tab)")
        }

        // 进压缩 Tab：标题 + 两个分段（模式有 AppStorage 记忆，显式切到照片再断言）
        app.buttons["tab.压缩"].tap()
        XCTAssertTrue(app.staticTexts["压缩"].waitForExistence(timeout: 6), "压缩标题未出现")
        XCTAssertTrue(app.buttons["compress.segment.照片压缩"].exists, "照片压缩分段缺失")
        XCTAssertTrue(app.buttons["compress.segment.视频压缩"].exists, "视频压缩分段缺失")
        app.buttons["compress.segment.照片压缩"].tap()
        XCTAssertTrue(app.buttons["compress.addPhoto"].waitForExistence(timeout: 6),
                      "照片分段应显示照片添加区")
        snap(app, "r1-压缩Tab-照片")

        // 切视频分段 → 添加区变视频
        app.buttons["compress.segment.视频压缩"].tap()
        XCTAssertTrue(app.buttons["compress.addVideo"].waitForExistence(timeout: 6),
                      "切视频后应显示视频添加区")
        snap(app, "r2-压缩Tab-视频")

        // 百宝箱：宫格不再有压缩入口
        app.buttons["tab.百宝箱"].tap()
        XCTAssertTrue(app.buttons["tool.照片修复"].waitForExistence(timeout: 6), "照片修复缺失")
        XCTAssertFalse(app.buttons["tool.照片压缩"].exists, "照片压缩不应在百宝箱")
        XCTAssertFalse(app.buttons["tool.视频压缩"].exists, "视频压缩不应在百宝箱")
        snap(app, "r3-百宝箱新布局")
    }

    /// 需求2+3：百宝箱「更多清理」两个入口各自进入对应二级页。
    @MainActor
    func testToolboxMoreCleanEntries() throws {
        let app = launch()

        app.buttons["tab.百宝箱"].tap()
        // 日历日程清理入口 → 二级页（分段 + 删除按钮）
        XCTAssertTrue(app.buttons["tool.日历日程清理"].waitForExistence(timeout: 6),
                      "日历日程清理入口缺失")
        app.buttons["tool.日历日程清理"].tap()
        XCTAssertTrue(app.buttons["calendar.segment.过期日程"].waitForExistence(timeout: 8),
                      "日历清理页分段缺失")
        XCTAssertTrue(app.buttons["calendar.segment.过期提醒事项"].exists, "提醒分段缺失")
        XCTAssertTrue(app.buttons["calendar.delete"].waitForExistence(timeout: 6), "删除按钮缺失")
        // 模拟器首次进入会弹日历/提醒权限框——等弹窗出现再点允许，
        // 授权后页面自动重查（CalendarCleanView scenePhase active 刷新）
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["允许完全访问", "Allow Full Access", "允许", "Allow", "好", "OK"] {
            let btn = sb.buttons[label]
            if btn.waitForExistence(timeout: 6) { btn.tap(); break }
        }
        sleep(3)
        let hasList = app.buttons["calendar.selectAll"].exists
        let hasEmpty = app.staticTexts["暂无待清理项"].exists
        XCTAssertTrue(hasList || hasEmpty, "应显示列表或空态（列表=\(hasList) 空态=\(hasEmpty)）")
        snap(app, hasList ? "r4-日历清理-列表" : "r4-日历清理-空态")

        // APP缓存清理入口 → 指引列表
        app.navigationBars.buttons.firstMatch.tap()
        sleep(1)
        XCTAssertTrue(app.buttons["tool.APP缓存清理"].waitForExistence(timeout: 6),
                      "APP缓存清理入口缺失")
        app.buttons["tool.APP缓存清理"].tap()
        XCTAssertTrue(app.buttons["guide.open.wechat"].waitForExistence(timeout: 8),
                      "指引列表未出现")
        snap(app, "r5-缓存指引列表")
    }

    /// 需求3完整链路（-uitest-seed-calendar 种子数据）：列表渲染 → 勾选圆切换 →
    /// 全选/取消全选 → 删除 → 空态。
    /// 弹墙处理与 launch() 一致（手动关墙；-uitest-no-paywall 在本用例下会被
    /// splash 后的弹墙时序绕过，实测不稳）。
    @MainActor
    func testCalendarCleanListSelectDelete() throws {
        // -uitest-pro：跳过订阅门（删除走 CoreFeatureGate.gate(pay)，未订阅会拉订阅墙）
        let app = launch(extraArguments: ["-uitest-seed-calendar", "-uitest-pro"])
        // 种子分支在权限申请前 return，无需真实日历权限

        app.buttons["tab.百宝箱"].tap()
        XCTAssertTrue(app.buttons["tool.日历日程清理"].waitForExistence(timeout: 8),
                      "百宝箱或日历入口未出现")
        app.buttons["tool.日历日程清理"].tap()
        XCTAssertTrue(app.buttons["calendar.segment.过期日程"].waitForExistence(timeout: 8),
                      "日历清理页未出现")
        sleep(2)

        // 种子 4 条过期日程：全选行 + 4 列表行
        XCTAssertTrue(app.buttons["calendar.selectAll"].waitForExistence(timeout: 6),
                      "全选按钮缺失")
        XCTAssertTrue(app.staticTexts["开会"].exists, "日程「开会」未渲染")
        XCTAssertTrue(app.staticTexts["点喂猫"].exists, "日程「点喂猫」未渲染")
        XCTAssertTrue(app.staticTexts["2026.9.10"].exists, "过期日期未渲染")
        snap(app, "c1-日历列表")

        // 删除按钮无选中时禁用 → 全选 → 取消全选 → 全选
        // 「全选/取消全选」文字在 Button 内 → XCUITest 暴露为 buttons 而非 staticTexts
        app.buttons["calendar.selectAll"].tap()
        XCTAssertTrue(app.buttons["取消全选"].waitForExistence(timeout: 4), "全选后应显示「取消全选」")
        app.buttons["calendar.selectAll"].tap()
        XCTAssertTrue(app.buttons["全选"].waitForExistence(timeout: 4), "取消全选后应显示「全选」")
        app.buttons["calendar.selectAll"].tap()
        sleep(1)
        snap(app, "c2-全选态")

        // 删除 → 空态
        app.buttons["calendar.delete"].tap()
        XCTAssertTrue(app.staticTexts["暂无待清理项"].waitForExistence(timeout: 8),
                      "删除后应出现空态")
        snap(app, "c3-删除后空态")

        // 分段切到过期提醒事项：种子 2 条
        app.buttons["calendar.segment.过期提醒事项"].tap()
        XCTAssertTrue(app.staticTexts["交房租"].waitForExistence(timeout: 6),
                      "提醒「交房租」未渲染")
        snap(app, "c4-过期提醒列表")
    }

    // MARK: - 1207 回归：切后台回来列表消失 / 闪退

    /// 用户反馈：在「日历日程清理」页切到别的 App 再切回来，过期日程突然变成「暂无」，
    /// 随后 App 闪退。本用例走**真实 EventKit 链路**（不用 -uitest-seed-calendar 假数据，
    /// 那条分支在权限申请前就 return 了，覆盖不到真实查询），断言：
    /// ①回前台后 App 仍在前台（没被 watchdog 杀掉）；②列表条目没有消失。
    @MainActor
    func testCalendarCleanSurvivesBackgroundSwitch() throws {
        seedPastCalendarEvents()

        let app = launch()
        app.buttons["tab.百宝箱"].tap()
        XCTAssertTrue(app.buttons["tool.日历日程清理"].waitForExistence(timeout: 8),
                      "百宝箱或日历入口未出现")
        app.buttons["tool.日历日程清理"].tap()

        // App 自身的日历/提醒权限弹窗（首次进入）
        allowSystemPermissionIfPresent(timeout: 8)
        sleep(3)

        XCTAssertTrue(app.buttons["calendar.selectAll"].waitForExistence(timeout: 12),
                      "应显示过期日程列表（说明真实 EventKit 查询有结果）")
        let before = calendarItemCount(app)
        XCTAssertGreaterThan(before, 0, "过期日程条目数为 0")
        snap(app, "bg1-切后台前")

        // 模拟「切到别的 App」：Home 键 → 停留 → 回前台
        XCUIDevice.shared.press(.home)
        sleep(5)
        app.activate()
        sleep(5)

        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10),
                      "回前台后 App 已退出（闪退）")
        XCTAssertTrue(app.buttons["calendar.segment.过期日程"].exists, "回前台后已离开日历页")
        XCTAssertTrue(app.buttons["calendar.selectAll"].waitForExistence(timeout: 10),
                      "回前台后过期日程列表消失（页面变成空态）")
        let after = calendarItemCount(app)
        XCTAssertGreaterThanOrEqual(after, before,
                                    "回前台后条目数变少：\(before) → \(after)")
        snap(app, "bg2-切后台回来")

        // 再切一次，验证重复切后台不会累积异常（用户反馈是「会」出现，可重复触发）
        XCUIDevice.shared.press(.home)
        sleep(5)
        app.activate()
        sleep(5)
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10),
                      "第二次回前台 App 已退出（闪退）")
        XCTAssertTrue(app.buttons["calendar.selectAll"].waitForExistence(timeout: 10),
                      "第二次回前台列表消失")
        snap(app, "bg3-第二次切后台回来")
    }

    @MainActor
    private func calendarItemCount(_ app: XCUIApplication) -> Int {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "calendar.item.")).count
    }

    /// 点掉系统权限弹窗（App 请求日历权限 / 测试进程请求日历权限都用这套文案）
    private func allowSystemPermissionIfPresent(timeout: TimeInterval) {
        let sb = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["允许完全访问", "Allow Full Access", "允许", "Allow", "好", "OK"] {
            let btn = sb.buttons[label]
            if btn.waitForExistence(timeout: timeout / 6) { btn.tap(); return }
        }
    }

    /// 用 EventKit 往模拟器日历写入 3 条过期日程（昨天/前天/大前天）。
    /// 走正规 API，保证 EventKit 的 OccurrenceCache 一致；按标题前缀幂等清理旧种子。
    private func seedPastCalendarEvents() {
        let store = EKEventStore()
        let sem = DispatchSemaphore(value: 0)
        if #available(iOS 17.0, *) {
            store.requestFullAccessToEvents { _, _ in sem.signal() }
        } else {
            store.requestAccess(to: .event) { _, _ in sem.signal() }
        }
        // 请求是异步的：先让它把弹窗弹出来，点掉后再等回调
        sleep(1)
        allowSystemPermissionIfPresent(timeout: 10)
        _ = sem.wait(timeout: .now() + 15)

        let calendars = store.calendars(for: .event).filter { $0.allowsContentModifications }
        guard let cal = store.defaultCalendarForNewEvents ?? calendars.first else {
            XCTFail("模拟器没有可写日历，无法灌种子")
            return
        }
        // 清旧种子
        let pred = store.predicateForEvents(withStart: Date().addingTimeInterval(-60 * 86400),
                                            end: Date(), calendars: nil)
        for e in store.events(matching: pred) where (e.title ?? "").hasPrefix("UITest过期") {
            try? store.remove(e, span: .thisEvent, commit: false)
        }
        for i in 0..<3 {
            let e = EKEvent(eventStore: store)
            e.calendar = cal
            e.title = "UITest过期\(i)"
            e.startDate = Date().addingTimeInterval(-Double(86400 * (i + 1)))
            e.endDate = e.startDate.addingTimeInterval(1800)
            try? store.save(e, span: .thisEvent, commit: false)
        }
        try? store.commit()
    }

    // MARK: - Helpers

    @MainActor
    private func launch(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-reset-onboarding", "-uitest-skip-onboarding"] + extraArguments
        app.launch()

        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["允许完全访问", "Allow Full Access", "允许", "Allow", "好", "OK"] {
            let btn = springboard.buttons[label]
            if btn.waitForExistence(timeout: 1.5) { btn.tap(); break }
        }

        _ = app.buttons["tab.首页"].waitForExistence(timeout: 15)
        // 弹层清理循环：订阅墙(✕) → 挽留页(限时特惠✕/我再想想) → 可能再接订阅墙，最多三轮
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
        // 等首页扫描稳定
        sleep(4)
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
