//
//  PredicateFixtureTests.swift
//
//  Created by Antonio Pallares.
//

// Swift Testing is only available with the Xcode 16+ toolchain
#if compiler(>=5.9)
#if canImport(Testing)

import Testing

@testable import RevenueCat

/// Runs in-repo JSON predicate fixtures checked into
/// `Tests/UnitTests/RulesEngine/PredicateFixtures/`.
///
/// If you rename this struct, update `scripts/sdk_fixture_alerts.mjs` and its tests.
@Suite("Rules Engine Predicate Fixtures", .serialized)
struct PredicateFixtureTests {

    private static let fixtureFiles = Result {
        let directory = PredicateConformanceFixtureLoader.repoFixturesDirectoryURL()
        return try PredicateConformanceFixtureLoader.loadFixtureFiles(fromDirectory: directory)
    }

    @Test
    func eachFixtureFileLoadsCases() throws {
        let files = try Self.fixtureFiles.get()
        let expectedFiles: Set<String> = [
            "all.json", "arithmetic.json", "cat.json", "comparison.json", "equality.json", "evaluator.json",
            "filter.json", "in.json", "log.json", "logic.json", "map.json", "max.json", "merge.json", "min.json",
            "missing.json", "missing_some.json", "none.json", "predicate_conformance_v1.json", "rc_case.json",
            "rc_entries.json", "rc_let.json", "rc_regex_extract.json", "rc_regex_match.json", "rc_regex_replace.json",
            "rc_root_var.json", "rc_semver.json", "rc_slice.json", "rc_sort_by.json", "rc_split.json", "reduce.json",
            "some.json", "substr.json", "unresolved_variable.json", "var.json"
        ]
        #expect(Set(files.map(\.name)) == expectedFiles)
        for file in files {
            #expect(!file.cases.isEmpty, "No cases in \(file.name)")
        }
    }

    @Test(arguments: (try? Self.fixtureFiles.get().flatMap(\.cases)) ?? [])
    func fixture(_ fixtureCase: PredicateConformanceFixtureCase) throws {
        try PredicateConformanceRunner.run(fixtureCase)
    }
}

extension PredicateConformanceFixtureCase: CustomTestStringConvertible {

    var testDescription: String { id }
}

#endif
#endif
