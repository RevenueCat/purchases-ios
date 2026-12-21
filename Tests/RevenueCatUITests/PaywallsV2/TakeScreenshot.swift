//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  TakeScreenshot.swift
//
//  Created by Josh Holtz on 5/28/25.

import CoreGraphics
import Nimble
@_spi(Internal) @testable import RevenueCat
@testable import RevenueCatUI
import SnapshotTesting
import SwiftUI
import XCTest

#if !os(watchOS)

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
class TakeScreenshotTests: BaseSnapshotTest {

    func testPaywallValidationScreenshots() throws {
        let bundle = Bundle(for: Self.self)

        guard let resourcesFolderURL = bundle.url(
            forResource: "paywall-preview-resources", withExtension: nil
        ) else {
            XCTFail("Could not locate paywall-preview-resources")
            return
        }

        let baseResourcesURL = resourcesFolderURL
            .appendingPathComponent("resources")

        let loader = try self.loadPaywalls(at: baseResourcesURL)
        let offerings = self.validatedPaywalls(in: loader.allOfferings)

        var renderedCount = 0
        for offering in offerings {
            let offeringId = offering.id
            let view = Self.createPaywall(offering: offering)
                .frame(width: 450, height: 1000)
            self.snapshotAndSave(view: view,
                                 size: CGSize(width: 450, height: 1000),
                                 filename: "\(offeringId)__END.png",
                                 template: offeringId)
            renderedCount += 1
        }

        XCTAssertGreaterThan(renderedCount, 0, "Expected at least one paywall screenshot to be rendered")
        XCTAssertEqual(
            renderedCount,
            loader.expectedPaywallCount,
            """
            Rendered \(renderedCount) paywalls, but paywall-preview-resources \
            contains \(loader.expectedPaywallCount)
            """
        )

    }

    private func loadPaywalls(at url: URL) throws -> PaywallPreviewResourcesLoader {
        try PaywallPreviewResourcesLoader(baseResourcesURL: url) { offering, error in
            XCTFail("Failed to decode offering \(offering): \(error)")
        }
    }

    // A fallback screen can produce a valid PNG. Fail the test for that offering but keep
    // the other screenshots as diagnostic attachments in the failed test result.
    private func validatedPaywalls(in offerings: [Offering]) -> [Offering] {
        let handler = PurchaseHandler.mock()
        return offerings.filter { offering in
            guard let components = offering.internalPaywallComponents else { return false }
            let data = components.data
            if let errors = data.errorInfo, !errors.isEmpty {
                XCTFail("Paywall \(offering.id) decoded with errors: \(errors)")
                return false
            }

            let state = PaywallsV2View.createPaywallState(
                componentsConfig: data.componentsConfig.base,
                componentsLocalizations: data.componentsLocalizations,
                componentsVideoLocalizations: data.componentsVideoLocalizations,
                preferredLocales: handler.preferredLocales,
                defaultLocale: data.defaultLocale,
                uiConfigProvider: UIConfigProvider(
                    uiConfig: components.uiConfig,
                    automaticallyScaleFontSize: data.automaticallyScaleFontSize
                ),
                offering: offering,
                introEligibilityChecker: Self.eligibleChecker,
                showZeroDecimalPlacePrices: false,
                colorScheme: .light
            )
            if case .failure(let error) = state {
                XCTFail("Paywall \(offering.id) would render the fallback paywall: \(error)")
                return false
            }
            return true
        }
    }

    func clearContentsOfDirectory(at url: URL) throws {
        let fileManager = FileManager.default
        let contents = try fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)

        for item in contents {
            try fileManager.removeItem(at: item)
        }
    }

    func snapshotAndSave<V: View>(view: V, size: CGSize, filename: String, template: String) {
        let image = view.asImage(wait: 1).resized(toWidth: size.width)

        // Save PNG data
        if let pngData = image.pngData() {
            // 📎 Attach to test
            let attachment = XCTAttachment(data: pngData, uniformTypeIdentifier: "public.png")
            attachment.name = filename
            attachment.userInfo = ["template": template]
            attachment.lifetime = .keepAlways
            self.add(attachment)
        } else {
            XCTFail("Failed to generate PNG data from image for \(filename)")
        }
    }

}

#if os(iOS) && !targetEnvironment(macCatalyst)
private struct RenderProfiles: Decodable {

    let version: Int
    let platforms: [String: [String: [String]]]

}

private struct DeviceProfiles: Decodable {

    struct Viewport: Decodable {
        let width: CGFloat
        let height: CGFloat
    }

    struct Insets: Decodable {
        let top: CGFloat
        let right: CGFloat
        let bottom: CGFloat
        let left: CGFloat
    }

    struct Profile: Decodable {
        let iosHost: String?
        let viewport: Viewport
        let safeArea: Insets
    }

    let version: Int
    let profiles: [String: Profile]

}

@available(iOS 15.0, *)
extension TakeScreenshotTests {

    func testPaywallDeviceProfiles() throws {
        let folder = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "paywall-preview-resources",
                                                              withExtension: nil))
        let resources = folder.appendingPathComponent("resources")
        let decoder = JSONDecoder()
        let deviceData = try Data(contentsOf: resources.appendingPathComponent("device-profiles.json"))
        let devices = try decoder.decode(DeviceProfiles.self, from: deviceData)
        XCTAssertEqual(devices.version, 1)
        let renderData = try Data(contentsOf: resources.appendingPathComponent("render-profiles.json"))
        let renders = try decoder.decode(RenderProfiles.self, from: renderData)
        XCTAssertEqual(renders.version, 1)
        let requests = try XCTUnwrap(renders.platforms["ios"])
        let loader = try self.loadPaywalls(at: resources)
        let offerings = self.validatedPaywalls(in: loader.allOfferings.filter { requests[$0.identifier] != nil })
        let host = ProcessInfo.processInfo.environment["PAYWALL_PROFILE_HOST"]
        var renderedCount = 0
        for (identifier, names) in requests {
            guard let offering = offerings.first(where: { $0.identifier == identifier }) else {
                XCTFail("Missing or invalid paywall for device profiles: \(identifier)")
                continue
            }
            XCTAssertFalse(names.isEmpty)
            XCTAssertEqual(names.count, Set(names).count)
            for name in names {
                let profile = try XCTUnwrap(devices.profiles[name], name)
                let requiredHost = try XCTUnwrap(profile.iosHost, name)
                if let host = host, requiredHost != host { continue }
                try self.capture(offering, profile: profile, name: name)
                renderedCount += 1
            }
        }
        XCTAssertGreaterThan(renderedCount, 0, "No profiles for this simulator")
    }

    private func capture(_ offering: Offering, profile: DeviceProfiles.Profile, name: String) throws {
        let size = CGSize(width: profile.viewport.width, height: profile.viewport.height)
        let area = profile.safeArea
        let insets = UIEdgeInsets(top: area.top, left: area.left, bottom: area.bottom, right: area.right)
        let controller = UIHostingController(rootView: Self.createPaywall(offering: offering))
        // The host simulator can update its own bars after appearance. Keep the child
        // inside the host's safe rectangle and inject only the profile's insets.
        let margin: CGFloat = 128
        // Keep x at zero so a Duo simulator reports its division at the physical hinge.
        let frame = CGRect(origin: CGPoint(x: 0, y: margin), size: size)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: size.width + margin, height: size.height + 2 * margin))
        let container = UIViewController()
        window.overrideUserInterfaceStyle = .light
        window.backgroundColor = .white
        window.rootViewController = container
        container.addChild(controller)
        controller.view.frame = frame
        controller.additionalSafeAreaInsets = insets
        container.view.addSubview(controller.view)
        controller.didMove(toParent: container)
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()

        // A first paint can precede the width rule and footer remeasurement.
        let deadline = Date().addingTimeInterval(5)
        var lastFrame: Data?
        var stableFrames = 0
        repeat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            let frame = controller.view.asImage().resized(toWidth: size.width)
            let png = try XCTUnwrap(frame.pngData())
            stableFrames = png == lastFrame ? stableFrames + 1 : 0
            lastFrame = png
        } while stableFrames < 2 && Date() < deadline
        XCTAssertEqual(stableFrames, 2, name)
        XCTAssertEqual(controller.view.bounds.size, size, name)
        XCTAssertEqual(controller.view.safeAreaInsets, insets, name)
        let attachment = XCTAttachment(data: try XCTUnwrap(lastFrame), uniformTypeIdentifier: "public.png")
        attachment.name = "\(offering.identifier)--\(name).png"
        attachment.lifetime = .keepAlways
        self.add(attachment)
    }

}
#endif

extension PlatformImage {
    func resized(toWidth width: CGFloat) -> PlatformImage {
        #if canImport(UIKit)

        let scale = width / self.size.width
        let height = self.size.height * scale
        let newSize = CGSize(width: width, height: height)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1  // Force actual pixel size
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)

        return renderer.image { _ in
            self.draw(in: CGRect(origin: .zero, size: newSize))
        }

        #elseif canImport(AppKit)

        let scale = width / self.size.width
        let height = self.size.height * scale
        let newSize = NSSize(width: width, height: height)

        let newImage = NSImage(size: newSize)
        newImage.lockFocus()
        defer { newImage.unlockFocus() }

        // Draw the image into the new size
        self.draw(in: NSRect(origin: .zero, size: newSize),
                  from: NSRect(origin: .zero, size: self.size),
                  operation: .copy,
                  fraction: 1.0)

        return newImage
        #endif
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension View {

  func asImage(wait duration: TimeInterval = 0.1) -> PlatformImage {

    #if canImport(UIKit)

    let controller = UIHostingController(rootView: self.ignoresSafeArea())
    let view = controller.view
    let targetSize = controller.view.intrinsicContentSize
    let bounds = CGRect(origin: .zero, size: targetSize)

    let window = UIWindow(frame: bounds)

    window.rootViewController = controller
    window.makeKeyAndVisible()

    view?.bounds = bounds
    view?.backgroundColor = .clear

    // 💡 Wait for SwiftUI rendering to complete
    RunLoop.main.run(until: Date().addingTimeInterval(duration))

    let image = controller.view.asImage()

    return image

    #elseif canImport(AppKit)

    let controller = NSHostingController(rootView: self)
    let view = controller.view
    let targetSize = controller.view.intrinsicContentSize
    let bounds = CGRect(origin: .zero, size: targetSize)

    view.frame.size = view.fittingSize

    let window = NSWindow(contentViewController: controller)
    window.setContentSize(view.fittingSize)
    window.makeKeyAndOrderFront(nil)
    view.bounds = bounds

    // 💡 Wait for SwiftUI rendering to complete
    RunLoop.main.run(until: Date().addingTimeInterval(duration))

    let image = controller.view.asImage()

    window.close()

    return image

    #endif
  }
}

#if canImport(UIKit)

extension UIView {
  func asImage() -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.preferredRange = .standard // Ensures 8-bit sRGB, even on Mac Catalyst where the default is Generic RGB

    let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
    return renderer.image { _ in
        drawHierarchy(in: bounds, afterScreenUpdates: true)
    }
  }
}

#elseif canImport(AppKit)

extension NSView {
    func asImage() -> NSImage {
        let rep = bitmapImageRepForCachingDisplay(in: bounds)!
        cacheDisplay(in: bounds, to: rep)

        let image = NSImage(size: bounds.size)
        image.addRepresentation(rep)
        return image
    }
}

#endif

#endif
