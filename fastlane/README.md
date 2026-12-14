fastlane documentation
----

# Installation

Make sure you have the latest version of the Xcode command line tools installed:

```sh
xcode-select --install
```

For _fastlane_ installation instructions, see [Installing _fastlane_](https://docs.fastlane.tools/#installing-fastlane)

# Available Actions

### test_cocoapods_installation

```sh
[bundle exec] fastlane test_cocoapods_installation
```

Test Git-sourced CocoaPods installation without trunk specifications

### check_pods

```sh
[bundle exec] fastlane check_pods
```



### prepare_for_carthage

```sh
[bundle exec] fastlane prepare_for_carthage
```

Removes some directories before building with Carthage to prevent unnecessary or problematic scheme resolution (e.g., Magic Weather SwiftUI.xcodeproj or v3LoadShedderIntegration.xcodeproj). Also removes v3LoadShedderIntegration and v4LoadShedderIntegration directories to prevent xcodebuild from timing out when scanning for projects.

### load_spm_dependencies

```sh
[bundle exec] fastlane load_spm_dependencies
```



----


## iOS

### ios bump

```sh
[bundle exec] fastlane ios bump
```

Bump version, update swift header, edit changelog, and create pull request

### ios automatic_bump

```sh
[bundle exec] fastlane ios automatic_bump
```

Automatically bumps version, update swift header, edit changelog, and create pull request

### ios hotfix

```sh
[bundle exec] fastlane ios hotfix
```

Open a hotfix release PR that patches an older release with a PR merged into main. Usage: fastlane ios hotfix pr:1234 version:9.16.0

### ios github_release

```sh
[bundle exec] fastlane ios github_release
```

Make github release

### ios admob_changelog

```sh
[bundle exec] fastlane ios admob_changelog
```

Write the purchases-ios-admob release notes to changelog_path

### ios admob_github_release

```sh
[bundle exec] fastlane ios admob_github_release
```

Make github release for purchases-ios-admob from the notes written by admob_changelog

### ios ads_changelog

```sh
[bundle exec] fastlane ios ads_changelog
```

Write the purchases-ios-ads release notes to changelog_path

### ios ads_github_release

```sh
[bundle exec] fastlane ios ads_github_release
```

Make github release for purchases-ios-ads from the notes written by ads_changelog

### ios prepare_next_version

```sh
[bundle exec] fastlane ios prepare_next_version
```

Creates PR changing version to next minor adding a -SNAPSHOT suffix

### ios setup_dev

```sh
[bundle exec] fastlane ios setup_dev
```

Setup development environment

### ios update_paywall_preview_resources_commit

```sh
[bundle exec] fastlane ios update_paywall_preview_resources_commit
```

Updates paywall-preview-resources-commit to point to latest commit on main and creates/updates PR

### ios record_and_upload_v2_snapshots

```sh
[bundle exec] fastlane ios record_and_upload_v2_snapshots
```

Records Paywall template screenshots once and distributes them to the provided target_repository_path and/or both Emerge and Sentry

### ios record_paywall_screenshots

```sh
[bundle exec] fastlane ios record_paywall_screenshots
```

Records screenshots for paywalls

### ios build_paywalls_tester_for_emerge

```sh
[bundle exec] fastlane ios build_paywalls_tester_for_emerge
```

Build the Paywalls Test app for Emerge Snapshots

### ios record_and_upload_v1_snapshots

```sh
[bundle exec] fastlane ios record_and_upload_v1_snapshots
```

Record V1 template snapshots and upload to Emerge and Sentry

### ios upload_v1_snapshots_to_emerge

```sh
[bundle exec] fastlane ios upload_v1_snapshots_to_emerge
```

Upload V1 template snapshots to Emerge using BYOS

### ios build_paywalls_tester_for_emerge_ios

```sh
[bundle exec] fastlane ios build_paywalls_tester_for_emerge_ios
```



### ios test_ios

```sh
[bundle exec] fastlane ios test_ios
```

Runs all the iOS tests

### ios paywall_fixtures_ui_tests

```sh
[bundle exec] fastlane ios paywall_fixtures_ui_tests
```

Runs the PaywallFixtures UI tests

### ios test_tvos

```sh
[bundle exec] fastlane ios test_tvos
```

Runs all the tvOS tests

### ios test_watchos

```sh
[bundle exec] fastlane ios test_watchos
```

Runs all the watchOS tests

### ios test_revenuecat_admob

```sh
[bundle exec] fastlane ios test_revenuecat_admob
```

Runs all RevenueCatAdMob tests (standalone SPM package under AdapterSDKs/RevenueCatAdMob)

### ios test_revenuecat_ads

```sh
[bundle exec] fastlane ios test_revenuecat_ads
```

Runs all RevenueCatAds tests (standalone SPM package under AdapterSDKs/RevenueCatAds)

### ios test_revenuecatui

```sh
[bundle exec] fastlane ios test_revenuecatui
```

Runs all RevenueCatUI tests

### ios test_purchases_ui_service_stripped

```sh
[bundle exec] fastlane ios test_purchases_ui_service_stripped
```

Runs PurchasesUIService integration tests against a Release, symbol-stripped RevenueCatUI build

### ios release_checks

```sh
[bundle exec] fastlane ios release_checks
```

Release checks

### ios build_tv_watch_mac_visionos

```sh
[bundle exec] fastlane ios build_tv_watch_mac_visionos
```

build tvOS, watchOS, macOS and visionOS

### ios build_with_app_extension_safe_apis

```sh
[bundle exec] fastlane ios build_with_app_extension_safe_apis
```

Build a scheme with app-extension-safe API checks enabled

### ios build_mac

```sh
[bundle exec] fastlane ios build_mac
```

macOS build

### ios build_and_upload_binary_size_analysis

```sh
[bundle exec] fastlane ios build_and_upload_binary_size_analysis
```

Build BinarySizeTest app and upload it to Sentry for size analysis

### ios archive

```sh
[bundle exec] fastlane ios archive
```

archive

### ios archive_all_platforms

```sh
[bundle exec] fastlane ios archive_all_platforms
```

archive all platforms

### ios run_api_tests

```sh
[bundle exec] fastlane ios run_api_tests
```

run API Tests

### ios run_maestro_e2e_tests_ios

```sh
[bundle exec] fastlane ios run_maestro_e2e_tests_ios
```

run_maestro_e2e_tests

### ios build_sdk_update_test_apps

```sh
[bundle exec] fastlane ios build_sdk_update_test_apps
```

Build the SDK update test apps

### ios run_sdk_update_test

```sh
[bundle exec] fastlane ios run_sdk_update_test
```

Run an SDK update Maestro test case

### ios replace_api_key_integration_tests

```sh
[bundle exec] fastlane ios replace_api_key_integration_tests
```

replace API KEY for installation and integration tests

### ios release

```sh
[bundle exec] fastlane ios release
```

Create XCFramework, and create GitHub release

### ios tag_current_branch

```sh
[bundle exec] fastlane ios tag_current_branch
```

Tag current branch with current version number

### ios trigger_bump

```sh
[bundle exec] fastlane ios trigger_bump
```

Trigger bump

### ios trigger_bump_sdk_in_rc_mobile_app

```sh
[bundle exec] fastlane ios trigger_bump_sdk_in_rc_mobile_app
```

Trigger bump SDK in RC mobile app

### ios generate_snapshots_RC

```sh
[bundle exec] fastlane ios generate_snapshots_RC
```

Trigger CircleCI job to generate snapshots for RevenueCat

### ios generate_snapshots_RCUI

```sh
[bundle exec] fastlane ios generate_snapshots_RCUI
```

Trigger CircleCI job to generate snapshots for RevenueCatUI

### ios trigger_generate_swiftinterface

```sh
[bundle exec] fastlane ios trigger_generate_swiftinterface
```

Trigger CircleCI job to generate and update baseline swiftinterface files

### ios workflow_trace

```sh
[bundle exec] fastlane ios workflow_trace
```

Compare main-thread CPU for each Continue tap against a Git revision

### ios push_performance_baselines

```sh
[bundle exec] fastlane ios push_performance_baselines
```

Push updated performance baselines to the PR branch

### ios create_snapshot_pr

```sh
[bundle exec] fastlane ios create_snapshot_pr
```

Creates a new PR after new snapshot files were generated

### ios create_swiftinterface_pr

```sh
[bundle exec] fastlane ios create_swiftinterface_pr
```

Creates a new PR after new swiftinterface baseline files were generated

### ios update_swiftinterface_baselines

```sh
[bundle exec] fastlane ios update_swiftinterface_baselines
```

Generate and update baseline swiftinterface files

### ios compile_autogenerated_header

```sh
[bundle exec] fastlane ios compile_autogenerated_header
```

Creates RevenueCat-Swift.h for a new release

### ios export_xcframeworks

```sh
[bundle exec] fastlane ios export_xcframeworks
```



### ios tuist_generate

```sh
[bundle exec] fastlane ios tuist_generate
```

Generate Tuist workspace

### ios xcframework_installation_tests

```sh
[bundle exec] fastlane ios xcframework_installation_tests
```

Test XCFramework integration by building XCFrameworkInstallationTests app

### ios remote_config_production_tests

```sh
[bundle exec] fastlane ios remote_config_production_tests
```

Run BackendIntegrationTests

Runs the remote config blob health monitor against the live backend (two projects)

Keys come from the environment (REVENUECAT_REMOTE_CONFIG_CDN_API_KEY / _INLINE_API_KEY);

each test skips if its key is unset, so no key is ever written into source.

### ios backend_integration_tests

```sh
[bundle exec] fastlane ios backend_integration_tests
```



### ios loadshedder_integration_tests_in_old_major

```sh
[bundle exec] fastlane ios loadshedder_integration_tests_in_old_major
```

Run LoadShedder tests in old major

### ios update_swift_package_commit

```sh
[bundle exec] fastlane ios update_swift_package_commit
```

Update swift package commit

### ios preview_docs

```sh
[bundle exec] fastlane ios preview_docs
```

Preview docs

### ios build_docs

```sh
[bundle exec] fastlane ios build_docs
```

Generate docs without publishing

### ios build_and_publish_docs

```sh
[bundle exec] fastlane ios build_and_publish_docs
```

Generate & publish docs

### ios deploy_purchase_tester

```sh
[bundle exec] fastlane ios deploy_purchase_tester
```

Build and deploy PurchaseTesterSwiftUI

### ios deploy_rct_tester

```sh
[bundle exec] fastlane ios deploy_rct_tester
```

Deploy RCT Tester to TestFlight

### ios fetch_paywall_preview_resources

```sh
[bundle exec] fastlane ios fetch_paywall_preview_resources
```

Clones or updates paywall-preview-resources repo

### ios generate_swiftinterface

```sh
[bundle exec] fastlane ios generate_swiftinterface
```

Generate Swift interface files for API change detection

### ios check_api_changes

```sh
[bundle exec] fastlane ios check_api_changes
```

Check API changes and report results

### ios deploy_to_spm

```sh
[bundle exec] fastlane ios deploy_to_spm
```



### ios sandbox_testers

```sh
[bundle exec] fastlane ios sandbox_testers
```

Create or delete sandbox testers

### ios enable_customer_center

```sh
[bundle exec] fastlane ios enable_customer_center
```

Enable customer center development by cherry-picking a specific commit

### ios notify_pr_ci_failure

```sh
[bundle exec] fastlane ios notify_pr_ci_failure
```



### ios clear_pr_ci_failure

```sh
[bundle exec] fastlane ios clear_pr_ci_failure
```



----


## Mac

### mac test_macos

```sh
[bundle exec] fastlane mac test_macos
```

Runs tests on macOS

----

This README.md is auto-generated and will be re-generated every time [_fastlane_](https://fastlane.tools) is run.

More information about _fastlane_ can be found on [fastlane.tools](https://fastlane.tools).

The documentation of _fastlane_ can be found on [docs.fastlane.tools](https://docs.fastlane.tools).
