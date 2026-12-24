import XCTest
@testable import HotkeyCore

/// Simulated keyboards: every test feeds the engine key events with explicit times.
final class EngineTests: XCTestCase {
    var doc = Document.fresh()
    var engine = Engine()
    var t: TimeInterval = 100

    func add(_ trig: Trigger, name: String = "X", pass: Bool = false) -> UUID {
        var it = Item(name: name, group: doc.groups[0].id)
        it.triggers = [trig]
        it.options.passThrough = pass
        doc.items.append(it)
        return it.id
    }
    func reload() { var tm = Timing(); tm.tapMax = 0.3; tm.multiTapGap = 0.3; tm.longPress = 0.5; tm.repeatDelay = 0.4; tm.repeatInterval = 0.1; tm.modifierHold = 0.4; engine.load(doc, timing: tm) }
    func flags(_ m: Mods) -> UInt64 { m.cgFlags }
    @discardableResult func down(_ code: UInt16, _ m: Mods = [], after dt: TimeInterval = 0.01, repeatEvent: Bool = false) -> Decision {
        t += dt; return engine.handle(KeyEvent(.down, .code(code), flags: flags(m), isRepeat: repeatEvent, time: t))
    }
    @discardableResult func up(_ code: UInt16, _ m: Mods = [], after dt: TimeInterval = 0.05) -> Decision {
        t += dt; return engine.handle(KeyEvent(.up, .code(code), flags: flags(m), time: t))
    }
    @discardableResult func modChange(_ code: UInt16, _ m: Mods, after dt: TimeInterval = 0.01) -> Decision {
        t += dt; return engine.handle(KeyEvent(.flags, .code(code), flags: flags(m), time: t))
    }
    func fired(_ d: Decision) -> [UUID] { d.commands.compactMap { if case .fire(let f) = $0 { return f.item }; return nil } }
    func fired(_ cs: [EngineCommand]) -> [UUID] { cs.compactMap { if case .fire(let f) = $0 { return f.item }; return nil } }
    func tick(_ dt: TimeInterval) -> [EngineCommand] { t += dt; return engine.tick(t) }

    func testPressedFiresAndSwallows() {
        let id = add(.hotkey(Combo(code: 40, [.control, .option])))
        reload()
        let d = down(40, [.leftControl, .leftOption])
        XCTAssertEqual(fired(d), [id]); XCTAssertFalse(d.pass)
        XCTAssertFalse(up(40, [.leftControl, .leftOption]).pass)
        // Without the modifiers the key passes untouched.
        XCTAssertTrue(down(40).pass); XCTAssertTrue(fired(down(40)).isEmpty)
    }

    func testExactVersusLooseModifiers() {
        let exact = add(.hotkey(Combo(code: 40, [.command])))
        reload()
        XCTAssertTrue(fired(down(40, [.leftCommand, .leftShift])).isEmpty, "extra Shift: exact doesn't fire")
        up(40, [.leftCommand, .leftShift])
        doc.items[0].triggers[0] = .hotkey(Combo(.code(40), Mods.bits(.command, .either), loose: true))
        reload()
        XCTAssertEqual(fired(down(40, [.leftCommand, .leftShift])), [exact])
    }

    func testLeftRightModifiers() {
        let right = add(.hotkey(Combo(.code(4), [.rightCommand])))
        reload()
        XCTAssertTrue(fired(down(4, [.leftCommand])).isEmpty)
        up(4, [.leftCommand])
        XCTAssertEqual(fired(down(4, [.rightCommand])), [right])
    }

    func testFnImpliedOnFunctionKeys() {
        let id = add(.hotkey(Combo(code: 96, [.control])))   // ⌃F5
        reload()
        XCTAssertEqual(fired(down(96, [.leftControl, .fn])), [id], "fn rides along with F-keys")
        up(96, [.leftControl, .fn])
        let other = add(.hotkey(Combo(code: 0, [.control])), name: "Y")
        reload()
        XCTAssertTrue(fired(down(0, [.leftControl, .fn])).isEmpty, "but not with letters")
        _ = other
    }

    func testReleaseFire() {
        let id = add(.hotkey(Combo(code: 111, []), .released))
        reload()
        XCTAssertTrue(fired(down(111)).isEmpty)
        XCTAssertEqual(fired(up(111)), [id])
    }

    func testRepeatWhileHeld() {
        let id = add(.hotkey(Combo(code: 126, [.option]), .repeating(delayMs: 0, intervalMs: 0)))
        reload()
        XCTAssertEqual(fired(down(126, [.leftOption])), [id])
        XCTAssertTrue(fired(tick(0.2)).isEmpty, "before the repeat delay")
        XCTAssertEqual(fired(tick(0.25)), [id])
        XCTAssertEqual(fired(tick(0.1)), [id])
        // System auto-repeat events are swallowed, not fired again.
        let r = down(126, [.leftOption], repeatEvent: true)
        XCTAssertFalse(r.pass); XCTAssertTrue(fired(r).isEmpty)
        up(126, [.leftOption])
        XCTAssertTrue(fired(tick(0.5)).isEmpty, "stops on release")
    }

    func testLongPressAndTapOnOneKey() {
        let long = add(.hotkey(Combo(code: 105, []), .longPress(ms: 0, onRelease: false)), name: "long")
        let tap = add(.hotkey(Combo(code: 105, []), .tapped(count: 1, only: false)), name: "tap")
        reload()
        down(105)
        XCTAssertEqual(fired(up(105, after: 0.1)), [tap], "quick press = tap")
        down(105, after: 1)
        XCTAssertEqual(fired(tick(0.6)), [long], "held = long press, while still down")
        XCTAssertTrue(fired(up(105, after: 0.1)).isEmpty, "no tap after a long press")
    }

    func testDoubleTapOnly() {
        let once = add(.hotkey(Combo(code: 107, []), .tapped(count: 1, only: true)), name: "once")
        let twice = add(.hotkey(Combo(code: 107, []), .tapped(count: 2, only: false)), name: "twice")
        reload()
        down(107); XCTAssertTrue(fired(up(107)).isEmpty, "only-once waits")
        XCTAssertEqual(fired(tick(0.35)), [once], "fires when no second tap follows")
        down(107, after: 1); up(107)
        down(107, after: 0.1); XCTAssertEqual(fired(up(107)), [twice])
        XCTAssertTrue(fired(tick(0.5)).isEmpty, "the single tap was cancelled by the second")
    }

    func testModifierOnlyTapAndDouble() {
        let tap = add(Trigger(.modifierOnly(ModifierTrigger([.rightCommand], .tap))), name: "tap")
        let dbl = add(Trigger(.modifierOnly(ModifierTrigger(Mods.bits(.shift, .either), .doubleTap))), name: "double")
        reload()
        XCTAssertTrue(modChange(54, [.rightCommand]).pass, "modifiers always reach apps")
        XCTAssertEqual(fired(modChange(54, [])), [tap])
        // Left ⌘ doesn't count for a right-⌘ trigger.
        modChange(55, [.leftCommand]); XCTAssertTrue(fired(modChange(55, [])).isEmpty)
        // Using the modifier with a key is not a tap.
        modChange(54, [.rightCommand]); down(0, [.rightCommand]); up(0, [.rightCommand]); XCTAssertTrue(fired(modChange(54, [])).isEmpty)
        // ⇧⇧
        modChange(56, [.leftShift], after: 1); modChange(56, []); modChange(60, [.rightShift], after: 0.1)
        XCTAssertEqual(fired(modChange(60, [])), [dbl], "either side counts for an either-side trigger")
    }

    func testFnTap() {
        let id = add(Trigger(.modifierOnly(ModifierTrigger([.fn], .tap))))
        reload()
        modChange(63, [.fn]); XCTAssertEqual(fired(modChange(63, [])), [id])
        modChange(63, [.fn]); down(96, [.fn]); up(96, [.fn]); XCTAssertTrue(fired(modChange(63, [])).isEmpty)
    }

    func testModifierHold() {
        let hold = add(Trigger(.modifierOnly(ModifierTrigger(Mods.bits(.option, .either), .hold, holdMs: 0))))
        reload()
        modChange(58, [.leftOption])
        XCTAssertEqual(fired(tick(0.45)), [hold])
        XCTAssertTrue(fired(modChange(58, [])).isEmpty, "a hold is not also a tap")
    }

    func testHyperFromCapsLock() {
        doc.settings.hyper.source = .capsLock
        let id = add(.hotkey(Combo(code: 38, [.control, .option, .shift, .command])))  // ✦J
        reload()
        XCTAssertFalse(down(KeyCodes.f18).pass, "the Hyper key itself is swallowed")
        let d = down(38)
        XCTAssertEqual(fired(d), [id]); XCTAssertFalse(d.pass)
        up(38)
        // A key with no hotkey is re-sent with Hyper modifiers.
        let k = down(0)
        XCTAssertEqual(k.replacement, [Synth(.down, .code(0), doc.settings.hyper.mods)])
        XCTAssertEqual(up(0).replacement, [Synth(.up, .code(0), doc.settings.hyper.mods)])
        up(KeyCodes.f18)
        // Quick tap alone sends Escape.
        down(KeyCodes.f18, after: 1)
        let tap = up(KeyCodes.f18, after: 0.1)
        XCTAssertEqual(tap.commands, [.post([Synth(.down, .code(53), []), Synth(.up, .code(53), [])])])
        // A slow press alone sends nothing.
        down(KeyCodes.f18, after: 1)
        XCTAssertTrue(up(KeyCodes.f18, after: 0.6).commands.isEmpty)
    }

    func testPassThrough() {
        let id = add(.hotkey(Combo(code: 8, [.command])), pass: true)
        reload()
        let d = down(8, [.leftCommand])
        XCTAssertEqual(fired(d), [id]); XCTAssertTrue(d.pass)
    }

    func testOurOwnKeysNeverFire() {
        _ = add(.hotkey(Combo(code: 8, [.command])))
        reload()
        t += 0.01
        let d = engine.handle(KeyEvent(.down, .code(8), flags: flags([.leftCommand]), time: t, origin: .ours))
        XCTAssertTrue(d.pass); XCTAssertTrue(fired(d).isEmpty)
        let other = engine.handle(KeyEvent(.down, .code(8), flags: flags([.leftCommand]), time: t + 0.1, origin: .otherApp))
        XCTAssertTrue(fired(other).isEmpty, "other software's keys only fire items that accept them")
    }

    func testPauseAndToggleShortcut() {
        doc.settings.toggleShortcut = Combo(code: 17, [.control, .option, .command])
        let id = add(.hotkey(Combo(code: 40, [.control])))
        reload()
        engine.enabled = false
        XCTAssertTrue(down(40, [.leftControl]).pass, "paused: everything passes")
        up(40, [.leftControl])
        let d = down(17, [.leftControl, .leftOption, .leftCommand])
        XCTAssertEqual(d.commands, [.toggleHotkeys]); XCTAssertFalse(d.pass)
        up(17, [.leftControl, .leftOption, .leftCommand])
        engine.enabled = true
        XCTAssertEqual(fired(down(40, [.leftControl])), [id])
    }

    func testEmergencyStop() {
        _ = add(.hotkey(Combo(code: 40, [.control])))
        reload()
        down(49, [.leftControl])
        let d = down(53, [.leftControl])
        XCTAssertEqual(d.commands, [.emergencyStop])
    }

    func testDuplicatesAskOrRunAll() {
        let a = add(.hotkey(Combo(code: 40, [.control])), name: "A")
        let b = add(.hotkey(Combo(code: 40, [.control])), name: "B")
        reload()
        let d = down(40, [.leftControl])
        guard case .choose(let fs)? = d.commands.first else { return XCTFail("expected a chooser") }
        XCTAssertEqual(Set(fs.map(\.item)), [a, b])
        up(40, [.leftControl])
        doc.settings.runAllDuplicates = true
        reload()
        XCTAssertEqual(Set(fired(down(40, [.leftControl]))), [a, b])
    }

    func testRunawayGuard() {
        _ = add(.hotkey(Combo(code: 40, [.control])))
        doc.settings.runawayPerSecond = 5
        reload()
        var hit = false
        for _ in 0..<8 {
            let d = down(40, [.leftControl], after: 0.02)
            if d.commands.contains(where: { if case .runaway = $0 { return true }; return false }) { hit = true }
            up(40, [.leftControl], after: 0.02)
        }
        XCTAssertTrue(hit); XCTAssertFalse(engine.enabled, "hotkeys pause until the user answers")
    }

    func testRecordingPassesEverything() {
        _ = add(.hotkey(Combo(code: 40, [.control])))
        reload()
        engine.recording = true
        XCTAssertTrue(down(40, [.leftControl]).pass)
    }

    func testDisabledGroupAndContextFilter() {
        let id = add(.hotkey(Combo(code: 40, [.control])))
        doc.groups[0].enabled = false
        reload()
        XCTAssertTrue(fired(down(40, [.leftControl])).isEmpty)
        up(40, [.leftControl])
        doc.groups[0].enabled = true
        reload()
        engine.isActive = { $0 != id }
        XCTAssertTrue(fired(down(40, [.leftControl])).isEmpty)
    }
}

final class ModelTests: XCTestCase {
    func testFlagsRoundTrip() {
        let m: Mods = [.rightCommand, .leftShift, .fn]
        XCTAssertEqual(Mods(cgFlags: m.cgFlags), m)
        XCTAssertEqual(Mods(cgFlags: Mods.cgCommand), [.leftCommand], "generic bit only: left assumed")
    }
    func testDisplay() {
        XCTAssertEqual(Combo(code: 40, [.control, .option]).display, "⌃⌥K")
        XCTAssertEqual(Combo(code: 38, [.control, .option, .shift, .command]).display, "✦J")
        XCTAssertEqual(Combo(.code(49), [.rightCommand]).display, "R⌘Space")
    }
    func testHIDUsages() {
        XCTAssertEqual(KeyCodes.hidUsage(KeyCodes.capsLock), 0x700000039)
        XCTAssertEqual(KeyCodes.hidUsage(KeyCodes.f18), 0x70000006D)
        XCTAssertEqual(KeyCodes.code(forHIDUsage: 0x700000029), 53)
    }
    func testStoreRoundTripAndErrors() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hk-store-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let s = Store(folder: dir)
        var d = Document.fresh()
        var it = Item(name: "One", group: d.groups[0].id)
        it.triggers = [.hotkey(Combo(code: 40, [.command]), .tapped(count: 2, only: true))]
        it.actions = [ActionStep(.openURL("https://example.com", with: nil, background: false))]
        d.items = [it]
        try s.save(d)
        let back = try s.load()
        XCTAssertEqual(back.items.first?.triggers, d.items.first?.triggers)
        XCTAssertEqual(try Store.encoder().encode(back), try Store.encoder().encode(d), "dates are stored in whole seconds")
        try Data("{\"formatVersion\": 1, \"items\": 3}".utf8).write(to: s.file)
        XCTAssertThrowsError(try s.load()) { e in XCTAssertTrue("\(e)".contains("isn't valid")) }
        try Data("{\"formatVersion\": 99}".utf8).write(to: s.file)
        XCTAssertThrowsError(try s.load()) { e in XCTAssertTrue("\(e)".contains("newer version")) }
    }
    func testConflicts() {
        var d = Document.fresh()
        var a = Item(name: "A", group: d.groups[0].id)
        a.triggers = [.hotkey(Combo(code: 40, [.control]))]
        d.items = [a]
        XCTAssertEqual(Conflicts.own(.hotkey(Combo(code: 40, [.control])), in: d, excluding: nil).map(\.name), ["A"])
        XCTAssertTrue(Conflicts.own(.hotkey(Combo(code: 40, [.control]), .longPress(ms: 0, onRelease: false)), in: d, excluding: nil).isEmpty,
                      "press and long press on one key may coexist")
        XCTAssertEqual(SystemShortcuts.clash(Combo(code: 49, [.command]))?.name, "Spotlight")
        XCTAssertNotNil(Conflicts.validate(Combo(code: 53, [.option, .command])))
        XCTAssertNotNil(Conflicts.validate(Combo(code: 0, [])))
        XCTAssertNil(Conflicts.validate(Combo(code: 105, [])))
    }
    func testImportStripsTriggers() {
        var d = Document.fresh()
        var it = Item(name: "Shared", group: UUID())
        it.triggers = [.hotkey(Combo(code: 40, [.command]))]
        let n = Store.merge(Store.Bundle(groups: [], items: [it]), into: &d, keepTriggers: false)
        XCTAssertEqual(n, 1); XCTAssertTrue(d.items[0].triggers.isEmpty); XCTAssertEqual(d.items[0].group, d.groups[0].id)
    }
}
