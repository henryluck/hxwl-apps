//
//  BMKWalkNaviLaunchParam.h
//  WalkCycleComponent
//
//  Created by Xin,Qi on 24/01/2018.
//  Copyright © 2018 Baidu. All rights reserved.
//

#import <Foundation/Foundation.h>

#import <CoreLocation/CoreLocation.h>

#import "BMKWalkCycleDefine.h"
#import "BMKWalkNaviRouteNodeInfo.h"
NS_ASSUME_NONNULL_BEGIN 
/// 算路起始点设置类
@interface BMKWalkNaviLaunchParam : NSObject

/// 算路起点参数
@property (nonatomic, strong) BMKWalkNaviRouteNodeInfo *startNode;

/// 算路终点参数
@property (nonatomic, strong) BMKWalkNaviRouteNodeInfo *endNode;

/// 算路途径点参数
/// 注：最多支持15个途经点
@property (nonatomic, copy) NSArray<BMKWalkNaviRouteNodeInfo *> * _Nullable viaNodes;

@end
NS_ASSUME_NONNULL_END
