//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//

import Foundation

/// Represents one checkpoint hit and counts its presentation at most once
/// for the user and app session that started it.
struct CheckpointDeliveryAttempt {

    // FIFO across SDK reconfiguration: a count submitted after presentation sees its queued write.
    fileprivate static let queue = DispatchQueue(label: "com.revenuecat.checkpoint-deliveries")

    let isCurrent: () -> Bool
    private let countSourceAt: (Date) -> RulesEngine.EventCountSource?
    private let record: (String) -> Void
    private let recorded = Atomic(false)

    init(
        isCurrent: @escaping () -> Bool,
        countSourceAt: @escaping (Date) -> RulesEngine.EventCountSource?,
        record: @escaping (String) -> Void
    ) {
        self.isCurrent = isCurrent
        self.countSourceAt = countSourceAt
        self.record = record
    }

    func recordPresentation(for ruleID: String) {
        guard !self.recorded.getAndSet(true) else { return }
        self.record(ruleID)
    }

    /// Throws ``DeliveryHistoryUnavailableError`` when the predicate needed a count it could not read.
    func evaluate(_ predicate: RulesEngine.Value, snapshot: DimensionSnapshot) async throws -> Bool {
        try Task.checkCancellation()
        let result: Result<Bool, Error> = await withCheckedContinuation { continuation in
            CheckpointDeliveryAttempt.queue.async {
                let countSource = self.countSourceAt(snapshot.evaluationDate)
                var historyUnavailable = false
                let result = Result {
                    try RulesEngine.Evaluator.evaluate(
                        predicate: predicate,
                        variables: snapshot.values,
                        eventCountSource: { rule, mode in
                            do {
                                guard let countSource else { throw DeliveryHistoryUnavailableError() }
                                return try countSource(rule, mode)
                            } catch is CancellationError {
                                throw CancellationError()
                            } catch {
                                historyUnavailable = true
                                throw error
                            }
                        }
                    )
                }
                continuation.resume(returning: historyUnavailable
                    ? result.mapError { _ in DeliveryHistoryUnavailableError() }
                    : result)
            }
        }
        try Task.checkCancellation()
        return try result.get()
    }

}

/// The delivery history could not answer a count that a timing/frequency predicate needed.
struct DeliveryHistoryUnavailableError: Error {}

protocol CheckpointDeliveryAttemptProvider {

    func attempt() -> CheckpointDeliveryAttempt
    func close()

}

#if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
/// Manages checkpoint delivery counts for the current user across hits.
/// Records a presentation callback only while its App User ID is current.
final class CheckpointDeliveryHistory: CheckpointDeliveryAttemptProvider, @unchecked Sendable {

    private let deviceCache: DeviceCache
    private let directory: () -> URL?
    private let dateProvider: DateProvider
    private let appSessionID: () -> UUID
    private let openStore: (URL) throws -> CheckpointRuleDeliveryStore
    // Only the delivery queue uses or releases the connection.
    private var active: (appUserID: String, store: CheckpointRuleDeliveryStore)?
    private var isClosed = false

    init(
        apiKey: String,
        persistenceDirectory: URL?,
        deviceCache: DeviceCache,
        dateProvider: DateProvider = .init(),
        appSessionID: @escaping () -> UUID = { SystemInfo.appSessionID },
        openStore: @escaping (URL) throws -> CheckpointRuleDeliveryStore = { try .init(databaseURL: $0) }
    ) {
        self.appSessionID = appSessionID
        self.openStore = openStore
        self.deviceCache = deviceCache
        self.dateProvider = dateProvider
        let project = Data(apiKey.utf8).sha256String
        self.directory = {
            (persistenceDirectory ?? DirectoryHelper.defaultPersistenceBaseUrl)?
                // Same casing as the event stores: the simulator fails to create a case-only variant.
                .appendingPathComponent("revenuecat/checkpoint-deliveries")
                .appendingPathComponent(project)
        }
    }

    func close() {
        CheckpointDeliveryAttempt.queue.async {
            self.isClosed = true
            self.active = nil
        }
    }

    func attempt() -> CheckpointDeliveryAttempt {
        let appUserID = self.deviceCache.cachedAppUserID
        let appSessionID = self.appSessionID()
        return CheckpointDeliveryAttempt(
            isCurrent: { self.deviceCache.cachedAppUserID == appUserID },
            countSourceAt: { date in
                { rule, mode in
                    try self.count(rule: rule, mode: mode, at: date, appSessionID: appSessionID, appUserID: appUserID)
                }
            },
            record: { [weak self] rule in
                self?.record(rule: rule, appSessionID: appSessionID, appUserID: appUserID)
            }
        )
    }

    private func count(
        rule: String,
        mode: RulesEngine.EventCountMode,
        at date: Date,
        appSessionID: UUID,
        appUserID: String?
    ) throws -> Int64 {
        let now = Int64(date.timeIntervalSince1970 * 1000)
        let store = try self.store(for: appUserID)
        switch mode {
        case .period(let seconds):
            let window = seconds.multipliedReportingOverflow(by: 1000)
            let cutoff = now.subtractingReportingOverflow(window.partialValue)
            return try store.countDeliveriesInWindow(
                ruleID: rule,
                cutoffMillis: window.overflow || cutoff.overflow ? .min : cutoff.partialValue,
                evaluationMillis: now
            )
        case .session:
            return try store.countDeliveriesInSession(ruleID: rule, appSessionID: appSessionID, evaluationMillis: now)
        case .ever:
            return try store.countDeliveriesEver(ruleID: rule, evaluationMillis: now)
        }
    }

    private func record(rule: String, appSessionID: UUID, appUserID: String?) {
        let date = self.dateProvider.now()
        CheckpointDeliveryAttempt.queue.async {
            guard !self.isClosed else {
                Logger.debug(Strings.checkpoints.deliveryHistoryClosed)
                return
            }
            guard let appUserID, appUserID == self.deviceCache.cachedAppUserID else {
                Logger.debug(Strings.checkpoints.deliveryUserChanged)
                return
            }
            do {
                try self.store(for: appUserID).recordDelivery(
                    ruleID: rule,
                    timestampMillis: Int64(date.timeIntervalSince1970 * 1000),
                    appSessionID: appSessionID
                )
            } catch {
                Logger.warn(Strings.checkpoints.deliveryNotRecorded)
            }
        }
    }

    /// Runs on the delivery queue, which orders a late confirmation against the next user's first use.
    private func store(for appUserID: String?) throws -> CheckpointRuleDeliveryStore {
        guard !self.isClosed,
              let appUserID,
              appUserID == self.deviceCache.cachedAppUserID else {
            throw CheckpointRulesProviderError.stale
        }
        if let active = self.active, active.appUserID == appUserID { return active.store }
        self.active = nil
        guard let directory = self.directory() else { throw CocoaError(.fileNoSuchFile) }
        let files = FileManager.default
        let name = Data(appUserID.utf8).sha256String
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        // The file name identifies its user. Opening it removes every other user's history,
        // with SQLite's journal files: a leftover journal would be applied to that user's next database.
        for other in (try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        where !other.lastPathComponent.hasPrefix(name) {
            do {
                try files.removeItem(at: other)
            } catch {
                Logger.warn(Strings.checkpoints.deliveryHistoryNotRemoved)
            }
        }
        let url = directory.appendingPathComponent(name).appendingPathExtension("sqlite")
        let store = try self.openStore(url)
        self.active = (appUserID, store)
        return store
    }

}
#endif
