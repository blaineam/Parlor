// SPDX-License-Identifier: AGPL-3.0-or-later
//
// "Test connection" for Online play. Runs ONLY when the player taps the button: nothing here is called at launch or while a game runs.
// It sends the smallest possible thing and no personal data (no nickname, no game name, no device name):
//   PSP: opens a TCP connection to the server's Ad Hoc port and closes it again.
//   DS : asks the DNS server for one name (nas.nintendowifi.net) over UDP and reads the answer.
// "Reachable" is not "your game will work": the game decides that. The result says so.
import Foundation
import Network

enum OnlineProbe {
    struct Outcome: Equatable, Sendable {
        enum Kind: Sendable { case ok, down, notFound, odd }
        let kind: Kind
        /// Plain-language line for the player.
        let message: String
        /// The address a name resolved to, when it did (cached so the game does not have to look it up again).
        var resolved: String? = nil
    }

    static func test(system: OnlineSystem, host: String, timeout: TimeInterval = 5) async -> Outcome {
        let ip = await Task.detached { OnlineResolve.ipv4(host) }.value
        switch system {
        case .psp:
            guard let ip else { return Outcome(kind: .notFound, message: "Could not find \(host). Check the spelling and your internet connection.") }
            let r = await tcp(ip, port: OnlineCatalog.pspPort, timeout: timeout)
            switch r {
            case .ready: return Outcome(kind: .ok, message: "\(host) is answering on the Ad Hoc port. Whether a game can use it depends on the game and on other players being on the same server.", resolved: ip)
            case .refused: return Outcome(kind: .down, message: "\(host) was found but is not accepting Ad Hoc connections right now. The server may be down or may have moved.", resolved: ip)
            case .timedOut: return Outcome(kind: .down, message: "No answer from \(host) within \(Int(timeout)) seconds. The server may be down, or your network may block it.", resolved: ip)
            }
        case .nds:
            guard let ip else { return Outcome(kind: .notFound, message: "That does not look like a DNS server address. Use four numbers, like 178.62.43.212.") }
            guard let answers = await dnsAsk(ip, timeout: timeout) else {
                return Outcome(kind: .down, message: "No answer from the DNS server \(host) within \(Int(timeout)) seconds. It may be down, or your network may block it (some providers do).")
            }
            if answers.isEmpty { return Outcome(kind: .odd, message: "\(host) answered but does not know the Nintendo Wi-Fi Connection address. It is probably not a Wi-Fi Connection server.", resolved: ip) }
            return Outcome(kind: .ok, message: "\(host) answers for the Nintendo Wi-Fi Connection address. Whether a game can use it depends on the game and on other players being on the same server.", resolved: ip)
        }
    }

    // MARK: transport

    private enum TCPResult { case ready, refused, timedOut }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock(); private var done = false
        func fire(_ body: () -> Void) { lock.lock(); let first = !done; done = true; lock.unlock(); if first { body() } }
    }

    private static func tcp(_ host: String, port: Int, timeout: TimeInterval) async -> TCPResult {
        await withCheckedContinuation { (k: CheckedContinuation<TCPResult, Never>) in
            let c = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: UInt16(port))!, using: .tcp)
            let once = Once()
            let q = DispatchQueue(label: "parlor.online.probe")
            c.stateUpdateHandler = { s in
                switch s {
                case .ready: once.fire { c.cancel(); k.resume(returning: .ready) }
                case .failed, .waiting: once.fire { c.cancel(); k.resume(returning: .refused) }
                default: break
                }
            }
            q.asyncAfter(deadline: .now() + timeout) { once.fire { c.cancel(); k.resume(returning: .timedOut) } }
            c.start(queue: q)
        }
    }

    /// nil = no answer in time; [] = an answer without an address; else the addresses.
    private static func dnsAsk(_ server: String, timeout: TimeInterval) async -> [String]? {
        await withCheckedContinuation { (k: CheckedContinuation<[String]?, Never>) in
            let c = NWConnection(host: NWEndpoint.Host(server), port: 53, using: .udp)
            let once = Once()
            let q = DispatchQueue(label: "parlor.online.dns")
            c.stateUpdateHandler = { s in
                switch s {
                case .ready:
                    c.send(content: OnlineDNS.query(), completion: .contentProcessed { _ in })
                    c.receiveMessage { data, _, _, _ in
                        once.fire { c.cancel(); k.resume(returning: data.map { OnlineDNS.parseA($0) ?? [] }) }
                    }
                case .failed, .waiting: once.fire { c.cancel(); k.resume(returning: nil) }
                default: break
                }
            }
            q.asyncAfter(deadline: .now() + timeout) { once.fire { c.cancel(); k.resume(returning: nil) } }
            c.start(queue: q)
        }
    }
}
