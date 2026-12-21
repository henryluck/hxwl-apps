// swift-tools-version: 5.9
import PackageDescription

/// 数盟（Digital Union）du 3.8.3 适配包：CDID（getQueryID）+ 数盟 IDFA（getAdsID）。
/// 物料：天枢文档 361-617 附件《数盟SDK3.8.3》（v3.8.3 小迈去冲突正式包）。
///
/// **原厂 framework 形态**（2026-09-15 app-clarity 真机对照实验定案，5d85ac4 同步）：
/// 此前裸 .a 重封装形态下，字节完全相同的 SDK 从未完成过一次服务端请求（getQueryID
/// 秒回空、trace 恒空）——换回原厂 .framework 壳后首帧前预热即拿到 CDID。
/// 机制未深究，厂商给什么形态就用什么形态。framework 自带 Clang module（import du），
/// 不再需要 duSDK 载体；Release 归档的 ASC dSYM 存根壳雷由工程 postBuildScripts 拆除
/// （project.yml，见 app-clarity 1ef7c95）。
/// 风控子模块（onEvent sessionID / getDeviceLabel / tongdunTimeout 定时器）按文档 §3 备注裁剪未接
/// （官方 Demo MustangOpenDev 同样屏蔽风控段）。
/// 对接文档：天枢《iOS-基础服务对接中台服务Api（新版）》8.3 数盟。
let package = Package(
    name: "RiskShumeng",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "RiskShumeng", targets: ["RiskShumeng"]),
    ],
    targets: [
        // 原厂 framework 形态 xcframework（带 Headers/Modules，module 名 du）——真机
        // 实证 .a 裸切片形态下 SDK 网络子系统不工作（CDID 恒空）
        .binaryTarget(name: "DULib", path: "Vendor/du.xcframework"),
        .target(
            name: "RiskShumeng",
            dependencies: ["DULib"],
            resources: [.copy("PrivacyInfo.xcprivacy")]
        ),
    ]
)
