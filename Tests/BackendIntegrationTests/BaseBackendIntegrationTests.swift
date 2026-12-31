//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  BaseBackendIntegrationTests.swift
//
//  Created by Nacho Soto on 4/1/22.

import Nimble
import XCTest

#if ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
@_spi(Internal) @testable import RevenueCat_CustomEntitlementComputation
#else
@_spi(Internal) @testable import RevenueCat
#endif

final class TestPurchaseDelegate: NSObject, PurchasesDelegate, Sendable {

    private let _customerInfo: Atomic<CustomerInfo?> = nil
    private let _customerInfoUpdateCount: Atomic<Int> = .init(0)
    private let _receivedCustomerInfos: Atomic<[CustomerInfo]> = .init([])

    func purchases(_ purchases: Purchases, receivedUpdated customerInfo: CustomerInfo) {
        self._customerInfo.set(customerInfo)
        self._customerInfoUpdateCount.increment()
        self._receivedCustomerInfos.modify { $0.append(customerInfo) }
    }

    var customerInfo: CustomerInfo? { return self._customerInfo.value }
    var customerInfoUpdateCount: Int { return self._customerInfoUpdateCount.value }
    /// Every `CustomerInfo` received, in order.
    var receivedCustomerInfos: [CustomerInfo] { return self._receivedCustomerInfos.value }

}

@MainActor
class BaseBackendIntegrationTests: TestCase {

    private var userDefaults: UserDefaults!
    private var applicationSupportDirectory: URL!
    private var testUUID: UUID!

    // swiftlint:disable:next weak_delegate
    private(set) var purchasesDelegate: TestPurchaseDelegate!

    private var mainThreadMonitor: MainThreadMonitor!
    private let eligibilityWarmups = EligibilityWarmupTracker()

    private let trackedInstances: Atomic<[[WeakBox<AnyObject>]]> = .init([])

    private nonisolated let _enableReceiptFetchRetry: Atomic<Bool> = true
    private nonisolated let _forceServerErrorStrategy: Atomic<ForceServerErrorStrategy?> = nil

    nonisolated var forceServerErrorStrategy: ForceServerErrorStrategy? {
        get { self._forceServerErrorStrategy.value }
        set { self._forceServerErrorStrategy.set(newValue) }
    }

    static var isSandbox: Bool = true {
        didSet {
            BundleSandboxEnvironmentDetector.default = MockSandboxEnvironmentDetector(isSandbox: Self.isSandbox)
        }
    }

    // MARK: - Overridable configuration

    class var storeKitVersion: StoreKitVersion { return .default }
    class var observerMode: Bool { return false }
    class var responseVerificationMode: Signing.ResponseVerificationMode {
        return .enforced(Signing.loadPublicKey())
    }
    nonisolated var enableReceiptFetchRetry: Bool {
        get { self._enableReceiptFetchRetry.value }
        set { self._enableReceiptFetchRetry.set(newValue) }
    }

    var apiKey: String { return Constants.apiKey }
    var configuredAppUserID: String? { return nil }
    var customEntitlementComputation: Bool { return false }
    var proxyURL: String? { return Constants.proxyURL }

    func configurePurchases() {
        Purchases.proxyURL = self.proxyURL.flatMap(URL.init(string:))
        Purchases.logLevel = .verbose

        Purchases.configure(withAPIKey: self.apiKey,
                            appUserID: self.configuredAppUserID,
                            observerMode: Self.observerMode,
                            userDefaults: self.userDefaults,
                            applicationSupportDirectory: self.applicationSupportDirectory,
                            platformInfo: nil,
                            responseVerificationMode: Self.responseVerificationMode,
                            storeKitVersion: Self.storeKitVersion,
                            storeKitTimeout: Configuration.storeKitRequestTimeoutDefault,
                            networkTimeout: .default,
                            dangerousSettings: self.dangerousSettings,
                            showStoreMessagesAutomatically: true,
                            diagnosticsEnabled: false,
                            preferredLocale: nil,
                            deviceIdentifierCollectionMode: .automatic)
    }

    // MARK: -

    @MainActor
    override func setUp() async throws {
        try await super.setUp()

        // Avoid continuing with potentially bad data after a failed assertion
        self.continueAfterFailure = false

        guard self.apiKey != "REVENUECAT_API_KEY",
              self.apiKey != "REVENUECAT_LOAD_SHEDDER_API_KEY",
              self.proxyURL != "REVENUECAT_PROXY_URL" else {
            throw ErrorUtils.configurationError(message: "Must set configuration in `Constants.swift`")
        }

        Self.isSandbox = true

        self.mainThreadMonitor = .init()
        self.mainThreadMonitor.run()

        self.clearAppStorage()
        self.createUserDefaults()

        self.applicationSupportDirectory = URL
            .cachesDirectory
            .appendingPathComponent(UUID().uuidString, conformingTo: .directory)

        // We use a different identifier for each test to ensure the backend
        // doesn't produce conflicts when producing similar receipts across
        // separate test invocations.
        self.testUUID = UUID()

        self.clearReceiptIfExists()
        self.eligibilityWarmups.install()
        self.addTeardownBlock {
            self.eligibilityWarmups.uninstall()
        }
        await self.createPurchases()
        self.registerTeardownChecks()
    }

    override func tearDown() {
        self.clearAppStorage()

        super.tearDown()

        self.mainThreadMonitor = nil
    }

    /// Simulates closing the app and re-opening with a fresh instance of `Purchases`.
    final func resetSingleton() async {
        Logger.warn(TestMessage.resetting_purchases_singleton)

        Purchases.clearSingleton()
        await self.createPurchases()
    }

    /// Same as `resetSingleton`, but with empty `UserDefaults`, so the SDK starts with a new anonymous user.
    final func resetSingletonWithNewUser() async {
        Logger.warn(TestMessage.resetting_purchases_singleton)

        Purchases.clearSingleton()
        self.createUserDefaults()
        await self.createPurchases()
    }

    /// - Returns: `Purchases.shared` if it's currently configured
    /// - Throws: `ErrorCode` if it's not
    /// - Note: This is the recomended way of accessing `Purchases.shared`, as it won't make the test crash.
    /// If an expectation fails in an `async` fails, sometimes `XCTest` seems to continue execution of the test despite
    /// having started tearing down the test (and therefore clearing `Purchases.shared`, which will lead to a crash
    /// and will prevent the test from being retried.
    final var purchases: Purchases {
        get throws {
            if Purchases.isConfigured {
                return Purchases.shared
            } else {
                throw ErrorCode.configurationError
            }
        }
    }

}

private extension BaseBackendIntegrationTests {

    var fileManager: FileManager {
        .default
    }

    func clearReceiptIfExists() {
        guard let url = Bundle.main.appStoreReceiptURL, fileManager.fileExists(atPath: url.path) else { return }

        do {
            Logger.info(TestMessage.removing_receipt(url))
            try fileManager.removeItem(at: url)
        } catch {
            Logger.appleWarning(TestMessage.error_removing_url(url, error))
        }
    }

    func createUserDefaults() {
        self.userDefaults = UserDefaults(suiteName: Constants.userDefaultsSuiteName)
        self.userDefaults.removePersistentDomain(forName: Constants.userDefaultsSuiteName)
        // See also `SynchronizedUserDefaults`.
        // While Apple states `this method is unnecessary and shouldn't be used`, it's still
        // necessary to call `synchronize` in order for the `removePersistentDomain` changes to take effect.
        self.userDefaults.synchronize()

        // Verify that user defaults is indeed empty.
        // Reusing users across tests would lead to flaky failures.
        expect(self.userDefaults.value(forKey: DeviceCache.CacheKeys.appUserDefaults.rawValue))
            .to(
                beNil(),
                description: "Found existing user after clearing UserDefaults"
            )
    }

    func clearAppStorage() {
        let storageDirectoryURLs = [
            fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first,
            fileManager.urls(for: .documentDirectory, in: .userDomainMask).first,
            fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ].compactMap(\.self)

        for directoryURL in storageDirectoryURLs {
            guard fileManager.fileExists(atPath: directoryURL.path) else { continue }

            do {
                try fileManager.removeItem(at: directoryURL)
            } catch {
                Logger.appleWarning(TestMessage.error_removing_directory(directoryURL, error))
            }
        }
    }

    func createPurchases() async {
        self.purchasesDelegate = TestPurchaseDelegate()
        self.configurePurchases()
        let purchases = Purchases.shared
        self.trackedInstances.modify {
            $0.append([WeakBox<AnyObject>(purchases)] + purchases.trackedDependencies)
        }
        self.simulateForegroundingApp()

        purchases.delegate = self.purchasesDelegate

        await self.waitForAnonymousUser()
    }

    // XCTest may synchronously wait for teardown while the interrupted test holds the main actor.
    nonisolated func registerTeardownChecks() {
        // See `addTeardownBlock` docs:
        // - These run *before* `tearDown`.
        // - They run in LIFO order, so the leak check below runs first.
        //
        // That ordering is deliberate. The warmup tasks capture `PaywallCacheWarming`,
        // which `Purchases` owns, so they never retain `Purchases` itself and cannot
        // make the leak check fail. They do, however, only drain once the instance is
        // torn down, so waiting on them before `clearSingleton` hangs until the timeout.
        self.addTeardownBlock {
            // Intro eligibility is unreliable under StoreKitTest on OS 27 (see PR #7718): a warmup
            // can stay in flight past any timeout and, because the cache is an actor, block every
            // warmup queued behind it. This wait is isolation hygiene rather than a product
            // assertion, so there it only warns instead of failing an unrelated test.
            if #available(iOS 27.0, tvOS 27.0, watchOS 27.0, macOS 27.0, *) {
                let pending = try await self.eligibilityWarmups.waitForCompletion(timeout: .seconds(60),
                                                                                  failOnTimeout: false)
                if pending > 0 {
                    Logger.appleWarning(TestMessage.eligibility_warmup_did_not_finish(pending: pending))
                }
            } else {
                try await self.eligibilityWarmups.waitForCompletion(timeout: .seconds(60))
            }
        }
        self.addTeardownBlock {
            Purchases.clearSingleton()

            // Check every instance, including those replaced by resetSingleton() during the test.
            // If all four SK1 receipt fetch attempts miss the purchase, retry delays alone add 20 seconds.
            try await asyncWait(
                timeout: .seconds(60),
                description: { remaining in
                    "Still alive after clearing Purchases: \(remaining ?? [])"
                },
                until: {
                    self.trackedInstances.value.enumerated().flatMap { index, objects in
                        objects.compactMap { object in
                            object.value.map { "\(type(of: $0)) #\(index)" }
                        }
                    }
                },
                condition: { $0.isEmpty }
            )
        }
    }

    func waitForAnonymousUser() async {
        // SDK initialization begins with an initial request to offerings,
        // which results in a get-create of the initial anonymous user.
        // To avoid race conditions with when this request finishes and make all tests deterministic
        // this waits for that request to finish.
        //
        // This ignores errors because this class does not set up `SKTestSession`,
        // so subclasses would fail to load offerings if they don't set one up.
        // However, it still serves the purpose of waiting for the anonymous user.
        // If there is something broken when loading offerings, there is a dedicated test that would fail instead.
        _ = try? await Purchases.shared.offerings()
    }

    func simulateForegroundingApp() {
        // This notification is posted automatically on app launch
        NotificationCenter.default.post(name: SystemInfo.applicationWillEnterForegroundNotification, object: nil)
    }

    private var dangerousSettings: DangerousSettings {
        return .init(autoSyncPurchases: true,
                     customEntitlementComputation: self.customEntitlementComputation,
                     internalSettings: self)
    }

}

extension BaseBackendIntegrationTests: InternalDangerousSettingsType {

    var forceSignatureFailures: Bool { return false }
    var disableHeaderSignatureVerification: Bool { return false }
    var testReceiptIdentifier: String? { return self.testUUID.uuidString }

    final func serverDown() {
        self.forceServerErrorStrategy = .allServersDown
    }

    final func mainServerDown() {
        self.forceServerErrorStrategy = .failExceptFallbackUrls
    }

    final func allServersUp() {
        self.forceServerErrorStrategy = nil
    }

}
