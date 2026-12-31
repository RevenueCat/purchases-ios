import Foundation
import ProjectDescription
import ProjectDescriptionHelpers

let fileManager = FileManager.default
let projectDir = URL(fileURLWithPath: #file).deletingLastPathComponent()
let repoRoot = projectDir.deletingLastPathComponent().deletingLastPathComponent()
let paywallsTesterDir = repoRoot
    .appendingPathComponent("Tests/TestingApps/PaywallsTester/PaywallsTester")

// Update Local.xcconfig with custom API key if TUIST_RC_API_KEY is set
if let apiKey = Environment.rcApiKey {
    let localXcconfig = repoRoot.appendingPathComponent("Local.xcconfig")

    // Local.xcconfig is gitignored, so it doesn't exist on a fresh checkout. Create an empty
    // one first so the key isn't silently dropped when TUIST_RC_API_KEY is set.
    if !fileManager.fileExists(atPath: localXcconfig.path) {
        try? "".write(to: localXcconfig, atomically: true, encoding: .utf8)
    }

    if fileManager.fileExists(atPath: localXcconfig.path),
       var contents = try? String(contentsOf: localXcconfig, encoding: .utf8) {
        // Replace existing API key or add new one
        let pattern = #"REVENUECAT_API_KEY\s*=\s*\S+"#
        if let range = contents.range(of: pattern, options: .regularExpression) {
            contents.replaceSubrange(range, with: "REVENUECAT_API_KEY = \(apiKey)")
        } else {
            contents += "\nREVENUECAT_API_KEY = \(apiKey)\n"
        }
        try? contents.write(to: localXcconfig, atomically: true, encoding: .utf8)
    }
}

// Copy custom StoreKit config to project directory if TUIST_SK_CONFIG_PATH is set
let hasCustomStoreKit = Environment.storekitConfigPath != nil
if let customPath = Environment.storekitConfigPath {
    let sourceURL = URL(fileURLWithPath: customPath)
    let destURL = paywallsTesterDir.appendingPathComponent("PaywallsTester.storekit")

    // Copy the file to the project directory
    try? fileManager.removeItem(at: destURL)
    try? fileManager.copyItem(at: sourceURL, to: destURL)
}

let allDestinations: Destinations = [
    .iPhone,
    .iPad,
    .mac,
    .macWithiPadDesign,
    .macCatalyst,
    .appleWatch,
    .appleTv,
    .appleVision,
    .appleVisionWithiPadDesign
]

let allDeploymentTargets: DeploymentTargets = .multiplatform(
    iOS: "15.0",
    macOS: "12.0",
    watchOS: "10.0",
    visionOS: "1.3"
)

// Use custom StoreKit config if TUIST_SK_CONFIG_PATH is set, otherwise use default
let storeKitConfigPath: Path = if Environment.storekitConfigPath != nil {
    // Reference the copied file in the project directory
    "../../Tests/TestingApps/PaywallsTester/PaywallsTester/PaywallsTester.storekit"
} else {
    "../../Tests/TestingApps/PaywallsTester/PaywallsTester/Products.storekit"
}

let schemes: [Scheme] = [
    .scheme(
        name: "PaywallsTester - SK Config",
        shared: true,
        buildAction: .buildAction(targets: ["PaywallsTester"]),
        runAction: .runAction(
            configuration: "Debug",
            executable: "PaywallsTester",
            arguments: .appendingTuistLaunchArguments(),
            options: .options(
                storeKitConfigurationPath: storeKitConfigPath
            )
        )
    ),
    .scheme(
        name: "PaywallsTester - Live Config",
        shared: true,
        buildAction: .buildAction(targets: ["PaywallsTester"]),
        testAction: Environment.includeTestDependencies ? .targets(["PaywallsTesterTests"]) : nil,
        runAction: .runAction(
            configuration: "Debug",
            executable: "PaywallsTester"
        )
    ),
    .scheme(
        name: "PaywallsTester - LocalKhepri",
        shared: true,
        buildAction: .buildAction(targets: ["PaywallsTester"]),
        runAction: .runAction(
            configuration: "Debug",
            executable: "PaywallsTester",
            options: .options(
                storeKitConfigurationPath:
                    "../../Tests/TestingApps/PaywallsTester/PaywallsTester/LocalKhepri.storekit"
            )
        )
    ),
    .scheme(
        name: "PaywallsTester - macOS Focus Regression",
        shared: true,
        buildAction: .buildAction(targets: ["PaywallsTesterMacOSUITests"]),
        testAction: .targets(["PaywallsTesterMacOSUITests"]),
        runAction: .runAction(
            configuration: "Debug",
            executable: "PaywallsTester",
            arguments: .arguments(
                launchArguments: [
                    .launchArgument(
                        name: "-MacOSPurchaseFocusRegression",
                        isEnabled: true
                    )
                ]
            )
        )
    ),
    // hack to avoid having `PaywallsTester` visible in the scheme list (hidden: true)
    .scheme(
        name: "PaywallsTester",
        shared: false,
        hidden: true,
        buildAction: .buildAction(targets: ["PaywallsTester"]),
        runAction: .runAction(
            configuration: "Debug",
            executable: "PaywallsTester",
            options: .options(
                storeKitConfigurationPath: storeKitConfigPath
            )
        )
    )
]

// Build additional files list (include custom StoreKit config if present)
var additionalFiles: [FileElement] = []
if hasCustomStoreKit {
    additionalFiles.append("../../Tests/TestingApps/PaywallsTester/PaywallsTester/PaywallsTester.storekit")
}

let previewPackages: [Package] = Environment.includeTestDependencies ? [
    .package(url: "https://github.com/EmergeTools/SnapshotPreviews", .exact("0.10.24"))
] : []

let previewTests: [Target] = Environment.includeTestDependencies ? [
    .target(
        name: "PaywallsTesterTests",
        destinations: .iOS,
        product: .unitTests,
        bundleId: "com.revenuecat.PaywallsTesterTests",
        deploymentTargets: .iOS("15.0"),
        infoPlist: .default,
        sources: ["../../Tests/TestingApps/PaywallsTester/PaywallsTesterTests/**/*.swift"],
        dependencies: [
            .target(name: "PaywallsTester"),
            .package(product: "SnapshottingTests", type: .runtime)
        ]
    )
] : []

let project = Project(
    name: "PaywallsTester",
    organizationName: .revenueCatOrgName,
    packages: .projectPackages + previewPackages,
    settings: .appProject,
    targets: [
        .target(
            name: "PaywallsTester",
            destinations: allDestinations,
            product: .app,
            bundleId: Environment.paywallsTesterBundleId,
            deploymentTargets: allDeploymentTargets,
            infoPlist: "../../Tests/TestingApps/PaywallsTester/PaywallsTester/Info.plist",
            sources: [
                "../../Tests/TestingApps/PaywallsTester/PaywallsTester/**/*.swift"
            ],
            resources: [
                "../../Tests/TestingApps/PaywallsTester/PaywallsTester/**/*.xcassets",
                "../../Tests/TestingApps/PaywallsTester/PaywallsTester/*.lproj/*.strings"
            ],
            entitlements: .file(
                path: "../../Tests/TestingApps/PaywallsTester/PaywallsTester/PaywallsTester.entitlements"
            ),
            dependencies: [
                .revenueCat,
                .revenueCatUI,
                .storeKit
            ],
            settings: .appTarget(including: ([
                "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
                "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor"
            ] as SettingsDictionary).appendingTuistSwiftConditions())
        ),
        .target(
            name: "PaywallsTesterMacOSUITests",
            destinations: [.mac],
            product: .uiTests,
            bundleId: "com.revenuecat.PaywallsTesterMacOSUITests",
            deploymentTargets: .multiplatform(macOS: "12.0"),
            infoPlist: .default,
            sources: [
                "../../Tests/TestingApps/PaywallsTester/PaywallsTesterMacOSUITests/**/*.swift"
            ],
            dependencies: [
                .target(name: "PaywallsTester")
            ]
        )
    ] + previewTests,
    schemes: schemes,
    additionalFiles: additionalFiles
)
