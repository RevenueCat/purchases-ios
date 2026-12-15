//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  StoreKitStrings.swift
//
//  Created by Juanpe Catalán on 8/9/21.

import Foundation
import StoreKit

// swiftlint:disable identifier_name file_length
enum StoreKitStrings {

    case sk_receipt_request_started

    case sk_receipt_request_finished

    case skrequest_failed(NSError)

    case store_products_request_failed(NSError)

    case skproductsrequest_timed_out(after: Int)

    case store_product_request_finished

    case store_product_request_received_response

    case skunknown_payment_mode(String)

    case sk1_product_with_sk2_enabled

    case sk2_purchasing_added_promotional_offer_option(String)

    case sk2_purchasing_added_winback_offer_option(String)

    case sk2_purchasing_added_custom_introductory_offer_eligibility_jws

    case sk2_purchasing_added_seats(Int)

    case sk2_purchasing_suppress_store_multi_seat_invitation_sheet(Bool)

    case sk2_purchasing_added_custom_promotional_offer_jws(offerID: String)

    case sk2_purchasing_added_uuid_option(UUID)

    case sk2_unknown_product_type(String)

    case sk1_no_known_product_type

    case sk1_unknown_transaction_state(SKPaymentTransactionState)

    case unknown_sk2_product_discount_type(rawValue: String)

    case sk1_discount_missing_locale

    case no_cached_products_starting_store_products_request(identifiers: Set<String>)

    case invalid_product_identifiers(identifiers: Set<String>)

    case sk1_payment_queue_too_many_transactions(count: Int, isSandbox: Bool)

    case sk1_finish_transaction_called_with_existing_completion(SKPaymentTransaction)

    case sk1_does_not_support_billing_plans(compoundProductIdentifier: CompoundProductIdentifier)

    case sk1_product_request_too_slow

    case sk2_product_request_too_slow

    case sk2_observing_transaction_updates

    case sk2_observing_purchase_intents

    case sk2_unknown_environment(String)

    case sk2_unknown_transaction_reason(String)

    case sk2_unknown_revocation_reason(String)

    case sk2_error_encoding_receipt(Error)

    case sk2_error_fetching_app_transaction(Error)

    case sk2_error_fetching_subscription_status(subscriptionGroupId: String, Error)

    case sk2_app_transaction_unavailable

    case sk2_unverified_transaction(identifier: String, Error)

    case sk2_unverified_renewal_info(productIdentifier: String)

    case sk2_receipt_missing_purchase(transactionId: String)

    #if DEBUG

    case sk1_wrapper_notifying_delegate_of_existing_transactions(count: Int)

    #endif

    case could_not_defer_store_messages(Error)

    case error_displaying_store_message(Error)

    case unknown_storekit_error(Error)

    case skunknown_purchase_result(String)

    case sk2_sync_purchases_no_transaction_or_apptransaction_found

    case sk2_purchase_did_not_error_but_expiration_date_is_in_past(expirationDate: Date)

    case sk2_unrecognized_billing_plan_identifer(billingPlanIdentifier: String)

    case sk2_no_billing_plan_found(compoundProductIdentifier: CompoundProductIdentifier)

    case sk2_no_pricing_terms_found(compoundProductIdentifier: CompoundProductIdentifier)

    case sk2_user_not_eligible_for_billing_plan(compoundProductIdentifier: CompoundProductIdentifier)

    case sk2_could_not_build_installments_info(compoundProductIdentifier: CompoundProductIdentifier)

    case sk2_billing_plans_are_unavailable_on_this_os_version(compoundProductIdentifier: CompoundProductIdentifier)

    case sk2_applying_billing_plan(billingPlanType: String)

    case sk2_user_not_eligible_for_billing_plan_at_purchase_time(billingPlanType: String)

    case sk2_invalid_presentation_context_retrying_without_context

    case cannot_request_product_with_more_than_one_colon(productIdentifier: String)

    case sk2_no_active_subscription_in_subscription_group(subscriptionGroupID: String)

    case sk2_active_subscription_in_subscription_group_not_purchased_by_customer(
        subscriptionGroupID: String,
        ownershipTypes: [PurchaseOwnershipType]
    )

    case sk2_checking_multi_seat_data_sharing_consent_eligibility(originalTransactionID: UInt64)

    case sk2_received_multi_seat_data_sharing_consent_eligibility(originalTransactionID: UInt64, eligibility: String)

    case sk2_multi_seat_data_sharing_consent_eligibility_requires_xcode_27_3

    case sk2_multi_seat_data_sharing_consent_sheet_requires_xcode_27_3

    case sk2_ineligible_for_multi_seat_data_sharing_consent_sheet(originalTransactionID: UInt64, eligibility: String)

    case sk2_multi_seat_requires_xcode_27_3

    case sk2_unknown_multi_seat_data_sharing_consent_eligibility(eligibility: String)
}

extension StoreKitStrings: LogMessage {

    var description: String {
        switch self {
        case .sk_receipt_request_started:
            return "SKReceiptRefreshRequest started"

        case .sk_receipt_request_finished:
            return "SKReceiptRefreshRequest finished"

        case .skrequest_failed(let error):
            return "SKRequest failed: \(error.description)"

        case .store_products_request_failed(let error):
            return "Store products request failed! Error: \(error.description)"

        case .skproductsrequest_timed_out(let afterTimeInSeconds):
            return "SKProductsRequest took longer than \(afterTimeInSeconds) seconds, " +
            "cancelling request and returning an empty set. This seems to be an App Store quirk. " +
            "If this is happening to you consistently, you might want to try using a new Sandbox account. " +
            "More information: https://rev.cat/skproductsrequest-hangs"

        case .store_product_request_finished:
            return "Store products request finished"

        case .store_product_request_received_response:
            return "Store products request received response"

        case let .skunknown_payment_mode(name):
            return "Unrecognized PaymentMode: \(name)"

        case .sk1_product_with_sk2_enabled:
            return "This StoreProduct represents an SK1 product, but SK2 was expected."

        case let .sk2_purchasing_added_promotional_offer_option(discountIdentifier):
            return "Adding Product.PurchaseOption for discount '\(discountIdentifier)'"

        case let .sk2_purchasing_added_winback_offer_option(winBackOfferID):
            return "Adding Product.PurchaseOption for win-back offer with ID '\(winBackOfferID)'"

        case .sk2_purchasing_added_custom_introductory_offer_eligibility_jws:
            return "Adding Product.PurchaseOption for developer-provided introductoryOfferEligibilityJWS"

        case let .sk2_purchasing_added_seats(seats):
            return "Adding Product.PurchaseOption for seats (\(seats) seats)"

        case let .sk2_purchasing_suppress_store_multi_seat_invitation_sheet(suppress):
            return "Adding Product.PurchaseOption for suppressing the multiseat purchase " +
            "invitation sheet: \(suppress)"

        case let .sk2_purchasing_added_custom_promotional_offer_jws(offerID):
            return "Adding Product.PurchaseOption for developer-provided promotionalOfferJWS with offer ID '\(offerID)'"

        case let .sk2_purchasing_added_uuid_option(uuid):
            return "Adding Product.PurchaseOption for .appAccountToken '\(uuid)'"

        case let .sk2_unknown_product_type(type):
            return "Product.ProductType '\(type)' unknown, the product type will be undefined."

        case .sk1_no_known_product_type:
            return "This StoreProduct represents an SK1 product, the type of product cannot be determined, " +
            "the value will be undefined. Use `StoreProduct.productCategory` instead."

        case let .sk1_unknown_transaction_state(state):
            return "Received unknown transaction state: \(state.rawValue)"

        case .unknown_sk2_product_discount_type(let rawValue):
            return "Failed to create StoreProductDiscount.DiscountType with unknown value: \(rawValue)"

        case .sk1_discount_missing_locale:
            return "There is an issue with the App Store, this SKProductDiscount is missing a Locale - " +
            "The current device Locale will be used instead."

        case .no_cached_products_starting_store_products_request(let identifiers):
            return "No existing products cached, starting store products request for: \(identifiers)"

        case .invalid_product_identifiers(let identifiers):
            return "Invalid product identifiers were ignored: \(identifiers)"

        case let .sk1_payment_queue_too_many_transactions(count, isSandbox):
            let messageSuffix = isSandbox
            ? "This high number is unexpected and is likely due to using an old sandbox account on a new device. " +
            "If this is impacting performance, using a new sandbox account is recommended."
            : "This is a very high number and might impact performance."

            return "SKPaymentQueue sent \(count) updated transactions. " + messageSuffix

        case let .sk1_finish_transaction_called_with_existing_completion(transaction):
            return "StoreKit1Wrapper.finishTransaction was called for '\(transaction.productIdentifier ?? "")' " +
            "but found an existing completion block."

        case .sk1_does_not_support_billing_plans(let compoundProductIdentifier):
            return "Products with billing plans are not supported when using StoreKit 1. Will not return " +
            "a product for \(compoundProductIdentifier.compoundProductIdentifier)"

        case .sk1_product_request_too_slow:
            return "StoreKit 1 product request took longer than expected"

        case .sk2_product_request_too_slow:
            return "StoreKit 2 product request took longer than expected"

        case .sk2_observing_transaction_updates:
            return "Observing StoreKit.Transaction.updates"

        case .sk2_observing_purchase_intents:
            return "Observing StoreKit.PurchaseIntent.intents"

        case let .sk2_unknown_environment(environment):
            return "Unrecognized StoreKit Environment: \(environment)"

        case let .sk2_unknown_transaction_reason(reason):
            return "Unrecognized StoreKit Transaction Reason: \(reason)"

        case let .sk2_unknown_revocation_reason(reason):
            return "Unrecognized StoreKit Transaction Revocation Reason: \(reason)"

        case let .sk2_error_encoding_receipt(error):
            return "Error encoding SK2 receipt: '\(error)'"

        case let .sk2_error_fetching_app_transaction(error):
            return "Error fetching AppTransaction: '\(error)'"

        case let .sk2_error_fetching_subscription_status(subscriptionGroupId, error):
            return "Error fetching status for subscription group with id '\(subscriptionGroupId)': '\(error)'"

        case .sk2_app_transaction_unavailable:
            return "Not fetching AppTransaction because it is not available"

        case let .sk2_unverified_transaction(id, error):
            return "Found unverified transaction with ID: '\(id)' Error: '\(error)'"

        case let .sk2_unverified_renewal_info(productIdentifier):
            return "Found unverified renewal info for product with identifier: '\(productIdentifier)'"

        case let .sk2_receipt_missing_purchase(transactionId):
            return "SK2 receipt is still missing transaction with id '\(transactionId)'"

        #if DEBUG
        case let .sk1_wrapper_notifying_delegate_of_existing_transactions(count):
            return "StoreKit1Wrapper: sending delegate \(count) existing transactions " +
            "for Integration Tests."
        #endif

        case let .could_not_defer_store_messages(error):
            return "Tried to defer store messages but an error occured: '\(error)'."

        case let .error_displaying_store_message(error):
            return "Error displaying StoreKit message: '\(error)'"

        case let .unknown_storekit_error(error):
            return "Unknown StoreKit error. Error: '\(error.localizedDescription)'"

        case let .skunknown_purchase_result(name):
            return "Unrecognized Product.PurchaseResult: \(name)"

        case .sk2_sync_purchases_no_transaction_or_apptransaction_found:
            return "Couldn't find previous transactions or an AppTransaction."

        case .sk2_purchase_did_not_error_but_expiration_date_is_in_past(let expirationDate):
            let isoFormatter = ISO8601DateFormatter()
            let iso8601ExpirationDate = isoFormatter.string(from: expirationDate)
            return "StoreKit did not raise any errors while processing the purchase, but the transaction returned by " +
            "StoreKit contains an expiration date that is in the past. This is likely an issue with " +
            "StoreKit. Expiration date: \(iso8601ExpirationDate)"

        case .sk2_unrecognized_billing_plan_identifer(let billingPlanIdentifier):
            return "An unrecognized billing plan identifier was detected: \(billingPlanIdentifier)."

        case .sk2_no_billing_plan_found(let compoundProductIdentifier):
            return "Unrecognized billing plan type. Will not return a product identifier " +
            "for \(compoundProductIdentifier.compoundProductIdentifier)"

        case .sk2_no_pricing_terms_found(let compoundProductIdentifier):
            return "No pricing terms were found for product with productIdentifier " +
            "\(compoundProductIdentifier.storeKitProductIdentifier). Will not return a product " +
            "for \(compoundProductIdentifier.compoundProductIdentifier)"

        case .sk2_user_not_eligible_for_billing_plan(let compoundProductIdentifier):
            if let productPlanIdentifier = compoundProductIdentifier.productPlanIdentifier {
                return "The user is not eligible for the \(productPlanIdentifier) " +
                "billing plan. Will not return a product " +
                "for \(compoundProductIdentifier.compoundProductIdentifier)"
            } else {
                return "The user is not eligible for the requested " +
                "billing plan. Will not return a product " +
                "for \(compoundProductIdentifier.compoundProductIdentifier)"
            }

        case .sk2_could_not_build_installments_info(let compoundProductIdentifier):
            return "Could not build installments info for the requested billing plan. Will not return " +
            "a product for \(compoundProductIdentifier.compoundProductIdentifier)"

        case .sk2_billing_plans_are_unavailable_on_this_os_version(let compoundProductIdentifier):
            return "Products with billing plans are only supported on iOS 26.4+. Will not return " +
            "a product for \(compoundProductIdentifier.compoundProductIdentifier)"

        case .sk2_applying_billing_plan(let billingPlanType):
            return "Applying billing plan of type \(billingPlanType) to the purchase."

        case .sk2_user_not_eligible_for_billing_plan_at_purchase_time(let billingPlanType):
            return "The user is not eligible for the \(billingPlanType) billing plan and thus " +
            "is not eligible to make this purchase."

        case .sk2_invalid_presentation_context_retrying_without_context:
            return "StoreKit rejected the purchase presentation context; retrying with automatic presentation."

        case .cannot_request_product_with_more_than_one_colon(let productIdentifier):
            return "Cannot resolve product ID \(productIdentifier) since it contains more " +
            "than one colon."

        case let .sk2_no_active_subscription_in_subscription_group(subscriptionGroupID):
            return "No verified, active subscription was found in subscription group '\(subscriptionGroupID)'."

        case let .sk2_active_subscription_in_subscription_group_not_purchased_by_customer(
            subscriptionGroupID,
            ownershipTypes
        ):
            let ownershipTypes = ownershipTypes.map { String(describing: $0) }.joined(separator: ", ")
            return "The customer has access to an active subscription in subscription group " +
            "'\(subscriptionGroupID)' (ownership type: \(ownershipTypes)), but did not purchase it. " +
            "Only the customer who purchased a subscription can manage it."

        case let .sk2_checking_multi_seat_data_sharing_consent_eligibility(originalTransactionID):
            return "Checking multiseat data sharing consent eligibility for original transaction ID " +
            "\(originalTransactionID)."

        case let .sk2_received_multi_seat_data_sharing_consent_eligibility(originalTransactionID, eligibility):
            return "Obtained multiseat data sharing consent eligibility for original transaction ID " +
            "\(originalTransactionID): \(eligibility)"

        case .sk2_multi_seat_data_sharing_consent_eligibility_requires_xcode_27_3:
            return "Could not check multiseat data sharing consent eligibility because the app was not " +
            "built with Xcode 27.3 or later."

        case .sk2_multi_seat_data_sharing_consent_sheet_requires_xcode_27_3:
            return "Presenting the multiseat data sharing consent sheet requires that your app be built " +
            "with Xcode 27.3 or later."

        case let .sk2_ineligible_for_multi_seat_data_sharing_consent_sheet(originalTransactionID, eligibility):
            return "Not presenting the multiseat data sharing consent sheet for original transaction ID " +
            "\(originalTransactionID) because the customer is ineligible: \(eligibility)."

        case .sk2_multi_seat_requires_xcode_27_3:
            return "Multiseat subscription APIs require that your app be built with Xcode 27.3 or later."

        case let .sk2_unknown_multi_seat_data_sharing_consent_eligibility(eligibility):
            return "Unknown multiseat data sharing consent eligibility received from StoreKit: \(eligibility)."
        }
    }

    var category: String { return "store_kit" }

}
