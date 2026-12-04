//
//  BMKBackgroundRoadNetView.h
//  MapComponent
//
//  Created by zhaoxiangru on 2024/2/29.
//  Copyright © 2024 Baidu. All rights reserved.
//

#import <QuartzCore/QuartzCore.h>
#import "BMKMapStatus.h"
@class BMKMapView;
NS_ASSUME_NONNULL_BEGIN

@interface BMKBackgroundRoadNetView : UIView
/// 关联源地图，用于同步数据
@property (nonatomic, weak, nullable) BMKMapView *mapview;
/// 设置路网背景颜色
//@property (nonatomic, strong) UIColor *roadNetBackColor;
/// 是否绘制路网，默认YES
@property (nonatomic, assign) BOOL needDrawRoadNet;
/// 设置路网颜色
@property (nonatomic, strong) UIColor *roadNetColor;
/// 是否绘制路况，默认NO,需配合设置关联mapview的trafficEnabled属性为YES，否则不生效
@property (nonatomic, assign) BOOL needDrawRoadTraffic;
/// 设置路线路况颜色数组,count必须为5，默认按顺序为未知:#0000FF88 畅通：#50D27D88 缓行：#FFD04688 拥挤：#E7211000 严重拥堵：#B4170A00
@property (nonatomic, strong) NSArray<UIColor *> *roadTrafficColor;
/// 是否绘制路名，默认NO
@property (nonatomic, assign) BOOL needDrawRoadName;
/// 路名字体，默认[UIFont systemFontOfSize:10]
@property (nonatomic, strong) UIFont *roadNameFont;
/// 路名颜色，默认 blackColor
@property (nonatomic, strong) UIColor *roadNameTextColor;
/// 路名描边颜色，默认 whiteColor
@property (nonatomic, strong) UIColor *roadNameStrokeColor;
/// 路名描边宽度，默认 1.0
@property (nonatomic, assign) CGFloat roadNameStrokeWidth;

/// 渲染路网
- (void)renderWithMapStatus:(BMKMapStatus *)mapstatus enable3D:(BOOL)enable3D fitScale:(CGFloat)fitScale mapScreenExtOffset:(CGPoint)mapScreenExtOffset;
@end

NS_ASSUME_NONNULL_END
