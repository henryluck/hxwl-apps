//
//  AMapNaviKit.h
//  AMapNaviKit
//
//  Created by AutoNavi on 14-7-4.
//  Copyright (c) 2014年 Amap. All rights reserved.
//

#import <AMapNaviKit/AMapNaviVersion.h>
#import <AMapNaviKit/AMapNaviCommonObj.h>

#import <AMapNaviKit/AMapNaviInfo.h>
#import <AMapNaviKit/AMapNaviRoute.h>
#import <AMapNaviKit/AMapNaviLocation.h>
#import <AMapNaviKit/AMapNaviStatisticsInfo.h>

#import <AMapNaviKit/AMapNaviBaseManager.h>
#import <AMapNaviKit/AMapNaviDriveManager.h>

#if __has_include(<AMapNaviKit/AMapNaviMpidOption.h>)
#import <AMapNaviKit/AMapNaviMpidOption.h>
#endif

#if __has_include(<AMapNaviKit/AMapNaviMpidRestoreOption.h>)
#import <AMapNaviKit/AMapNaviMpidRestoreOption.h>
#endif

#if __has_include(<AMapNaviKit/AMapNaviDriveManager+AMLMpid.h>)
#import <AMapNaviKit/AMapNaviDriveManager+AMLMpid.h>
#endif

#if __has_include(<AMapNaviKit/AMapNaviDriveManager+AMapLogistics.h>)
#import <AMapNaviKit/AMapNaviDriveManager+AMapLogistics.h>
#endif

#if __has_include(<AMapNaviKit/AMapNaviDriveManager+AMLPark.h>)
#import <AMapNaviKit/AMapNaviDriveManager+AMLPark.h>
#endif

#if __has_include(<AMapNaviKit/AMapNaviParkLimitInfo.h>)
#import <AMapNaviKit/AMapNaviParkLimitInfo.h>
#endif

#if __has_include(<AMapNaviKit/MAMapView+AMLPark.h>)
#import <AMapNaviKit/MAMapView+AMLPark.h>
#endif

#if __has_include(<AMapNaviKit/AMapNaviDriveManager+Secure.h>)
#import <AMapNaviKit/AMapNaviDriveManager+Secure.h>
#endif

#import <AMapNaviKit/AMapNaviDriveDataRepresentable.h>
#import <AMapNaviKit/AMapNaviWalkManager.h>
#import <AMapNaviKit/AMapNaviWalkDataRepresentable.h>
#import <AMapNaviKit/AMapNaviRideManager.h>
#import <AMapNaviKit/AMapNaviRideDataRepresentable.h>
#import <AMapNaviKit/AMapNaviEleBikeManager.h>
#import <AMapNaviKit/AMapNaviManagerConfig.h>
#import <AMapNaviKit/AMapNaviOpenNetwrokProxyManager.h>
#import <AMapNaviKit/AMapNaviDriveViewConfig.h>

#if __has_include(<AMapNaviKit/AMapNaviHeaderHandler.h>)
#import <AMapNaviKit/AMapNaviHeaderHandler.h>
#endif

#if __has_include(<AMapNaviKit/AMapNaviDriveView.h>)
#import <AMapNaviKit/AMapNaviDriveView.h>
#endif

#if __has_include(<AMapNaviKit/AMapNaviLoginButton.h>)
#import <AMapNaviKit/AMapNaviLoginButton.h>
#endif

#if __has_include(<AMapNaviKit/AMapNaviWalkView.h>)
#import <AMapNaviKit/AMapNaviWalkView.h>
#endif

#if __has_include(<AMapNaviKit/AMapNaviRideView.h>)
#import <AMapNaviKit/AMapNaviRideView.h>
#endif

#if __has_include(<AMapNaviKit/AMapNaviHUDView.h>)
#import <AMapNaviKit/AMapNaviHUDView.h>
#endif

#if __has_include(<AMapNaviKit/AMapNaviCompositeManager.h>)
#import <AMapNaviKit/AMapNaviCompositeManager.h>
#endif

#if __has_include(<AMapNaviKit/AMapNaviCompositeUserConfig.h>)
#import <AMapNaviKit/AMapNaviCompositeUserConfig.h>
#endif

#if __has_include(<AMapNaviKit/AMapNaviCompositeAnnotation.h>)
#import <AMapNaviKit/AMapNaviCompositeAnnotation.h>
#endif


#if __has_include(<AMapNaviKit/AMapNavi+AMapCarPlay.h>)
#import <AMapNaviKit/AMapNavi+AMapCarPlay.h>
#endif

#ifdef AMAP_RIDE_FEATURE
#if __has_include(<AMapNaviKit/AMapNaviDriveView+RideFeature.h>)
#import <AMapNaviKit/AMapNaviDriveView+RideFeature.h>
#endif

#if __has_include(<AMapNaviKit/AMapNaviRideView+RideFeature.h>)
#import <AMapNaviKit/AMapNaviRideView+RideFeature.h>
#endif
#endif

#if __has_include(<AMapNaviKit/AMapNaviOptimalRouteParam.h>)
#import <AMapNaviKit/AMapNaviOptimalRouteParam.h>
#endif

#if __has_include(<AMapNaviKit/AMapNaviDriveManager+OptimalRoute.h>)
#import <AMapNaviKit/AMapNaviDriveManager+OptimalRoute.h>
#endif

#if __has_include(<AMapNaviKit/AMapNaviResourceConfig.h>)
#import <AMapNaviKit/AMapNaviResourceConfig.h>
#endif
