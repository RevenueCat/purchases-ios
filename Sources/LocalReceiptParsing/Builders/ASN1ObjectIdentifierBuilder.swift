//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  ASN1ObjectIdentifierBuilder.swift
//
//  Created by Andrés Boedo on 7/28/20.
//

import Foundation

enum ASN1ObjectIdentifierBuilder {

    // info on the format: https://docs.microsoft.com/en-us/windows/win32/seccertenroll/about-object-identifier
    static func build(fromPayload payload: ArraySlice<UInt8>) throws -> ASN1ObjectIdentifier? {
        guard let objectIdentifierString = try self.decodeObjectIdentifierString(fromPayload: payload) else {
            return nil
        }

        return ASN1ObjectIdentifier(rawValue: objectIdentifierString)
    }

    static func decodeObjectIdentifierString(fromPayload payload: ArraySlice<UInt8>) throws -> String? {
        guard !payload.isEmpty else { return nil }

        let subidentifiers = try self.decodeVariableLengthQuantity(payload: payload)
        guard let firstSubidentifier = subidentifiers.first else { return nil }

        // Per ITU-T X.690 §8.19.4, root arcs are strictly {0, 1, 2}:
        // 0...39 -> (0, s), 40...79 -> (1, s - 40), >= 80 -> (2, s - 80).
        let firstArc: UInt
        let secondArc: UInt
        if firstSubidentifier < 40 {
            firstArc = 0
            secondArc = firstSubidentifier
        } else if firstSubidentifier < 80 {
            firstArc = 1
            secondArc = firstSubidentifier - 40
        } else {
            firstArc = 2
            secondArc = firstSubidentifier - 80
        }

        var objectIdentifierNumbers: [UInt] = [firstArc, secondArc]
        objectIdentifierNumbers.append(contentsOf: subidentifiers.dropFirst())

        return objectIdentifierNumbers.map { String($0) }
                                      .joined(separator: ".")
    }

}

private extension ASN1ObjectIdentifierBuilder {

    // https://en.wikipedia.org/wiki/Variable-length_quantity
    static func decodeVariableLengthQuantity(payload: ArraySlice<UInt8>) throws -> [UInt] {
        var decodedNumbers = [UInt]()

        var currentBuffer: UInt = 0
        var hasIncompleteQuantity = false
        for byte in payload {
            let isLastByte = try byte.bitAtIndex(0) == 0
            let byteValue = UInt(try byte.valueInRange(from: 1, to: 7))

            if currentBuffer > UInt.max >> 7 {
                throw PurchasesReceiptParser.Error.asn1ParsingError(
                    description: "OID variable-length quantity overflows UInt"
                )
            }

            currentBuffer = (currentBuffer << 7) | byteValue
            if isLastByte {
                decodedNumbers.append(currentBuffer)
                currentBuffer = 0
                hasIncompleteQuantity = false
            } else {
                hasIncompleteQuantity = true
            }
        }

        if hasIncompleteQuantity {
            throw PurchasesReceiptParser.Error.asn1ParsingError(
                description: "OID payload ended with an incomplete variable-length quantity"
            )
        }

        return decodedNumbers
    }

}
