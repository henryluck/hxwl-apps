# my-rules.md — 做项目规则（踩坑沉淀）

> 继承自参考工程 qnzndh-app 的踩坑规则，只保留对「在这儿吗」仍适用的条目，每条附出处。
> 新坑踩过后往对应分组补一条，保持一条一事。

## 一、中台归因（天枢 8.4）

1. **广点通 CAID 双通道上报，缺一不可**：header 的 `zgxMap`（adhead，与 phoneId 同层级）**和** 归因 body 的 `zgxMap` 都要带——平台归因服务从 body.extraRequest 读。归因 body 缺失时 ios-server 会从 header 兜底拷贝，但客户端应自带。
2. **归因上报前等 CAID 就绪（最多 2s/0.2s 轮询）**：GDT CAID 冷启动异步拉取，不等则首笔归因不带 CAID（参考工程实测携带率 0%→76%）。就绪零等待、超时放行不挂链、未装配 GDT 跳过。

## 二、链接与二进制

3. **xcframework 撞 modulemap 红线**：第二个 library 型 binaryTarget 带 headers 会与 AMapSDKs 撞 `Multiple commands produce`；定案 = library 免 headers + ObjC 桥 target（GDT/巨量重封装同构，见 Integrations 包 Package.swift 头注释）。
4. **`-ObjC` 与 AMapSDKs.a**：`-ObjC` 全局强载会引爆 AMapSDKs.a 里 MAMapKit×NaviKit 重复符号——归档已预删 MAMapKit 成员（见 Packages/AMapKit/SDK-BINARIES.md）；升级 SDK 重打包时必须同样删除。
5. **新增 SDK 归档前核对 Info.plist 用途键**（ASC ITMS-90683）：SDK 二进制引用麦克风等 API 时，App 不用也要带对应用途说明键；90683 只警告，重传要升构建号。

## 三、SwiftUI 与测试

6. **TabView 最多 5 页**，超出走槽位页；别用 opacity(0) 藏覆盖层（无障碍树摘不掉、onAppear 不触发）。
7. **退出回调 ≠ 页面已撤**（SDK 时序）；自动轮次抓不到的真机 bug，接 `devicectl --console` 手动复现。
8. **要单测的逻辑放 GuardianCore**（纯逻辑 `swift test`，时间/随机/设备信息全部注入）；UIKit/StoreKit/高德相关的逻辑写成薄适配层，宿主测试放 `Tests/`（[sim]），高德相关不写宿主测试（契约 §7）。
9. **xcodegen 口径**：所有工程配置只写 `project.yml`，`Zaizhe.xcodeproj` 每次 `scripts/gen.sh` 重新生成；scheme 键名必须是 `storeKitConfiguration`（xcodegen 2.46 不认 `storeKitConfigurationFile`，写错静默忽略）。
10. **版本两处同步**：`project.yml` 版本键（MARKETING_VERSION/CURRENT_PROJECT_VERSION）+ `spec.json` 的 `identity.version`/`identity.build`；CURRENT_PROJECT_VERSION 必须字符串，ASC 要求 Int 的只有 spec.json 的 build。
