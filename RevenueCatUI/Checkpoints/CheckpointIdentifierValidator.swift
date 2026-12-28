//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  CheckpointIdentifierValidator.swift
//
//  Created by Rick van der Linden.
//

import Foundation

enum CheckpointIdentifierValidator {

    static let maxLength = 255
    // Match Python's str.strip() in the checkpoint creation API.
    private static let surroundingWhitespace = CharacterSet(
        charactersIn: "\t\n\u{000B}\u{000C}\r\u{001C}\u{001D}\u{001E}\u{001F} \u{0085}\u{00A0}\u{1680}" +
            "\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}\u{2005}\u{2006}\u{2007}\u{2008}\u{2009}\u{200A}" +
            "\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}"
    )

    static func normalize(_ identifier: String) -> String {
        return identifier.trimmingCharacters(in: Self.surroundingWhitespace).lowercased()
    }

    static func isValid(_ identifier: String) -> Bool {
        let characters = identifier.utf8

        return (1...Self.maxLength).contains(characters.count)
            && characters.allSatisfy(Self.isAllowedCharacter)
    }

    static func invalidIdentifierLogMessage(_ identifier: String) -> String {
        return "Dropping invalid checkpoint identifier '\(identifier)'. After trimming and lowercasing, " +
            "identifiers must be 1 to \(Self.maxLength) characters long and contain only ASCII letters, numbers, " +
            "underscores, and hyphens."
    }

    private static func isAllowedCharacter(_ character: UInt8) -> Bool {
        return Self.isASCIILetter(character)
            || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(character)
            || character == UInt8(ascii: "_")
            || character == UInt8(ascii: "-")
    }

    private static func isASCIILetter(_ character: UInt8) -> Bool {
        return (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(character)
            || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(character)
    }

}
