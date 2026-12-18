//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  Attribution.swift
//
//  Created by Joshua Liebowitz on 6/8/22.

import Foundation

// swiftlint:disable file_length

/**
 * This class is responsible for all explicit attribution APIs as well as subscriber attributes that RevenueCat offers.
 * The attributes are additional structured information on a user. Since attributes are writable using a public key
 * they should not be used for managing secure or sensitive information such as subscription status, coins, etc.
 *
 * Key names starting with "$" are reserved names used by RevenueCat. For a full list of key restrictions refer
 * [to our guide](https://docs.revenuecat.com/docs/subscriber-attributes)
 */
@objc(RCAttribution) public final class Attribution: NSObject {

    // internal for testing purposes
    var automaticAdServicesAttributionTokenCollection: Bool = false

    private let subscriberAttributesManager: SubscriberAttributesManager
    private let currentUserProvider: CurrentUserProvider
    private let attributionPoster: AttributionPoster
    private let systemInfo: SystemInfo

    private var appUserID: String { self.currentUserProvider.currentAppUserID }

    weak var delegate: AttributionDelegate?

    var syncAttributesAndOfferingsIfNeededHandler: ((@escaping (Offerings?, PublicError?) -> Void) -> Void)?

    init(subscriberAttributesManager: SubscriberAttributesManager,
         currentUserProvider: CurrentUserProvider,
         attributionPoster: AttributionPoster,
         systemInfo: SystemInfo) {
        self.subscriberAttributesManager = subscriberAttributesManager
        self.currentUserProvider = currentUserProvider
        self.attributionPoster = attributionPoster
        self.systemInfo = systemInfo

        super.init()

        self.subscriberAttributesManager.delegate = self
    }

}

// should match OS availability in https://developer.apple.com/documentation/ad_services
@available(iOS 14.3, macOS 11.1, macCatalyst 14.3, *)
@available(tvOS, unavailable)
@available(watchOS, unavailable)
public extension Attribution {

    /**
     * Enable automatic collection of AdServices attribution token.
     */
    @objc func enableAdServicesAttributionTokenCollection() {
        self.enableAdServicesAttributionTokenCollection(completion: nil)
    }

    internal func enableAdServicesAttributionTokenCollection(completion: ((Error?) -> Void)?) {
        self.automaticAdServicesAttributionTokenCollection = true

        self.postAdServicesTokenOncePerInstallIfNeeded(completion: completion)
    }

    internal func postAdServicesTokenOncePerInstallIfNeeded(completion: ((Error?) -> Void)? = nil) {
        if self.automaticAdServicesAttributionTokenCollection,
           self.automaticAdServicesTokenPostingEnabled {
            self.attributionPoster.postAdServicesTokenOncePerInstallIfNeeded(completion: completion)
        } else {
            completion?(nil)
        }
    }

    private var automaticAdServicesTokenPostingEnabled: Bool {
        /// In custom entitlements computation mode, ad services token is sent only through `PostReceiptOperation`
        return !self.systemInfo.dangerousSettings.customEntitlementComputation
    }

}

#if !CUSTOM_ENTITLEMENTS_COMPUTATION

extension CustomerInfo {

    /// A subscriber attribute value
    ///
    /// For more information, refer [to our guide](https://docs.revenuecat.com/docs/subscriber-attributes).
    @_spi(Internal)
    @objc(RCCustomerAttribute) public final class Attribute: NSObject {

        private let attribute: SubscriberAttribute

        /// The key for this attribute.
        ///
        /// Attribute keys that begin with `$` indicate reserved names used by RevenueCat
        @objc public var key: String { attribute.key }

        /// The value for this attribute.
        @objc public var value: String { attribute.value }

        /// The last time this value was modified
        @objc public var lastUpdatedDate: Date { attribute.setTime }

        fileprivate init(attribute: SubscriberAttribute) {
            self.attribute = attribute
        }

    }
}

public extension Attribution {

    /// Retrieve all subscriber attributes for the current user.
    ///
    /// Typically, this only returns attributes that have been modified locally on the device.
    /// If the current has been authenticated using IAM, then this returns all readable attributes
    /// specified on the user's customer profile.
    @_spi(Internal)
    @objc var attributesForCurrentUser: [CustomerInfo.Attribute] {
        let attributes = self.subscriberAttributesManager.localStoredAttributes(for: appUserID)
        return attributes.values.compactMap { attr in
            if attr.value.isEmpty { return nil }
            return CustomerInfo.Attribute(attribute: attr)
        }
    }

    /**
     * Automatically collect subscriber attributes associated with the device identifiers
     * - `$idfa`
     * - `$idfv`
     * - `$ip`
     *
     * This collects them regardless of the configured ``DeviceIdentifierCollectionMode``.
     */
    @objc func collectDeviceIdentifiers() {
        self.subscriberAttributesManager.collectDeviceIdentifiers(forAppUserID: appUserID)
    }

    /**
     * Subscriber attributes are useful for storing additional, structured information on a user.
     * Since attributes are writable using a public key they should not be used for
     * managing secure or sensitive information such as subscription status, coins, etc.
     *
     * Key names starting with "$" are reserved names used by RevenueCat. For a full list of key
     * restrictions refer [to our guide](https://docs.revenuecat.com/docs/subscriber-attributes)
     *
     * - Parameter attributes: Map of attributes by key. Set the value as an empty string to delete an attribute.
     */
    @objc func setAttributes(_ attributes: [String: String]) {
        for key in attributes.keys where key.hasPrefix("$") {
            Logger.warn(Strings.attribution.reserved_attribute_in_set_attributes(key: key))
        }
        self.subscriberAttributesManager.setAttributes(attributes, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the email address for the user.
     *
     * #### Related Articles
     * -  [Subscriber attributes](https://docs.revenuecat.com/docs/subscriber-attributes)
     *
     * - Parameter email: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setEmail(_ email: String?) {
        self.subscriberAttributesManager.setEmail(email, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the phone number for the user.
     *
     * #### Related Articles
     * -  [Subscriber attributes](https://docs.revenuecat.com/docs/subscriber-attributes)
     *
     * - Parameter phoneNumber: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setPhoneNumber(_ phoneNumber: String?) {
        self.subscriberAttributesManager.setPhoneNumber(phoneNumber, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the display name for the user.
     *
     * #### Related Articles
     * -  [Subscriber attributes](https://docs.revenuecat.com/docs/subscriber-attributes)
     *
     * - Parameter displayName: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setDisplayName(_ displayName: String?) {
        self.subscriberAttributesManager.setDisplayName(displayName, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the push token for the user.
     *
     * #### Related Articles
     * -  [Subscriber attributes](https://docs.revenuecat.com/docs/subscriber-attributes)
     *
     * - Parameter pushToken: `nil` will delete the subscriber attribute.
     *
     * #### Related Symbols
     * - ``Attribution/setPushTokenString(_:)``
     */
    @objc func setPushToken(_ pushToken: Data?) {
        self.subscriberAttributesManager.setPushToken(pushToken, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the push token for the user.
     *
     * #### Related Articles
     * -  [Subscriber attributes](https://docs.revenuecat.com/docs/subscriber-attributes)
     *
     * - Parameter pushToken: `nil` will delete the subscriber attribute.
     *
     * #### Related Symbols
     * - ``Attribution/setPushToken(_:)``
     */
    @objc func setPushTokenString(_ pushToken: String?) {
        self.subscriberAttributesManager.setPushTokenString(pushToken, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the Adjust Id for the user.
     * Required for the RevenueCat Adjust integration.
     *
     * #### Related Articles
     * - [Adjust RevenueCat Integration](https://docs.revenuecat.com/docs/adjust)
     *
     *- Parameter adjustID: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setAdjustID(_ adjustID: String?) {
        self.subscriberAttributesManager.setAdjustID(adjustID, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the Appsflyer Id for the user.
     * Required for the RevenueCat Appsflyer integration.
     *
     * #### Related Articles
     * - [AppsFlyer RevenueCat Integration](https://docs.revenuecat.com/docs/appsflyer)
     *
     *- Parameter appsflyerID: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setAppsflyerID(_ appsflyerID: String?) {
        self.subscriberAttributesManager.setAppsflyerID(appsflyerID, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the Facebook SDK Anonymous Id for the user.
     * Recommended for the RevenueCat Facebook integration.
     *
     * #### Related Articles
     * - [Facebook Ads RevenueCat Integration](https://docs.revenuecat.com/docs/facebook-ads)
     *
     *- Parameter fbAnonymousID: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setFBAnonymousID(_ fbAnonymousID: String?) {
        self.subscriberAttributesManager.setFBAnonymousID(fbAnonymousID, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the mParticle Id for the user.
     * Recommended for the RevenueCat mParticle integration.
     *
     * #### Related Articles
     * - [mParticle RevenueCat Integration](https://docs.revenuecat.com/docs/mparticle)
     *
     *- Parameter mparticleID: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setMparticleID(_ mparticleID: String?) {
        self.subscriberAttributesManager.setMparticleID(mparticleID, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the OneSignal Player ID for the user.
     * Required for the RevenueCat OneSignal integration. Deprecated for OneSignal versions above v9.0.
     *
     * #### Related Articles
     * - [OneSignal RevenueCat Integration](https://docs.revenuecat.com/docs/onesignal)
     *
     *- Parameter onesignalID: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setOnesignalID(_ onesignalID: String?) {
        self.subscriberAttributesManager.setOnesignalID(onesignalID, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the OneSignal User ID for the user.
     * Required for the RevenueCat OneSignal integration with versions v11.0 and above.
     *
     * #### Related Articles
     * - [OneSignal RevenueCat Integration](https://docs.revenuecat.com/docs/onesignal)
     *
     *- Parameter onesignalUserID: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setOnesignalUserID(_ onesignalUserID: String?) {
        self.subscriberAttributesManager.setOnesignalUserID(onesignalUserID, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the Airship Channel ID for the user.
     * Required for the RevenueCat Airship integration.
     *
     * #### Related Articles
     * - [AirShip RevenueCat Integration](https://docs.revenuecat.com/docs/airship)
     *
     *- Parameter airshipChannelID: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setAirshipChannelID(_ airshipChannelID: String?) {
        self.subscriberAttributesManager.setAirshipChannelID(airshipChannelID, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the CleverTap ID for the user.
     * Required for the RevenueCat CleverTap integration.
     *
     * #### Related Articles
     * - [CleverTap RevenueCat Integration](https://docs.revenuecat.com/docs/clevertap)
     *
     *- Parameter cleverTapID: Empty String or `nil` will delete the subscriber attribute.
    */
    @objc func setCleverTapID(_ cleverTapID: String?) {
        self.subscriberAttributesManager.setCleverTapID(cleverTapID, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the Airbridge Device ID for the user.
     * Recommended for the RevenueCat Airbridge integration.
     *
     * #### Related Articles
     * - [Airbridge RevenueCat Integration](https://docs.revenuecat.com/docs/airbridge)
     *
     * - Parameter airbridgeDeviceID: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setAirbridgeDeviceID(_ airbridgeDeviceID: String?) {
        self.subscriberAttributesManager.setAirbridgeDeviceID(airbridgeDeviceID, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the Kochava Device ID for the user.
     * Recommended for the RevenueCat Kochava integration.
     *
     * #### Related Articles
     * - [Kochava RevenueCat Integration](https://docs.revenuecat.com/docs/kochava)
     *
     * - Parameter kochavaDeviceID: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setKochavaDeviceID(_ kochavaDeviceID: String?) {
        self.subscriberAttributesManager.setKochavaDeviceID(kochavaDeviceID, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the Solar Engine Distinct ID for the user.
     * Recommended for the RevenueCat Solar Engine integration.
     *
     * - Parameter solarEngineDistinctId: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setSolarEngineDistinctId(_ solarEngineDistinctId: String?) {
        self.subscriberAttributesManager.setSolarEngineDistinctId(solarEngineDistinctId, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the Solar Engine Account ID for the user.
     * Recommended for the RevenueCat Solar Engine integration.
     *
     * - Parameter solarEngineAccountId: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setSolarEngineAccountId(_ solarEngineAccountId: String?) {
        self.subscriberAttributesManager.setSolarEngineAccountId(solarEngineAccountId, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the Solar Engine Visitor ID for the user.
     * Recommended for the RevenueCat Solar Engine integration.
     *
     * - Parameter solarEngineVisitorId: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setSolarEngineVisitorId(_ solarEngineVisitorId: String?) {
        self.subscriberAttributesManager.setSolarEngineVisitorId(solarEngineVisitorId, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the Singular Device ID (SDID) for the user.
     * Required for the RevenueCat Singular integration when using Singular's Event Endpoint V2.
     *
     *
     * #### Related Articles
     * - [Singular RevenueCat Integration](https://docs.revenuecat.com/docs/singular)
     *
     * - Parameter singularDeviceID: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setSingularDeviceID(_ singularDeviceID: String?) {
        self.subscriberAttributesManager.setSingularDeviceID(singularDeviceID, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the Mixpanel Distinct ID for the user.
     * Optional for the RevenueCat Mixpanel integration.
     *
     * #### Related Articles
     * - [Mixpanel RevenueCat Integration](https://docs.revenuecat.com/docs/mixpanel)
     *
     *- Parameter mixpanelDistinctID: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setMixpanelDistinctID(_ mixpanelDistinctID: String?) {
        self.subscriberAttributesManager.setMixpanelDistinctID(mixpanelDistinctID, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the Firebase App Instance ID for the user.
     * Required for the RevenueCat Firebase integration.
     *
     * #### Related Articles
     * - [Firebase RevenueCat Integration](https://docs.revenuecat.com/docs/firebase-integration)
     *
     *- Parameter firebaseAppInstanceID: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setFirebaseAppInstanceID(_ firebaseAppInstanceID: String?) {
        self.subscriberAttributesManager.setFirebaseAppInstanceID(firebaseAppInstanceID, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the Tenjin analytics installation ID for the user.
     * Required for the RevenueCat Tenjin integration.
     *
     *- Parameter firebaseAppInstanceID: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setTenjinAnalyticsInstallationID(_ tenjinAnalyticsInstallationID: String?) {
        self.subscriberAttributesManager.setTenjinAnalyticsInstallationID(tenjinAnalyticsInstallationID,
                                                                          appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the PostHog User ID for the user.
     * Optional for the RevenueCat PostHog integration.
     *
     *- Parameter postHogUserID: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setPostHogUserID(_ postHogUserID: String?) {
        self.subscriberAttributesManager.setPostHogUserID(postHogUserID, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the Amplitude User ID for the user.
     * Optional for the RevenueCat Amplitude integration.
     *
     * #### Related Articles
     * - [Amplitude RevenueCat Integration](https://www.revenuecat.com/docs/amplitude)
     *
     *- Parameter amplitudeUserID: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setAmplitudeUserID(_ amplitudeUserID: String?) {
        self.subscriberAttributesManager.setAmplitudeUserID(amplitudeUserID, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the Amplitude Device ID for the user.
     * Optional for the RevenueCat Amplitude integration.
     *
     * #### Related Articles
     * - [Amplitude RevenueCat Integration](https://www.revenuecat.com/docs/amplitude)
     *
     *- Parameter amplitudeDeviceID: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setAmplitudeDeviceID(_ amplitudeDeviceID: String?) {
        self.subscriberAttributesManager.setAmplitudeDeviceID(amplitudeDeviceID, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the install media source for the user.
     *
     * #### Related Articles
     * -  [Subscriber attributes](https://docs.revenuecat.com/docs/subscriber-attributes)
     *
     * - Parameter mediaSource: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setMediaSource(_ mediaSource: String?) {
        self.subscriberAttributesManager.setMediaSource(mediaSource, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the install campaign for the user.
     *
     * #### Related Articles
     * -  [Subscriber attributes](https://docs.revenuecat.com/docs/subscriber-attributes)
     *
     * - Parameter campaign: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setCampaign(_ campaign: String?) {
        self.subscriberAttributesManager.setCampaign(campaign, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the install ad group for the user
     *
     * #### Related Articles
     * -  [Subscriber attributes](https://docs.revenuecat.com/docs/subscriber-attributes)
     *
     * - Parameter adGroup: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setAdGroup(_ adGroup: String?) {
        self.subscriberAttributesManager.setAdGroup(adGroup, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the install ad for the user
     *
     * #### Related Articles
     * -  [Subscriber attributes](https://docs.revenuecat.com/docs/subscriber-attributes)
     *
     * - Parameter installAd: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setAd(_ installAd: String?) {
        self.subscriberAttributesManager.setAd(installAd, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the install keyword for the user
     *
     * #### Related Articles
     * -  [Subscriber attributes](https://docs.revenuecat.com/docs/subscriber-attributes)
     *
     * - Parameter keyword: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setKeyword(_ keyword: String?) {
        self.subscriberAttributesManager.setKeyword(keyword, appUserID: appUserID)
    }

    /**
     * Subscriber attribute associated with the install ad creative for the user.
     *
     * #### Related Articles
     * -  [Subscriber attributes](https://docs.revenuecat.com/docs/subscriber-attributes)
     *
     * - Parameter creative: Empty String or `nil` will delete the subscriber attribute.
     */
    @objc func setCreative(_ creative: String?) {
        self.subscriberAttributesManager.setCreative(creative, appUserID: appUserID)
    }

    /**
     * Sets conversion data from AppsFlyer's `onConversionDataSuccess` callback.
     *
     * This method extracts relevant attribution fields from the AppsFlyer conversion data
     * and sets the corresponding RevenueCat subscriber attributes. Note that this method will
     * never unset any attributes, even when passed `nil`. To unset attributes, call the setter
     * method for the individual attribute that should be unset with a `nil` value.
     *
     * The following attributes are set based on the conversion data:
     * - `$mediaSource`: From `media_source`, or "Organic" if `af_status` is "Organic"
     * - `$campaign`: From `campaign`
     * - `$adGroup`: From `adgroup`, with fallback to `adset`
     * - `$ad`: From `af_ad`, with fallback to `ad_id`
     * - `$keyword`: From `af_keywords`, with fallback to `keyword`
     * - `$creative`: From `creative`, with fallback to `af_creative`
     *
     * #### Related Articles
     * - [AppsFlyer RevenueCat Integration](https://docs.revenuecat.com/docs/appsflyer)
     * - [AppsFlyer Conversion Data](https://dev.appsflyer.com/hc/docs/conversion-data-ios)
     *
     * - Parameter data: The conversion data dictionary from AppsFlyer's `onConversionDataSuccess`.
     */
    @objc func setAppsFlyerConversionData(_ data: [AnyHashable: Any]?) {
        self.subscriberAttributesManager.setAppsFlyerConversionData(data, appUserID: appUserID)
    }

    /**
     * Sets attribution data from Appstack's attribution params, then syncs attributes and fetches
     * offerings so that Appstack-based targeting is applied before the callback returns.
     *
     * Note: Offering fetching is rate limited, so the offerings being returned might be cached if the 
     * limit is hit.
     *
     * Pass the dictionary received from `AppstackAttributionSdk.shared.getAttributionParams()` directly.
     * The SDK extracts relevant attribution info and sets the appropriate subscriber attributes. Note
     * that this method will never unset any attributes, even if passed `nil`. To unset an attribute,
     * call the individual setter with a `nil` value.
     *
     * - Parameter data: The attribution params from `AppstackAttributionSdk.shared.getAttributionParams()`.
     * - Parameter completion: Called with the ``Offerings`` (targeted with Appstack data, or the cached 
     * ones if rate limited) or an error.
     */
    @objc func setAppstackAttributionParams(
        _ data: [String: Any]?,
        completion: @escaping (Offerings?, PublicError?) -> Void
    ) {
        self.subscriberAttributesManager.setAppstackAttributionParams(data, appUserID: appUserID)
        guard let handler = self.syncAttributesAndOfferingsIfNeededHandler else {
            completion(nil, nil)
            return
        }
        handler(completion)
    }

    /**
     * Sets attribution data from Appstack's attribution params, then syncs attributes and fetches
     * offerings so that Appstack-based targeting is applied before this method returns.
     * 
     * Note: Offering fetching is rate limited, so the offerings being returned might be cached if the 
     * limit is hit.
     *
     * - Parameter data: The attribution params from `AppstackAttributionSdk.shared.getAttributionParams()`.
     * - Returns: ``Offerings`` targeted with the Appstack attribution data (or the cached ones), or `nil` 
     * if none are configured.
     * - Throws: A ``PublicError`` if the sync or offerings fetch fails.
     */
    @available(iOS 13.0, macOS 10.15, tvOS 13.0, watchOS 6.2, *)
    func setAppstackAttributionParams(_ data: [String: Any]?) async throws -> Offerings? {
        return try await withCheckedThrowingContinuation { continuation in
            self.setAppstackAttributionParams(data) { offerings, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: offerings)
                }
            }
        }
    }

}

#endif

// @unchecked because:
// - It contains mutable state (`weak var delegate`).
extension Attribution: @unchecked Sendable {}

extension Attribution: SubscriberAttributesManagerDelegate {

    func subscriberAttributesManager(
        _ manager: SubscriberAttributesManager,
        didFinishSyncingAttributes attributes: SubscriberAttribute.Dictionary,
        forUserID userID: String
    ) {
        self.delegate?.attribution(didFinishSyncingAttributes: attributes, forUserID: userID)
    }

}

extension Attribution {

    /// - Parameter syncedAttribute: will be called for every attribute that is updated
    /// - Parameter completion: will be called once all attributes have completed syncing
    func syncSubscriberAttributes(
        syncedAttribute: (@Sendable (PurchasesError?) -> Void)? = nil,
        completion: (@Sendable () -> Void)? = nil
    ) {
        self.subscriberAttributesManager.syncAttributesForAllUsers(currentAppUserID: self.appUserID,
                                                                   syncedAttribute: syncedAttribute,
                                                                   completion: completion)
    }

    /// Caches the current ATT consent status as a subscriber attribute.
    /// Called from `PurchasesOrchestrator.refreshATTStatusAndGetUnsyncedAttributes` (receipt posts)
    /// and from `SubscriberAttributesManager.syncAttributesForAllUsers` (foreground/background/login/logout).
    func setATTConsentStatus(forAppUserID appUserID: String) {
        self.subscriberAttributesManager.setATTConsentStatus(forAppUserID: appUserID)
    }

    func unsyncedAttributesByKey(appUserID: String) -> SubscriberAttribute.Dictionary {
        self.subscriberAttributesManager.unsyncedAttributesByKey(appUserID: appUserID)
    }

    var unsyncedAdServicesToken: String? {
        get async {
            return self.automaticAdServicesAttributionTokenCollection
            ? await self.attributionPoster.adServicesTokenToPostIfNeeded
            : nil
        }
    }

    func unsyncedAdServicesToken(_ completion: @escaping (String?) -> Void) {
        guard self.automaticAdServicesAttributionTokenCollection else {
            completion(nil)
            return
        }

        Async.call(with: completion) {
            await self.attributionPoster.adServicesTokenToPostIfNeeded
        }
    }

    func syncAttributesForAllUsers(currentAppUserID: String,
                                   syncedAttribute: (@Sendable (PurchasesError?) -> Void)? = nil,
                                   completion: (@Sendable () -> Void)? = nil) {
        self.subscriberAttributesManager.syncAttributesForAllUsers(currentAppUserID: currentAppUserID,
                                                                   syncedAttribute: syncedAttribute,
                                                                   completion: completion)
    }

    func markAttributesAsSynced(_ attributesToSync: SubscriberAttribute.Dictionary?, appUserID: String) {
        self.subscriberAttributesManager.markAttributesAsSynced(attributesToSync, appUserID: appUserID)
    }

    func markAdServicesTokenAsSynced(_ token: String, appUserID: String) {
        self.attributionPoster.markAdServicesToken(token, asSyncedFor: appUserID)
    }

    func markSyncedIfNeeded(
        subscriberAttributes: SubscriberAttribute.Dictionary?,
        adServicesToken: String?,
        appUserID: String,
        error: BackendError?
    ) {
        if let error = error {
            guard error.successfullySynced else { return }

            if let attributeErrors = (error as NSError).subscriberAttributesErrors, !attributeErrors.isEmpty {
                Logger.error(Strings.attribution.subscriber_attributes_error(
                    errors: attributeErrors
                ))
            }
        }

        self.markAttributesAsSynced(subscriberAttributes, appUserID: appUserID)
        if let adServicesToken = adServicesToken {
            self.markAdServicesTokenAsSynced(adServicesToken, appUserID: appUserID)
        }
    }

}

protocol AttributionDelegate: AnyObject, Sendable {

    func attribution(didFinishSyncingAttributes attributes: SubscriberAttribute.Dictionary,
                     forUserID userID: String)

}
