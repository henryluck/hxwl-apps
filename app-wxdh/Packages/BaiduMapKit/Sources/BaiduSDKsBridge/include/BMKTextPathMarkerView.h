//
//  BMKTextPathMarkerView.h
//  MapComponent
//
//  Created by zhaoxiangru on 2024/3/11.
//  Copyright © 2024 Baidu. All rights reserved.
//

#import "BMKGeometryView.h"
#import "BMKTextPathMarker.h"
NS_ASSUME_NONNULL_BEGIN

@interface BMKTextPathMarkerView : BMKGeometryView
/// 该View对应的marker覆盖物
@property (nonatomic, readonly) BMKTextPathMarker *marker;

/// 根据指定marker覆盖物生成对应的View
/// @param marker 指定的文字覆盖物
/// @return 生成的View
- (nullable instancetype)initWithMarker:(BMKTextPathMarker *)marker;
@end

NS_ASSUME_NONNULL_END
