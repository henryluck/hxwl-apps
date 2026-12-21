//
//  MAMapURLSearchConfig.h
//  MAMapKitNew
//
//  Created by xiaoming han on 15/5/25.
//  Copyright (c) 2015年 xiaoming han. All rights reserved.
//

#import <Foundation/Foundation.h>
#import <CoreLocation/CoreLocation.h>
#import "AMapURLSearchType.h"

///导航配置信息
///Navigation configuration information
@interface AMapNaviConfig : NSObject

///应用返回的Scheme
///Scheme used to return to the app
@property (nonatomic, copy) NSString *appScheme;

///应用名称
///Application name
@property (nonatomic, copy) NSString *appName;

///终点
///Destination
@property (nonatomic, assign) CLLocationCoordinate2D destination;

///导航策略
///Navigation strategy
@property (nonatomic, assign) AMapDrivingStrategy strategy;

@end

#pragma mark - 

///路径搜索配置信息
///Route search configuration information
@interface AMapRouteConfig : NSObject

///应用返回的Scheme
///Scheme used to return to the app
@property (nonatomic, copy) NSString *appScheme;

///应用名称
///Application name
@property (nonatomic, copy) NSString *appName;

///起点坐标
///Start coordinate
@property (nonatomic, assign) CLLocationCoordinate2D startCoordinate;

///终点坐标
///Destination coordinate
@property (nonatomic, assign) CLLocationCoordinate2D destinationCoordinate;

///驾车策略
///Driving strategy
@property (nonatomic, assign) AMapDrivingStrategy drivingStrategy;

///公交策略
///Transit strategy
@property (nonatomic, assign) AMapTransitStrategy transitStrategy;

///路径规划类型
///Route planning type
@property (nonatomic, assign) AMapRouteSearchType routeType;

@end

#pragma mark -

///POI搜索配置信息
///POI search configuration information
@interface AMapPOIConfig : NSObject

///应用返回的Scheme
///Scheme used to return to the app
@property (nonatomic, copy) NSString *appScheme;

///应用名称
///Application name
@property (nonatomic, copy) NSString *appName;

///搜索关键字
///Search keywords
@property (nonatomic, copy) NSString *keywords;

///左上角坐标
///Top-left coordinate
@property (nonatomic, assign) CLLocationCoordinate2D leftTopCoordinate;

///右下角坐标
///Bottom-right coordinate
@property (nonatomic, assign) CLLocationCoordinate2D rightBottomCoordinate;

@end

