//
//  BNOpenTTSComponentManager.h
//  BNOpenTTSComponent
//
//  Created by chenxintao01 on 2023/1/9.
//

#import <Foundation/Foundation.h>
#import "BNOpenTTComponentProtocol.h"

NS_ASSUME_NONNULL_BEGIN

#define BNOpenTTSComponentInstance      ([[BNOpenTTSComponentManager shareInstance] getTTSComponent])

@interface BNOpenTTSComponentManager : NSObject

+ (instancetype)shareInstance;

- (id<BNOpenTTComponentProtocol>)getTTSComponent;

@end

NS_ASSUME_NONNULL_END
