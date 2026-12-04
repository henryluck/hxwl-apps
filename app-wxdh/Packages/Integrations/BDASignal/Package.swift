// swift-tools-version: 5.9
import PackageDescription

// 巨量引擎（穿山甲）激活/归因采集 SDK —— BDASignalSDK 1.0.6。
//
// 用途（天枢文档 361-645 / 361-617 §8.4.2）：
//   - 冷启动事件上报（didFinishLaunchingWithOptions）
//   - 隐私协议同意后 startSendingEvents（此前 enableDelayUpload 延时上报）
//   - ATT 授权后 enableIdfa(YES)
//   - Deeplink clickid 采集（anylyseDeeplinkClickidWithOpenUrl）
//
// 来源：官方开源仓库 github.com/oceanengine/bda_signal_sdk，tag 1.0.6，
// MIT 许可（LICENSE 随包入库）。纯 Objective-C 源码（无二进制、无 Protobuf 依赖——
// 1.0.3 起已去除）。按 CocoaPods podspec 的 source_files / resource_bundles 原样接入。
//
// 布局：C target（CBDASignalSDK，内部模块名）→ Swift 薄封装（BDASignalSDK 产品）。
// 与仓库既有 DigitalUnion/CrashBugly 薄封装同构，避开 IDE 对纯 C library 产品的
// blueprint 解析问题；调用侧 `#if canImport(BDASignalSDK)` 条件编译。
//
// 调用时机与业务语义（隐私同意/ATT/归因注入）放在 App 壳层 Sources/，不写死在包里。
let package = Package(
    name: "BDASignal",
    platforms: [.iOS(.v16)],
    products: [
        .library(name: "BDASignalSDK", targets: ["BDASignalSDK"]),
    ],
    targets: [
        // Swift 薄封装：重导出 C 模块，供壳层 import BDASignalSDK 使用
        .target(name: "BDASignalSDK", dependencies: ["CBDASignalSDK"],
                path: "Sources/BDASignalSDK"),
        // 官方 OC 源码，未改动
        .target(
            name: "CBDASignalSDK",
            path: "Sources/CBDASignalSDK",
            sources: ["Classes", "include"],
            resources: [.copy("PrivacyInfo.xcprivacy")],
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("Classes"),
                .headerSearchPath("Classes/Utilities"),
            ],
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("UIKit"),
                .linkedFramework("StoreKit"),
                .linkedFramework("WebKit"),
                .linkedFramework("AdSupport"),
                .linkedLibrary("resolv"),
            ]
        ),
    ]
)
