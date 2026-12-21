//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  Configuration.swift
//
//  Created by Joshua Liebowitz on 5/6/22.

// swiftlint:disable file_length

import Foundation

// swiftlint:disable type_body_length
/**
 * ``Configuration`` can be used when configuring the ``Purchases`` instance. It is not required to be used, but
 * highly recommended. This class follows a builder pattern.
 *
 * To configure your `Purchases` instance using this object, follow these steps.
 *
 * **Steps:**
 * 1. Call ``Configuration/builder(withAPIKey:)`` To obtain a ``Configuration/Builder`` object.
 * 2. Set this builder's properties using the "`with(`" functions.
 * 3. Call ``Configuration/Builder/build()`` to obtain the `Configuration` object.
 * 4. Pass the `Configuration` object into ``Purchases/configure(with:)-6oipy``.
 *
 * ```swift
 * let configuration = Configuration.Builder(withAPIKey: "MyKey")
 *                                  .with(appUserID: "SomeAppUserID")
 *                                  .with(userDefaults: myUserDefaults)
 *                                  .with(networkTimeout: 15)
 *                                  .with(storeKit1Timeout: 15)
 *                                  .build()
 *  Purchases.configure(with: configuration)
 * ```
 */
@objc(RCConfiguration) public final class Configuration: NSObject {

    /// `UserDefaults` is included and compared by reference identity (the default `NSObject`
    /// equality). This dedups the common case (both `nil`, both `.standard`, or the same cached
    /// suite) while still rebuilding the SDK if a different `UserDefaults` instance is provided.
    internal struct Storage: Hashable {
        let apiKey: String
        let appUserID: String?
        let observerMode: Bool
        let userDefaults: UserDefaults?
        let storeKitVersion: StoreKitVersion
        // TaskPriority is not Hashable, so store its raw value for configuration equality and hashing.
        let introEligibilityWarmupPriorityRawValue: UInt8
        let dangerousSettings: DangerousSettings?
        let networkTimeout: NetworkTimeout
        let storeKit1Timeout: TimeInterval
        let platformInfo: Purchases.PlatformInfo?
        let entitlementVerificationMode: EntitlementVerificationMode
        let showStoreMessagesAutomatically: Bool
        let preferredLocale: String?
        let deviceIdentifierCollectionMode: DeviceIdentifierCollectionMode
        let adTrackingEnabled: Bool
        let diagnosticsEnabled: Bool
        let authConfiguration: IAMConfiguration?
        let useExternalPurchaseCustomLinks: Bool
        let enableExternalPurchasesInSimulator: Bool
    }

    internal let storage: Storage

    lazy var responseVerificationMode: Signing.ResponseVerificationMode =
        Signing.verificationMode(with: self.storage.entitlementVerificationMode)

    var apiKey: String { self.storage.apiKey }
    var appUserID: String? { self.storage.appUserID }
    var observerMode: Bool { self.storage.observerMode }
    var userDefaults: UserDefaults? { self.storage.userDefaults }
    var storeKitVersion: StoreKitVersion { self.storage.storeKitVersion }
    var introEligibilityWarmupPriority: TaskPriority {
        TaskPriority(rawValue: self.storage.introEligibilityWarmupPriorityRawValue)
    }
    var dangerousSettings: DangerousSettings? { self.storage.dangerousSettings }
    var networkTimeout: NetworkTimeout { self.storage.networkTimeout }
    var storeKit1Timeout: TimeInterval { self.storage.storeKit1Timeout }
    var platformInfo: Purchases.PlatformInfo? { self.storage.platformInfo }
    var showStoreMessagesAutomatically: Bool { self.storage.showStoreMessagesAutomatically }
    var preferredLocale: String? { self.storage.preferredLocale }
    var deviceIdentifierCollectionMode: DeviceIdentifierCollectionMode {
        self.storage.deviceIdentifierCollectionMode
    }
    var adTrackingEnabled: Bool { self.storage.adTrackingEnabled }
    internal var diagnosticsEnabled: Bool { self.storage.diagnosticsEnabled }
    internal var authConfiguration: IAMConfiguration? { self.storage.authConfiguration }
    internal var useExternalPurchaseCustomLinks: Bool { self.storage.useExternalPurchaseCustomLinks }
    internal var enableExternalPurchasesInSimulator: Bool { self.storage.enableExternalPurchasesInSimulator }

    private init(with builder: Builder) {
        self.storage = Storage(
            apiKey: builder.apiKey,
            appUserID: builder.appUserID,
            observerMode: builder.observerMode,
            userDefaults: builder.userDefaults,
            storeKitVersion: builder.storeKitVersion,
            introEligibilityWarmupPriorityRawValue: builder.introEligibilityWarmupPriority.rawValue,
            dangerousSettings: builder.dangerousSettings,
            networkTimeout: builder.networkTimeout,
            storeKit1Timeout: builder.storeKit1Timeout,
            platformInfo: builder.platformInfo,
            entitlementVerificationMode: builder.entitlementVerificationMode,
            showStoreMessagesAutomatically: builder.showStoreMessagesAutomatically,
            preferredLocale: builder.preferredLocale,
            deviceIdentifierCollectionMode: builder.deviceIdentifierCollectionMode,
            adTrackingEnabled: builder.adTrackingEnabled,
            diagnosticsEnabled: builder.diagnosticsEnabled,
            authConfiguration: builder.authConfiguration,
            useExternalPurchaseCustomLinks: builder.useExternalPurchaseCustomLinks,
            enableExternalPurchasesInSimulator: builder.enableExternalPurchasesInSimulator
        )
    }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? Configuration else { return false }
        return self.storage == other.storage
    }

    public override var hash: Int { self.storage.hashValue }

    #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION

    /// Factory method for the ``Configuration/Builder`` object that is required to create a `Configuration`
    @objc public static func builder(withAPIKey apiKey: String) -> Builder {
        return Builder(withAPIKey: apiKey)
    }

    #else

    /// Factory method for the ``Configuration/Builder`` object that is required to create a `Configuration`
    @objc public static func builder(withAPIKey apiKey: String, appUserID: String) -> Builder {
        return Builder(withAPIKey: apiKey, appUserID: appUserID)
    }

    #endif

    /// The Builder for ```Configuration```.
    @objc(RCConfigurationBuilder) public class Builder: NSObject {

        private static let minimumTimeout: TimeInterval = 5

        private(set) var apiKey: String
        private(set) var appUserID: String?
        var observerMode: Bool {
            switch purchasesAreCompletedBy {
            case .revenueCat:
                return false
            case .myApp:
                return true
            }
        }
        private(set) var purchasesAreCompletedBy: PurchasesAreCompletedBy = .revenueCat
        private(set) var userDefaults: UserDefaults?
        private(set) var dangerousSettings: DangerousSettings?
        private(set) var networkTimeout: NetworkTimeout = .default
        private(set) var storeKit1Timeout = Configuration.storeKitRequestTimeoutDefault
        private(set) var platformInfo: Purchases.PlatformInfo?
        private(set) var entitlementVerificationMode: EntitlementVerificationMode = .informational
        private(set) var showStoreMessagesAutomatically: Bool = true
        private(set) var adTrackingEnabled = true
        private(set) var diagnosticsEnabled: Bool = false
        private(set) var authConfiguration: IAMConfiguration?
        private(set) var storeKitVersion: StoreKitVersion = .default
        private(set) var introEligibilityWarmupPriority = Configuration.introEligibilityWarmupPriorityDefault
        private(set) var useExternalPurchaseCustomLinks: Bool = false
        private(set) var enableExternalPurchasesInSimulator: Bool = true

        /// The preferred locale for the requests.
        ///
        /// This locale is included in all requests made by `HTTPClient`.
        private(set) var preferredLocale: String?
        private(set) var deviceIdentifierCollectionMode: DeviceIdentifierCollectionMode = .automatic

        #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION

        /**
         * Create a new builder with your API key.
         * - Parameter apiKey: The API Key generated for your app from https://app.revenuecat.com/
         */
        @objc public init(withAPIKey apiKey: String) {
            self.apiKey = apiKey
        }

        #else

        /**
         * Create a new builder with your API key.
         * - Parameter apiKey: The API Key generated for your app from https://app.revenuecat.com/
         */
        @objc public init(withAPIKey apiKey: String, appUserID: String) {
            self.apiKey = apiKey
            self.appUserID = appUserID
            self.dangerousSettings = DangerousSettings(customEntitlementComputation: true)
        }

        #endif

        /// Update your API key.
        @objc public func with(apiKey: String) -> Builder {
            self.apiKey = apiKey
            return self
        }

        #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
        /**
         * Set an `appUserID`.
         * - Parameter appUserID: The unique app user id for this user. This user id will allow users to share their
         * purchases and subscriptions across devices. Pass `nil` or an empty string if you want ``Purchases``
         * to generate this for you.
         *
         * - Note: Best practice is to use a salted hash of your unique app user ids.
         *
         * - Important: Set this property if you have your own user identifiers that you manage.
         */
        @_disfavoredOverload
        @objc public func with(appUserID: String?) -> Builder {
            self.appUserID = appUserID
            return self
        }

        @available(*, deprecated, message: """
        The appUserID passed to logIn is a constant string known at compile time.
        This is likely a programmer error. This ID is used to identify the current user.
        See https://docs.revenuecat.com/docs/user-ids for more information.
        """)
        // swiftlint:disable:next missing_docs
        public func with(appUserID: StaticString) -> Configuration.Builder {
            Logger.warn(Strings.identity.logging_in_with_static_string)
            return self.with(appUserID: "\(appUserID)")
        }

        /**
         * Set `purchasesAreCompletedBy`.
         * - Parameter purchasesAreCompletedBy: Set this to ``PurchasesAreCompletedBy/myApp``
         * if you have your own IAP implementation and want to use only RevenueCat's backend.
         * Default is ``PurchasesAreCompletedBy/revenueCat``.
         * - Parameter storeKitVersion: Set the StoreKit version you're using to make purchases.
         */
        @objc public func with(
            purchasesAreCompletedBy: PurchasesAreCompletedBy,
            storeKitVersion: StoreKitVersion
        ) -> Configuration.Builder {
            self.purchasesAreCompletedBy = purchasesAreCompletedBy
            self.storeKitVersion = storeKitVersion
            return self
        }

        /**
         * Set `userDefaults`.
         * - Parameter userDefaults: Custom `UserDefaults` to use
         */
        @objc public func with(userDefaults: UserDefaults) -> Builder {
            self.userDefaults = userDefaults
            return self
        }

        /**
         * Set `dangerousSettings`.
         * - Parameter dangerousSettings: Only use if suggested by RevenueCat support team.
         */
        @objc public func with(dangerousSettings: DangerousSettings) -> Builder {
            self.dangerousSettings = dangerousSettings
            return self
        }

        /// Set `networkTimeout`.
        @objc public func with(networkTimeout: TimeInterval) -> Builder {
            self.networkTimeout = .custom(clamped(timeout: networkTimeout))
            return self
        }

        /// Set `storeKit1Timeout`.
        @objc public func with(storeKit1Timeout: TimeInterval) -> Builder {
            self.storeKit1Timeout = clamped(timeout: storeKit1Timeout)
            return self
        }

        /// Set `platformInfo`.
        @objc public func with(platformInfo: Purchases.PlatformInfo) -> Builder {
            self.platformInfo = platformInfo
            return self
        }

        #endif

        /// Set `showStoreMessagesAutomatically`. Enabled by default.
        /// If enabled, if the user has billing issues, has yet to accept a price increase consent, is eligible for a
        /// win-back offer, or there are other messages from StoreKit, they will be displayed automatically when
        /// the app is initialized.
        ///
        /// If you want to disable this behavior so that you can customize when these messages are shown, make sure
        /// you configure the SDK as early as possible in the app's lifetime, otherwise messages will be displayed
        /// automatically.
        /// Then use the ``Purchases/showStoreMessages(for:)`` method to display the messages.
        /// More information:  https://rev.cat/storekit-message
        /// - Important: Set this property only if you're using Swift. If you're using ObjC, you won't be able to call
        /// the related methods
        @objc public func with(showStoreMessagesAutomatically: Bool) -> Builder {
            self.showStoreMessagesAutomatically = showStoreMessagesAutomatically
            return self
        }

        #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION

        /// Set ``Configuration/EntitlementVerificationMode``.
        ///
        /// Defaults to ``Configuration/EntitlementVerificationMode/disabled``.
        ///
        /// The result of the verification can be obtained from ``EntitlementInfos/verification`` or
        /// ``EntitlementInfo/verification``.
        ///
        /// - Note: This feature requires iOS 13+.
        /// - Warning:  When changing from ``Configuration/EntitlementVerificationMode/disabled``
        /// to ``Configuration/EntitlementVerificationMode/informational``
        /// the SDK will clear the ``CustomerInfo`` cache.
        /// This means that users will need to connect to the internet to get back their entitlements.
        ///
        /// ### Related Articles
        /// - [Documentation](https://rev.cat/trusted-entitlements)
        ///
        /// ### Related Symbols
        /// - ``Configuration/EntitlementVerificationMode``
        /// - ``VerificationResult``
        @objc public func with(entitlementVerificationMode mode: EntitlementVerificationMode) -> Builder {
            self.entitlementVerificationMode = mode
            return self
        }

        /// Enabling diagnostics sends performance and debugging information from the SDK to RevenueCat,
        /// including response times, cache hits, and error codes.
        /// This information is anonymous and cannot be traced back to the end user.
        ///
        /// Diagnostics are not sent to RevenueCat by default. They can be enabled locally by calling this
        /// method with `true`, or remotely only at the developer's request or with their explicit approval.
        /// A remote setting takes precedence over the value configured here.
        ///
        /// Defaults to `false`.
        ///
        @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
        @objc public func with(diagnosticsEnabled: Bool) -> Builder {
            self.diagnosticsEnabled = diagnosticsEnabled
            return self
        }

        #endif

        /// Set ``StoreKitVersion``.
        ///
        /// Defaults to ``StoreKitVersion/default`` which lets the SDK select
        /// the most appropriate version of StoreKit. Currently defaults to StoreKit 2.
        ///
        /// - Note: StoreKit 2 is only available on iOS 15+. StoreKit 1 will be used for previous iOS versions
        /// regardless of this setting.
        ///
        /// ### Related Symbols
        /// - ``StoreKitVersion``
        @objc public func with(storeKitVersion version: StoreKitVersion) -> Builder {
            self.storeKitVersion = version
            return self
        }

        /// Sets the initial task priority for automatic introductory-offer eligibility warm-up.
        ///
        /// Defaults to `.userInitiated`, so a paywall presented right after configuration doesn't wait
        /// behind other background work. This is a scheduling preference and does not guarantee a
        /// particular response time from StoreKit.
        ///
        /// This setting only affects eligibility warm-up. Asset and font warm-ups remain at `.background`.
        @discardableResult
        @_spi(Experimental)
        public func with(introEligibilityWarmupPriority: TaskPriority) -> Builder {
            self.introEligibilityWarmupPriority = introEligibilityWarmupPriority
            return self
        }

        /// Set how the SDK collects device identifiers. ``DeviceIdentifierCollectionMode/automatic`` by default.
        @objc public func with(deviceIdentifierCollectionMode: DeviceIdentifierCollectionMode) -> Builder {
            self.deviceIdentifierCollectionMode = deviceIdentifierCollectionMode
            return self
        }

        /// Set `automaticDeviceIdentifierCollectionEnabled`. This is enabled by default.
        ///
        /// `true` is equivalent to ``DeviceIdentifierCollectionMode/automatic`` and `false` to
        /// ``DeviceIdentifierCollectionMode/functional``.
        @available(*, deprecated,
                    message: "Use with(deviceIdentifierCollectionMode:): .automatic for true, .functional for false")
        @objc public func with(automaticDeviceIdentifierCollectionEnabled: Bool) -> Builder {
            self.deviceIdentifierCollectionMode = automaticDeviceIdentifierCollectionEnabled ? .automatic : .functional
            return self
        }

        /// Sets the authentication configuration. This is *disabled* by default.
        ///
        /// Enabling tells the SDK to prefer using token-based user sessions for communicating with the server.
        /// The ``AuthenticationConfiguration`` may include extra information to customize how the
        /// SDK behaves.
        @_spi(Internal)
        @objc(withAuthenticationConfiguration:)
        public func with(authenticationConfiguration: AuthenticationConfiguration) -> Builder {
            self.authConfiguration = authenticationConfiguration.config
            return self
        }

        /// Set `iamEnabled`. This is *disabled* by default.
        ///
        /// Enabling tells the SDK to prefer using token-based user sessions for communicating with the server.
        ///
        /// - SeeAlso: ``with(authenticationConfiguration:)``
        @_spi(Internal)
        @available(*, deprecated, message: "Use `with(authenticationConfiguration:)` instead")
        @objc(withIAMEnabled:)
        public func with(iamEnabled: Bool) -> Builder {
            if iamEnabled {
                self.authConfiguration = AuthenticationConfiguration().config
            } else {
                self.authConfiguration = nil
            }
            return self
        }

        /// Set `iamEnabled` with a specific keychain access group. This is *disabled* by default.
        ///
        /// Enabling tells the SDK to prefer using token-based user sessions for communicating with the server.
        /// Use the `keychainAccessGroup` parameter to share tokens between your app and its extensions.
        ///
        /// - SeeAlso: ``with(authenticationConfiguration:)``
        @_spi(Internal)
        @available(*, deprecated, message: "Use `with(authenticationConfiguration:)` instead")
        @objc(withIAMEnabled:keychainAccessGroup:)
        public func with(iamEnabled: Bool, keychainAccessGroup: String) -> Builder {
            if iamEnabled {
                let config = AuthenticationConfiguration()
                config.keychainAccessGroup = keychainAccessGroup
                self.authConfiguration = config.config
            } else {
                self.authConfiguration = nil
            }
            return self
        }

        /// Set `useExternalPurchaseCustomLinks`. This is *disabled* by default.
        ///
        /// Enabling it makes a web purchase button that opens its link in the external browser take part in
        /// Apple's external purchase custom link programme: the customer is shown Apple's disclosure notice,
        /// and the purchase is reported to Apple.
        ///
        /// - Parameter enableExternalPurchasesInSimulator: Whether the simulator offers external purchases in any
        /// storefront. When disabled, the simulator behaves as a device does for a customer who is not
        /// [eligible](https://developer.apple.com/documentation/storekit/externalpurchasecustomlink/iseligible).
        /// Defaults to `true`. Has no effect on a physical device, nor while `useExternalPurchaseCustomLinks` is
        /// `false`.
        ///
        /// - Important: The app has to carry Apple's external purchase link entitlement, otherwise no
        /// purchase can be made outside the App Store.
        ///
        /// - Note: `ExternalPurchaseCustomLink.isEligible` returns `false` in the simulator, so Apple's disclosure
        /// notice cannot be shown and an external purchase token cannot be minted there.
        @_spi(Experimental)
        public func with(useExternalPurchaseCustomLinks: Bool,
                         enableExternalPurchasesInSimulator: Bool = true) -> Builder {
            self.useExternalPurchaseCustomLinks = useExternalPurchaseCustomLinks
            self.enableExternalPurchasesInSimulator = enableExternalPurchasesInSimulator
            return self
        }

        /// Generate a ``Configuration`` object given the values configured by this builder.
        @objc public func build() -> Configuration {
            return Configuration(with: self)
        }

        private func clamped(timeout: TimeInterval) -> TimeInterval {
            guard timeout >= Self.minimumTimeout else {
                Logger.warn(
                    Strings.configure.timeout_lower_than_minimum(
                        timeout: timeout,
                        minimum: Self.minimumTimeout
                    )
                )
                return Self.minimumTimeout
            }

            return timeout
        }

        /// Overrides the preferred locale for RevenueCatUI components.
        ///
        /// - Parameter preferredUILocaleOverride: A locale string in the format "language_region" (e.g., "en_US").
        ///
        /// Defaults to `nil`, which means using the default user locale for RevenueCatUI components.
        @objc public func with(preferredUILocaleOverride: String?) -> Builder {
            self.preferredLocale = preferredUILocaleOverride
            return self
        }
    }

}

// MARK: - Public Keys

extension Configuration.Builder {

    // Ad tracking APIs are intentionally Swift-only.
    /// Sets whether recording new RevenueCat ad events is initially enabled. Defaults to `true`.
    ///
    /// Pass the app's current decision on each launch; the SDK does not persist this setting
    /// or infer it from ATT or an ad network. Pass `false` while the decision is unknown.
    ///
    /// Change this setting at runtime with ``AdTracker/isEnabled``. It does not affect purchases,
    /// ad presentation, or reward verification. Reward analytics obey this setting.
    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    public func with(adTrackingEnabled: Bool) -> Configuration.Builder {
        self.adTrackingEnabled = adTrackingEnabled
        return self
    }

}

extension Configuration {

    static let storeKitRequestTimeoutDefault: TimeInterval = 30
    static let networkTimeoutDefault: TimeInterval = 60
    static let introEligibilityWarmupPriorityDefault: TaskPriority = .userInitiated

    /// Defines how strict ``EntitlementInfo`` verification ought to be.
    ///
    /// ### Related Articles
    /// - [Documentation](https://rev.cat/trusted-entitlements)
    ///
    /// ### Related Symbols
    /// - ``VerificationResult``
    /// - ``Configuration/Builder/with(entitlementVerificationMode:)``
    /// - ``EntitlementInfos/verification``
    @objc(RCEntitlementVerificationMode)
    public enum EntitlementVerificationMode: Int {

        /// The SDK will not perform any entitlement verification.
        case disabled = 0

        /// Enable entitlement verification.
        ///
        /// If verification fails, this will be indicated with ``VerificationResult/failed``
        /// but parsing will not fail.
        ///
        /// This can be useful if you want to handle validation failures but still grant access.
        case informational = 1

        /// Enable entitlement verification.
        ///
        /// If verification fails when fetching ``CustomerInfo`` and/or ``EntitlementInfos``
        /// ``ErrorCode/signatureVerificationFailed`` will be thrown.
        @available(*, unavailable, message: "This will be supported in a future release")
        case enforced = 2

    }

}

// MARK: - API Key Validation

// Visible for testing
extension Configuration {

    enum APIKeyValidationResult {
        case validApplePlatform

        /// An API key used for the Simulated Store.
        ///
        /// Note that "Simulated Store" is the internal name of the "Test Store".
        case simulatedStore
        case otherPlatforms
        case legacy
    }

    static func validateAndLog(apiKey: String) -> APIKeyValidationResult {
        let validationResult = self.validate(apiKey: apiKey)
        validationResult.logIfNeeded()
        return validationResult
    }

    private static let applePlatformKeyPrefixes: Set<String> = ["appl_", "mac_"]
    private static let simulatedStoreKeyPrefix = "test_"

    private static func validate(apiKey: String) -> APIKeyValidationResult {
        if apiKey.hasPrefix(simulatedStoreKeyPrefix) {
            // Simulated Store key format: "test_CtDdmbdWBySmqJeeQUTyrNxETUVkajsJ"
            return .simulatedStore
        }

        if applePlatformKeyPrefixes.contains(where: { prefix in apiKey.hasPrefix(prefix) }) {
            // Apple key format: "apple_CtDdmbdWBySmqJeeQUTyrNxETUVkajsJ"
            return .validApplePlatform
        } else if apiKey.contains("_") {
            // Other platforms format: "otherplatform_CtDdmbdWBySmqJeeQUTyrNxETUVkajsJ"
            return .otherPlatforms
        } else {
            // Legacy key format: "CtDdmbdWBySmqJeeQUTyrNxETUVkajsJ"
            return .legacy
        }
    }
}

extension Configuration.APIKeyValidationResult {

    fileprivate func logIfNeeded() {
        switch self {
        case .validApplePlatform: break
        case .simulatedStore: Logger.warn(Strings.configure.simulatedStoreAPIKey)
        case .legacy: Logger.debug(Strings.configure.legacyAPIKey)
        case .otherPlatforms: Logger.error(Strings.configure.invalidAPIKey)
        }
    }

}

// MARK: - Slow Operation Thresholds

extension Configuration {

    /// Thresholds that determine when `TimingUtil` log warnings for slow operations.
    internal enum TimingThreshold: TimingUtil.Duration {

        case productRequest = 3
        case introEligibility = 2
        case purchasedProducts = 1

    }

}

extension Configuration.APIKeyValidationResult {

    /// Whether configuring the SDK with this API key must be blocked in Release builds.
    /// `uiPreviewMode` and `forceAllowTestStoreInReleaseBuilds` are opt-ins that intentionally bypass the guard.
    // Visible for testing
    func shouldBlockSimulatedStoreAPIKeyInRelease(dangerousSettings: DangerousSettings) -> Bool {
        return self == .simulatedStore
            && !dangerousSettings.uiPreviewMode
            && !dangerousSettings.forceAllowTestStoreInReleaseBuilds
    }

    func checkForSimulatedStoreAPIKeyInRelease(systemInfo: SystemInfo, apiKey: String) {
        // The `BYPASS_SIMULATED_STORE_RELEASE_CHECK` compilation flag opts out of the Release-build
        // safeguard. It exists for SDK consumers (e.g. purchases-kmp) that ship the SDK as a
        // pre-compiled binary always built in Release configuration, where this check would
        // otherwise crash apps that use a Test Store API key during development. Setting this flag
        // means apps shipped to production with a Test Store API key won't be caught at runtime.
        #if !DEBUG && !BYPASS_SIMULATED_STORE_RELEASE_CHECK
        guard self.shouldBlockSimulatedStoreAPIKeyInRelease(dangerousSettings: systemInfo.dangerousSettings) else {
            return
        }

        let redactedApiKey = apiKey.asRedactedAPIKey

        // In release builds, we intentionally crash to prevent submitting an app with a Test Store API key.
        //
        // Also note that developing with a Test Store API key isn't supported when adding the SDK dependency
        // as an XCFramework, since the XCFramework is built using the Release configuration.
        Task {
            let errorMessage = "[RevenueCat]: Test Store API key used in Release build: \(redactedApiKey). " +
            "Please configure the App Store app on the RevenueCat dashboard and use its corresponding Apple API key " +
            "before releasing. Visit https://rev.cat/sdk-test-store to learn more."

            Logger.error(errorMessage)

            let uiHelper = DefaultSimulatedStorePurchaseUI(systemInfo: systemInfo)
            await uiHelper.showTestKeyInReleaseAlert(redactedApiKey: redactedApiKey)

            fatalError(errorMessage)
        }
        #endif
    }
}

/// Defines which device identifiers the SDK sends to RevenueCat without an explicit call.
///
/// ``Purchases/collectDeviceIdentifiers()`` collects them in every mode.
///
/// ### Related Symbols
/// - ``Configuration/Builder/with(deviceIdentifierCollectionMode:)``
@objc(RCDeviceIdentifierCollectionMode)
public final class DeviceIdentifierCollectionMode: NSObject {

    enum Value {
        case automatic, functional, manualOnly
    }

    let value: Value

    /// The SDK sends the device's `identifierForVendor` in the `X-Apple-Device-Identifier` header of
    /// its requests, and collects device identifiers like IDFA, IDFV or IP, if available, when setting
    /// the identifier for an attribution network. For example, when calling
    /// ``Purchases/setAdjustID(_:)`` or ``Purchases/setAppsflyerID(_:)``.
    /// This is required by some attribution networks to attribute installs and re-installs.
    ///
    /// The IDFA is all zeros unless the user has authorized tracking. The IDFV and IP are collected
    /// regardless.
    @objc public static let automatic = DeviceIdentifierCollectionMode(.automatic)

    /// The SDK only sends the device's `identifierForVendor` in the `X-Apple-Device-Identifier` header
    /// of its requests. RevenueCat needs it to validate StoreKit 1 receipts created with a StoreKit
    /// Configuration file in Xcode. In macOS and Mac Catalyst sandbox builds, the header carries an
    /// identifier derived from the device's MAC address instead.
    @objc public static let functional = DeviceIdentifierCollectionMode(.functional)

    /// The SDK does not send the `X-Apple-Device-Identifier` header and only collects device
    /// identifiers when ``Purchases/collectDeviceIdentifiers()`` is called.
    ///
    /// - Warning: RevenueCat needs the `X-Apple-Device-Identifier` header to validate StoreKit 1
    /// receipts created with a StoreKit Configuration file in Xcode. In this mode, those test
    /// purchases fail.
    @objc public static let manualOnly = DeviceIdentifierCollectionMode(.manualOnly)

    var collectsAutomatically: Bool {
        switch self.value {
        case .automatic: return true
        case .functional, .manualOnly: return false
        }
    }

    var sendsHeader: Bool {
        switch self.value {
        case .automatic, .functional: return true
        case .manualOnly: return false
        }
    }

    private init(_ value: Value) {
        self.value = value
    }

}
