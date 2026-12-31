//
// Created by Andrés Boedo on 8/5/20.
// Copyright (c) 2020 Purchases. All rights reserved.
//

import Foundation
import XCTest

@testable import RevenueCat

class MockOperationDispatcher: OperationDispatcher {

    var invokedDispatchOnMainThread = false
    var invokedDispatchOnMainThreadCount = 0
    var shouldInvokeDispatchOnMainThreadBlock = true
    var forwardToOriginalDispatchOnMainThread = false

    override func dispatchOnMainThread(_ block: @escaping @Sendable () -> Void) {
        self.invokedDispatchOnMainThread = true
        self.invokedDispatchOnMainThreadCount += 1

        if self.forwardToOriginalDispatchOnMainThread {
            super.dispatchOnMainThread(block)
        } else if self.shouldInvokeDispatchOnMainThreadBlock {
            block()
        }
    }

    var invokedDispatchAsyncOnMainThread = false
    var invokedDispatchAsyncOnMainThreadCount = 0
    var pendingMainActorDispatches: Atomic<Int> = .init(0)
    var shouldHoldDispatchOnMainActorBlocks = false
    let heldMainActorBlocks: Atomic<[@MainActor @Sendable () -> Void]> = .init([])

    override func dispatchAsyncOnMainThread(_ block: @escaping @Sendable () -> Void) {
        self.invokedDispatchAsyncOnMainThread = true
        self.invokedDispatchAsyncOnMainThreadCount += 1

        super.dispatchAsyncOnMainThread(block)
    }

    override func dispatchOnMainActor(_ block: @escaping @Sendable @MainActor () -> Void) {
        let invoke: @Sendable @MainActor () -> Void = { [atomic = self.pendingMainActorDispatches] in
            block()
            atomic.modify { $0 -= 1 }
        }

        self.invokedDispatchOnMainThread = true
        self.invokedDispatchOnMainThreadCount += 1
        self.pendingMainActorDispatches.modify { $0 += 1 }

        if self.shouldHoldDispatchOnMainActorBlocks {
            self.heldMainActorBlocks.modify { $0.append(invoke) }
            return
        }

        if self.forwardToOriginalDispatchOnMainThread {
            super.dispatchOnMainActor(invoke)
        } else {
            OperationDispatcher.dispatchOnMainActor(invoke)
        }
    }

    @MainActor
    func performHeldMainActorBlocks() {
        let blocks = self.heldMainActorBlocks.modify { blocks in
            let pending = blocks
            blocks.removeAll()
            return pending
        }
        blocks.forEach { $0() }
    }

    /// Run nested dispatches in batches, then resume normal dispatching.
    @MainActor
    func drainHeldMainActorBlocks(file: StaticString = #filePath, line: UInt = #line) {
        defer { self.shouldHoldDispatchOnMainActorBlocks = false }

        // Bound the drain so a callback that keeps rescheduling itself fails the test instead of hanging.
        let maxBatches = 10
        for _ in 0..<maxBatches {
            guard !self.heldMainActorBlocks.value.isEmpty else { return }
            self.performHeldMainActorBlocks()
        }

        XCTAssertTrue(self.heldMainActorBlocks.value.isEmpty,
                      "Main actor callbacks still pending after \(maxBatches) batches", file: file, line: line)
    }

    var invokedDispatchOnWorkerThread = false
    var invokedDispatchOnWorkerThreadCount = 0
    var shouldInvokeDispatchOnWorkerThreadBlock = true
    var forwardToOriginalDispatchOnWorkerThread = false
    var invokedDispatchOnWorkerThreadDelayParam: JitterableDelay?
    private let workerThreadDelayParams: Atomic<[JitterableDelay?]> = .init([])
    var invokedDispatchOnWorkerThreadDelayParams: [JitterableDelay?] {
        return self.workerThreadDelayParams.value
    }
    /// Keeps blocks in `heldWorkerThreadBlocks` instead of invoking them, like a queue waiting on a delay.
    var shouldHoldDispatchOnWorkerThreadBlocks = false
    private(set) var heldWorkerThreadBlocks: [@Sendable () -> Void] = []

    override func dispatchOnWorkerThread(jitterableDelay delay: JitterableDelay = .none,
                                         block: @escaping @Sendable () -> Void) {
        self.invokedDispatchOnWorkerThreadDelayParam = delay
        self.workerThreadDelayParams.modify { $0.append(delay) }
        self.invokedDispatchOnWorkerThread = true
        self.invokedDispatchOnWorkerThreadCount += 1
        if self.forwardToOriginalDispatchOnWorkerThread {
            super.dispatchOnWorkerThread(jitterableDelay: delay, block: block)
            return
        }
        if self.shouldHoldDispatchOnWorkerThreadBlocks {
            self.heldWorkerThreadBlocks.append(block)
        } else if self.shouldInvokeDispatchOnWorkerThreadBlock {
            block()
        }
    }

    func performHeldWorkerThreadBlocks() {
        let blocks = self.heldWorkerThreadBlocks
        self.heldWorkerThreadBlocks.removeAll()
        blocks.forEach { $0() }
    }

    var invokedDispatchAsyncOnWorkerThread = false
    var invokedDispatchAsyncOnWorkerThreadCount = 0
    var invokedDispatchAsyncOnWorkerThreadDelayParam: JitterableDelay?
    var onAsyncWorkerBlockQueued: (@Sendable () -> Void)?
    private(set) var dispatchedAsyncWorkerThreadBlocks: [@Sendable () async -> Void] = []

    @discardableResult
    override func dispatchOnWorkerThread(
        jitterableDelay delay: JitterableDelay = .none,
        priority: TaskPriority = .background,
        block: @escaping @Sendable () async -> Void
    ) -> Task<Void, Never> {
        self.invokedDispatchAsyncOnWorkerThreadDelayParam = delay
        self.invokedDispatchAsyncOnWorkerThread = true
        self.invokedDispatchAsyncOnWorkerThreadCount += 1
        if self.forwardToOriginalDispatchOnWorkerThread {
            return super.dispatchOnWorkerThread(jitterableDelay: delay, priority: priority, block: block)
        }

        self.dispatchedAsyncWorkerThreadBlocks.append(block)
        self.onAsyncWorkerBlockQueued?()

        if self.shouldInvokeDispatchOnWorkerThreadBlock {
            // We want to wait for the async task to finish before leaving this function
            // Use a dispatch group to wait for the async task to finish    
            let dispatchGroup = DispatchGroup()
            dispatchGroup.enter()

            // Execute the async task on a background queue to avoid blocking
            DispatchQueue.global(qos: .userInitiated).async {
                Task(priority: priority) {
                    await block()
                    dispatchGroup.leave()
                }
            }

            // Ensure we wait for the async task to finish
            // and fail if it takes too long
            let result = dispatchGroup.wait(timeout: .now() + .seconds(10))
            if result == .timedOut {
                XCTFail("Dispatch on worker thread timed out")
            }
        }
        // Work above either completed synchronously or is held for explicit invocation by the test.
        return Task {}
    }

    func invokeAllDispatchedAsyncWorkerThreadBlocks() async {
        while !self.dispatchedAsyncWorkerThreadBlocks.isEmpty {
            let block = self.dispatchedAsyncWorkerThreadBlocks.removeFirst()
            await block()
        }
    }

    func invokeDispatchedAsyncWorkerThreadBlock(at index: Int) async {
        let block = self.dispatchedAsyncWorkerThreadBlocks.remove(at: index)
        await block()
    }

    var invokedDispatchOnWorkerThreadWithTimeInterval = false
    var invokedDispatchOnWorkerThreadWithTimeIntervalCount = 0
    var shouldInvokeDispatchOnWorkerThreadBlockWithTimeInterval = true
    var forwardToOriginalDispatchOnWorkerThreadWithTimeInterval = false
    var invokedDispatchOnWorkerThreadWithTimeIntervalParam: TimeInterval?
    var invokedDispatchOnWorkerThreadWithTimeIntervalParams: [TimeInterval?] = []
    override func dispatchOnWorkerThread(after timeInterval: TimeInterval, block: @escaping @Sendable () -> Void) {
        self.invokedDispatchOnWorkerThreadWithTimeIntervalParam = timeInterval
        self.invokedDispatchOnWorkerThreadWithTimeIntervalParams.append(timeInterval)
        self.invokedDispatchOnWorkerThreadWithTimeInterval = true
        self.invokedDispatchOnWorkerThreadWithTimeIntervalCount += 1

        if self.forwardToOriginalDispatchOnWorkerThread {
            super.dispatchOnWorkerThread(after: timeInterval, block: block)
            return
        }
        if self.shouldInvokeDispatchOnWorkerThreadBlock {
            block()
        }
    }

}

extension MockOperationDispatcher: @unchecked Sendable {}
