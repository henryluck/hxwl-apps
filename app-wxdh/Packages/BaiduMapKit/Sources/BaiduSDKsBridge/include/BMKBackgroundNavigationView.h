//
//  BMKBackgroundNavigationCALayer.h
//  MapComponent
//
//  Created by zhaoxiangru on 2024/2/29.
//  Copyright © 2024 Baidu. All rights reserved.
//

#import <QuartzCore/QuartzCore.h>
#import <CoreLocation/CLLocation.h>
#import "BMKMapStatus.h"

@class BMKMapView;

NS_ASSUME_NONNULL_BEGIN

typedef NS_CLOSED_ENUM(NSInteger, BMKNaviTrafficLightStatusType) {
    BMKNaviTrafficLightStatusTypeInvalid     = 0,
    BMKNaviTrafficLightStatusTypeOff         = 11,
    BMKNaviTrafficLightStatusTypeRed         = 21,
    BMKNaviTrafficLightStatusTypeYellow      = 22,
    BMKNaviTrafficLightStatusTypeGreen       = 23,
    BMKNaviTrafficLightStatusTypeYellowFlash = 24, ///< 黄闪：黄灯持续闪烁，无倒计时
};

typedef NS_CLOSED_ENUM(NSInteger, BMKNaviTrafficLightRenderType) {
    BMKNaviTrafficLightRenderTypeUpdate     = 0, ///< 刷新气泡
    BMKNaviTrafficLightRenderTypeHidePop    = 1, ///< 隐藏气泡（保留icon）
    BMKNaviTrafficLightRenderTypeHideIcon   = 2, ///< 隐藏icon
};

@interface BMKNaviTrafficLightStatusInfo : NSObject
/// 灯态
@property (nonatomic, assign) BMKNaviTrafficLightStatusType lightStatus;
/// 灯态有效期，单位秒
@property (nonatomic, assign) NSInteger period;
/// 倒计时，单位秒；0 < countDown <= 999 时展示数字，否则展示文案
@property (nonatomic, assign) NSInteger countDown;
/// 是否展示
@property (nonatomic, assign) BOOL isShow;
/// 是否展示倒计时
@property (nonatomic, assign) BOOL isShowCountDown;
@end

typedef NS_CLOSED_ENUM(NSInteger, BMKNaviTrafficLightDirectionType) {
    BMKNaviTrafficLightDirectionTypeInvalid   = 0,
    BMKNaviTrafficLightDirectionTypeStraight  = 1, ///< 直行
    BMKNaviTrafficLightDirectionTypeLeftTurn  = 2, ///< 左转
    BMKNaviTrafficLightDirectionTypeRightTurn  = 3, ///< 右转
    BMKNaviTrafficLightDirectionTypeUTurn  = 4, ///< 掉头
    BMKNaviTrafficLightDirectionTypeOther  = 5, ///<  其他
};

typedef NS_CLOSED_ENUM(NSInteger, BMKNaviTrafficLightPopType) {
    BMKNaviTrafficLightPopTypeInvalid = 0, ///< 无效值
    BMKNaviTrafficLightPopTypeNormal  = 1, ///< 普通态：带方向箭头灯图标 + 倒计时/文案
    BMKNaviTrafficLightPopTypeBig     = 2, ///< 大灯态：无方向无倒计时，只显示灯色 + 文案
    BMKNaviTrafficLightPopTypeSmall   = 3, ///< 小灯态：仅倒计时数字，紧凑气泡
};

typedef NS_CLOSED_ENUM(NSInteger, BMKNaviTrafficLightType) {
    BMKNaviTrafficLightTypeInvalid   = 0, ///< 无效值
    BMKNaviTrafficLightTypeSingle    = 1, ///< 直行或左转单灯
    BMKNaviTrafficLightTypeTheFirst  = 2, ///< 左转双灯第一个灯（直行）
    BMKNaviTrafficLightTypeTheSecond = 3, ///< 左转双灯第二个灯（左转）
};

@interface BMKNaviTrafficLightData : NSObject
/// 渲染类型（决定是显示、隐藏气泡还是隐藏icon）
@property (nonatomic, assign) BMKNaviTrafficLightRenderType renderType;
/// 灯类型（单灯 / 左转双灯第一个 / 第二个），用于多方向聚合
@property (nonatomic, assign) BMKNaviTrafficLightType lightType;
/// 气泡类型
@property (nonatomic, assign) BMKNaviTrafficLightPopType popType;
/// 灯态数组（连续 N 次，最多 3 个）
@property (nonatomic, strong) NSArray<BMKNaviTrafficLightStatusInfo *> *statusInfos;
/// 方向类型，用于气泡内箭头图标
@property (nonatomic, assign) BMKNaviTrafficLightDirectionType direction;
/// 红绿灯位置经纬度（气泡锚点）
@property (nonatomic, assign) CLLocationCoordinate2D anchorCoordinate;
@end

/// 将 BMKWalkCycleTrafficLightData 转换为 BMKNaviTrafficLightData（nil 表示隐藏气泡）
FOUNDATION_EXPORT BMKNaviTrafficLightData * _Nullable BMKNaviTrafficLightDataFromSDKData(id _Nullable sdkData);

//已走过路线展示方式
typedef NS_ENUM (NSInteger, BMKRoutePassedDisplayMode) {
    BMKRoutePassedDisplayModeNone,           // 无效果
    BMKRoutePassedDisplayModeErased,         //擦除
    BMKRoutePassedDisplayModeGrayed  //置灰
};

//已走过途径点展示方式
typedef NS_ENUM (NSInteger, BMKViaPointPassedDisplayMode) {
    BMKViaPointPassedDisplayModeNone,           // 无效果
    BMKViaPointPassedDisplayModeErased,         //擦除
    BMKViaPointPassedDisplayModeGrayed  //置灰
};

/// 导航（小车）当前位置信息
@interface BMKNaviLocationInfo : NSObject
/// 当前位置经纬度
@property (nonatomic, assign) CLLocationCoordinate2D location;
/// 当前绑路后位置经纬度
@property (nonatomic, assign) CLLocationCoordinate2D locationBindRoute;
/// 当前位置方向
@property (nonatomic, assign) CGFloat direction;
/// 当前位置路线方向
@property (nonatomic, assign) CGFloat directionRoute;
/// 当前位置的路线形状点索引，对应BMKNaviRouteInfo的routeInfo数组
@property (nonatomic, assign) NSInteger shapeIndex;
/// 当前是否偏航（远离路线）
@property (nonatomic, assign) BOOL isFaraway;
@end

/// 路线信息
@interface BMKNaviRouteInfo : NSObject
/// 路线信息
@property (nonatomic, strong, nullable) NSArray<NSValue *> *routeInfo;
/// 路线匹配的路况信息
@property (nonatomic, strong, nullable) NSArray<NSNumber *> *trafficInfo;
@end

/// 路线分段信息
@interface BMKNaviRouteSegmentInfo : NSObject
/// 分段路线路名
@property (nonatomic, copy) NSString *routeName;
/// 分段路线经纬度集合
@property (nonatomic, copy) NSArray<NSValue *> *coordinates;
@end

/// 途径点信息
@interface BMKNaviViaPointInfo : NSObject
/// 途径点位置信息
@property (nonatomic, assign) CLLocationCoordinate2D location;
/// 途径点是否已走过
@property (nonatomic, assign) BOOL isPassed;
@end

/// 路线上单个红绿灯位置信息（经纬度 + 所属 link 索引）
@interface BMKNaviRouteTrafficLightInfo : NSObject
/// 红绿灯位置经纬度
@property (nonatomic, assign) CLLocationCoordinate2D coordinate;
/// 红绿灯所属 shapeIndex 索引，默认-1无效值
@property (nonatomic, assign) NSInteger shapeIndex;
@end

@protocol BMKBackgroundNavigationViewDataSource <NSObject>
// 用于获取导航中用户位置实时信息
- (BMKNaviLocationInfo *)realTimeInfo;

@end
@interface BMKBackgroundNavigationView : UIView
/// BMKBackgroundNavigationView的dataSource
@property (nonatomic, weak) id<BMKBackgroundNavigationViewDataSource> dataSource;
/// 关联源地图，用于同步数据
@property (nonatomic, weak) BMKMapView *mapview;

/// 是否支持绘制引导线（当前位置偏离路线时），默认NO
@property (nonatomic, assign) BOOL needDrawGuideLine;
/// 引导线颜色，默认蓝色虚线
@property (nonatomic, strong) UIColor *guideLineColor;
/// 引导线线宽，默认2point，范围1～30point
@property (nonatomic, assign) CGFloat guideLineWidth;

/// 是否支持绘制当前位置到终点的牵引红线（当前位置偏离路线时），默认NO
@property (nonatomic, assign) BOOL needDrawRedLine;
/// 牵引线颜色，默认红色实线
@property (nonatomic, strong) UIColor *redLineColor;
/// 牵引线线宽，默认2point，范围1～30point
@property (nonatomic, assign) CGFloat redLineWidth;

/// 设置是否绘制起点图标
@property (nonatomic, assign) BOOL needDrawStartPoint;
/// 设置起点经纬度位置
@property (nonatomic, assign) CLLocationCoordinate2D startPoint;
/// 设置起点图标
@property (nonatomic, strong, nullable) UIImage *startPointIcon;
/// 设置起点图标尺寸，默认图片尺寸
@property (nonatomic, assign) CGSize startPointIconSize;
/// 设置起点图标偏移量，默认图片底部中心在经纬度位置（0.0，-0.5），X轴负数向左，Y轴负数向上片，范围值-0.5～0.5
@property (nonatomic, assign) CGPoint startPointIconOffset;

/// 设置是否绘制途径点图标
@property (nonatomic, assign) BOOL needDrawViaPoint;
/// 设置已走过途径点绘制模式
@property (nonatomic, assign) BMKViaPointPassedDisplayMode viaPointPassedDisplayMode;
/// 设置途径点经纬度位置列表
@property (nonatomic, copy, nullable) NSArray<BMKNaviViaPointInfo *> *viaPoints;
/// 设置途径点图标
@property (nonatomic, strong, nullable) UIImage *viaPointIcon;
/// 设置已走过途径点图标
@property (nonatomic, strong, nullable) UIImage *viaPassedPointIcon;
/// 设置途径点图标尺寸，默认图片尺寸
@property (nonatomic, assign) CGSize viaPointIconSize;
/// 设置途径点图标偏移量，默认图片底部中心在经纬度位置（0.0，-0.5），X轴负数向左，Y轴负数向上片，范围值-0.5～0.5
@property (nonatomic, assign) CGPoint viaPointIconOffset;

/// 设置是否绘制终点图标
@property (nonatomic, assign) BOOL needDrawEndPoint;
/// 设置终点经纬度位置
@property (nonatomic, assign) CLLocationCoordinate2D endPoint;
/// 设置终点图标
@property (nonatomic, strong, nullable) UIImage *endPointIcon;
/// 设置终点图标尺寸，默认图片尺寸
@property (nonatomic, assign) CGSize endPointIconSize;
/// 设置终点图标偏移量，默认图片底部中心在经纬度位置（0.0，-0.5），X轴负数向左，Y轴负数向上片，范围值-0.5～0.5
@property (nonatomic, assign) CGPoint endPointIconOffset;

/// 设置导航（小车）图标
@property (nonatomic, strong, nullable) UIImage *navigationIcon;
/// 设置导航（小车）图标尺寸，默认图片尺寸
@property (nonatomic, assign) CGSize navigationIconSize;
/// 是否展示用户实时方向,设置后会从dataSource获取实时数据
@property (nonatomic, assign) BOOL needFllowPhoneHeading;

/// 是否支持绘制罗盘，默认NO
@property (nonatomic, assign) BOOL needDrawCompass;
/// 设置罗盘图标
@property (nonatomic, strong, nullable) UIImage *compassIcon;
/// 设置罗盘图标尺寸，默认图片尺寸
@property (nonatomic, assign) CGSize compassIconSize;

/// 设置路线颜色，默认：#50D27D
@property (nonatomic, strong) UIColor *routeColor;
/// 设置路线线宽，默认：10point，范围1～30point
@property (nonatomic, assign) CGFloat lineWidth;
/// 走过路线绘制模式。默认BMKRoutePassedDisplayModeNone，无任何效果
@property (nonatomic, assign) BMKRoutePassedDisplayMode routePassedDisplayMode;
/// 设置经过的路线颜色
@property (nonatomic, strong) UIColor *routePassedColor;
/// 设置路线路况颜色数组,count必须为5，默认按顺序为未知:#0000FF 畅通：#50D27D 缓行：#FFD046 拥挤：#E72110 严重拥堵：#B4170A 
@property (nonatomic, strong) NSArray<UIColor *> *trafficColor;

typedef NS_ENUM(NSInteger, BMKNaviTrafficLightBubbleDirection) {
    BMKNaviTrafficLightBubbleDirectionTopLeft     = 0, ///< 气泡在锚点左上
    BMKNaviTrafficLightBubbleDirectionTopRight    = 1, ///< 气泡在锚点右上
    BMKNaviTrafficLightBubbleDirectionBottomLeft  = 2, ///< 气泡在锚点左下
    BMKNaviTrafficLightBubbleDirectionBottomRight = 3, ///< 气泡在锚点右下
};

/// 红绿灯气泡展示场景：决定 updateTrafficLightDatas: 传入的多灯按何种样式绘制
typedef NS_ENUM(NSInteger, BMKNaviTrafficLightDisplayScene) {
    /// 巡航态（默认）：全部灯按"上图下字"紧凑气泡绘制，同锚点多灯并排聚合
    BMKNaviTrafficLightDisplaySceneCruise     = 0,
    /// 导航态：每个路口按灯态样式绘制——正常灯"左灯右字"横向气泡、小灯"圆灯上加字"，
    /// 支持多个路口同屏（如最近路口正常灯 + 较远路口小灯），同锚点多灯仍聚合为紧凑气泡
    BMKNaviTrafficLightDisplaySceneNavigation = 1,
    /// 步骑行导航态：锚点红绿灯图标用 light_icon（与驾车导航态同图、锚点居中）。
    /// 实际接入走单灯入口 updateTrafficLightData:（见 BMKWalkGuideHandler），其恒为灯态样式，
    /// 单灯按 popType 绘制——Normal"左图右字" .9 图气泡、Small 圆灯、Big 大灯，同锚点多灯并排。
    /// 与驾车导航同为灯态样式，但步骑行用 .9 图背景，驾车用纯色气泡 + 连线。
    BMKNaviTrafficLightDisplaySceneWalkRideNavigation = 2,
};

/// 是否绘制红绿灯倒计时气泡，默认NO
@property (nonatomic, assign) BOOL needDrawTrafficLight;
/// 是否绘制路线上的红绿灯图标（位置与气泡锚点一致），默认NO
@property (nonatomic, assign) BOOL needDrawTrafficLightIcon;
/// 路线上全部红绿灯位置（由 updateRouteTrafficLightInfos: 批量设置）
@property (nonatomic, copy, nullable) NSArray<BMKNaviRouteTrafficLightInfo *> *routeTrafficLightInfos;
/// 气泡首选方向，碰撞视图边界时自动 fallback，默认 TopRight
@property (nonatomic, assign) BMKNaviTrafficLightBubbleDirection trafficLightPreferredDirection;
/// 红绿灯气泡展示场景，默认 BMKNaviTrafficLightDisplaySceneCruise（巡航：上图下字紧凑气泡）。
/// 导航态设为 BMKNaviTrafficLightDisplaySceneNavigation，使 updateTrafficLightDatas: 的多灯按
/// 灯态样式绘制（正常灯左灯右字 + 小灯圆灯上加字）。仅影响 updateTrafficLightDatas: 入口；
/// updateTrafficLightData: 单灯入口始终按灯态样式绘制，不受此属性影响。
/// 步骑行导航设为 BMKNaviTrafficLightDisplaySceneWalkRideNavigation：锚点红绿灯图标使用
/// light_icon（而非巡航态的 light_icon_cruise）。步骑行实际接入走 updateTrafficLightData:
/// 单灯入口，恒为灯态样式（单灯左图右字/圆灯）；若改用 updateTrafficLightDatas:，因该场景
/// 非 Navigation 会退回"上图下字"紧凑气泡。
@property (nonatomic, assign) BMKNaviTrafficLightDisplayScene trafficLightScene;

/// 是否绘制路名，默认NO
@property (nonatomic, assign) BOOL needDrawRouteName;
/// 路名绘制重复间距，默认 150
@property (nonatomic, assign) CGFloat routeNameRepeatSpacing;
/// 路名字体，默认[UIFont systemFontOfSize:10]
@property (nonatomic, strong) UIFont *routeNameFont;
/// 路名颜色，默认 blackColor
@property (nonatomic, strong) UIColor *routeNameTextColor;
/// 路名描边颜色，默认 whiteColor
@property (nonatomic, strong) UIColor *routeNameStrokeColor;
/// 路名描边宽度，默认 1.0
@property (nonatomic, assign) CGFloat routeNameStrokeWidth;

/// 批量更新路线上所有红绿灯位置，用于路线绘制时一次性绘制全部红绿灯标签
- (void)updateRouteTrafficLightInfos:(nullable NSArray<BMKNaviRouteTrafficLightInfo *> *)infos;

/// 更新单个红绿灯倒计时数据并触发重绘（单路口入口：单灯或左转双灯聚合展示）。
/// 便捷入口，等价于向统一的多灯列表中按 lightType 增量更新本灯：
///  - 单灯（Single）与左转双灯（TheFirst/TheSecond）互斥，自动覆盖；
///  - 传 nil 清空全部红绿灯。
/// 本入口始终按灯态样式绘制（单灯→左灯右字/圆灯上加字，同锚点双灯→紧凑并排），不受 trafficLightScene 影响。
- (void)updateTrafficLightData:(nullable BMKNaviTrafficLightData *)trafficLightData;

/// 批量更新多个红绿灯倒计时数据并触发重绘（统一入口）。
/// 支持沿路线多个路口同时展示，每个红绿灯按自身 anchorCoordinate 定位、各自独立倒计时；
/// 同一锚点上的多个灯（如左转双灯）自动聚合为紧凑并排气泡。
/// 传 nil 或空数组清空由本方法设置的全部红绿灯。
/// 绘制样式由 trafficLightScene 决定：
///  - Cruise（默认）：全部"上图下字"紧凑气泡；
///  - Navigation：每个路口按灯态样式绘制（正常灯左灯右字、小灯圆灯上加字），同锚点多灯仍紧凑并排。
/// 注意：本方法与 updateTrafficLightData: 共享同一份数据与绘制管线，二者会相互覆盖，通常二选一使用。
- (void)updateTrafficLightDatas:(nullable NSArray<BMKNaviTrafficLightData *> *)trafficLightDatas;

/// 更新路线信息
- (void)updateRouteInfo:(BMKNaviRouteInfo *)routeInfo;
/// 更新分段路线信息,用于绘制路名等附加信息，必须与updateRouteInfo:方法中传入的路线数据一致
- (void)updateRouteSegmentsInfo:(NSArray<BMKNaviRouteSegmentInfo *> *)routeSegmentsInfo;
/// 更新导航小车绑路后实时位置，方向及绑路后路线形状点索引
- (void)updateNaviLocationInfo:(BMKNaviLocationInfo *)locationInfo;

/// 渲染方法,缩放时起终点、途径点导航图标和罗盘保持原尺寸，路线，引导线保持原宽度
- (void)renderWithMapStatus:(BMKMapStatus *)mapstatus enable3D:(BOOL)enable3D fitScale:(CGFloat)fitScale mapScreenExtOffset:(CGPoint)mapScreenExtOffset;
@end

NS_ASSUME_NONNULL_END
