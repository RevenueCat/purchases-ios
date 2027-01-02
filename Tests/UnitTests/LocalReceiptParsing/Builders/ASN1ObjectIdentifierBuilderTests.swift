import Nimble
import XCTest

@testable import RevenueCat

class ASN1ObjectIdentifierBuilderTests: TestCase {

    let encoder = ASN1ObjectIdentifierEncoder()
    func testBuildFromPayloadBuildsCorrectlyForDataPayload() {
        let payload = encoder.objectIdentifierPayload(.data)
        expect(try ASN1ObjectIdentifierBuilder.build(fromPayload: payload)) == .data
    }

    func testBuildFromPayloadBuildsCorrectlyForSignedDataPayload() {
        let payload = encoder.objectIdentifierPayload(.signedData)
        expect(try ASN1ObjectIdentifierBuilder.build(fromPayload: payload)) == .signedData
    }

    func testBuildFromPayloadBuildsCorrectlyForEnvelopedDataPayload() {
        let payload = encoder.objectIdentifierPayload(.envelopedData)
        expect(try ASN1ObjectIdentifierBuilder.build(fromPayload: payload)) == .envelopedData
    }

    func testBuildFromPayloadBuildsCorrectlyForSignedAndEnvelopedDataPayload() {
        let payload = encoder.objectIdentifierPayload(.signedAndEnvelopedData)
        expect(try ASN1ObjectIdentifierBuilder.build(fromPayload: payload)) == .signedAndEnvelopedData
    }

    func testBuildFromPayloadBuildsCorrectlyForDigestedDataPayload() {
        let payload = encoder.objectIdentifierPayload(.digestedData)
        expect(try ASN1ObjectIdentifierBuilder.build(fromPayload: payload)) == .digestedData
    }

    func testBuildFromPayloadBuildsCorrectlyForEncryptedDataPayload() {
        let payload = encoder.objectIdentifierPayload(.encryptedData)
        expect(try ASN1ObjectIdentifierBuilder.build(fromPayload: payload)) == .encryptedData
    }

    func testBuildFromPayloadReturnsNilIfIdentifierNotRecognized() {
        let unknownObjectID = [1, 3, 23, 534643, 7454, 1, 7, 2]
        let payload = encoder.encodeASN1ObjectIdentifier(numbers: unknownObjectID)
        expect(try ASN1ObjectIdentifierBuilder.build(fromPayload: payload)).to(beNil())
    }

    func testBuildFromPayloadReturnsNilIfIdentifierPayloadEmpty() {
        let payload: ArraySlice<UInt8> = ArraySlice([])
        expect(try ASN1ObjectIdentifierBuilder.build(fromPayload: payload)).to(beNil())
    }

    func testDecodeObjectIdentifierStringDecodesRootArcBoundariesPerX690() throws {
        // Root arc 0: 0...39
        expect(try ASN1ObjectIdentifierBuilder.decodeObjectIdentifierString(fromPayload: ArraySlice([0x00]))) == "0.0"
        expect(try ASN1ObjectIdentifierBuilder.decodeObjectIdentifierString(fromPayload: ArraySlice([0x27]))) == "0.39"

        // Root arc 1: 40...79
        expect(try ASN1ObjectIdentifierBuilder.decodeObjectIdentifierString(fromPayload: ArraySlice([0x28]))) == "1.0"
        expect(try ASN1ObjectIdentifierBuilder.decodeObjectIdentifierString(fromPayload: ArraySlice([0x4F]))) == "1.39"

        // Root arc 2: 80...127 (single-byte) and >= 128 (multi-byte VLQ)
        expect(try ASN1ObjectIdentifierBuilder.decodeObjectIdentifierString(fromPayload: ArraySlice([0x50]))) == "2.0"
        expect(try ASN1ObjectIdentifierBuilder.decodeObjectIdentifierString(fromPayload: ArraySlice([0x78]))) == "2.40"
        expect(try ASN1ObjectIdentifierBuilder.decodeObjectIdentifierString(fromPayload: ArraySlice([0x7F]))) == "2.47"
        expect(
            try ASN1ObjectIdentifierBuilder.decodeObjectIdentifierString(fromPayload: ArraySlice([0x81, 0x00]))
        ) == "2.48"
        expect(
            try ASN1ObjectIdentifierBuilder.decodeObjectIdentifierString(fromPayload: ArraySlice([0x88, 0x37, 0x03]))
        ) == "2.999.3"
    }

    func testBuildFromPayloadThrowsOnIncompleteTrailingVLQ() {
        let truncatedTrailing: ArraySlice<UInt8> = ArraySlice([0x2A, 0x86])
        expect {
            try ASN1ObjectIdentifierBuilder.build(fromPayload: truncatedTrailing)
        }.to(throwError { error in
            guard case PurchasesReceiptParser.Error.asn1ParsingError = error else {
                fail("Expected asn1ParsingError, got \(error)")
                return
            }
        })

        let truncatedFirstArc: ArraySlice<UInt8> = ArraySlice([0xB3])
        expect {
            try ASN1ObjectIdentifierBuilder.build(fromPayload: truncatedFirstArc)
        }.to(throwError { error in
            guard case PurchasesReceiptParser.Error.asn1ParsingError = error else {
                fail("Expected asn1ParsingError, got \(error)")
                return
            }
        })
    }

    func testBuildFromPayloadThrowsOnVLQOverflow() throws {
        // Maximum UInt value succeeds without overflowing.
        var maxVLQBytes: [UInt8] = [0x2A]
        var remaining = UInt.max
        var encodedMax: [UInt8] = [UInt8(remaining & 0x7F)]
        remaining >>= 7
        while remaining > 0 {
            encodedMax.append(UInt8((remaining & 0x7F) | 0x80))
            remaining >>= 7
        }
        maxVLQBytes.append(contentsOf: encodedMax.reversed())
        expect(
            try ASN1ObjectIdentifierBuilder.decodeObjectIdentifierString(fromPayload: ArraySlice(maxVLQBytes))
        ) == "1.2.\(UInt.max)"

        // Value exceeding UInt.max (2^64 on 64-bit, or 2^32 on 32-bit) throws asn1ParsingError.
        let overflowBytes: [UInt8] = [0x2A, 0x82, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x00]
        expect {
            try ASN1ObjectIdentifierBuilder.build(fromPayload: ArraySlice(overflowBytes))
        }.to(throwError { error in
            guard case PurchasesReceiptParser.Error.asn1ParsingError = error else {
                fail("Expected asn1ParsingError, got \(error)")
                return
            }
        })
    }

}
