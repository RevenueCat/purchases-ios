//
//  RCMultiSeatPriceTierAPI.m
//  ObjcAPITester
//
//  Created by Will Taylor on 12/8/26.
//  Copyright © 2026 RevenueCat, Inc. All rights reserved.
//

#import "RCMultiSeatPriceTierAPI.h"

@import RevenueCat;

@implementation RCMultiSeatPriceTierAPI

+ (void)checkAPI {
    RCMultiSeatPriceTier *multiSeatPriceTier;

    NSInteger minimumSeats __unused = multiSeatPriceTier.minimumSeats;
    NSNumber *maximumSeats __unused = multiSeatPriceTier.maximumSeats;
    NSDecimalNumber *pricePerSeat __unused = multiSeatPriceTier.pricePerSeat;
    NSString *localizedPricePerSeatString __unused = multiSeatPriceTier.localizedPricePerSeatString;
    NSString *currencyCode __unused = multiSeatPriceTier.currencyCode;
}

@end
