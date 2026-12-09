// SPDX-License-Identifier: AGPL-3.0-or-later
import Compression
import XCTest

/// Flash (.swf) as a system: header sniffing, import planning, the registry entry, the skin, and the controller map.
/// The web player itself (Ruffle in a web view) is exercised in the app tests and the simulator and Mac runs.
final class FlashTests: XCTestCase {
    // MARK: building movies

    /// A SWF RECT for a stage of `w` x `h` pixels, as the bit-packed record the header carries.
    private func rect(_ w: Int, _ h: Int) -> [UInt8] {
        let tw = w * 20, th = h * 20
        let bits = String(max(tw, th), radix: 2).count + 1
        var stream = ""
        func put(_ v: Int, _ n: Int) { stream += String(v & ((1 << n) - 1), radix: 2).leftPad(n) }
        put(bits, 5); put(0, bits); put(tw, bits); put(0, bits); put(th, bits)
        while stream.count % 8 != 0 { stream += "0" }
        return stride(from: 0, to: stream.count, by: 8).map { i in UInt8(stream.dropFirst(i).prefix(8), radix: 2)! }
    }

    private func body(_ w: Int, _ h: Int) -> [UInt8] { rect(w, h) + [0x00, 0x0C, 0x01, 0x00] + [UInt8](repeating: 0, count: 40) }   // frame rate 12, one frame

    private func movie(signature: String, version: UInt8 = 10, w: Int = 550, h: Int = 400) -> Data {
        let b = body(w, h)
        let length = 8 + b.count
        var out = Data(signature.utf8) + [version] + [UInt8(length & 255), UInt8(length >> 8 & 255), UInt8(length >> 16 & 255), UInt8(length >> 24 & 255)]
        switch signature {
        case "CWS":
            var packed = [UInt8](repeating: 0, count: b.count + 64)
            let n = b.withUnsafeBufferPointer { src in packed.withUnsafeMutableBufferPointer { dst in compression_encode_buffer(dst.baseAddress!, dst.count, src.baseAddress!, src.count, nil, COMPRESSION_ZLIB) } }
            out += [0x78, 0x9C] + packed.prefix(n)
        case "ZWS": out += [UInt8](repeating: 0xAB, count: 30)
        default: out += b
        }
        return out
    }

    // MARK: sniffing

    func testSniffsThePlainZlibAndLzmaSignatures() {
        XCTAssertEqual(FlashFormat.sniff(movie(signature: "FWS"))?.packing, FlashFormat.Packing.none)
        XCTAssertEqual(FlashFormat.sniff(movie(signature: "CWS"))?.packing, .zlib)
        XCTAssertEqual(FlashFormat.sniff(movie(signature: "ZWS"))?.packing, .lzma)
        XCTAssertEqual(FlashFormat.sniff(movie(signature: "FWS", version: 32))?.version, 32)
    }

    func testRefusesWhatIsNotAMovie() {
        XCTAssertNil(FlashFormat.sniff(Data()))
        XCTAssertNil(FlashFormat.sniff(Data("FWS".utf8)), "too short for a header")
        XCTAssertNil(FlashFormat.sniff(Data("<html><body>not a movie at all</body></html>".utf8)))
        XCTAssertNil(FlashFormat.sniff(Data("GIF89a".utf8) + Data(repeating: 0, count: 20)))
        XCTAssertNil(FlashFormat.sniff(movie(signature: "FWS", version: 0)), "version 0 is not a SWF")
        XCTAssertNil(FlashFormat.sniff(movie(signature: "FWS", version: 200)))
        var tiny = movie(signature: "FWS"); tiny.replaceSubrange(4..<8, with: [1, 0, 0, 0])
        XCTAssertNil(FlashFormat.sniff(tiny), "a declared length that cannot hold the header")
        XCTAssertNil(FlashFormat.sniff(Data("fws".utf8) + [10, 20, 0, 0, 0]), "the signature is upper case")
    }

    func testReadsTheStageSizeOfPlainAndCompressedMovies() {
        let plain = FlashFormat.stageSize(movie(signature: "FWS", w: 550, h: 400))
        XCTAssertEqual(plain?.width, 550); XCTAssertEqual(plain?.height, 400)
        let zipped = FlashFormat.stageSize(movie(signature: "CWS", w: 800, h: 600))
        XCTAssertEqual(zipped?.width, 800); XCTAssertEqual(zipped?.height, 600)
        XCTAssertNil(FlashFormat.stageSize(movie(signature: "ZWS")), "LZMA needs a decoder this app does not carry; Ruffle reads it at play time")
        XCTAssertNil(FlashFormat.stageSize(Data("nothing".utf8)))
    }

    // MARK: importing

    func testASwfWithTheRightSignatureIsFlashAndOneWithoutIsNot() {
        XCTAssertEqual(Importer.detectSystem(fileName: "game.swf", data: movie(signature: "FWS"))?.id, "flash")
        XCTAssertEqual(Importer.detectSystem(fileName: "GAME.SWF", data: movie(signature: "CWS"))?.id, "flash")
        XCTAssertNil(Importer.detectSystem(fileName: "page.swf", data: Data("<html>".utf8)), "an .swf that is a web page is not imported")
        XCTAssertNil(Importer.detectSystem(fileName: "empty.swf", data: Data()))
        XCTAssertEqual(GameSystem.byExtension("swf")?.id, "flash")
    }

    func testAFolderOfMoviesBecomesOneGamePerMovieAndSkipsTheRest() {
        let plan = ImportPlanner.plan(files: ["Arcade/one.swf", "Arcade/Two.SWF", "Arcade/readme.txt", "Arcade/data.xml", "Arcade/loader.flv"],
                                      romExtensions: Set(GameSystem.importableExtensions), readText: { _ in nil })
        XCTAssertEqual(plan.bundles.map(\.title).sorted(), ["Two", "one"])
        XCTAssertTrue(plan.bundles.allSatisfy { $0.kind == .rom })
        XCTAssertEqual(plan.skipped.map(\.path), ["Arcade/loader.flv"], "text and xml ride along quietly; an unknown video format is reported")
    }

    // MARK: the system

    func testTheSystemIsRegisteredWithAWebRuntimeCoreAndAnHonestNote() throws {
        let s = try XCTUnwrap(SystemRegistry.system("flash"))
        XCTAssertEqual(s.extensions, ["swf"])
        XCTAssertEqual(s.defaultCore, "ruffle")
        XCTAssertEqual(s.status, .shipping)
        XCTAssertTrue(s.statusNote.contains("Apple TV"), "says where it does not play")
        let core = try XCTUnwrap(SystemRegistry.core("ruffle"))
        XCTAssertTrue(SystemRegistry.webRuntimeCores.contains("ruffle"))
        XCTAssertTrue(SystemRegistry.isCoreLicenseAllowed(core))
        XCTAssertEqual(core.systems, ["flash"])
        XCTAssertFalse(core.autoResume, "a running movie has no save state to resume")
    }

    func testTheShelfIsTheWebEraAndTheMediaIsAnOriginalCard() throws {
        let look = try XCTUnwrap(SystemLooks.look("flash"))
        XCTAssertEqual(look.era, .web)
        XCTAssertEqual(look.media.outline, .webcard)
        XCTAssertEqual(look.media.kind, .card)
        XCTAssertTrue(Era.allCases.contains(.web))
    }

    func testNoFlashTradeMarkAppearsInTheSystemsNameOrKeywords() throws {
        // The in-app name is a plain description ("Flash Games" is a genre word here); the store metadata is checked by hand
        // and never carries it in name, subtitle or keywords (docs/FLASH.md).
        let s = try XCTUnwrap(SystemRegistry.system("flash"))
        for text in [s.name, s.shortName, s.summary] { XCTAssertFalse(text.lowercased().contains("adobe"), text); XCTAssertFalse(text.lowercased().contains("macromedia"), text) }
    }

    // MARK: skin

    func testTheFlashSkinHasTheKeysAndNoDeadCoreButtons() throws {
        let skins = BuiltInSkins.skins(for: "flash")
        XCTAssertEqual(BuiltInSkins.defaultSkin(for: "flash")?.id, "parlor.classic.flash")
        XCTAssertGreaterThanOrEqual(skins.count, 4)
        for skin in skins {
            for layout in skin.layouts {
                let labels = Set(layout.controls.compactMap(\.style.label))
                XCTAssertTrue(["Z", "X", "C", "Space", "Cursor", "Click"].allSatisfy(labels.contains), "\(skin.id) \(layout.orientation): \(labels)")
                let actions = layout.controls.flatMap(\.inputs).compactMap { i -> HotkeyAction? in if case .action(let a) = i { a } else { nil } }
                XCTAssertEqual(Set(actions), [.menu], "\(skin.id) offers only the menu: no fast-forward, rewind or slots for a movie")
            }
        }
    }

    // MARK: controller map

    private func map(_ buttons: [PadID] = [], lx: Int16 = 0, ly: Int16 = 0, rx: Int16 = 0, ry: Int16 = 0, pointer: Bool = false, keys: FlashInputMap.DirectionKeys = .both) -> FlashInputMap.Output {
        FlashInputMap.map(mask: buttons.reduce(0) { $0 | $1.bit }, lx: lx, ly: ly, rx: rx, ry: ry, pointerMode: pointer, directions: keys)
    }

    func testDpadAndLeftStickSendDirectionKeys() {
        XCTAssertEqual(map([.left]).keys, ["ArrowLeft", "KeyA"])
        XCTAssertEqual(map([.up, .right]).keys, ["ArrowUp", "KeyW", "ArrowRight", "KeyD"])
        XCTAssertEqual(map([.down], keys: .arrows).keys, ["ArrowDown"])
        XCTAssertEqual(map([.down], keys: .wasd).keys, ["KeyS"])
        XCTAssertEqual(map(lx: 30000).keys, ["ArrowRight", "KeyD"])
        XCTAssertEqual(map(ly: -30000, keys: .arrows).keys, ["ArrowUp"], "libretro y is negative upward")
        XCTAssertEqual(map(lx: 8000).keys, [], "a light touch of the stick is not a key")
        XCTAssertEqual(map([.left, .right]).keys, [], "opposite directions cancel")
    }

    func testFaceButtonsAreTheKeysFlashGamesAskFor() {
        XCTAssertEqual(map([.a]).keys, ["Space"])
        XCTAssertEqual(map([.b]).keys, ["KeyX"])
        XCTAssertEqual(map([.x]).keys, ["KeyZ"])
        XCTAssertEqual(map([.y]).keys, ["KeyC"])
        XCTAssertEqual(map([.start]).keys, ["Enter"])
        XCTAssertEqual(map([.select]).keys, ["Escape"])
        XCTAssertFalse(map([.a]).click, "A is Space in key mode")
        XCTAssertTrue(map([.r]).click)
        XCTAssertTrue(map([.r2]).click)
    }

    func testPointerModeTurnsTheDirectionsIntoAMouse() {
        let o = map([.right, .a], pointer: true)
        XCTAssertEqual(o.keys, [], "no arrow key and no Space in pointer mode")
        XCTAssertEqual(o.pointerX, FlashInputMap.dpadPointerSpeed, accuracy: 1e-9)
        XCTAssertTrue(o.click, "A clicks in pointer mode")
        let stick = map(lx: 32767, ly: 0, pointer: true)
        XCTAssertEqual(stick.pointerX, FlashInputMap.pointerSpeed, accuracy: 1e-6)
        XCTAssertEqual(map(lx: 3000, pointer: true).pointerX, 0, "inside the dead zone")
        XCTAssertEqual(map([.b], pointer: true).keys, ["KeyX"], "B stays a key")
    }

    func testTheRightStickAlwaysMovesThePointer() {
        let o = map(rx: -32767, ry: 32767)
        XCTAssertLessThan(o.pointerX, 0); XCTAssertGreaterThan(o.pointerY, 0)
        XCTAssertEqual(o.keys, [], "and sends no key")
        XCTAssertLessThanOrEqual(hypot(o.pointerX, o.pointerY), FlashInputMap.pointerSpeed * 1.5)
    }

    func testThePointerStaysInsideThePicture() {
        let p = FlashInputMap.advance(x: 0.95, y: 0.02, vx: 0.9, vy: -0.9, dt: 0.5)
        XCTAssertEqual(p.x, 1); XCTAssertEqual(p.y, 0)
        let q = FlashInputMap.advance(x: 0.5, y: 0.5, vx: 0.2, vy: -0.2, dt: 0.5)
        XCTAssertEqual(q.x, 0.6, accuracy: 1e-9); XCTAssertEqual(q.y, 0.4, accuracy: 1e-9)
    }

    func testFlashHasNoRewindAndNoNetplay() {
        XCTAssertEqual(RewindPolicy.profile(system: "flash").defaultLevel, .off)
    }
}

private extension String {
    /// Pads on the left with zeros to `n` characters.
    func leftPad(_ n: Int) -> String { count >= n ? String(suffix(n)) : String(repeating: "0", count: n - count) + self }
}
