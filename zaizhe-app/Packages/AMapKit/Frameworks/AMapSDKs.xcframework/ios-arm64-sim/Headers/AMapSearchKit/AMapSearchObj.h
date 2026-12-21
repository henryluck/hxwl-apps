//
//  AMapSearchObj.h
//  AMapSearchKit
//
//  Created by xiaoming han on 15/7/22.
//  Copyright (c) 2015年 Amap. All rights reserved.
//

/* 该文件定义了搜索请求和返回对象。*/
/* This file defines search request and response objects. */

#import <Foundation/Foundation.h>
#import "AMapCommonObj.h"

///沿途搜索类型
/// Route POI search types
typedef NS_ENUM(NSInteger, AMapRoutePOISearchType)
{
    AMapRoutePOISearchTypeGasStation         = 0,   ///< 加油站
                                            ///< Gas station
    AMapRoutePOISearchTypeMaintenanceStation = 1,   ///< 维修站
                                            ///< Maintenance station
    AMapRoutePOISearchTypeATM                = 2,   ///< ATM
                                            ///< ATM
    AMapRoutePOISearchTypeToilet             = 3,   ///< 厕所
                                            ///< Toilet
    AMapRoutePOISearchTypeGasAirStation      = 4,   ///< 加气站
                                            ///< Gas refill station
    AMapRoutePOISearchTypeParkStation        = 5,   ///< 服务区
                                            ///< Service area
    AMapRoutePOISearchTypeChargingPile       = 6,   ///< 充电桩
                                            ///< Charging pile
    AMapRoutePOISearchTypeFood               = 7,   ///< 美食
                                            ///< Food
    AMapRoutePOISearchTypeHotel              = 8,   ///< 酒店
                                            ///< Hotel
};

///天气查询类型
/// Weather query types
typedef NS_ENUM(NSInteger, AMapWeatherType)
{
    AMapWeatherTypeLive = 1,    ///< 实时
                                            ///< Live (current)
    AMapWeatherTypeForecast     ///< 预报
                                            ///< Forecast
};

///企业地图搜索结果排序
/// Cloud map search result sort order
typedef NS_ENUM(NSInteger, AMapCloudSortType)
{
    AMapCloudSortTypeDESC      = 0, ///< 降序
                                            ///< Descending
    AMapCloudSortTypeASC       = 1  ///< 升序
                                            ///< Ascending
};

///附近搜索距离类型
/// Nearby search distance type
typedef NS_ENUM(NSInteger, AMapNearbySearchType)
{
    AMapNearbySearchTypeLiner   = 0, ///< 直线距离
                                            ///< Straight-line distance
    AMapNearbySearchTypeDriving = 1, ///< 驾车行驶距离
                                            ///< Driving distance
};

///货车类型
/// Truck size types
typedef NS_ENUM(NSInteger, AMapTruckSizeType)
{
    AMapTruckSizeTypeMini   = 1, ///< 微型车
                                            ///< Mini truck
    AMapTruckSizeTypeLight  = 2, ///< 轻型车
                                            ///< Light truck
    AMapTruckSizeTypeMedium = 3, ///< 中型车
                                            ///< Medium truck
    AMapTruckSizeTypeHeavy  = 4, ///< 重型车
                                            ///< Heavy truck
};

///规避道路类型
/// Road exclusion types
typedef NS_ENUM(NSInteger, AMapDrivingRouteExcludeType)
{
    AMapDrivingRouteExcludeTypeNone       = 0, ///< 不规避
                                            ///< Do not exclude
    AMapDrivingRouteExcludeTypeToll       = 1, ///< 收费道路
                                            ///< Toll roads
    AMapDrivingRouteExcludeTypeMotorway   = 2, ///< 高速路
                                            ///< Motorways
    AMapDrivingRouteExcludeTypeFerry      = 3, ///< 渡船
                                            ///< Ferries
};

///规避道路类型 @since 9.2.0
///Avoid road type @ since 9.2.0
typedef NS_OPTIONS(NSUInteger, AMapDrivingRouteShowFieldType)
{
    AMapDrivingRouteShowFieldTypeNone     = 1 << 0, ///< 不返回扩展信息
                                            ///< Do not return extended information
    AMapDrivingRouteShowFieldTypeCost     = 1 << 1, ///< 返回方案所需时间及费用成本
                                            ///< Return estimated time and cost for the plan
    AMapDrivingRouteShowFieldTypeTmcs     = 1 << 2, ///< 返回分段路况详情
                                            ///< Return per-segment traffic condition details
    AMapDrivingRouteShowFieldTypeNavi     = 1 << 3, ///< 返回详细导航动作指令
                                            ///< Return detailed navigation action instructions
    AMapDrivingRouteShowFieldTypeCities   = 1 << 4, ///< 返回分段途径城市信息
                                            ///< Return per-segment passing city information
    AMapDrivingRouteShowFieldTypePolyline = 1 << 5, ///< 返回分段路坐标点串，两点间用“,”分隔
                                            ///< Return per-segment polyline coordinates (points separated by ",")
    AMapDrivingRouteShowFieldTypeNewEnergy = 1 << 6,///< 返回分段路坐标点串，两点间用“,”分隔
                                            ///< Return per-segment coordinates for new energy routing
    AMapDrivingRouteShowFieldTypeAll      = ~0UL,   ///< 返回所有扩展信息
                                            ///< Return all extended information
};

///步行路线规划返回结果控制 @since 9.4.0
///Pedestrian route planning return result control @ since 9.4.0
typedef NS_OPTIONS(NSUInteger, AMapWalkingRouteShowFieldType)
{
    AMapWalkingRouteShowFieldTypeNone     = 0 << 0, ///< 不返回扩展信息
                                            ///< Do not return extended information
    AMapWalkingRouteShowFieldTypeCost     = 1 << 0, ///< 返回方案所需时间及费用成本
                                            ///< Return estimated time and cost for the plan
    AMapWalkingRouteShowFieldTypeNavi     = 1 << 1, ///< 返回详细导航动作指令
                                            ///< Return detailed navigation action instructions
    AMapWalkingRouteShowFieldTypePolyline = 1 << 2, ///< 返回分路段坐标点串，两点间用“,”分隔
                                            ///< Return per-segment polyline coordinates (points separated by ",")
    AMapWalkingRouteShowFieldTypeAll      = ~0UL,   ///< 返回所有扩展信息
                                            ///< Return all extended information
};

///公交车路线规划返回结果控制 @since 9.4.0
///Bus route planning return result control @ since 9.4.0
typedef NS_OPTIONS(NSUInteger, AMapTransitRouteShowFieldsType)
{
    AMapTransitRouteShowFieldsTypeNone     = 1 << 0, ///< 不返回扩展信息
                                            ///< Do not return extended information
    AMapTransitRouteShowFieldsTypeCost     = 1 << 1, ///< 返回方案所需时间及费用成本
                                            ///< Return estimated time and cost for the plan
    AMapTransitRouteShowFieldsTypeNavi     = 1 << 2, ///< 返回详细导航动作指令
                                            ///< Return detailed navigation action instructions
    AMapTransitRouteShowFieldsTypePolyline = 1 << 3, ///< 返回分路段坐标点串，两点间用“,”分隔
                                            ///< Return per-segment polyline coordinates (points separated by ",")
    AMapTransitRouteShowFieldsTypeAll      = ~0UL,   ///< 返回所有扩展信息
                                            ///< Return all extended information
};

///骑行路线规划返回结果控制 @since 9.4.0
///Cycling route planning return result control @ since 9.4.0
typedef NS_OPTIONS(NSUInteger, AMapRidingRouteShowFieldsType)
{
    AMapRidingRouteShowFieldsTypeNone     = 1 << 0, ///< 不返回扩展信息
                                            ///< Do not return extended information
    AMapRidingRouteShowFieldsTypeCost     = 1 << 1, ///< 返回方案所需时间及费用成本
                                            ///< Return estimated time and cost for the plan
    AMapRidingRouteShowFieldsTypeNavi     = 1 << 2, ///< 返回详细导航动作指令
                                            ///< Return detailed navigation action instructions
    AMapRidingRouteShowFieldsTypePolyline = 1 << 3, ///< 返回分路段坐标点串，两点间用“,”分隔
                                            ///< Return per-segment polyline coordinates (points separated by ",")
    AMapRidingRouteShowFieldsTypeAll      = ~0UL,   ///< 返回所有扩展信息
                                            ///< Return all extended information
};

/// 搜索POI返回结果控制 @since 9.4.0
/// Search POI Return Results Control @ since 9.4.0
typedef NS_OPTIONS(NSUInteger, AMapPOISearchShowFieldsType)
{
    AMapPOISearchShowFieldsTypeNone          = 1 << 0, ///< 不返回扩展信息
                                            ///< Do not return extended information
    AMapPOISearchShowFieldsTypeChildren      = 1 << 1, ///< 返回子POI信息
                                            ///< Return child POI information
    AMapPOISearchShowFieldsTypeBusiness      = 1 << 2, ///< 返回商业信息
                                            ///< Return business information
    AMapPOISearchShowFieldsTypeIndoor        = 1 << 3, ///< 返回室内相关信息
                                            ///< Return indoor-related information
    AMapPOISearchShowFieldsTypeNavi          = 1 << 4, ///< 返回导航位置相关信息
                                            ///< Return navigation-related location information
    AMapPOISearchShowFieldsTypePhotos        = 1 << 5, ///< 返回poi图片相关信息
                                            ///< Return POI photo information
    AMapPOISearchShowFieldsTypeAll           = ~0UL,   ///< 返回所有扩展信息
                                            ///< Return all extended information
};

///距离测量类型 @since 7.7.0
///Distance measurement type @ since 7.7.0
typedef NS_ENUM(NSInteger, AMapDistanceSearchType)
{
    AMapDistanceSearchTypeStraight        = 0, ///< 直线距离
                                            ///< Straight-line distance
    AMapDistanceSearchTypeDrive           = 1, ///< 驾车导航距离
                                            ///< Driving navigation distance
    AMapDistanceSearchTypeWalk            = 3, ///< 步行导航距离
                                            ///< Walking navigation distance
};

#pragma mark - AMapPOISearchBaseRequest

///POI搜索请求基类
/// POI search request base class
@interface AMapPOISearchBaseRequest : AMapSearchObject
///类型，多个类型用“|”分割 可选值:文本分类、分类代码
/// Type categories, multiple types separated by "|". Options: text category or category code
@property (nonatomic, copy)   NSString  *types;
///排序规则, 0-距离排序；1-综合排序, 默认0
/// Sort rule: 0 - distance; 1 - comprehensive. Default is 0
@property (nonatomic, assign) NSInteger  sortrule;
///每页记录数, 范围1-25, [default = 10]
///Records per page, range 1-25, default 10
@property (nonatomic, assign) NSInteger  offset;
///当前页数, 范围1-100, [default = 1]
/// Current page, range 1-100, default 1
@property (nonatomic, assign) NSInteger  page;
///设置需要返回的扩展信息，默认为AMapPOISearchShowFieldsTypeNone，只返回基础信息字段
/// Set fields to return; default is AMapPOISearchShowFieldsTypeNone (only basic fields returned)
@property (nonatomic, assign) AMapPOISearchShowFieldsType  showFieldsType;
@end

///POI ID搜索请求
/// POI ID search request
@interface AMapPOIIDSearchRequest : AMapPOISearchBaseRequest
///poi唯一标识，最多可以传入10个id，多个id之间用“|”分隔。必填
/// POI unique identifier. Up to 10 ids separated by "|". Required.
@property (nonatomic, copy) NSString *uid;
@end

#pragma mark - AMapVisualSearchRequest

///视觉图片搜索请求 (since 9.7.0)
/// Visual image search request (since 9.7.0)
@interface AMapVisualSearchRequest : AMapSearchObject
///图片数据存储地址，必填
/// Image data storage URL/path. Required.
@property (nonatomic, copy) NSString *pic;
///用户位置，经度在前纬度在后，经纬度小数点后不得超过6位，必填
/// User location (longitude,latitude). Up to 6 decimal places. Required.
@property (nonatomic, copy) AMapGeoPoint *location;
///用户方位，0-360度，必填
/// User bearing in degrees (0-360). Required.
@property (nonatomic, assign) CGFloat angle;
///用户设备标识，必填
/// User device identifier. Required.
@property (nonatomic, copy) NSString *adiu;
@property (nonatomic, copy) NSString *apiKey;


@end

///POI关键字搜索
/// POI keyword search
@interface AMapPOIKeywordsSearchRequest : AMapPOISearchBaseRequest
///查询关键字，多个关键字用“|”分割
/// Search keywords, multiple keywords separated by "|"
@property (nonatomic, copy)   NSString *keywords;
///查询城市，可选值：cityname（中文或中文全拼）、citycode、adcode.(注：台湾省的城市一律设置为【台湾】，不具体到市。)
/// City to search in. Accepts city name (Chinese or pinyin), citycode, or adcode. For Taiwan, use "Taiwan".
@property (nonatomic, copy)   NSString *city;
///强制城市限制功能 默认NO，例如：在上海搜索天安门，如果citylimit为true，将不返回北京的天安门相关的POI
/// Force city limit. Default NO. If YES, results constrained to the specified city.
@property (nonatomic, assign) BOOL cityLimit;
///设置后，如果sortrule==0，则返回结果会按照距离此点的远近来排序,since 5.2.1
/// If set and sortrule==0, results will be sorted by distance to this point (since 5.2.1)
@property (nonatomic, strong) AMapGeoPoint *location;

@end

///POI周边搜索
/// POI nearby search
@interface AMapPOIAroundSearchRequest : AMapPOISearchBaseRequest
///查询关键字，多个关键字用“|”分割。可选
///Query keywords, multiple keywords are separated by '|'. optional
@property (nonatomic, copy)   NSString     *keywords;
///中心点坐标
/// Center point coordinates
@property (nonatomic, copy)   AMapGeoPoint *location;
///查询半径，范围：0-50000，单位：米 [default = 3000]
/// Search radius in meters, range 0-50000, default 3000
@property (nonatomic, assign) NSInteger     radius;
///查询城市，可选值：cityname（中文或中文全拼）、citycode、adcode。注：当用户指定的经纬度和city出现冲突，若范围内有用户指定city的数据，则返回相关数据，否则返回为空。（since 5.7.0）
/// City filter (optional). If conflict between location and city, data within specified city preferred (since 5.7.0)
@property (nonatomic, copy)   NSString     *city;
@end

///POI多边形搜索
/// POI polygon search
@interface AMapPOIPolygonSearchRequest : AMapPOISearchBaseRequest
///查询关键字，多个关键字用“|”分割。可选
/// Search keywords (optional), multiple keywords separated by "|"
@property (nonatomic, copy) NSString       *keywords;
///多边形区域，多个坐标对集合，坐标对用"|"分割。多边形为矩形时，可传入左上右下两顶点坐标对；其他情况下首尾坐标对需相同。必填
/// Polygon area (required). Coordinates separated by "|". For rectangle, provide two corner points; otherwise first and last must be the same.
@property (nonatomic, copy) AMapGeoPolygon *polygon;
@end

///POI搜索返回
/// POI search response
@interface AMapPOISearchResponse : AMapSearchObject
///返回的POI数目
/// Number of returned POIs
@property (nonatomic, assign) NSInteger       count;
///关键字建议列表和城市建议列表
/// Keyword suggestions and city suggestion list
@property (nonatomic, strong) AMapSuggestion *suggestion;
///POI结果，AMapPOI 数组
/// POI results (array of AMapPOI)
@property (nonatomic, strong) NSArray<AMapPOI *> *pois;
@end

///视觉识别POI，在AMapPOI基础上扩展视觉识别接口特有的字段 @since 9.7.0
/// Visual recognition POI; extends AMapPOI with visual search specific fields (since 9.7.0)
@interface AMapVisualPOI : AMapPOI
///行业类型
/// Business category
@property (nonatomic, copy)   NSString     *bizType;
///别名
/// Alias
@property (nonatomic, copy)   NSString     *alias;
///特色内容，主要出现在美食类POI中，代表特色菜
/// Featured content, mainly for food POIs, e.g., signature dish
@property (nonatomic, copy)   NSString     *tag;
///榜单列表
///Top list items
@property (nonatomic, strong) NSArray<AMapTopListItem *> *topList;
///精选评论
/// Featured reviews
@property (nonatomic, copy)   NSString     *featuredReviews;
@end

///视觉图片搜索返回 (since 9.7.0)
/// Visual image search response (since 9.7.0)
@interface AMapVisualSearchResponse : AMapSearchObject
///场景分类，取值为 poi 或其他
/// Scene category, e.g., "poi" or others
@property (nonatomic, copy) NSString *category;
///识别出的POI结果，AMapVisualPOI 数组。仅在 category 为 poi 时有返回
/// Recognized POI results (array of AMapVisualPOI). Returned only when category is "poi"
@property (nonatomic, strong) NSArray<AMapVisualPOI *> *pois;
@end

#pragma mark - AMapPOIRouteSearchRequest
///沿途搜索, 注意起点和终点不能相距太远(大概70公里)，否则可能搜索结果为空
/// Route POI search; origin and destination should not be too far apart (~70km), otherwise results may be empty
@interface AMapRoutePOISearchRequest : AMapSearchObject
///中心点坐标
/// Center point coordinate
@property (nonatomic, copy)   AMapGeoPoint *origin; 
///目标点坐标
/// Destination point coordinate
@property (nonatomic, copy)   AMapGeoPoint *destination; 
///搜索类型
/// Search type
@property (nonatomic, assign) AMapRoutePOISearchType searchType; 
///驾车导航策略，同驾车路径规划请求的策略（5 多策略除外）
/// Driving navigation strategy, same as driving route planning requests (except multi-strategy 5)
@property (nonatomic, assign) NSInteger strategy;
///道路周围搜索范围,单位米,[0-500]，默认250。
/// Search radius around the road in meters [0-500], default 250
@property (nonatomic, assign) NSInteger range;
///用户自己规划的路线,在origin、destination未填入时为必填.格式为:"经度,纬度;经度,纬度;...". 目前限制个数最多为100个点
/// User-defined route; required when origin and destination are not provided. Format: "lng,lat;lng,lat;...". Maximum 100 points
@property (nonatomic, strong) NSString *polylineStr;
///用户自己规划的路线,在origin、destination未填入且polylineStr未填入时为必填. 目前限制个数最多为100个点
/// User-defined route; required when origin/destination and polylineStr are not set. Maximum 100 points
@property (nonatomic, strong) NSArray<AMapGeoPoint*> *polyline;

@end

///沿途搜索返回
///Search along the way and return
@interface AMapRoutePOISearchResponse : AMapSearchObject
///返回的POI数目
/// Number of returned POIs
@property (nonatomic, assign) NSInteger count; 
///POI结果，AMapRoutePOI 数组
/// POI results, array of AMapRoutePOI
@property (nonatomic, strong) NSArray<AMapRoutePOI *> *pois; 
@end

#pragma mark - AMapInputTipsSearchRequest

///搜索提示请求
///Search prompt request
@interface AMapInputTipsSearchRequest : AMapSearchObject
///查询关键字
/// Query keywords
@property (nonatomic, copy)   NSString *keywords; 
///查询城市，可选值：cityname（中文或中文全拼）、citycode、adcode.
/// Query city. Optional: cityname (Chinese or full pinyin), citycode, adcode
@property (nonatomic, copy)   NSString *city; 
///类型，多个类型用“|”分割 可选值:文本分类、分类代码
/// Types, multiple types separated by '|' (e.g., text category or category code)
@property (nonatomic, copy)   NSString *types; 
///强制城市限制功能，例如：在上海搜索天安门，如果citylimit为true，将不返回北京的天安门相关的POI
/// Force city limiting; e.g., searching Tiananmen in Shanghai with cityLimit=true will not return Tiananmen results from Beijing
@property (nonatomic, assign) BOOL cityLimit;
///格式形如：@"116.481488,39.990464",(经度,纬度)，不可以包含空格。如果设置，在此location附近优先返回搜索关键词信息, since 5.0.0
/// Format like: @"116.481488,39.990464" (lng,lat), no spaces. If set, results near this location are prioritized (since 5.0.0)
@property (nonatomic, copy) NSString *location;
@end

///搜索提示返回
///Search prompt return
@interface AMapInputTipsSearchResponse : AMapSearchObject
///返回数目
/// Number of results returned
@property (nonatomic, assign) NSInteger  count; 
///提示列表 AMapTip 数组， AMapTip 有多种属性，可根据该对象的返回信息，配合其他搜索服务使用，完善您应用的功能。如：\n 1）uid为空，location为空，该提示语为品牌词，可根据该品牌词进行POI关键词搜索。\n 2）uid不为空，location为空，为公交线路，根据uid进行公交线路查询。\n 3）uid不为空，location也不为空，是一个真实存在的POI，可直接显示在地图上。
/// Tips list (array of AMapTip). AMapTip has multiple attributes; use the returned info with other search services to enrich your app. Examples:\n 1) uid empty and location empty: brand term, can be used for POI keyword search.\n 2) uid not empty and location empty: bus line, query bus line by uid.\n 3) uid and location not empty: a real POI, can be displayed on map directly.
@property (nonatomic, strong) NSArray<AMapTip *> *tips; 
@end

#pragma mark - AMapGeocodeSearchRequest

///地理编码请求
///Geocoding request
@interface AMapGeocodeSearchRequest : AMapSearchObject
///地址
/// Address
@property (nonatomic, copy) NSString *address;
///查询城市，可选值：cityname（中文或中文全拼）、citycode、adcode.
/// Query city. Optional: cityname (Chinese or full pinyin), citycode, adcode
@property (nonatomic, copy) NSString *city;
///指定查询国家，支持多个国家，用“|”分隔，可选值：国家代码ISO 3166 或 global，仅海外生效（since 7.4.0）
/// Specify countries to query, separated by '|'. Accept ISO 3166 country codes or 'global'. Effective only for overseas (since 7.4.0)
@property (nonatomic, copy) NSString *country;
@end

///地理编码返回
///Geocode return
@interface AMapGeocodeSearchResponse : AMapSearchObject
///返回数目
/// Number of results returned
@property (nonatomic, assign) NSInteger  count; 
///地理编码结果 AMapGeocode 数组
/// Geocode results, array of AMapGeocode
@property (nonatomic, strong) NSArray<AMapGeocode *> *geocodes; 
@end


#pragma mark - AMapReGeocodeSearchRequest

///逆地理编码请求
///Reverse Geocoding Request
@interface AMapReGeocodeSearchRequest : AMapSearchObject
///是否返回扩展信息，默认NO。
/// Whether to return extended information; default NO
@property (nonatomic, assign) BOOL          requireExtension; 
///中心点坐标。
/// Center point coordinate
@property (nonatomic, copy)   AMapGeoPoint *location; 
///查询半径，单位米，范围0~3000，默认1000。
/// Query radius in meters, range 0~3000, default 1000
@property (nonatomic, assign) NSInteger     radius;
///指定返回结果poi数组中的POI类型，在requireExtension=YES时生效。输入为typecode, 支持传入多个typecode, 多值时用“|”分割
/// Specify POI type(s) to include in returned POI array. Effective when requireExtension=YES. Input as typecode(s), separated by '|'
@property (nonatomic, copy) NSString *poitype;
///distance 按距离返回,score 按权重返回，仅海外生效（since 7.4.0）
/// 'distance' returns results by distance, 'score' returns by weight. Effective only overseas (since 7.4.0)
@property (nonatomic, copy) NSString *mode;

@end

///逆地理编码返回
///Reverse geocoding return
@interface AMapReGeocodeSearchResponse : AMapSearchObject
///逆地理编码结果
/// Reverse geocode result
@property (nonatomic, strong) AMapReGeocode *regeocode; 
@end

#pragma mark - AMapBusStopSearchRequest

///公交站点请求
///Bus stop request
@interface AMapBusStopSearchRequest : AMapSearchObject
///查询关键字
/// Query keywords
@property (nonatomic, copy)   NSString  *keywords; 
///城市 可选值：cityname（中文或中文全拼）、citycode、adcode
/// City. Optional: cityname (Chinese or full pinyin), citycode, adcode
@property (nonatomic, copy)   NSString  *city; 
///每页记录数，默认为20，取值为：1-50
/// Records per page, default 20, range 1-50
@property (nonatomic, assign) NSInteger  offset; 
///当前页数，默认值为1，取值为：1-100
/// Current page number, default 1, range 1-100
@property (nonatomic, assign) NSInteger  page; 
@end

///公交站点返回
///Bus stop return
@interface AMapBusStopSearchResponse : AMapSearchObject
///公交站数目
/// Number of bus stops returned
@property (nonatomic, assign) NSInteger       count; 
///关键字建议列表和城市建议列表
/// Keyword and city suggestion lists
@property (nonatomic, strong) AMapSuggestion *suggestion; 
///公交站点数组，数组中存放AMapBusStop对象
/// Bus stops array containing AMapBusStop objects
@property (nonatomic, strong) NSArray<AMapBusStop *> *busstops; 
@end

#pragma mark - AMapBusLineSearchRequest

///公交线路查询请求基类，不可直接调用
/// Bus line search request base class (do not call directly)
@interface AMapBusLineBaseSearchRequest : AMapSearchObject
///城市 可选值：cityname（中文或中文全拼）、citycode、adcode
/// City. Optional: cityname (Chinese or full pinyin), citycode, adcode
@property (nonatomic, copy)   NSString  *city; 
///是否返回扩展信息，默认为NO
/// Whether to return extended information; default NO
@property (nonatomic, assign) BOOL       requireExtension; 
///每页记录数，默认为20，取值为1－50
/// Records per page, default 20, range 1-50
@property (nonatomic, assign) NSInteger  offset; 
///当前页数，默认为1，取值为1-100
/// Current page number, default 1, range 1-100
@property (nonatomic, assign) NSInteger  page; 
@end

///公交站线路根据名字请求
///Bus stop routes requested by name
@interface AMapBusLineNameSearchRequest : AMapBusLineBaseSearchRequest
///查询关键字
/// Query keywords
@property (nonatomic, copy) NSString *keywords; 
@end

///公交站线路根据ID请求
///Bus stop routes are requested based on ID
@interface AMapBusLineIDSearchRequest : AMapBusLineBaseSearchRequest
///唯一标识
/// Unique identifier
@property (nonatomic, copy) NSString *uid;
@end

///公交站线路返回
///Bus stop route return
@interface AMapBusLineSearchResponse : AMapSearchObject
///返回公交站数目
/// Number of bus lines returned
@property (nonatomic, assign) NSInteger       count; 
///关键字建议列表和城市建议列表
/// Keyword and city suggestion lists
@property (nonatomic, strong) AMapSuggestion *suggestion; 
///公交线路数组，数组中存放 AMapBusLine 对象
/// Bus lines array containing AMapBusLine objects
@property (nonatomic, strong) NSArray<AMapBusLine *> *buslines; 
@end

#pragma mark - AMapDistrictSearchRequest
///行政区划查询请求
/// Administrative district search request
@interface AMapDistrictSearchRequest : AMapSearchObject
///查询关键字，只支持单关键字搜索，全国范围
/// Query keywords; only single keyword supported, nationwide
@property (nonatomic, copy)   NSString *keywords;
///是否返回边界坐标，默认NO
/// Whether to return boundary coordinates; default NO
@property (nonatomic, assign) BOOL      requireExtension; 
///是否显示商圈信息，默认NO。注：已废弃，行政区划搜索无商圈信息。
/// Whether to show business area info; deprecated—district search has no business area info
@property (nonatomic, assign) BOOL      showBusinessArea __attribute__((deprecated("已废弃, from 5.3.0")));;
///每页记录数, 范围1-50, [default = 20]
/// Records per page, range 1-50, default 20
@property (nonatomic, assign) NSInteger  offset;
///当前页数, 范围1-100, [default = 1]
/// Current page number, range 1-100, default 1
@property (nonatomic, assign) NSInteger  page;
///子区域层级，默认1。规则：设置显示下级行政区级数（行政区级别包括：国家、省/直辖市、市、区/县、乡镇/街道多级数据）可选值：0、1、2、3等数字，0-不返回下级行政区；1-返回下一级行政区；2-返回下两级行政区；3-返回下三级行政区
/// Subdistrict level, default 1. Sets how many lower levels to return: 0=no subdistricts; 1=next level; 2=two levels; 3=three levels
@property (nonatomic, assign) NSInteger subdistrict;

@end

///行政区划响应
///Administrative division response
@interface AMapDistrictSearchResponse : AMapSearchObject
///返回数目
///Return number
@property (nonatomic, assign) NSInteger  count;
///行政区域 AMapDistrict 数组
///Administrative Region AMapDistrict Array
@property (nonatomic, strong) NSArray<AMapDistrict *> *districts;
@end

#pragma mark - AMapRouteSearchBaseRequest

///路径规划基础类，不可直接调用
/// Route planning base class (not for direct use)
@interface AMapRouteSearchBaseRequest : AMapSearchObject
///出发点
/// Origin point
@property (nonatomic, copy) AMapGeoPoint *origin;
///目的地
/// Destination point
@property (nonatomic, copy) AMapGeoPoint *destination;
@end

#pragma mark - AMapDrivingCalRouteSearchRequest

///驾车路径规划2.0
/// Driving route planning 2.0
@interface AMapDrivingCalRouteSearchRequest : AMapRouteSearchBaseRequest
/**
 驾车导航策略，默认策略为32。
    32：默认，高德推荐，同高德地图APP默认
    33：躲避拥堵
    34：高速优先
    35：不走高速
    36：少收费
    37：大路优先
    38：速度最快
    39：躲避拥堵＋高速优先
    40：躲避拥堵＋不走高速
    41：躲避拥堵＋少收费
    42：少收费＋不走高速
    43：躲避拥堵＋少收费＋不走高速
    44：躲避拥堵＋大路优先
    45：躲避拥堵＋速度最快
 /**
 Driving navigation strategy, default strategy is 32.
 32: Default, Recommended by Gaode, Same as Gaode Map APP default
 33: Avoid congestion
 34: High speed priority
 35: Do not take the highway
 36: Less charges
 37: Priority given to main roads
 38: The fastest speed
 39: Avoid congestion+prioritize highways
 40: Avoid congestion+do not take the highway
 41: Avoid congestion+reduce fees
 42: Less charges+not taking the highway
 43: Avoiding congestion+reducing tolls+avoiding highways
 44: Avoid congestion+prioritize main roads
 45: Avoiding congestion+fastest speed
 */
@property (nonatomic, assign) NSInteger strategy;
///途经点 AMapGeoPoint 数组，目前最多支持16个途经点
/// Waypoints array (AMapGeoPoint), up to 16 points supported
@property (nonatomic, copy) NSArray<AMapGeoPoint *> *waypoints;
///避让区域 AMapGeoPolygon 数组，目前最多支持32个避让区域，每个区域16个点
/// Avoidance areas (AMapGeoPolygon array), up to 32 areas, each with up to 16 points
@property (nonatomic, copy) NSArray<AMapGeoPolygon *> *avoidpolygons;
///避让道路名
/// Road names to avoid
@property (nonatomic, copy) NSString *avoidroad;
///出发点 POI ID
/// Origin POI ID
@property (nonatomic, copy) NSString *originId;
///目的地 POI ID
/// Destination POI ID
@property (nonatomic, copy) NSString *destinationId;
///出发点POI类型编码，此值可以辅助更精准的起点算路，0：普通道路、1：高架上、2：高架下、3：主路、4：辅路、5：隧道、7：环岛、9：停车场内部
///POI type code for the starting point, which can assist in more accurate starting point calculation. 0: ordinary road, 1: elevated road, 2: elevated road, 3: main road, 4: auxiliary road, 5: tunnel, 7: roundabout, 9: interior of parking lot
@property (nonatomic, copy) NSString *origintype;
///目的地POI类型编码
/// Destination POI type code
@property (nonatomic, copy) NSString *destinationtype;
///车牌信息，如京AHA322，支持6位传统车牌和7位新能源车牌，用于判断是否限行
///License plate information (used for traffic restriction checks)
@property (nonatomic, copy) NSString *plate;
///使用轮渡,0使用1不使用,默认为0使用
/// Use ferry: 0 use, 1 do not use. Default 0 (use)
@property (nonatomic, assign) NSInteger ferry;
/**
 驾车路径规划车辆类型，默认策略为0。
 0：普通汽车(默认值);
 1：纯电动车;
 2：插电混动车
 The default strategy for vehicle type in driving path planning is 0.
 0: Ordinary car (default value);
 1: Pure electric vehicles;
 2: Plug in hybrid car
 */
@property (nonatomic, assign) NSInteger cartype;
///设置需要返回的扩展信息，默认为AMapDrivingRouteShowFieldTypeNone，只返回基础信息字段
///Fields to include in response; default AMapDrivingRouteShowFieldTypeNone
@property (nonatomic, assign) AMapDrivingRouteShowFieldType showFieldType;

@end

#pragma mark - AMapDrivingRouteSearchRequest

///驾车路径规划
/// Driving route planning
@interface AMapDrivingRouteSearchRequest : AMapRouteSearchBaseRequest

/**
 驾车导航策略，默认策略为0。
    0，速度优先（时间)；1，费用优先（不走收费路段的最快道路）；2，距离优先；3，不走快速路；4，躲避拥堵；
    5，多策略（同时使用速度优先、费用优先、距离优先三个策略计算路径），其中必须说明，就算使用三个策略算路，会根据路况不固定的返回一至三条路径规划信息；
    6，不走高速；7，不走高速且避免收费；8，躲避收费和拥堵；9，不走高速且躲避收费和拥堵；
    10，多备选，时间最短，距离最短，躲避拥堵（考虑路况）；
    11，多备选，时间最短，距离最短；
    12，多备选，躲避拥堵（考虑路况）；
    13，多备选，不走高速；
    14，多备选，费用优先；
    15，多备选，躲避拥堵，不走高速（考虑路况）；
    16，多备选，费用有限，不走高速；
    17，多备选，躲避拥堵，费用优先（考虑路况）；
    18，多备选，躲避拥堵，不走高速，费用优先（考虑路况）；
    19，多备选，高速优先；
    20，多备选，高速优先，躲避拥堵（考虑路况）
 Driving navigation strategy, default strategy is 0.
 0, speed priority (time); 1. Cost priority (the fastest road that does not take toll roads); 2. Distance priority; 3. Do not take expressways; 4. Avoid congestion;
 5. Multiple strategies (simultaneously using speed priority, cost priority, and distance priority to calculate the path), it must be noted that even if three strategies are used to calculate the path, one to three path planning information will be returned based on the unstable road conditions;
 6. Do not take the highway; 7. Do not take highways and avoid tolls; 8. Avoid tolls and congestion; 9. Do not take highways and avoid tolls and congestion;
 10. Multiple options, shortest time, shortest distance, avoiding congestion (considering road conditions);
 11. Multiple options, shortest time, shortest distance;
 12. Multiple options to avoid congestion (considering road conditions);
 13. Multiple options, do not take the highway;
 14. Multiple options, cost priority;
 15. Multiple options, avoid congestion, and avoid taking highways (considering road conditions);
 16. Multiple options available, limited cost, not taking the highway;
 17. Multiple options, avoiding congestion, prioritizing costs (considering road conditions);
 18. Multiple options, avoiding congestion, avoiding highways, prioritizing costs (considering road conditions);
 19. Multiple options, priority given to highways;
 20. Multiple options, prioritize highways, avoid congestion (considering road conditions)
 */
@property (nonatomic, assign) NSInteger strategy;
///途经点 AMapGeoPoint 数组，目前最多支持6个途经点
/// Waypoints (AMapGeoPoint array), up to 6 points
@property (nonatomic, copy) NSArray<AMapGeoPoint *> *waypoints;
///避让区域 AMapGeoPolygon 数组，目前最多支持100个避让区域，每个区域16个点
/// Avoidance polygons (AMapGeoPolygon array), up to 100 areas, each up to 16 points
@property (nonatomic, copy) NSArray<AMapGeoPolygon *> *avoidpolygons;
///避让道路名
///Road names to avoid
@property (nonatomic, copy) NSString *avoidroad;
///出发点 POI ID
/// Origin POI ID
@property (nonatomic, copy) NSString *originId;
///目的地 POI ID
/// Destination POI ID
@property (nonatomic, copy) NSString *destinationId;
///出发点POI类型编码
/// Origin POI type code
@property (nonatomic, copy) NSString *origintype;
///目的地POI类型编码
///Destination POI type code
@property (nonatomic, copy) NSString *destinationtype;
///是否返回扩展信息，默认为 NO
///Whether to return extension info; default NO
@property (nonatomic, assign) BOOL requireExtension;
///车牌省份，用汉字填入车牌省份缩写。用于判断是否限行
/// License plate province (Chinese characters). Used to determine traffic restrictions
@property (nonatomic, copy) NSString *plateProvince;
///车牌详情,填入除省份及标点之外的字母和数字（需大写）。用于判断是否限行。
/// License plate number (letters and digits without province or punctuation). Uppercase.
@property (nonatomic, copy) NSString *plateNumber;
///使用轮渡,0使用1不使用,默认为0使用
///Use ferry: 0 use, 1 do not use. Default 0
@property (nonatomic, assign) NSInteger ferry;
/**
 驾车路径规划车辆类型，默认策略为0。
 0：普通汽车(默认值);
 1：纯电动车;
 2：插电混动车
 The default strategy for vehicle type in driving path planning is 0.
 0: Ordinary car (default value);
 1: Pure electric vehicles;
 2: Plug in hybrid car
 */
@property (nonatomic, assign) NSInteger cartype;
///规避道路类型,默认为AMapDrivingRouteExcludeTypeNone，仅海外生效
/// Road exclusion type; default AMapDrivingRouteExcludeTypeNone (only effective overseas)
@property (nonatomic, assign) AMapDrivingRouteExcludeType exclude;
@end

#pragma mark - AMapWalkingRouteSearchRequest

///步行路径规划
/// Walking route planning
@interface AMapWalkingRouteSearchRequest : AMapRouteSearchBaseRequest
///是否提供备选步行方案([default = 0])0-只提供一条步行方案; 1-提供备选步行方案(有可能无备选方案)
/// Whether to provide alternative walking routes (deprecated)
@property (nonatomic, assign) NSInteger multipath __attribute__((deprecated("已废弃, from 5.0.0")));
///是否需要室内算路. 0 : 不需要 (默认值); 1 : 需要
/// Whether indoor routing is needed: 0 no (default), 1 yes
@property (nonatomic, assign) NSInteger isindoor;
///返回路线条数, 0: 默认返回一条路线方案; 1 : 多备选路线中第一条路线;  2 : 多备选路线中前两条路线; 3 : 多备选路线中三条路线
/// Number of routes to return: 0 default single; 1 first of alternatives; 2 first two; 3 first three
@property (nonatomic, assign) NSInteger alternativeRoute;
///设置需要返回的扩展信息，默认为AMapPOISearchShowFieldsTypeNone，只返回基础信息字段
/// Fields to include in response; default AMapWalkingRouteShowFieldTypeNone
@property (nonatomic, assign) AMapWalkingRouteShowFieldType showFieldsType;
@end

#pragma mark - AMapTransitRouteSearchRequest

///公交路径规划
/// Transit route planning
@interface AMapTransitRouteSearchRequest : AMapRouteSearchBaseRequest
///公交换乘策略([default = 0])
/*
0：推荐模式，综合权重，同高德APP默认
1：最经济模式，票价最低
2：最少换乘模式，换乘次数少
3：最少步行模式，尽可能减少步行距离
4：最舒适模式，尽可能乘坐空调车
5：不乘地铁模式，不乘坐地铁路线
6：地铁图模式，起终点都是地铁站（地铁图模式下originpoi及destinationpoi为必填项）
7：地铁优先模式，步行距离不超过4KM
8：时间短模式，方案花费总时间最少
 0: Recommendation mode, comprehensive weight, default with Gaode APP
 1: The most economical mode with the lowest ticket price
 2: Least transfer mode with fewer transfer times
 3: Minimum walking mode, minimizing walking distance as much as possible
 4: The most comfortable mode, try to ride in air-conditioned cars as much as possible
 5: Not taking the subway mode, not taking the subway route
 6: Subway map mode, both starting and ending points are subway stations (originpoi and destiningpoi are required fields in subway map mode)
 7: Subway priority mode, with a walking distance of no more than 4KM
 8: Short time mode, the plan takes the least total time
 */
@property (nonatomic, assign) NSInteger strategy; 
///起点所在城市, 必填. 仅支持citycode
/// Starting city (required). Only supports citycode
@property (nonatomic, copy)   NSString *city;
///目的地所在城市, 必填. 仅支持citycode，与city相同时代表同城，不同时代表跨城
/// Destination city (required). Only supports citycode
@property (nonatomic, copy)   NSString *destinationCity;
///是否包含夜班车，默认为 NO
/// Include night buses. Default NO
@property (nonatomic, assign) BOOL nightflag;
///起点POI ID
///Origin POI ID
@property (nonatomic, copy)   NSString *originPOI;
///目的地POI ID
/// Destination POI ID
@property (nonatomic, copy)   NSString *destinationPOI;
///起点所在行政区域编码
/// Origin administrative area code
@property (nonatomic, copy)   NSString *adcode;
///终点所在行政区域编码
/// Destination administrative area code
@property (nonatomic, copy)   NSString *destinationAdcode;
///返回方案条数 可传入1-10的阿拉伯数字，代表返回的不同条数。默认值：5
///Number of alternative routes to return (1-10). Default 5
@property (nonatomic, assign) NSInteger alternativeRoute;
/// 是否返回所有地铁出入口，默认为NO
/// Whether to return all subway exits. Default NO
@property (nonatomic, assign) BOOL multiExport;
/// 最大换乘次数 0：直达 1：最多换乘1次 2：最多换乘2次 3：最多换乘3次 4：最多换乘4次。默认值：4
/// Maximum transfer frequency 0: Direct 1: Maximum transfer frequency 1: Maximum transfer frequency 2: Maximum transfer frequency 2: Maximum transfer frequency 3: Maximum transfer frequency 3: Maximum transfer frequency 4. Default value: 4
@property (nonatomic, assign) NSInteger maxTrans;
///请求日期 例如:2013-10-28
/// Request date, e.g., 2013-10-28
@property (nonatomic, copy)   NSString *date;
///请求时间 例如:9-54
///Request time, e.g., 9:54
@property (nonatomic, copy)   NSString *time;
///返回结果控制
///Fields to include in response
@property (nonatomic, assign) AMapTransitRouteShowFieldsType showFieldsType;
@end

#pragma mark - AMapRidingRouteSearchRequest

///骑行路径规划
/// Riding route planning
@interface AMapRidingRouteSearchRequest : AMapRouteSearchBaseRequest
///返回路线条数, 0: 默认返回一条路线方案; 1 : 多备选路线中第一条路线;  2 : 多备选路线中前两条路线; 3 : 多备选路线中三条路线
///Return the number of routes, 0: default return one route plan; 1: The first route among multiple alternative routes; 2: The first two routes among multiple alternative routes; 3: Three alternative routes among multiple options
@property (nonatomic, assign) NSInteger alternativeRoute;
///返回结果控制
/// Fields to include in response
@property (nonatomic, assign) AMapRidingRouteShowFieldsType showFieldsType;
@end

///路径规划返回
/// Route planning response
@interface AMapRouteSearchResponse : AMapSearchObject
///路径规划信息数目
/// Number of route planning results
@property (nonatomic, assign) NSInteger count;
///路径规划信息
/// Route planning information
@property (nonatomic, strong) AMapRoute *route;
@end

///骑行路径规划返回
/// Riding route planning response
@interface AMapRidingRouteSearchResponse : AMapRouteSearchResponse
@end

#pragma mark - AMapTruckRouteSearchRequest

///货车路径规划（since 6.1.0）
/// Truck route planning (since 6.1.0)
@interface AMapTruckRouteSearchRequest : AMapRouteSearchBaseRequest

/**
 驾车导航策略，默认为策略1。
    1，返回的结果考虑路况，尽量躲避拥堵而规划路径，与高德地图的“躲避拥堵”策略一致；
    2，返回的结果不走高速，与高德地图“不走高速”策略一致；
    3，返回的结果尽可能规划收费较低甚至免费的路径，与高德地图“避免收费”策略一致；
    4，返回的结果考虑路况，尽量躲避拥堵而规划路径，并且不走高速，与高德地图的“躲避拥堵&不走高速”策略一致；
    5，返回的结果尽量不走高速，并且尽量规划收费较低甚至免费的路径结果，与高德地图的“避免收费&不走高速”策略一致；
    6，返回路径规划结果会尽量的躲避拥堵，并且规划收费较低甚至免费的路径结果，与高德地图的“躲避拥堵&避免收费”策略一致；
    7，返回的结果尽量躲避拥堵，规划收费较低甚至免费的路径结果，并且尽量不走高速路，与高德地图的“避免拥堵&避免收费&不走高速”策略一致；
    8，返回的结果会优先选择高速路，与高德地图的“高速优先”策略一致；
    9，返回的结果会优先考虑高速路，并且会考虑路况躲避拥堵，与高德地图的“躲避拥堵&高速优先”策略一致。
 Driving navigation strategy, default to strategy 1.
 1. The returned result takes into account road conditions and plans a path to avoid congestion as much as possible, consistent with the "avoid congestion" strategy of Amap;
 2. The returned result does not take the highway, which is consistent with the "do not take the highway" strategy of Amap;
 3. Plan a low-cost or even free path as much as possible based on the returned results, consistent with the "avoid charging" strategy of Amap;
 4. The returned result considers road conditions, tries to avoid congestion and plan a path, and does not take highways, which is consistent with the "avoid congestion&do not take highways" strategy of Amap;
 5. The returned results should avoid taking highways as much as possible and plan routes with lower or even free tolls, consistent with the "avoid tolls&do not take highways" strategy of Gaode Maps;
 6. The return path planning results will try to avoid congestion as much as possible, and plan lower or even free path results, which is consistent with the "Avoid Congestion&Avoid Charging" strategy of Amap;
 7. The returned results should avoid congestion as much as possible, plan routes with lower or even free charges, and avoid taking highways as much as possible, consistent with the "avoid congestion&avoid charging&avoid taking highways" strategy of Amap;
 8. The returned result will prioritize the highway, consistent with the "highway priority" strategy of Amap;
 9. The returned result will give priority to highways and consider road conditions to avoid congestion, consistent with the "Avoid Congestion&Highway Priority" strategy of Amap.
 */
@property (nonatomic, assign) NSInteger strategy;
///途经点 AMapGeoPoint 数组，最多支持16个途经点
/// Waypoints (AMapGeoPoint array), up to 16 points
@property (nonatomic, copy) NSArray<AMapGeoPoint *> *waypoints;
///出发点 POI ID
/// Origin POI ID
@property (nonatomic, copy) NSString *originId;
///目的地 POI ID
/// Destination POI ID
@property (nonatomic, copy) NSString *destinationId;
///出发点POI类型编码
/// Origin POI type code
@property (nonatomic, copy) NSString *origintype;
///目的地POI类型编码
///Destination POI type code
@property (nonatomic, copy) NSString *destinationtype;
///车牌省份，用汉字填入车牌省份缩写。用于判断是否限行
///License plate province (Chinese abbreviation). Used for restriction checks
@property (nonatomic, copy) NSString *plateProvince;
///车牌详情,填入除省份及标点之外的字母和数字（需大写）。用于判断是否限行。
// License plate number (uppercase letters and digits without province or punctuation)
@property (nonatomic, copy) NSString *plateNumber;
///货车大小，默认为 轻型车（AMapTruckSizeTypeLight）
/// Truck size; default AMapTruckSizeTypeLight
@property (nonatomic, assign) AMapTruckSizeType size;
///车辆高度，单位米，取值[0 – 25.5]米，默认 1.6 米
///Vehicle height in meters [0 – 25.5], default 1.6
@property (nonatomic, assign) CGFloat height;
///车辆宽度，单位米，取值[0 – 25.5]米，默认 2.5 米
///Vehicle width in meters [0 – 25.5], default 2.5
@property (nonatomic, assign) CGFloat width;
///车辆总重，单位吨，取值[0 – 6553.5]吨，默认 0.9 吨
/// Vehicle gross weight in tons [0 – 6553.5], default 0.9
@property (nonatomic, assign) CGFloat load;
///货车核定载重，单位吨，取值[0 – 6553.5]吨，默认 10 吨
/// Rated load capacity in tons [0 – 6553.5], default 10
@property (nonatomic, assign) CGFloat weight;
///车辆轴数，单位个，取值[0 –255]个，默认 2个轴
///Number of axles [0 – 255], default 2
@property (nonatomic, assign) NSInteger axis;
///是否返回扩展信息，默认为 NO （since 7.6.0）
/// Whether to return extension info; default NO (since 7.6.0)
@property (nonatomic, assign) BOOL requireExtension;
@end

#pragma mark - AMapDistanceSearchRequest

///距离查询请求（since 6.1.0）
/// Distance search request (since 6.1.0)
@interface AMapDistanceSearchRequest : AMapSearchObject
///起点坐标数组，最多支持100个点。
///Origin coordinates array, up to 100 points
@property (nonatomic, strong) NSArray<AMapGeoPoint *> *origins;
///终点坐标
///Destination coordinate
@property (nonatomic, strong) AMapGeoPoint *destination;
///路径计算的类型，当type为导航距离时，会考虑路况，故在不同时间请求返回结果可能不同；
/// Distance calculation type; navigation distances consider traffic, so results may vary over time
@property (nonatomic, assign) AMapDistanceSearchType type;
///驾车距离测量策略，参考驾车路径规划。仅当type为AMapDistanceSearchTypeDrive时有效，默认4
/// Driving distance strategy; effective only when type is AMapDistanceSearchTypeDrive, default 4
@property (nonatomic, assign) NSInteger strategy;
///是否返回扩展信息，默认为 NO （since 7.6.0）
/// Whether to return extension info; default NO (since 7.6.0)
@property (nonatomic, assign) BOOL requireExtension;
@end

///距离查询结果（since 6.1.0）
/// Distance search results (since 6.1.0)
@interface AMapDistanceSearchResponse : AMapSearchObject
///距离查询结果 AMapDistanceResult 数组。
/// Distance results array (AMapDistanceResult)
@property (nonatomic, strong) NSArray<AMapDistanceResult *> *results;

@end

#pragma mark - AMapWeatherSearchRequest

///天气查询请求
/// Weather search request
@interface AMapWeatherSearchRequest : AMapSearchObject
///城市名称，支持cityname及adcode
/// City name, supports cityname and adcode
@property (nonatomic, copy)   NSString        *city;
///气象类型，Live为实时天气，Forecast为后三天预报天气，默认为Live
/// Weather type: Live for current weather, Forecast for next 3 days. Default Live
@property (nonatomic, assign) AMapWeatherType  type;
@end

///天气查询返回
/// Weather search response
@interface AMapWeatherSearchResponse : AMapSearchObject
///实时天气数据信息 AMapLocalWeatherLive 数组，仅在请求实时天气时有返回。
/// Live weather data array; returned only for live requests
@property (nonatomic, strong) NSArray<AMapLocalWeatherLive *> *lives;
///预报天气数据信息 AMapLocalWeatherForecast 数组，仅在请求预报天气时有返回
///Forecast weather data array; returned only for forecast requests
@property (nonatomic, strong) NSArray<AMapLocalWeatherForecast *> *forecasts;

@end

#pragma mark - AMapNearbySearchRequest
///附近搜索请求
/// Nearby search request
@interface AMapNearbySearchRequest : AMapSearchObject
///中心点坐标
/// Center point coordinates
@property (nonatomic, copy)   AMapGeoPoint *center;
///查询半径，范围：[0, 10000]，单位：米 [default = 1000]
///Search radius in meters [0,10000], default 1000
@property (nonatomic, assign) NSInteger radius;
///搜索距离类型，默认为直线距离
/// Search distance type; default straight-line
@property (nonatomic, assign) AMapNearbySearchType searchType;
///检索时间范围，超过24小时的数据无法返回，范围[5, 24*60*60] 单位：秒 [default = 1800]
/// Time range in seconds; data older than 24 hours not returned. Default 1800
@property (nonatomic, assign) NSInteger timeRange;
///返回条数，范围[1, 100], 默认30
/// Number of results to return [1,100], default 30
@property (nonatomic, assign) NSInteger limit;
@end

///附近搜索返回
/// Nearby search response
@interface AMapNearbySearchResponse : AMapSearchObject
///结果总条数
///Total result count
@property (nonatomic, assign) NSInteger count;
///周边用户信息 AMapNearbyUserInfo 数组
///Nearby user information array
@property (nonatomic, strong) NSArray<AMapNearbyUserInfo *> *infos;
@end

#pragma mark - AMapCloudSearchBaseRequest

///企业地图搜索请求基类
/// Cloud map search request base class
@interface AMapCloudSearchBaseRequest : AMapSearchObject
///要查询的表格ID, 必选
///Table ID to query (required)
@property (nonatomic, copy) NSString *tableID;
///筛选条件数组, 可选, 说明：\n 1.支持建立索引的字段根据多个条件筛选，多个条件用双&符号连接;\n 2.判断符合支持:>= 大于等于，<= 小于等于，>大于，<小于，= 精确匹配(text索引不可用);\n 3.示例规则：key1=value1&&key2=value2&&lastloctime>=1469817532，示例："name=王师傅|张师傅&&lastloctime>=1469817532
///Filter condition array, optional, description: \ n 1. Fields that support indexing can be filtered based on multiple conditions, which are concatenated with double&symbols; \2. Determine compliance with support:>=greater than or equal to,<=less than or equal to,>greater than,<less than,=exact match (text index not available); \Example rule: key1=value1&&key2=value2&&lastlocatime>=1469817532, Example: "Name=Master Wang | Master Zhang&&lastlocatime>=1469817532
@property (nonatomic, strong) NSArray<NSString *> *filter;
///排序字段名, 可选.\n 说明：\n 1.支持按建立了排序筛选索引的整数或小数字段进行排序：sortFields = "字段名"；\n 2.系统预设的字段(忽略sortType)：_distance：坐标与中心点距离升序排序，仅在周边检索时有效（若其它请求使用会异常返回）；_weight：权重降序排序，当存在keywords时有效；\n；
///Sort field names, optional \Description: \ n 1. Supports sorting by integer or decimal fields that have established a sorting filter index: sortFields="field name"; \ n 2. System preset fields (ignoring sortType): d_stance: coordinates sorted in ascending order of distance from the center point, only valid for surrounding searches (will return an exception if requested otherwise); _Weight: Sort in descending order of weight, valid when keywords exist; \n；
@property (nonatomic, copy) NSString *sortFields;
///可选, 排序方式(默认升序)
///Sort order (optional), default ascending
@property (nonatomic, assign) AMapCloudSortType sortType;
///可选, 每页记录数(每页最大记录数100, 默认20)
/// Records per page (max 100, default 20)
@property (nonatomic, assign) NSInteger offset;
///可选, 当前页数(>=1, 默认1)
/// Current page (>=1, default 1)
@property (nonatomic, assign) NSInteger page;
@end

#pragma mark - AMapCloudPlaceAroundSearchRequest

///企业地图周边搜请求
/// Cloud map POI around search request
@interface AMapCloudPOIAroundSearchRequest : AMapCloudSearchBaseRequest
///必填，中心点坐标。
/// Center point coordinates (required)
@property (nonatomic, copy)   AMapGeoPoint *center;
///可选，查询半径（默认值为3000），单位：米
///Search radius in meters (optional), default 3000
@property (nonatomic, assign) NSInteger     radius;
///可选，搜索关键词。\n 说明：1. 只支持建立过文本索引的字段查询/n 2.支持关键字模糊检索，即对建立【文本索引字段】对应列内容进行模糊检索；如keywords=工商银行，检索返回已建立文本索引列值中包含“工商”或者“银行”或者“工商银行”关键字的POI结果集。/n 3.支持关键字多值模糊检索；如keywords=招商银行&&华夏银行&&工商银行，检索返回已建立索引列值中包含“招商银行”或者“华夏银行”或者“工商银行”的POI结果集，不会返回检索词切分后，如仅包含“招商”或者“银行”的POI集
///Optional, search for keywords. \Explanation: 1 Only supports field queries that have established text indexes. 2. Supports keyword fuzzy retrieval, which means conducting fuzzy retrieval on the corresponding column content of the established text index field; If keywords=Industrial and Commercial Bank of China, retrieve the POI result set that contains the keywords "Industrial and Commercial Bank of China", "Bank", or "Industrial and Commercial Bank of China" in the established text index column values. /3. Support keyword multi value fuzzy retrieval; If keywords=China Merchants Bank&Huaxia Bank&Industrial and Commercial Bank of China, the search will return POI result sets that contain "China Merchants Bank" or "Huaxia Bank" or "Industrial and Commercial Bank" in the established index column values. The search term segmentation will not be returned, such as POI sets that only contain "China Merchants Bank" or "Bank"
@property (nonatomic, copy) NSString *keywords;
@end

///企业地图polygon区域查询请求
/// AMap Cloud POI polygon search request
@interface AMapCloudPOIPolygonSearchRequest : AMapCloudSearchBaseRequest
///必填，多边形。
///Required. Polygon.
@property (nonatomic, copy) AMapGeoPolygon *polygon;
///可选，搜索关键词。\n 说明：1. 只支持建立过文本索引的字段查询/n 2.支持关键字模糊检索，即对建立【文本索引字段】对应列内容进行模糊检索；如keywords=工商银行，检索返回已建立文本索引列值中包含“工商”或者“银行”或者“工商银行”关键字的POI结果集。/n 3.支持关键字多值模糊检索；如keywords=招商银行&&华夏银行&&工商银行，检索返回已建立索引列值中包含“招商银行”或者“华夏银行”或者“工商银行”的POI结果集，不会返回检索词切分后，如仅包含“招商”或者“银行”的POI集
///Optional, search for keywords. \Explanation: 1 Only supports field queries that have established text indexes. 2. Supports keyword fuzzy retrieval, which means conducting fuzzy retrieval on the corresponding column content of the established text index field; If keywords=Industrial and Commercial Bank of China, retrieve the POI result set that contains the keywords "Industrial and Commercial Bank of China", "Bank", or "Industrial and Commercial Bank of China" in the established text index column values. /3. Support keyword multi value fuzzy retrieval; If keywords=China Merchants Bank&Huaxia Bank&Industrial and Commercial Bank of China, the search will return POI result sets that contain "China Merchants Bank" or "Huaxia Bank" or "Industrial and Commercial Bank" in the established index column values. The search term segmentation will not be returned, such as POI sets that only contain "China Merchants Bank" or "Bank"
@property (nonatomic, copy) NSString *keywords;
@end

///企业地图ID查询请求
/// AMap Cloud POI ID search request
@interface AMapCloudPOIIDSearchRequest : AMapCloudSearchBaseRequest
///必填,POI的ID
///Required. POI ID
@property (nonatomic, assign) NSInteger uid;
@end

///企业地图本地查询请求
/// AMap Cloud POI local search request
@interface AMapCloudPOILocalSearchRequest : AMapCloudSearchBaseRequest
///可选，搜索关键词。\n 说明：1. 只支持建立过文本索引的字段查询/n 2.支持关键字模糊检索，即对建立【文本索引字段】对应列内容进行模糊检索；如keywords=工商银行，检索返回已建立文本索引列值中包含“工商”或者“银行”或者“工商银行”关键字的POI结果集。/n 3.支持关键字多值模糊检索；如keywords=招商银行&&华夏银行&&工商银行，检索返回已建立索引列值中包含“招商银行”或者“华夏银行”或者“工商银行”的POI结果集，不会返回检索词切分后，如仅包含“招商”或者“银行”的POI集
///Optional, search for keywords. \Explanation: 1 Only supports field queries that have established text indexes. 2. Supports keyword fuzzy retrieval, which means conducting fuzzy retrieval on the corresponding column content of the established text index field; If keywords=Industrial and Commercial Bank of China, retrieve the POI result set that contains the keywords "Industrial and Commercial Bank of China", "Bank", or "Industrial and Commercial Bank of China" in the established text index column values. /3. Support keyword multi value fuzzy retrieval; If keywords=China Merchants Bank&Huaxia Bank&Industrial and Commercial Bank of China, the search will return POI result sets that contain "China Merchants Bank" or "Huaxia Bank" or "Industrial and Commercial Bank" in the established index column values. The search term segmentation will not be returned, such as POI sets that only contain "China Merchants Bank" or "Bank"
@property (nonatomic, copy) NSString *keywords;
///必填，城市名称\n 说明：\n 1. 支持全国/省/市/区县行政区划范围的检索；\n 2. city = "全国"，即对用户全表搜索；\n 3. 当city值设置非法或不正确时，按照 city = "全国"返回。
///Required. City name. Supports nationwide/province/city/district searches. Use "全国" for full-table; defaults to "nationwide" if invalid.
@property (nonatomic, copy) NSString *city;
@end

///企业地图搜索返回
/// AMap Cloud POI search response
@interface AMapCloudPOISearchResponse : AMapSearchObject
///返回结果总数目
/// Total number of results returned
@property (nonatomic, assign) NSInteger  count;
///返回的结果, AMapCloudPOI 数组
///Returned results, array of AMapCloudPOI
@property (nonatomic, strong) NSArray<AMapCloudPOI *>   *POIs;
@end

#pragma mark - AMapShareSearchBaseRequest

///短串分享搜索请求基类, 请使用具体的子类。
/// Share shortlink search request base class — use specific subclasses
@interface AMapShareSearchBaseRequest : AMapSearchObject
@end

///位置短串分享请求
/// Location shortlink share request
@interface AMapLocationShareSearchRequest : AMapShareSearchBaseRequest
///必填, 位置坐标
/// Required. Location coordinate
@property (nonatomic, copy) AMapGeoPoint *location;
///位置名称，请不要包含【,%&@#】等特殊符号
///Location name. Do not include special characters like [, % & @ #]
@property (nonatomic, copy) NSString     *name;
@end

///兴趣点短串分享请求
/// POI shortlink share request
@interface AMapPOIShareSearchRequest : AMapShareSearchBaseRequest
///POI的ID，如果有ID则指定POI，否则按name查询。
/// POI ID. If provided, use the POI directly; otherwise search by name.
@property (nonatomic, copy) NSString     *uid;
///坐标
///Coordinates
@property (nonatomic, copy) AMapGeoPoint *location;
///名称，请不要包含【,%&@#】等特殊符号。
///Name. Do not include special characters like [, % & @ #]
@property (nonatomic, copy) NSString     *name;
///地址，请不要包含【,%&@#】等特殊符号。
/// Address. Do not include special characters like [, % & @ #]
@property (nonatomic, copy) NSString     *address;
@end

///路径规划短串分享请求
/// Route planning shortlink share request
@interface AMapRouteShareSearchRequest : AMapShareSearchBaseRequest
///默认为0\n 驾车:0-速度最快（时间）;\n 1-避免收费（不走收费路段的最快道路）;\n 2-距离优先;\n 3-不走高速;\n 4-结合实时交通（躲避拥堵）;\n 5-不走高速且避免收费;\n 6-不走高速且躲避拥堵;\n 7-躲避收费和拥堵;\n 8-不走高速且躲避收费和拥堵\n\n 公交:0-最快捷;\n 1-最经济;\n 2-最少换乘;\n 3-最少步行;\n 4-最舒适;\n 5-不乘地铁;\n\n 步行，无策略，均一样
/// Default is 0.\n+/// Driving: 0 - fastest (time); 1 - avoid tolls (fastest route without tolls); 2 - distance priority; 3 - avoid expressways; 4 - consider real-time traffic (avoid congestion); 5 - avoid expressways and tolls; 6 - avoid expressways and congestion; 7 - avoid tolls and congestion; 8 - avoid expressways and avoid tolls and congestion.\n+///\n+/// Transit: 0 - fastest; 1 - most economical; 2 - least transfers; 3 - least walking; 4 - most comfortable; 5 - avoid subway.\n+///\n+/// Walking: no strategy, all the same.
@property (nonatomic, assign) NSInteger     strategy; 
///Route的type，默认为0，超出范围为0.\n 0为驾车，\n 1为公交，\n 2为步行
/// Route type: 0 driving, 1 transit, 2 walking (default 0)
@property (nonatomic, assign) NSInteger     type;

///起点坐标
///Start coordinate
@property (nonatomic, copy)   AMapGeoPoint *startCoordinate;
///终点坐标
///Destination coordinate
@property (nonatomic, copy)   AMapGeoPoint *destinationCoordinate;
///起点名称，默认为“已选择的位置”，请不要包含【,%&@#】等特殊符号
///Start name (default: "Selected location"). Avoid special characters [, % & @ #]
@property (nonatomic, copy)   NSString     *startName;
///终点名称，默认为“已选择的位置”，请不要包含【,%&@#】等特殊符号
////// Destination name (default: "Selected location"). Avoid special characters [, % & @ #]
@property (nonatomic, copy)   NSString     *destinationName;
@end

///导航短串分享请求
///Navigation short string sharing request
@interface AMapNavigationShareSearchRequest : AMapShareSearchBaseRequest

///默认为0，超出范围为0\n 驾车:0-速度最快（时间）;\n 1-避免收费（不走收费路段的最快道路）;\n 2-距离优先;\n 3-不走高速;\n 4-结合实时交通（躲避拥堵）;\n 5-不走高速且避免收费;\n 6-不走高速且躲避拥堵;\n 7-躲避收费和拥堵;\n 8-不走高速且躲避收费和拥堵
///Default is 0, out of range is 0. Driving: 0-fastest speed (time); \N 1- Avoid toll collection (take the fastest road without toll collection); \N 2- Distance priority; \N 3- Do not take the highway; \4- Combining real-time traffic (avoiding congestion); \N 5- Do not take highways and avoid tolls; \N 6- Do not take the highway and avoid congestion; \N 7- Avoid tolls and congestion; \N 8- Do not take highways and avoid tolls and congestion
@property (nonatomic, assign) NSInteger     strategy;
///起点坐标，若跳转到高德地图，默认更换为定位坐标
///Start coordinate (may be replaced by device location when opening AMap)
@property (nonatomic, copy)   AMapGeoPoint *startCoordinate;
///终点坐标
///Destination coordinate
@property (nonatomic, copy)   AMapGeoPoint *destinationCoordinate;
@end

///导航短串分享响应
///Navigation short string sharing response
@interface AMapShareSearchResponse : AMapSearchObject
///转换后的短串
///Converted short link URL
@property (nonatomic, copy) NSString *shareURL;
@end

///未来路线规划（since 6.9.0）
///Future Route Planning (since 6.9.0)
@interface AMapFutureRouteSearchRequest : AMapRouteSearchBaseRequest
///出发时间 单位为秒
/// Departure time in seconds
@property (nonatomic, copy) NSString *beginTime;
///时间间隔 单位为秒
///Time interval in seconds
@property (nonatomic, assign) NSInteger interval;
///时间点个数,最多48个
///Number of time points (max 48)
@property (nonatomic, assign) NSInteger timeCount;
/**
 未来路线规划策略，默认策略为0。
 1，返回的结果考虑路况，尽量躲避拥堵而规划路径，与高德地图的“躲避拥堵”策略一致
 2，返回的结果不走高速，与高德地图“不走高速”策略一致
 3，返回的结果尽可能规划收费较低甚至免费的路径，与高德地图“避免收费”策略一致
 4，返回的结果考虑路况，尽量躲避拥堵而规划路径，并且不走高速，与高德地图的“躲避拥堵&不走高速”策略一致
 5，返回的结果尽量不走高速，并且尽量规划收费较低甚至免费的路径结果，与高德地图的“避免收费&不走高速”策略一致
 6，返回路径规划结果会尽量的躲避拥堵，并且规划收费较低甚至免费的路径结果，与高德地图的“躲避拥堵&避免收费”策略一致
 7，返回的结果尽量躲避拥堵，规划收费较低甚至免费的路径结果，并且尽量不走高速路，与高德地图的“避免拥堵&避免收费&不走高速”策略一致
 8，返回的结果会优先选择高速路，与高德地图的“高速优先”策略一致
 9，返回的结果会优先考虑高速路，并且会考虑路况躲避拥堵，与高德地图的“躲避拥堵&高速优先”策略一致
 10，不考虑路况，返回速度最优、耗时最短的路线，但是此路线不一定距离最短
 11，避让拥堵&速度优先&避免收费
 The default strategy for future route planning is 0.
 1. The returned result takes into account road conditions and plans a path to avoid congestion as much as possible, consistent with the "avoid congestion" strategy of Amap
 2. The returned result does not take the highway, consistent with the "do not take the highway" strategy of Amap
 3. The returned result should be planned as low or even free as possible, consistent with the "avoid charging" strategy of Amap
 4. The returned result considers road conditions, tries to avoid congestion and plan a path, and does not take highways, which is consistent with the "Avoid Congestion&Do Not Take Highways" strategy of Amap
 5. The returned result should avoid taking the highway as much as possible and plan a path with lower or even free tolls, consistent with the "avoid tolls&do not take highways" strategy of Gaode Maps
 6. The return path planning results will try to avoid congestion as much as possible, and plan paths with lower or even free fees, consistent with the "Avoid Congestion&Avoid Charging" strategy of Amap
 7. The returned results should avoid congestion as much as possible, plan routes with lower or even free charges, and avoid taking highways as much as possible, consistent with the "avoid congestion&avoid charging&do not take highways" strategy of Amap
 8. The returned result will prioritize the highway, consistent with the "highway priority" strategy of Amap
 9. The returned result will prioritize highways and consider road conditions to avoid congestion, consistent with the "Avoid Congestion&Highway Priority" strategy of Amap
 10. Regardless of road conditions, return to the route with the best speed and shortest time, but this route may not necessarily have the shortest distance
 11. Avoid congestion, prioritize speed, and avoid charging
 */
@property (nonatomic, assign) NSInteger strategy;
///出发点 POI ID
///Origin POI ID
@property (nonatomic, copy) NSString *originId;
///目的地 POI ID
/// Destination POI ID
@property (nonatomic, copy) NSString *destinationId;
///出发点POI类型编码
/// Origin POI type code
@property (nonatomic, copy) NSString *origintype;
///目的地POI类型编码
///Destination POI type code
@property (nonatomic, copy) NSString *destinationtype;
///终点的父POI ID
///Parent POI ID for destination
@property (nonatomic, copy) NSString *parentId;

/////是否返回扩展信息，默认为 NO
///Whether to return extended information, default is NO
//@property (nonatomic, assign) BOOL requireExtension;
///车牌省份，用汉字填入车牌省份缩写。用于判断是否限行
///License plate province, fill in the abbreviation of the license plate province in Chinese characters. Used to determine whether there are traffic restrictions
@property (nonatomic, copy) NSString *plateProvince;
///车牌详情,填入除省份及标点之外的字母和数字（需大写）。用于判断是否限行。
///License plate details, fill in letters and numbers (capitalized) except for province and punctuation. Used to determine whether there are restrictions on driving.
@property (nonatomic, copy) NSString *plateNumber;
/**
 驾车路径规划车辆类型，默认策略为0。
 0：普通汽车(默认值);
 1：纯电动车;
 2：插电混动车
 The default strategy for vehicle type in driving path planning is 0.
 0: Ordinary car (default value);
 1: Pure electric vehicles;
 2: Plug in hybrid car
 */
@property (nonatomic, assign) NSInteger cartype;
@end

///未来路线规划（since 6.9.0）
///Future Route Planning (since 6.9.0)
@interface AMapFutureRouteSearchResponse : AMapSearchObject
///路径规划方案,只会返回AMapPath中的distance、totalTrafficLights、steps
/// Array of route plans; only distance, totalTrafficLights and steps fields in AMapPath are returned
@property (nonatomic, strong) NSArray<AMapPath *> *paths;
///不同时间的规划以及信息列表
/// Time-specific planning information list
@property (nonatomic, strong) NSArray<AMapFutureTimeInfo *> *timeInfos;
@end

/// 充电站搜索（since 9.7.0）
/// Charge station search request/response (since 9.7.0)
@interface AMapChargeStationSearchRequest : AMapSearchObject
@end

/// 充电站搜索（since 9.7.0）
/// Charge station search request/response (since 9.7.0)
@interface AMapChargeStationSearchResponse : AMapSearchObject
@end
