//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  TaskObservation.swift
//
//  Created by Rick van der Linden.

protocol Closable {

    func close()

}

/// Lets an owner stop observation synchronously, even if the listener is still starting up.
final class TaskObservation: Closable, Sendable {

    private enum State {
        case idle
        case listening(Task<Void, Never>)
        case stopped

        var task: Task<Void, Never>? {
            guard case let .listening(task) = self else { return nil }
            return task
        }
    }

    private let state = Atomic<State>(.idle)

    var task: Task<Void, Never>? { self.state.value.task }

    func start(_ makeTask: () -> Task<Void, Never>) {
        let previous = self.state.modify { state -> Task<Void, Never>? in
            if case .stopped = state { return nil }

            let previous = state.task
            state = .listening(makeTask())
            return previous
        }
        previous?.cancel()
    }

    func close() {
        self.state.getAndSet(.stopped).task?.cancel()
    }

    deinit {
        self.close()
    }

}
