//
//  BMKWalkCycleNavigationOptions.h
//  BaiduMapAPI_WalkNavi
//
//  Created by zhaoxiangru on 2024/1/9.
//  Copyright © 2024 Baidu. All rights reserved.
//

#import <Foundation/Foundation.h>
#import "BMKWalkCycleNavigationDisplayOption.h"
#import "BMKWalkNavigationNPCOption.h"
#import "BMKWalkNavigationNPCGuider.h"
#import "BMKAuthorizeServiceModel.h"
NS_ASSUME_NONNULL_BEGIN

@interface BMKWalkCycleNavigationOptions : NSObject
/// 步骑行导航UI定制化设置，默认nil
@property(nonatomic, strong, nullable) BMKWalkCycleNavigationDisplayOption *displayOption;
/// 步行导航NPC定制化设置，默认nil
@property(nonatomic, strong, nullable) BMKWalkNavigationNPCOption *npcOption;
/// 步骑行导航多实例用户授权设置,默认为公共BMKCommonInfo中的信息
@property(nonatomic, strong, nullable) BMKAuthorizeUserInfo *authorizeOption;
@end

NS_ASSUME_NONNULL_END
