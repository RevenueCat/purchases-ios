//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PaywallDismissalCoordinator.swift
//

#if os(iOS) && !targetEnvironment(macCatalyst)
import Foundation

/// Pairs dismissal work with host confirmation once per paywall presentation.
@MainActor
final class PaywallDismissalCoordinator {

    typealias DismissalWork = @MainActor (Bool) -> Void
    typealias ReadyWork = @MainActor () -> Void

    enum PresentationDecision {
        case allowed
        case suppressed
    }

    private enum State {
        case idle
        case staged(DismissalWork)
        case confirmed(PresentationDecision)
        case finished
    }

    private var presentationID: UUID
    private var state: State = .idle

    init(presentationID: UUID) {
        self.presentationID = presentationID
    }

    func beginPresentation(_ presentationID: UUID) {
        self.presentationID = presentationID
        self.state = .idle
    }

    func stage(for presentationID: UUID, _ work: @escaping DismissalWork) -> ReadyWork? {
        guard presentationID == self.presentationID else { return nil }

        switch self.state {
        case .idle:
            self.state = .staged(work)
            return nil
        case let .confirmed(decision):
            return self.finish(work, presentation: decision)
        case .staged, .finished:
            return nil
        }
    }

    func confirm(for presentationID: UUID, presentation: PresentationDecision) -> ReadyWork? {
        guard presentationID == self.presentationID else { return nil }

        switch self.state {
        case .idle:
            self.state = .confirmed(presentation)
            return nil
        case let .staged(work):
            return self.finish(work, presentation: presentation)
        case .confirmed, .finished:
            return nil
        }
    }

    func reset(for presentationID: UUID) {
        guard presentationID == self.presentationID else { return }
        if case .finished = self.state { return }
        self.state = .idle
    }

    func discard(for presentationID: UUID) {
        guard presentationID == self.presentationID else { return }
        self.state = .finished
    }

    private func finish(_ work: @escaping DismissalWork, presentation: PresentationDecision) -> ReadyWork {
        self.state = .finished
        return { work(presentation == .allowed) }
    }

}
#endif
