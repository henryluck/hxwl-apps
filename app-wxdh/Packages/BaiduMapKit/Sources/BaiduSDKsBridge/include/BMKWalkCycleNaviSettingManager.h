//
//  BMKWalkCycleNaviSettingManager.h
//  BaiduMapAPI_WalkNavi
//
//  Created by zhaoxiangru on 2025/1/20.
//  Copyright © 2025 Baidu. All rights reserved.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BMKWalkCycleNaviSettingManager : NSObject
/// 是否打开震动效果，默认YES
@property (nonatomic, assign) BOOL vibrationEnable;
/// 是否打开路口放大效果，默认YES
@property (nonatomic, assign) BOOL openCrossMapLevel;
@end

NS_ASSUME_NONNULL_END
