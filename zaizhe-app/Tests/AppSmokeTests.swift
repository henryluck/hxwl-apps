import XCTest

@testable import Zaizhe

/// 宿主单测占位：确认 App 模块可加载、bundle id 正确。
/// 后续任务在此目录补充启动流程/装配相关测试。
final class AppSmokeTests: XCTestCase {
    func testHostAppBundleID() {
        let bundleID = Bundle.main.bundleIdentifier ?? Bundle(for: AppSmokeTests.self).bundleIdentifier ?? ""
        XCTAssertTrue(bundleID.hasPrefix("com.hxwl.zaizem"), "bundle id 应为 com.hxwl.zaizem 前缀，实际 \(bundleID)")
    }
}
