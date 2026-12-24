# Apple TV profiles (tvOS multi-user)

Each Apple TV profile (Settings > Users and Accounts) sees **its own** library, saves, states, skins, settings and
Continue playing, from **its own** iCloud account. Switching profiles switches the data.

## Decision

Parlor uses the **User Management** capability with **Runs as Current User**, and adds its own identity check on top.

```xml
<key>com.apple.developer.user-management</key>
<array><string>runs-as-current-user</string></array>
```
(`Apple/Parlor/Support/Parlor-tvOS.entitlements`, used by the `ParlorTV` target only; iOS/macOS are untouched.)

Why this and not "map profiles yourself":

- Apple's docs ([Supporting multiple users in your tvOS app](https://developer.apple.com/documentation/tvservices/supporting-multiple-users-in-your-tvos-app), [Personalizing your app for each user](https://developer.apple.com/documentation/tvservices/personalizing-your-app-for-each-user-on-apple-tv), WWDC20 10645, WWDC22 110384) say the entitlement "grants your app access to data for the current user in keychain, preferences, iCloud, and Game Center". Games "with individual progress" need only Runs as Current User. No code changes are required for UserDefaults, Keychain, files or CloudKit: the OS runs the app *as* that user.
- Parlor's data is personal (saves, states, a private CloudKit database). It is exactly the case the capability is for. A shared/"default user" model would show the household owner's library to everyone and write other people's saves into the owner's iCloud.
- The `get-current-user` style (`TVUserManager.currentUserIdentifier`, `userIdentifiersForCurrentProfile`, `presentProfilePreferencePanel…`) is the *profile-inside-one-account* pattern for media apps and is **deprecated since tvOS 16**. Neither `get-current-user` nor `userIdentifiers` appear in Apple's current docs, so we do not use them. We do not need `TVUserManager` at all.
- This is the same entitlement value Enter Space uses (`runs-as-current-user`), so both apps follow the active Apple TV profile the same way. The "user-independent keychain" variant was dropped on 2026-12-03 for that parity: Parlor never shares Keychain items across profiles anyway, so every item (the RetroAchievements token) stays per profile.

### What the OS does (from Apple's docs)

| Thing | Behaviour with Runs as Current User |
|---|---|
| UserDefaults, Keychain, local files | Separate per profile ("like iPhone"). Keychain items opt in to sharing only via `kSecUseUserIndependentKeychain`. |
| iCloud / CloudKit private DB, Game Center | The active profile's own account. |
| Switching profile | The app gets a short window to save (`applicationWillTerminate` / `willResignActive`), is terminated, and a foreground app is **relaunched as the new profile**. A process never changes profile. |
| CloudKit pushes for other profiles | May arrive; check `CKNotification.subscriptionOwnerUserRecordID`. Parlor's sync pulls on launch/foreground and ignores pushes for other users' data, because the ledger and engine only ever talk to the launch profile's account. |
| tvOS 15 and earlier | Single-user (default user). Parlor's minimum is tvOS 17, so this never applies. |
| Without the entitlement | App always runs as the default user; switching profiles has no effect on it. |

Not stated in Apple's pages (so treat as unverified): Guest behaviour, per-user storage limits, any approval requirement, Documents/Caches specifics.

## What Parlor adds on top (defence in depth)

The OS isolates the container, but "never mix profiles" is a hard rule, so Parlor also namespaces and verifies itself
(`Sources/Sync/Core/ProfileCore.swift`, `Sources/Sync/App/TVProfile.swift`):

- **Identity** = a SHA-256 fingerprint of the iCloud `ubiquityIdentityToken` (non-reversible, not an email or name). Provider is a protocol (`ProfileProvider`), with a fake in the tests.
- **Name on screen** (`ProfileName` in `ProfileCore.swift`): tvOS gives an app no name for the profile. `TVUserManager` only ever had opaque identifiers (deprecated since tvOS 16), CloudKit's user lookup is "no longer supported" since tvOS 17, and `UIDevice` names the box, not the person. So Parlor uses the name the person typed: **Your name** in Settings > Apple TV profiles, the same `netplay.playerName` friends see in a room, which iCloud key-value storage carries between that person's devices. With no name the words leave it out ("Loading your games", "This profile", "Switching profiles"). The fingerprint is never shown.
- **Files**: on tvOS `LibraryPaths.root` is `<base>/Profiles/<u-fingerprint>/` (ROMs, Covers, Saves, States, Databases, System, Sync ledger = change bookkeeping). The SwiftData library store is `…/Databases/library.store` inside that folder, with the private CloudKit database of that profile's account. iOS/macOS paths and stores are unchanged.
- **Base folder**: Application Support if writable, else Caches. Everything is re-downloadable from iCloud, so losing a purged cache costs a download, not data. Saves/states are uploaded as they change and on background/terminate (existing flush hooks).
- **Settings, UserDefaults, `@AppStorage`**: a `profile.owner` marker lives in the defaults. If the container's defaults were written by a different profile (only possible if the OS did not isolate, e.g. the entitlement was missing), they are wiped before use and the marker is re-claimed. This covers sync toggles, device id, netplay name, mirror settings, starter-pack-offered, skin choices.
- **Keychain**: the RetroAchievements token service name is suffixed with the profile namespace on tvOS.
- **Sync**: `SyncService` and `CKCloudStore` are built at launch from the launch profile's account; the ledger (change tokens, dirty set) is in the profile folder. The Enter Space folder mirror needs a user-picked folder, which tvOS can't offer, so it is effectively off there.
- **Mid-session change** (iCloud account switched while running, which the OS should turn into a relaunch): the UI freezes behind a "Switching to …" card telling the user to reopen Parlor. No sync or save runs against the new account in that process.
- **Guest / signed out of iCloud**: no identity, so Parlor is an ephemeral local-only session in a temp folder wiped at every launch. Nothing is shared, nothing is persisted, sync is off, Settings explains how to sign in.
- **First launch of a profile with an empty library**: the existing starter-pack offer appears, but only after that profile's first iCloud load completes (or it is offline/guest), so a library that is merely still arriving is never treated as empty. "Loading <name>'s games" ("Loading your games" without a name) shows meanwhile (never blocks more than ~20 s).
- **Offline**: the profile's cached folder and store are used as is; sync resumes when the network returns.

Settings > **Apple TV profiles** (tvOS only) shows the active profile, what belongs to it, storage used (this profile and other cached profiles), and *Clear this profile's local cache* (removes downloaded ROMs and covers only, except games the profile keeps downloaded; never saves, states or other profiles). Settings > iCloud > Keep games downloaded keeps this profile's games and newest saves on the Apple TV and fetches them again if the system purges Caches. There is no system "preference toggle" to offer: the only system-level setting is per-app in tvOS Settings and is the OS's, not ours.

## tvOS storage

Apple's old tvOS guidance (archived Programming Guide) allowed ~500 KB of UserDefaults and treated Caches as purgeable; only Caches/tmp were reliably writable. Parlor therefore: keeps settings tiny, treats ROMs/covers as a cache backed by iCloud, probes Application Support at launch and falls back to Caches, and never relies on local files being the only copy of anything that has synced. The one window where data is only local is before the first upload; Parlor flushes saves on resign/terminate and syncs soon after.

## What the owner must do

1. **Portal**: the User Management capability must be on the App ID `com.blainemiller.parlor` (id `8R79JFAKL7`; iCloud/CloudKit container `iCloud.com.blainemiller.parlor` is already enabled). In developer.apple.com > Certificates, Identifiers & Profiles > Identifiers > Parlor > Capabilities, tick **User Management** > save. Equivalent in the ASC API: `POST /v1/bundleIdCapabilities` with `capabilityType: USER_MANAGEMENT` for bundle id `8R79JFAKL7` (if your API key permits; not verified here). Apple documents no approval step, but a forum thread notes the capability may be restricted for *personal* (free) teams; the paid team `8ZVSPZYSVF` is fine.
2. Regenerate the tvOS provisioning profile (`-allowProvisioningUpdates` does it) so it includes the entitlement. If the portal capability is missing, the Release build fails at signing with "doesn't include the com.apple.developer.user-management entitlement"; that is the signal to do step 1.
3. Each person needs, on the Apple TV, a profile (Settings > Users and Accounts) **signed in to their own iCloud account** with iCloud Drive on. Parlor's CloudKit data lives in that account's private database for `iCloud.com.blainemiller.parlor`.

## Testing

- Unit tests (`swift test` in `Apple/Parlor`, `Tests/SyncTests/ProfileTests.swift`): gate decisions, two profiles with disjoint roots, leftover settings purged for a different profile, same-profile keep, guest ephemeral, mid-session switch freezing and recovering, cache clear touching only downloads and only the active profile.
- The tvOS Simulator cannot switch Apple TV users, and the multi-user entitlement only works on a physical device (Apple: "You must run this sample code project on a physical device"). The simulator run verifies launch, layout and the guest/signed-out path only.
- On the Apple TV (device `00008110-000A79E41482401E`, Release build installed): open Parlor as profile A and note the library and Settings > Apple TV profiles. Hold the TV button, switch to profile B (signed in to a different iCloud account): Parlor relaunches, shows "Loading B's games", then B's own library (or the starter-pack offer if B has none). Switch back: A's library, saves and Continue playing are unchanged. A profile without iCloud shows the Guest session.
- Verified: the Release build signs with the `user-management` entitlement (automatic provisioning accepted it), and the app installs. Not verified: actual profile switching on hardware, and whether a second iCloud account has data.


## Owner-feedback pass (build 9 on a real Apple TV)

- **Identity without iCloud Drive.** tvOS has no iCloud Drive and `FileManager.ubiquityIdentityToken` is tied to it, so a signed-in Apple TV can report no token. `SystemProfileProvider` now falls back to CloudKit's user record id (`CloudAccount`, at most a 4 s wait once at launch, hashed like the token). `SyncConfig.cloudKitAvailable` on tvOS follows that identity, so the SwiftData CloudKit store, `CKCloudStore` game-file transfer and Keep games downloaded all run. Needs a real Apple TV to confirm (the simulator has no iCloud account).
- **Storage** is unchanged: Application Support when writable, else Caches, everything re-downloadable; games download on demand when played.
- **Entitlements** (`Parlor-tvOS.entitlements`) match iOS/macOS: CloudKit, the same container, push (`aps-environment` is the tvOS spelling), plus iCloud key-value storage for preferences.
- **Keychain.** The RetroAchievements token is now an iCloud Keychain item with the same service name on every platform (the tvOS profile suffix is gone for the synced item; the OS keeps Keychain per profile under Runs as Current User). Items written by earlier builds are moved on first read.
- **Settings sync** is iCloud key-value storage (allowlist, newest edit wins, never per-device keys); it follows the Sync with iCloud switch.
- **Siri Remote as a controller** when no game controller is paired: see docs/UX.md, "Apple TV focus and remote".
