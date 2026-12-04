//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//

@_spi(InviteOnlyCheckpointsApi) @_spi(Internal) @testable import RevenueCatUI

@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class RecordingCheckpointListener: CheckpointListener {

    enum Event {
        case hit(CheckpointListenerEvent.CheckpointHit)
        case resolved(CheckpointListenerEvent.CheckpointResolved)
        case completed(CheckpointListenerEvent.CheckpointCompleted)
        case error(CheckpointListenerEvent.CheckpointError)

        var context: CheckpointContext {
            switch self {
            case let .hit(event): return event.checkpoint
            case let .resolved(event): return event.checkpoint
            case let .completed(event): return event.checkpoint
            case let .error(event): return event.checkpoint
            }
        }

        var kind: EventKind {
            switch self {
            case .hit: return .hit
            case let .resolved(event): return .resolved(event.outcome)
            case .completed: return .completed
            case .error: return .error
            }
        }
    }

    enum EventKind: Equatable {
        case hit
        case resolved(CheckpointListenerEvent.CheckpointResolved.Outcome)
        case completed
        case error
    }

    private(set) var events: [Event] = []
    var onHit: (() -> Void)?

    var eventKinds: [EventKind] { self.events.map(\.kind) }

    func onCheckpointHit(_ event: CheckpointListenerEvent.CheckpointHit) {
        self.events.append(.hit(event))
        self.onHit?()
    }

    func onCheckpointResolved(_ event: CheckpointListenerEvent.CheckpointResolved) {
        self.events.append(.resolved(event))
    }

    func onCheckpointCompleted(_ event: CheckpointListenerEvent.CheckpointCompleted) {
        self.events.append(.completed(event))
    }

    func onCheckpointError(_ event: CheckpointListenerEvent.CheckpointError) {
        self.events.append(.error(event))
    }

}
