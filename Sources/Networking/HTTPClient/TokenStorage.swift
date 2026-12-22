//
//  TokenStorage.swift
//  RevenueCat
//
//  Created by Dave DeLong on 12/15/26.
//

import Foundation

/// A user's IAM tokens.
struct StoredTokens: Codable, Equatable {

    var refreshToken: String?
    var accessToken: String?
    var idToken: String?

    var isEmpty: Bool { refreshToken == nil && accessToken == nil && idToken == nil }

    enum CodingKeys: String, CodingKey {
        case refreshToken = "refresh_token"
        case accessToken = "access_token"
        case idToken = "id_token"
    }

}

/// Saves each user's tokens as a single secure item, so a failed write can't leave them inconsistent.
///
/// Tokens used to be saved as one item each. Those are migrated to a single item the first time they're needed.
final class TokenStorage {

    private let storage: any SecureItemStorage

    // serializes each read-modify-write of a user's tokens, including their migration
    private let lock = Lock()
    // users with no legacy tokens left to migrate, so they're looked for at most once per launch.
    // guarded by `lock`
    private var usersWithoutLegacyTokens: Set<String> = []

    init(storage: any SecureItemStorage) {
        self.storage = storage
    }

    /// - Returns: `nil` if the tokens couldn't be read.
    func tokens(for user: String) -> StoredTokens? {
        lock.perform {
            do {
                return try self.lockedTokens(for: user)
            } catch {
                Logger.warn(Strings.authentication.unreadableTokens(TokenKey.tokens(user).identifier, error))
                return nil
            }
        }
    }

    /// Changes some of `user`'s tokens and keeps the others.
    ///
    /// - Throws: if the tokens couldn't be read, so nothing was changed, or if the change couldn't be saved.
    func updateTokens(for user: String, _ update: (inout StoredTokens) -> Void) throws {
        try lock.perform {
            // writing tokens that couldn't be read would discard the ones this update keeps
            var tokens = try self.lockedTokens(for: user)
            update(&tokens)
            try self.lockedWrite(tokens, for: user)
        }
    }

    /// Replaces all of `user`'s tokens. Empty tokens delete them.
    ///
    /// - Throws: if the tokens couldn't be saved or deleted.
    func replaceTokens(_ tokens: StoredTokens, for user: String) throws {
        try lock.perform { try self.lockedWrite(tokens, for: user) }
    }

    /// Saves `tokens`, or deletes them when they're empty, and deletes any legacy items they replace.
    ///
    /// Legacy tokens are only migrated when there's no saved item, so while legacy items may remain, empty tokens
    /// are saved too: deleting the item would let them be migrated back.
    ///
    /// - Throws: if the tokens couldn't be saved. A failure to delete legacy items is only logged: the saved item
    ///   keeps them from being migrated back, and the next write deletes them.
    private func lockedWrite(_ tokens: StoredTokens, for user: String) throws {
        if tokens.isEmpty && usersWithoutLegacyTokens.contains(user) {
            try storage.deleteTokens(for: user)
            return
        }

        do {
            try storage.saveTokens(tokens, for: user)
        } catch {
            // the legacy items are kept unless they've been replaced. a logout deletes them regardless, and then the
            // item, which may hold the previous session
            guard tokens.isEmpty, lockedDeleteLegacyTokens(for: user) else { throw error }
            try storage.deleteTokens(for: user)
            return
        }
        lockedDeleteLegacyTokens(for: user)
    }

    /// - Throws: if the tokens couldn't be read.
    private func lockedTokens(for user: String) throws -> StoredTokens {
        if let tokens = try self.storage.tokens(for: user) { return tokens }
        return try self.lockedMigrateLegacyTokens(for: user) ?? StoredTokens()
    }

    /// - Returns: the migrated tokens, or `nil` if there were none.
    /// - Throws: if any legacy token couldn't be read. Nothing is migrated then, so none of them is lost.
    private func lockedMigrateLegacyTokens(for user: String) throws -> StoredTokens? {
        guard !usersWithoutLegacyTokens.contains(user) else { return nil }

        let legacyTokens = StoredTokens(refreshToken: try storage.legacyString(for: .legacyRefresh(user)),
                                        accessToken: try storage.legacyString(for: .legacyAccess(user)),
                                        idToken: try storage.legacyString(for: .legacyID(user)))
        guard !legacyTokens.isEmpty else {
            usersWithoutLegacyTokens.insert(user)
            return nil
        }

        do {
            try storage.saveTokens(legacyTokens, for: user)
        } catch {
            // the legacy tokens were read, so they're still returned. the migration is retried on the next read
            Logger.warn(Strings.authentication.failedLegacyTokenMigration(TokenKey.tokens(user).identifier, error))
            return legacyTokens
        }
        lockedDeleteLegacyTokens(for: user)

        Logger.debug(Strings.authentication.migratedLegacyTokens(TokenKey.tokens(user).identifier))
        return legacyTokens
    }

    /// - Returns: whether the legacy items are all gone. A failure to delete one is logged, and the others are
    ///   still deleted.
    @discardableResult
    private func lockedDeleteLegacyTokens(for user: String) -> Bool {
        guard !usersWithoutLegacyTokens.contains(user) else { return true }

        let legacyKeys: [TokenKey] = [.legacyRefresh(user), .legacyAccess(user), .legacyID(user)]
        var allDeleted = true
        for key in legacyKeys {
            do {
                try storage.deleteItem(identifier: key.identifier)
            } catch {
                Logger.warn(Strings.authentication.failedToDeleteLegacyToken(key.identifier, error))
                allDeleted = false
            }
        }
        if allDeleted {
            usersWithoutLegacyTokens.insert(user)
        }
        return allDeleted
    }

}

private enum TokenKey {

    case tokens(String)

    case legacyRefresh(String)
    case legacyAccess(String)
    case legacyID(String)

    var identifier: String {
        switch self {
        case .tokens(let user): return "RC-tokens-\(user)"
        case .legacyRefresh(let user): return "RC-refresh-\(user)"
        case .legacyAccess(let user): return "RC-access-\(user)"
        case .legacyID(let user): return "RC-id-\(user)"
        }
    }

}

private extension SecureItemStorage {

    /// - Returns: `nil` if no tokens are saved. Saved tokens that can't be decoded are returned as empty.
    func tokens(for user: String) throws -> StoredTokens? {
        let key = TokenKey.tokens(user)
        guard let data = try self.readItem(identifier: key.identifier) else {
            Logger.debug(Strings.authentication.unknownItem(key.identifier))
            return nil
        }

        do {
            return try JSONDecoder().decode(StoredTokens.self, from: data)
        } catch {
            Logger.warn(Strings.authentication.unreadableTokens(key.identifier, error))
            return StoredTokens()
        }
    }

    /// Saves `tokens`, even empty ones.
    func saveTokens(_ tokens: StoredTokens, for user: String) throws {
        // tokens may be bound to a DPoP key that never leaves this device, so they mustn't either
        var attributes = SecureItemAttributes()
        attributes.includedInBackup = false

        let data = try JSONEncoder().encode(tokens)
        try self.saveItem(identifier: TokenKey.tokens(user).identifier, contents: data, attributes: attributes)
    }

    func deleteTokens(for user: String) throws {
        try self.deleteItem(identifier: TokenKey.tokens(user).identifier)
    }

    /// - Returns: `nil` if no item is saved.
    /// - Throws: if the item couldn't be read.
    func legacyString(for key: TokenKey) throws -> String? {
        guard let data = try self.readItem(identifier: key.identifier) else { return nil }
        return String(bytes: data, encoding: .utf8)
    }

}
