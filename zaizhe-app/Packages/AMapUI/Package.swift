// swift-tools-version:5.9
import PackageDescription

// 高德地图视图与地图能力实现：AMapMapService（POI/逆地理）与 AMapViews（视图工厂）。
// 只在壳层装配（契约 §3：唯一知道 AMapUI 的地方是 Zaizhe 壳）。
let package = Package(
    name: "AMapUI",
    platforms: [.iOS(.v16)],
    products: [
        .library(name: "AMapUI", targets: ["AMapUI"]),
    ],
    dependencies: [
        .package(path: "../AMapKit"),
        .package(path: "../CoreKit"),
        .package(path: "../GuardianCore"),
        .package(path: "../Capabilities"),
    ],
    targets: [
        .target(name: "AMapUI", dependencies: ["AMapKit", "CoreKit", "GuardianCore", "Capabilities"]),
    ]
)
