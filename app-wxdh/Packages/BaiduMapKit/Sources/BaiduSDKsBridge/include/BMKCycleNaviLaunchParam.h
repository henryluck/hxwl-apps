//
//  BMKCycleNaviLaunchParam.h
//  WalkCycleComponent
//
//  Created by Xin,Qi on 24/01/2018.
//  Copyright © 2018 Baidu. All rights reserved.
//

#import <Foundation/Foundation.h>
#import <CoreLocation/CoreLocation.h>
#import "BMKWalkCycleDefine.h"
#import "BMKCycleNaviRouteNodeInfo.h"
NS_ASSUME_NONNULL_BEGIN 
/// 算路起始点设置类
@interface BMKCycleNaviLaunchParam : NSObject

/// 骑行类型，分别为普通骑行，电动车骑行
@property (nonatomic, assign) BMKWalkCycleNavigationType naviType;

/// 算路起点参数
@property (nonatomic, strong) BMKCycleNaviRouteNodeInfo *startNode;

/// 算路终点参数
@property (nonatomic, strong) BMKCycleNaviRouteNodeInfo *endNode;

/// 算路途径点参数
/// 注：最多支持15个途经点
@property (nonatomic, copy, nullable) NSArray<BMKCycleNaviRouteNodeInfo *> *viaNodes;
///算路路线偏好参数
/// 默认为0代表智能推荐路线  3代表规避逆行
@property (nonatomic, copy) NSString *roadPrefer;

@end
NS_ASSUME_NONNULL_END
