//
//  AMapNaviEleBikeDataRepresentable.h
//  AMapNaviKit
//
//  Created by menglong on 2022/1/12.
//  Copyright © 2022 Amap. All rights reserved.
//

#import "AMapNaviCommonObj.h"

NS_ASSUME_NONNULL_BEGIN

@class AMapNaviInfo;
@class AMapNaviRoute;
@class AMapNaviLocation;
@class AMapNaviStatisticsInfo;
@class AMapNaviEleBikeManager;
@class AMapNaviRoadShadeResult;

/**
 * @brief AMapNaviEleBikeDataRepresentable协议.实例对象可以通过实现该协议,并将其通过 AMapNaviEleBikeManager 的addDataRepresentative:方法进行注册,便可获取导航过程中的导航数据更新.
 * AMapNaviEleBikeDataRepresentable protocol. Instance objects can obtain navigation data updates during the navigation process by implementing this protocol and registering it through the addDataRepresentative: method of AMapNaviEleBikeManager.
 * 可以根据不同需求,选取使用特定的数据进行导航界面自定义.
 * Can customize the navigation interface by selecting specific data according to different needs.
 * AMapNaviRideView 即通过该协议实现导航过程展示.也可以依据导航数据的更新进行其他的逻辑处理.
 * AMapNaviRideView displays the navigation process through this protocol. It can also perform other logical processing based on updates to the navigation data.
 */
@protocol AMapNaviEleBikeDataRepresentable <NSObject>

@optional

/**
 * @brief 导航模式更新回调
 * Navigation mode update callback
 * @param eleBikeManager 电动车骑行导航管理类
 * E-bike riding navigation management class
 * @param naviMode 导航模式,参考 AMapNaviMode 值
 * Navigation mode, refer to AMapNaviMode value
 */
- (void)rideManager:(AMapNaviEleBikeManager *)eleBikeManager updateNaviMode:(AMapNaviMode)naviMode;

/**
 * @brief 路径ID更新回调. 注意：请不要在此回调中调用 -selectNaviRouteWithRouteID: 接口，否则会出现死循环调用.
 * Route ID update callback. Note: Do not call the -selectNaviRouteWithRouteID: interface in this callback, otherwise it will cause an infinite loop call
 * @param eleBikeManager 电动车骑行导航管理类
 * E-bike riding navigation management class
 * @param naviRouteID 导航路径ID
 * Navigation path ID
 */
- (void)rideManager:(AMapNaviEleBikeManager *)eleBikeManager updateNaviRouteID:(NSInteger)naviRouteID;

/**
 * @brief 路径信息更新回调. 注意：请不要在此回调中调用 -selectNaviRouteWithRouteID: 接口，否则会出现死循环调用.
 * Route information update callback. Note: Do not call the -selectNaviRouteWithRouteID: interface in this callback, otherwise it will cause an infinite loop call
 * @param eleBikeManager 电动车骑行导航管理类
 * E-bike riding navigation management class
 * @param naviRoute 路径信息,参考 AMapNaviRoute 类
 * Path information, refer to AMapNaviRoute class
 */
- (void)rideManager:(AMapNaviEleBikeManager *)eleBikeManager updateNaviRoute:(nullable AMapNaviRoute *)naviRoute;

/**
 * @brief 导航信息更新回调
 * Navigation information update callback
 * @param eleBikeManager 电动车骑行导航管理类
 * E-bike riding navigation management class
 * @param naviInfo 导航信息,参考 AMapNaviInfo 类
 * Navigation information, refer to AMapNaviInfo class
 */
- (void)rideManager:(AMapNaviEleBikeManager *)eleBikeManager updateNaviInfo:(nullable AMapNaviInfo *)naviInfo;

/**
 * @brief 自车位置更新回调
 * Vehicle position update callback
 * @param eleBikeManager 电动车骑行导航管理类
 * E-bike riding navigation management class
 * @param naviLocation 自车位置信息,参考 AMapNaviLocation 类
 * Vehicle position information, refer to AMapNaviLocation class
 */
- (void)rideManager:(AMapNaviEleBikeManager *)eleBikeManager updateNaviLocation:(nullable AMapNaviLocation *)naviLocation;

/**
 * @brief 车道级导航状态变化回调
 * Lane-level navigation state update callback
 * @param eleBikeManager 电动车骑行导航管理类
 * E-bike riding navigation manager
 * @param isLanenavi YES 表示进入车道级导航, NO 表示退出车道级导航
 * YES means lane-level navigation is active, NO means lane-level navigation is inactive
 */
- (void)rideManager:(AMapNaviEleBikeManager *)eleBikeManager onLanenavi:(BOOL)isLanenavi;

/**
 * @brief 林荫路请求结果回调
 * Road shade request result callback
 * @param eleBikeManager 电动车骑行导航管理类
 * E-bike riding navigation manager
 * @param result 林荫路请求结果,参考 AMapNaviRoadShadeResult 类
 * Road shade request result, refer to AMapNaviRoadShadeResult class
 */
- (void)rideManager:(AMapNaviEleBikeManager *)eleBikeManager onRoadShadeResult:(AMapNaviRoadShadeResult *)result;

@end

NS_ASSUME_NONNULL_END
