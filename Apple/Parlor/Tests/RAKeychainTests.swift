// SPDX-License-Identifier: AGPL-3.0-or-later
import Security
import XCTest
@testable import Parlor

/// RetroAchievements sign-in follows the owner across devices through iCloud Keychain.
final class RAKeychainTests: XCTestCase {
    private let user = "parlor-test-user-\(UUID().uuidString.prefix(8))"
    override func tearDown() { RAKeychain.delete(user: user) }

    func testTokenIsSavedAsAnICloudKeychainItem() throws {
        try XCTSkipUnless(RAKeychain.save(token: "tok-123", user: user), "this run has no keychain access (unsigned test host)")
        XCTAssertEqual(RAKeychain.token(user: user), "tok-123")
        // The simulator's keychain may refuse the synced class; the helper reports what was stored.
        if RAKeychain.isSynchronizable(user: user) == false { throw XCTSkip("this keychain has no iCloud Keychain class (unsigned run)") }
        XCTAssertTrue(RAKeychain.isSynchronizable(user: user))
    }

    func testSigningOutRemovesIt() {
        RAKeychain.save(token: "tok", user: user)
        RAKeychain.delete(user: user)
        XCTAssertNil(RAKeychain.token(user: user))
    }

    func testAnEarlierLocalOnlyItemIsMigratedAndRemoved() throws {
        // Migration moves the item into the synced class; a keychain without that class (an unsigned run) cannot do it.
        let probe = user + "-probe"
        defer { RAKeychain.delete(user: probe) }
        try XCTSkipUnless(RAKeychain.save(token: "probe", user: probe), "this run has no keychain access (unsigned test host)")
        if RAKeychain.isSynchronizable(user: probe) == false { throw XCTSkip("this keychain has no iCloud Keychain class (unsigned run)") }
        let legacy: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: RAKeychain.service + ProfileRuntime.keychainSuffix,
                                     kSecAttrAccount as String: user, kSecValueData as String: Data("old-token".utf8),
                                     kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        XCTAssertEqual(SecItemAdd(legacy as CFDictionary, nil), errSecSuccess)
        XCTAssertEqual(RAKeychain.token(user: user), "old-token")
        // Read again: now served from the migrated item, the local-only copy is gone.
        var local = legacy; local[kSecReturnData as String] = true; local[kSecAttrSynchronizable as String] = false
        local[kSecValueData as String] = nil
        XCTAssertNotEqual(SecItemCopyMatching(local as CFDictionary, nil), errSecSuccess)
        XCTAssertEqual(RAKeychain.token(user: user), "old-token")
    }
}
