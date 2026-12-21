// swift-tools-version:5.9
import PackageDescription

// 广点通(优量汇)转化归因适配包：CAID 归因(zgxMap) + 融合归因(START_APP)
// SDK 2.1.4 静态库(x86_64+arm64, 老式 LC_VERSION_MIN_IPHONEOS 无平台钉死)，
// 因 xcodebuild -create-xcframework 拒绝多平台 fat 库，xcframework 为手工组装：
// 设备切片 = thin arm64，模拟器切片 = 原始 fat 库(arm64+x86_64)。
//
// binary target 不带 HeadersPath（my-rules #24）：本 App 工程同时链 AMapSDKs.xcframework
// （同为带头文件的 library 型 xcframework），两个 ProcessXCFramework 都会向
// <products>/include 拷 module.modulemap → "Multiple commands produce"（AMapKit 注释
// 同实测）。故 xcframework 只留裸 .a，GDTAction 头由 clang target 公共头承载——
// 模块名不变（import GDTAction 走 clang target），与巨量 AdsJuliang 重封装同构。
let package = Package(
    name: "AdsGDT",
    platforms: [.iOS(.v16)],
    products: [
        .library(name: "AdsGDT", targets: ["AdsGDT"]),
    ],
    targets: [
        .binaryTarget(name: "GDTActionSDK", path: "Vendor/GDTAction.xcframework"),
        .target(
            name: "GDTAction",                        // clang：承载 SDK 公共头（含手写 Swift 便捷接口）
            dependencies: [.target(name: "GDTActionSDK")],
            path: "Sources/GDTAction",
            publicHeadersPath: "."
        ),
        .target(name: "AdsGDT", dependencies: ["GDTAction"], path: "Sources/AdsGDT"),
    ]
)
