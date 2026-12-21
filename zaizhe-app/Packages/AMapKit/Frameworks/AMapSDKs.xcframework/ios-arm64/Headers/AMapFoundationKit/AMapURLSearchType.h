//
//  MAMapURLSearchType.h
//  MAMapKitNew
//
//  Created by xiaoming han on 15/5/25.
//  Copyright (c) 2015年 xiaoming han. All rights reserved.
//

///驾车策略
///Driving strategy
typedef NS_ENUM(NSInteger, AMapDrivingStrategy)
{
    AMapDrivingStrategyFastest  = 0, ///<速度最快  ///<Fastest
    AMapDrivingStrategyMinFare  = 1, ///<避免收费  ///<Avoid tolls
    AMapDrivingStrategyShortest = 2, ///<距离最短  ///<Shortest distance
    
    AMapDrivingStrategyNoHighways   = 3, ///<不走高速  ///<No highways
    AMapDrivingStrategyAvoidCongestion = 4, ///<躲避拥堵  ///<Avoid congestion
    
    AMapDrivingStrategyAvoidHighwaysAndFare    = 5, ///<不走高速且避免收费  ///<No highways and avoid tolls
    AMapDrivingStrategyAvoidHighwaysAndCongestion = 6, ///<不走高速且躲避拥堵  ///<No highways and avoid congestion
    AMapDrivingStrategyAvoidFareAndCongestion  = 7, ///<躲避收费和拥堵  ///<Avoid tolls and congestion
    AMapDrivingStrategyAvoidHighwaysAndFareAndCongestion = 8 ///<不走高速躲避收费和拥堵  ///<No highways, avoid tolls and congestion
};

///公交策略
///Transit strategy
typedef NS_ENUM(NSInteger, AMapTransitStrategy)
{
    AMapTransitStrategyFastest = 0,///<最快捷  ///<Fastest
    AMapTransitStrategyMinFare = 1,///<最经济  ///<Most economical
    AMapTransitStrategyMinTransfer = 2,///<最少换乘  ///<Fewest transfers
    AMapTransitStrategyMinWalk = 3,///<最少步行  ///<Least walking
    AMapTransitStrategyMostComfortable = 4,///<最舒适  ///<Most comfortable
    AMapTransitStrategyAvoidSubway = 5,///<不乘地铁  ///<Avoid subway
};

///路径规划类型
///Route planning type
typedef NS_ENUM(NSInteger, AMapRouteSearchType)
{
    AMapRouteSearchTypeDriving = 0, ///<驾车  ///<Driving
    AMapRouteSearchTypeTransit = 1, ///<公交  ///<Transit
    AMapRouteSearchTypeWalking = 2, ///<步行  ///<Walking
};


