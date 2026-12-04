//
//  BMKCommonInfo.h
//  BaseComponent
//
//  Created by zhaoxiangru on 2024/1/18.
//  Copyright © 2024 Baidu. All rights reserved.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BMKCommonInfo : NSObject
/// 公共AK信息,Since 6.6.2
+ (NSString *)getCommonAK;

/// 公共互联设备ID信息,Since 6.6.2
+ (NSString *)getCommonShareDeviceID;
+ (void)setCommonShareDeviceID:(NSString *)shareDeviceID;

/// 地图开放平台使用到的唯一标识符，,Since 6.6.2
+ (NSString *)getCUID;
@end

NS_ASSUME_NONNULL_END
