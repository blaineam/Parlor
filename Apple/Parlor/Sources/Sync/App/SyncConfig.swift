// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Security
import SwiftData

/// Where and whether we sync. Everything is opt-in; with sync off the app never touches CloudKit.
enum SyncConfig {
    /// `iCloud.<bundle id>`: follows the bundle identifier in project.yml, so renaming the app renames the container.
    static var containerID: String { "iCloud.\(Bundle.main.bundleIdentifier ?? "com.blainemiller.parlor")" }

    static let enabledKey = "sync.enabled"
    static let romsKey = "sync.roms"
    static let cellularKey = "sync.cellular"
    static var enabled: Bool { get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true } set { UserDefaults.standard.set(newValue, forKey: enabledKey) } }
    static var syncROMs: Bool { UserDefaults.standard.object(forKey: romsKey) as? Bool ?? true }
    static var allowCellular: Bool { UserDefaults.standard.bool(forKey: cellularKey) }

    /// Development override: a folder both "devices" can see (simulators, or a Mac with a shared directory).
    static var folderOverride: URL? {
        let a = ProcessInfo.processInfo.arguments
        if let i = a.firstIndex(of: "--sync-folder"), i + 1 < a.count { return URL(fileURLWithPath: a[i + 1]) }
        if let p = ProcessInfo.processInfo.environment["PARLOR_SYNC_FOLDER"] { return URL(fileURLWithPath: p) }
        return nil
    }

    /// An iCloud account is signed in and this build carries the iCloud entitlement. (Without the entitlement
    /// `ubiquityIdentityToken` is nil, so unsigned/unprovisioned builds quietly stay local instead of crashing in CloudKit.)
    static var cloudKitAvailable: Bool {
        #if os(tvOS)
        // The profile identity already asked iCloud (token, else CloudKit) who is signed in; a guest has no account to sync with.
        return ProfileRuntime.identity.isAccount && hasCloudKitEntitlement
        #else
        return FileManager.default.ubiquityIdentityToken != nil && hasCloudKitEntitlement
        #endif
    }

    /// A signed-in iCloud account is not enough: SwiftData traps if the binary lacks the CloudKit entitlement (unsandboxed
    /// debug builds, ad-hoc signed copies). Read the entitlement from our own signature.
    static var hasCloudKitEntitlement: Bool {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil),
              let v = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-services" as CFString, nil) as? [String] else { return false }
        return v.contains("CloudKit") || v.contains("CloudKit-Anonymous")
        #else
        return true
        #endif
    }

    static var deviceID: String {
        if let s = UserDefaults.standard.string(forKey: "sync.deviceID") { return s }
        let s = UUID().uuidString; UserDefaults.standard.set(s, forKey: "sync.deviceID"); return s
    }
    static var deviceName: String {
        #if os(macOS)
        return Host.current().localizedName ?? "Mac"
        #elseif os(tvOS)
        return "Apple TV"
        #else
        return UIDeviceName.value
        #endif
    }

    /// SwiftData container for the library. Library metadata rides SwiftData+CloudKit (private DB) when sync is on.
    static func makeContainer() -> ModelContainer {
        #if DEBUG
        let scratch = ProcessInfo.processInfo.environment["PARLOR_DATA_ROOT"]   // scratch library: own store, never CloudKit
        let useCK = enabled && cloudKitAvailable && folderOverride == nil && scratch == nil
        #else
        let useCK = enabled && cloudKitAvailable && folderOverride == nil
        #endif
        #if os(tvOS)
        // One store per Apple TV profile, under that profile's folder (never the shared default.store).
        let storeURL: URL? = LibraryPaths.databases.appendingPathComponent("library.store")
        #else
        #if DEBUG
        let storeURL: URL? = scratch.map { URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent("library.store") }
        #else
        let storeURL: URL? = nil
        #endif
        #endif
        func config(_ db: ModelConfiguration.CloudKitDatabase) -> ModelConfiguration {
            if let storeURL { return ModelConfiguration("Library", url: storeURL, cloudKitDatabase: db) }
            return ModelConfiguration(cloudKitDatabase: db)
        }
        if useCK, let c = try? ModelContainer(for: Game.self, configurations: config(.private(containerID))) { return c }
        do { return try ModelContainer(for: Game.self, configurations: config(.none)) }
        catch { fatalError("Library failed to open: \(error)") }
    }
}

#if !os(macOS)
import UIKit
enum UIDeviceName { static var value: String { UIDevice.current.name } }
#endif
