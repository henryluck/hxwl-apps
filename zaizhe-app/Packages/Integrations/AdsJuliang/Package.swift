// swift-tools-version: 5.9
import PackageDescription

/// 巨量引擎归因采集适配包（BDASignalSDK 2.0.0 源码编译）。
/// 物料来源：github.com/oceanengine/bda_signal_sdk（官方，MIT）。
/// 网络核心 libBDASignalRequestLib 以 xcframework 随包分发——**重封装为裸 .a 切片**
/// （原厂 .framework 壳会被 ASC 归档校验索要 dSYM，见 my-rules #24）；binary target
/// 不带 HeadersPath（与 clang target 公共头撞 modulemap），Swift 生成头收编进
/// BDASignalSDK target 公共头、BDASignalManager.m 的框架式 import 已就地改一行。
/// 模拟器切片 LC_BUILD_VERSION 正常，无 #24 覆写需求。
/// 对接文档：天枢《iOS 对接巨量归因SDK》（docs/tianshu 侧账号文档）。
/// 说明：厂商 podspec 的 BDASignalSwiftFile.swift 为空实现（import Foundation），
/// 且 SPM 混语言 target 有兼容风险，未随包带入；其余源文件保留官方原始字节。
let package = Package(
    name: "AdsJuliang",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "AdsJuliang", targets: ["AdsJuliang"]),
    ],
    targets: [
        // 网络请求核心（官方二进制，静态库）
        .binaryTarget(name: "BDASignalRequestLib", path: "Vendor/BDASignalRequestLib.xcframework"),
        // 采集 SDK 主体（官方 ObjC 源码编译；头文件拍平单目录作公共头。
        // 注意 SPM clang target 无 resources 参数，隐私清单放 Swift 门面 target）
        .target(
            name: "BDASignalSDK",
            dependencies: [.target(name: "BDASignalRequestLib")],
            path: "Sources/BDASignalSDK",
            publicHeadersPath: ".",
            linkerSettings: [
                .linkedFramework("StoreKit"),
                .linkedFramework("UIKit"),
                .linkedFramework("WebKit"),
                .linkedLibrary("c++"),
            ]
        ),
        // Swift 门面：壳层经此调用，不直碰 ObjC；SDK 隐私清单随此 target 资源打包
        .target(
            name: "AdsJuliang",
            dependencies: [.target(name: "BDASignalSDK")],
            path: "Sources/AdsJuliang",
            resources: [.copy("PrivacyInfo.xcprivacy")]
        ),
    ]
)
