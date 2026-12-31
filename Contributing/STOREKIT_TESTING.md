# Reliable StoreKit tests

Capture and match the exact transaction ID when asserting transaction state. A renewal in `SKTestSession.allTransactions()` proves creation. Follow its ID through the SDK processing steps under test.

## Keep the product and transaction from the purchase

For queue tests, prefer consumables. For subscriptions, isolate the group if other purchases could interfere.

Pass the same `StoreProduct` to the purchase helper whenever possible. A second lookup adds timing uncertainty, and calling `StoreKit.Product.products(for:)` directly bypasses SK1 in shared tests.

```swift
let product = try await self.shortestDurationProduct
let purchase = try await self.purchaseShortestDuration(product: product)
let original = try XCTUnwrap(purchase.transaction)
```

Keep the returned transaction. An immediate `testSession.allTransactions().onlyElement` can be empty or identify an unrelated purchase.

The SDK can initially capture a fallback UUID or date in SK1. Wait for live [`storeKitIdentifier(for:)` and `storeKitPurchaseDate(for:)`](../Tests/BackendIntegrationTests/Helpers/BaseStoreKitIntegrationTests+Verification.swift) values when matching metadata. Treat IDs as opaque strings outside the numeric `SKTestTransaction` comparison below.

## Control when a renewal happens

In the [transfer tests](../Tests/BackendIntegrationTests/StoreKitIntegrationTests.swift), user 1 buys a subscription. An accelerated renewal can arrive before user 2 signs in, leaving the transfer behavior untested.

Call `setLongestTestSessionTimeRate(self.testSession)` **before purchase** to slow automatic renewals. After login, record existing IDs and force a renewal. Keep automatic renewal when that trigger matters.

```swift
let originalID = try await pollUnwrap(timeout: .seconds(5)) {
    await MainActor.run { self.storeKitIdentifier(for: original).flatMap(UInt.init) }
}
let existingIDs = Set(self.testSession.allTransactions().map(\.identifier))
try self.testSession.forceRenewalOfSubscription(productIdentifier: original.productIdentifier)

let renewal = try await pollUnwrap(timeout: .seconds(10)) {
    await MainActor.run {
        self.testSession.allTransactions().first {
            !existingIDs.contains($0.identifier)
                && $0.originalTransactionIdentifier == originalID
                && $0.productIdentifier == original.productIdentifier
        }
    }
}
```

Use `renewal.identifier` from the successful poll. The original ID can match multiple renewals.

## Verify the next step

SK1 and SK2 deliver transactions differently. Use separate synchronization helpers unless a shared helper handles both lifecycles.

| What must happen? | What to check |
| --- | --- |
| StoreKit delivers the renewal | Start listening before the trigger. Match the renewal in the SK1 payment queue callback or SK2 `Transaction.updates`. |
| The SDK posts a receipt | Match transaction ID, app user ID and initiation source on one request when possible. Check completion separately. Receipt posts can still be in flight after the queue empties. |
| The delegate receives an entitlement | Use `Self.waitForEntitlement { self.purchasesDelegate.customerInfo }` to wait for the expected active entitlement. |
| The renewal does not grant user 2 access | Fetch current customer info after processing. Check that the ID belongs to user 2 and that the entitlement is absent. |

SK1 may redeliver a transaction. Expect at least one matching callback unless the count matters. For retries, filter by initiation source and compare retry headers for the same nonce to exclude separate posts.

When relying on logs, reuse matchers for the exact transaction and product IDs. Clearing logs cannot exclude an earlier request that finishes later.

In [SK2 observer mode](../Tests/BackendIntegrationTests/StoreKitObserverModeIntegrationTests.swift), disabling purchase dialogs can suppress app activation. See `testObservingTransactionUnlocksEntitlement` for simulating activation when purchase detection depends on it.

## Setup, cleanup and validation

- [`BaseStoreKitIntegrationTests`](../Tests/BackendIntegrationTests/BaseStoreKitIntegrationTests.swift) clears transactions during setup and teardown. Most tests need no extra cleanup. If a backend integration test needs an explicit reset, always use `try await session.clearTransactionsAndWait()` instead of `SKTestSession.clearTransactions()`. The platform call can return while transactions are still visible to SK1 or SK2.
- Establish the required StoreKit state before configuring `Purchases`. Configuration starts observers immediately.
- Before going offline, [wait for pending customer info requests](../Tests/BackendIntegrationTests/OfflineStoreKitIntegrationTests.swift) so an offline read cannot join an online request.
- Prefer existing helpers in [`StoreKitTestHelpers.swift`](../Tests/StoreKitUnitTests/TestHelpers/StoreKitTestHelpers.swift) over custom polling. Use `verifyUnfinishedTransaction(withId:)` only when the state has settled and you expect exactly one unfinished transaction. It checks a single snapshot.
- For test-owned SK2 transactions, use `waitUntilUnfinishedTransactions(matching:)` to wait for the ID to appear in `Transaction.unfinished`. Finish the transaction, then wait for the same ID to disappear. An initially empty result can precede delivery. Let the SDK finish transactions it owns.
- On failure, identify the last observed step and the expected IDs.
- For OS-specific failures, especially on iOS 27, check [`AvailabilityChecks`](../Tests/StoreKitUnitTests/TestHelpers/AvailabilityChecks.swift) first. Reuse a named condition instead of an inline version check. Add a new condition there only after confirming the failure is platform-specific.
- Keep StoreKit preflight enabled because disabling it can produce invalid environments and unrelated timeouts.
- Verify both SK1 and SK2 variants of shared tests with retries disabled. Report first attempts and distinguish setup failures from test failures.
