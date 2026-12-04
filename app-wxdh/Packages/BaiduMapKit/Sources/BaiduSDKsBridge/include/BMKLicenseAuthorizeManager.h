//
//  BMKLicenseAuthorizeManager.h
//  BaiduMapAPI_WalkNavi
//
//  Created by zhaoxiangru on 2023/12/20.
//  Copyright © 2023 Baidu. All rights reserved.
//

#import <Foundation/Foundation.h>
#import "BMKAuthorizeServiceModel.h"

@class BMKLicenseModel;
NS_ASSUME_NONNULL_BEGIN

@interface BMKLicenseAuthorizeManager : NSObject
/// 当前授权设备信息
@property (nonatomic, readonly) BMKAuthorizeUserInfo *authorizeUserInfo;

/// 单例
+ (instancetype)sharedManager;

/// 授权请求，只请求和返回单个服务授权状态
/// serviceType 业务服务,BMKAuthorizeServiceTypeALL为所有服务
/// userInfo 用户设备信息
/// needActive 是否需SDK端上激活，YES：端上主动激活操作并校验，消耗lincese配额 NO：端上仅拉取lincese信息做校验，不做激活操作
/// completion 授权完成回调，包含授权错误码和单个服务授权状态
- (void)authorizeLicenseWithServiceType:(BMKAuthorizeServiceType)serviceType userInfo:(BMKAuthorizeUserInfo *)userInfo needActive:(BOOL)needActive completion:(BMKAuthorizeCompletionBlock)completion;

/// 检测当前设备单个服务是否有权限
/// @return YES 有；NO 没有
- (BOOL)checkAuthorizeLicensePermissionWithServiceType:(BMKAuthorizeServiceType)serviceType userInfo:(BMKAuthorizeUserInfo *)userInfo;
@end

NS_ASSUME_NONNULL_END
