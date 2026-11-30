//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  MockFileHandler.swift
//
//  Created by Nacho Soto on 9/5/23.

import Combine
import Foundation
@testable import RevenueCat

/// A `FileHandlerType` that stores its contents in memory
actor MockFileHandler: FileHandlerType {

    private var file: String = ""

    private var readLinesError: Error?
    func setReadLinesError(_ error: Error) { self.readLinesError = error }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func readLines() throws -> AsyncNewlineSequence<FileHandle.AsyncBytes> {
        if let readLinesError {
            self.readLinesError = nil
            throw readLinesError
        }

        let pipe = Pipe()

        pipe.fileHandleForWriting.write(self.file.asData)

        return pipe
            .fileHandleForReading
            .bytes
            .newlineSeparatedLines
    }

    private var appendLineError: Error?
    func setAppendLineError(_ error: Error) { self.appendLineError = error }

    func append(line: String) throws {
        if let appendLineError {
            throw appendLineError
        } else {
            self.file.append(line)
            self.file.append(Self.separator)
        }
    }

    func emptyFile() throws {
        self.file.removeAll(keepingCapacity: false)
    }

    private var mockedFileSizeInKB: Double?
    func setMockedFileSizeInKB(_ size: Double?) { self.mockedFileSizeInKB = size }

    func fileSizeInKB() async throws -> Double {
        return self.mockedFileSizeInKB ?? Double(self.file.count) / 1024.0
    }

    private(set) var removeFirstLinesCallCount = 0
    private var removeFirstLineError: Error?
    func setRemoveFirstLineError(_ error: Error) { self.removeFirstLineError = error }

    func removeFirstLines(_ count: Int) throws {
        self.removeFirstLinesCallCount += 1
        if let removeFirstLineError {
            self.removeFirstLineError = nil
            throw removeFirstLineError
        }

        self.file = self.file
            .components(separatedBy: Self.separator)
            .dropFirst(count)
            .joined(separator: Self.separator)
    }

    private static let separator = "\n"

}
