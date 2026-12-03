// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

/// Identification on synthetic fixtures only: no real game data, no network.
final class IdentifyTests: XCTestCase {
    /// A made-up Mega Drive image: "SEGA" header at 0x100 and a pattern body.
    static func fakeMD(blocks: Int = 2) -> Data {
        var d = Data(count: blocks * ROMHasher.smdBlock)
        for i in 0..<d.count { d[i] = UInt8(truncatingIfNeeded: i &* 7 &+ i >> 8) }
        d.replaceSubrange(0x100..<0x110, with: Data("SEGA MEGA DRIVE ".utf8))
        return d
    }
    /// What a Super Magic Drive copier writes: 512-byte header, then each 16 KiB block with odd bytes first.
    static func interleave(_ md: Data) -> Data {
        var out = Data(count: 512)
        out[8] = 0xAA; out[9] = 0xBB
        var off = 0
        while off < md.count {
            let blk = [UInt8](md[off..<off + ROMHasher.smdBlock])
            var o = [UInt8](repeating: 0, count: blk.count)
            let half = blk.count / 2
            for i in 0..<half { o[i] = blk[2 * i + 1]; o[half + i] = blk[2 * i] }
            out.append(contentsOf: o); off += ROMHasher.smdBlock
        }
        return out
    }

    func testSMDDeinterleaveRoundTripAndHash() {
        let md = Self.fakeMD()
        let smd = Self.interleave(md)
        XCTAssertEqual(ROMHasher.deinterleaveSMD(smd), md)
        let digests = ROMHasher.digests(system: "genesis", data: smd)
        XCTAssertEqual(digests.count, 2)
        XCTAssertEqual(digests[1], ROMHasher.digest(of: md))   // the clean dump's hash is what No-Intro lists
        XCTAssertEqual(ROMHasher.digests(system: "genesis", data: md).count, 1)
    }

    func testHeaderedROMsAlsoHashClean() {
        var nes = Data([0x4E, 0x45, 0x53, 0x1A]); nes.append(Data(count: 12)); nes.append(Data("body".utf8))
        let d = ROMHasher.digests(system: "nes", data: nes)
        XCTAssertEqual(d.map(\.crc32), [ROMHasher.digest(of: nes).crc32, ROMHasher.digest(of: Data("body".utf8)).crc32])
        let snes = Data(repeating: 7, count: 1024 + 512)
        XCTAssertEqual(ROMHasher.digests(system: "snes", data: snes).last, ROMHasher.digest(of: snes.dropFirst(512)))
        XCTAssertEqual(ROMHasher.digests(system: "gb", data: snes).count, 1)
    }

    func testN64ByteOrdersNormaliseToZ64() {
        let z64 = Data([0x80, 0x37, 0x12, 0x40, 1, 2, 3, 4, 5, 6, 7, 8])
        let v64 = Data([0x37, 0x80, 0x40, 0x12, 2, 1, 4, 3, 6, 5, 8, 7])
        let n64 = Data([0x40, 0x12, 0x37, 0x80, 4, 3, 2, 1, 8, 7, 6, 5])
        XCTAssertEqual(ROMHasher.digests(system: "n64", data: z64).count, 1)
        XCTAssertEqual(ROMHasher.digests(system: "n64", data: v64).last, ROMHasher.digest(of: z64))
        XCTAssertEqual(ROMHasher.digests(system: "n64", data: n64).last, ROMHasher.digest(of: z64))
    }

    func testFileHashingMatchesInMemory() throws {
        let md = Self.fakeMD(blocks: 3), smd = Self.interleave(md)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("identify-\(UUID().uuidString).smd")
        try smd.write(to: url); defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(ROMHasher.digests(system: "genesis", url: url), ROMHasher.digests(system: "genesis", data: smd))
    }

    static let dat = """
    clrmamepro (
    \tname "Sega - Mega Drive - Genesis"
    \tversion "2026.11.14"
    )

    game (
    \tname "Fake Quest (USA, Europe)"
    \tregion "USA"
    \tserial "MK-0001"
    \trom ( name "Fake Quest (USA, Europe).md" size 32768 crc AEB4B262 md5 83BDDF31E7571AEFC6ADD5D00707DF9E
    \t sha1 7E0DE7011A60A1462DC48594F3CAA956FF942281 serial "MK-0001" )
    )
    game (
    \tname "Fake Quest (Japan)"
    \tregion "Japan"
    \trom ( name "Fake Quest (Japan).md" size 32768 crc 11111111 )
    )
    game (
    \tname "Tom & Jerry ~ Cat Chase (World) (Rev 1)"
    \trom ( name "Tom & Jerry ~ Cat Chase (World) (Rev 1).md" size 4 crc 0000ABCD sha1 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa )
    )
    """

    func testDatParserHandlesWrappedRomLinesAndPunctuation() {
        let e = DatParser.parse(Self.dat)
        XCTAssertEqual(e.count, 3)
        XCTAssertEqual(e[0].crc, "AEB4B262")
        XCTAssertEqual(e[0].sha1, "7e0de7011a60a1462dc48594f3caa956ff942281")   // on the wrapped second line
        XCTAssertEqual(e[0].serial, "MK-0001")
        XCTAssertEqual(e[0].region, "USA")
        XCTAssertEqual(e[2].crc, "0000ABCD")
        XCTAssertEqual(e[2].name, "Tom & Jerry ~ Cat Chase (World) (Rev 1)")
    }

    func testMatchPrefersHashesThenSerialThenName() {
        let idx = DatIndex(entries: DatParser.parse(Self.dat))
        XCTAssertEqual(idx.match(digests: [.init(crc32: "00000000", sha1: "7E0DE7011A60A1462DC48594F3CAA956FF942281")])?.method, .sha1)
        XCTAssertEqual(idx.match(crcs: ["aeb4b262"])?.method, .crc)
        XCTAssertEqual(idx.match(serial: "MK_0001")?.entry.name, "Fake Quest (USA, Europe)")
        // File names: underscores, tags in any case, extension, tilde and ampersand all normalise.
        XCTAssertEqual(idx.match(fileName: "Fake_Quest_(USA,_Europe).bin")?.method, .name)
        XCTAssertEqual(idx.match(fileName: "tom _ jerry cat chase (world) (rev 1).md")?.entry.crc, "0000ABCD")
        // Same title, different region tag: approximate, preferring the tag the file has.
        let approx = idx.match(fileName: "Fake Quest (Japan) [!].md")
        XCTAssertEqual(approx?.entry.name, "Fake Quest (Japan)")
        let other = idx.match(fileName: "Fake Quest (Brazil).md")
        XCTAssertEqual(other?.method, .approximateName)
        XCTAssertEqual(other?.entry.name, "Fake Quest (USA, Europe)")   // USA outranks Japan when nothing matches
        XCTAssertNil(idx.match(fileName: "Something Else.md"))
        XCTAssertEqual(idx.siblings(of: "Fake Quest (USA, Europe)").map(\.name), ["Fake Quest (Japan)"])
    }

    func testPlayStationSerialFromSyntheticISO() {
        // Minimal ISO 9660: PVD at sector 16, root directory at sector 18, SYSTEM.CNF at sector 20.
        var img = Data(count: 2048 * 24)
        func put(_ off: Int, _ bytes: [UInt8]) { img.replaceSubrange(off..<off + bytes.count, with: bytes) }
        func le32(_ v: Int) -> [UInt8] { [UInt8(v & 255), UInt8(v >> 8 & 255), UInt8(v >> 16 & 255), UInt8(v >> 24 & 255)] }
        put(16 * 2048 + 1, Array("CD001".utf8))
        put(16 * 2048 + 156 + 2, le32(18)); put(16 * 2048 + 156 + 10, le32(2048))
        let name = Array("SYSTEM.CNF;1".utf8)
        let rec = 18 * 2048
        put(rec, [UInt8(33 + name.count)]); put(rec + 2, le32(20)); put(rec + 10, le32(60)); put(rec + 32, [UInt8(name.count)]); put(rec + 33, name)
        put(20 * 2048, Array("BOOT = cdrom:\\SLUS_006.64;1\r\nTCB = 4\r\n".utf8))
        let serial = DiscSerial.playStationSerial { off, n in
            let o = Int(off); guard o < img.count else { return nil }
            return img.subdata(in: o..<min(img.count, o + n))
        }
        XCTAssertEqual(serial, "SLUS00664")
        XCTAssertEqual(TitleKey.serial("SLUS-00664"), serial)
        XCTAssertEqual(DiscSerial.parseBoot("BOOT2 = cdrom0:\\SLES_501.23;1"), "SLES50123")
    }

    func testThumbnailNamingAndURLs() {
        XCTAssertEqual(ThumbnailNaming.fileName("Tom & Jerry: The \"Movie\" (USA)"), "Tom _ Jerry_ The _Movie_ (USA)")
        let u = ThumbnailNaming.urls(system: "Sega - Mega Drive - Genesis", game: "Sonic The Hedgehog (USA, Europe)", kind: "Named_Boxarts").map(\.absoluteString)
        XCTAssertEqual(u[0], "https://thumbnails.libretro.com/Sega%20-%20Mega%20Drive%20-%20Genesis/Named_Boxarts/Sonic%20The%20Hedgehog%20(USA,%20Europe).png")
        XCTAssertEqual(u[1], "https://raw.githubusercontent.com/libretro-thumbnails/Sega_-_Mega_Drive_-_Genesis/master/Named_Boxarts/Sonic%20The%20Hedgehog%20(USA,%20Europe).png")
        XCTAssertTrue(ThumbnailNaming.urls(system: "", game: "x", kind: "Named_Boxarts").isEmpty)
    }

    func testBinCartridgeSniffAndPlannerKeepsDiscTracksOut() {
        let md = Self.fakeMD(blocks: 1)
        XCTAssertTrue(ImportPlanner.looksLikeMegaDriveCartridge(md))
        XCTAssertFalse(ImportPlanner.looksLikeMegaDriveCartridge(Data(count: 0x200)))
        var x32 = md; x32.replaceSubrange(0x100..<0x108, with: Data("SEGA 32X".utf8))
        XCTAssertFalse(ImportPlanner.looksLikeMegaDriveCartridge(x32))
        let plan = ImportPlanner.plan(files: ["game.bin", "track.bin", "disc.cue"], romExtensions: ["md"], readText: { $0 == "disc.cue" ? "FILE \"track.bin\" BINARY\n  TRACK 01 MODE1/2352\n    INDEX 01 00:00:00\n" : nil }, isCartridge: { $0 == "game.bin" })
        XCTAssertEqual(plan.bundles.filter { $0.kind == .rom }.map(\.main), ["game.bin"])
        XCTAssertEqual(plan.bundles.filter { $0.kind == .disc }.count, 1)
    }
}
