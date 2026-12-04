// 百度 SDK 模块桥（1118）：library 型 binaryTarget 不带 modulemap（避免与 AMapSDKs
// 在 Xcode 共享 include/ 撞 module.modulemap），模块由本 ObjC target 自带——
// SDK 头直接作为本 target 公共头（SPM staging 整树，树内相对引用不破）。
#import "BaiduSDKsUmbrella.h"
