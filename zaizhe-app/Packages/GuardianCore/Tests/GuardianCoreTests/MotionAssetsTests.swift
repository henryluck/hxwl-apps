import XCTest
@testable import GuardianCore

/// V4.11 动效物料清单（motion.json 逐项：文件名 / 循环口径 / 静态备用）
final class MotionAssetsTests: XCTestCase {
    func testSplashPlaysOnceWithLoadingAndStillImages() {
        XCTAssertEqual(MotionAssets.splash, MotionAsset(videoName: "splash", stillName: "SplashStill", loops: false))
        XCTAssertEqual(MotionAssets.splashLoadImageName, "SplashLoad")
    }

    func testGuidePagesLoopInOrder() {
        XCTAssertEqual(MotionAssets.guidePages, [
            MotionAsset(videoName: "guide-01", stillName: "GuideFamily", loops: true),
            MotionAsset(videoName: "guide-02", stillName: "GuideLocation", loops: true),
            MotionAsset(videoName: "guide-03", stillName: "GuideCare", loops: true),
        ])
    }

    func testPaywallHeaderLoops() {
        XCTAssertEqual(MotionAssets.paywall, MotionAsset(videoName: "paywall", stillName: "PaywallHeader", loops: true))
    }

    func testSubdirectoryAndMissingResourceReturnsNil() {
        XCTAssertEqual(MotionAssets.subdirectory, "Motion")
        // 测试 bundle 不含 App 的 Motion 资源：解析必须安全返回 nil（回退静态备用图）
        XCTAssertNil(MotionAssets.url(for: MotionAssets.splash, in: .main))
    }
}
