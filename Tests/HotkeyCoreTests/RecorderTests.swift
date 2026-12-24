import XCTest
@testable import HotkeyCore

final class RecorderTests: XCTestCase {
    func f(_ m: Mods) -> UInt64 { m.cgFlags }

    func testComboEitherSideByDefault() {
        var r = RecorderLogic()
        XCTAssertEqual(r.flagsChanged(f([.rightCommand])), .preview([.rightCommand]))
        guard case .combo(let c) = r.keyDown(.code(40), flags: f([.rightCommand, .leftShift])) else { return XCTFail() }
        XCTAssertEqual(c, Combo(code: 40, [.command, .shift]))
        XCTAssertFalse(c.sided)
    }
    func testKeepSides() {
        var r = RecorderLogic(keepSides: true)
        guard case .combo(let c) = r.keyDown(.code(40), flags: f([.rightCommand])) else { return XCTFail() }
        XCTAssertEqual(c.mods, [.rightCommand]); XCTAssertTrue(c.sided)
    }
    func testFnDroppedForFKeysKeptForLetters() {
        var r = RecorderLogic()
        XCTAssertEqual(r.keyDown(.code(96), flags: f([.fn])), .combo(Combo(.code(96), [])))
        XCTAssertEqual(r.keyDown(.code(0), flags: f([.fn])), .combo(Combo(.code(0), [.fn])))
    }
    func testEscapeCancelsDeleteClears() {
        var r = RecorderLogic()
        XCTAssertEqual(r.keyDown(.code(53), flags: 0), .cancelled)
        XCTAssertEqual(r.keyDown(.code(51), flags: 0), .cleared)
        guard case .combo = r.keyDown(.code(53), flags: f([.leftOption])) else { return XCTFail("⌥Esc is a shortcut") }
    }
    func testModifierOnlyTap() {
        var r = RecorderLogic()
        _ = r.flagsChanged(f([.leftOption]))
        _ = r.flagsChanged(f([.leftOption, .leftControl]))
        XCTAssertEqual(r.flagsChanged(0), .modifierOnly(ModifierTrigger(Mods.bits(.option, .either).union(Mods.bits(.control, .either)), .tap)))
        // With a key in between it's not modifier-only.
        _ = r.flagsChanged(f([.leftOption])); _ = r.keyDown(.code(0), flags: f([.leftOption]))
        XCTAssertEqual(r.flagsChanged(0), .preview([]))
        var off = RecorderLogic(allowModifierOnly: false)
        _ = off.flagsChanged(f([.leftShift]))
        XCTAssertEqual(off.flagsChanged(0), .preview([]))
    }
    func testHyperFromCapsLockAndRightCommand() {
        var h = HyperSettings(); h.source = .capsLock
        var r = RecorderLogic(hyper: h)
        _ = r.keyDown(.code(KeyCodes.f18), flags: 0)
        XCTAssertEqual(r.keyDown(.code(38), flags: 0), .combo(Combo(code: 38, [.control, .option, .shift, .command])))
        _ = r.keyDown(.code(KeyCodes.f18), flags: 0)
        XCTAssertEqual(r.keyUp(.code(KeyCodes.f18), flags: 0), .modifierOnly(ModifierTrigger(Mods.bits(.control, .either).union(Mods.bits(.option, .either)).union(Mods.bits(.shift, .either)).union(Mods.bits(.command, .either)), .tap)), "Hyper tapped alone")
        h.source = .rightCommand; h.includeShift = false
        r = RecorderLogic(hyper: h)
        XCTAssertEqual(r.keyDown(.code(38), flags: f([.rightCommand])), .combo(Combo(code: 38, [.control, .option, .command])))
    }
    func testFnAlone() {
        var r = RecorderLogic()
        _ = r.flagsChanged(f([.fn]))
        XCTAssertEqual(r.flagsChanged(0), .modifierOnly(ModifierTrigger([.fn], .tap)))
        _ = r.flagsChanged(f([.fn])); _ = r.keyDown(.code(96), flags: f([.fn]))
        XCTAssertEqual(r.flagsChanged(0), .preview([]), "fn used for an F-key is not a tap")
    }
}
