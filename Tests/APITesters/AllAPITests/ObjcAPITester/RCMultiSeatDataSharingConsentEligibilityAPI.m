//
//  RCMultiSeatDataSharingConsentEligibilityAPI.m
//  ObjcAPITester
//
//  Created by Will Taylor on 12/14/26.
//  Copyright © 2026 RevenueCat, Inc. All rights reserved.
//

#import "RCMultiSeatDataSharingConsentEligibilityAPI.h"

@import RevenueCat;

@implementation RCMultiSeatDataSharingConsentEligibilityAPI

+ (void)checkAPI {
    RCMultiSeatDataSharingConsentEligibility *eligibility;

    BOOL isEligible __unused = eligibility.isEligible;
    NSString *rawValue __unused = eligibility.rawValue;

    RCMultiSeatDataSharingConsentEligibility *eligible __unused =
        RCMultiSeatDataSharingConsentEligibility.eligible;
    RCMultiSeatDataSharingConsentEligibility *alreadyConsented __unused =
        RCMultiSeatDataSharingConsentEligibility.alreadyConsented;
    RCMultiSeatDataSharingConsentEligibility *noOwnedActiveSubscription __unused =
        RCMultiSeatDataSharingConsentEligibility.noOwnedActiveSubscription;
    RCMultiSeatDataSharingConsentEligibility *notAppleManaged __unused =
        RCMultiSeatDataSharingConsentEligibility.notAppleManaged;
}

@end
