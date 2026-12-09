// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

final class SystemRegistryTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    func testLaunchListIsPresent() {
        for id in ["nes", "snes", "n64", "psx", "psp", "genesis", "atari7800", "gb", "gba", "nds"] {
            XCTAssertNotNil(SystemRegistry.system(id), "launch system \(id) missing")
        }
        XCTAssertNil(SystemRegistry.system("parlor"), "the placeholder 'Originals' system must not be listed")
    }

    func testIDsAreUnique() {
        XCTAssertEqual(Set(SystemRegistry.systems.map(\.id)).count, SystemRegistry.systems.count)
        XCTAssertEqual(Set(SystemRegistry.cores.map(\.id)).count, SystemRegistry.cores.count)
    }

    func testEveryExtensionMapsToExactlyOneSystem() {
        var seen: [String: String] = [:]
        for s in SystemRegistry.systems {
            for e in s.extensions {
                XCTAssertEqual(e, e.lowercased())
                XCTAssertNil(seen[e], "extension .\(e) claimed by \(seen[e] ?? "") and \(s.id)")
                seen[e] = s.id
                XCTAssertEqual(SystemRegistry.system(forExtension: e)?.id, s.id)
            }
        }
    }

    func testEverySystemHasPlayableDataAndHonestStatus() {
        for s in SystemRegistry.systems {
            XCTAssertFalse(s.name.isEmpty); XCTAssertFalse(s.shortName.isEmpty)
            XCTAssertFalse(s.summary.isEmpty); XCTAssertFalse(s.extensions.isEmpty, s.id)
            XCTAssertFalse(s.hashDatabase.isEmpty, s.id); XCTAssertFalse(s.jitNote.isEmpty, s.id)
            XCTAssertTrue(s.accent.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil, s.id)
            if s.status != .shipping { XCTAssertFalse(s.statusNote.isEmpty, "\(s.id) must say why it is not shipping") }
            if s.bios.kind != .none { XCTAssertFalse(s.bios.files.isEmpty, "\(s.id) must name the exact BIOS files") }
            if s.bios.kind == .required { XCTAssertTrue(s.bios.note.lowercased().contains("import your own"), s.id) }
        }
    }

    func testDefaultAndAlternateCoresExistAndServeTheSystem() {
        for s in SystemRegistry.systems {
            for cid in [s.defaultCore] + s.alternates {
                guard let c = SystemRegistry.core(cid) else { XCTFail("\(s.id): core \(cid) not in registry"); continue }
                XCTAssertTrue(c.systems.contains(s.id), "\(cid) does not list \(s.id)")
            }
            guard let c = SystemRegistry.core(s.defaultCore) else { continue }
            XCTAssertTrue(SystemRegistry.isCoreLicenseAllowed(c), "\(c.id): \(c.license)")
            // A system that ships must have a bundled default core; a planned one must not pretend to.
            if s.status == .shipping || s.status == .experimental { XCTAssertTrue(c.bundled, "\(s.id) ships without a bundled core") }
            if s.status == .planned { XCTAssertFalse(c.bundled, "\(s.id) is planned but its core is bundled") }
        }
    }

    func testEveryCoreLicenseIsAllowedAndSystemsExist() {
        for c in SystemRegistry.cores {
            XCTAssertTrue(SystemRegistry.isCoreLicenseAllowed(c), "\(c.id): \(c.license)")
            for sid in c.systems where sid != "parlor" { XCTAssertNotNil(SystemRegistry.system(sid), "\(c.id) lists unknown system \(sid)") }
        }
        XCTAssertFalse(SystemRegistry.isLicenseAllowed("GPL-2.0-only"))
        XCTAssertFalse(SystemRegistry.isLicenseAllowed("LicenseRef-NonCommercial"))
    }

    func testNoBundledCoreIsLeftWithoutAJob() {
        for c in SystemRegistry.cores where c.bundled && !c.systems.contains("parlor") {
            XCTAssertTrue(SystemRegistry.systems.contains { $0.defaultCore == c.id }, "\(c.id) is bundled but is nobody's default (bloat)")
        }
    }

    func testBundledMatchesShippableList() throws {
        let text = try String(contentsOf: root.appendingPathComponent("scripts/shippable-cores.txt"), encoding: .utf8)
        let listed = Set(text.split(separator: "\n").filter { !$0.hasPrefix("#") }.map { String($0).trimmingCharacters(in: .whitespaces) })
        // Ruffle is bundled as web resources, not as a libretro framework, so it is not in the embed list.
        let bundled = Set(SystemRegistry.cores.filter(\.bundled).filter { !SystemRegistry.webRuntimeCores.contains($0.id) }.map(\.id))
        XCTAssertEqual(listed, bundled)
    }

    func testAccentsAreNeverYellowOrGold() {
        for s in SystemRegistry.systems {
            let v = UInt32(s.accent.dropFirst(), radix: 16)!
            let r = Double((v >> 16) & 255) / 255, g = Double((v >> 8) & 255) / 255, b = Double(v & 255) / 255
            let mx = max(r, g, b), mn = min(r, g, b)
            guard mx - mn > 0.08 else { continue }  // greys are fine
            var h: Double
            if mx == r { h = 60 * ((g - b) / (mx - mn)).truncatingRemainder(dividingBy: 6) }
            else if mx == g { h = 60 * ((b - r) / (mx - mn) + 2) } else { h = 60 * ((r - g) / (mx - mn) + 4) }
            if h < 0 { h += 360 }
            XCTAssertFalse(h >= 38 && h <= 75, "\(s.id) accent \(s.accent) is yellow/gold (hue \(h))")
        }
    }

    func testJSONMirrorMatchesSwift() throws {
        let file = try Data(contentsOf: root.appendingPathComponent("data/systems.json"))
        let want = try SystemRegistry.jsonData()
        XCTAssertEqual(file, want, "data/systems.json is stale: run scripts/gen-systems-json.sh")
        let doc = try JSONDecoder().decode(SystemRegistry.Document.self, from: file)
        XCTAssertEqual(doc.systems, SystemRegistry.systems)
    }

    func testCoreCatalogShowsSystemsAndDefaults() {
        let rows = CoreCatalog.entries(installed: { _ in true })
        let mgba = rows.first { $0.id == "mgba" }
        XCTAssertEqual(mgba?.systems.map(\.id), ["gb", "gbc", "gba"])
        XCTAssertEqual(mgba?.defaultFor.map(\.id), ["gb", "gbc", "gba"])
        let clown = rows.first { $0.id == "clownmdemu" }
        XCTAssertEqual(clown?.defaultFor.map(\.id), ["genesis"])
        let blast = rows.first { $0.id == "blastem" }  // buildable alternate: plays SMS too, default for nothing, not bundled
        XCTAssertEqual(blast?.defaultFor.map(\.id), [])
        XCTAssertTrue(blast?.systems.map(\.id).contains("sms") ?? false)
        XCTAssertEqual(blast?.core.bundled, false)
        XCTAssertNil(rows.first { $0.core.systems.contains("parlor") }, "internal core must not appear in the Cores list")
        // bundled cores come before planned ones
        let firstUnbundled = rows.firstIndex { !$0.core.bundled } ?? rows.count
        XCTAssertTrue(rows[firstUnbundled...].allSatisfy { !$0.core.bundled })
    }
}

final class SystemLooksTests: XCTestCase {
    private var root: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() }

    func testEverySystemHasOneLookAndNothingExtra() {
        XCTAssertEqual(Set(SystemLooks.all.map(\.id)), Set(SystemRegistry.systems.map(\.id)))
        XCTAssertEqual(SystemLooks.all.count, SystemRegistry.systems.count)
    }

    func testJSONMirrorMatchesSwift() throws {
        let file = try Data(contentsOf: root.appendingPathComponent("data/system-looks.json"))
        XCTAssertEqual(file, try SystemLooks.jsonData(), "data/system-looks.json is stale: run scripts/gen-systems-json.sh")
    }

    func testNoColourIsYellowOrGold() {
        func hue(_ hex: String) -> Double? {
            let v = UInt32(hex.dropFirst(), radix: 16)!
            let r = Double((v >> 16) & 255) / 255, g = Double((v >> 8) & 255) / 255, b = Double(v & 255) / 255
            let mx = max(r, g, b), mn = min(r, g, b)
            guard mx - mn > 0.12 else { return nil }
            var h: Double
            if mx == r { h = 60 * ((g - b) / (mx - mn)).truncatingRemainder(dividingBy: 6) }
            else if mx == g { h = 60 * ((b - r) / (mx - mn) + 2) } else { h = 60 * ((r - g) / (mx - mn) + 4) }
            if h < 0 { h += 360 }
            return h
        }
        for l in SystemLooks.all {
            let all = [l.shell.body, l.shell.shade, l.shell.plate, l.shell.ink] + l.palette
            for c in all { if let h = hue(c) { XCTAssertFalse(h >= 38 && h <= 75, "\(l.id) \(c) is yellow/gold (hue \(h))") } }
        }
    }

    func testMediaSpecsAreSane() {
        for l in SystemLooks.all {
            XCTAssertEqual(l.media.label.count, 4, l.id)
            XCTAssertTrue(l.media.label.allSatisfy { $0 >= 0 && $0 <= 1 }, l.id)
            XCTAssertTrue(l.media.label[0] + l.media.label[2] <= 1.0 && l.media.label[1] + l.media.label[3] <= 1.0, "\(l.id) label leaves the body")
            XCTAssertTrue((0.5...2).contains(l.media.aspect), l.id)
            XCTAssertTrue(l.palette.count >= 4 && l.palette.count <= 8, l.id)
            XCTAssertFalse(l.chime.notes.isEmpty, l.id)
        }
    }
}
