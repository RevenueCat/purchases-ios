//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  FileHandlerTests.swift
//
//  Created by Nacho Soto on 6/16/23.

import Foundation
import Nimble
@testable import RevenueCat
import XCTest

class BaseFileHandlerTests: TestCase {

    fileprivate var handler: FileHandler!

    override func setUp() async throws {
        try await super.setUp()

        self.handler = try Self.createWithTemporaryFile()
    }

    override func tearDown() async throws {
        self.handler = nil

        try await super.tearDown()
    }

}

@available(iOS 13.4, tvOS 13.4, watchOS 6.2, macOS 10.15.4, *)
class FileHandlerTests: BaseFileHandlerTests {

    // MARK: - readFile

    func testReadingEmptyFile() async throws {
        let data = try await self.handler.readFile()
        expect(data).to(beEmpty())
    }

    // MARK: - append

    func testAppendOneLine() async throws {
        let content = Self.sampleLine()

        try await self.handler.append(line: content)

        let data = try await self.handler.readFile()
        expect(data).to(matchLines(content))
    }

    func testAppendMultipleLines() async throws {
        let line1 = Self.sampleLine()
        let line2 = Self.sampleLine()

        try await self.handler.append(line: line1)
        try await self.handler.append(line: line2)

        let data = try await self.handler.readFile()
        expect(data).to(matchLines(line1, line2))
    }

    func testAppendsToExistingContent() async throws {
        let line1 = Self.sampleLine()
        let line2 = Self.sampleLine()

        try await self.handler.append(line: line1)

        // Re-create handler to ensure lines are appended
        try await self.reCreateHandler()

        try await self.handler.append(line: line2)

        let data = try await self.handler.readFile()
        expect(data).to(matchLines(line1, line2))
    }

    func testAppendSynchronizesDataToDisk() async throws {
        let line = Self.sampleLine()

        try await self.handler.append(line: line)

        let newHandler = try FileHandler(await self.handler.url)
        let data = try await newHandler.readFile()

        expect(data).to(matchLines(line))
    }

    func testMultipleAppendsSynchronizeDataToDisk() async throws {
        let line1 = Self.sampleLine()
        let line2 = Self.sampleLine()

        try await self.handler.append(line: line1)
        try await self.handler.append(line: line2)

        let newHandler = try FileHandler(await self.handler.url)
        let data = try await newHandler.readFile()

        expect(data).to(matchLines(line1, line2))
    }

    // MARK: - emptyFile

    func testEmptyFileWhenEmpty() async throws {
        try await self.handler.emptyFile()

        let data = try await self.handler.readFile()
        expect(data).to(beEmpty())
    }

    func testEmptyFile() async throws {
        try await self.handler.append(line: Self.sampleLine())

        try await self.handler.emptyFile()

        let data = try await self.handler.readFile()
        expect(data).to(beEmpty())
    }

    func testEmptyFileSavesContent() async throws {
        try await self.handler.append(line: Self.sampleLine())
        try await self.handler.emptyFile()

        try await self.reCreateHandler()

        let data = try await self.handler.readFile()
        expect(data).to(beEmpty())
    }

    // MARK: - removeFirstLines

    func testRemoveOneLineFromEmptyFile() async throws {
        try await self.handler.removeFirstLines(1)

        let data = try await self.handler.readFile()
        expect(data).to(beEmpty())
    }

    func testRemoveSingleLine() async throws {
        try await self.handler.append(line: Self.sampleLine())
        try await self.handler.removeFirstLines(1)

        let data = try await self.handler.readFile()
        expect(data).to(beEmpty())
    }

    func testRemoveOneLine() async throws {
        let line1 = "line 1"
        let line2 = "line 2"

        try await self.handler.append(line: line1)
        try await self.handler.append(line: line2)
        try await self.handler.removeFirstLines(1)

        let data = try await self.handler.readFile()
        expect(data).to(matchLines(line2))
    }

    func testRemoveMultipleLines() async throws {
        let lines = (0..<10).map { "Line-\($0 + 1)" }
        let linesToRemove = 4

        for line in lines {
            try await self.handler.append(line: line)
        }

        try await self.handler.removeFirstLines(linesToRemove)

        let data = try await self.handler.readFile()
        expect(data).to(matchLines(lines.suffix(lines.count - linesToRemove)))
    }

    func testRemoveMultipleLinesOnLongFile() async throws {
        let lines = (0..<10000).map { "Line-\($0 + 1)" }
        let linesToRemove = lines.count / 3

        // This is faster than calling `append(line:)` 10,000 times
        try await self.handler.append(line: lines.joined(separator: "\n"))

        try await self.handler.removeFirstLines(linesToRemove)

        let data = try await self.handler.readFile()
        expect(data).to(matchLines(lines.suffix(lines.count - linesToRemove)))
    }

    func testRemoveFirstLinesPreservesMultibyteCharactersAcrossChunks() async throws {
        // The newline and leading x put the character two bytes after the padding.
        // This range covers every UTF-8 split and puts the newline before, at, and after 4 KiB.
        for character in ["é", "ホ", "🎉"] {
            for paddingLength in 4091...4097 {
                let lines = [
                    String(repeating: "a", count: paddingLength),
                    "x\(character)x",
                    "next"
                ]

                for linesToRemove in 1...2 {
                    try await self.handler.emptyFile()
                    for line in lines {
                        try await self.handler.append(line: line)
                    }

                    try await self.handler.removeFirstLines(linesToRemove)

                    let data = try await self.handler.readFile()
                    let remainingLines = Array(lines.dropFirst(linesToRemove))
                    expect(data).to(
                        matchLines(remainingLines),
                        description: "Character \(character), padding \(paddingLength), removing \(linesToRemove) lines"
                    )
                }
            }
        }
    }

    func testRemoveAllLines() async throws {
        let count = 6

        for _ in 0..<6 {
            try await self.handler.append(line: Self.sampleLine())
        }

        try await self.handler.removeFirstLines(count)

        let data = try await self.handler.readFile()
        expect(data).to(beEmpty())
    }

    func testRemoveLinesOnlyCountsLineFeeds() async throws {
        let lines = ["line 1", "", "a\u{2028}b\u{0085}c\rd", "line 4"]

        for line in lines {
            try await self.handler.append(line: line)
        }

        try await self.handler.removeFirstLines(3)

        let data = try await self.handler.readFile()
        expect(data).to(matchLines("line 4"))
    }

    // MARK: - fileSizeInKB

    func testFileSizeInKBForEmptyFile() async throws {
        let result = try await self.handler.fileSizeInKB()
        expect(result) == 0
    }

    func testFileSizeInKBForFileWithSomeData() async throws {
        let content = Self.sampleLine()

        try await self.handler.append(line: content)

        let result = try await self.handler.fileSizeInKB()
        expect(result) > 0
    }

}

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
class IOS15FileHandlerTests: BaseFileHandlerTests {

    override func setUp() async throws {
        try await super.setUp()

        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()
    }

    func testReadLinesWithEmptyFile() async throws {
        let lines = try await self.handler.readLines().extractValues()
        expect(lines).to(beEmpty())
    }

    func testReadLinesWithOneLine() async throws {
        let line = Self.sampleLine()

        try await self.handler.append(line: line)
        let lines = try await self.handler.readLines().extractValues()

        expect(lines) == [line]
    }

    func testReadLinesWithMultipleLine() async throws {
        let line1 = Self.sampleLine()
        let line2 = Self.sampleLine()

        try await self.handler.append(line: line1)
        try await self.handler.append(line: line2)

        let lines = try await self.handler.readLines().extractValues()
        expect(lines) == [line1, line2]
    }

    func testReadLinesWithExistingFile() async throws {
        let line = Self.sampleLine()
        try await self.handler.append(line: line)

        try await self.reCreateHandler()

        let lines = try await self.handler.readLines().extractValues()
        expect(lines) == [line]
    }

    func testRemovingReadLineAfterBlankLineLeavesOnlyUnreadLine() async throws {
        try await self.handler.append(line: "")
        try await self.handler.append(line: "uploaded")
        try await self.handler.append(line: "pending")

        let uploadedLines = try await self.handler.readLines().prefix(2).extractValues()
        expect(uploadedLines) == ["", "uploaded"]

        try await self.handler.removeFirstLines(uploadedLines.count)

        let remainingLines = try await self.handler.readLines().extractValues()
        expect(remainingLines) == ["pending"]
    }

    func testRemovingReadLineWithLineSeparatorsLeavesOnlyUnreadLine() async throws {
        try await self.handler.append(line: "upl\u{2028}oad\u{0085}ed")
        try await self.handler.append(line: "pending")

        let uploadedLines = try await self.handler.readLines().prefix(1).extractValues()
        expect(uploadedLines) == ["upl\u{2028}oad\u{0085}ed"]

        try await self.handler.removeFirstLines(uploadedLines.count)

        let remainingLines = try await self.handler.readLines().extractValues()
        expect(remainingLines) == ["pending"]
    }

    func testReadLinesIncludesEmptyLines() async throws {
        try await self.handler.append(line: "line 1")
        try await self.handler.append(line: "")
        try await self.handler.append(line: "line 2")

        let lines = try await self.handler.readLines().extractValues()
        expect(lines) == ["line 1", "", "line 2"]
    }

    func testReadLinesOnlySplitsOnLineFeeds() async throws {
        let line = "a\u{2028}b\u{2029}c\u{0085}d\re"
        try await self.handler.append(line: line)

        let lines = try await self.handler.readLines().extractValues()
        expect(lines) == [line]
    }

}

// MARK: - Private

private extension BaseFileHandlerTests {

    func reCreateHandler() async throws {
        self.handler = try .init(await self.handler.url)
    }

    static func temporaryFileURL() -> URL {
        return FileManager.default
            .temporaryDirectory
            .appendingPathComponent("file_handler_tests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: false)
            .appendingPathExtension("jsonl")
    }

    static func createWithTemporaryFile() throws -> FileHandler {
        return try .init(Self.temporaryFileURL())
    }

    static func sampleLine() -> String {
        return UUID().uuidString
    }

}

// MARK: - Matchers

private func matchLines(_ lines: String...) -> Nimble.Matcher<Data> {
    return matchLines(Array(lines))
}

private func matchLines(_ lines: [String]) -> Nimble.Matcher<Data> {
    return matchData(
        (lines + [""]) // For trailing line break
            .joined(separator: "\n")
            .asData
    )
}

private func matchData(_ expectedValue: Data) -> Nimble.Matcher<Data> {
    return Matcher.define { actualExpression, msg in
        guard let actualValue = try actualExpression.evaluate() else {
            return MatcherResult(
                status: .fail,
                message: msg.appendedBeNilHint()
            )
        }

        return MatcherResult(
            bool: expectedValue == actualValue,
            message: .expectedCustomValueTo(
                "equal '\(expectedValue.asUTF8String)'",
                actual: "'\(actualValue.asUTF8String)'"
            )
        )
    }
}

private extension Data {

    var asUTF8String: String {
        return .init(data: self, encoding: .utf8)!
            .replacingOccurrences(of: "\n", with: "<br>")
    }

}
