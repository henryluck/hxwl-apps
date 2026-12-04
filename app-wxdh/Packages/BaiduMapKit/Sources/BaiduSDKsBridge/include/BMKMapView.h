/*
 *  BMKMapView.h
 *	BMapKit
 *
 *  Copyright 2011 Baidu Inc. All rights reserved.
 *
 */

#import "BMKAnnotation.h"
#import "BMKAnnotationView.h"
#import "BMKOverlayView.h"
#import "BMKMapStatus.h"
#import "BMKLocationViewDisplayParam.h"
#import "BMKHeatMap.h"
#import "BMKHexagonHeatMap.h"
#import "BMKBaseIndoorMapInfo.h"
#import "BMKCustomMapStyleOption.h"
#import "BMKMapGestureDelegate.h"
#import "BMKParticleEffectOption.h"
#import "BMKMapTouch.h"

NS_ASSUME_NONNULL_BEGIN
@class BMMapControl;
@class CompassOverlay;
@class BMKUserLocation;
@protocol BMKMapViewDelegate;

typedef enum {
    BMKTrafficUGCTypeNoUGC = 0,    /// 非路况事件
    BMKTrafficUGCTypeConstruction, /// 道路施工
    BMKTrafficUGCTypeJam,          /// 道路拥堵
    BMKTrafficUGCTypeBlocking,     /// 道路封闭
    BMKTrafficUGCTypeEmergency     /// 道路应急事故
} BMKTrafficUGCType;
/// 点击地图标注返回数据结构
@interface BMKMapPoi : NSObject

/// 点标注的名称
@property (nonatomic, copy, nullable) NSString *text;

/// 点标注的经纬度坐标
@property (nonatomic, assign) CLLocationCoordinate2D pt;

/// 点标注的uid，可能为空
@property (nonatomic, copy, nullable) NSString *uid;

/// Poi点路况信息
@property (nonatomic, assign) BMKTrafficUGCType trafficUGCType;
@end

typedef enum {
    BMKUserTrackingModeNone = 0,             /// 普通定位模式
    BMKUserTrackingModeHeading,              /// 定位方向模式
    BMKUserTrackingModeFollow,               /// 定位跟随模式
    BMKUserTrackingModeFollowWithHeading,    /// 定位罗盘模式
} BMKUserTrackingMode;

/// 枚举：logo位置
typedef enum {
    BMKLogoPositionLeftBottom = 0,          /// 地图左下方
    BMKLogoPositionLeftTop,                 /// 地图左上方
    BMKLogoPositionCenterBottom,            /// 地图中下方
    BMKLogoPositionCenterTop,               /// 地图中上方
    BMKLogoPositionRightBottom,             /// 地图右下方
    BMKLogoPositionRightTop,                /// 地图右上方
} BMKLogoPosition;

/// 枚举：室内图切换楼层结果
typedef enum {
    BMKSwitchIndoorFloorSuccess = 0,     /// 切换楼层成功
    BMKSwitchIndoorFloorFailed,          /// 切换楼层失败
    BMKSwitchIndoorFloorNotFocused,      /// 地图还未聚焦到传入的室内图
    BMKSwitchIndoorFloorNotExist,        /// 当前室内图不存在该楼层
} BMKSwitchIndoorFloorError;

/// 枚举：地图区域改变原因
typedef enum {
    BMKRegionChangeReasonGesture = 0,     /// 手势触发导致地图区域变化，如双击、拖拽、滑动地图
    BMKRegionChangeReasonEvent,           /// 地图上控件事件，如点击指南针返回2D地图。
    BMKRegionChangeReasonAPIs,            /// 开发者调用接口、设置地图参数等导致地图区域变化
} BMKRegionChangeReason;

typedef enum {
    kBMKMapLanguageTypeChinese = 0,         /// 中文地图
    kBMKMapLanguageTypeEnglish,             /// 英文地图
    kBMKMapLanguageTypeTraditionalChinese,  /// 繁体中文地图
    kBMKMapLanguageTypeFrench,              /// 法语地图
    kBMKMapLanguageTypeGerman,            /// 德语地图
    kBMKMapLanguageTypeIndonesian,        /// 印尼语地图
    kBMKMapLanguageTypeItalian,          /// 意大利语地图
    kBMKMapLanguageTypeJapanese,            /// 日语地图
    kBMKMapLanguageTypeKorean,            /// 韩语地图
    kBMKMapLanguageTypeMalayalam,           /// 马来语地图
    kBMKMapLanguageTypePortuguese,        /// 葡萄牙语地图
    kBMKMapLanguageTypeRussian,          /// 俄语地图
    kBMKMapLanguageTypeSpanish,           /// 西班牙语地图
    kBMKMapLanguageTypeThai,              /// 泰语地图
    kBMKMapLanguageTypeTurkish,          /// 土耳其语地图
    kBMKMapLanguageTypeVietnamese,        /// 越南语地图
} BMKMapLanguageType;

/// 枚举：比例尺单位类型 since 6.6.3
typedef enum {
    kBMKMapUnitTypeMetric = 0,      /// 公制单位（米/公里）
    kBMKMapUnitTypeImperial,        /// 英制单位（英尺/英里）
} BMKMapUnitType;

/// 枚举：粒子效果
typedef enum : NSInteger {
    BMKMapParticleEffectUnknow = -1, // 未知，关闭粒子效果时传入该值将关闭所有粒子效果
    BMKMapParticleEffectSnow = 0,        // 雪
    BMKMapParticleEffectRainStorm = 4,   // 雨
    BMKMapParticleEffectSmog = 5,        // 雾霾
    BMKMapParticleEffectSandStorm = 7,   // 沙尘暴
    BMKMapParticleEffectFireworks = 8,   // 烟花
    BMKMapParticleEffectFlower = 14      // 花瓣
} BMKMapParticleEffect;


/// 用于控制poi标签显示的类别枚举
typedef enum {
    kBMKPoiTagTypeAll,        ///< 显示poi标签 / 屏蔽所有poi标签
    kBMKPoiTagTypeEpidemic,   ///< 疫情标签
    kBMKPoiTagTypeTravel,     ///< 旅游出行标签
    kBMKPoiTagTypeShop        ///< 店铺标签
}BMKPoiTagType;

typedef enum {
    kBMKLayerSDKOverlay,    /// SDK覆盖物图层
    kBMKLayerSDKHeatMap,    /// SDK热力图图层
    kBMKLayerSDKHexagonHeatMap,    /// SDK蜂窝热力图图层
    kBMKLayerNewSDKDefaultOverlay   /// 新版SDK覆盖物默认图层
} BMKLayerType;


/// 地图View类，使用此View可以显示地图窗口，并且对地图进行相关的操作
@interface BMKMapView : UIView

/// 地图View的Delegate
@property (nonatomic, weak, nullable) id<BMKMapViewDelegate> delegate;

/// 地图View的手势Delegate
@property (nonatomic, weak, nullable) id<BMKMapGestureDelegate> gestureDelegate;

/// 当前地图类型，可设定为标准地图、卫星地图
@property (nonatomic, assign) BMKMapType mapType;

/// 当前地图主题，配合mapType使用
/// 默认标准地图普通BMKMapThemeModeBasic，设置为BMKMapThemeModeBasicDark是标准地图暗黑模式；
/// 卫星图BMKMapThemeModeSatellite，设置为BMKMapThemeModeSatelliteDark是卫星图暗黑模式；
@property (nonatomic, assign) BMKMapThemeMode mapThemeMode;

/// 地图底图语言类型 （暂不支持多地图，请在不同场景创建新地图或展示旧地图重新设置中英文地图类型）since 6.4.0
/// kBMKMapLanguageChinese: 中文地图；
/// kBMKMapLanguageEnglish: 英文地图
/// 默认kBMKMapLanguageChinese中文地图；
/// 注意：since V6.6.2,因英文地图不支持个性化地图，英文地图切换后中文地图需要重新设置个性化地图文件
/// 【用户杀死APP重进场景】请在创建地图时重新指定中英文地图类型，避免中英文混乱。
@property (nonatomic, assign) BMKMapLanguageType languageType;
/// 地图底图语言是否展示单语言，默认YES：展示单语言，为NO时展示双语言：本地语言+指定的语言类型
@property (nonatomic, assign) BOOL showSingleLanguage;

/// 空白地图的背景色 since 6.5.4
/// 默认白色
@property (nonatomic, strong) UIColor *backgroundColor;

/// 自定义底图加载时的背景网格图片，仅支持png格式 since 6.5.9
/// 默认为背景网格图片
/// 注：图片不得大于500KB，像素过大时，务必压缩图片后再设置，避免渲染损耗过多性能导致地图卡顿。
@property (nonatomic, strong) UIImage *backgroundImage;

/// 当前地图的经纬度范围，设定的该范围可能会被调整为适合地图窗口显示的范围
@property (nonatomic, assign) BMKCoordinateRegion region;

/// 限制地图的显示范围（地图状态改变时，该范围不会在地图显示范围外。设置成功后，会调整地图显示该范围）
@property (nonatomic, assign) BMKCoordinateRegion limitMapRegion;

/// 指南针的位置，设定坐标以BMKMapView左上角为原点，向右向下增长
@property (nonatomic, assign) CGPoint compassPosition;

/// 指南针的宽高
@property (nonatomic, readonly) CGSize compassSize;

/// 当前地图的中心点，改变该值时，地图的比例尺级别不会发生变化
@property (nonatomic, assign) CLLocationCoordinate2D centerCoordinate;

/// 设置地图字体大小 since 6.3.0
/// 共4个级别(0: 小, 1: 标准, 2: 大, 3: 特大)
/// 默认1
@property (nonatomic, assign) NSInteger fontSizeLevel;

/// 地图比例尺级别，在手机上当前可使用的级别为4-21级
@property (nonatomic, assign) float zoomLevel;

/// 地图的自定义最小比例尺级别
@property (nonatomic, assign) float minZoomLevel;

/// 地图的自定义最大比例尺级别
@property (nonatomic, assign) float maxZoomLevel;

/// 地图旋转角度，在手机上当前可使用的范围为－180～180度
@property (nonatomic, assign) int rotation;

/// 地图俯视角度，在手机上当前可使用的范围为－45～0度
@property (nonatomic, assign) int overlooking;

/// 地图俯视角度最小值（即角度最大值），在手机上当前可设置的范围为-79～0度
@property (nonatomic, assign) int minOverlooking;

/// 设定地图是否现显示3D楼块效果
@property(nonatomic, getter = isBuildingsEnabled) BOOL buildingsEnabled;

/// 设定地图是否现显示3D模型效果
@property(nonatomic, getter = isModel3DEnabled) BOOL model3DEnabled;

/// 设定地图是否显示底图poi标注(不包含室内图标注)，默认YES
@property(nonatomic, assign) BOOL showMapPoi;

/// 设定地图是否打开路况图层
@property(nonatomic, getter = isTrafficEnabled) BOOL trafficEnabled;
/// 设定地图自定义路况颜色是否生效,默认颜色严重拥堵：#B4170A 拥堵：#E72110 缓行：#FFD046 畅通：#50D27D，since 6.6.3，配合setCustomTrafficColor接口自定义路况颜色
@property(nonatomic, getter = isCustomTrafficColorEnabled) BOOL customTrafficColorEnabled;

/// 设定地图是否打开百度城市热力图图层（百度自有数据）,注：地图层级大于11时，可显示热力图
@property(nonatomic, getter = isBaiduHeatMapEnabled) BOOL baiduHeatMapEnabled;

/// 设定地图View能否支持所有手势操作
@property(nonatomic) BOOL gesturesEnabled;

/// 设定地图View能否支持单指双击后滑动缩放地图手势，默认NO
@property(nonatomic) BOOL doubleTapHoldPanEnabled;

/// 设定地图View能否支持用户多点缩放(双指)
@property(nonatomic, getter = isZoomEnabled) BOOL zoomEnabled;

/// 设定地图View能否支持用户缩放(双击或双指单击)
@property(nonatomic, getter = isZoomEnabledWithTap) BOOL zoomEnabledWithTap;

/// 设定地图View能否支持用户移动地图
@property(nonatomic, getter = isScrollEnabled) BOOL scrollEnabled;

/// 设定地图View能否支持俯仰角
@property(nonatomic, getter = isOverlookEnabled) BOOL overlookEnabled;

/// 设定地图View能否支持旋转
@property(nonatomic, getter = isRotateEnabled) BOOL rotateEnabled;

/// 设定地图是否回调force touch事件，默认为NO，仅适用于支持3D Touch的情况，开启后会回调 - mapview:onForceTouch:force:maximumPossibleForce:
@property(nonatomic, assign) BOOL forceTouchEnabled;

/// 设定地图手势缩放是否需要动画，默认YES，设置为NO时手势缩放时将无动画 since 6.5.2
@property(nonatomic, assign) BOOL gestureZoomAnimationEnabled;

/// 设定是否显式比例尺
@property (nonatomic, assign) BOOL showMapScaleBar;

/// 比例尺的位置，设定坐标以BMKMapView左上角为原点，向右向下增长
@property (nonatomic, assign) CGPoint mapScaleBarPosition;

/// 比例尺的宽高
@property (nonatomic, readonly) CGSize mapScaleBarSize;

/// 比例尺颜色，默认黑色
@property (nonatomic, strong) UIColor *mapScaleBarColor;

/// 比例尺文本颜色，默认与 mapScaleBarColor 一致
@property (nonatomic, strong) UIColor *mapScaleBarTextColor;

/// 比例尺单位类型，默认kBMKMapUnitTypeMetric公制 since 6.6.3
@property (nonatomic, assign) BMKMapUnitType mapUnitType;

/// logo位置，默认BMKLogoPositionLeftBottom
@property (nonatomic, assign) BMKLogoPosition logoPosition;

///当前地图范围，采用直角坐标系表示，向右向下增长
@property (nonatomic, assign) BMKMapRect visibleMapRect;

/// 地图预留边界，默认：UIEdgeInsetsZero。
/// 注：设置后，会根据mapPadding调整logo、比例尺、指南针的位置。
/// 当updateTargetScreenPtWhenMapPaddingChanged==YES时，地图中心(屏幕坐标：BMKMapStatus.targetScreenPt)跟着改变
@property (nonatomic, assign) UIEdgeInsets mapPadding;

/// 设置mapPadding时，地图中心(屏幕坐标：BMKMapStatus.targetScreenPt)是否跟着改变，默认YES
@property (nonatomic, assign) BOOL updateTargetScreenPtWhenMapPaddingChanged;

/// 设定双指手势操作时，BMKMapView的旋转和缩放效果的中心点。
/// 设置为YES时，以手势的中心点（二个指头的中心点）为中心进行旋转和缩放，地图中心点会改变；
/// 设置为NO时，以当前地图的中心点为中心进行旋转和缩放，地图中心点不变；
/// 默认值为NO。
@property(nonatomic, getter = isChangeWithTouchPointCenterEnabled) BOOL ChangeWithTouchPointCenterEnabled;

/// 设定双击手势放大地图时，BMKMapView的放大效果的中心点。
/// 设置为YES时，以双击的位置为中心点进行放大，地图中心点会改变；
/// 设置为NO时，以当前地图的中心点为中心进行放大，地图中心点不变；
/// 默认值为YES。
@property(nonatomic, getter = isChangeCenterWithDoubleTouchPointEnabled) BOOL ChangeCenterWithDoubleTouchPointEnabled;

/// 设定双击手势放大地图时，BMKMapView的放大效果的中心点。新版逻辑对齐客户端。
/// 设置为YES时，以双击的位置进行放大，但不将点击点移动到地图中心；
/// 设置为NO时，按ChangeCenterWithDoubleTouchPointEnabled逻辑生效；
/// 默认值为NO。
@property(nonatomic, assign) BOOL useNewDoubleTouch;

/// 设置是否支持后台绘制,默认NO
/// since6.6.6,内部不再控制前后台切换逻辑，需开发者根据需求再进出前后台时设置supportBackgroundDraw；通常进入后台设置为YES，返回前台设置为NO；
@property(nonatomic, assign) BOOL supportBackgroundDraw;

/// 设置自定义地图样式 since 6.0 空实现
/// 注：必须在BMKMapView对象初始化之前调用
/// @param customMapStyleJsonFilePath 自定义样式文件所在路径，包含文件名
+ (void)customMapStyle:(NSString *)customMapStyleJsonFilePath __deprecated_msg("Please use - (void)setCustomMapStyleEnable:(BOOL)enable");

/// 自定义地图样式开关，影响所有BMKMapView对象 since 6.0 空实现
/// @param enable 自定义地图样式是否生效
+ (void)enableCustomMapStyle:(BOOL)enable __deprecated_msg("Please use - (void)setCustomMapStylePath:(NSString *)customMapStyleFilePath");

/// 2.10.0起废弃，空实现，逻辑由地图SDK控制
/// 当应用即将后台时调用，停止一切调用opengl相关的操作。
+ (void)willBackGround __deprecated_msg("废弃方法（空实现）,逻辑由地图SDK控制");

/// 2.10.0起废弃，空实现，逻辑由地图SDK控制
/// 当应用恢复前台状态时调用。
+ (void)didForeGround __deprecated_msg("废弃方法（空实现）,逻辑由地图SDK控制");

/// V6.5.2版本新增
/// 设置地图是否使用Metal绘制，请在创建BMKMapView前设置有效
+ (BOOL)setBaiduMapSDKMetalEnable:(BOOL)metalEnable;

/// V6.6.3版本新增
/// 获取地图是否使用Metal绘制
+ (BOOL)getBaiduMapSDKMetalEnable;

/// V6.5.9版本新增
/// 设置地图覆盖物是否使用新版逻辑绘制，默认为YES，应用启动期间仅可设置一次
+ (BOOL)setBaiduMapSDKOverlayNewVersionEnable:(BOOL)newVersionEnable;

/// V6.6.3版本新增
/// 获取地图覆盖物是否使用新版逻辑绘制
+ (BOOL)getBaiduMapSDKOverlayNewVersionEnable;

/// 自定义路况颜色。注意：如果需要自定义路况颜色，必须4种路况全都设置。4个参数全部合法时，自定义颜色才有效；否则全部使用默认的。
/// @param smooth  路况畅通对应的颜色
/// @param slow 路况缓行对应的颜色
/// @param congestion 路况拥堵对应的颜色
/// @param severeCongestion 路况严重拥堵对应的颜色
/// @return 自定义颜色合法返回YES，非法返回NO
- (BOOL)setCustomTrafficColorForSmooth:(UIColor *)smooth
                                  slow:(UIColor *)slow
                            congestion:(UIColor *)congestion
                      severeCongestion:(UIColor *)severeCongestion;

/// 当mapview即将被显式的时候调用，恢复之前存储的mapview状态。
- (void)viewWillAppear;

/// 当mapview即将被隐藏的时候调用，存储当前mapview的状态。
- (void)viewWillDisappear;

/// 清空地图缓存
- (void)cleanCacheWithMapType:(BMKMapType)type;

/// 强制刷新mapview
- (void)mapForceRefresh;

/// 放大一级比例尺
/// @return 是否成功
- (BOOL)zoomIn;

/// 缩小一级比例尺
/// @return 是否成功
- (BOOL)zoomOut;

/// 此接口什么都没做，已废弃。
- (BMKCoordinateRegion)regionThatFits:(BMKCoordinateRegion)region __deprecated_msg("此方法已废弃");

/// 设定当前地图的显示范围
/// @param region 要设定的地图范围，用经纬度的方式表示
/// @param animated 是否采用动画效果
- (void)setRegion:(BMKCoordinateRegion)region animated:(BOOL)animated;

/// 设定地图中心点坐标
/// @param coordinate 要设定的地图中心点坐标，用经纬度表示
/// @param animated 是否采用动画效果
- (void)setCenterCoordinate:(CLLocationCoordinate2D)coordinate animated:(BOOL)animated;

/**
 *获得地图当前可视区域截图
 *@return 返回view范围内的截取的UIImage
 */
- (nullable UIImage *)takeSnapshot;

/**
 *获得地图区域区域截图
 *@return 返回指定区域的截取的UIImage
 */
- (nullable UIImage *)takeSnapshot:(CGRect)rect;

/// 设置罗盘的图片
/// @param image 设置的图片
- (void)setCompassImage:(UIImage *)image;

/// 设定当前地图的显示范围,采用直角坐标系表示
/// @param mapRect 要设定的地图范围，用直角坐标系表示
/// @param animate 是否采用动画效果
- (void)setVisibleMapRect:(BMKMapRect)mapRect animated:(BOOL)animate;

/// 此方法什么都没做，已废弃
- (BMKMapRect)mapRectThatFits:(BMKMapRect)mapRect __deprecated_msg("此方法已废弃");

/// 设定地图的显示范围,并使mapRect四周保留insets指定的边界区域
/// @param mapRect 要设定的地图范围，用直角坐标系表示
/// @param insets 指定的四周边界大小
/// @param animate 是否采用动画效果
- (void)setVisibleMapRect:(BMKMapRect)mapRect edgePadding:(UIEdgeInsets)insets animated:(BOOL)animate;

/// 根据当前mapView的窗口大小，预留insets指定的边界区域后，将mapRect指定的地理范围显示在剩余的区域内，并尽量充满
/// @param mapRect 要显示的地图范围，用直角坐标系表示
/// @param insets 屏幕四周预留的边界大小（mapRect的内容不会显示在该边界范围内）
/// @param animate 是否采用动画效果
- (void)fitVisibleMapRect:(BMKMapRect)mapRect edgePadding:(UIEdgeInsets)insets withAnimated:(BOOL)animate;

/// 根据当前地图View的窗口大小调整传入的mapRect，返回适合当前地图窗口显示的mapRect，并且在该mapRect四周保留insets指定的边界区域
/// @param mapRect 待调整的地理范围，采用直角坐标系表示
/// @param insets mapRect四周要预留的边界大小
/// @return 调整后适合当前地图窗口显示的地理范围，采用直角坐标系
- (BMKMapRect)mapRectThatFits:(BMKMapRect)mapRect edgePadding:(UIEdgeInsets)insets;

/// 将经纬度坐标转换为View坐标
/// @param coordinate 待转换的经纬度坐标
/// @param view 指定相对的View
/// @return 转换后的View坐标
- (CGPoint)convertCoordinate:(CLLocationCoordinate2D)coordinate toPointToView:(UIView *)view;

/// 将View坐标转换成经纬度坐标
/// @param point  待转换的View坐标
/// @param view  point坐标所在的view
/// @return 转换后的经纬度坐标
- (CLLocationCoordinate2D)convertPoint:(CGPoint)point toCoordinateFromView:(UIView *)view;

/// 将经纬度矩形区域转换为View矩形区域
/// @param region 待转换的经纬度矩形
/// @param view 指定相对的View
/// @return 转换后的View矩形区域
- (CGRect)convertRegion:(BMKCoordinateRegion)region toRectToView:(UIView *)view;

/// 将View矩形区域转换成经纬度矩形区域
/// @param rect 待转换的View矩形区域
/// @param view rect坐标所在的view
/// @return 转换后的经纬度矩形区域
- (BMKCoordinateRegion)convertRect:(CGRect)rect toRegionFromView:(UIView *)view;

/// 将直角地理坐标矩形区域转换为View矩形区域
/// @param mapRect 待转换的直角地理坐标矩形
/// @param view 指定相对的View
/// @return 转换后的View矩形区域
- (CGRect)convertMapRect:(BMKMapRect)mapRect toRectToView:(UIView *)view;

/// 将View矩形区域转换成直角地理坐标矩形区域
/// @param rect 待转换的View矩形区域
/// @param view rect坐标所在的view
/// @return 转换后的直角地理坐标矩形区域
- (BMKMapRect)convertRect:(CGRect)rect toMapRectFromView:(UIView *)view;

/// 将三维地理坐标转化为屏幕坐标 since 6.5.2
/// @param mapPoint3 三维地理坐标
/// @return 屏幕坐标
- (CGPoint)screenPointFromMapPoint3:(BMKMapPoint3)mapPoint3;

/// 将BMKMapPoint转换为opengles可以直接使用的坐标
/// @param mapPoint BMKMapPoint坐标
/// @return opengles 直接支持的坐标
- (CGPoint)glPointForMapPoint:(BMKMapPoint)mapPoint;

/// 批量将BMKMapPoint转换为opengles可以直接使用的坐标
/// @param mapPoints BMKMapPoint坐标数据指针
/// @param count 个数,count不能大于数组长度
/// @return opengles 直接支持的坐标数据指针(需要调用者手动释放)
- (CGPoint *)glPointsForMapPoints:(BMKMapPoint *)mapPoints count:(NSUInteger)count;


/// 设置地图中心点在地图中的屏幕坐标位置
/// @param ptInScreen 要设定的地图中心点位置，为屏幕坐标，设置的中心点不能超过屏幕范围，否则无效
- (void)setMapCenterToScreenPt:(CGPoint)ptInScreen;

/// 根据地理经纬度范围和边距计算BMKMapStatus
/// @param region 地理范围
/// @param insets 边距
/// @return BMKMapStatus
- (BMKMapStatus *)getMapStatusFromCoordinateRegion:(BMKCoordinateRegion)region edgePadding:(UIEdgeInsets)insets;

/// 获取地图状态
/// @return 返回地图状态信息
- (BMKMapStatus *)getMapStatus;

/// 设置地图状态
/// @param mapStatus 地图状态信息
- (void)setMapStatus:(BMKMapStatus *)mapStatus;

/// 设置地图状态
/// @param mapStatus 地图状态信息
/// @param bAnimation 是否需要动画效果，true:需要做动画
- (void)setMapStatus:(BMKMapStatus *)mapStatus withAnimation:(BOOL)bAnimation;

/// 设置地图状态
/// @param mapStatus 地图状态信息
/// @param bAnimation 是否需要动画效果，true:需要做动画
/// @param ulDuration 指定动画时间，单位：ms
- (void)setMapStatus:(BMKMapStatus *)mapStatus withAnimation:(BOOL)bAnimation withAnimationTime:(int)ulDuration;

/// 判断当前图区是否支持百度热力图（百度自有数据）
/// @return 支持返回YES，否则返回NO
- (BOOL)isSurpportBaiduHeatMap;

/// 获取OpenGL映射矩阵
/// V5.0.0版本新增，用于3D绘制场景
/// @return OpenGL映射矩阵数组
- (float *)getProjectionMatrix;

/// 获取OpenGL视图矩阵
/// V5.0.0版本新增，用于3D绘制场景
/// @return  OpenGL视图矩阵数组
- (float *)getViewMatrix;

/// touch模拟，用于后台地图手势控制
- (void)touchesBegan:(NSSet<BMKMapTouch *> *)touches;
- (void)touchesMoved:(NSSet<BMKMapTouch *> *)touches;
- (void)touchesEnded:(NSSet<BMKMapTouch *> *)touches;
- (void)touchesCancelled:(NSSet<BMKMapTouch *> *)touches;
@end

@interface BMKMapView (CustomMapAPI)

/// V5.0.0版本新增,since V6.6.2,英文地图不再支持个性化地图
/// 设置个性化地图样式路径，仅影响当前BMKMapView对象，需在对象创建后调用
/// @param customMapStyleFilePath 本地个性化样式文件所在路径，包含文件名
- (BOOL)setCustomMapStylePath:(NSString *)customMapStyleFilePath;

/// V8.0.0版本新增,since V6.6.2,英文地图不再支持个性化地图
/// 设置个性化地图样式路径和资源路径，仅影响当前BMKMapView对象，需在对象创建后调用
/// @param customMapStyleFilePath 本地个性化样式文件所在路径，包含文件名
- (BOOL)setCustomMapStylePath:(NSString *)customMapStyleFilePath resPath:(NSString *)resPath;

/// V5.0.0版本新增,since V6.6.2,英文地图不再支持个性化地图
/// 设置个性化地图样式路径，仅影响当前BMKMapView对象，需在对象创建后调用
/// @param customMapStyleFilePath 本地个性化样式文件所在路径，包含文件名
/// @param mode 加载模式，0:加载本地文件 1:加载在线文件或在线缓存文件
- (BOOL)setCustomMapStylePath:(NSString *)customMapStyleFilePath mode:(int)mode;

/// V5.0.0版本新增,since V6.6.2,英文地图不再支持个性化地图
/// 个性化地图样式开关，仅影响当前BMKMapView对象，需在对象创建后调用
/// @param enable 当前自定义地图样式是否生效
- (BOOL)setCustomMapStyleEnable:(BOOL)enable;

///  V5.0.0版本新增,since V6.6.2,英文地图不再支持个性化地图
/// 在线个性化样式加载状态回调接口。
/// 在线个性化样式创建地址：http://lbsyun.baidu.com/apiconsole/custommap
/// 调用该接口加载个性化样式的默认策略为：
/// * 1、优先通过BMKCustomMapStyleOption配置的个性化样式ID，加载在线个性化样式；
/// * 2、如果配置的个性化样式ID无效或在线个性化样式请求失败，则加载本地缓存的最新一次请求成功的在线个性化样式；
/// * 3、如果本地缓存中没有最新一次请求成功的在线个性化样式，则通过BMKCustomMapStyleOption中配置的本地离线样式路径加载本地样式
/// * 4、如果以上样式加载都失败，则显示普通地图样式。
/// @param option 在线个性化样式配置选项
/// @param preLoad 当预加载成功时会执行的block对象，path：本地缓存的最新一次请求成功的在线个性化样式路径
/// @param success  当加载成功时会执行的block对象，path：请求成功的在线个性化样式路径
/// @param failure 当加载未成功时会执行的block对象，error：失败错误信息，path：失败后根据策略加载的个性化样式路径（路径可能会为nil）
- (BOOL)setCustomMapStyleWithOption:(BMKCustomMapStyleOption *)option
                            preLoad:(void (^ _Nullable)(NSString * _Nullable path))preLoad
                            success:(void (^ _Nullable)(NSString * path))success
                            failure:(void (^ _Nullable)(NSError * error, NSString * _Nullable path))failure;


@end

@interface BMKMapView (IndoorMapAPI)

/// 设定地图是否显示室内图（包含室内图标注），默认不显示
@property (nonatomic, assign) BOOL baseIndoorMapEnabled;

/// 设定室内图标注是否显示，默认YES，仅当显示室内图（baseIndoorMapEnabled为YES）时生效
@property (nonatomic, assign) BOOL showIndoorMapPoi;

/// 设定麻点poi是否显示，默认YES，麻点poi指的是底图上poi碰撞后的简易圆点显示
@property (nonatomic, assign) BOOL showDotPoi;

/// 设置室内图楼层
/// @param strFloor 楼层
/// @param strID 室内图ID
/// @return 切换结果错误码
- (BMKSwitchIndoorFloorError)switchBaseIndoorMapFloor:(NSString *)strFloor withID:(NSString *)strID;

/// 获取当前聚焦的室内图信息
/// @return 当前聚焦的室内图信息。没有聚焦的室内图，返回nil
- (nullable BMKBaseIndoorMapInfo *)getFocusedBaseIndoorMapInfo;

@end

@interface BMKMapView (LocationViewAPI)

/// 设定是否显示定位图层
@property (nonatomic, assign) BOOL showsUserLocation;

/// 设定定位模式，取值为：BMKUserTrackingMode
@property (nonatomic, assign) BMKUserTrackingMode userTrackingMode;

/// 返回定位坐标点是否在当前地图可视区域内
@property (nonatomic, readonly, getter = isUserLocationVisible) BOOL userLocationVisible;

/// 动态定制我的位置样式
/// @param locationViewDisplayParam 样式参数
- (void)updateLocationViewWithParam:(BMKLocationViewDisplayParam *)locationViewDisplayParam;

/// 动态更新我的位置数据
/// @param userLocation 定位数据
- (void)updateLocationData:(BMKUserLocation *)userLocation;
@end

@interface BMKMapView (AnnotationAPI)

/// 当前地图View的已经添加的标注数组
@property (nonatomic, copy, readonly, nullable) NSArray<id <BMKAnnotation>> *annotations;

/// 设定是否总让选中的annotaion置于最前面
@property (nonatomic, assign) BOOL isSelectedAnnotationViewFront;

/// 向地图窗口添加标注，需要实现BMKMapViewDelegate的-mapView:viewForAnnotation:函数来生成标注对应的View
/// @param annotation 要添加的标注
- (void)addAnnotation:(id <BMKAnnotation>)annotation;

/// 向地图窗口添加一组标注，需要实现BMKMapViewDelegate的-mapView:viewForAnnotation:函数来生成标注对应的View
/// @param annotations 要添加的标注数组
- (void)addAnnotations:(NSArray<id <BMKAnnotation>> *)annotations;

/// 移除标注
/// @param annotation 要移除的标注
- (void)removeAnnotation:(id <BMKAnnotation>)annotation;

/// 移除一组标注
/// @param annotations 要移除的标注数组
- (void)removeAnnotations:(NSArray<id <BMKAnnotation> > *)annotations;

/// 查找指定标注对应的View，如果该标注尚未显示，返回nil
/// @param annotation 指定的标注
/// @return 指定标注对应的View
- (nullable BMKAnnotationView *)viewForAnnotation:(id <BMKAnnotation>)annotation;

/// 根据指定标识查找一个可被复用的标注View，一般在delegate中使用，用此函数来代替新申请一个View
/// @param identifier 指定标识
/// @return 返回可被复用的标注View
- (nullable BMKAnnotationView *)dequeueReusableAnnotationViewWithIdentifier:(NSString *)identifier;

/// 选中指定的标注，本版暂不支持animate效果
/// @param annotation 指定的标注
/// @param animated 本版暂不支持
- (void)selectAnnotation:(id <BMKAnnotation>)annotation animated:(BOOL)animated;

/// 取消指定的标注的选中状态，本版暂不支持animate效果
/// @param annotation 指定的标注
/// @param animated 本版暂不支持
- (void)deselectAnnotation:(id <BMKAnnotation>)annotation animated:(BOOL)animated;

/// 设置地图使显示区域显示所有annotations,如果数组中只有一个则直接设置地图中心为annotation的位置
/// 调用此函数前要确保annotations已添加至地图，否则无效。
/// @param annotations 指定的标注
/// @param animated 是否启动动画
- (void)showAnnotations:(NSArray<id <BMKAnnotation>> *)annotations animated:(BOOL)animated;

/**
 *设置地图使显示区域显示所有annotations,如果数组中只有一个则直接设置地图中心为annotation的位置,since 6.5.7
 *调用此函数前要确保annotations已添加至地图，否则无效。
 *@param annotations 指定的标注
 *@param padding 适配边界
 *@param animated 是否启动动画
 */
- (void)showAnnotations:(NSArray<id <BMKAnnotation>> *)annotations padding:(UIEdgeInsets)padding animated:(BOOL)animated;

/// 获取矩形区域内的所有annotations
/// @param bounds 矩形区域（经纬度）
- (nullable NSArray<id <BMKAnnotation>> *)annotationsInCoordinateBounds:(BMKCoordinateBounds)bounds;

@end

///地图View类(和Overlay操作相关的接口)
@interface BMKMapView (OverlaysAPI)

/// 向地图窗口添加Overlay，需要实现BMKMapViewDelegate的-mapView:viewForOverlay:函数来生成标注对应的View
/// @param overlay 要添加的overlay
- (void)addOverlay:(id <BMKOverlay>)overlay;

/// 向地图窗口添加一组Overlay，需要实现BMKMapViewDelegate的-mapView:viewForOverlay:函数来生成标注对应的View
/// @param overlays 要添加的overlay数组
- (void)addOverlays:(NSArray<id <BMKOverlay>> *)overlays;

/// 移除Overlay
/// @param overlay 要移除的overlay
- (void)removeOverlay:(id <BMKOverlay>)overlay;

/// 移除一组Overlay
/// @param overlays 要移除的overlay数组
- (void)removeOverlays:(NSArray<id <BMKOverlay>> *)overlays;

/// 在指定的索引处添加一个Overlay
/// @param overlay 待添加的overlay
/// @param index  指定的索引
- (void)insertOverlay:(id <BMKOverlay>)overlay atIndex:(NSUInteger)index;

/// 在交换指定索引处的Overlay
/// @param index1 索引1
/// @param index2  索引2
- (void)exchangeOverlayAtIndex:(NSUInteger)index1 withOverlayAtIndex:(NSUInteger)index2;

/// 在指定的Overlay之上插入一个overlay
/// @param overlay 待添加的Overlay
/// @param sibling 用于指定相对位置的Overlay
- (void)insertOverlay:(id <BMKOverlay>)overlay aboveOverlay:(id <BMKOverlay>)sibling;

/// 在指定的Overlay之下插入一个overlay
/// @param overlay 待添加的Overlay
/// @param sibling 用于指定相对位置的Overlay
- (void)insertOverlay:(id <BMKOverlay>)overlay belowOverlay:(id <BMKOverlay>)sibling;

/// 当前mapView中已经添加的Overlay数组
@property (nonatomic, copy, readonly, nullable) NSArray<id <BMKOverlay>> *overlays;

/// 查找指定overlay对应的View，如果该View尚未创建，返回nil
/// @param overlay 指定的overlay
/// 指定overlay对应的View
- (nullable BMKOverlayView *)viewForOverlay:(id <BMKOverlay>)overlay;

@end

@interface BMKMapView (HeatMapAPI)

/// 添加热力图
/// @param heatMap 热力图绘制和显示数据
- (void)addHeatMap:(BMKHeatMap *)heatMap;

/// 更新热力图
/// @param heatMap 热力图绘制和显示数据
///  注意：更新时会重置动画
- (void)updateHeatMap:(BMKHeatMap *)heatMap;

/// 移除热力图
- (void)removeHeatMap;

/// 开始动画
- (void)startHeatMapFrameAnimation;

/// 暂停动画
- (void)stopHeatMapFrameAnimation;

/// 控制渲染帧索引
- (void)setHeatMapFrameAnimationIndex:(NSInteger)index;

@end

@interface BMKMapView (HexagonHeatMapAPI)
/// 是否显示蜂窝热力图，默认YES，添加热力图后生效，since 6.6.0
@property (nonatomic, assign) BOOL showHexagonHeatMap;
/// 添加蜂窝热力图，since 6.6.0
- (void)addHexagonHeatMap:(BMKHexagonHeatMap *)hexagonHeatMap;
/// 删除蜂窝热力图，since 6.6.0
- (void)removeHexagonHeatMap;
@end

@interface BMKMapView (MapLayerAPI)

/// 地图是否展示运营图层默认YES，since 6.4.0
@property (nonatomic, assign) BOOL showOperateLayer;
/// 地图是否展示运营图层默认YES，since 6.6.3
@property (nonatomic, assign) BOOL showOperatePOILayer;
/// 地图是否展示路况事件图层默认NO，since 6.6.3
@property (nonatomic, assign) BOOL showTrafficUGCLayer;
/// 地图交换图层顺序  since 6.5.9
/// @param layer 其中一个图层
/// @param otherLayer 另一个图层
/// @return 成功返回YES，否则返回NO
- (BOOL)switchLayerOrder:(BMKLayerType)layer otherLayer:(BMKLayerType)otherLayer;

/// 地图是否展示地形图层默认NO，since 6.5.9
@property (nonatomic, assign) BOOL showDEMLayer;

/// 地图overlay图层与导航图层交换位置  since 6.5.0
/// @param isSwitch YES 交换位置， NO 复原位置
/// @return 成功返回YES，否则返回NO
- (BOOL)switchOverlayLayerAndNavigationLayer:(BOOL)isSwitch;

/// 地图overlay图层与POI图层交换位置  since 6.5.0
/// 用于将自定义覆盖物绘制在POI图层之下（例如：解决Polyline绘制遮挡道路名称问题）
/// 注意：addOverlay后调用此方法
/// @param isSwitch YES 交换位置， NO 复原位置
/// @return 成功返回YES，否则返回NO
- (BOOL)switchOverlayLayerAndPOILayer:(BOOL)isSwitch;

/// 是否展示底图poi标签 since 6.5.5
/// @return bool
- (BOOL)getPoiTagEnable:(BMKPoiTagType)poiTagType;

/// 是否展示底图poi标签 since 6.5.5
/// @param enable 是否展示
/// @param poiTagType 标签类别
- (void)setPoiTagEnable:(BOOL)enable poiTagType:(BMKPoiTagType)poiTagType;
@end

@interface BMKMapView (ParticleEffect)
/**
 显示粒子效果，since 6.5.7
 
 @param effect 效果类型
 @return 成功返回YES，否则NO
 */
- (BOOL)showParticleEffect:(BMKMapParticleEffect)effect;

/**
 关闭粒子效果，since 6.5.7
 
 @param effect 效果类型
 */
- (void)closeParticleEffect:(BMKMapParticleEffect)effect;

/**
 自定义粒子效果，since 6.5.7
 
 @param effect 效果类型
 @param option 自定义参数
 */
- (BOOL)customParticleEffect:(BMKMapParticleEffect)effect option:(BMKParticleEffectOption *)option;
@end

@interface BMKMapView (MapStyleAPI)

/// 下载地图样式url since 6.6.5
/// @return YES 成功；NO 失败；
- (BOOL)downloadMapStyle:(NSString *)urlString;

@end

/// MapView的Delegate，mapView通过此类来通知用户对应的事件
@protocol BMKMapViewDelegate <NSObject>
@optional

/// APP退到后台前调用此接口
/// APP退到后台前对地图及覆盖物的操作请在该回调里执行
/// @param mapView 地图View
- (void)mapViewWillBackground:(BMKMapView *)mapView;

/// APP进入前台后调用此接口
/// APP进入前台后对地图及覆盖物的操作请在该回调里执行
/// @param mapView 地图View
- (void)mapViewDidForeground:(BMKMapView *)mapView;

/// 地图初始化完毕时会调用此接口
/// @param mapView 地图View
- (void)mapViewDidFinishLoading:(BMKMapView *)mapView;

/// 地图绘制出有效数据时调用此接口
/// @param mapView 地图View
/// @param error 错误码
- (void)mapViewDidRenderValidData:(BMKMapView *)mapView withError:(NSError *)error;

/// 地图渲染完毕后会调用此接口
/// @param mapView 地图View
- (void)mapViewDidFinishRendering:(BMKMapView *)mapView;

/// 地图渲染每一帧画面过程中，以及每次需要重绘地图时（例如添加覆盖物）都会调用此接口
/// @param mapView 地图View
/// @param status 此时地图的状态
- (void)mapView:(BMKMapView *)mapView onDrawMapFrame:(BMKMapStatus *)status;

/// 地图区域即将改变时会调用此接口
/// @param mapView 地图View
/// @param animated 是否动画
- (void)mapView:(BMKMapView *)mapView regionWillChangeAnimated:(BOOL)animated;

/// 地图区域即将改变时会调用此接口
/// @param mapView 地图View
/// @param animated 是否动画
/// @param reason 地区区域改变的原因
- (void)mapView:(BMKMapView *)mapView regionWillChangeAnimated:(BOOL)animated reason:(BMKRegionChangeReason)reason;

/// 地图区域改变完成后会调用此接口
/// @param mapView 地图View
/// @param animated 是否动画
- (void)mapView:(BMKMapView *)mapView regionDidChangeAnimated:(BOOL)animated;

/// 地图区域改变完成后会调用此接口
/// @param mapView 地图View
/// @param animated 是否动画
/// @param reason 地区区域改变的原因
- (void)mapView:(BMKMapView *)mapView regionDidChangeAnimated:(BOOL)animated reason:(BMKRegionChangeReason)reason;

/// 根据anntation生成对应的View
/// @param mapView 地图View
/// @param annotation 指定的标注
/// @return 生成的标注View
- (nullable __kindof BMKAnnotationView *)mapView:(BMKMapView *)mapView viewForAnnotation:(id <BMKAnnotation>)annotation;

/// 当mapView新添加annotation views时，调用此接口
/// @param mapView 地图View
/// @param views 新添加的annotation views
- (void)mapView:(BMKMapView *)mapView didAddAnnotationViews:(NSArray *)views;

/// 当点击一个annotation view时，调用此接口
/// 每次点击BMKAnnotationView都会回调此接口。
/// @param mapView  地图View
/// @param view 点击的annotation view
- (void)mapView:(BMKMapView *)mapView clickAnnotationView:(BMKAnnotationView *)view;

/// 当选中一个annotation views时，调用此接口
/// 当BMKAnnotation的title为nil，BMKAnnotationView的canShowCallout为NO时，不显示气泡，点击BMKAnnotationView会回调此接口。
/// 当气泡已经弹出，点击BMKAnnotationView不会继续回调此接口。
/// @param mapView 地图View
/// @param view 选中的annotation views
- (void)mapView:(BMKMapView *)mapView didSelectAnnotationView:(BMKAnnotationView *)view;

/// 当取消选中一个annotation views时，调用此接口
/// @param mapView 地图View
/// @param view 取消选中的annotation views
- (void)mapView:(BMKMapView *)mapView didDeselectAnnotationView:(BMKAnnotationView *)view;

/// 拖动annotation view时，若view的状态发生变化，会调用此函数。ios3.2以后支持
/// @param mapView 地图View
/// @param view annotation view
/// @param newState 新状态
/// @param oldState 旧状态
- (void)mapView:(BMKMapView *)mapView annotationView:(BMKAnnotationView *)view didChangeDragState:(BMKAnnotationViewDragState)newState
   fromOldState:(BMKAnnotationViewDragState)oldState;

/// 当点击annotation view弹出的泡泡时，调用此接口
/// @param mapView 地图View
/// @param view 泡泡所属的annotation view
- (void)mapView:(BMKMapView *)mapView annotationViewForBubble:(BMKAnnotationView *)view;

/// 根据overlay生成对应的View
/// @param mapView 地图View
/// @param overlay 指定的overlay
/// @return 生成的覆盖物View
- (nullable __kindof BMKOverlayView *)mapView:(BMKMapView *)mapView viewForOverlay:(id <BMKOverlay>)overlay;

/// 当mapView新添加overlay views时，调用此接口
/// @param mapView 地图View
/// @param overlayViews 新添加的overlay views
- (void)mapView:(BMKMapView *)mapView didAddOverlayViews:(NSArray *)overlayViews;

/// 点中覆盖物后会回调此接口
/// @param mapView 地图View
/// @param overlayView 覆盖物view信息
- (void)mapView:(BMKMapView *)mapView onClickedBMKOverlayView:(BMKOverlayView *)overlayView;

/// 点中底图标注后会回调此接口
/// @param mapView 地图View
/// @param mapPoi 标注点信息
- (void)mapView:(BMKMapView *)mapView onClickedMapPoi:(BMKMapPoi *)mapPoi;

/// 点中底图空白处会回调此接口
/// @param mapView  地图View
/// @param coordinate 空白处坐标点的经纬度
- (void)mapView:(BMKMapView *)mapView onClickedMapBlank:(CLLocationCoordinate2D)coordinate;

/// 双击地图时会回调此接口
/// @param mapView 地图View
/// @param coordinate 返回双击处坐标点的经纬度
- (void)mapview:(BMKMapView *)mapView onDoubleClick:(CLLocationCoordinate2D)coordinate;

/// 长按地图时会回调此接口
/// @param mapView 地图View
/// @param coordinate 返回长按事件坐标点的经纬度
- (void)mapview:(BMKMapView *)mapView onLongClick:(CLLocationCoordinate2D)coordinate;

/// 3DTouch 按地图时会回调此接口（仅在支持3D Touch，且forceTouchEnabled属性为YES时，会回调此接口）
/// @param mapView  地图View
/// @param coordinate 触摸点的经纬度
/// @param force 触摸该点的力度(参考UITouch的force属性)
/// @param maximumPossibleForce 当前输入机制下的最大可能力度(参考UITouch的maximumPossibleForce属性)
- (void)mapview:(BMKMapView *)mapView onForceTouch:(CLLocationCoordinate2D)coordinate force:(CGFloat)force maximumPossibleForce:(CGFloat)maximumPossibleForce;

/// 地图状态改变完成后会调用此接口
/// @param mapView 地图View
- (void)mapStatusDidChanged:(BMKMapView *)mapView;

/// 地图进入/移出室内图会调用此接口
/// @param mapView 地图View
/// @param flag YES:进入室内图; NO:移出室内图
/// @param info 室内图信息
- (void)mapview:(BMKMapView *)mapView baseIndoorMapWithIn:(BOOL)flag baseIndoorMapInfo:(nullable BMKBaseIndoorMapInfo *)info;

/// 切换定位模式会调用此接口
/// @param mapView 地图View
/// @param mode 切换后的定位模式
- (void)mapView:(BMKMapView *)mapView didChangeUserTrackingMode:(BMKUserTrackingMode)mode;

/// 点击地图指南针会调用此接口
/// @param mapView 地图View
- (void)mapViewOnClickCompass:(BMKMapView *)mapView;

@end
NS_ASSUME_NONNULL_END
