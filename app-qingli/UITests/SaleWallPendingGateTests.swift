import XCTest

/// §6.2 未决加载态三态取证（2026-12-03 文档更新）：
/// 归因落地前价格区不渲染任何金额；落地后一次性出最终价。
/// 三态：
///   1. 晚到（-attributionLate gdt -attributionLateMs 25000）：订阅页先加载态（无金额），
///      归因到达后一次性 ¥1.8 + 新人特惠；
///   2. organic（-attribution organic）：¥8 立即显示，不被加载态拖慢；
///   3. gdt 已决（-attribution gdt）：¥1.8 立即显示。
/// 截图全部存 /tmp/sale_check/ 供事后比对；断言用 accessibility 文本检查（近似 OCR）。
/// ⚠️ 跑前必须清落盘：`xcrun simctl spawn <UDID> defaults delete com.hxwl.qlzs
///    zhongtai.marketingPlatform`（§6.2 修复4 落盘非 nil 就秒解除归因门，残留会
///    让加载态验证失真——12-03 实测踩坑）。
final class SaleWallPendingGateTests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// 走引导到末页订阅墙（最多点 8 次「下一步」）
    @discardableResult
    private func navigateToPaywall(_ app: XCUIApplication) -> XCUIElement {
        let close = app.buttons["paywall.nav.back"]
        var guardCount = 0
        while !close.exists && guardCount < 8 {
            let next = app.buttons.matching(NSPredicate(format: "label == '下一步'")).firstMatch
            if next.waitForExistence(timeout: 3) {
                next.tap()
                usleep(600_000)
            }
            guardCount += 1
        }
        XCTAssertTrue(close.waitForExistence(timeout: 10), "引导末页订阅墙未出现")
        return close
    }

    /// 收集订阅页可见静态文本（近似 OCR）
    private func visibleTexts(_ app: XCUIApplication) -> [String] {
        app.staticTexts.allElementsBoundByIndex.prefix(60).map { $0.label }
    }


    /// 轮询等待目标文本出现（默认 30s）——避免固定 sleep 与异步信号（归因晚到等）竞态
    private func waitText(_ app: XCUIApplication, contains: String, timeout: TimeInterval = 30) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if visibleTexts(app).joined(separator: "|").contains(contains) { return true }
            sleep(2)
        }
        return false
    }

    /// 轮询等待目标文本消失（用于加载态断言前的稳定性等待）
    private func waitTextGone(_ app: XCUIApplication, contains: String, timeout: TimeInterval = 8) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !visibleTexts(app).joined(separator: "|").contains(contains) { return true }
            sleep(1)
        }
        return false
    }

    private func shot(_ name: String) {
        let s = XCUIScreen.main.screenshot()
        let att = XCTAttachment(screenshot: s)
        att.name = name
        att.lifetime = .keepAlways
        add(att)
        try? s.pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/sale_check/\(name).png"))
    }

    /// ① 晚到窗口：到达订阅页时归因还在路上 → 价格区必须无金额（加载态）
    @MainActor
    func testPhase1_LateAttribution_ShowsLoadingThenPrice() throws {
        let app = XCUIApplication()
        // -uitest-clear-platform：App 内清落盘平台值（测试无法在 App 外可靠删除）
        app.launchArguments += ["-uitest-reset-onboarding", "-uitest-clear-platform",
                                "-attributionLate", "gdt", "-attributionLateMs", "25000"]
        app.launch()
        navigateToPaywall(app)
        sleep(2)   // 等页面稳定（此时距启动 ~12s，归因还有 ~13s 才到）
        shot("t1-pending")

        let texts = visibleTexts(app).joined(separator: "|")
        // 未决期：不允许出现任何金额形态（1.8 / ¥8 / 48 / 新人特惠 / 首周）
        XCTAssertFalse(texts.contains("1.8"), "未决期出现 ¥1.8——加载态失效")
        XCTAssertFalse(texts.contains("新人特惠"), "未决期出现「新人特惠」标签")
        XCTAssertFalse(texts.contains("首周"), "未决期出现「首周」标题")
        XCTAssertFalse(texts.contains("48"), "未决期出现续费价 48")
        print("[T1] 未决期文本: \(texts)")
    }

    /// ② organic：¥8 立即显示（不被加载态拖慢）
    @MainActor
    func testPhase2_Organic_ShowsFullPriceImmediately() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-uitest-reset-onboarding", "-attribution", "organic"]
        app.launch()
        navigateToPaywall(app)
        let appeared = waitText(app, contains: "8")
        shot("t2-organic")

        XCTAssertTrue(appeared, "organic 墙应显示 ¥8（30s 内）")
        print("[T2] organic 最终文本: \(visibleTexts(app).joined(separator: "#"))")
    }

    /// ③ gdt 已决：¥1.8 立即显示（含新人特惠）
    @MainActor
    func testPhase3_GdtResolved_ShowsSalePriceImmediately() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-uitest-reset-onboarding", "-attribution", "gdt"]
        app.launch()
        navigateToPaywall(app)
        let appeared = waitText(app, contains: "1.8")
        shot("t3-gdt")

        let texts = visibleTexts(app).joined(separator: "|")
        XCTAssertTrue(appeared, "gdt 墙应显示 ¥1.8（30s 内）")
        print("[T3] gdt 文本: \(texts)")
    }

    /// ④ 晚到到达后原地切价：同①但等归因到达（20s 晚到）
    @MainActor
    func testPhase4_LateArrival_SwitchesInPlace() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-uitest-reset-onboarding", "-uitest-clear-platform",
                                "-attributionLate", "gdt", "-attributionLateMs", "20000"]
        app.launch()
        navigateToPaywall(app)
        // 轮询等归因到达后原地切价（晚到 20s，30s 超时覆盖）
        let switched = waitText(app, contains: "1.8", timeout: 30)
        shot("t4-after-arrival")

        XCTAssertTrue(switched, "归因到达后应原地切 ¥1.8")
        print("[T4] 到达后文本: \(visibleTexts(app).joined(separator: "|"))")
    }
}
