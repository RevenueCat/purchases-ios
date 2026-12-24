//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PaywallDismissalCoordinatorTests.swift
//

#if os(iOS) && !targetEnvironment(macCatalyst)
import Foundation
@_spi(Experimental) @testable import RevenueCatUI
import XCTest

@MainActor
final class PaywallDismissalCoordinatorTests: TestCase {

    func testStageBeforeConfirmHandsOffOnce() {
        let id = UUID()
        let coordinator = PaywallDismissalCoordinator(presentationID: id)
        var recorded: [Bool] = []

        XCTAssertNil(coordinator.stage(for: id) { recorded.append($0) })
        XCTAssertNil(coordinator.stage(for: id) { _ in XCTFail("Duplicate staging replaced the first callback") })

        let ready = coordinator.confirm(for: id, presentation: .allowed)
        XCTAssertTrue(recorded.isEmpty)
        coordinator.reset(for: id)
        XCTAssertNil(coordinator.confirm(for: id, presentation: .suppressed))
        XCTAssertNil(coordinator.stage(for: id) { _ in XCTFail("Finished dismissal was staged again") })
        ready?()

        XCTAssertEqual(recorded, [true])
    }

    func testConfirmBeforeStagePreservesFirstPresentationDecision() {
        let id = UUID()
        let coordinator = PaywallDismissalCoordinator(presentationID: id)
        var recorded: [Bool] = []

        XCTAssertNil(coordinator.confirm(for: id, presentation: .suppressed))
        XCTAssertNil(coordinator.confirm(for: id, presentation: .allowed))

        let ready = coordinator.stage(for: id) { recorded.append($0) }
        XCTAssertTrue(recorded.isEmpty)
        ready?()

        XCTAssertEqual(recorded, [false])
    }

    func testResetClearsEitherWaitingState() {
        let id = UUID()
        let coordinator = PaywallDismissalCoordinator(presentationID: id)
        var recorded: [Bool] = []

        XCTAssertNil(coordinator.stage(for: id) { _ in XCTFail("Cancelled work ran") })
        coordinator.reset(for: id)
        XCTAssertNil(coordinator.confirm(for: id, presentation: .suppressed))
        coordinator.reset(for: id)
        XCTAssertNil(coordinator.stage(for: id) { recorded.append($0) })
        let ready = coordinator.confirm(for: id, presentation: .allowed)
        ready?()

        XCTAssertEqual(recorded, [true])
    }

    func testDiscardFinishesPresentationUntilNextPresentationBegins() {
        let id = UUID()
        let coordinator = PaywallDismissalCoordinator(presentationID: id)
        var recorded: [Bool] = []

        XCTAssertNil(coordinator.stage(for: id) { _ in XCTFail("Discarded work ran") })
        coordinator.discard(for: id)
        coordinator.reset(for: id)
        XCTAssertNil(coordinator.stage(for: id) { _ in XCTFail("Discarded dismissal was staged again") })
        XCTAssertNil(coordinator.confirm(for: id, presentation: .allowed))

        let nextID = UUID()
        coordinator.beginPresentation(nextID)
        XCTAssertNil(coordinator.stage(for: nextID) { recorded.append($0) })
        let ready = coordinator.confirm(for: nextID, presentation: .allowed)
        ready?()

        XCTAssertEqual(recorded, [true])
    }

    func testPreviousPresentationCallbacksDoNotAffectCurrentWork() {
        let oldID = UUID()
        let currentID = UUID()
        let coordinator = PaywallDismissalCoordinator(presentationID: oldID)
        var recorded: [Bool] = []

        XCTAssertNil(coordinator.confirm(for: oldID, presentation: .allowed))
        coordinator.beginPresentation(currentID)
        XCTAssertNil(coordinator.stage(for: oldID) { _ in XCTFail("Stale work ran") })
        XCTAssertNil(coordinator.stage(for: currentID) { recorded.append($0) })
        XCTAssertNil(coordinator.confirm(for: oldID, presentation: .allowed))
        coordinator.reset(for: oldID)
        coordinator.discard(for: oldID)
        let ready = coordinator.confirm(for: currentID, presentation: .suppressed)
        ready?()

        XCTAssertEqual(recorded, [false])
    }

}
#endif
