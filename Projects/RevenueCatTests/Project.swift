import ProjectDescription
import ProjectDescriptionHelpers

// MARK: - Project Definition

let project = Project(
    name: "RevenueCatTests",
    organizationName: .revenueCatOrgName,
    packages: .projectPackages + .adMobPackage + .adsPackage,
    settings: .framework,
    targets: [

        .target(
            name: "UnitTests",
            destinations: .allRevenueCat,
            product: .unitTests,
            bundleId: "com.revenuecat.PurchasesTests",
            deploymentTargets: .allRevenueCat,
            infoPlist: .default,
            sources: [
                "../../Tests/UnitTests/**/*.swift",
                "../../Tests/RevenueCatUITests/Cache/**/*.swift",
                "../../Tests/ReceiptParserTests/Helpers/MockBundle.swift",
                "../../Tests/StoreKitUnitTests/TestHelpers/AvailabilityChecks.swift",
                "../../Tests/StoreKitUnitTests/TestHelpers/StoreKitTestHelpers.swift",
                "../../Tests/StoreKitUnitTests/TestHelpers/ImageSnapshot.swift"
            ],
            resources: [
                "../../Tests/UnitTests/Checkpoints/*.json",
                "../../Tests/UnitTests/Resources/receipts/*.txt",
                "../../Tests/UnitTests/Paywalls/Components/JSON/*.json",
                "../../Tests/UnitTests/Ads/Events/__Snapshots__/AdEventsRequestTests/*.json",
                "../../Tests/UnitTests/Networking/Requests/__Snapshots__/DiagnosticsEventEncodingTests/*.json",
                .folderReference(path: "../../Tests/UnitTests/Networking/Responses/Fixtures")
            ],
            dependencies: [
                .revenueCat,
                .revenueCatUI,
                .nimble,
                .snapshotTesting,
                .ohHTTPStubsSwift
            ],
            metadata: .metadata(tags: ["RevenueCatTests"])
        ),

        .target(
            name: "ReceiptParserTests",
            destinations: .allPlatforms(macWithiPadDesign: false),
            product: .unitTests,
            bundleId: "com.revenuecat.ReceiptParserTests",
            deploymentTargets: .revenueCatInternal,
            infoPlist: .default,
            sources: [
                "../../Tests/ReceiptParserTests/**/*.swift"
            ],
            resources: [
                "../../Tests/UnitTests/Resources/receipts/**/*.txt"
            ],
            dependencies: [
                .receiptParser,
                .nimble
            ]
        ),

        // MARK: – Unit Tests Host App
        .target(
            name: "UnitTestsHostApp",
            destinations: .allPlatforms(macWithiPadDesign: true),
            product: .app,
            bundleId: "com.revenuecat.StoreKitUnitTestsHostApp",
            deploymentTargets: .revenueCatInternal,
            infoPlist: .file(path: "../../Tests/UnitTestsHostApp/Info.plist"),
            sources: [
                "../../Tests/UnitTestsHostApp/**/*.swift"
            ],
            resources: [
                "../../Tests/UnitTestsHostApp/Assets.xcassets",
                "../../Tests/StoreKitUnitTests/UnitTestsConfiguration.storekit"
            ],
            entitlements: .file(path: "../../Tests/UnitTestsHostApp/UnitTestsHostApp.entitlements"),
            dependencies: [],
            settings: .appTarget(including: [
                "CODE_SIGNING_ALLOWED": "YES",
                "CODE_SIGNING_REQUIRED": "YES",
                "CODE_SIGN_IDENTITY": "Apple Development"
            ].automaticCodeSigning(devTeam: .revenueCatTeamID)),
            metadata: .metadata(tags: ["RevenueCatTests"])
        ),

        // MARK: – StoreKit Unit Tests
        .target(
            name: "StoreKitUnitTests",
            destinations: .allPlatforms(macWithiPadDesign: true),
            product: .unitTests,
            bundleId: "com.revenuecat.StoreKitUnitTests",
            deploymentTargets: .revenueCatInternal,
            infoPlist: .default,
            sources: [
                "../../Tests/StoreKitUnitTests/**/*.swift",
                "../../Tests/UnitTests/TestHelpers/**/*.swift",
                "../../Tests/UnitTests/Misc/**/TestCase.swift",
                "../../Tests/UnitTests/Misc/**/CustomerInfo+TestExtensions.swift",
                "../../Tests/UnitTests/Misc/**/XCTestCase+Extensions.swift",
                "../../Tests/UnitTests/Mocks/**/*.swift",
                "../../Tests/UnitTests/Networking/Backend/BackendTestInitializers.swift"
            ],
            resources: [
                "../../Tests/StoreKitUnitTests/UnitTestsConfiguration.storekit"
            ],
            dependencies: [
                .revenueCat,
                .target(name: "UnitTestsHostApp"),
                .nimble,
                .ohHTTPStubsSwift,
                .snapshotTesting
            ],
            additionalFiles: [
                "../../Tests/StoreKitUnitTests/UnitTestsConfiguration.storekit"
            ],
            metadata: .metadata(tags: ["RevenueCatTests"])
        ),

        // MARK: – BackendIntegrationTests Host App
        .target(
            name: "BackendIntegrationTestsHostApp",
            destinations: .allPlatforms(macWithiPadDesign: true),
            product: .app,
            bundleId: "com.revenuecat.StoreKitTestApp",
            deploymentTargets: .multiplatform(
                iOS: "14.1",
                macOS: "10.15",
                tvOS: "14.1"
            ),
            infoPlist: .file(path: "../../Tests/UnitTestsHostApp/Info.plist"),
            sources: [
                "../../Tests/BackendIntegrationTestApp/**/*.swift"
            ],
            dependencies: [
             .storeKit
            ],
            metadata: .metadata(tags: ["RevenueCatTests"])
        ),

        .target(
            name: "BackendCustomEntitlementsIntegrationTests",
            destinations: .allPlatforms(macWithiPadDesign: true),
            product: .unitTests,
            bundleId: "com.revenuecat.BackendCustomEntitlementsIntegrationTests",
            deploymentTargets: .iOS("16.0"),
            infoPlist: .default,
            sources: [
                "../../Tests/BackendIntegrationTests/CustomEntitlementsComputationIntegrationTests.swift",
                "../../Tests/BackendIntegrationTests/BaseBackendIntegrationTests.swift",
                "../../Tests/BackendIntegrationTests/BaseStoreKitIntegrationTests.swift",
                "../../Tests/BackendIntegrationTests/MainThreadMonitor.swift",
                "../../Tests/BackendIntegrationTests/Constants.swift",
                // Only the helpers that are CustomEntitlementComputation-aware (conditional import).
                // The excluded helpers import `RevenueCat` directly and aren't used by these tests,
                // so compiling them here would link against the wrong module.
                .glob(
                    "../../Tests/BackendIntegrationTests/Helpers/**/*.swift",
                    excluding: [
                        "../../Tests/BackendIntegrationTests/Helpers/SK1ProductFetcher.swift",
                        "../../Tests/BackendIntegrationTests/Helpers/SK2ProductFetcher.swift",
                        "../../Tests/BackendIntegrationTests/Helpers/ObserverModeManager.swift",
                        "../../Tests/BackendIntegrationTests/Helpers/ExternalPurchasesManager.swift"
                    ]
                ),
                "../../Tests/UnitTests/Misc/**/TestCase.swift",
                "../../Tests/UnitTests/Mocks/MockSandboxEnvironmentDetector.swift",
                "../../Tests/UnitTests/TestHelpers/**/TestLogHandler.swift",
                "../../Tests/UnitTests/TestHelpers/**/CurrentTestCaseTracker.swift",
                "../../Tests/UnitTests/TestHelpers/**/AsyncTestHelpers.swift",
                "../../Tests/UnitTests/TestHelpers/**/OSVersionEquivalent.swift",
                "../../Tests/UnitTests/Misc/XCTestCase+Extensions.swift",
                "../../Tests/StoreKitUnitTests/TestHelpers/StoreKitTestHelpers.swift",
                "../../Tests/StoreKitUnitTests/TestHelpers/AvailabilityChecks.swift"
            ],
            resources: [
                "../../Tests/BackendIntegrationTests/RevenueCat_IntegrationPurchaseTesterConfiguration.storekit"
            ],
            dependencies: [
                .revenueCatCustomEntitlementComputation,
                .target(name: "BackendIntegrationTestsHostApp"),
                .nimble,
                .snapshotTesting,
                .storeKitTests
            ],
            settings: .settings(
                base: [
                    "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "$(inherited) ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION"
                ]
            ),
            metadata: .metadata(tags: ["RevenueCatTests"])
        ),

        .target(
            name: "BackendIntegrationTests",
            destinations: .allPlatforms(macWithiPadDesign: true),
            product: .unitTests,
            bundleId: "com.revenuecat.BackendIntegrationTests",
            deploymentTargets: .iOS("16.0"),
            infoPlist: .default,
            sources: [
                .glob(
                    "../../Tests/BackendIntegrationTests/**/*.swift",
                    excluding: [
                        "../../Tests/BackendIntegrationTests/CustomEntitlementsComputationIntegrationTests.swift"
                    ]
                ),
                "../../Tests/UnitTests/Mocks/MockSandboxEnvironmentDetector.swift",
                "../../Tests/UnitTests/Misc/**/TestCase.swift",
                "../../Tests/UnitTests/Misc/**/XCTestCase+Extensions.swift",
                "../../Tests/UnitTests/TestHelpers/**/*.swift",
                .glob(
                    "../../Tests/StoreKitUnitTests/TestHelpers/**/*.swift",
                    excluding: [
                        "../../Tests/StoreKitUnitTests/TestHelpers/StoreKitConfigTestCase+Extensions.swift"
                    ]
                )
            ],
            resources: [
                "../../Tests/BackendIntegrationTests/RevenueCat_IntegrationPurchaseTesterConfiguration.storekit"
            ],
            dependencies: [
                .revenueCat,
                .target(name: "BackendIntegrationTestsHostApp"),
                .nimble,
                .ohHTTPStubsSwift,
                .snapshotTesting,
                .storeKitTests
            ],
            additionalFiles: [
                "../../Tests/BackendIntegrationTests/RevenueCat_IntegrationPurchaseTesterConfiguration.storekit",
                "../../BackendIntegrationTests/**.xctestplan"
            ],
            metadata: .metadata(tags: ["RevenueCatTests"])
        ),

        // MARK: – RemoteConfigProductionTests
        // Lean real-backend health check for the remote config CDN blob path. No StoreKit,
        // so no host app: just RevenueCat + Nimble. Skips itself unless a live key is injected.
        .target(
            name: "RemoteConfigProductionTests",
            destinations: .iOS,
            product: .unitTests,
            bundleId: "com.revenuecat.RemoteConfigProductionTests",
            deploymentTargets: .iOS("16.0"),
            infoPlist: .default,
            sources: [
                "../../Tests/RemoteConfigProductionTests/**/*.swift",
                // Shared `TestCase` base (repo convention) and its helpers.
                "../../Tests/UnitTests/Misc/**/TestCase.swift",
                "../../Tests/UnitTests/Misc/XCTestCase+Extensions.swift",
                "../../Tests/UnitTests/TestHelpers/**/TestLogHandler.swift",
                "../../Tests/UnitTests/TestHelpers/**/CurrentTestCaseTracker.swift",
                "../../Tests/UnitTests/TestHelpers/**/AsyncTestHelpers.swift",
                "../../Tests/UnitTests/TestHelpers/**/OSVersionEquivalent.swift"
            ],
            dependencies: [
                .revenueCat,
                .nimble,
                .snapshotTesting
            ],
            metadata: .metadata(tags: ["RevenueCatTests"])
        ),

        .target(
            name: "PerformanceTests",
            destinations: .iOS,
            product: .unitTests,
            bundleId: "com.revenuecat.PerformanceTests",
            deploymentTargets: .iOS("15.0"),
            infoPlist: .extendingDefault(with: ["PerformanceXcodeBuild": "$(XCODE_PRODUCT_BUILD_VERSION)"]),
            sources: [
                "../../Tests/PerformanceTests/**/*.swift"
            ],
            resources: [
                "../../Tests/PerformanceTests/Fixtures/*.json"
            ],
            dependencies: [
                .revenueCat
            ],
            metadata: .metadata(tags: ["RevenueCatTests"])
        ),

        // MARK: – RevenueCatAdMobTests
        .target(
            name: "RevenueCatAdMobTests",
            destinations: .iOS,
            product: .unitTests,
            bundleId: "com.revenuecat.RevenueCatAdMobTests",
            deploymentTargets: .iOS("15.0"),
            infoPlist: .default,
            sources: [
                "../../AdapterSDKs/RevenueCatAdMob/Tests/RevenueCatAdMobTests/**/*.swift"
            ],
            dependencies: [
                .revenueCat,
                .revenueCatAdMob,
                .googleMobileAds,
                .nimble
            ],
            metadata: .metadata(tags: ["RevenueCatTests"])
        ),

        // MARK: – RevenueCatAdsTests
        .target(
            name: "RevenueCatAdsTests",
            destinations: .iOS,
            product: .unitTests,
            bundleId: "com.revenuecat.RevenueCatAdsTests",
            deploymentTargets: .iOS("15.0"),
            infoPlist: .default,
            sources: [
                "../../AdapterSDKs/RevenueCatAds/Tests/RevenueCatAdsTests/**/*.swift"
            ],
            dependencies: [
                .revenueCat,
                .revenueCatAds,
                .prebidMobile
            ],
            metadata: .metadata(tags: ["RevenueCatTests"])
        ),

        // MARK: – RevenueCatUITests
        .target(
            name: "RevenueCatUITests",
            destinations: .allRevenueCat,
            product: .unitTests,
            bundleId: "com.revenuecat.sampleapp.tests",
            deploymentTargets: .allRevenueCat,
            infoPlist: .default,
            sources: [
                "../../Tests/RevenueCatUITests/**/*.swift"
            ],
            resources: [
                "../../Tests/RevenueCatUITests/Resources/*.heic"
            ],
            dependencies: [
                .revenueCatUI,
                .nimble,
                .snapshotTesting,
                .ohHTTPStubsSwift
            ],
            metadata: .metadata(tags: ["RevenueCatTests"])
        ),

        .target(
            name: "PurchasesUIServiceIntegrationTests",
            destinations: .iOS,
            product: .unitTests,
            bundleId: "com.revenuecat.PurchasesUIServiceIntegrationTests",
            deploymentTargets: .iOS("15.0"),
            infoPlist: .default,
            sources: ["../../Tests/PurchasesUIServiceIntegrationTests/**/*.swift"],
            dependencies: [.revenueCat, .revenueCatUI],
            metadata: .metadata(tags: ["RevenueCatTests"])
        ),

        // MARK: – RevenueCatUIHostedTests
        // Tests that need a host app, e.g. to present modals, or for SwiftUI to receive appearance changes before
        // iOS 26. They always run in UnitTestsHostApp, so they're not part of the SPM RevenueCatUITests target.
        .target(
            name: "RevenueCatUIHostedTests",
            destinations: .iOS,
            product: .unitTests,
            bundleId: "com.revenuecat.RevenueCatUIHostedTests",
            deploymentTargets: .iOS("15.0"),
            infoPlist: .default,
            sources: [
                "../../Tests/RevenueCatUIHostedTests/**/*.swift",
                "../../Tests/RevenueCatUITests/Helpers/**/*.swift",
                "../../Tests/RevenueCatUITests/Mocks/**/*.swift"
            ],
            dependencies: [
                .revenueCatUI,
                .target(name: "UnitTestsHostApp"),
                .nimble,
                .snapshotTesting
            ],
            metadata: .metadata(tags: ["RevenueCatTests"])
        )

    ].addingXcodeDeploymentTargetOverrides(),
    schemes: [
        .scheme(
            name: "RevenueCatTests",
            shared: true,
            buildAction: .buildAction(targets: ["UnitTests"]),
            testAction: .testPlans([
                .relativeToRoot("Tests/TestPlans/CoreTests.xctestplan"),
                .relativeToRoot("Tests/TestPlans/UnitTests.xctestplan")
            ])
        ),

        .scheme(
            name: "BackendIntegrationTests",
            shared: true,
            buildAction: .buildAction(targets: ["BackendIntegrationTests"]),
            testAction: .testPlans([
                    .relativeToRoot("BackendIntegrationTests/BackendIntegrationTests-All-CI.xctestplan"),
                    .relativeToRoot("BackendIntegrationTests/BackendIntegrationTests-All.xctestplan"),
                    .relativeToRoot("BackendIntegrationTests/BackendIntegrationTests-SK1.xctestplan"),
                    .relativeToRoot("BackendIntegrationTests/BackendIntegrationTests-SK2.xctestplan"),
                    .relativeToRoot("BackendIntegrationTests/BackendIntegrationTests-Offline.xctestplan"),
                    .relativeToRoot("BackendIntegrationTests/BackendIntegrationTests-Other.xctestplan"),
                    .relativeToRoot("BackendIntegrationTests/BackendIntegrationTests-CustomEntitlements.xctestplan")
                ]
            ),
            runAction: .runAction(
                executable: "BackendIntegrationTestsHostApp",
                options: .options(
                    storeKitConfigurationPath: .relativeToRoot(
                        "Tests/BackendIntegrationTests/RevenueCat_IntegrationPurchaseTesterConfiguration.storekit"
                    )
                )
            ),
            archiveAction: .archiveAction(configuration: "Release"),
            profileAction: .profileAction(configuration: "Release"),
            analyzeAction: .analyzeAction(configuration: "Debug")
        ),

        .scheme(
            name: "PerformanceTests",
            shared: true,
            buildAction: .buildAction(targets: ["PerformanceTests"]),
            testAction: .targets(
                [.testableTarget(target: "PerformanceTests", parallelization: .disabled)],
                configuration: "Release",
                attachDebugger: false,
                options: .options(coverage: false)
            )
        ),

        .scheme(
            name: "ReceiptParserTests",
            shared: true,
            buildAction: .buildAction(targets: ["ReceiptParserTests"]),
            testAction: .targets([
                .testableTarget(target: .init(stringLiteral: "ReceiptParserTests"))
            ]),
            runAction: .runAction(configuration: "Debug")
        ),

        .scheme(
            name: "RevenueCatAdMobTests",
            shared: true,
            buildAction: .buildAction(targets: ["RevenueCatAdMobTests"]),
            testAction: .targets([
                .testableTarget(target: .init(stringLiteral: "RevenueCatAdMobTests"))
            ]),
            runAction: .runAction(configuration: "Debug")
        ),

        .scheme(
            name: "RevenueCatAdsTests",
            shared: true,
            buildAction: .buildAction(targets: ["RevenueCatAdsTests"]),
            testAction: .targets([
                .testableTarget(target: .init(stringLiteral: "RevenueCatAdsTests"))
            ]),
            runAction: .runAction(configuration: "Debug")
        ),

        .scheme(
            name: "RevenueCatUITests",
            shared: true,
            buildAction: .buildAction(targets: ["RevenueCatUITests"]),
            testAction: .testPlans([
                .relativeToRoot("Tests/RevenueCatUITests/TestPlans/CI-RevenueCatUI.xctestplan"),
                .relativeToRoot("Tests/RevenueCatUITests/TestPlans/CI-Snapshots.xctestplan"),
                .relativeToRoot("Tests/RevenueCatUITests/TestPlans/CI-V1-Snapshots.xctestplan")
            ]),
            runAction: .runAction(configuration: "Debug")
        ),

        .scheme(
            name: "RevenueCatUI-Stripped",
            shared: true,
            buildAction: .buildAction(targets: ["PurchasesUIServiceIntegrationTests"]),
            testAction: .targets(
                ["PurchasesUIServiceIntegrationTests"],
                configuration: "Release",
                attachDebugger: false,
                options: .options(coverage: false)
            )
        ),

        .scheme(
            name: "RevenueCatUIHostedTests",
            shared: true,
            buildAction: .buildAction(targets: ["RevenueCatUIHostedTests"]),
            testAction: .targets([
                .testableTarget(target: .init(stringLiteral: "RevenueCatUIHostedTests"))
            ]),
            runAction: .runAction(configuration: "Debug")
        )
    ]
)
