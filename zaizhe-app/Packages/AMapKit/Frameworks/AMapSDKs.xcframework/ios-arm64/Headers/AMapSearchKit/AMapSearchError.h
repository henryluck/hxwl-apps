//
//  AMapSearchError.h
//  AMapSearchKit
//
//  Created by xiaoming han on 15/7/29.
//  Copyright (c) 2015年 Amap. All rights reserved.
//

#ifndef AMapSearchKit_AMapSearchError_h
#define AMapSearchKit_AMapSearchError_h

///AMapSearch errorDomain
extern NSString * const AMapSearchErrorDomain;

///注意：增加errorCode时，需增加code对应详细说明信息errorInfoWithCode
/// Note: when adding error codes, also update errorInfoWithCode with detailed descriptions for the code.
///AMapSearch errorCode
typedef NS_ENUM(NSInteger, AMapSearchErrorCode)
{
    AMapSearchErrorOK                     = 1000,///< 没有错误
                                            ///< No error
    AMapSearchErrorInvalidSignature       = 1001,///< 无效签名
                                            ///< Invalid signature
    AMapSearchErrorInvalidUserKey         = 1002,///< key非法或过期
                                            ///< Invalid or expired key
    AMapSearchErrorServiceNotAvailable    = 1003,///< 没有权限使用相应的接口
                                            ///< No permission to use the requested service
    AMapSearchErrorDailyQueryOverLimit    = 1004,///< 访问已超出日访问量
                                            ///< Daily query limit exceeded
    AMapSearchErrorTooFrequently          = 1005,///< 用户访问过于频繁
                                            ///< User requests are too frequent
    AMapSearchErrorInvalidUserIP          = 1006,///< 用户IP无效
                                            ///< Invalid user IP
    AMapSearchErrorInvalidUserDomain      = 1007,///< 用户域名无效
                                            ///< Invalid user domain
    AMapSearchErrorInvalidUserSCode       = 1008,///< 安全码验证错误，bundleID与key不对应
                                            ///< Security code verification failed; bundle ID does not match key
    AMapSearchErrorUserKeyNotMatch        = 1009,///< 请求key与绑定平台不符
                                            ///< Request key does not match the bound platform
    AMapSearchErrorIPQueryOverLimit       = 1010,///< IP请求超限
                                            ///< IP query limit exceeded
    AMapSearchErrorNotSupportHttps        = 1011,///< 不支持HTTPS请求
                                            ///< HTTPS requests are not supported
    AMapSearchErrorInsufficientPrivileges = 1012,///< 权限不足，服务请求被拒绝
                                            ///< Insufficient privileges; service request denied
    AMapSearchErrorUserKeyRecycled        = 1013,///< 开发者key被删除，无法正常使用
                                            ///< Developer key has been deleted and cannot be used

    AMapSearchErrorInvalidResponse        = 1100,///< 请求服务响应错误
                                            ///< Invalid service response
    AMapSearchErrorInvalidEngineData      = 1101,///< 引擎返回数据异常
                                            ///< Engine returned invalid data
    AMapSearchErrorConnectTimeout         = 1102,///< 服务端请求链接超时
                                            ///< Server request connection timed out
    AMapSearchErrorReturnTimeout          = 1103,///< 读取服务结果超时
                                            ///< Reading service result timed out
    AMapSearchErrorInvalidParams          = 1200,///< 请求参数非法
                                            ///< Invalid request parameters
    AMapSearchErrorMissingRequiredParams  = 1201,///< 缺少必填参数
                                            ///< Missing required parameters
    AMapSearchErrorIllegalRequest         = 1202,///< 请求协议非法
                                            ///< Illegal request protocol
    AMapSearchErrorServiceUnknown         = 1203,///< 其他服务端未知错误
                                            ///< Other unknown server error

    AMapSearchErrorClientUnknown          = 1800,///< 客户端未知错误，服务返回结果为空或其他错误
                                            ///< Client unknown error; server returned empty result or other error
    AMapSearchErrorInvalidProtocol        = 1801,///< 协议解析错误，通常是返回结果无法解析
                                            ///< Protocol parsing error, usually when response cannot be parsed
    AMapSearchErrorTimeOut                = 1802,///< 连接超时
                                            ///< Connection timed out
    AMapSearchErrorBadURL                 = 1803,///< URL异常
                                            ///< URL error
    AMapSearchErrorCannotFindHost         = 1804,///< 找不到主机
                                            ///< Cannot find host
    AMapSearchErrorCannotConnectToHost    = 1805,///< 服务器连接失败
                                            ///< Failed to connect to host
    AMapSearchErrorNotConnectedToInternet = 1806,///< 连接异常，通常为没有网络的情况
                                            ///< Connection exception, usually no network
    AMapSearchErrorCancelled              = 1807,///< 连接取消
                                            ///< Connection cancelled
    
    AMapSearchErrorOverPassPointCount     = 1809,///< 途经点个数超限
                                            ///< Number of pass-through points exceeded
    AMapSearchErrorOverPassAreaMaxCount   = 1810,///< 避让区域个数超限
                                            ///< Number of avoidance areas exceeded
    AMapSearchErrorOverPassAreaMaxArea    = 1811,///< 避让区域大小超限
                                            ///< Avoidance area size exceeded
    AMapSearchErrorOverPassAreaPointCount = 1812,///< 避让区域点个数超限
                                            ///< Number of points in avoidance area exceeded
    AMapSearchErrorOverPassKeyWordLenth   = 1813,///< 搜索关键字长度超限
                                            ///< Search keyword length exceeded

    AMapSearchErrorTableIDNotExist        = 2000,///< table id 格式不正确
                                            ///< Table ID format incorrect
    AMapSearchErrorIDNotExist             = 2001,///< id 不存在
                                            ///< ID does not exist
    AMapSearchErrorServiceMaintenance     = 2002,///< 服务器维护中
                                            ///< Server under maintenance
    AMapSearchErrorEngineTableIDNotExist  = 2003,///< key对应的table id 不存在
                                            ///< Table ID corresponding to key does not exist
    AMapSearchErrorInvalidNearbyUserID    = 2100,///< 找不到对应userID的信息
                                            ///< No information found for the given userID
    AMapSearchErrorNearbyKeyNotBind       = 2101,///< key未开通“附近”功能
                                            ///< Key has not enabled Nearby feature

    AMapSearchErrorOutOfService           = 3000,///< 规划点（包括起点、终点、途经点）不在中国范围内
                                            ///< Planning points (start, end, or pass-through) are outside China
    AMapSearchErrorNoRoadsNearby          = 3001,///< 规划点（包括起点、终点、途经点）附近搜不到道路
                                            ///< No roads found near planning points (start, end, or pass-through)
    AMapSearchErrorRouteFailed            = 3002,///< 线路计算失败，通常是由于道路连通关系导致
                                            ///< Route calculation failed, usually due to road connectivity issues
    AMapSearchErrorOverDirectionRange     = 3003,///< 起点终点距离过长
                                            ///< Start and end points are too far apart

    AMapSearchErrorShareLicenseExpired    = 4000,///< 短串分享认证失败
                                            ///< Short link sharing authorization failed
    AMapSearchErrorShareFailed            = 4001,///< 短串请求失败
                                            ///< Short link request failed
};

@interface AMapSearchError : NSObject

///错误码所对应详细信息
/// Detailed information corresponding to the error code
+ (NSString *)errorInfoWithCode:(AMapSearchErrorCode)errorCode;

@end
#endif
