//
//  BMKImageUIView.h
//  MapComponent
//
//  Created by zhaoxiangru on 2024/3/12.
//  Copyright © 2024 Baidu. All rights reserved.
//

#import "BMKBaseUIView.h"

NS_ASSUME_NONNULL_BEGIN

@interface BMKImageUIView : BMKBaseUIView
// 设置图片前先设置图片大小类型sizeType，默认为BMKOverlaySizeAdapt
@property (nonatomic, strong) UIImage *image;
@property (nonatomic, strong) UIImage *maskImage;
@property (nonatomic, strong) UIColor *color;
@end

NS_ASSUME_NONNULL_END
