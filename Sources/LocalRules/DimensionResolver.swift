//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  DimensionResolver.swift
//
//  Created by Rick van der Linden on 7/28/26.
//

import Foundation

struct DimensionSnapshot: Equatable, Sendable {

    let values: RulesEngine.ObjectValue
    let evaluationDate: Date
}

enum DimensionResolutionError: Error, Equatable, Sendable {

    case providerFailed(providerName: String, message: String)
    case conflictingValue(path: String)
    case appUserChanged
}

/// Builds an immutable, point-in-time root scope for local rule evaluation.
///
/// Providers can suspend while collecting values. The current app user ID is therefore read before collection and
/// verified after every provider finishes, preventing a snapshot from combining values belonging to two app users.
/// Identity changes also advance the remote-config generation, allowing checkpoint resolution to retry against the
/// new app user instead of evaluating the invalid snapshot.
struct DimensionResolver: Sendable {

    private let dimensionProviders: [any DimensionProvider]
    private let currentAppUserIDProvider: @Sendable () -> String
    private let dateProvider: DateProvider

    var currentDate: Date { self.dateProvider.now() }

    /// Creates a resolver from injected providers, the current app user, and a clock.
    init(
        dimensionProviders: [any DimensionProvider],
        currentAppUserIDProvider: @escaping @Sendable () -> String,
        dateProvider: DateProvider = DateProvider()
    ) {
        self.dimensionProviders = dimensionProviders
        self.currentAppUserIDProvider = currentAppUserIDProvider
        self.dateProvider = dateProvider
    }

    /// Collects each provider once and merges its values into the canonical root scope.
    ///
    /// `custom` remains a nested reserved object. Every other value is flat.
    ///
    /// - Parameter entryCheckpointIdentifier: The identifier of the checkpoint that opened this flow.
    ///   Each branch in the flow uses that same value. When it is `nil`, the snapshot omits
    ///   `entry_checkpoint_identifier`, as it does for a direct launch.
    func snapshot(
        customVariables: [String: DimensionValue],
        entryCheckpointIdentifier: String?,
        evaluationDate: Date? = nil
    ) async throws -> DimensionSnapshot {
        let appUserID = self.currentAppUserIDProvider()
        let date = evaluationDate ?? self.currentDate
        var values: RulesEngine.ObjectValue = [
            Self.evaluatedAtKey: .int(Int64(date.timeIntervalSince1970 * 1_000))
        ]

        values[Self.entryCheckpointKey] = entryCheckpointIdentifier.map(RulesEngine.Value.string)

        for provider in self.dimensionProviders {
            try Task.checkCancellation()

            let providerValues: [String: DimensionValue]
            do {
                providerValues = try await provider.dimensions(at: date)
            } catch let error as CancellationError {
                throw error
            } catch {
                throw DimensionResolutionError.providerFailed(
                    providerName: provider.name,
                    message: String(describing: error)
                )
            }

            for (name, value) in DimensionValueConverter.convert(
                providerValues,
                parentPath: provider.name
            ) {
                guard !Self.reservedRootKeys.contains(name), values[name] == nil else {
                    throw DimensionResolutionError.conflictingValue(
                        path: name
                    )
                }

                values[name] = value
            }
        }

        Self.addPerEvaluationValues(
            CustomVariableKeyValidator.validateAndFilter(customVariables),
            root: Self.customKey,
            to: &values
        )
        try Task.checkCancellation()
        guard self.currentAppUserIDProvider() == appUserID else {
            throw DimensionResolutionError.appUserChanged
        }

        return DimensionSnapshot(values: values, evaluationDate: date)
    }

    private static func addPerEvaluationValues(
        _ dimensions: [String: DimensionValue],
        root: String,
        to values: inout RulesEngine.ObjectValue
    ) {
        let converted = DimensionValueConverter.convert(dimensions, parentPath: root)
        if !converted.isEmpty {
            values[root] = .object(converted)
        }
    }

    private static let evaluatedAtKey = "evaluated_at"
    private static let customKey = "custom"
    private static let entryCheckpointKey = "entry_checkpoint_identifier"

    // Providers cannot supply an absent reserved key, such as the entry checkpoint on a direct launch.
    private static let reservedRootKeys: Set<String> = [Self.evaluatedAtKey, Self.customKey, Self.entryCheckpointKey]
}

private enum DimensionValueConverter {

    static func convert(
        _ dimensions: [String: DimensionValue],
        parentPath: String
    ) -> RulesEngine.ObjectValue {
        return dimensions.reduce(into: RulesEngine.ObjectValue()) { result, dimension in
            let (name, value) = dimension
            guard Self.isValidName(name) else {
                Logger.warn(Strings.localRules.invalidDimensionName(name, parentPath: parentPath))
                return
            }

            guard let converted = Self.convert(value, path: "\(parentPath).\(name)") else {
                return
            }

            result[name] = converted
        }
    }

    /// Converts a provider value into its RulesEngine equivalent while filtering invalid nested names.
    private static func convert(_ dimension: DimensionValue, path: String) -> RulesEngine.Value? {
        switch dimension {
        case .null: return .null
        case .string(let value): return .string(value)
        case .bool(let value): return .bool(value)
        case .int(let value): return .int(value)
        case .double(let value): return .float(value)
        case .date(let value): return .int(Int64(value.timeIntervalSince1970 * 1_000))
        case .object(let value):
            let converted = Self.convert(value, parentPath: path)
            return converted.isEmpty ? nil : .object(converted)
        case .objectList(let values):
            return .array(values.enumerated().compactMap { index, value in
                let converted = Self.convert(value, parentPath: "\(path).\(index)")
                return converted.isEmpty ? nil : .object(converted)
            })
        }
    }

    private static func isValidName(_ name: String) -> Bool {
        return name.notEmptyOrWhitespaces != nil && !name.contains(Self.pathSeparator)
    }

    private static let pathSeparator: Character = "."
}
