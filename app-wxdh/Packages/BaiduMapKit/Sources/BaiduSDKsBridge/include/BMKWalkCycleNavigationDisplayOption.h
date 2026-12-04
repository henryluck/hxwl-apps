//
//  BMKWalkCycleNavigationDisplayOption.h
//  BaiduMapAPI_WalkNavi
//
//  Created by Xin,Qi on 2018/7/28.
//  Copyright © 2018 Baidu. All rights reserved.
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "BMKWalkCycleDefine.h"
#import "BMKWalkNavigationNPCGuider.h"
NS_ASSUME_NONNULL_BEGIN 
@class BMKWalkCycleNaviContentDisplayOption;
@class BMKWalkCycleNaviLocationDisplayOption;
@class BMKWalkCycleNaviTabBarDisplayOption;
@class BMKWalkNaviCalorieDisplayOption;
@class BMKCycleNaviZoomDisplayOption;
@class BMKCycleNaviDashboardDisplayOption;
@class BMKWalkNaviARDisplayOption;
@class BMKWalkCycleNaviDrawItemDisplayOption;

/// 步骑行导航定制化设置类。
/// 此类提供对步骑行导航页面元素和导航行为进行个性化定制的能力。
@interface BMKWalkCycleNavigationDisplayOption : NSObject

/// 路口触发诱导距离（单位：米），>0 时覆盖默认值（骑行100m/步行50m）
@property (nonatomic, assign) NSInteger curCrossGuideDist;

/// 导航页面右下角进入AR导航模式图标
@property (nonatomic, strong, nullable) UIImage *walkARModeIcon;

/// 导航页面右下角进入普通导航模式图标，since 6.5.2废弃，见导航页面底部tabBar 的右侧按钮图标。
@property (nonatomic, strong, nullable) UIImage *walkNormalModeIcon;

/// 步行导航页面右下角AR导航模式入口是否隐藏，默认false
@property (nonatomic, getter=isWalkARModeHidden) BOOL walkARModeHidden;

/// 是否支持结束导航自动弹窗提示，默认值为YES。
@property (nonatomic, assign) BOOL supportEndPopup;

/// 步骑行导航语言类型,英文导航需要高级权限，请联系商务或PM开通，,since 6.6.3
@property(nonatomic, assign) BMKWalkCycleNavigationLanguageType languageType;

/// 导航页面顶部诱导图层 since 5.3.0
@property (nonatomic, strong, nullable) BMKWalkCycleNaviContentDisplayOption *walkCycleNaviContentDisplayOption;

/// 导航页面左下角的导航标记 since 5.3.0
@property (nonatomic, strong, nullable) BMKWalkCycleNaviLocationDisplayOption *walkCycleNaviLocationDisplayOption;

/// 导航页面底部tabBar since 5.3.0
@property (nonatomic, strong, nullable) BMKWalkCycleNaviTabBarDisplayOption *walkCycleNaviTabBarDisplayOption;

/// 步行导航页面卡路里图层 since 5.3.0
@property (nonatomic, strong, nullable) BMKWalkNaviCalorieDisplayOption *walkNaviCalorieDisplayOption;

/// AR步行导航页面功能自定义 since 6.5.4
@property (nonatomic, strong, nullable) BMKWalkNaviARDisplayOption *walkNaviARDisplayOption;

/// 骑行导航页面的放大缩小控件 since 5.3.0
@property (nonatomic, strong, nullable) BMKCycleNaviZoomDisplayOption *cycleNaviZoomDisplayOption;

/// 骑行导航页面仪表盘控件 since 5.3.0
@property (nonatomic, strong, nullable) BMKCycleNaviDashboardDisplayOption *cycleNaviDashboardDisplayOption;

/// 步骑行导航地图元素自定义 since 6.6.3
@property (nonatomic, strong, nullable) BMKWalkCycleNaviDrawItemDisplayOption *walkCycleNaviDrawItemDisplayOption;

@end


/// 导航页面顶部诱导图层
@interface BMKWalkCycleNaviContentDisplayOption : NSObject

/// 背景色
@property (nonatomic, strong, nullable) UIColor *backgroundColor;

/// 背景图片
/// width = [UIScreen mainScreen].bounds.size.width - 20
/// height = [UIScreen mainScreen].bounds.size.width / 3.4
@property (nonatomic, strong, nullable) UIImage *backgroundIcon;


/// 诱导信息文本颜色
@property (nonatomic, strong, nullable) UIColor *guideInfoTextColor;

/// 偏导航信息文本颜色
@property (nonatomic, strong, nullable) UIColor *yaWingInfoTextColor;

/// 隐藏导航View
@property (nonatomic, assign) BOOL hideNaviContentView;

@end

/// 导航页面左下角的导航标记
@interface BMKWalkCycleNaviLocationDisplayOption : NSObject

/// 背景色
@property (nonatomic, strong, nullable) UIColor *backgroundColor;

/// 是否隐藏视图(默认NO)
@property (nonatomic, assign) BOOL hideLocation;

@end

/// 导航页面底部tabar
@interface BMKWalkCycleNaviTabBarDisplayOption : NSObject
/// 导航页面底部tabar整体可见性，默认NO：不隐藏，AR模式暂不支持 since 6.5.4
@property (nonatomic, assign) BOOL tabBarHidden;

/// 背景色
@property (nonatomic, strong, nullable) UIColor *backgroundColor;

/// 背景图片
/// width = [UIScreen mainScreen].bounds.size.width - 20
///  height = 50
@property (nonatomic, strong, nullable) UIImage *backgroundIcon;

/// 导航页面左下角退出按钮图标
@property (nonatomic, strong, nullable) UIImage *exitIcon;

/// 步行AR导航页面左下角退出按钮图标
@property (nonatomic, strong, nullable) UIImage *exitARIcon;

/// 查看全览文本颜色
@property (nonatomic, strong, nullable) UIColor *seeAllTextColor;

/// 剩余信息文本颜色
@property (nonatomic, strong, nullable) UIColor *remainInfoTextColor;

/// 继续导航文本颜色
@property (nonatomic, strong, nullable) UIColor *goOnTextColor;

@end

/// 步行导航页面卡路里图层
@interface BMKWalkNaviCalorieDisplayOption : NSObject

/// 是否隐藏卡路里视图(默认NO)
@property (nonatomic, assign) BOOL hideCalorie;

/// 背景图标
@property (nonatomic, strong, nullable) UIImage *backgroundImage;

@end

/// AR步行导航页面自定义
@interface BMKWalkNaviARDisplayOption : NSObject
/// 设置AR导航默认是否展开小地图，默认值为YES。since 6.5.4
@property (nonatomic, assign) BOOL showSmallMapViewByDefault;

/// 设置AR导航默认是否支持AR实景/平面导航手机倾斜角自动切换，默认值为NO。since 6.5.4
@property (nonatomic, assign) BOOL autoSwitchWalkModeByDefault;
@end

/// 骑行导航页面的放大缩小控件
@interface BMKCycleNaviZoomDisplayOption : NSObject

/// 是否隐藏(默认NO)
@property (nonatomic, assign) BOOL hideZoom;

/// 背景色
@property (nonatomic, strong, nullable) UIColor *backgroundColor;

/// 放大按钮图标
@property (nonatomic, strong, nullable) UIImage *zoomOutIcon;

/// 缩小按钮图标
@property (nonatomic, strong, nullable) UIImage *zoomInIcon;

/// 分割线颜色
@property (nonatomic, strong, nullable) UIColor *splitColor;

@end

/// 骑行导航页面仪表盘控件
@interface BMKCycleNaviDashboardDisplayOption : NSObject

/// 是否隐藏(默认NO)
@property (nonatomic, assign) BOOL hideDashboard;

/// 背景色
@property (nonatomic, strong, nullable) UIColor *backgroundColor;

/// 速度文本色
@property (nonatomic, strong, nullable) UIColor *speedInfoColor;

@end

/// 导航地图页面元素自定义样式
@interface BMKWalkCycleNaviDrawItemDisplayOption : NSObject
/// 罗盘
@property(nonatomic, strong, nullable) UIImage *compassImage;
/// 罗盘缩放scale，默认为1
@property(nonatomic, assign) float compassImageScale;
/// 定位点
@property(nonatomic, strong, nullable) UIImage *locationImage;
/// 定位点缩放scale，默认为1
@property(nonatomic, assign) float locationImageScale;
/// 终点
@property(nonatomic, strong, nullable) UIImage *endPointImage;
/// 终点缩放scale，默认为1
@property(nonatomic, assign) float endPointImageScale;
/// 路线
@property(nonatomic, strong, nullable) UIImage *routeImage;
/// 已走过路线
@property(nonatomic, strong, nullable) UIImage *routePassedImage;
/// 路线宽度，默认15,范围5～30
@property(nonatomic, assign) NSUInteger routeWidth;
/// 路线名称字体大小
@property(nonatomic, assign) NSUInteger routeNameFontSize;
/// 路线名称字体颜色
@property(nonatomic, strong, nullable) UIColor *routeNameFontColor;
/// 路线名称气泡字体大小
@property(nonatomic, assign) NSUInteger routeNamePopFontSize;
/// 路线名称气泡字体颜色
@property(nonatomic, strong, nullable) UIColor *routeNamePopFontColor;
/// 路线名称气泡背景颜色
@property(nonatomic, strong, nullable) UIColor *routeNamePopBgColor;

/// 副实例相关资源未自定义时是否使用主实例使用相同的自定义样式，默认不使用，绘制默认资源样式
@property(nonatomic, assign) BOOL extUseMainResource;

/// 副实例相关资源自定义
/// 罗盘
@property(nonatomic, strong, nullable) UIImage *compassImageExt;
/// 罗盘缩放scale，默认为1
@property(nonatomic, assign) float compassImageScaleExt;
/// 定位点
@property(nonatomic, strong, nullable) UIImage *locationImageExt;
/// 定位点缩放scale，默认为1
@property(nonatomic, assign) float locationImageScaleExt;
/// 终点
@property(nonatomic, strong, nullable) UIImage *endPointImageExt;
/// 终点缩放scale，默认为1
@property(nonatomic, assign) float endPointImageScaleExt;
/// 路线
@property(nonatomic, strong, nullable) UIImage *routeImageExt;
/// 已走过路线
@property(nonatomic, strong, nullable) UIImage *routePassedImageExt;
/// 路线宽度，默认15,范围5～30
@property(nonatomic, assign) NSUInteger routeWidthExt;
/// 路线名称字体大小
@property(nonatomic, assign) NSUInteger routeNameFontSizeExt;
/// 路线名称字体颜色
@property(nonatomic, strong, nullable) UIColor *routeNameFontColorExt;
/// 路线名称气泡字体大小
@property(nonatomic, assign) NSUInteger routeNamePopFontSizeExt;
/// 路线名称气泡颜色
@property(nonatomic, strong, nullable) UIColor *routeNamePopFontColorExt;
/// 路线名称气泡背景颜色
@property(nonatomic, strong, nullable) UIColor *routeNamePopBgColorExt;
@end
NS_ASSUME_NONNULL_END
