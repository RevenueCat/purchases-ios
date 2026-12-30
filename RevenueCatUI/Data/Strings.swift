//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  Strings.swift
//
//  Created by Nacho Soto on 7/31/23.

import Foundation
import RevenueCat

// swiftlint:disable identifier_name file_length

enum Strings {

    case customer_center_preview_action_failed(Error)
    case package_not_subscription(Package)
    case found_multiple_packages_of_same_identifier(String)
    case unrecognized_variable_name(variableName: String)

    case purchase_failed(Error)

    case determining_whether_to_display_paywall
    case displaying_paywall
    case not_displaying_paywall
    case dismissing_paywall
    case tier_has_no_available_products_for_paywall(String)

    case attempted_to_track_event_with_missing_data
    case paywall_unknown_button_action_tracked_for_diagnostics(componentName: String?, actionValue: String?)
    case paywall_native_navigation_action_failed(Error)

    case image_starting_request(URL)
    case image_result(Result<(), ImageLoader.Error>)
    case image_failed_to_load(URL, Error)

    case restore_purchases_gate_start
    case restore_purchases_gate_finish(with: Bool)
    case restoring_purchases
    case restored_purchases
    case restore_purchases_with_empty_result
    case restore_purchases_failed(Error)
    case setting_restored_customer_info

    case executing_purchase_logic
    case executing_external_purchase_logic
    case executing_restore_logic
    case executing_external_restore_logic

    case no_price_format_price_formatter_unavailable
    case no_price_format_price_string_incompatible
    case no_price_round_price_formatter_nil
    case no_price_round_price_string_incompatible
    case no_price_round_formatter_failed

    case invalid_color_string(String)
    case paywall_view_model_construction_failed(Error)
    case paywall_contains_no_localization_data
    case paywall_could_not_find_localization(String)
    case paywall_could_not_find_package(String)
    case paywall_could_not_find_default_package
    case paywall_default_package_not_visible(defaultPackage: String, selectedPackage: String)
    case paywall_could_not_find_any_packages
    case paywall_invalid_url(String)
    case no_in_app_browser_tvos
    case failed_to_open_url_external_browser(String)
    case successfully_opened_url_external_browser(String)
    case failed_to_open_url_deep_link(String)
    case successfully_opened_url_deep_link(String)
    case no_selected_package_found
    case no_web_checkout_url_found
    case variable_requires_package(variableName: String)

    // Customer Center
    case could_not_find_subscription_information
    case could_not_offer_for_any_active_subscriptions
    case could_not_offer_for_active_subscriptions(String, String)
    case error_fetching_promotional_offer(Error)
    case promo_offer_not_loaded
    case purchasing_promotional_offer(String, String)
    case promo_offer_purchase_cancelled(String, String)
    case promo_offer_purchase_succeeded(String, String, String)
    case promo_offer_purchase_failed(String, String, Error)
    case promo_offer_nil_transaction(String, String)
    case could_not_determine_type_of_custom_url
    case active_product_is_not_apple_loading_without_product_information(Store)
    case could_not_find_product_loading_without_product_information(String)
    case promo_offer_not_eligible_for_product(String, String)
    case could_not_find_target_product(String, String)
    case could_not_find_discount_for_target_product(String, String)

    // UIConfigProvider
    case localizationNotFound(identifier: String)
    case fontMappingNotFound(name: String)
    case customFontFailedToLoad(fontName: String)
    case googleFontsNotSupported

    // Custom Variables
    case paywall_custom_variable_not_found(variableName: String)
    case paywall_custom_variable_invalid_number(value: String)
    case paywall_custom_variable_unknown_type(type: String)
    case paywall_variable_looks_like_custom(variableName: String)

    // Video
    case video_failed_to_set_audio_session_category(Error)
    case video_failed_to_cache(URL, Error)

    // WebView
    case paywall_web_view_message_rejected(reason: String)
    case paywall_web_view_post_message_failed(String)
    case paywall_web_view_post_message_skipped(reason: String)
    case paywall_web_view_invalid_expected_origin(String)
    case paywall_web_view_content_process_terminated
    case paywall_web_view_not_rendered(reason: String)
    case paywall_web_view_loaded(URL?)
    case paywall_web_view_load_failed(String)
    case paywall_web_view_http_error(statusCode: Int)
    case web_view_data_store_removal_failed(UUID, Error)
    case web_view_context_encoding_failed(Error)

    // Web checkout
    case web_checkout_unusable_return_url(URL)
    case web_checkout_return_status_missing
    case web_checkout_load_failed(String)
    case web_checkout_http_error(statusCode: Int)
    case web_checkout_content_process_terminated
    case web_checkout_external_url_not_opened(scheme: String)
    case hosted_checkout_dismissed_without_returning

    // Exit Offers
    case errorFetchingOfferings(Error)
    case exitOfferNotFound(String)
    case exitOfferSameAsCurrent
    case prefetchedExitOffer(String)
    case presentingExitOffer(String)
    case errorLoadingExitOffer(Error)

    // Conditional Configurability
    case paywall_contains_unsupported_condition
    case workflow_gate_customer_read_failed(stepId: String, error: Error)
    case workflow_paywall_invalid_state(currentStepId: String, screenId: String?)
    case paywall_close_workflow_action_not_handled(componentName: String?)
    case paywall_workflow_trigger_not_handled(componentName: String?)
    case workflow_package_context_unresolvable(stepId: String)
    case offering_has_no_workflow_falling_back_to_default_paywall(offeringIdentifier: String)
    case workflow_failed_to_load_falling_back_to_default_paywall(offeringIdentifier: String, error: Error)
    case checkpoint_ad_step_without_ad_presenter(checkpointIdentifier: String)
    case checkpoint_suppressed_after_user_change(checkpointIdentifier: String)
    case checkpoint_suppressed_after_other_presentation(checkpointIdentifier: String)
    case purchases_did_configure

}

extension Strings: CustomStringConvertible {

    var description: String {
        switch self {
        case .customer_center_preview_action_failed(let error):
            return "Customer Center preview action failed: \(error)"
        case let .package_not_subscription(package):
            return "Expected package '\(package.identifier)' to be a subscription. " +
            "Type: \(package.packageType.debugDescription)"

        case let .found_multiple_packages_of_same_identifier(identifier):
            return "Found multiple packages with same identifier '\(identifier)'. Will use the first one."

        case let .unrecognized_variable_name(variableName):
            return "Found an unrecognized variable '\(variableName)'. It will be replaced with an empty string.\n" +
            "See the docs for more information: https://www.revenuecat.com/docs/paywalls#variables"

        case .determining_whether_to_display_paywall:
            return "Determining whether to display paywall"

        case .displaying_paywall:
            return "Condition met: will display paywall"

        case .not_displaying_paywall:
            return "Condition not met: will not display paywall"

        case .dismissing_paywall:
            return "Dismissing PaywallView"

        case let .tier_has_no_available_products_for_paywall(tierName):
            return "Tier '\(tierName)' has no available products and will be removed from the paywall."

        case .attempted_to_track_event_with_missing_data:
            return "Attempted to track event with missing data"

        case let .paywall_unknown_button_action_tracked_for_diagnostics(componentName, actionValue):
            return "Tracked unknown paywall button action for diagnostics. " +
            "componentName=\(componentName ?? "nil"), actionValue=\(actionValue ?? "nil")"

        case let .image_starting_request(url):
            return "Starting request for image: '\(url)'"

        case let .image_result(result):
            switch result {
            case .success:
                return "Successfully loaded image"
            case let .failure(error):
                return "Failed loading image: \(error)"
            }

        case let .image_failed_to_load(url, error):
            return "Failed to load image from '\(url)': \(error)"

        case .restoring_purchases:
            return "Restoring purchases"

        case .restored_purchases:
            return "Restored purchases successfully with unlocked subscriptions"

        case .restore_purchases_with_empty_result:
            return "Restored purchases successfully with no subscriptions"

        case .setting_restored_customer_info:
            return "Setting restored customer info"

        case .executing_external_purchase_logic:
            return "Will execute custom StoreKit purchase logic provided by your app. " +
            "No StoreKit purchasing logic will be performed by RevenueCat. " +
            "You must have initialized your `PaywallView` appropriately."

        case .executing_purchase_logic:
            return "Will execute purchase logic provided by RevenueCat."

        case .executing_restore_logic:
            return "Will execute restore purchases logic provided by RevenueCat."

        case .executing_external_restore_logic:
            return "Will execute custom StoreKit restore purchases logic provided by your app. " +
            "No StoreKit restore purchases logic will be performed by RevenueCat. " +
            "You must have initialized your `PaywallView` appropriately."

        case .no_price_format_price_formatter_unavailable:
            return "Could not determine price format because price formatter is unavailable."

        case .no_price_format_price_string_incompatible:
            return "Could not determine price format because price string is incompatible."

        case .no_price_round_price_formatter_nil:
            return "Could not round price because price formatter is nil."

        case .no_price_round_price_string_incompatible:
            return "Could not round price because price string is incompatible."

        case .no_price_round_formatter_failed:
            return "Could not round price because formatter failed to round price."

        case .paywall_view_model_construction_failed(let error):
            return "Paywall view model construction failed: \(error)\n" +
            "Will use fallback paywall."

        case .paywall_native_navigation_action_failed(let error):
            return "Native paywall navigation action failed: \(error.localizedDescription)"

        case .paywall_could_not_find_localization(let string):
            return "Could not find paywall localization data for \(string)"

        case .paywall_contains_no_localization_data:
            return "Paywall contains no localization data."

        case .paywall_could_not_find_package(let identifier):
            return "Could not find package \(identifier) for paywall. This package will not show in the paywall. " +
            "This could be caused by a package that doesn't have a product on this platform or the product might not " +
            " be available for this region."

        case .paywall_could_not_find_default_package:
            return "Could not find default package for paywall. Using first package instead. " +
            "This package will not show in the paywall. This could be caused by a package that doesn't have a " +
            "product on this platform or the product might not be available for this region."

        case let .paywall_default_package_not_visible(defaultPackage, selectedPackage):
            return "Package '\(defaultPackage)' is selected by default but is hidden by a visibility " +
            "rule, so '\(selectedPackage)' was selected instead. Check the visibility rules on the " +
            "default package if this isn't what you expected."

        case .paywall_could_not_find_any_packages:
            return "Could not find any packages for the paywall"

        case .paywall_invalid_url(let urlLid):
            return "No valid URL is configured for \(urlLid)"

        case .no_in_app_browser_tvos:
            return "Opening URL in external browser, as tvOS does not support in-app browsers."

        case .invalid_color_string(let colorString):
            return "Invalid hex color string: \(colorString)"

        case .could_not_find_subscription_information:
            return "Could not find information for an active subscription"

        case let .error_fetching_promotional_offer(error):
            return "Error fetching promotional offer for active product: \(error)"

        case .promo_offer_not_loaded:
            return "Promotional offer details not loaded"

        case let .purchasing_promotional_offer(productId, offerId):
            return "Attempting promotional offer purchase for product '\(productId)' with offer '\(offerId)'."

        case let .promo_offer_purchase_cancelled(productId, offerId):
            return "Promotional offer purchase cancelled for product '\(productId)' with offer '\(offerId)'."

        case let .promo_offer_purchase_succeeded(productId, offerId, transactionId):
            return "Promotional offer purchase succeeded for product '\(productId)' with offer '\(offerId)'. " +
            "Transaction: \(transactionId)"

        case let .promo_offer_purchase_failed(productId, offerId, error):
            return "Promotional offer purchase failed for product '\(productId)' with offer '\(offerId)': \(error)"

        case let .promo_offer_nil_transaction(productId, offerId):
            return "Promotional offer purchase for product '\(productId)' with offer '\(offerId)' succeeded " +
            "but no transaction was returned by StoreKit."

        case .could_not_offer_for_any_active_subscriptions:
            return "Could not find offer with id for any active subscription"

        case .could_not_offer_for_active_subscriptions(let discount, let subscription):
            return "Could not find offer with id \(discount) for active subscription \(subscription)"

        case .could_not_determine_type_of_custom_url:
            return "Could not determine the type of custom URL, the URL will be opened externally."

        case .active_product_is_not_apple_loading_without_product_information(let store):
            return "Active product for user is not an Apple subscription (\(store))." +
            " Loading without product information."

        case .could_not_find_product_loading_without_product_information(let product):
            return "Could not find product with id \(product). Loading without product information."

        case let .promo_offer_not_eligible_for_product(promoOfferId, productId):
            return """
                User not eligible for promo with id '\(promoOfferId)'. Check eligibility configuration in the dashboard,
                and make sure the user has an active/expired subscription for the product with id '\(productId)'."
            """

        case let .could_not_find_target_product(targetProductId, productIdentifier):
            return "Could not find target product with id \(targetProductId) " +
            "for active subscription \(productIdentifier)"

        case let .could_not_find_discount_for_target_product(offerIdentifier, productIdentifier):
            return "Could not find offer with id \(offerIdentifier) for target product \(productIdentifier)"

        case .failed_to_open_url_external_browser(let url):
            return "Failed to open URL in external browser: \(url)"

        case .successfully_opened_url_external_browser(let url):
            return "Successfully opened URL in external browser: \(url)"

        case .failed_to_open_url_deep_link(let url):
            return "Failed to open URL as deep link: \(url)"

        case .successfully_opened_url_deep_link(let url):
            return "Successfully opened URL as deep link: \(url)"

        case .no_selected_package_found:
            return "No selected package found."

        case .no_web_checkout_url_found:
            return "No web checkout url found."

        case let .variable_requires_package(variableName):
            return "Paywall variable '\(variableName)' requires a package but none was provided."

        case .localizationNotFound(let identifier):
            return "Could not find localizations for '\(identifier)'"
        case .fontMappingNotFound(let name):
            return "Mapping for '\(name)' could not be found. Falling back to system font."
        case .customFontFailedToLoad(let fontName):
            return "Custom font '\(fontName)' could not be loaded. Falling back to system font."
        case .googleFontsNotSupported:
            return "Google Fonts are not supported on this platform"

        case .paywall_custom_variable_not_found(let variableName):
            return "Custom variable '\(variableName)' was not found. " +
            "Make sure to provide a value using .customPaywallVariables() or set a default in the dashboard."

        case .paywall_custom_variable_invalid_number(let value):
            return "Custom variable default value '\(value)' could not be parsed as a number. Using as string."

        case .paywall_custom_variable_unknown_type(let type):
            return "Unknown custom variable type '\(type)'. Using as string."

        case .paywall_variable_looks_like_custom(let variableName):
            return "Variable '\(variableName)' looks like a custom variable but uses incorrect syntax. " +
            "Custom variables must use the 'custom.' prefix with a dot, e.g., '{{ custom.variable_name }}'."

        case .video_failed_to_set_audio_session_category(let error):
            return "Failed to set audio session category: \(error)"
        case .video_failed_to_cache(let url, let error):
            return "Failed to cache video at \(url): \(error)"

        case .paywall_web_view_message_rejected(let reason):
            return "Paywalls V2 web_view message rejected: \(reason)"
        case .paywall_web_view_post_message_failed(let error):
            return "Paywalls V2 web_view postMessage failed: \(error)"
        case .paywall_web_view_post_message_skipped(let reason):
            return "Paywalls V2 web_view postMessage skipped: \(reason)"
        case .paywall_web_view_invalid_expected_origin(let url):
            return "Paywalls V2 web_view URL '\(url)' has no resolvable origin; " +
                "the web view cannot verify message provenance and will not be shown."
        case .paywall_web_view_content_process_terminated:
            return "Paywalls V2 web_view content process terminated. Removing the web view."
        case .paywall_web_view_not_rendered(let reason):
            return "Paywalls V2 web_view will not render: \(reason)"
        case .paywall_web_view_load_failed(let error):
            return "Paywalls V2 web_view failed to load and will be removed. Error: \(error)"
        case .paywall_web_view_loaded(let url):
            return "Paywalls V2 web_view successfully loaded: \(url?.absoluteString ?? "no_url")"
        case .paywall_web_view_http_error(let statusCode):
            return "Paywalls V2 web_view failed to load and will be removed. " +
                "The server responded with HTTP status code \(statusCode)."
        case let .web_view_data_store_removal_failed(identifier, error):
            return "Failed to remove web view website data store '\(identifier)': \(error)"

        case .web_checkout_unusable_return_url(let url):
            return "Web checkout return URL '\(url.absoluteString)' must have a resolvable origin. " +
                "The end of the checkout will not be detected."
        case .web_checkout_return_status_missing:
            return "Web checkout returned without a recognizable status. Treating it as if the customer closed it."
        case .web_checkout_load_failed(let error):
            return "Web checkout failed to load. Error: \(error)"
        case .web_checkout_http_error(let statusCode):
            return "Web checkout failed to load. The server responded with HTTP status code \(statusCode)."
        case .web_checkout_content_process_terminated:
            return "Web checkout content process terminated."
        case .web_checkout_external_url_not_opened(let scheme):
            return "Web checkout could not open a '\(scheme)' link. The checkout page stays as it was."
        case .hosted_checkout_dismissed_without_returning:
            return "The checkout was closed before the page reported an outcome. " +
            "It is kept, so that buying again carries on with it."

        case .errorFetchingOfferings(let error):
            return "Error fetching offerings: \(error)"
        case .exitOfferNotFound(let offeringId):
            return "Exit offer offering '\(offeringId)' not found"
        case .exitOfferSameAsCurrent:
            return "Exit offer is the same as the current offering, skipping"
        case .prefetchedExitOffer(let offeringId):
            return "Prefetched exit offer offering '\(offeringId)'"
        case .presentingExitOffer(let offeringId):
            return "Presenting exit offer paywall for offering '\(offeringId)'"
        case .errorLoadingExitOffer(let error):
            return "Error loading exit offer: \(error)"
        case .restore_purchases_gate_start:
            return "Restore Purchases Initiated… waiting for resumable callback to proceed."
        case .restore_purchases_gate_finish(with: let proceed):
            // swiftlint:disable:next line_length
            return "Restore Purchases gate complete. The SDK **\(proceed ? "will" : "will not")** attempt to restore purchases."
        case .restore_purchases_failed(let error):
            return "Restore failed with error: \(error)"
        case .purchase_failed(let error):
            return "Purchase failed with error: \(error)"
        case .paywall_contains_unsupported_condition:
            return "Unsupported paywall rule encountered. " +
            "Rendering paywall without conditional configurability rules."
        case let .workflow_gate_customer_read_failed(stepId, error):
            return "Workflow gate on step '\(stepId)' could not read the customer's entitlements: " +
                error.localizedDescription
        case let .workflow_paywall_invalid_state(currentStepId, screenId):
            return "Workflow paywall could not resolve the current screen. " +
            "currentStepId=\(currentStepId), screenId=\(screenId ?? "nil")"
        case let .paywall_close_workflow_action_not_handled(componentName):
            return "Close workflow button was tapped but no close workflow action was available. " +
            "componentName=\(componentName ?? "nil")"
        case let .paywall_workflow_trigger_not_handled(componentName):
            return "Workflow trigger button was tapped but no matching workflow action was available. " +
            "componentName=\(componentName ?? "nil")"
        case let .workflow_package_context_unresolvable(stepId):
            return "Could not resolve package context for singleStepFallbackId '\(stepId)'. " +
            "Price/period variables may not resolve on packageless screens."
        case let .offering_has_no_workflow_falling_back_to_default_paywall(offeringIdentifier):
            return "Offering '\(offeringIdentifier)' has no workflow. Falling back to the default paywall."
        case let .workflow_failed_to_load_falling_back_to_default_paywall(offeringIdentifier, error):
            return "The workflow for offering '\(offeringIdentifier)' could not be loaded. " +
            "Falling back to the default paywall. Error: \(error)"
        case let .checkpoint_ad_step_without_ad_presenter(checkpointIdentifier):
            return "Checkpoint '\(checkpointIdentifier)' resolved to an ad step, but no ad presenter is set on " +
            "Purchases.adPresenter. Nothing was presented."
        case let .checkpoint_suppressed_after_user_change(checkpointIdentifier):
            return "Checkpoint '\(checkpointIdentifier)' was dropped because the App User ID changed while it " +
            "was resolving. Nothing was presented."
        case let .checkpoint_suppressed_after_other_presentation(checkpointIdentifier):
            return "Checkpoint '\(checkpointIdentifier)' matched, but another checkpoint presented content while " +
            "it was resolving. Nothing was presented."
        case .purchases_did_configure:
            return "Purchases notified purchases-ui of configuration"
        case .web_view_context_encoding_failed(let error):
            return "Encoding web view context failed with error: \(error)"
        }
    }

}
