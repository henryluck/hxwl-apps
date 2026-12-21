//
//  MAGltfOverlayRenderer.h
//  MAMapKit
//
//  Created by JZ on 2022/5/17.
//  Copyright © 2022 Amap. All rights reserved.
//

#import "MAConfig.h"
#if FEATURE_GLTF

#import "MAGltfOverlay.h"
#import "MAOverlayRenderer.h"

NS_ASSUME_NONNULL_BEGIN

@interface MAGltfOverlayRenderer : MAOverlayRenderer

///关联的MAObjModelOverlay model
///Associated MAObjModelOverlay model
@property (nonatomic, readonly) MAGltfOverlay *glTFOverlay;

///是否固定显示大小，默认NO
///Whether to fix the display size, default is NO
@property (nonatomic, assign) BOOL fixedDisplaySize;

/**
 * @brief 根据指定MAObjModelOverlay生成对应的Renderer
 * Generate the corresponding Renderer based on the specified MAObjModelOverlay
 * @param objModelOverlay 指定的MAObjModelOverlay model
 * Specified MAObjModelOverlay model
 * @return 生成的Renderer
 * generated Renderer
 */
- (instancetype)initWithGlTFModelOverlay:(MAGltfOverlay *)glTFModelOverlay;
@end

NS_ASSUME_NONNULL_END
#endif
