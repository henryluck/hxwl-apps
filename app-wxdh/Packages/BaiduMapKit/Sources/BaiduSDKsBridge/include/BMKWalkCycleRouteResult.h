//
//  BMKWalkCycleRouteResult.h
//  BaiduMapAPI_WalkNavi
//
//  Created by baidu on 2024/2/5.
//  Copyright © 2024 Baidu. All rights reserved.
//

#import <Foundation/Foundation.h>
#import "BMKTypes.h"
#import "BMKWalkCycleDefine.h"

NS_ASSUME_NONNULL_BEGIN
@interface BMKWalkCycleRouteStep : NSObject
/// 导航机动类型信息
@property (nonatomic, assign) BMKWalkCycleGuideKind guideKind;
/// 路名
@property (nonatomic, copy) NSString *roadName;
/// 当前step距离，单位米
@property (nonatomic, assign) NSUInteger distance;
/// 当前路段的坐标集合
@property (nonatomic, strong) NSArray<NSValue *> *coordinates;
@end

@interface BMKWalkCycleRouteResult : NSObject

/// 路线长度 单位： 米
@property (nonatomic, assign) NSUInteger distance;
/// 路线耗时 单位： 秒
@property (nonatomic, assign) NSUInteger duration;
/// 红绿灯个数
@property (nonatomic, assign) NSUInteger lightCount;
/// 路段所经过的坐标集合
@property (nonatomic, strong) NSArray<NSValue *> *positions;
/// 路线分段信息
@property (nonatomic, strong) NSArray<BMKWalkCycleRouteStep *> *routeSteps;
@end


NS_ASSUME_NONNULL_END
