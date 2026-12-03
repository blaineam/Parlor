// SPDX-License-Identifier: AGPL-3.0-or-later
import Compression
import XCTest

/// All fixtures are generated here from synthetic bytes. No real game data is ever used.
final class ImportPipelineTests: XCTestCase {
    // MARK: zip builder (stored or deflate; optional zip64)
    struct Spec { var name: String; var data: Data; var deflate = false; var zip64 = false; var badCRC = false }

    static func le(_ v: UInt64, _ n: Int) -> [UInt8] { (0..<n).map { UInt8((v >> (8 * UInt64($0))) & 255) } }

    static func deflate(_ d: Data) -> Data {
        var out = Data()
        let cap = 1 << 16
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: cap), dummy = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer { dst.deallocate(); dummy.deallocate() }
        var s = compression_stream(dst_ptr: dummy, dst_size: 0, src_ptr: UnsafePointer(dummy), src_size: 0, state: nil)
        compression_stream_init(&s, COMPRESSION_STREAM_ENCODE, COMPRESSION_ZLIB)
        defer { compression_stream_destroy(&s) }
        d.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            s.src_ptr = src.bindMemory(to: UInt8.self).baseAddress ?? UnsafePointer(dummy); s.src_size = d.count
            while true {
                s.dst_ptr = dst; s.dst_size = cap
                let st = compression_stream_process(&s, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                out.append(dst, count: cap - s.dst_size)
                if st == COMPRESSION_STATUS_END || st == COMPRESSION_STATUS_ERROR { break }
            }
        }
        return out
    }

    static func zip(_ specs: [Spec]) -> Data {
        var out = Data(), central = Data()
        var anyZip64 = false
        for sp in specs {
            let payload = sp.deflate ? deflate(sp.data) : sp.data
            var crc = CRC32Stream(); crc.update(sp.data)
            let crcv = sp.badCRC ? crc.value ^ 1 : crc.value
            let nm = Array(sp.name.utf8)
            let offset = out.count
            out += Data(le(0x04034b50, 4) + le(20, 2) + le(0, 2) + le(sp.deflate ? 8 : 0, 2) + le(0, 4) + le(UInt64(crcv), 4) + le(UInt64(payload.count), 4) + le(UInt64(sp.data.count), 4) + le(UInt64(nm.count), 2) + le(0, 2) + nm)
            out += payload
            var extra: [UInt8] = []
            var cs = UInt64(payload.count), us = UInt64(sp.data.count)
            if sp.zip64 { anyZip64 = true; extra = le(1, 2) + le(16, 2) + le(us, 8) + le(cs, 8); cs = 0xFFFF_FFFF; us = 0xFFFF_FFFF }
            central += Data(le(0x02014b50, 4) + le(45, 2) + le(20, 2) + le(0, 2) + le(sp.deflate ? 8 : 0, 2) + le(0, 4) + le(UInt64(crcv), 4) + le(cs, 4) + le(us, 4) + le(UInt64(nm.count), 2) + le(UInt64(extra.count), 2) + le(0, 2) + le(0, 2) + le(0, 2) + le(0, 4) + le(UInt64(offset), 4) + nm + extra)
        }
        let cdOffset = out.count
        out += central
        if anyZip64 {
            let z64 = out.count
            out += Data(le(0x06064b50, 4) + le(44, 8) + le(45, 2) + le(45, 2) + le(0, 4) + le(0, 4) + le(UInt64(specs.count), 8) + le(UInt64(specs.count), 8) + le(UInt64(central.count), 8) + le(UInt64(cdOffset), 8))
            out += Data(le(0x07064b50, 4) + le(0, 4) + le(UInt64(z64), 8) + le(1, 4))
            out += Data(le(0x06054b50, 4) + le(0, 2) + le(0, 2) + le(0xFFFF, 2) + le(0xFFFF, 2) + le(0xFFFF_FFFF, 4) + le(0xFFFF_FFFF, 4) + le(0, 2))
        } else {
            out += Data(le(0x06054b50, 4) + le(0, 2) + le(0, 2) + le(UInt64(specs.count), 2) + le(UInt64(specs.count), 2) + le(UInt64(central.count), 4) + le(UInt64(cdOffset), 4) + le(0, 2))
        }
        return out
    }

    var tmp: URL!
    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("parlor-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: tmp) }

    func write(_ d: Data, _ name: String = "a.zip") throws -> URL { let u = tmp.appendingPathComponent(name); try d.write(to: u); return u }
    func pseudo(_ n: Int) -> Data { var x: UInt32 = 12345; return Data((0..<n).map { _ in x = x &* 1664525 &+ 1013904223; return UInt8(x >> 24) }) }

    // MARK: zip
    func testStoredAndDeflateRoundTrip() throws {
        let a = pseudo(5000), b = Data(repeating: 7, count: 3_000_000)
        let url = try write(Self.zip([Spec(name: "a.bin", data: a), Spec(name: "dir/b.bin", data: b, deflate: true)]))
        let z = try ZipReader(url: url)
        XCTAssertEqual(z.entries.map(\.name), ["a.bin", "dir/b.bin"])
        let out = tmp.appendingPathComponent("out")
        try z.extract(z.entries[0], to: out)
        try z.extract(z.entries[1], to: out)
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("a.bin")), a)
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("dir/b.bin")), b)
    }
    func testZip64Directory() throws {
        let d = pseudo(2000)
        let z = try ZipReader(url: try write(Self.zip([Spec(name: "x.bin", data: d, deflate: true, zip64: true)])))
        XCTAssertEqual(z.entries[0].size, 2000)
        try z.extract(z.entries[0], to: tmp.appendingPathComponent("o"))
        XCTAssertEqual(try Data(contentsOf: tmp.appendingPathComponent("o/x.bin")), d)
    }
    func testZipSlipRejected() throws {
        for evil in ["../evil.bin", "/abs/evil.bin", "a/../../evil.bin", "C:/evil.bin", "..\\evil.bin"] {
            let z = try ZipReader(url: try write(Self.zip([Spec(name: evil, data: Data([1, 2, 3]))])))
            XCTAssertThrowsError(try z.extract(z.entries[0], to: tmp.appendingPathComponent("o")), evil) { XCTAssertEqual(($0 as? ZipReader.Failure), .unsafePath(evil)) }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("evil.bin").path))
        XCTAssertEqual(ZipReader.safeRelativePath("a//b/./c"), nil)
        XCTAssertEqual(ZipReader.safeRelativePath("a/b/c.bin"), "a/b/c.bin")
    }
    func testBombLimits() throws {
        let big = Data(repeating: 0, count: 4_000_000)
        let url = try write(Self.zip([Spec(name: "z.bin", data: big, deflate: true)]))
        var lim = ZipReader.Limits(); lim.ratioFloor = 1000; lim.maxRatio = 50
        let z = try ZipReader(url: url, limits: lim)
        XCTAssertThrowsError(try z.extract(z.entries[0], to: tmp.appendingPathComponent("o"))) { XCTAssertEqual(($0 as? ZipReader.Failure), .bomb("z.bin")) }
        var small = ZipReader.Limits(); small.maxEntryBytes = 1000; small.ratioFloor = 1 << 40
        let z2 = try ZipReader(url: url, limits: small)
        XCTAssertThrowsError(try z2.extract(z2.entries[0], to: tmp.appendingPathComponent("o2")))
        var few = ZipReader.Limits(); few.maxEntries = 1
        XCTAssertThrowsError(try ZipReader(url: try write(Self.zip([Spec(name: "a", data: Data([1])), Spec(name: "b", data: Data([2]))]), "two.zip"), limits: few))
    }
    func testDeclaredSizeLieAndCRC() throws {
        let url = try write(Self.zip([Spec(name: "c.bin", data: pseudo(100), badCRC: true)]))
        let z = try ZipReader(url: url)
        XCTAssertThrowsError(try z.extract(z.entries[0], to: tmp.appendingPathComponent("o"))) { XCTAssertEqual(($0 as? ZipReader.Failure), .crcMismatch("c.bin")) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("o/c.bin").path), "partial file removed")
        XCTAssertThrowsError(try ZipReader(url: try write(Data(repeating: 1, count: 100), "junk.zip")))
    }

    // MARK: hashing
    func testChunkedHashMatchesWholeAndSkips() throws {
        let d = pseudo(3 * (1 << 20) + 17)
        let u = try write(d, "big.bin")
        var whole = CRC32Stream(); whole.update(d)
        var trimmed = CRC32Stream(); trimmed.update(d.dropFirst(16))
        let h = try XCTUnwrap(StreamHash.hash(url: u, skip: 16, wantSHA1: true))
        XCTAssertEqual(h.crc32, whole.hex)
        XCTAssertEqual(h.crc32Skipped, trimmed.hex)
        XCTAssertEqual(h.size, Int64(d.count))
        XCTAssertEqual(h.sha1.count, 40)
        var c = CRC32Stream(); c.update(Data("1234".utf8)); c.update(Data("56789".utf8))
        XCTAssertEqual(c.hex, "CBF43926")
        var polls = 0
        XCTAssertNil(StreamHash.hash(url: u, isCancelled: { polls += 1; return polls > 1 }))
    }

    // MARK: cue / m3u / discs
    func testCueParseResolveRewrite() {
        let text = "FILE \"Game (Track 1).bin\" BINARY\n  TRACK 01 MODE2/2352\n    INDEX 01 00:00:00\nFILE \"Game (Track 2).bin\" BINARY\n  TRACK 02 AUDIO\n    INDEX 01 00:00:00\n"
        let sheet = CueSheet.parse(text)
        XCTAssertEqual(sheet.referencedFiles, ["Game (Track 1).bin", "Game (Track 2).bin"])
        XCTAssertEqual(sheet.entries[0].tracks, ["01 MODE2/2352"])
        let res = sheet.resolve(in: ["game (track 1).BIN", "Game (Track 2).bin", "Game.cue"])
        XCTAssertEqual(res, ["game (track 1).BIN", "Game (Track 2).bin"])
        XCTAssertTrue(sheet.rewritten(text, using: res).contains("FILE \"game (track 1).BIN\" BINARY"))
        // Single bin renamed: repaired by position.
        let one = CueSheet.parse("FILE \"old name.bin\" BINARY\n  TRACK 01 MODE2/2352\n")
        XCTAssertEqual(one.resolve(in: ["new name.bin", "new name.cue"]), ["new name.bin"])
        XCTAssertEqual(CueSheet.parse("FILE x.bin BINARY").referencedFiles, ["x.bin"])
        XCTAssertEqual(CueSheet.parse("FILE \"sub\\dir\\a.bin\" BINARY").resolve(in: ["a.bin"]), ["a.bin"])
    }
    func testDiscNamesAndGrouping() {
        XCTAssertEqual(DiscSet.parse("Final Thing (USA) (Disc 2).chd"), DiscSet.Name(base: "Final Thing (USA)", disc: 2, of: nil))
        XCTAssertEqual(DiscSet.parse("Game (Disc 1 of 3).cue")?.of, 3)
        XCTAssertEqual(DiscSet.parse("Game [CD2].iso")?.disc, 2)
        XCTAssertNil(DiscSet.parse("Plain Game.chd"))
        let g = DiscSet.group(["A (Disc 2).chd", "A (Disc 1).chd", "B (Disc 1).chd", "C.chd"])
        XCTAssertEqual(g.sets.count, 1)
        XCTAssertEqual(g.sets[0].files, ["A (Disc 1).chd", "A (Disc 2).chd"])
        XCTAssertEqual(Set(g.singles), ["B (Disc 1).chd", "C.chd"])
        XCTAssertEqual(DiscSet.parseM3U("#EXTM3U\nA (Disc 1).chd\r\n\nsub\\A (Disc 2).chd\n"), ["A (Disc 1).chd", "sub/A (Disc 2).chd"])
        XCTAssertEqual(DiscSet.makeM3U(["a", "b"]), "a\nb\n")
    }

    // MARK: CHD header (synthetic bytes)
    func testCHDHeaderV5() {
        var h = Data("MComprHD".utf8)
        h += Data(Self.be(124, 4) + Self.be(5, 4))
        h += Data(repeating: 0, count: 124 - 16)
        func put(_ o: Int, _ bytes: [UInt8]) { h.replaceSubrange(o..<o + bytes.count, with: bytes) }
        put(32, Self.be(0x0123_4567_89AB, 8)); put(56, Self.be(19584, 4))
        put(64, [UInt8](repeating: 0x11, count: 20)); put(84, (0..<20).map { UInt8($0) })
        let p = CHDHeader.parse(h)
        XCTAssertEqual(p?.version, 5)
        XCTAssertEqual(p?.logicalBytes, 0x0123_4567_89AB)
        XCTAssertEqual(p?.hunkBytes, 19584)
        XCTAssertEqual(p?.sha1, "000102030405060708090a0b0c0d0e0f10111213")
        XCTAssertEqual(p?.rawSHA1, String(repeating: "11", count: 20))
        XCTAssertEqual(p?.hasParent, false)
        put(104, [1] + [UInt8](repeating: 0, count: 19))
        XCTAssertEqual(CHDHeader.parse(h)?.hasParent, true)
        XCTAssertNil(CHDHeader.parse(Data("NotAChdFileAtAll".utf8)))
        XCTAssertNil(CHDHeader.parse(h.prefix(10)))
    }
    static func be(_ v: UInt64, _ n: Int) -> [UInt8] { (0..<n).map { UInt8((v >> (8 * UInt64(n - 1 - $0))) & 255) } }

    // MARK: planner
    func testPlannerGroupsEverything() {
        let cue1 = "FILE \"G (Disc 1).bin\" BINARY\n TRACK 01 MODE2/2352\n"
        let cue2 = "FILE \"G (Disc 2).bin\" BINARY\n TRACK 01 MODE2/2352\n"
        let texts = ["Set/G (Disc 1).cue": cue1, "Set/G (Disc 2).cue": cue2, "Own/X.m3u": "X1.chd\nX2.chd\n", "Bad/B.cue": "FILE \"gone1.bin\" BINARY\nFILE \"gone2.bin\" BINARY\n"]
        let files = ["Set/G (Disc 1).cue", "Set/G (Disc 1).bin", "Set/G (Disc 2).cue", "Set/G (Disc 2).bin", "Own/X.m3u", "Own/X1.chd", "Own/X2.chd", "Bad/B.cue", "Bad/B.bin", "Roms/a.gba", "Roms/readme.txt", "Roms/b.7z", "Roms/._a.gba", "Roms/Solo.chd", "Roms/Pair (Disc 1).chd", "Roms/Pair (Disc 2).chd", "Roms/loose.bin"]
        let p = ImportPlanner.plan(files: files, romExtensions: ["gba"]) { texts[$0] }
        XCTAssertEqual(p.bundles.map(\.title).sorted(), ["G", "Pair", "Solo", "X", "a"])
        let g = p.bundles.first { $0.title == "G" }!
        XCTAssertTrue(g.generatePlaylist); XCTAssertEqual(g.discs, ["Set/G (Disc 1).cue", "Set/G (Disc 2).cue"]); XCTAssertEqual(g.files.count, 4)
        let x = p.bundles.first { $0.title == "X" }!
        XCTAssertEqual(x.main, "Own/X.m3u"); XCTAssertEqual(x.discs.count, 2); XCTAssertFalse(x.generatePlaylist)
        XCTAssertEqual(p.bundles.first { $0.title == "Pair" }?.discs.count, 2)
        XCTAssertEqual(p.bundles.first { $0.title == "a" }?.kind, .rom)
        XCTAssertNotNil(p.bundles.first { $0.title == "Solo" })
        let why = Dictionary(p.skipped.map { ($0.path, $0.reason) }, uniquingKeysWith: { a, _ in a })
        XCTAssertNotNil(why["Bad/B.cue"]); XCTAssertNotNil(why["Roms/b.7z"]); XCTAssertNotNil(why["Roms/loose.bin"])
        XCTAssertNil(why["Roms/readme.txt"]); XCTAssertNil(why["Roms/._a.gba"])
        XCTAssertFalse(p.bundles.contains { $0.files.contains("Roms/._a.gba") })
        XCTAssertFalse(p.bundles.contains { $0.files.contains("Bad/B.bin") && $0.title != "B" })
    }

    // MARK: .md is both Mega Drive and Markdown
    func testMarkdownIsNotAMegaDriveGame() {
        let doc = Data("# Parlor\n\nA free emulator. See [the docs](docs/IMPORT.md) for more.\n".utf8)
        XCTAssertFalse(ImportPlanner.looksLikeGameData(doc))
        XCTAssertFalse(ImportPlanner.looksLikeGameData(Data()))
        var rom = Data(repeating: 0, count: 0x200); rom.replaceSubrange(0x100..<0x110, with: Data("SEGA MEGA DRIVE ".utf8))
        XCTAssertTrue(ImportPlanner.looksLikeGameData(rom))
        var padded = Data(repeating: 0, count: 0x200); padded.replaceSubrange(0x101..<0x105, with: Data("SEGA".utf8))
        XCTAssertTrue(ImportPlanner.looksLikeGameData(padded))   // " SEGA" variant
        var smd = Data(repeating: 0, count: 0x200); smd[8] = 0xAA; smd[9] = 0xBB
        XCTAssertTrue(ImportPlanner.looksLikeGameData(smd))
        XCTAssertTrue(ImportPlanner.looksLikeGameData(Data((0..<0x200).map { UInt8(($0 * 37 + 1) & 255) }) + Data([0])))   // headerless binary homebrew
    }

    // MARK: progress / cancel
    @MainActor func testProgressAndCancel() {
        let p = ImportProgress()
        p.plan(["a", "b", "c"]); p.addSkipped(name: "d", reason: "no")
        XCTAssertEqual(p.total, 4); XCTAssertEqual(p.completed, 1)
        p.set(0, .added); p.set(1, .duplicate)
        XCTAssertEqual(p.added, 1); XCTAssertEqual(p.duplicates, 1); XCTAssertEqual(p.problems.count, 1)
        XCTAssertEqual(p.fraction, 0.75, accuracy: 0.001)
        XCTAssertFalse(p.cancelFlag.isSet)
        p.cancel(); p.finish()
        XCTAssertTrue(p.cancelFlag.isSet); XCTAssertTrue(p.wasCancelled); XCTAssertTrue(p.isFinished)
    }
}
