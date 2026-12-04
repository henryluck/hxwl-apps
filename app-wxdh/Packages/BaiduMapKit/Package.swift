// swift-tools-version: 5.9
import PackageDescription

// 百度地图步骑行 SDK 本地封装包（1118 AR 步行导航）。镜像 AMapKit 模式：
// CocoaPods BaiduWalkNaviKit 8.0.0 完整步骑行包经 Scripts/repack.sh 合并重打为单个
// library 型 xcframework（设备片 Base/Map/WalkNavi/TTS/opencv/Masonry/zstd 全量原成员
// + 基础地图 utils.o 补丁；模拟器片借官方 XCF 包 arm64-sim 切片）。版本/SHA256/转制
// 脚本见 SDK-BINARIES.md（转制 v3 节）。
// 资源（mapapi/navigation/baiduTTSSDK bundle）在 Resources/，由宿主 App 经
// project.yml Copy Bundle Resources 落主包根（SDK 按主包相对路径取，AMapKit 同例）。
let package = Package(
    name: "BaiduMapKit",
    platforms: [.iOS(.v16)],
    products: [
        .library(name: "BaiduMapKit", targets: ["BaiduMapKit"]),
    ],
    targets: [
        // library 型**免 modulemap**：headers 不进 xcframework（Xcode 共享 include/ 会与
        // AMapSDKs 的 module.modulemap 相撞）；模块由 BaiduSDKsBridge ObjC target 提供
        .binaryTarget(name: "BaiduSDKs", path: "Frameworks/BaiduSDKs.xcframework"),
        .target(
            name: "BaiduSDKsBridge",
            dependencies: ["BaiduSDKs"],
            path: "Sources/BaiduSDKsBridge",
            publicHeadersPath: "include"
        ),
        .target(
            name: "BaiduMapKit",
            dependencies: ["BaiduSDKsBridge"],
            path: "Sources/BaiduMapKit",
            linkerSettings: [
                .linkedLibrary("z"),
                .linkedLibrary("iconv"),   // TTS/BAR 字符转码（系统 libiconv）
                .linkedLibrary("c++"),     // opencv/SDK C++ 运行时
                .linkedLibrary("sqlite3"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreLocation"),
                .linkedFramework("CoreMotion"),
                .linkedFramework("CoreTelephony"),
                .linkedFramework("Accelerate"),
                .linkedFramework("OpenGLES"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("Security"),
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("WebKit"),   // since 6.5.4
                .linkedFramework("MapKit"),   // since 6.5.4
                // 以下 6 个是官方《步骑行导航环境配置》与 podspec 列出、此前只靠自动链接兜着的
                // 系统能力——显式链上，与官方环境配置逐项对齐（1128）
                .linkedFramework("AVFoundation"),
                .linkedFramework("AVFAudio"),          // 导航语音播报
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("MobileCoreServices"),
                .linkedFramework("AssetsLibrary"),
            ]
        ),
    ]
)
