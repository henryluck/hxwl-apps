# SDK 二进制文件说明（未入库）

以下三个文件超过 GitHub 单文件 100MB 硬限制，已从 git 历史剥离，**本机仍在原路径保留**（构建不受影响）：

- `Frameworks/AMapSDKs.xcframework/ios-arm64/AMapSDKs.a`（345M，真机切片）
- `Frameworks/AMapSDKs.xcframework/ios-arm64-sim/AMapSDKs.a`（345M，vtool 重平台化模拟器切片）
- `Downloads/AMapNavi.zip`（119M，官方原件）

## 新机器恢复方法

1. 从原开发机拷贝上述文件到相同路径（推荐，模拟器切片是 vtool 重制副本、官方不提供）；或
2. 按 `Package.swift` 头注释的重打包流程自建：官方下载页取 4 个 zip（Foundation 1.9.1 / 3DMap 11.2.100 / Search 9.8.1 / Navi 11.2.100）→ `lipo -thin arm64` → `vtool -set-build-version iossim 9.0 18.2 -replace`（模拟器切片）→ `libtool` 合并为单一 AMapSDKs.a + 单一 module.modulemap → 头文件重排。

其余官方 zip（<100M）仍随库提供于 `Downloads/` 以便溯源。

## 2026-11-26 追记：剥离 MAMapKit 成员（-ObjC 兼容）

百度 AR 步行导航接入后全工程链入 `-ObjC`（Baidu podspec 强制要求）。`-ObjC` 会强制加载归档内所有
含 ObjC 的成员——AMapSDKs.a 里 `MAMapKit-arm64-master.o` 与 `AMapNaviKit-master.o` 对 2727 个符号
重复定义（NaviKit 静态内嵌整套 Map SDK），平时惰性拉取下 MAMapKit 成员从不被装载、相安无事，
`-ObjC` 下立即爆炸。经 nm 超集核对（MAMapKit 独有仅 68 个符号：libc++ 内部符号/未被引用的 vtable/
版本串，历史上从未被解析需求过），从**两个切片**删除 `MAMapKit-arm64-master.o`：

```bash
ar d Frameworks/AMapSDKs.xcframework/ios-arm64/AMapSDKs.a MAMapKit-arm64-master.o
ar d Frameworks/AMapSDKs.xcframework/ios-arm64-sim/AMapSDKs.a MAMapKit-arm64-master.o
```

两切片降到 ~225MB。**按上文"新机器恢复方法"自建的归档必须同样删除该成员**，否则开 `-ObjC` 链接
会在 MAMapKit×NaviKit 间报 2727 个重复符号。

### 被删成员携带的 24 个公开类（2026-11-26 补记，评审 M）

MAMapKit 成员独有 68 符号中 48 个是 24 个类的 ObjC 类/元类符号（其余 20 个为 libc++
内部符号与版本串）。这些类的头文件仍在 Headers/ 里（编得过、链不上），用到即在链接期
报 undefined——为静默失败。**用前先确认**：`MA3DTileBuilding{Color,MaterialOption,Option}`,
`MA3DTilesOverlay{,Renderer,RendererBridge}`, `MAGltfOverlay{,Renderer,RendererBridge}`,
`MAMapPoint2F/3F`, `MAMapRouteOverlay{ColorIndex,Data,RoadName,TrafficState}`,
`MAMVTTileOverlay{Options,Renderer,RendererBridge}`, `MAPolyline{Cap}TextureInfo`,
`MARouteOverlay{,HighLightParam,Param}`, `MAOfflinePack*` 之外的向量瓦片/3D 瓦片覆盖层族。
实现仍在 NaviKit 成员里（惰性/`-ObjC` 都能解析到），需要这些类时**改从 NaviKit 副本取**
（删 MAMapKit 成员不影响 NaviKit 内嵌副本的可用性）。
