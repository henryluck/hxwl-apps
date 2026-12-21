// swift-tools-version:5.9
import PackageDescription

// 纯逻辑与网络层：与服务端 JSON 同名的模型、加密接口层、纯函数策略。
// platforms 含 macOS 13 —— swift test 在 macOS 上跑（契约 §7：本包不得 import UIKit）。
let package = Package(
    name: "GuardianCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "GuardianCore", targets: ["GuardianCore"]),
    ],
    targets: [
        .target(name: "GuardianCore"),
        .testTarget(name: "GuardianCoreTests", dependencies: ["GuardianCore"]),
    ]
)
