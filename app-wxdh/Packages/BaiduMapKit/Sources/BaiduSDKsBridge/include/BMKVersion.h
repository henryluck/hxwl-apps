//
//  BMKVersion.h
//  BMapKit
//
//  Copyright 2011 Baidu Inc. All rights reserved.
//

#import <UIKit/UIKit.h>

/**
 *获取当前地图API的版本号
 *return  返回当前API的版本号
 */
UIKIT_EXTERN NSString* BMKGetMapApiVersion(void);

/**
 *获取当前地图API base组件 的版本号
 *return  返回当前API base组件 的版本号
 */
UIKIT_EXTERN NSString* BMKGetMapApiBaseComponentVersion(void);

/**
 *获取当前SDK包的唯一hash值
 *该值在编译前由打包脚本根据本次打包信息生成，可用于追溯包对应的构建信息
 *return  返回当前SDK包的唯一hash值
 */
UIKIT_EXTERN NSString* BMKGetMapApiPackageHash(void);

