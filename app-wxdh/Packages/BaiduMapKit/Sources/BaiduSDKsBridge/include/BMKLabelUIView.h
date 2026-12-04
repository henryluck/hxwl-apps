//
//  BMKLabelUIView.h
//  MapComponent
//
//  Created by zhaoxiangru on 2024/3/12.
//  Copyright © 2024 Baidu. All rights reserved.
//

#import "BMKBaseUIView.h"
#import "BMKTextStyle.h"

NS_ASSUME_NONNULL_BEGIN

@interface BMKLabelUIView : BMKBaseUIView
@property (nonatomic, strong) NSString *text;
@property (nonatomic, assign) int maxLines;    // @Default 20
@property (nonatomic, strong) BMKTextStyle *style;
@end

NS_ASSUME_NONNULL_END
