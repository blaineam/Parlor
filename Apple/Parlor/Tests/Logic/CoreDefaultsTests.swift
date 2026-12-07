// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest

final class CoreDefaultsTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// The N64 core ignores option keys it does not know, so a typo here would silently do nothing.
    /// Regression for the black vertical lines between 2D texture rectangles (GLideN64 at 2x): the fix is this option.
    func testN64KeepsTexrectContinuityOn() {
        for tier in [CoreDefaults.Tier.baseline, .high] {
            XCTAssertEqual(CoreDefaults.options(core: "mupen64plus_next", tier: tier)["mupen64plus-CorrectTexrectCoords"], "Force")
        }
    }

    func testMelonDSDSStartsOfflineWithPointerTouchAndOneLayout() {
        let o = CoreDefaults.options(core: "melonds_ds", tier: .baseline)
        XCTAssertEqual(o["melonds_network_mode"], "disabled", "the core's own default is Wi-Fi on")
        XCTAssertEqual(o["melonds_touch_mode"], "touch")
        XCTAssertEqual(o["melonds_number_of_screen_layouts"], "1")
        XCTAssertEqual(o["melonds_screen_gap"], "0", "a gap would shift the touch screen inside the frame")
        XCTAssertEqual(o["melonds_show_cursor"], "disabled")
        XCTAssertEqual(SystemRegistry.system("nds")?.defaultCore, "melonds_ds")
    }

    func testAtari800RunsNTSCAndServesBothAtariFamilies() {
        XCTAssertEqual(CoreDefaults.options(core: "atari800", tier: .baseline)["atari800_ntscpal"], "NTSC")
        XCTAssertEqual(SystemRegistry.system("atari800")?.defaultCore, "atari800")
        XCTAssertEqual(SystemRegistry.system("atari5200")?.defaultCore, "atari800")
    }

    func testPokeMiniUsesTheReplayableLCDMode() {
        XCTAssertEqual(CoreDefaults.options(core: "pokemini", tier: .baseline)["pokemini_lcdmode"], "3shades", "the analogue mode keeps a ghosting buffer outside the save state")
        XCTAssertEqual(SystemRegistry.system("supergrafx")?.defaultCore, "mednafen_supergrafx")
        XCTAssertFalse(SystemRegistry.system("pce")?.extensions.contains("sgx") ?? true, "the .sgx extension belongs to the SuperGrafx system")
    }

    func testN64StillRendersAtTwiceNativeSize() {
        // The seams only exist because the picture is upscaled; if this ever changes, revisit the option above.
        let o = CoreDefaults.options(core: "mupen64plus_next", tier: .high)
        XCTAssertEqual(o["mupen64plus-EnableNativeResFactor"], "0")
        XCTAssertEqual(o["mupen64plus-43screensize"], "640x480")
    }

    /// Every key and value we set must exist as a string in the built core (skipped when the core is not built here).
    func testOptionNamesExistInTheBuiltCores() throws {
        var checked = 0
        for core in ["mupen64plus_next", "ppsspp", "melonds", "melonds_ds"] {
            let url = root.appendingPathComponent("build/cores/macosx/\(core)_libretro.dylib")
            guard let bin = try? Data(contentsOf: url, options: .mappedIfSafe) else { continue }
            for tier in [CoreDefaults.Tier.baseline, .high] {
                for (k, v) in CoreDefaults.options(core: core, tier: tier) {
                    XCTAssertNotNil(bin.range(of: Data((k + "\0").utf8)), "\(core): unknown option key \(k)")
                    XCTAssertNotNil(bin.range(of: Data((v + "\0").utf8)), "\(core): \(k) value \(v) is not a string the core knows")
                    checked += 1
                }
            }
        }
        if checked == 0 { throw XCTSkip("no macOS cores built in this checkout") }
    }
}
