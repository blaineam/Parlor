// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Observation
import SwiftData

/// Browses the owner's RomM server and brings a game onto this device. The catalogue lives in memory only: it is never written to
/// the library, never synced and never sent anywhere. A game becomes a library entry when it is downloaded.
@MainActor @Observable
final class RommService {
    static let shared = RommService()

    enum Phase: Equatable { case notConfigured, loading, ready, failed(String) }

    private(set) var phase: Phase = RommConfig.isConfigured ? .loading : .notConfigured
    private(set) var platforms: [RommPlatform] = []
    private(set) var items: [RommRom] = []
    private(set) var total = 0
    private(set) var loadingMore = false
    private(set) var version: String?
    var selectedPlatform: Int?
    var search = ""
    /// 0...1 per RomM game id while it downloads or imports.
    private(set) var progress: [Int: Double] = [:]
    private(set) var failures: [Int: String] = [:]

    @ObservationIgnored private var client: RommClient?
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var covers = NSCache<NSNumber, NSData>()

    var isConfigured: Bool { RommConfig.isConfigured }
    var hasMore: Bool { items.count < total }

    /// A short stable tag for the configured server, kept on downloaded games so a second tap finds them.
    var serverTag: String { RommGameName.serverTag(RommConfig.parsedAddress?.base.absoluteString ?? RommConfig.address) }

    // MARK: connect

    /// Checks the address and the account against the server, and keeps them only if they work. Returns a readable problem, or nil.
    func connect(address text: String, username: String, password: String) async -> String? {
        let addr: RommAddress
        switch RommAddress.parse(text) {
        case .failure(let e): return e.localizedText
        case .success(let a): addr = a
        }
        guard !username.isEmpty, !password.isEmpty else { return String(localized: "Type your RomM user name and password.") }
        let c = RommClient(address: addr, username: username, password: password)
        do {
            let hb = try await c.heartbeat()
            try await c.signIn()
            let all = try await c.platforms()
            RommConfig.save(address: addr.base.absoluteString, username: username, password: password)
            client = c; version = hb.version; platforms = RommPlatformMap.runnable(all); items = []; total = 0; selectedPlatform = nil
            phase = .ready
            return nil
        } catch let e as RommError { return e.localizedText }
        catch { return error.localizedDescription }
    }

    func disconnect() {
        RommConfig.clear(); client = nil; platforms = []; items = []; total = 0; selectedPlatform = nil; version = nil; progress = [:]; failures = [:]
        covers.removeAllObjects(); phase = .notConfigured
    }

    private func makeClient() -> RommClient? {
        if let client { return client }
        guard let a = RommConfig.parsedAddress, let p = RommConfig.password, !RommConfig.username.isEmpty else { return nil }
        let c = RommClient(address: a, username: RommConfig.username, password: p); client = c; return c
    }

    // MARK: browse

    func refreshPlatforms() async {
        guard let c = makeClient() else { phase = .notConfigured; return }
        phase = .loading
        do {
            platforms = RommPlatformMap.runnable(try await c.platforms())
            if let s = selectedPlatform, !platforms.contains(where: { $0.id == s }) { selectedPlatform = nil }
        } catch let e as RommError { phase = .failed(e.localizedText) }
        catch { phase = .failed(error.localizedDescription) }
    }

    /// Loads the first page for the chosen platform and search (the platform "All" asks for each runnable platform's games together).
    func loadItems() async {
        guard let c = makeClient() else { return }
        loadGeneration += 1; let gen = loadGeneration
        items = []; total = 0; phase = .loading
        do {
            let page = try await c.roms(platformID: selectedPlatform, search: search, offset: 0)
            guard gen == loadGeneration else { return }
            items = visible(page.items); total = page.total ?? page.items.count
            consumed = page.items.count
            phase = .ready
        } catch let e as RommError { if gen == loadGeneration { phase = .failed(e.localizedText) } }
        catch { if gen == loadGeneration { phase = .failed(error.localizedDescription) } }
    }

    @ObservationIgnored private var consumed = 0   // how many entries the server has handed over (hidden ones count: the offset is the server's)

    func loadMore() async {
        guard let c = makeClient(), hasMoreOnServer, !loadingMore else { return }
        loadingMore = true; defer { loadingMore = false }
        let gen = loadGeneration
        do {
            let page = try await c.roms(platformID: selectedPlatform, search: search, offset: consumed)
            guard gen == loadGeneration else { return }
            items += visible(page.items); consumed += page.items.count
            if page.items.isEmpty { total = consumed }
        } catch let e as RommError { phase = .failed(e.localizedText) } catch {}
    }

    private var hasMoreOnServer: Bool { consumed < total }

    /// Only games Parlor can run and the server can send.
    func visible(_ roms: [RommRom]) -> [RommRom] {
        roms.filter { $0.isDownloadable && RommPlatformMap.systemID(forSlug: $0.platformSlug) != nil }
    }

    // MARK: covers

    func cover(for rom: RommRom) async -> Data? {
        if let d = covers.object(forKey: NSNumber(value: rom.id)) { return d as Data }
        guard let c = makeClient() else { return nil }
        let path = rom.pathCoverSmall.isEmpty ? rom.pathCoverLarge : rom.pathCoverSmall
        guard !path.isEmpty, let d = await c.cover(serverPath: path) else { return nil }
        covers.setObject(d as NSData, forKey: NSNumber(value: rom.id)); return d
    }

    // MARK: on this device

    func localGame(for rom: RommRom, in games: [Game]) -> Game? {
        let key = rom.libraryKey(server: serverTag)
        return games.first { $0.sourceURL == key && ($0.romURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false) }
    }

    /// Downloads a game from the server, imports it like any dropped file (zips, discs and multi-disc sets included) and returns it.
    func bringToDevice(_ rom: RommRom, context: ModelContext, games: [Game]) async throws -> Game {
        if let g = localGame(for: rom, in: games) { return g }
        guard let c = makeClient() else { throw RommError.badCredentials }
        guard progress[rom.id] == nil else { throw RommError.cancelled }
        let staging = LibraryPaths.dir("RommStaging").appendingPathComponent(String(rom.id), isDirectory: true)
        try? FileManager.default.removeItem(at: staging)
        progress[rom.id] = 0; failures[rom.id] = nil
        defer { progress[rom.id] = nil; try? FileManager.default.removeItem(at: staging) }
        do {
            if let free = SyncService.freeBytes(at: staging), rom.sizeBytes > 0, Int64(rom.sizeBytes) * 2 > free { throw RommDeviceError.noSpace }
            let file = try await c.download(rom, into: staging) { [weak self] p in Task { @MainActor in if self?.progress[rom.id] != nil { self?.progress[rom.id] = p * 0.9 } } }
            progress[rom.id] = 0.9
            let r = await Importer.importFiles([file], into: context)
            let key = rom.libraryKey(server: serverTag)
            guard let game = r.added.first else {
                // The same dump is already in the library (maybe added by hand): use it.
                if r.duplicates > 0, let existing = existingMatch(for: rom, in: games) { existing.sourceURL = key; try? context.save(); return existing }
                if let why = r.reasons.first?.reason { throw RommDeviceError.notPlayable(why) }
                throw RommDeviceError.notPlayable(String(localized: "Parlor couldn't read this game."))
            }
            game.sourceURL = key
            if let d = await cover(for: rom) { applyCover(d, to: game) }
            try? context.save()
            return game
        } catch {
            let text = (error as? RommError)?.localizedText ?? (error as? RommDeviceError)?.localizedText ?? error.localizedDescription
            if (error as? RommError) != .cancelled { failures[rom.id] = text }
            throw error
        }
    }

    private func existingMatch(for rom: RommRom, in games: [Game]) -> Game? {
        guard let sys = RommPlatformMap.systemID(forSlug: rom.platformSlug) else { return nil }
        let t = TitleCleaner.fromFileName(rom.fsNameNoExt.isEmpty ? rom.fsName : rom.fsNameNoExt).lowercased()
        return games.first { $0.systemID == sys && $0.title.lowercased() == t }
    }

    private func applyCover(_ data: Data, to game: Game) {
        guard !game.coverIsCustom || game.coverFileName.isEmpty else { return }
        let name = "romm-\(game.id.uuidString).jpg"
        let url = ArtworkService.coversDirectory().appendingPathComponent(name)
        guard (try? data.write(to: url, options: .atomic)) != nil else { return }
        game.coverFileName = name; game.coverIsCustom = true; game.customCoverData = data
        ArtworkRevision.shared.value += 1
    }
}

enum RommDeviceError: Error {
    case noSpace
    case notPlayable(String)
    var localizedText: String {
        switch self {
        case .noSpace: String(localized: "There isn't enough free space on this device for this game.")
        case .notPlayable(let why): why
        }
    }
}

// MARK: readable errors (the Core types carry English fallbacks; the app shows the translated text)

extension RommError {
    var localizedText: String {
        switch self {
        case .notRomm: String(localized: "That address answered, but it doesn't look like a RomM server.")
        case .unreachable(let m): String(format: String(localized: "Couldn't reach the server: %@"), m)
        case .transportBlocked: String(localized: "Plain http:// only works to addresses on your local network. Use the server's IP address, a .local name, or an https:// address.")
        case .badCredentials: String(localized: "The user name or password isn't right. If your RomM only signs in with SSO, create a local user for Parlor in RomM.")
        case .accountDisabled: String(localized: "That RomM account is disabled.")
        case .forbidden: String(localized: "That RomM account can't view games (it needs the View ROMs and View platforms permissions).")
        case .noFile: String(localized: "RomM has no file for this game.")
        case .server(let c): String(format: String(localized: "The server answered with an error (%d)."), c)
        case .badResponse: String(localized: "The server's answer wasn't what RomM sends. Check the address (and the path, if RomM is behind a proxy).")
        case .cancelled: String(localized: "Cancelled.")
        }
    }
}

extension RommAddressError {
    var localizedText: String {
        switch self {
        case .empty: String(localized: "Type the address of your RomM server.")
        case .invalid: String(localized: "That doesn't look like a web address.")
        case .unsupportedScheme: String(localized: "Use an http:// or https:// address.")
        case .credentialsInURL: String(localized: "Leave the user name and password out of the address; type them in their own fields.")
        case .plainHTTPNotAllowed(let h): String(format: String(localized: "%@ is not on your local network, so Parlor needs https:// to protect your password."), h)
        case .tailscaleAddress(let h): String(format: String(localized: "%@ is a Tailscale address. Use your Tailscale name, like machine.tailnet.ts.net, or turn on tailscale serve for https."), h)
        }
    }
}
