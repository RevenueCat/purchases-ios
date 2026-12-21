//
//  AuthenticationConfiguration.swift
//  RevenueCat
//
//  Created by Dave DeLong on 12/14/26.
//

import Foundation

/// ``AuthenticationConfiguration`` can be used while configuring the ``Purchases`` instance.
///
/// Passing an ``AuthenticationConfiguration`` to ``Configuration/Builder/with(authenticationConfiguration:)``
/// enables token-based authentication: the SDK prefers token-based user sessions for communicating with the
/// server, and ``Authentication/logIn(using:completion:)`` becomes available. Without one, token-based authentication
/// is disabled.
///
/// Create the configuration, set any properties you need, and pass it to the ``Configuration/Builder``:
///
/// ```swift
/// let authConfiguration = AuthenticationConfiguration()
/// authConfiguration.keychainAccessGroup = "TEAMID.com.example.shared"
/// authConfiguration.delegate = authenticationDelegate
///
/// Purchases.configure(
///     with: Configuration.Builder(withAPIKey: apiKey)
///         .with(authenticationConfiguration: authConfiguration)
///         .build()
/// )
/// ```
///
/// All properties are optional; a default `AuthenticationConfiguration()` is enough to enable token-based
/// authentication.
///
/// The values are copied when the configuration is passed to
/// ``Configuration/Builder/with(authenticationConfiguration:)``. Changing them afterwards has no effect.
@_spi(Internal)
@objc(RCPurchasesAuthenticationConfiguration)
public final class AuthenticationConfiguration: NSObject {

    internal var config = IAMConfiguration()

    /// The Keychain Access Group to use for storing authentication tokens.
    ///
    /// Specifiying this value allows tokens to be shared between your app and its extensions.
    @objc public var keychainAccessGroup: String? {
        get { config.keychainAccessGroup }
        set { config.keychainAccessGroup = newValue }
    }

    /// The delegate to use for reporting authentication status.
    ///
    /// Becomes ``Authentication/delegate`` when ``Purchases`` is configured. Setting it here, instead of after
    /// configuring, means the delegate is in place before the SDK performs any authenticated requests.
    ///
    /// - Warning: Like ``Authentication/delegate``, the delegate is not retained, so your app must retain a
    /// reference to the delegate to prevent it from being unintentionally deallocated.
    @objc public var delegate: AuthenticationDelegate? {
        get { config.delegate }
        set { config.delegate = newValue }
    }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? AuthenticationConfiguration else { return false }
        return other.config == self.config
    }

    public override var hash: Int { config.hashValue }

}

internal struct IAMConfiguration: Hashable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        return lhs.keychainAccessGroup == rhs.keychainAccessGroup &&
               lhs.delegate === rhs.delegate
    }

    var keychainAccessGroup: String?
    weak var delegate: AuthenticationDelegate?

    func hash(into hasher: inout Hasher) {
        hasher.combine(keychainAccessGroup)
        // note: do not include the delegate in the hash, because it's held weakly
        // if the delegate disappears while this value is in a Set, its hash may spontaneously change,
        // which breaks the invariant required by Set (and other hashing containers)
    }
}
