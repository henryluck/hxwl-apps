//
//  BMKWalkCycleNavigationData.h
//  BaiduMapAPI_WalkNavi
//
//  Created by baidu on 2024/3/1.
//  Copyright © 2024 Baidu. All rights reserved.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BMKWalkCycleNavigationData : NSObject

/// 绑定道路后的经纬度
@property (nonatomic, assign) CLLocationCoordinate2D location;

/// 原始经纬度
@property (nonatomic, assign) CLLocationCoordinate2D origLocation;

/// 原始GPS精度
@property (nonatomic, assign) float origPrecision;

/// 原始GPS速度m/s
@property (nonatomic, assign) float origSpeed;

/// 原始GPS角度
@property (nonatomic, assign) float origAngle;

/// 绑定道路后的方向
@property (nonatomic, assign) CGFloat direction;

/// 绑路索引
@property (nonatomic, assign) NSInteger linkId;
@end

NS_ASSUME_NONNULL_END
