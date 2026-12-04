import XCTest
@testable import Capabilities

/// 1118 AR 步行导航（Task 2）：百度 SDK init 门控纯函数——
/// 「隐私同意 ∧ AK 非空」才放行（设计红线：SDK 动作不得早于同意时机）。
/// 1129 另锁一条硬约束：App 产物目录名必须纯 ASCII（百度 SDK 的路径转码问题，见下方用例）。
final class BaiduGateTests: XCTestCase {
    func testNotAgreedBlocksEvenWithAK() {
        XCTAssertFalse(BaiduGate.shouldStart(privacyAgreed: false, ak: "ak-x"),
                       "未同意隐私 → 一律不放行（高德「同意时机=SDK动作时机」同款红线）")
    }

    func testEmptyAKBlocksEvenIfAgreed() {
        XCTAssertFalse(BaiduGate.shouldStart(privacyAgreed: true, ak: nil))
        XCTAssertFalse(BaiduGate.shouldStart(privacyAgreed: true, ak: ""))
    }

    func testAgreedWithAKPasses() {
        XCTAssertTrue(BaiduGate.shouldStart(privacyAgreed: true, ak: "ak-x"))
    }

    /// 1129 真机 A/B 定案（同一构建只换安装目录名，多轮）：百度步行导航 SDK 打开离线语音数据文件前，
    /// 会把路径（UTF-8）再编码成 GB18030 字节串——App 包目录名含非 ASCII 字符（曾经的
    /// 「全能智能导航.app」）时编码后的字节当路径打不开，数据文件校验失败，导航全程静音。
    /// 桌面名不受影响（走 CFBundleDisplayName）。
    func testBundleFolderNameIsASCII() {
        // 前置：本用例靠宿主型测试靶（TEST_HOST）让 Bundle.main 指向 App；宿主一旦丢失，
        // Bundle.main 会变成 ASCII 名的 xctest runner，下面的断言就成了空转——先钉死包名。
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.jlsk.qnzndh", "宿主丢失：Bundle.main 不是 App")
        let folder = URL(fileURLWithPath: Bundle.main.bundlePath).lastPathComponent
        XCTAssertTrue(folder.allSatisfy(\.isASCII),
                      "App 产物目录名含非 ASCII 字符：\(folder)（PRODUCT_NAME 须纯 ASCII，见 project.yml）")
    }
}
