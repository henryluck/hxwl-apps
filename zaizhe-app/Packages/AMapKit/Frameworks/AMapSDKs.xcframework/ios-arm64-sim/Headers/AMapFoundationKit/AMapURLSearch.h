//
//  AMapURLSearch.h
//  AMapFoundation
//
//  Created by xiaoming han on 15/10/28.
//  Copyright © 2015年 Amap. All rights reserved.
//

#import <Foundation/Foundation.h>
#import "AMapURLSearchConfig.h"

///调起高德地图URL进行搜索，若是调起失败，可使用`+ (void)getLatestAMapApp;`方法获取最新版高德地图app.
///Set up the Gaode map URL for search. If the setup fails, you can use `+(void) getLatestAMapApp; `Method to obtain the latest version of Gaode Map app
@interface AMapURLSearch : NSObject

/**
 * @brief 打开高德地图AppStore页面
 * Open the Amap App Store page
 */
+ (void)getLatestAMapApp;

/**
 * @brief 调起高德地图app驾车导航.
 * Activate the Gaode Map app for driving navigation
 * @param config 配置参数.
 * Config configuration parameters
 * @return 是否成功.若为YES则成功调起，若为NO则无法调起.
 * Is it successful If it is YES, it will be successfully adjusted; if it is NO, it cannot be adjusted
 */
+ (BOOL)openAMapNavigation:(AMapNaviConfig *)config;

/**
 * @brief 调起高德地图app进行路径规划.
 * Activate the Amap app for path planning
 * @param config 配置参数.
 * Config configuration parameters
 * @return 是否成功.
 * Is it successful
 */
+ (BOOL)openAMapRouteSearch:(AMapRouteConfig *)config;

/**
 * @brief 调起高德地图app进行POI搜索.
 * Activate the Amap app for POI search
 * @param config 配置参数.
 * Config configuration parameters
 * @return 是否成功.
 * Is it successful
 */
+ (BOOL)openAMapPOISearch:(AMapPOIConfig *)config;

@end
