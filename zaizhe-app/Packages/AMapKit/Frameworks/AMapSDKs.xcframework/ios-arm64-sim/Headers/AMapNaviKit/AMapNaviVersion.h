//
//  AMapNaviVersion.h
//  AMapNaviKit
//
//  Created by AutoNavi on 16/1/7.
//  Copyright © 2016年 Amap. All rights reserved.
//

#import <Foundation/Foundation.h>
#import "AMapNaviHeaderHandler.h"

#ifndef AMapNaviVersion_h
#define AMapNaviVersion_h
 
#define AMapNaviVersionNumber                   11020100
#define AMapNaviFoundationVersionMinRequired    10900
 
#define AMapNavi3DMapVersionMinRequired         90000

/// 依赖库版本检测  Dependency library version detection
#if AMapFoundationVersionNumber < AMapNaviFoundationVersionMinRequired
#error "The AMapFoundationKit version is less than minimum required, please update! Any questions please to visit http://lbs.amap.com"
#endif

#ifdef MAMapVersionNumber
#if MAMapVersionNumber < AMapNavi3DMapVersionMinRequired
#error "The MAMapKit(3D Version) version is less than minimum required, please update! Any questions please to visit http://lbs.amap.com"
#endif
#endif

FOUNDATION_EXTERN NSString * const AMapNaviVersion;
FOUNDATION_EXTERN NSString * const AMapNaviName;

#endif /* AMapNaviVersion_h */
