//
//  BMKRichUIOption.h
//  MapComponent
//
//  Created by zhaoxiangru on 2024/4/17.
//  Copyright © 2024 Baidu. All rights reserved.
//

#import <Foundation/Foundation.h>
#import "BMKBaseUIView.h"
#import "BMKCommonDef.h"
NS_ASSUME_NONNULL_BEGIN

@interface BMKRichUIOption : NSObject
- (nullable instancetype)initWithLocate:(BMKLocate)locate andBaseUI:(nonnull BMKBaseUIView *)baseUIView;
@end

NS_ASSUME_NONNULL_END
