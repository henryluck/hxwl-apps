// swift-tools-version:5.9
import PackageDescription

// 能力层：协议 + 实现 + Null 兜底。天枢客户端（按新契约重写在后续任务）与 StoreKit 2。
// 依赖 GuardianCore：家庭业务/代理请求全部经 GuardianCore.EncryptedAPIClient 发出（契约 §3）。
let package = Package(
    name: "Capabilities",
    platforms: [.iOS(.v16)],
    products: [
        .library(name: "Capabilities", targets: ["Capabilities"]),
    ],
    dependencies: [
        .package(path: "../CoreKit"),
        .package(path: "../GuardianCore"),
    ],
    targets: [
        .target(name: "Capabilities", dependencies: ["CoreKit", "GuardianCore"]),
    ]
)
