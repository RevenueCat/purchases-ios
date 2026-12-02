# CocoaPods installation checks

The existing `CocoapodsIntegration` scheme uses local podspecs and runs the backend integration tests.

Use the same test API key and proxy environment as the other installation tests. From a disposable
checkout, run these commands from the SDK directory:

```sh
bundle exec fastlane replace_api_key_integration_tests
bundle exec fastlane test_cocoapods_installation
```

The lane creates a temporary Git repository containing the committed SDK files at `HEAD`.
Both pods are cloned from that repository, where the podspecs are at the root even when the SDK
is nested in a monorepo. Commit SDK and podspec changes before running the lane. It replaces this
fixture's lockfile so CocoaPods resolves the new Git snapshot.

The `GitCocoapodsIntegration` scheme reuses the RevenueCatUI app target. It checks that Purchases
reports CocoaPods as the installation method, fetches customer info from the test backend,
constructs a paywall and checks both resource bundles.
Fastlane selects an available iOS simulator; set `COCOAPODS_TEST_DESTINATION` to override it.
