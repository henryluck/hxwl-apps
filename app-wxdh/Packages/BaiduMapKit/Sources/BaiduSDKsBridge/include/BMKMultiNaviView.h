//
//  BMKMultiNaviView.h
//  BaiduMapAPI_WalkNavi
//
//  Created by zhaoxiangru on 2024/1/5.
//  Copyright © 2024 Baidu. All rights reserved.
//

#import <UIKit/UIKit.h>
#import "BMKWalkCycleDefine.h"
#import "BMKAuthorizeServiceModel.h"
#import "BMKWalkCycleNavigationDisplayOption.h"

NS_ASSUME_NONNULL_BEGIN
@class BMKMapView;

/// 多实例导航视图代理回调
@protocol BMKWalkCycleMultiNaviViewDelegate <NSObject>
/// 多实例导航视图绑定状态代理回调，视图didMoveToWindow时会根据授权状态回调,绑定
- (void)multiNaviViewDidMoveToWindowOnBind;
/// 多实例导航视图绑定状态代理回调，视图didMoveToWindow时会根据授权状态回调，解绑；请先调用授权接口授权或联系PM开通高级权限
- (void)multiNaviViewDidMoveToWindowUnBind;
@end

/// 多实例导航视图
@interface BMKMultiNaviView : UIView
@property (nonatomic, weak) id <BMKWalkCycleMultiNaviViewDelegate> delegate;
/// 白天/黑夜模式，默认NO，since 8.0.0
/// @deprecated 已废弃，请使用 dayNightMode。设置 YES 等价于 BMKWalkCycleDayNightModeNight，NO 等价于 BMKWalkCycleDayNightModeDay
@property (nonatomic, assign) BOOL isDarkMode __attribute__((deprecated("已废弃，请使用 dayNightMode")));
/// 白天/黑夜模式，默认 BMKWalkCycleDayNightModeDay（日间）；可选 Day/Night/Auto/FollowSystem（跟随系统外观）
@property (nonatomic, assign) BMKWalkCycleDayNightMode dayNightMode;
/// 导航类型,默认步行
@property (nonatomic, assign, readonly) BMKWalkCycleNavigationType naviType;
/// 骑行导航模式，目前支持普通骑行导航、骑行轻导航、骑行车道级导航，默认普通骑行导航
@property (nonatomic, assign) BMKCycleNavigationMode cycleNaviMode;
/// 导航地图唯一标识，默认为当前对象hash值的字符串
@property (nonatomic, copy) NSString *tagString;
/// 多实例 tag 标识
@property (nonatomic, copy, readonly) NSString *multiTagString;
/// 设置默认比例尺，默认：17,范围：4～22
@property (nonatomic, assign) float defaultNaviMapLevel;
/// 设置导航地图旋转模式，默认：BMKNaviMapRotateModeRoute 路线朝上
@property (nonatomic, assign) BMKNaviMapRotateMode naviMapRotateMode;
/// 设置导航地图俯仰视角模式，默认：BMKNaviMapOverlookingMode2D 2d视角
@property (nonatomic, assign) BMKNaviMapOverlookingMode naviMapOverlookingMode;

/// 设置导航是否全览状态，默认：NO 导航态
@property (nonatomic, assign) BOOL naviMapViewAllStatus;
/// 设置导航是否浏览态，默认：NO 非浏览态
@property (nonatomic, assign) BOOL naviMapBrowseStatus;
/// 设置全览下路线展示区域相对地图的insets ，默认：{0,0,0,0}
@property (nonatomic, assign) UIEdgeInsets naviMapInsets;

/// 小车XY偏移量,默认无效值(MAXFLOAT, MAXFLOAT），初始化引擎后设置，since 6.6.4
@property (nonatomic, assign) CGPoint carPositionOffset;

/// 控制地图logo显示隐藏，默认显示，since 6.6.4
@property (nonatomic, assign) BOOL showLogo;

/// 控制地图DPI缩放比，用于其他设备适配，默认1.0，since 6.6.6
@property (nonatomic, assign) float dpiScale;

/// 绑定多实例导航数据源，请确保lincese授权成功后绑定
- (BOOL)bindNaviDataSourceWithNaviType:(BMKWalkCycleNavigationType)naviType;
/// 获取MapView
- (BMKMapView *)getNaviMapView;
/// 恢复导航地图实例。
- (void)onResume;
/// 暂停导航地图实例。
- (void)onPause;
/// 销毁导航地图实例内部持有（并解除绑定多实例导航数据源）。
- (void)onDestroy;

#pragma mark - 导航元素控制
/// 导航元素显示控制，包括：引导红线，红绿灯🚥标签，红绿灯倒计时气泡，路名气泡，交通设施标签，交通设施气泡，里程碑标签等
/// - Parameters:
///   - show: YES：显示；NO：隐藏
///   - elements: 显示/隐藏的元素,可支持元素类型参考：BMKNaviDrawElementType
///   如：@[@(BMKNaviDrawElementTypeRedLine), @(BMKNaviDrawElementTypeTrafficLight), @(BMKNaviDrawElementTypeTrafficLightPop)]
- (void)setNaviDrawElementsShow:(BOOL)show elements:(NSArray *)elements;
/// 更新导航元素自定义样式
/// - Parameters:
///   - dispalyOption: 自定义多实例导航实例元素自定义样式（这里自定义主实例的元素样式不会生效）
- (void)updateNaviDrawItemDisplayOption:(BMKWalkCycleNaviDrawItemDisplayOption *)dispalyOption;
@end

NS_ASSUME_NONNULL_END
