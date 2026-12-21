# SDK 二进制台账

| 文件 | 体积 | 是否进 git | 恢复方法 |
|---|---|---|---|
| `Packages/AMapKit/Frameworks/AMapSDKs.xcframework/ios-arm64/AMapSDKs.a` | ~225M | 否（>100MB 硬限） | `scripts/fetch-vendor.sh` 从参考工程复制 |
| `Packages/AMapKit/Frameworks/AMapSDKs.xcframework/ios-arm64-sim/AMapSDKs.a` | ~225M | 否（同上；vtool 重平台化副本，官方不提供） | 同上 |
| `Packages/AMapKit/Resources/**`（AMap.bundle / AMapSearch.bundle / AMapNavi.bundle 等） | ~51M | 是 | — |
| `Packages/Integrations/AdsGDT/Vendor/GDTAction.xcframework` | ~25M | 是 | — |
| `Packages/Integrations/AdsJuliang/Vendor/BDASignalRequestLib.xcframework` | ~1.4M | 是 | — |
| `Packages/Integrations/RiskShumeng/Vendor/du.xcframework` | ~8M | 是 | — |

## 事项

- `Packages/AMapKit/Downloads/` 不复制、不进 git（官方原件，溯源见 `Packages/AMapKit/SDK-BINARIES.md`）。
- AMapSDKs.a 两个切片均已 `ar d ... MAMapKit-arm64-master.o` 删除 MAMapKit 成员——`-ObjC` 链接口径的前提。**从参考工程重新拷贝、或按文档自建归档时必须确认该成员已删**，否则构建期报 2727 个重复符号。
- 高德 key 绑定 bundle id：换包名/证书后必须在控制台复核 Key（`docs/交付说明.md` 口径继承）。
- 模拟器无官方 arm64-sim 切片：ios-arm64-sim 切片是 vtool 重平台化副本（参考工程制作）；升级 SDK 需重跑该流程。
- 隐私清单现状（收尾 Task 44 审计）：AdsJuliang / RiskShumeng（target + du.framework 内置）自带清单；**AdsGDT 的 GDTAction.xcframework 未带任何隐私清单**（GDT 属 Apple 常用 SDK 名单，上线前向厂商索取带清单版本）；AMapKit 为静态库无清单、并入 App 主体申报。SPM `.copy` 的清单落在嵌套 bundle，Apple 聚合器可能不读——以 ASC 上传反馈为准。
- `du.framework` 存根壳：Release 归档时 Xcode 会为静态归档形态 framework 生成存根 dylib 嵌入 `Frameworks/`（UUID 每次变、无 dSYM）→ ASC 上传校验必拒。`project.yml` 的 postBuildScript 在 Release 拆壳；`scripts/release-check.sh` 复验（参考工程盘点 §1 口径）。
