// SPDX-License-Identifier: AGPL-3.0-or-later
import CloudKit
import Foundation
#if os(iOS) || os(tvOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Silent-push plumbing for the CloudKit zone subscription (`CKCloudStore.ensureSubscription`). A push shows nothing and asks for no
/// permission; it only wakes the app so the sync pass runs within seconds of the other device's save. Registration needs the
/// `aps-environment` entitlement and `remote-notification` background mode, both already in the project.
enum PushRegistration {
    @MainActor static func register() {
        #if os(iOS) || os(tvOS)
        UIApplication.shared.registerForRemoteNotifications()
        #elseif os(macOS)
        NSApplication.shared.registerForRemoteNotifications()
        #endif
    }
}

#if os(iOS)
extension ParlorAppDelegate {
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        guard CKCloudStore.isOurs(userInfo) else { completionHandler(.noData); return }   // SwiftData's own mirroring handles its pushes itself
        nonisolated(unsafe) let done = completionHandler
        Task { @MainActor in await SyncService.shared.receivedPush(); done(.newData) }
    }
}
#elseif os(tvOS)
/// Apple TV needs a delegate only to receive the push; the app has no other use for one.
final class ParlorTVAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        guard CKCloudStore.isOurs(userInfo) else { completionHandler(.noData); return }
        nonisolated(unsafe) let done = completionHandler
        Task { @MainActor in await SyncService.shared.receivedPush(); done(.newData) }
    }
}
#elseif os(macOS)
final class ParlorMacAppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        guard CKCloudStore.isOurs(userInfo) else { return }
        Task { @MainActor in await SyncService.shared.receivedPush() }
    }
}
#endif
