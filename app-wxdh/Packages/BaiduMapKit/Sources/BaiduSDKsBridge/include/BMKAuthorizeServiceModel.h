//
//  BMKAuthorizeServiceModel.h
//  BaiduMapAPI_WalkNavi
//
//  Created by zhaoxiangru on 2023/12/22.
//  Copyright © 2023 Baidu. All rights reserved.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSUInteger, BMKAuthorizeServiceType) {
    BMKAuthorizeServiceTypeALL = 0,             /// 所有服务
    BMKAuthorizeServiceTypeNaviMulti = 1,       /// 多实例服务
    BMKAuthorizeServiceTypeNaviGuideInfo = 2,   /// 诱导信息服务
};

/// License Request 请求状态码
typedef NS_ENUM(NSUInteger, BMKLicenseRequestErrorCode) {
    BMK_LICENSE_REQUEST_NO_ERROR = 0,          ///< 正常返回
    BMK_LICENSE_REQUEST_INNER_ERROR,           ///< 服务内部错误
    BMK_LICENSE_REQUEST_PARAMETER_ERROR,       ///< 参数错误
    BMK_LICENSE_REQUEST_MODE_ERROR = 3,        ///< 没有设置型号
    BMK_LICENSE_REQUEST_TIME_INVALID = 7,      ///< 时间无效
    BMK_LICENSE_REQUEST_SIGN_INVALID = 8,      ///< sign错误
    BMK_LICENSE_REQUEST_TOKEN_INVALID = 9,     ///< token无效
    BMK_LICENSE_REQUEST_AK_INVALID = 10,       ///< ak无效
    BMK_LICENSE_REQUEST_COMPANY_ID_INVALID = 11, ///< 厂商标识无效
    BMK_LICENSE_REQUEST_NETWOKR_ERROR = 100,   ///< 网络错误
    BMK_LICENSE_REQUEST_NETWOKR_TIMEOUT,       ///< 网络连接超时
    BMK_LICENSE_REQUEST_SERVER_ERROR,          ///< 服务器错误
    BMK_LICENSE_REQUEST_UNKNOWN_ERROR = 1000,   ///< 未知错误
    BMK_LICENSE_REQUEST_Multi_SERVER_ERROR = 1007   ///< 所申请一个或多个服务LICENSE没有权限
};

/// License service 授权服务错误码
typedef NS_ENUM(NSUInteger, BMKLicenseServiceErrorCode) {
    BMK_LICENSE_SERVICE_NO_ERROR = 0,          ///< 正常返回
    BMK_LICENSE_SERVICE_INNER_ERROR,           ///< 服务内部错误
    BMK_LICENSE_SERVICE_PARAMETER_ERROR,       ///< 参数错误
    BMK_LICENSE_SERVICE_MODE_ERROR = 3,        ///< 没有设置型号
    BMK_LICENSE_SERVICE_NO_QUOTA,              ///< 没有quota
    BMK_LICENSE_SERVICE_QUOTA_NO_ENOUGH,       ///< quota不够
    BMK_LICENSE_SERVICE_QUOTA_INVALID = 6,     ///< quota无效
    BMK_LICENSE_SERVICE_TIME_INVALID = 7,      ///< 时间无效
    BMK_LICENSE_SERVICE_SIGN_INVALID = 8,      ///< sign错误
    BMK_LICENSE_SERVICE_TOKEN_INVALID = 9,     ///< token无效
    BMK_LICENSE_SERVICE_AK_INVALID = 10,       ///< ak无效
    BMK_LICENSE_SERVICE_COMPANY_ID_INVALID = 11, ///< 厂商标识无效
    BMK_LICENSE_SERVICE_NO_ACTIVE = 12,   ///< 未激活
    BMK_LICENSE_SERVICE_UNKNOWN_ERROR = 1000,   ///< 未知错误
};

@interface BMKAuthorizeUserInfo : NSObject
/// AK信息，默认为SDK鉴权时传入的AK
@property(nonatomic, copy, readonly) NSString *ak;
/// 设备ID信息，默认为BMKCommonInfo中的互联设备ID信息shareDeviceID
@property(nonatomic, copy, nullable) NSString *deviceID;
@end

@interface BMKAuthorizeServiceStatus : NSObject
/// 授权服务
@property(nonatomic, assign) BMKAuthorizeServiceType authorizeServiceType;
/// 授权状态,0:成功 1:封禁 2:过期
@property(nonatomic, assign) NSInteger authorizeStatus;
/// license校验是否通过
@property(nonatomic, assign) BOOL licenseVerification;
@end

@interface BMKAuthorizeServiceError : NSObject
/// 授权服务
@property(nonatomic, assign) BMKAuthorizeServiceType authorizeServiceType;
/// 授权请求错误码
@property(nonatomic, assign) BMKLicenseServiceErrorCode authorizeErrorCode;
/// 授权请求错误码描述
@property(nonatomic, copy) NSString *authorizeErrorMessage;
@end

@interface BMKAuthorizeServiceResult : NSObject
/// 授权状态列表
@property(nonatomic, strong) NSArray<BMKAuthorizeServiceStatus *> *authorizeServiceStatus;
/// 服务授权错误码
@property(nonatomic, strong) NSArray< BMKAuthorizeServiceError *> *authorizeServiceErrors;
@end

typedef void(^BMKAuthorizeCompletionBlock)(BMKLicenseRequestErrorCode errorCode, BMKAuthorizeServiceResult* _Nullable result);

NS_ASSUME_NONNULL_END
