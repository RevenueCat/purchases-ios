import Foundation
import ProjectDescription
import ProjectDescriptionHelpers

let project = Project(
    name: "ExternalPaywallFixture",
    organizationName: .revenueCatOrgName,
    packages: .projectPackages,
    settings: .appProject,
    targets: [
        .target(
            name: "ExternalPaywallFixture",
            destinations: [.iPhone, .iPad],
            product: .app,
            bundleId: "com.revenuecat.ExternalPaywallFixture",
            deploymentTargets: .iOS("17.0"),
            infoPlist: .extendingDefault(with: ["UILaunchScreen": .dictionary([:])]),
            sources: [
                "../../Tests/TestingApps/ExternalPaywallFixture/**/*.swift"
            ],
            resources: [
                "../../Tests/TestingApps/ExternalPaywallFixture/Resources/**"
            ],
            dependencies: [
                .revenueCat,
                .revenueCatUI
            ],
            settings: .appTarget(including: ([:] as SettingsDictionary).appendingTuistSwiftConditions())
        ),
        .target(
            name: "ExternalPaywallFixtureUITests",
            destinations: [.iPhone, .iPad],
            product: .uiTests,
            bundleId: "com.revenuecat.ExternalPaywallFixtureUITests",
            deploymentTargets: .iOS("17.0"),
            infoPlist: .default,
            sources: [
                "../../Tests/TestingApps/ExternalPaywallFixtureUITests/**/*.swift"
            ],
            dependencies: [
                .target(name: "ExternalPaywallFixture")
            ]
        )
    ],
    schemes: [
        .scheme(
            name: "ExternalPaywallFixtureUITests",
            shared: true,
            buildAction: .buildAction(targets: ["ExternalPaywallFixtureUITests"]),
            testAction: .targets(["ExternalPaywallFixtureUITests"]),
            runAction: .runAction(
                configuration: "Debug",
                executable: "ExternalPaywallFixture"
            )
        ),
        .scheme(
            name: "ExternalPaywallFixture",
            shared: true,
            buildAction: .buildAction(targets: ["ExternalPaywallFixture"]),
            runAction: .runAction(
                configuration: "Debug",
                executable: "ExternalPaywallFixture"
            )
        )
    ]
)
