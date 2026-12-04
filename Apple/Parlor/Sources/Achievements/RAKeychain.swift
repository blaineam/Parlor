// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Security

/// The RetroAchievements *token* lives in the Keychain, as an iCloud Keychain item (`kSecAttrSynchronizable`), so signing in on one
/// device signs in the owner's other devices (iPhone, iPad, Mac, Apple TV) with the same Apple ID. Only the token is stored; the
/// password is only ever passed once to rcheevos' login call and is never stored, logged or kept in a variable beyond that call.
/// Items saved by earlier builds (local only, and on Apple TV suffixed with the profile) are moved to the synced item on first read.
enum RAKeychain {
    static let service = "parlor.retroachievements.token"
    /// Where earlier builds kept the token on this device (tvOS added the profile namespace).
    private static var legacyServices: [String] {
        let suffixed = service + ProfileRuntime.keychainSuffix
        return suffixed == service ? [service] : [suffixed, service]
    }

    private static func query(_ user: String, service: String, synchronizable: Any, dataProtection: Bool) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: user, kSecAttrSynchronizable as String: synchronizable]
        #if os(macOS)
        if dataProtection { q[kSecUseDataProtectionKeychain as String] = true }   // iCloud Keychain items live in the data-protection keychain on the Mac
        #endif
        return q
    }

    @discardableResult
    static func save(token: String, user: String) -> Bool {
        deleteAll(user: user)
        var q = query(user, service: service, synchronizable: true, dataProtection: true)
        q[kSecValueData as String] = Data(token.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        if SecItemAdd(q as CFDictionary, nil) == errSecSuccess { return true }
        // No iCloud Keychain here (an unsigned debug build): keep it on this device so the login still works.
        var local = query(user, service: service, synchronizable: false, dataProtection: false)
        local[kSecValueData as String] = Data(token.utf8)
        local[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(local as CFDictionary, nil) == errSecSuccess
    }

    static func token(user: String) -> String? {
        if let t = read(query(user, service: service, synchronizable: true, dataProtection: true)) { return t }
        // Saved by an earlier build, or by the unsigned-build fallback above: move it to the synced item.
        for s in legacyServices {
            if let t = read(query(user, service: s, synchronizable: false, dataProtection: false)) {
                save(token: t, user: user)
                return t
            }
        }
        return nil
    }

    private static func read(_ base: [String: Any]) -> String? {
        var q = base
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    /// Signing out removes the synced item (every device signs out) and any local copy.
    static func delete(user: String) { deleteAll(user: user) }

    private static func deleteAll(user: String) {
        for s in Set(legacyServices + [service]) {
            SecItemDelete(query(user, service: s, synchronizable: kSecAttrSynchronizableAny, dataProtection: true) as CFDictionary)
            SecItemDelete(query(user, service: s, synchronizable: kSecAttrSynchronizableAny, dataProtection: false) as CFDictionary)
        }
    }

    /// For tests: is the stored item an iCloud Keychain item?
    static func isSynchronizable(user: String) -> Bool {
        var q = query(user, service: service, synchronizable: true, dataProtection: true)
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(q as CFDictionary, nil) == errSecSuccess
    }
}
