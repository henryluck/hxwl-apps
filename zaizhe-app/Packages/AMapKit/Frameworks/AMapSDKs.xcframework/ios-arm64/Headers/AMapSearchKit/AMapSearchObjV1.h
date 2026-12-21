//
//  AMapSearchObjV1.h
//  AMapSearchKit
//
//  Created by xiaoming han on 15/7/22.
//  Copyright (c) 2015年 Amap. All rights reserved.
//

/* 该文件定义了搜索请求和返回对象。*/
/* This file defines search request and response objects. */

#import <Foundation/Foundation.h>
#import "AMapCommonObj.h"
#import "AMapSearchObj.h"
#pragma mark - AMapPOISearchBaseRequestV1

///POI搜索请求基类
/// Base class for POI search requests
@interface AMapPOISearchBaseRequestV1 : AMapSearchObject
///类型，多个类型用“|”分割 可选值:文本分类、分类代码
/// Types separated by "|". Optional values: text category or category code.
@property (nonatomic, copy)   NSString  *types;
///排序规则, 0-距离排序；1-综合排序, 默认0
/// Sorting rule: 0 distance, 1 comprehensive. Default is 0.
@property (nonatomic, assign) NSInteger  sortrule;
///每页记录数, 范围1-25, [default = 20]
/// Number of records per page, range 1-25, default 20.
@property (nonatomic, assign) NSInteger  offset;
///当前页数, 范围1-100, [default = 1]
/// Current page number, range 1-100, default 1.
@property (nonatomic, assign) NSInteger  page;
///建筑物POI编号，传入建筑物POI之后，则只在该建筑物之内进行搜索（since 4.5.0）
/// Building POI ID. When provided, search is limited to that building (since 4.5.0).
@property (nonatomic, copy) NSString *building;
///是否返回扩展信息，默认为 NO。
/// Whether to return extension information. Default is NO.
@property (nonatomic, assign) BOOL requireExtension;
///是否返回子POI，默认为 NO。
/// Whether to return sub-POIs. Default is NO.
@property (nonatomic, assign) BOOL requireSubPOIs;
@end

///POI ID搜索请求
/// POI ID search request
@interface AMapPOIIDSearchRequestV1 : AMapPOISearchBaseRequestV1
///POI全局唯一ID
/// Global unique POI ID
@property (nonatomic, copy) NSString *uid; 
@end

///POI关键字搜索
/// POI keyword search request
@interface AMapPOIKeywordsSearchRequestV1 : AMapPOISearchBaseRequestV1
///查询关键字，多个关键字用“|”分割
/// Search keywords. Multiple keywords separated by "|".
@property (nonatomic, copy)   NSString *keywords; 
///查询城市，可选值：cityname（中文或中文全拼）、citycode、adcode.(注：台湾省的城市一律设置为【台湾】，不具体到市。)
/// City query. Optional values: cityname (Chinese or pinyin), citycode, adcode. For Taiwan, use "台湾" only.
@property (nonatomic, copy)   NSString *city;
///强制城市限制功能 默认NO，例如：在上海搜索天安门，如果citylimit为true，将不返回北京的天安门相关的POI
/// Force city restriction. Default NO. For example, searching Tiananmen in Shanghai will not return Beijing Tiananmen if cityLimit is true.
@property (nonatomic, assign) BOOL cityLimit;
///设置后，如果sortrule==0，则返回结果会按照距离此点的远近来排序,since 5.2.1
/// When set and sortrule == 0, results are sorted by distance from this point (since 5.2.1).
@property (nonatomic, strong) AMapGeoPoint *location;

@end

///POI周边搜索
/// POI around search request
@interface AMapPOIAroundSearchRequestV1 : AMapPOISearchBaseRequestV1
///查询关键字，多个关键字用“|”分割
/// Search keywords. Multiple keywords separated by "|".
@property (nonatomic, copy)   NSString     *keywords; 
///中心点坐标
/// Center point coordinate.
@property (nonatomic, copy)   AMapGeoPoint *location; 
///查询半径，范围：0-50000，单位：米 [default = 1500]
/// Search radius, range 0-50000 meters, default 1500.
@property (nonatomic, assign) NSInteger     radius;
///查询城市，可选值：cityname（中文或中文全拼）、citycode、adcode。注：当用户指定的经纬度和city出现冲突，若范围内有用户指定city的数据，则返回相关数据，否则返回为空。（since 5.7.0）
/// City query. Optional values: cityname (Chinese or pinyin), citycode, adcode. If latitude/longitude conflicts with city, returns matching city data if available, otherwise returns empty (since 5.7.0).
@property (nonatomic, copy)   NSString     *city;
///是否对结果进行人工干预，如火车站，原因为poi较为特殊，结果存在人工干预，干预结果优先，所以距离优先的排序未生效,默认为YES (since 7.4.0)
/// Whether to apply manual intervention to results. For special POIs like train stations, intervention results take precedence and distance sorting may not apply. Default is YES (since 7.4.0).
@property (nonatomic, assign) BOOL special;

@end

///POI多边形搜索
/// POI polygon search request
@interface AMapPOIPolygonSearchRequestV1 : AMapPOISearchBaseRequestV1
///查询关键字，多个关键字用“|”分割
/// Search keywords. Multiple keywords separated by "|".
@property (nonatomic, copy) NSString       *keywords; 
///多边形
/// Polygon
@property (nonatomic, copy) AMapGeoPolygon *polygon; 
@end

///POI搜索返回
/// POI search response
@interface AMapPOISearchResponseV1 : AMapSearchObject
///返回的POI数目
/// Number of returned POIs
@property (nonatomic, assign) NSInteger       count; 
///关键字建议列表和城市建议列表
/// Keyword and city suggestion lists
@property (nonatomic, strong) AMapSuggestion *suggestion; 
///POI结果，AMapPOI 数组
/// POI results, array of AMapPOI
@property (nonatomic, strong) NSArray<AMapPOI *> *pois; 
@end
