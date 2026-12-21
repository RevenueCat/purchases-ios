//
//  AuthenticationAPI.swift
//  ObjcAPITester
//
//  Created by Dave DeLong on 8/13/26.
//  Copyright © 2026 RevenueCat, Inc. All rights reserved.
//

import Foundation
@_spi(Internal) import RevenueCat

func checkAuthenticationAPI() {

    let p = Purchases.configure(withAPIKey: "")

    let auth = p.authentication
    auth.delegate = nil

    auth.identifyCurrentUser(as: "") { (info: CustomerInfo?, created: Bool, error: PublicError?) in

    }

    auth.logOut { (info: CustomerInfo?, error: PublicError?) in

    }

    let _: String? = auth.currentAccessToken

    let siwa: Identity = Identity.signInWithApple(Data())
    let _: IdentitySource = siwa.identitySource

    let _: Identity = Identity.oidc(Data())
    let _: Identity = Identity.firebase(Data())
    let _: Identity = Identity.google(Data())

    let _: IdentitySource = IdentitySource.anonymous
    let _: IdentitySource = IdentitySource.signInWithApple
    let _: IdentitySource = IdentitySource.google
    let _: IdentitySource = IdentitySource.firebase
    let _: IdentitySource = IdentitySource.facebook
    let _: IdentitySource = IdentitySource.oidc

    Task {
        let result = try await auth.identifyCurrentUser(as: "")
        let _: CustomerInfo = result.customerInfo
        let _: Bool = result.created
        let _: CustomerInfo = try await auth.logOut()
    }
}

func checkAuthenticationConfigurationAPI() {
    let config = AuthenticationConfiguration()
    config.keychainAccessGroup = "access_group"
    config.keychainAccessGroup = nil
    let _: String? = config.keychainAccessGroup
    config.delegate = AuthDelegate()
    let _: AuthenticationDelegate? = config.delegate

    let _: Configuration.Builder = Configuration.builder(withAPIKey: "").with(authenticationConfiguration: config)
}

class AuthDelegate: NSObject, AuthenticationDelegate {
    func authenticatorDidEncounterError(_ error: PublicError) { }
    func authenticatorDidUpdateAccessToken(_ newAccessToken: String?) { }
}
