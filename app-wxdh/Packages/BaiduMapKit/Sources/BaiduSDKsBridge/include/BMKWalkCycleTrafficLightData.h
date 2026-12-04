//
//  BMKWalkCycleTrafficLightData.h
//  BaiduMapAPI_WalkNavi
//
//  Created by zhaoxiangru on 2025/5/8.
//  Copyright © 2025 Baidu. All rights reserved.
//

#import <Foundation/Foundation.h>
#import <CoreLocation/CLLocation.h>

NS_ASSUME_NONNULL_BEGIN
@class BMKWalkCycleTrafficLightStatus;

typedef NS_CLOSED_ENUM(NSInteger, BMKWalkCycleTrafficLightRenderType) {
    BMKWalkCycleTrafficLightRenderTypeUpdate = 0,    ///< 刷新红绿灯气泡(开始展示气泡或者灯态数据过期需要更新)
    BMKWalkCycleTrafficLightRenderTypeHiddenPop = 1, ///< 隐藏红绿灯气泡
    BMKWalkCycleTrafficLightRenderTypeHiddenIcon = 2, ///< 隐藏红绿灯icon
};

typedef NS_CLOSED_ENUM(NSInteger, BMKWalkCycleTrafficLightType) {
    BMKWalkCycleTrafficLightTypeInvalid = 0,  ///< 无效值
    BMKWalkCycleTrafficLightTypeSingle = 1,   ///< 直行或左转单灯
    BMKWalkCycleTrafficLightTypeTheFirst = 2, ///< 左转双灯第一个灯
    BMKWalkCycleTrafficLightTypeTheSecond = 3, ///< 左转双灯第二个灯
};

typedef NS_CLOSED_ENUM(NSInteger, BMKWalkCycleTrafficLightPopType) {
    BMKWalkCycleTrafficLightPopTypeInvalid = 0, ///< 无效值
    BMKWalkCycleTrafficLightPopTypeNormal = 1,  ///< 普通态
    BMKWalkCycleTrafficLightPopTypeBig = 2,     ///< 大灯态
    BMKWalkCycleTrafficLightPopTypeSmall = 3,   ///< 小灯态
};

typedef NS_CLOSED_ENUM(NSInteger, BMKWalkCycleTrafficLightDirectionType) {
    BMKWalkCycleTrafficLightDirectionTypeInvalid = 0, ///< 无效值
    BMKWalkCycleTrafficLightDirectionTypeStraight = 1, ///< 直行灯
    BMKWalkCycleTrafficLightDirectionTypeLeftTurn = 2, ///< 左转灯
};

typedef NS_CLOSED_ENUM(NSInteger, BMKWalkCycleTrafficLightStatusType) {
    BMKWalkCycleTrafficLightStatusTypeInvalid = 0,  ///< 无效值
    BMKWalkCycleTrafficLightStatusTypeOff = 11,   ///< 灭灯
    BMKWalkCycleTrafficLightStatusTypeRed = 21,     ///< 红灯
    BMKWalkCycleTrafficLightStatusTypeYellow = 22,  ///< 黄灯， (黄灯的气泡不显示倒计时，用文案“注意”代替) /
    BMKWalkCycleTrafficLightStatusTypeGreen = 23,   ///< 绿灯
};

@interface BMKWalkCycleTrafficLightData : NSObject
/// 红绿灯渲染类型
@property(nonatomic, assign) BMKWalkCycleTrafficLightRenderType renderType;
/// 红绿灯类型
@property(nonatomic, assign) BMKWalkCycleTrafficLightType lightType;
/// 红绿灯气泡类型
@property(nonatomic, assign) BMKWalkCycleTrafficLightPopType popType;
/// 红绿灯方向
@property(nonatomic, assign) BMKWalkCycleTrafficLightDirectionType direction;
/// 灯态信息,连续N次(<= 3)的红绿灯态数组
@property(nonatomic, strong) NSArray<BMKWalkCycleTrafficLightStatus *> *trafficLightStatusInfos;
/// 红绿灯位置纬度（气泡锚点）
@property(nonatomic, assign) CLLocationDegrees anchorLatitude;
/// 红绿灯位置经度（气泡锚点）
@property(nonatomic, assign) CLLocationDegrees anchorLongitude;

@end

@interface BMKWalkCycleTrafficLightStatus : NSObject
/// 灯态,0 无效值 /11 灭灯 /21 红灯 /22 黄灯 /23 绿灯
@property(nonatomic, assign) BMKWalkCycleTrafficLightStatusType lightStatus;
/// 灯态时长(该灯态的有效期)，单位秒,使用时，每过一秒, period 和 countDown 各减一 。当period <= 0时，取红绿灯态数组的下一份数据继续展示使用
@property(nonatomic, assign) NSInteger period;
/// 倒计时，单位秒,只在0 < countDown <= 999 的情况下展示倒计时。如果返回的倒计时为10000或者 countDown 走完归零 period > 0的情况下，红绿灯气泡改为显示文案。具体为红灯显示“等待”，黄灯显示“注意”，绿灯显示“通行”。
@property(nonatomic, assign) NSInteger countDown;
@end
NS_ASSUME_NONNULL_END
