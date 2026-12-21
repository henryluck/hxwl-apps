// swift-tools-version: 5.9
import PackageDescription

// 高德 iOS SDK 本地封装包（T17）。官方 SDK 以静态 framework 分发（V11.2.100 系），重打为
// 单个 library 型 xcframework 供 SPM binaryTarget 使用：
//   1. 四个 framework 的静态库（lipo -thin arm64 抽设备架构——fat 混 x86_64 会让
//      -create-xcframework 报 "binaries with multiple platforms are not supported"）
//      用 libtool 合并为一份 AMapSDKs.a（成员名带各自框架前缀，无冲突）；
//   2. ios-arm64-sim 切片：官方包不含 arm64 模拟器二进制，ld 对 iphoneos 目标文件硬拒——
//      以 vtool 将各对象 LC_VERSION_MIN_IPHONEOS 改写为 LC_BUILD_VERSION/IOSSIMULATOR
//      （重平台化副本；无引用符号的 Pods dummy.o 改写失败被剔除——仅含 CocoaPods 占位类）；
//   3. 四套 Headers 合入一个根目录（<Module>/<Header>.h 子目录布局），单份 module.modulemap
//      声明四个模块——分立 binary target 会因各自 module.modulemap 同名拷贝进
//      <products>/include 报 "Multiple commands produce"（实测），故合一。
// 资源（AMap.bundle/AMapNavi.bundle/AMapNavi*.nib/AMapSearch.bundle）见下——不随包分发，
// 由宿主 App 直接拷贝进包根：静态链接后 [NSBundle bundleForClass:] 解析到主包，
// SDK 以 "AMap.bundle/images/..." 相对主包路径取资源（二进制 strings 证据）。
let package = Package(
    name: "AMapKit",
    platforms: [.iOS(.v16)],
    products: [
        .library(name: "AMapKit", targets: ["AMapKit"]),
    ],
    targets: [
        .binaryTarget(name: "AMapSDKs", path: "Frameworks/AMapSDKs.xcframework"),
        .target(
            name: "AMapKit",
            dependencies: ["AMapSDKs"],
            path: "Sources/AMapKit",
            // SDK 资源不挂 target resources——SPM 会包进 AMapKit_AMapKit.bundle 嵌套包，
            // 而 SDK 以主包相对路径取 "AMap.bundle/..."。改由 project.yml 把
            // Packages/AMapKit/Resources 加进 App 的 Copy Bundle Resources（落主包根）。
            linkerSettings: [
                .linkedLibrary("z"),   // SDK 归档引用 _inflate
                .linkedLibrary("c++"), // Navi 引用 __Znwm/___cxa_*（C++ 运行时）
                .linkedFramework("SystemConfiguration"), // SCNetworkReachability*/CN*（CaptiveNetwork）
                .linkedFramework("CoreTelephony"),       // CTCallCenter/CTTelephonyNetworkInfo
                .linkedFramework("CallKit"),             // CXCallObserver（Navi 来电暂停）
            ]
        ),
    ]
)
