// swift-tools-version:5.9
import PackageDescription

// 家庭守护业务层：全部页面、状态、主题令牌（GuardianTheme）、AppRouter。
// 永不 import AMapKit / AMapUI——地图能力只经 Capabilities 的 MapService/MapViews 协议（契约 §3）。
let package = Package(
    name: "GuardianKit",
    platforms: [.iOS(.v16)],
    products: [
        .library(name: "GuardianKit", targets: ["GuardianKit"]),
    ],
    dependencies: [
        .package(path: "../CoreKit"),
        .package(path: "../GuardianCore"),
        .package(path: "../Capabilities"),
    ],
    targets: [
        .target(name: "GuardianKit", dependencies: ["CoreKit", "GuardianCore", "Capabilities"]),
    ]
)
