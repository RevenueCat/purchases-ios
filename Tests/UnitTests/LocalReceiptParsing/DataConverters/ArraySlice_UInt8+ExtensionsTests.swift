import Nimble
import XCTest

@testable import RevenueCat

class ArraySliceUInt8ExtensionsTests: TestCase {
    func testToUIntReturnsCorrectValue() {
        var arraySlice = ArraySlice([UInt8(0b10000000), UInt8(0b10000000)])
        expect(arraySlice.toUInt64()) == 0b10000000_10000000

        arraySlice = ArraySlice([UInt8(0b1), UInt8(0b01), UInt8(0b10)])
        expect(arraySlice.toUInt64()) == 0b00000001_00000001_00000010

        arraySlice = ArraySlice([UInt8(0b10010100)])
        expect(arraySlice.toUInt64()) == 0b10010100
    }

    func testToUInt64ReturnsNilIfValueDoesNotFit() {
        expect(ArraySlice([1] + [UInt8](repeating: 0, count: 8)).toUInt64()).to(beNil())
    }

    func testToUInt64IgnoresLeadingZeros() {
        expect(ArraySlice([UInt8](repeating: 0, count: 8) + [5]).toUInt64()) == 5
    }

    func testToIntAndToInt64ReturnNilIfValueDoesNotFit() {
        let arraySlice = ArraySlice([0x80] + [UInt8](repeating: 0, count: 7))

        expect(arraySlice.toInt()).to(beNil())
        expect(arraySlice.toInt64()).to(beNil())
    }
}
