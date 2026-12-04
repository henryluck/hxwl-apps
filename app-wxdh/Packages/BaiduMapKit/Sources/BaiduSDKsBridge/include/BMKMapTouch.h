//
//  BMKMapTouch.h
//  MapComponent
//
//  Created by zhaoxiangru on 2024/10/15.
//  Copyright © 2024 Baidu. All rights reserved.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BMKMapTouch : NSObject
@property(nonatomic, assign) CGPoint touchPoint;
@property(nonatomic, assign) NSUInteger tapCount;
@end

NS_ASSUME_NONNULL_END
