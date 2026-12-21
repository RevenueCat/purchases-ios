//
//  RCAuthenticationAPI.m
//  ObjcAPITester
//
//  Created by Dave DeLong on 8/13/26.
//  Copyright © 2026 RevenueCat, Inc. All rights reserved.
//

#import "RCAuthenticationAPI.h"

@import RevenueCat;

@interface RCAuthenticationAPI () <RCPurchasesAuthenticationDelegate>
@end

@implementation RCAuthenticationAPI

+ (void)checkAPI {
    RCPurchases *p = [RCPurchases configureWithAPIKey:@""];

    RCPurchasesAuthentication *auth = p.authentication;
    auth.delegate = nil;

    [auth identifyCurrentUserAsID:@"" completion:^(RCCustomerInfo *i, BOOL created, NSError *error) { }];
    [auth logOutWithCompletion:^(RCCustomerInfo *i, NSError *error) { }];

    NSString *__unused token = auth.currentAccessToken;

    RCIdentity *siwa = [RCIdentity identityWithSignInWithAppleToken:[NSData data]];
    RCIdentitySource *__unused source = siwa.identitySource;

    RCIdentity *__unused oidc = [RCIdentity identityWithOIDCToken:[NSData data]];
    RCIdentity *__unused firebase = [RCIdentity identityWithFirebaseToken:[NSData data]];
    RCIdentity *__unused google = [RCIdentity identityWithGoogleToken:[NSData data]];

    RCIdentitySource *__unused anonymousSource = [RCIdentitySource anonymous];
    RCIdentitySource *__unused appleSource = [RCIdentitySource signInWithApple];
    RCIdentitySource *__unused googleSource = [RCIdentitySource google];
    RCIdentitySource *__unused firebaseSource = [RCIdentitySource firebase];
    RCIdentitySource *__unused facebookSource = [RCIdentitySource facebook];
    RCIdentitySource *__unused oidcSource = [RCIdentitySource oidc];

    RCPurchasesAuthenticationConfiguration *config = [[RCPurchasesAuthenticationConfiguration alloc] init];
    config.keychainAccessGroup = @"access_group";
    config.keychainAccessGroup = nil;
    NSString *__unused accessGroup = config.keychainAccessGroup;
    config.delegate = [[RCAuthenticationAPI alloc] init];
    id<RCPurchasesAuthenticationDelegate> __unused delegate = config.delegate;

    RCConfiguration *__unused configuration = [[[RCConfiguration builderWithAPIKey:@""]
                                                withAuthenticationConfiguration:config] build];
}

- (void)authenticatorDidEncounterError:(NSError *)error { }

- (void)authenticatorDidUpdateAccessToken:(NSString *)newAccessToken { }

@end
