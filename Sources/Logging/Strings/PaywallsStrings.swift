//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PaywallsStrings.swift
//
//  Created by Nacho Soto on 08/7/23.

import Foundation

// swiftlint:disable identifier_name

enum PaywallsStrings {

    case warming_up_eligibility_cache(products: Set<String>)
    case joining_eligibility_cache_warmup
    case warming_up_images(imageURLs: Set<URL>)
    case warming_up_fonts(fontsURLS: Set<URL>)
    case warming_up_videos(videoURLs: Set<URLWithValidation>)
    case warming_up_workflow(screenCount: Int)
    case warming_up_web_bundles(screenCount: Int)
    case workflow_resolution_for_asset_prewarming_failed(workflowId: String, error: WorkflowResolutionError)
    case error_fetching_workflows_list(BackendError)
    case error_refreshing_workflow(workflowId: String, error: BackendError)
    case error_prefetching_image(URL, Error)
    case font_download_already_in_progress(name: String, fontURL: URL)
    case font_downloaded_sucessfully(name: String, fontURL: URL)
    case triggering_font_download(fontURL: URL)
    case error_creating_fonts_directory(Error)
    case error_installing_font(URL, Error)
    case asset_download_retrying_next_source(failedURL: URL, nextURL: URL, Error)
    case video_source_unavailable(url: URL, nextURL: URL, Error)
    case error_prefetching_font_invalid_url(name: String, invalidURLString: String)

    case caching_purchase_initiated_paywall
    case clearing_purchase_initiated_paywall
    case missing_product_id_for_paywall_event

    // MARK: - Localization

    case empty_localization
    case looking_up_localization(preferred: [Locale], search: [Locale])
    case found_localization(Locale)
    case default_localization(localeIdentifier: String)
    case fallback_localization(localeIdentifier: String)

    // MARK: - Events

    case event_manager_initialized
    case event_manager_not_initialized_not_available

    case event_flush_already_in_progress
    case event_flush_with_empty_store
    case event_flush_starting(count: Int)
    case event_sync_failed(Error)
    case event_flush_failed(Error)
    case event_cannot_serialize
    case event_cannot_get_encoded_event
    case event_cannot_deserialize(Error)
    case event_missing_app_session_id

    case background_task_started(String)
    case background_task_expired(String)
    case background_task_failed(String)
    case background_task_unavailable

    // MARK: - Conditions

    case unrecognized_condition_type(String)
    case malformed_condition(String, Error)

    // MARK: - Glass effect

    case glass_effect_tint_not_solid
    case invalid_glass_effect_tint(Error)

}

extension PaywallsStrings: LogMessage {

    var description: String {
        switch self {
        case let .warming_up_eligibility_cache(products):
            return "Warming up intro eligibility cache for \(products.count) products"

        case .joining_eligibility_cache_warmup:
            return "Joining the in-flight intro eligibility cache warm-up"

        case let .warming_up_images(imageURLs):
            return "Warming up paywall images cache: \(imageURLs)"

        case let .warming_up_fonts(fontsURLS):
            return "Warming up paywall fonts cache: \(fontsURLS)"

        case let .error_prefetching_image(url, error):
            return "Error pre-fetching paywall image '\(url)': \((error as NSError).description)"

        case let .font_download_already_in_progress(fontName, fontURL):
            return "Font '\(fontName)' download already in progress with url: \(fontURL.absoluteString)"

        case let .font_downloaded_sucessfully(fontName, fontURL):
            return "Successfully downloaded and cached font '\(fontName)' from url: \(fontURL.absoluteString)"

        case let .triggering_font_download(fontURL):
            return "Downloading remote font from url: \(fontURL.absoluteString)"

        case let .error_creating_fonts_directory(error):
            return "Failed to create fonts directory: \((error as NSError).description)"

        case let .error_installing_font(url, error):
            return "Error installing font with url: '\(url)': \((error as NSError).description)"

        case let .asset_download_retrying_next_source(failedURL, nextURL, error):
            return "Failed to download paywall asset from '\(failedURL.absoluteString)', " +
            "retrying from '\(nextURL.absoluteString)': \((error as NSError).description)"

        case let .video_source_unavailable(url, nextURL, error):
            return "Paywall video source '\(url.absoluteString)' didn't answer, " +
            "streaming from '\(nextURL.absoluteString)' instead: \((error as NSError).description)"

        case let .error_prefetching_font_invalid_url(name, invalidURLString):
            return "Error installing font \(name). Malformed url: \(invalidURLString)"

        case .caching_purchase_initiated_paywall:
            return "PurchasesOrchestrator: caching paywall from purchase initiated event"

        case .clearing_purchase_initiated_paywall:
            return "PurchasesOrchestrator: clearing paywall from purchase initiated event"

        case .missing_product_id_for_paywall_event:
            return "PurchasesOrchestrator: cancel or purchaseError event is missing productId. " +
            "This should never happen."

        case .empty_localization:
            return "Looking up localization but found no strings"

        case let .looking_up_localization(preferred, search):
            return "Looking up localized configuration for \(preferred.map(\.identifier)), " +
            "searching for \(search.map(\.identifier))"

        case let .found_localization(locale):
            return "Found localized configuration for '\(locale.identifier)'"

        case let .default_localization(localeIdentifier):
            return "No localized configuration found, using default: \(localeIdentifier)"

        case let .fallback_localization(localeIdentifier):
            return "Failed looking up localization, using fallback: \(localeIdentifier)"

        // MARK: - Events

        case .event_manager_initialized:
            return "EventsManager initialized"

        case .event_manager_not_initialized_not_available:
            return "Won't initialize EventsManager: not available on current device."

        case .event_flush_already_in_progress:
            return "Paywall event flushing already in progress. Skipping."

        case .event_flush_with_empty_store:
            return "Paywall event flushing requested with empty store."

        case let .event_flush_starting(count):
            return "Paywall event flush: posting \(count) events."

        case let .event_sync_failed(error):
            return "Paywall event flushing failed, will retry. Error: \((error as NSError).localizedDescription)"

        case let .event_flush_failed(error):
            return "Paywall event flush failed: \((error as NSError).localizedDescription)"

        case .event_cannot_serialize:
            return "Couldn't serialize PaywallEvent to storage."

        case .event_cannot_get_encoded_event:
            return "Couldn't get encoded event from storage."

        case let .event_cannot_deserialize(error):
            return "Couldn't deserialize PaywallEvent from storage. Error: \((error as NSError).description)"

        case .event_missing_app_session_id:
            return "Event is missing the app session ID."
        case .warming_up_videos(videoURLs: let videoURLs):
            return "Warming up paywall video cache: \(videoURLs)"

        case let .warming_up_workflow(screenCount):
            return "Warming up workflow caches for \(screenCount) screen(s)"

        case let .warming_up_web_bundles(screenCount):
            return "Publishing web bundle URLs for \(screenCount) screen(s)"

        case let .workflow_resolution_for_asset_prewarming_failed(workflowId, error):
            return "Unable to resolve workflow '\(workflowId)' for asset prewarming: \(error)"

        case let .error_fetching_workflows_list(error):
            return "Error fetching workflows list: \(error.localizedDescription)"

        case let .error_refreshing_workflow(workflowId, error):
            return "Background refresh failed for workflow \(workflowId): \(error.localizedDescription)"

        case let .background_task_started(taskName):
            return "Background task started: \(taskName)"
        case let .background_task_expired(taskName):
            return "Background task expired: \(taskName)"
        case let .background_task_failed(taskName):
            return "Background task failed to start: \(taskName)"
        case .background_task_unavailable:
            return "Background tasks unavailable (app extension or no UIApplication access)"

        case let .unrecognized_condition_type(conditionType):
            return "Paywall contains unrecognized condition type '\(conditionType)'. " +
            "Please update to the latest SDK version."

        case let .malformed_condition(conditionType, error):
            return "Paywall contains malformed condition of type '\(conditionType)': \(error). " +
            "Please update to the latest SDK version."

        case .glass_effect_tint_not_solid:
            return "Paywall glass effect tint is a gradient. Only solid colors are supported, so it is ignored."

        case let .invalid_glass_effect_tint(error):
            return "Paywall glass effect tint could not be decoded, so it is ignored: \(error)"

        }
    }

    var category: String { return "paywalls" }

}
