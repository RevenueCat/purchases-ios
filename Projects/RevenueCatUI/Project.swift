import ProjectDescription
import ProjectDescriptionHelpers

let project = Project(
    name: "RevenueCatUI",
    organizationName: .revenueCatOrgName,
    options: .options(disableBundleAccessors: true, disableSynthesizedResourceAccessors: true),
    packages: .projectPackages,
    settings: .framework,
    targets: [
        .target(
            name: "RevenueCatUI",
            destinations: .allRevenueCat,
            product: .framework,
            bundleId: "com.revenuecat.RevenueCatUI",
            deploymentTargets: .allRevenueCat,
            infoPlist: .default,
            sources: [
                "../../RevenueCatUI/**/*.swift"
            ],
            resources: [
                "../../RevenueCatUI/Resources/*.lproj/*.strings",
                "../../RevenueCatUI/Resources/icons.xcassets",
                "../../RevenueCatUI/Resources/Media.xcassets"
            ],
            dependencies: [
                .revenueCat
            ],
            settings: .settings(
                base: ([:] as SettingsDictionary).appendingTuistSwiftConditions()
            )
        )
    ].addingXcodeDeploymentTargetOverrides(),
    schemes: [
        .scheme(
            name: "RevenueCatUI",
            shared: true,
            buildAction: .buildAction(targets: ["RevenueCatUI"]),
            runAction: .runAction(configuration: "Debug"),
            archiveAction: .archiveAction(configuration: "Release"),
            profileAction: .profileAction(configuration: "Release"),
            analyzeAction: .analyzeAction(configuration: "Debug")
        )
    ]
)
