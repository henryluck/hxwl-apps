//
//  AMapNaviLoginButton.h
//  AMapNaviKit
//
//  Created by AMap on 2026/5/29.
//  Copyright © 2026 Amap. All rights reserved.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, AMapNaviLoginButtonStyle) {
    AMapNaviLoginButtonStyleWhite = 0,
    AMapNaviLoginButtonStyleBlack = 1,
};

typedef void (^AMapNaviLoginButtonCompletion)(BOOL success, NSError *_Nullable error);

@interface AMapNaviLoginButton : UIButton

@property (nonatomic, assign) AMapNaviLoginButtonStyle loginButtonStyle;
@property (nonatomic, copy, nullable) AMapNaviLoginButtonCompletion loginCompletion;
@property (nonatomic, copy, nullable) AMapNaviLoginButtonCompletion logoutCompletion;

@end

NS_ASSUME_NONNULL_END
