//
//  JWT.swift
//  RevenueCat
//
//  Created by Dave DeLong on 7/14/26.
//

import Foundation

struct JWT {

    enum Error: Swift.Error {
        case invalidJWT
    }

    let header: [String: Any]
    let payload: [String: Any]
    let signature: Data

    var issuer: String? { payload["iss"] as? String }
    var appUserID: String? { payload["rc.app_user_id"] as? String }
    var amr: [String]? { payload["amr"] as? [String] }
    var expirationDate: Date? {
        // A JSON `true` also casts to `NSNumber`, and would read as one second after the epoch.
        guard let value = payload["exp"] as? NSNumber, value.jsonNumberKind != .boolean else { return nil }

        return Date(timeIntervalSince1970: value.doubleValue)
    }

    /// The `cnf.jkt` claim (RFC 9449): the thumbprint of the DPoP key this token is bound to, if any.
    var dpopKeyThumbprint: String? {
        let confirmation = payload["cnf"] as? [String: Any]
        return confirmation?["jkt"] as? String
    }

    init(from token: String) throws {
        // `omittingEmptySubsequences: false` is required: JWTs signed with `alg: "none"` are
        // formatted as `header.payload.` with an empty signature segment. The default
        // `omittingEmptySubsequences: true` would drop that empty trailing segment, leaving
        // only 2 slices and incorrectly failing the count check below.
        let slices = token.split(separator: ".", omittingEmptySubsequences: false)
        guard slices.count == 3 else { throw Error.invalidJWT }

        self.header = try decode(slices[0])
        self.payload = try decode(slices[1])

        guard let signatureData = Data(base64URLEncoded: String(slices[2])) else {
            throw Error.invalidJWT
        }
        self.signature = signatureData

        /*
         NOTE:
         in order to eventually validate the JWT, we'll want to keep the Datas around
         so that we have the proper bits to check against the signature.

         for a quick-and-dirty unvalidated JWT, we're tossing them away for now
         */
    }

}

private func decode(_ slice: String.SubSequence) throws -> [String: Any] {
    guard let data = Data(base64URLEncoded: String(slice)) else {
        throw JWT.Error.invalidJWT
    }

    let decoded = try JSONSerialization.jsonObject(with: data)

    guard let object = decoded as? [String: Any] else {
        throw JWT.Error.invalidJWT
    }

    return object
}
