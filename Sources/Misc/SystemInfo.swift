//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  SystemInfo.swift
//
//  Created by Joshua Liebowitz on 6/29/21.
//

import Foundation

#if os(iOS) || os(tvOS) || VISION_OS || targetEnvironment(macCatalyst)
import UIKit
#elseif os(watchOS)
import UIKit
import WatchKit
#elseif os(macOS)
import AppKit
#endif

// swiftlint:disable file_length
class SystemInfo {

    // swiftlint:disable:next force_unwrapping
    static let appleSubscriptionsURL = URL(string: "https://apps.apple.com/account/subscriptions")!

    static var forceUniversalAppStore: Bool {
        get { self._forceUniversalAppStore.value }
        set { self._forceUniversalAppStore.value = newValue }
    }

    let storeKitVersion: StoreKitVersion

    /// The public API key used to configure the SDK.
    let apiKey: String

    private var _apiKeyValidationResult: Configuration.APIKeyValidationResult
    var apiKeyValidationResult: Configuration.APIKeyValidationResult {
        get { return self._apiKeyValidationResult }
        set { self._apiKeyValidationResult = newValue }
    }

    /// Whether the API key used to configure the SDK is a Simulated Store API key.
    var isSimulatedStoreAPIKey: Bool {
        return self.apiKeyValidationResult == .simulatedStore
    }

    let operationDispatcher: OperationDispatcher
    let platformFlavor: String
    let platformFlavorVersion: String?
    let platformAdditionalHeaders: [String: String]
    let responseVerificationMode: Signing.ResponseVerificationMode
    let dangerousSettings: DangerousSettings

    /// Whether the app takes part in Apple's external purchase custom link programme, and whether the simulator
    /// offers external purchases in any storefront, see
    /// ``Configuration/Builder/with(useExternalPurchaseCustomLinks:enableExternalPurchasesInSimulator:)``.
    let useExternalPurchaseCustomLinks: Bool
    let enableExternalPurchasesInSimulator: Bool

    let deviceIdentifierCollectionMode: DeviceIdentifierCollectionMode

    let clock: ClockType
    private let preferredLocalesProvider: PreferredLocalesProvider

    var finishTransactions: Bool {
        get { return self._finishTransactions.value }
        set { self._finishTransactions.value = newValue }
    }

    var isAppBackgroundedState: Bool {
        get { self._isAppBackgroundedState.value }
        set { self._isAppBackgroundedState.value = newValue }
    }

    var bundle: Bundle { return self._bundle.value }

    var observerMode: Bool { return !self.finishTransactions }

    private let sandboxEnvironmentDetector: SandboxEnvironmentDetector
    private let storefrontProvider: StorefrontProviderType
    private let _finishTransactions: Atomic<Bool>
    private let _isAppBackgroundedState: Atomic<Bool>
    private let _bundle: Atomic<Bundle>
    private let _isSandbox: Atomic<Bool?> = nil

    private static let _forceUniversalAppStore: Atomic<Bool> = false
    private static let _proxyURL: Atomic<URL?> = nil

    // swiftlint:disable:next force_unwrapping
    static let defaultApiBaseURL = URL(string: "https://api.revenuecat.com")!
    private static let _apiBaseURL: Atomic<URL> = .init(defaultApiBaseURL)

    var isSandbox: Bool {
        return self._isSandbox.modify { cachedValue in
            if let cachedValue {
                return cachedValue
            }

            let isSandbox = self.sandboxEnvironmentDetector.isSandbox
            cachedValue = isSandbox
            return isSandbox
        }
    }

    /// Sandbox classification sent to the backend for this SDK session.
    var isSandboxForAPIRequests: Bool {
        return self.isSandbox || self.isSimulatedStoreAPIKey
    }

    /// Whether remote config lifecycle wiring is enabled. Paywall workflows read entirely through
    /// remote config, so this is also the gate for workflows: there's no separate workflows switch,
    /// since the two ship together.
    var remoteConfigEnabled: Bool {
        return !self.dangerousSettings.customEntitlementComputation
    }

    var isDebugBuild: Bool {
#if DEBUG
        return true
#else
        return false
#endif
    }

    var storefront: StorefrontType? {
        return self.storefrontProvider.currentStorefront
    }

    static var frameworkVersion: String {
        return "5.114.0"
    }

    static var installationMethod: String {
        #if SWIFT_PACKAGE
        return "spm"
        #elseif COCOAPODS
        return "cocoapods"
        #elseif CARTHAGE_SOURCE
        return "carthage_source"
        #elseif RC_XCFRAMEWORK
        return "xcframework"
        #else
        return "unknown"
        #endif
    }

    static var systemVersion: String {
        return ProcessInfo.processInfo.operatingSystemVersionString
    }

    static var appVersion: String {
        return Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    static var buildVersion: String {
        return Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
    }

    static var bundleIdentifier: String {
        return Bundle.main.bundleIdentifier ?? ""
    }

    static var platformHeader: String {
        return Self.forceUniversalAppStore ? "iOS" : self.platformHeaderConstant
    }

    static var deviceVersion: String {
        var systemInfo = utsname()
        uname(&systemInfo)

        let machineMirror = Mirror(reflecting: systemInfo.machine)
        let identifier = machineMirror.children.reduce("") { identifier, element in
            guard let value = element.value as? Int8, value != 0 else { return identifier }
            return identifier + String(UnicodeScalar(UInt8(value)))
        }

        return identifier
    }

    var identifierForVendor: String? {
        // Should match available platforms in
        // https://developer.apple.com/documentation/uikit/uidevice?language=swift
        // https://developer.apple.com/documentation/watchkit/wkinterfacedevice?language=swift

        #if os(iOS) || os(tvOS) || VISION_OS
            // Fix-me: `UIDevice.current` is `@MainActor` so this method
            // will need to be marked as such too.
            return UIDevice.current.identifierForVendor?.uuidString
        #elseif os(watchOS)
            return WKInterfaceDevice.current().identifierForVendor?.uuidString
        #elseif os(macOS) || targetEnvironment(macCatalyst)
            return self.isSandbox ? MacDevice.identifierForVendor?.uuidString : nil
        #else
            return nil
        #endif
    }

    static var proxyURL: URL? {
        get { return self._proxyURL.value }
        set {
            self._proxyURL.value = newValue

            if let privateProxyURLString = newValue?.absoluteString {
                Logger.info(Strings.configure.configuring_purchases_proxy_url_set(url: privateProxyURLString))
            }
        }
    }

    /*
     Allows for updating the base URL for API calls that use `HTTPRequest.Path`.
     Useful for testing in case we want to perform tests against another instance of our backend.
     
     We've decided not to use the proxy URL for this, because it's behavior is slightly different. 
     Specifically, when using a proxy URL the fallback logic is not used, because all requests should 
     be going through the proxy URL instead. 
     */
    static var apiBaseURL: URL {
        get { return self._apiBaseURL.value }
        set {
            self._apiBaseURL.value = newValue
        }
    }

    static let appSessionID = UUID()

    init(platformInfo: Purchases.PlatformInfo?,
         finishTransactions: Bool,
         operationDispatcher: OperationDispatcher = .default,
         bundle: Bundle = .main,
         sandboxEnvironmentDetector: SandboxEnvironmentDetector = BundleSandboxEnvironmentDetector.default,
         storefrontProvider: StorefrontProviderType = DefaultStorefrontProvider(),
         storeKitVersion: StoreKitVersion = .default,
         apiKey: String,
         apiKeyValidationResult: Configuration.APIKeyValidationResult = .validApplePlatform,
         responseVerificationMode: Signing.ResponseVerificationMode = .default,
         dangerousSettings: DangerousSettings? = nil,
         useExternalPurchaseCustomLinks: Bool = false,
         enableExternalPurchasesInSimulator: Bool = true,
         deviceIdentifierCollectionMode: DeviceIdentifierCollectionMode,
         isAppBackgrounded: Bool? = nil,
         clock: ClockType = Clock.default,
         preferredLocalesProvider: PreferredLocalesProvider) {
        self.platformFlavor = platformInfo?.flavor ?? "native"
        self.platformFlavorVersion = platformInfo?.version
        self.platformAdditionalHeaders = HTTPClient.validAdditionalHeaders(platformInfo?.additionalHeaders ?? [:])
        self._bundle = .init(bundle)

        self._finishTransactions = .init(finishTransactions)
        self._isAppBackgroundedState = .init(isAppBackgrounded ?? false)
        self.operationDispatcher = operationDispatcher
        self.storeKitVersion = storeKitVersion
        self.apiKey = apiKey
        self._apiKeyValidationResult = apiKeyValidationResult
        self.sandboxEnvironmentDetector = sandboxEnvironmentDetector
        self.storefrontProvider = storefrontProvider
        self.responseVerificationMode = responseVerificationMode
        self.dangerousSettings = dangerousSettings ?? DangerousSettings()
        self.useExternalPurchaseCustomLinks = useExternalPurchaseCustomLinks
        self.enableExternalPurchasesInSimulator = enableExternalPurchasesInSimulator
        self.deviceIdentifierCollectionMode = deviceIdentifierCollectionMode
        self.clock = clock
        self.preferredLocalesProvider = preferredLocalesProvider

        if isAppBackgrounded == nil {
            self.isApplicationBackgrounded { isAppBackgrounded in
                self.isAppBackgroundedState = isAppBackgrounded
            }
        }
    }

    var supportsOfflineEntitlements: Bool {
        !self.observerMode && !self.dangerousSettings.customEntitlementComputation
    }

    /// Asynchronous API to check if app is backgrounded at a specific moment.
    func isApplicationBackgrounded(completion: @escaping @Sendable (Bool) -> Void) {
        self.operationDispatcher.dispatchOnMainActor {
            var isApplicationBackgrounded: Bool = false
            #if os(iOS) || os(tvOS) || VISION_OS
            isApplicationBackgrounded = self.isApplicationBackgroundedIOSAndTVOS
            #elseif os(watchOS)
            isApplicationBackgrounded = self.isApplicationBackgroundedWatchOS
            #endif
            completion(isApplicationBackgrounded)
        }
    }

    #if targetEnvironment(simulator)
    static let isRunningInSimulator = true
    #else
    static let isRunningInSimulator = false
    #endif

    var isRunningInSimulator: Bool {
        return Self.isRunningInSimulator
    }

    func isOperatingSystemAtLeast(_ version: OperatingSystemVersion) -> Bool {
        return ProcessInfo.processInfo.isOperatingSystemAtLeast(version)
    }

    /// Checks for exposure to https://github.com/RevenueCat/purchases-ios/issues/4954
    func isSubjectToKnownIssue_18_4_sim() -> Bool {
        let firstOSVersionWithBug = OperatingSystemVersion(majorVersion: 18,
                                                           minorVersion: 4,
                                                           patchVersion: 0)

        // Conservative estimate. No Simulator iOS fix version currently known (as at 2025-04-15).
        let firstOSVersionWithFix = OperatingSystemVersion(majorVersion: 18,
                                                           minorVersion: 5,
                                                           patchVersion: 0)

        return SystemInfo.isRunningInSimulator
            && self.isOperatingSystemAtLeast(firstOSVersionWithBug)
            && !self.isOperatingSystemAtLeast(firstOSVersionWithFix)
    }

    #if os(iOS) || os(tvOS) || VISION_OS
    var sharedUIApplication: UIApplication? {
        return Self.sharedUIApplication
    }

    static var sharedUIApplication: UIApplication? {
        return UIApplication.value(forKey: "sharedApplication") as? UIApplication
    }

    #endif

    static func isAppleSubscription(managementURL: URL) -> Bool {
        guard let host = managementURL.host else { return false }
        return host.contains("apple.com")
    }

    /// Returns the preferred locales, including the locale override if set.
    var preferredLocales: [String] {
        return self.preferredLocalesProvider.preferredLocales
    }

    /// Developer-set preferred locale.
    ///
    /// `preferredLocales` already includes it if set, so this property is only useful for reading the override value.
    var preferredLocaleOverride: String? {
        return self.preferredLocalesProvider.preferredLocaleOverride
    }

    func overridePreferredLocale(_ locale: String?) {
        self.preferredLocalesProvider.overridePreferredLocale(locale)
    }

    func setPreferApplicationLocale(_ enabled: Bool) {
        self.preferredLocalesProvider.setPreferApplicationLocale(enabled)
    }
}

#if os(iOS) || os(tvOS) || VISION_OS
extension SystemInfo {

    @available(iOS 13.0, macCatalyst 13.1, tvOS 13.0, *)
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    @available(watchOSApplicationExtension, unavailable)
    @MainActor
    var currentWindowScene: UIWindowScene {
        get throws {
            let scene = self.sharedUIApplication?.currentWindowScene

            return try scene.orThrow(ErrorUtils.storeProblemError(withMessage: "Failed to get UIWindowScene"))
        }
    }
}
#endif

extension SystemInfo: SandboxEnvironmentDetector {}

// @unchecked because:
// - Class is not `final` (it's mocked). This implicitly makes subclasses `Sendable` even if they're not thread-safe.
extension SystemInfo: @unchecked Sendable {}

extension SystemInfo {

    #if targetEnvironment(macCatalyst)
    static let platformHeaderConstant = "uikitformac"
    #elseif os(iOS)
    static let platformHeaderConstant = "iOS"
    #elseif os(watchOS)
    static let platformHeaderConstant = "watchOS"
    #elseif os(tvOS)
    static let platformHeaderConstant = "tvOS"
    #elseif os(macOS)
    static let platformHeaderConstant = "macOS"
    #elseif VISION_OS
    static let platformHeaderConstant = "visionOS"
    #endif

    static var applicationWillEnterForegroundNotification: Notification.Name {
        #if os(iOS) || os(tvOS) || VISION_OS
            UIApplication.willEnterForegroundNotification
        #elseif os(macOS)
            NSApplication.willBecomeActiveNotification
        #elseif os(watchOS)
            Notification.Name.NSExtensionHostWillEnterForeground
        #endif
    }

    static var applicationWillResignActiveNotification: Notification.Name {
        #if os(iOS) || os(tvOS) || VISION_OS
            UIApplication.willResignActiveNotification
        #elseif os(macOS)
            NSApplication.willResignActiveNotification
        #elseif os(watchOS)
            Notification.Name.NSExtensionHostWillResignActive
        #endif
    }

    static var applicationDidEnterBackgroundNotification: Notification.Name {
        #if os(iOS) || os(tvOS) || VISION_OS
            UIApplication.didEnterBackgroundNotification
        #elseif os(macOS)
            NSApplication.didResignActiveNotification
        #elseif os(watchOS)
            Notification.Name.NSExtensionHostDidEnterBackground
        #endif
    }

    /// Returns the appropriate `Notification.Name` for the OS's didBecomeActive notification,
    /// indicating that the application did become active. This value is only nil for watchOS
    /// versions below 7.0.
    static var applicationDidBecomeActiveNotification: Notification.Name? {
        #if os(iOS) || os(tvOS) || VISION_OS || targetEnvironment(macCatalyst)
            return UIApplication.didBecomeActiveNotification
        #elseif os(macOS)
            return NSApplication.didBecomeActiveNotification
        #elseif os(watchOS)
        if #available(watchOS 9, *) {
            return WKApplication.didBecomeActiveNotification
        }
        if #available(watchOS 7, *) {
            // Work around for "Symbol not found" dyld crashes on watchOS 7.0..<9.0
            return Notification.Name("WKApplicationDidBecomeActiveNotification")
        }
        // There's no equivalent notification available on watchOS <7.
        return nil
        #endif
    }

    var isAppExtension: Bool {
        return self.bundle.bundlePath.hasSuffix(".appex")
    }
}

private extension SystemInfo {

    #if os(iOS) || os(tvOS) || VISION_OS

    // iOS/tvOS App extensions can't access UIApplication.sharedApplication, and will fail to compile if any calls to
    // it are made. There are no pre-processor macros available to check if the code is running in an app extension,
    // so we check if we're running in an app extension at runtime, and if not, we use KVC to call sharedApplication.
    @MainActor
    var isApplicationBackgroundedIOSAndTVOS: Bool {
        if self.isAppExtension {
            return true
        }

        guard let sharedUIApplication = self.sharedUIApplication else { return false }
        return sharedUIApplication.applicationState == .background
    }

    #elseif os(watchOS)

    @MainActor
    var isApplicationBackgroundedWatchOS: Bool {
        var isSingleTargetApplication: Bool {
            return Bundle.main.infoDictionary?.keys.contains("WKApplication") == true
        }

        if #available(watchOS 7.0, *), self.isOperatingSystemAtLeast(.init(majorVersion: 9,
                                                                           minorVersion: 0,
                                                                           patchVersion: 0)) {
            // `WKApplication` works on both dual-target and single-target apps
            // When running on watchOS 9.0+
            return WKApplication.shared().applicationState == .background
        } else {
            if isSingleTargetApplication {
                // Before watchOS 9.0, single-target apps don't allow using `WKExtension` or `WKApplication`
                // (see https://github.com/RevenueCat/purchases-ios/issues/1891)
                // So we can't detect if it's running in the background
                return false
            } else {
                return WKExtension.shared().applicationState == .background
            }
        }
    }

    #endif
}
