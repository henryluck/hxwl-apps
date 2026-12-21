//
//  AMapSearchAPI.h
//  AMapSearchKit
//
//  Created by xiaoming han on 15/7/22.
//  Copyright (c) 2015年 Amap. All rights reserved.
//

#import <Foundation/Foundation.h>
#import "AMapSearchObjV1.h"
#import "AMapSearchObj.h"
#import "AMapCommonObj.h"
#import <AMapFoundationKit/AMapServices.h>

@protocol AMapSearchDelegate;

///搜索结果语言
/// Search result language
#define AMapSearchLanguageZhCN @"zh-Hans" ///< 中文
// Simplified Chinese
#define AMapSearchLanguageEn @"en" ///< 英文
// English

///搜索类
/// Search class
@interface AMapSearchAPI : NSObject

///实现了 AMapSearchDelegate 协议的类指针。
/// Class pointer implementing the AMapSearchDelegate protocol.
@property (nonatomic, weak) id<AMapSearchDelegate> delegate;

///查询超时时间，单位秒，默认为20秒。
/// Query timeout in seconds, default is 20 seconds.
@property (nonatomic, assign) NSInteger timeout;

// 注意：在使用地图功能前，请通过 [AMapServices sharedServices].regionLanguageType 来设置语言类型 (since 11.2.000)
// Note: Before using map functionality, set the language type through [AMapServices sharedServices].regionLanguageType (since 11.2.000)
///查询结果返回语言, 默认为中文。
/// Result language for search results, default is Chinese.
//@property (nonatomic, copy) NSString *language;

///自定义参数
/// Custom parameters
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *customParams;

/**
 * @brief AMapSearch的初始化函数。
 * @brief Initialization function for AMapSearch.
 * 初始化之前请正确设置key，否则将无法正常使用搜索服务.
 * Initialize the key before calling, otherwise the search service will not work properly.
 * @return AMapSearch类对象实例
 * @return AMapSearch class instance.
 */
- (instancetype)init;

/**
 * @brief 取消所有未回调的请求，触发错误回调。
 * @brief Cancel all pending requests; this triggers error callbacks.
 */
- (void)cancelAllRequests;

#pragma mark - Privacy 隐私合规
/**
 * @brief 更新App是否显示隐私弹窗的状态，隐私弹窗是否包含高德SDK隐私协议内容的状态. since 8.1.0
 * @brief Update whether the app displays the privacy popup and whether the popup includes AMap SDK privacy agreement content. Since 8.1.0.
 * @param showStatus 隐私弹窗状态
 * @param showStatus Privacy popup show status.
 * @param containStatus 包含高德SDK隐私协议状态
 * @param containStatus Whether the popup contains the AMap SDK privacy agreement.
 */
+ (void)updatePrivacyShow:(AMapPrivacyShowStatus)showStatus privacyInfo:(AMapPrivacyInfoStatus)containStatus;
/**
* @brief 更新用户授权高德SDK隐私协议状态. since 8.1.0
* @brief Update user authorization status for the AMap SDK privacy agreement. Since 8.1.0.
* @param agreeStatus 用户授权高德SDK隐私协议状态
* @param agreeStatus User authorization status for the AMap SDK privacy agreement.
*/
+ (void)updatePrivacyAgree:(AMapPrivacyAgreeStatus)agreeStatus;


#pragma mark - 搜索服务接口

/**
 * @brief POI ID查询接口
 * @brief POI ID search interface.
 * @param request 查询选项。具体属性字段请参考 AMapPOIIDSearchRequest 类。
 * @param request Search options. See AMapPOIIDSearchRequest for available fields.
 */
- (void)AMapPOIIDSearch:(AMapPOIIDSearchRequest *)request;

/**
 * @brief POI 视觉图片搜索接口
 * @brief POI visual image search interface.
 * @param request 查询选项。具体属性字段请参考 AMapVisualSearchRequest 类。
 * @param request Search options. See AMapVisualSearchRequest for available fields.
 */
- (void)AMapPOIPicVisualSearch:(AMapVisualSearchRequest *)request;

/**
 * @brief POI 关键字查询接口
 * @brief POI keyword search interface.
 * @param request 查询选项。具体属性字段请参考 AMapPOIKeywordsSearchRequest 类。
 * @param request Search options. See AMapPOIKeywordsSearchRequest for available fields.
 */
- (void)AMapPOIKeywordsSearch:(AMapPOIKeywordsSearchRequest *)request;

/**
 * @brief POI 周边查询接口
 * @brief POI nearby search interface.
 * @param request 查询选项。具体属性字段请参考 AMapPOIAroundSearchRequest 类。
 * @param request Search options. See AMapPOIAroundSearchRequest for available fields.
 */
- (void)AMapPOIAroundSearch:(AMapPOIAroundSearchRequest *)request;

/**
 * @brief POI 多边形查询接口
 * @brief POI polygon search interface.
 * @param request 查询选项。具体属性字段请参考 AMapPOIPolygonSearchRequest 类。
 * @param request Search options. See AMapPOIPolygonSearchRequest for available fields.
 */
- (void)AMapPOIPolygonSearch:(AMapPOIPolygonSearchRequest *)request;

#pragma mark - 搜索服务接口V1（API版本V3）
// Search service interface V1 (API version V3)

/**
 * @brief POI ID查询接口
 * @brief POI ID search interface (V1).
 * @param request 查询选项。具体属性字段请参考 AMapPOIIDSearchRequestV1 类。
 * @param request Search options. See AMapPOIIDSearchRequestV1 for available fields.
 */
- (void)AMapPOIIDSearchV1:(AMapPOIIDSearchRequestV1 *)request;

/**
 * @brief POI 关键字查询接口
 * @brief POI keyword search interface (V1).
 * @param request 查询选项。具体属性字段请参考 AMapPOIKeywordsSearchRequestV1 类。
 * @param request Search options. See AMapPOIKeywordsSearchRequestV1 for available fields.
 */
- (void)AMapPOIKeywordsSearchV1:(AMapPOIKeywordsSearchRequestV1 *)request;

/**
 * @brief POI 周边查询接口
 * @brief POI nearby search interface (V1).
 * @param request 查询选项。具体属性字段请参考 AMapPOIAroundSearchRequestV1 类。
 * @param request Search options. See AMapPOIAroundSearchRequestV1 for available fields.
 */
- (void)AMapPOIAroundSearchV1:(AMapPOIAroundSearchRequestV1 *)request;

/**
 * @brief POI 多边形查询接口
 * @brief POI polygon search interface (V1).
 * @param request 查询选项。具体属性字段请参考 AMapPOIPolygonSearchRequestV1 类。
 * @param request Search options. See AMapPOIPolygonSearchRequestV1 for available fields.
 */
- (void)AMapPOIPolygonSearchV1:(AMapPOIPolygonSearchRequestV1 *)request;

/**
 * @brief 沿途查询接口 (v4.3.0)
 * @brief Route POI search interface (v4.3.0).
 * @param request 查询选项。具体属性字段请参考 AMapRoutePOISearchRequest 类。
 * @param request Search options. See AMapRoutePOISearchRequest for available fields.
 */
- (void)AMapRoutePOISearch:(AMapRoutePOISearchRequest *)request;

/**
 * @brief 地址编码查询接口
 * @brief Geocode search interface.
 * @param request 查询选项。具体属性字段请参考 AMapGeocodeSearchRequest 类。
 * @param request Search options. See AMapGeocodeSearchRequest for available fields.
 */
- (void)AMapGeocodeSearch:(AMapGeocodeSearchRequest *)request;

/**
 * @brief 逆地址编码查询接口
 * @brief Reverse geocode search interface.
 * @param request 查询选项。具体属性字段请参考 AMapReGeocodeSearchRequest 类。
 * @param request Search options. See AMapReGeocodeSearchRequest for available fields.
 */
- (void)AMapReGoecodeSearch:(AMapReGeocodeSearchRequest *)request;

/**
 * @brief 输入提示查询接口
 * @brief Input tips search interface.
 * @param request 查询选项。具体属性字段请参考 AMapInputTipsSearchRequest 类。
 * @param request Search options. See AMapInputTipsSearchRequest for available fields.
 */
- (void)AMapInputTipsSearch:(AMapInputTipsSearchRequest *)request;

/**
 * @brief 公交站点查询接口
 * @brief Bus stop search interface.
 * @param request 查询选项。具体属性字段请参考 AMapBusStopSearchRequest 类。
 * @param request Search options. See AMapBusStopSearchRequest for available fields.
 */
- (void)AMapBusStopSearch:(AMapBusStopSearchRequest *)request;

/**
 * @brief 公交线路关键字查询
 * @brief Bus line keyword search.
 * @param request 查询选项。具体属性字段请参考 AMapBusLineIDSearchRequest 类。
 * @param request Search options. See AMapBusLineIDSearchRequest for available fields.
 */
- (void)AMapBusLineIDSearch:(AMapBusLineIDSearchRequest *)request;

/**
 * @brief 公交线路关键字查询
 * @brief Bus line keyword search.
 * @param request 查询选项。具体属性字段请参考 AMapBusLineNameSearchRequest 类。
 * @param request Search options. See AMapBusLineNameSearchRequest for available fields.
 */
- (void)AMapBusLineNameSearch:(AMapBusLineNameSearchRequest *)request;

/**
 * @brief 行政区域查询接口
 * @brief Administrative district search interface.
 * @param request 查询选项。具体属性字段请参考 AMapDistrictSearchRequest 类。
 * @param request Search options. See AMapDistrictSearchRequest for available fields.
 */
- (void)AMapDistrictSearch:(AMapDistrictSearchRequest *)request;

/**
 * @brief 驾车路径规划1.0查询接口
 * @brief Driving route planning 1.0 search interface.
 * @param request 查询选项。具体属性字段请参考 AMapDrivingRouteSearchRequest 类。
 * @param request Search options. See AMapDrivingRouteSearchRequest for available fields.
 */
- (void)AMapDrivingRouteSearch:(AMapDrivingRouteSearchRequest *)request;

/**
 * @brief 驾车路径规划V2.0查询接口
 * @brief Driving route planning V2.0 search interface.
 * @param request 查询选项。具体属性字段请参考 AMapDrivingCalRouteSearchRequest 类。
 * @param request Search options. See AMapDrivingCalRouteSearchRequest for available fields.
 */
- (void)AMapDrivingV2RouteSearch:(AMapDrivingCalRouteSearchRequest *)request;

/**
 * @brief 步行路径规划查询接口
 * @brief Walking route planning search interface.
 * @param request 查询选项。具体属性字段请参考 AMapWalkingRouteSearchRequest 类。
 * @param request Search options. See AMapWalkingRouteSearchRequest for available fields.
 */
- (void)AMapWalkingRouteSearch:(AMapWalkingRouteSearchRequest *)request;

/**
 * @brief 公交路径规划查询接口
 * @brief Transit route planning search interface.
 * @param request 查询选项。具体属性字段请参考 AMapTransitRouteSearchRequest 类。
 * @param request Search options. See AMapTransitRouteSearchRequest for available fields.
 */
- (void)AMapTransitRouteSearch:(AMapTransitRouteSearchRequest *)request;

/**
 * @brief 骑行路径规划查询接口 (since 4.3.0)
 * @brief Riding route planning search interface (since 4.3.0).
 * @param request 查询选项。具体属性字段请参考 AMapRidingRouteSearchRequest 类。
 * @param request Search options. See AMapRidingRouteSearchRequest for available fields.
 */
- (void)AMapRidingRouteSearch:(AMapRidingRouteSearchRequest *)request;

/**
 * @brief 货车路径规划查询接口 （since 6.1.0）
 * @brief Truck route planning search interface (since 6.1.0).
 * @param request 查询选项。具体属性字段请参考 AMapTruckRouteSearchRequest 类。
 * @param request Search options. See AMapTruckRouteSearchRequest for available fields.
 */
- (void)AMapTruckRouteSearch:(AMapTruckRouteSearchRequest *)request;

/**
 * @brief 未来路线规划查询接口 （since 6.9.0）
 * @brief Future route planning search interface (since 6.9.0).
 * @param request 查询选项。具体属性字段请参考 AMapTruckRouteSearchRequest 类。
 * @param request Search options. See AMapFutureRouteSearchRequest for available fields.
 */
- (void)AMapFutureRouteSearch:(AMapFutureRouteSearchRequest *)request;

/**
 * @brief 天气查询接口
 * @brief Weather search interface.
 * @param request 查询选项。具体属性字段请参考 AMapWeatherSearchRequest 类。
 * @param request Search options. See AMapWeatherSearchRequest for available fields.
 */
- (void)AMapWeatherSearch:(AMapWeatherSearchRequest *)request;

/**
 * @brief 距离查询（since 6.1.0）
 * @brief Distance search interface (since 6.1.0).
 * @param request 查询选项。具体属性字段请参考 AMapDistanceSearchRequest 类。
 * @param request Search options. See AMapDistanceSearchRequest for available fields.
 */
- (void)AMapDistanceSearch:(AMapDistanceSearchRequest *)request;

- (void)AMapChargeStationSearch:(AMapChargeStationSearchRequest *)request;
#pragma mark - 附近搜索相关
// Nearby search related

/**
 * @brief 附近搜索查询接口
 * @param request 查询选项。具体属性字段请参考 AMapNearbySearchRequest 类。
 */
- (void)AMapNearbySearch:(AMapNearbySearchRequest *)request __attribute__((deprecated("已废弃, from 7.4.0，该功能不再支持")));

#pragma mark - 企业地图搜索相关
// Enterprise map search related

/**
 * @brief 企业地图周边查询接口
 * @param request 查询选项。具体属性字段请参考 AMapCloudPOIAroundSearchRequest 类。
 */
- (void)AMapCloudPOIAroundSearch:(AMapCloudPOIAroundSearchRequest *)request;

/**
 * @brief 企业地图polygon区域查询接口
 * @param request 查询选项。具体属性字段请参考 AMapCloudPOIPolygonSearchRequest 类。
 */
- (void)AMapCloudPOIPolygonSearch:(AMapCloudPOIPolygonSearchRequest *)request;

/**
 * @brief 企业地图ID查询接口
 * @param request 查询选项。具体属性字段请参考 AMapCloudPOIIDSearchRequest 类。
 */
- (void)AMapCloudPOIIDSearch:(AMapCloudPOIIDSearchRequest *)request;

/**
 * @brief 企业地图本地查询接口
 * @param request 查询选项。具体属性字段请参考 AMapCloudPOILocalSearchRequest 类。
 */
- (void)AMapCloudPOILocalSearch:(AMapCloudPOILocalSearchRequest *)request;

#pragma mark - 短串分享相关
// Short link sharing related

/**
 * @brief 位置短串分享接口
 * @brief Location short link sharing interface
 * @param request 查询选项。具体属性字段请参考 AMapLocationShareSearchRequest 类。
 * @param request Query options. Refer to AMapLocationShareSearchRequest for specific fields.
 */
- (void)AMapLocationShareSearch:(AMapLocationShareSearchRequest *)request;

/**
 * @brief 兴趣点短串分享接口
 * @brief POI short link sharing interface
 * @param request 查询选项。具体属性字段请参考 AMapPOIShareSearchRequest 类。
 * @param request Query options. Refer to AMapPOIShareSearchRequest for specific fields.
 */
- (void)AMapPOIShareSearch:(AMapPOIShareSearchRequest *)request;

/**
 * @brief 路线规划短串分享接口
 * @brief Route planning short link sharing interface
 * @param request 查询选项。具体属性字段请参考 AMapRouteShareSearchRequest 类。
 * @param request Query options. Refer to AMapRouteShareSearchRequest for specific fields.
 */
- (void)AMapRouteShareSearch:(AMapRouteShareSearchRequest *)request;

/**
 * @brief 导航短串分享接口
 * @brief Navigation short link sharing interface
 * @param request 查询选项。具体属性字段请参考 AMapNavigationShareSearchRequest 类。
 * @param request Query options. Refer to AMapNavigationShareSearchRequest for specific fields.
 */
- (void)AMapNavigationShareSearch:(AMapNavigationShareSearchRequest *)request;

@end

#pragma mark - AMapSearchDelegate

///AMapSearchDelegate协议, 定义了搜索结果的回调方法，发生错误时的错误回调方法。
///AMapSearchDelegate protocol defines callbacks for search results and error handling.
@protocol AMapSearchDelegate<NSObject>
@optional

/**
 * @brief 当请求发生错误时，会调用代理的此方法.
 * @brief This method is called when a request fails.
 * @param request 发生错误的请求.
 * @param request The request that failed.
 * @param error   返回的错误.
 * @param error   The returned error.
 */
- (void)AMapSearchRequest:(id)request didFailWithError:(NSError *)error;

/**
 * @brief POI查询回调函数
 * @brief POI search callback.
 * @param request  发起的请求，具体字段参考 AMapPOISearchBaseRequest 及其子类。
 * @param request  The request that was sent. See AMapPOISearchBaseRequest and subclasses.
 * @param response 响应结果，具体字段参考 AMapPOISearchResponse 。
 * @param response The response result. See AMapPOISearchResponse.
 */
- (void)onPOISearchDone:(AMapPOISearchBaseRequest *)request response:(AMapPOISearchResponse *)response;

/**
 * @brief POI查询回调函数
 * @brief POI search callback.
 * @param request  发起的请求，具体字段参考 AMapPOISearchBaseRequestV1 及其子类。
 * @param request  The request that was sent. See AMapPOISearchBaseRequestV1 and subclasses.
 * @param response 响应结果，具体字段参考 AMapPOISearchResponse 。
 * @param response The response result. See AMapPOISearchResponseV1.
 */
- (void)onPOISearchDoneV1:(AMapPOISearchBaseRequestV1 *)request response:(AMapPOISearchResponseV1 *)response;
/**
 * @brief 视觉图片搜索回调函数
 * @brief Visual image search callback.
 * @param request  发起的请求，具体字段参考 AMapVisualSearchRequest  。
 * @param request  The request that was sent. See AMapVisualSearchRequest.
 * @param response 响应结果，具体字段参考 AMapVisualSearchResponse 。
 * @param response The response result. See AMapVisualSearchResponse.
 */
- (void)onVisualSearchDone:(AMapVisualSearchRequest *)request response:(AMapVisualSearchResponse *)response;

/**
 * @brief 沿途查询回调函数 (since v4.3.0)
 * @brief Route POI search callback (since v4.3.0).
 * @param request  发起的请求，具体字段参考 AMapRoutePOISearchRequest 及其子类。
 * @param request  The request that was sent. See AMapRoutePOISearchRequest and subclasses.
 * @param response 响应结果，具体字段参考 AMapRoutePOISearchResponse 。
 * @param response The response result. See AMapRoutePOISearchResponse.
 */
- (void)onRoutePOISearchDone:(AMapRoutePOISearchRequest *)request response:(AMapRoutePOISearchResponse *)response;

/**
 * @brief 地理编码查询回调函数
 * @brief Geocode search callback.
 * @param request  发起的请求，具体字段参考 AMapGeocodeSearchRequest  。
 * @param request  The request that was sent. See AMapGeocodeSearchRequest.
 * @param response 响应结果，具体字段参考 AMapGeocodeSearchResponse  。
 * @param response The response result. See AMapGeocodeSearchResponse.
 */
- (void)onGeocodeSearchDone:(AMapGeocodeSearchRequest *)request response:(AMapGeocodeSearchResponse *)response;

/**
 * @brief 逆地理编码查询回调函数
 * @brief Reverse geocode search callback.
 * @param request  发起的请求，具体字段参考 AMapReGeocodeSearchRequest  。
 * @param request  The request that was sent. See AMapReGeocodeSearchRequest.
 * @param response 响应结果，具体字段参考 AMapReGeocodeSearchResponse  。
 * @param response The response result. See AMapReGeocodeSearchResponse.
 */
- (void)onReGeocodeSearchDone:(AMapReGeocodeSearchRequest *)request response:(AMapReGeocodeSearchResponse *)response;

/**
 * @brief 输入提示查询回调函数
 * @brief Input tips search callback.
 * @param request  发起的请求，具体字段参考 AMapInputTipsSearchRequest  。
 * @param request  The request that was sent. See AMapInputTipsSearchRequest.
 * @param response 响应结果，具体字段参考 AMapInputTipsSearchResponse  。
 * @param response The response result. See AMapInputTipsSearchResponse.
 */
- (void)onInputTipsSearchDone:(AMapInputTipsSearchRequest *)request response:(AMapInputTipsSearchResponse *)response;

/**
 * @brief 公交站查询回调函数
 * @brief Bus stop search callback.
 * @param request  发起的请求，具体字段参考 AMapBusStopSearchRequest  。
 * @param request  The request that was sent. See AMapBusStopSearchRequest.
 * @param response 响应结果，具体字段参考 AMapBusStopSearchResponse  。
 * @param response The response result. See AMapBusStopSearchResponse.
 */
- (void)onBusStopSearchDone:(AMapBusStopSearchRequest *)request response:(AMapBusStopSearchResponse *)response;

/**
 * @brief 公交线路关键字查询回调
 * @brief Bus line keyword search callback.
 * @param request  发起的请求，具体字段参考 AMapBusLineSearchRequest  。
 * @param request  The request that was sent. See AMapBusLineSearchRequest.
 * @param response 响应结果，具体字段参考 AMapBusLineSearchResponse  。
 * @param response The response result. See AMapBusLineSearchResponse.
 */
- (void)onBusLineSearchDone:(AMapBusLineBaseSearchRequest *)request response:(AMapBusLineSearchResponse *)response;

/**
 * @brief 行政区域查询回调函数
 * @brief District search callback.
 * @param request  发起的请求，具体字段参考 AMapDistrictSearchRequest  。
 * @param request  The request that was sent. See AMapDistrictSearchRequest.
 * @param response 响应结果，具体字段参考 AMapDistrictSearchResponse  。
 * @param response The response result. See AMapDistrictSearchResponse.
 */
- (void)onDistrictSearchDone:(AMapDistrictSearchRequest *)request response:(AMapDistrictSearchResponse *)response;

/**
 * @brief 路径规划查询回调
 * @brief Route planning search callback.
 * @param request  发起的请求，具体字段参考 AMapRouteSearchBaseRequest 及其子类。
 * @param request  The request that was sent. See AMapRouteSearchBaseRequest and subclasses.
 * @param response 响应结果，具体字段参考 AMapRouteSearchResponse  。
 * @param response The response result. See AMapRouteSearchResponse.
 */
- (void)onRouteSearchDone:(AMapRouteSearchBaseRequest *)request response:(AMapRouteSearchResponse *)response;

/**
 * @brief 未来路径规划查询回调 since 6.9.0
 * @brief Future route planning search callback since 6.9.0.
 * @param request  发起的请求，具体字段参考 AMapRouteSearchBaseRequest 及其子类。
 * @param request  The request that was sent. See AMapRouteSearchBaseRequest and subclasses.
 * @param response 响应结果，具体字段参考 AMapRouteSearchResponse  。
 * @param response The response result. See AMapFutureRouteSearchResponse.
 */
- (void)onFutureRouteSearchDone:(AMapRouteSearchBaseRequest *)request response:(AMapFutureRouteSearchResponse *)response;

/**
 * @brief 距离查询回调
 * @brief Distance search callback.
 * @param request  发起的请求，具体字段参考 AMapDistanceSearchRequest 及其子类。
 * @param request  The request that was sent. See AMapDistanceSearchRequest and subclasses.
 * @param response 响应结果，具体字段参考 AMapDistanceSearchResponse  。
 * @param response The response result. See AMapDistanceSearchResponse.
 */
- (void)onDistanceSearchDone:(AMapDistanceSearchRequest *)request response:(AMapDistanceSearchResponse *)response;

/**
 * @brief 天气查询回调
 * @brief Weather search callback.
 * @param request  发起的请求，具体字段参考 AMapWeatherSearchRequest  。
 * @param request  The request that was sent. See AMapWeatherSearchRequest.
 * @param response 响应结果，具体字段参考 AMapWeatherSearchResponse  。
 * @param response The response result. See AMapWeatherSearchResponse.
 */
- (void)onWeatherSearchDone:(AMapWeatherSearchRequest *)request response:(AMapWeatherSearchResponse *)response;

#pragma mark - 附近搜索回调
// Nearby search callbacks

/**
 * @brief 附近搜索回调
 * @brief Nearby search callback.
 * @param request  发起的请求，具体字段参考 AMapNearbySearchRequest  。
 * @param request  The request that was sent. See AMapNearbySearchRequest.
 * @param response 响应结果，具体字段参考 AMapNearbySearchResponse  。
 * @param response The response result. See AMapNearbySearchResponse.
 */
- (void)onNearbySearchDone:(AMapNearbySearchRequest *)request response:(AMapNearbySearchResponse *)response;

#pragma mark - 企业地图搜索回调
// Enterprise map search callbacks

/**
 * @brief  企业地图查询回调函数
 * @brief Enterprise map search callback.
 * @param request 发起的请求，具体字段参考 AMapCloudSearchBaseRequest  。
 * @param request The request that was sent. See AMapCloudSearchBaseRequest.
 * @param response 响应结果，具体字段参考 AMapCloudPOISearchResponse  。
 * @param response The response result. See AMapCloudPOISearchResponse.
 */
- (void)onCloudSearchDone:(AMapCloudSearchBaseRequest *)request response:(AMapCloudPOISearchResponse *)response;

#pragma mark - 短串分享搜索回调
// Short link sharing search callbacks

/**
 * @brief 短串分享搜索回调
 * @brief Short link sharing search callback.
 * @param request  发起的请求
 * @param request  The request that was sent.
 * @param response 相应结果，具体字段参考 AMapShareSearchResponse。
 * @param response The response result. See AMapShareSearchResponse.
 */
- (void)onShareSearchDone:(AMapShareSearchBaseRequest *)request response:(AMapShareSearchResponse *)response;

#pragma mark - 车机充电站搜索回调
// In-car charging station search callbacks

/**
 * @brief 车机充电站搜索回调
 * @brief In-car charging station search callback.
 * @param request  发起的请求
 * @param request  The request that was sent.
 * @param response 相应结果，具体字段参考 AMapShareSearchResponse。
 * @param response The response result. See AMapChargeStationSearchResponse.
 */
- (void)onChargeStationSearchDone:(AMapChargeStationSearchRequest *)request response:(AMapChargeStationSearchResponse *)response;
@end
