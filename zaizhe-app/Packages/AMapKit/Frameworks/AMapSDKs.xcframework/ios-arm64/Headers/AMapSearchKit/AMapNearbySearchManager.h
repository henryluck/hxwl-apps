//
//  AMapNearbySearchManager.h
//  AMapSearchKit
//
//  Created by xiaoming han on 15/8/31.
//  Copyright (c) 2015年 Amap. All rights reserved.
//

#import <Foundation/Foundation.h>
#import "AMapNearbyUploadInfo.h"

@class AMapNearbySearchManager;

///附近搜索代理
/// Nearby search delegate
@protocol AMapNearbySearchManagerDelegate <NSObject>
@optional

/**
 * @brief 开启自动上传，需实现该回调。
 * @brief Start auto upload; this callback must be implemented.
 **/
- (AMapNearbyUploadInfo *)nearbyInfoForUploading:(AMapNearbySearchManager *)manager;

/**
 * @brief 用户信息上传完毕回调。
 * @brief Callback when user info upload completes.
 * @param error 错误，为空时表示成功。
 * @param error Error object; nil indicates success.
 **/
- (void)onNearbyInfoUploadedWithError:(NSError *)error;

/**
 * @brief  用户信息清除完毕回调。
 * @brief Callback when user info clearing completes.
 * @param error 错误，为空时表示成功。
 * @param error Error object; nil indicates success.
 **/
- (void)onUserInfoClearedWithError:(NSError *)error;

@end

///附近搜索管理类，同时只能有一个实例开启，否则可能会出现错误。
/// Nearby search manager class. Only one instance should be active at a time to avoid errors.
@interface AMapNearbySearchManager : NSObject

///上传最小间隔，默认15s，最小7s。自动上传的过程中设置无效。
/// Minimum upload interval. Default 15s, minimum 7s. Setting has no effect during auto upload.
@property (nonatomic, assign) NSTimeInterval uploadTimeInterval;

///代理对象。
/// Delegate object.
@property (nonatomic, weak) id<AMapNearbySearchManagerDelegate> delegate;

///是否正在自动上传状态中。
/// Indicates whether auto upload is currently active.
@property (nonatomic, readonly) BOOL isAutoUploading;

/**
 * @brief manager单例.
 * @brief Singleton manager.
 * 初始化之前请设置key，否则将无法正常使用该服务.
 * Initialize the key before using this service, otherwise it will not work properly.
 * @return nearbySearch实例。
 * @return nearbySearch instance.
 **/
+ (instancetype)sharedInstance;

/**
 * @brief 请使用单例。
 * @brief Please use the singleton instance.
 **/
- (instancetype)init __attribute__((unavailable));

/**
 * @brief 启动自动上传。
 * @brief Start automatic upload.
 **/
- (void)startAutoUploadNearbyInfo;

/**
 * @brief 关闭自动上传。
 * @brief Stop automatic upload.
 **/
- (void)stopAutoUploadNearbyInfo;

/**
 * @brief 执行单次上传，执行间隔不低于uploadTimeInterval最小值，否则执行失败。
 * @brief Execute a single upload. Interval must not be less than uploadTimeInterval minimum, otherwise it fails.
 * @param info 需要上传的信息。
 * @param info Information to upload.
 * @return 成功执行返回YES，否则返回NO。
 * @return YES if execution succeeds, otherwise NO.
 **/
- (BOOL)uploadNearbyInfo:(AMapNearbyUploadInfo *)info __attribute((deprecated("已废弃 since 7.4.0，该功能不再支持")));

/**
 * @brief 清除服务器上某一用户的信息。
 * @brief Clear a user's information on the server.
 * @param userID 指定的用户ID
 * @param userID The specified user ID.
 * @return 成功执行返回YES，否则返回NO。
 * @return YES if execution succeeds, otherwise NO.
 **/
- (BOOL)clearUserInfoWithID:(NSString *)userID __attribute((deprecated("已废弃 since 7.4.0，该功能不再支持")));

@end
