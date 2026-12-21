// 高德 SDK 统一入口：wrapper 以 @_exported 转发四个官方模块，
// 业务包（NavFieldKit）只 import AMapKit 即可用 MAMapView/AMapSearchAPI/AMapNavi* 全量符号。
@_exported import AMapFoundationKit
@_exported import AMapSearchKit
@_exported import AMapNaviKit
@_exported import MAMapKit
