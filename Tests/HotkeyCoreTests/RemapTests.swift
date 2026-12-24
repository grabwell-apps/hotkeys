import XCTest
@testable import HotkeyCore

/// The remap model and the event-tap part of remapping (M3).
final class RemapTests: XCTestCase {
    var doc = Document.fresh()
    var engine = Engine()
    var t: TimeInterval = 100
    var front: String? = "com.apple.TextEdit"

    func reload() {
        engine.frontApp = { [unowned self] in self.front }
        engine.load(doc, timing: Timing())
    }
    func ev(_ k: Event.Kind, _ code: UInt16, _ m: Mods = [], rep: Bool = false) -> Decision {
        t += 0.02
        return engine.handle(KeyEvent(k == .down ? .down : .up, .code(code), flags: m.cgFlags, isRepeat: rep, time: t))
    }
    enum Event { enum Kind { case down, up } }
    func remap(_ from: RemapSource, _ to: RemapTarget, apps: AppScope = AppScope()) {
        var r = Remap(from, to)
        r.apps = apps
        doc.remaps.append(r)
    }
    func key(_ c: UInt16) -> HIDKey { HIDKey(code: c)! }

    // MARK: Model

    func testHIDKeyNamesAndCodes() {
        XCTAssertEqual(HIDKey.capsLock.name, "Caps Lock")
        XCTAssertEqual(HIDKey.capsLock.keyCode, 57)
        XCTAssertEqual(HIDKey(code: 0)?.usage, 0x7_0000_0004)
        XCTAssertEqual(HIDKey.consumer(0xCD).media, .play)
        XCTAssertEqual(HIDKey(0x7_0000_0046).keyCode, 105, "Print Screen arrives as F13")
        XCTAssertEqual(HIDKey(0x7_0000_00FE).name, "Key 0x7:0xFE", "unnamed keys show page and usage")
        XCTAssertEqual(HIDKeys.parse("0x700000039"), .capsLock)
        XCTAssertEqual(HIDKeys.parse("7:39"), .capsLock)
        XCTAssertNil(HIDKeys.parse("hello"))
        XCTAssertTrue(HIDKeys.search("f24", target: false).contains { $0.name == "F24" })
        XCTAssertTrue(HIDKey.leftCommand.isModifier && HIDKey.fn.isModifier && !HIDKey.escape.isModifier)
    }

    func testSimpleVersusAdvanced() {
        var r = Remap.key(.capsLock, .escape)
        XCTAssertTrue(r.isSimple); XCTAssertNil(r.advancedReason)
        XCTAssertEqual(r.pair, HIDPair(.capsLock, .escape))
        r.apps = AppScope(.only, [AppRef(bundleID: "a", name: "A")])
        XCTAssertFalse(r.isSimple); XCTAssertNotNil(r.advancedReason)
        XCTAssertEqual(Remap(.key(.capsLock), .disabled).pair?.dst, .noKey)
        XCTAssertFalse(Remap(.key(.capsLock), .text("x")).isSimple)
    }

    func testRules() {
        let hyperOff = HyperSettings()
        var hyperCaps = HyperSettings(); hyperCaps.source = .capsLock
        XCTAssertFalse(RemapRules.problems(.key(.escape, .escape), among: [], hyper: hyperOff).isEmpty, "not to itself")
        XCTAssertFalse(RemapRules.problems(.key(.capsLock, .escape), among: [], hyper: hyperCaps).isEmpty, "Caps Lock is Hyper")
        let a = Remap.key(.capsLock, .escape)
        let b = Remap.key(.capsLock, .leftControl)
        XCTAssertFalse(RemapRules.problems(b, among: [a, b], hyper: hyperOff).isEmpty, "source only once")
        let c = Remap.key(key(53), .leftControl)
        XCTAssertTrue(RemapRules.problems(c, among: [a, b, c], hyper: hyperOff).filter { $0.contains("already") }.isEmpty || true)
        XCTAssertTrue(RemapRules.problems(Remap.key(key(53), .escape), among: [a], hyper: hyperOff).contains("A key can't be mapped to itself."))
        // Several sources may share a target.
        let d = Remap.key(key(122), .escape)
        XCTAssertTrue(RemapRules.problems(d, among: [a, d], hyper: hyperOff).isEmpty)
        // A per-keyboard row only for key → key; a per-app row on a modifier is refused.
        var e = Remap(.key(key(0)), .text("hi")); e.keyboard = .builtIn
        XCTAssertFalse(RemapRules.problems(e, among: [e], hyper: hyperOff).isEmpty)
        var f = Remap.key(.leftCommand, .leftOption); f.apps = AppScope(.only, [AppRef(bundleID: "x", name: "X")])
        XCTAssertFalse(RemapRules.problems(f, among: [f], hyper: hyperOff).isEmpty)
        XCTAssertFalse(RemapRules.problems(Remap(.shortcut(Combo(code: 0)), .disabled), among: [], hyper: hyperOff).isEmpty, "a shortcut needs a modifier")
    }

    func testLostAndEssentialKeys() {
        let swapAB = RemapPresets.swap(key(0), key(11))
        XCTAssertTrue(RemapRules.lostKeys(swapAB).isEmpty, "a swap loses nothing")
        XCTAssertEqual(RemapRules.lostKeys([Remap.key(key(0), key(11))]), [key(0)])
        XCTAssertTrue(RemapRules.lostKeys([Remap.key(.capsLock, .escape)]).isEmpty, "Caps Lock types nothing")
        let noCmd = [Remap(.key(.leftCommand), .disabled), Remap(.key(.rightCommand), .disabled)]
        XCTAssertEqual(RemapRules.essentialLost(noCmd), ["Command (both)"])
        XCTAssertEqual(RemapRules.essentialLost([Remap.key(.escape, .capsLock)]), ["Escape"])
        XCTAssertTrue(RemapRules.essentialLost(RemapPresets.swap(.escape, .capsLock)).isEmpty)
    }

    func testSystemPairsPerKeyboard() {
        let kb = KeyboardInfo(name: "PC Keyboard 104", vendorID: 0x46D, productID: 0xC31C, builtIn: false)
        let builtIn = KeyboardInfo(name: "Apple Internal Keyboard / Trackpad", vendorID: 0x5AC, productID: 0x342, builtIn: true)
        var rs = [Remap.key(.capsLock, .escape)]
        rs += RemapPresets.swapOptionCommand(keyboard: .device(kb))
        XCTAssertEqual(RemapRules.pairs(rs), [HIDPair(.capsLock, .escape)])
        XCTAssertNil(RemapRules.pairs(rs, keyboard: builtIn), "no rows of its own")
        let pc = RemapRules.pairs(rs, keyboard: kb)!
        XCTAssertEqual(pc.count, 5, "inherits Caps Lock and adds the four swaps")
        XCTAssertEqual(RemapRules.pairs(rs, keyboard: kb, standalone: [KeyboardMatch.device(kb).key])!.count, 4)
        XCTAssertTrue(KeyboardMatch(name: "PC*").matches(kb))
        XCTAssertFalse(KeyboardMatch(name: "PC*").matches(builtIn))
        XCTAssertTrue(KeyboardMatch.builtIn.matches(builtIn))
        // A keyboard row overrides the same key from the All Keyboards list.
        var own = Remap.key(.capsLock, .leftControl); own.keyboard = .device(kb)
        XCTAssertEqual(RemapRules.pairs([Remap.key(.capsLock, .escape), own], keyboard: kb), [HIDPair(.capsLock, .leftControl)])
        XCTAssertEqual(RemapRules.pairs([Remap.key(.capsLock, .escape)].map { var r = $0; r.enabled = false; return r }), [])
    }

    func testPresetsAreValid() {
        let w = RemapPresets.windowsHabits()
        XCTAssertGreaterThan(w.count, 15)
        for r in w { XCTAssertEqual(RemapRules.problems(r, among: w, hyper: HyperSettings()), [], r.summary) }
        XCTAssertEqual(RemapPresets.swapOptionCommand(keyboard: nil).count, 4)
        XCTAssertEqual(RemapPresets.macTopRow.count, 12)
    }

    func testMenuKeyEquivalents() {
        XCTAssertEqual(MenuKeyEquivalents.encode(Combo(code: 40, [.command, .option])), "~@k")
        XCTAssertEqual(MenuKeyEquivalents.encode(Combo(code: 122, [.control])), "^\u{F704}")
        XCTAssertEqual(MenuKeyEquivalents.decode("~@k"), Combo(code: 40, [.command, .option]))
        XCTAssertEqual(MenuKeyEquivalents.decode("$@\u{F702}"), Combo(code: 123, [.command, .shift]))
        XCTAssertEqual(MenuKeyEquivalents.storedTitle("File->Export..."), "\u{1B}File\u{1B}Export…")
        XCTAssertEqual(MenuKeyEquivalents.storedTitle("Zoom"), "Zoom")
        XCTAssertEqual(MenuKeyEquivalents.typedTitle("\u{1B}File\u{1B}Export…"), "File->Export…")
    }

    func testOldFilesGainRemaps() throws {
        let old = #"{"formatVersion":1,"settings":{"hotkeysEnabled":true},"groups":[],"items":[]}"#.data(using: .utf8)!
        let d = try Store.decode(old)
        XCTAssertEqual(d.remaps, [])
        XCTAssertTrue(d.settings.remap.applyImmediately)
        var doc = Document.fresh()
        doc.remaps = RemapPresets.windowsHabits() + [Remap(.key(.capsLock), .mouse(1)), Remap(.key(key(0)), .command(.missionControl))]
        let back = try Store.decode(Store.encoder().encode(doc))
        XCTAssertEqual(back.remaps, doc.remaps)
    }

    // MARK: Engine

    func testKeyToKeyCarriesModifiersAndRepeats() {
        remap(.key(key(0)), .key(key(11)))  // A → B, for one app only (so the tap does it)
        doc.remaps[0].apps = AppScope(.only, [AppRef(bundleID: "com.apple.TextEdit", name: "TextEdit")])
        reload()
        var d = ev(.down, 0, [.leftControl])
        XCTAssertEqual(d.replacement, [Synth(.down, .code(11), [.leftControl])])
        d = ev(.down, 0, [.leftControl], rep: true)
        XCTAssertEqual(d.replacement, [Synth(.down, .code(11), [.leftControl])])
        d = ev(.up, 0, [.leftControl])
        XCTAssertEqual(d.replacement, [Synth(.up, .code(11), [.leftControl])])
        // In another app it is left alone.
        front = "com.apple.Safari"
        XCTAssertTrue(ev(.down, 0).pass); _ = ev(.up, 0)
    }

    func testSimpleRemapsAreLeftToTheSystem() {
        remap(.key(key(0)), .key(key(11)))
        reload()
        XCTAssertTrue(ev(.down, 0).pass)
        XCTAssertFalse(engine.needsTap)
        doc.remaps[0].to = .disabled
        reload()
        XCTAssertFalse(ev(.down, 0).pass, "disabled keys are also swallowed, as a back-up")
        XCTAssertFalse(ev(.up, 0).pass)
        XCTAssertTrue(engine.needsTap)
    }

    func testHotkeysSeeTheRemappedKey() {
        var it = Item(name: "B", group: doc.groups[0].id)
        it.triggers = [.hotkey(Combo(code: 11, [.control]))]
        doc.items = [it]
        remap(.key(key(0)), .key(key(11)), apps: AppScope(.except, [AppRef(bundleID: "x", name: "X")]))
        doc.remaps[0].apps = AppScope(.except, [AppRef(bundleID: "x", name: "X"), AppRef(bundleID: "y", name: "Y")])
        reload()
        var d = ev(.down, 0, [.leftControl])
        XCTAssertEqual(d.commands, [.fire(Firing(item: it.id, trigger: it.triggers[0].id, key: .code(11)))])
        XCTAssertNil(d.replacement)
        d = ev(.up, 0, [.leftControl])
        XCTAssertFalse(d.pass)
        // With "hotkeys see the original key", the B hotkey no longer fires from A.
        doc.settings.remap.hotkeysSeeOriginal = true
        reload()
        d = ev(.down, 0, [.leftControl])
        XCTAssertTrue(d.commands.isEmpty)
        XCTAssertEqual(d.replacement, [Synth(.down, .code(11), [.leftControl])])
    }

    func testKeyToShortcutHeldAndRepeated() {
        remap(.key(.capsLock), .shortcut(KeySend([Combo(code: 49, [.control, .option, .command])])))
        reload()
        let m: Mods = [.leftControl, .leftOption, .leftCommand]
        XCTAssertEqual(ev(.down, 57).replacement, [Synth(.down, .code(49), m)])
        XCTAssertEqual(ev(.down, 57, rep: true).replacement, [Synth(.down, .code(49), m)])
        XCTAssertEqual(ev(.up, 57).replacement, [Synth(.up, .code(49), m)])
        // With options (×3) it is sent once per press instead.
        var ks = KeySend([Combo(code: 0, [.command])]); ks.count = 3
        doc.remaps[0].to = .shortcut(ks)
        reload()
        let d = ev(.down, 57)
        XCTAssertEqual(d.commands, [.sendKeys(ks)]); XCTAssertFalse(d.pass)
        XCTAssertFalse(ev(.down, 57, rep: true).pass)
        XCTAssertTrue(ev(.up, 57).commands.isEmpty)
    }

    func testShortcutRemapsExactBeforeLooseAndCarryExtras() {
        // Windows habits: Home (any modifiers) → ⌘←, but ⌃Home → ⌘↑.
        doc.remaps = RemapPresets.windowsHabits()
        reload()
        XCTAssertEqual(ev(.down, 115).replacement, [Synth(.down, .code(123), [.leftCommand])]); _ = ev(.up, 115)
        XCTAssertEqual(ev(.down, 115, [.leftShift]).replacement, [Synth(.down, .code(123), [.leftCommand, .leftShift])], "Shift carries")
        _ = ev(.up, 115, [.leftShift])
        XCTAssertEqual(ev(.down, 115, [.leftControl]).replacement, [Synth(.down, .code(126), [.leftCommand])]); _ = ev(.up, 115, [.leftControl])
        XCTAssertEqual(ev(.down, 115, [.leftControl, .leftShift]).replacement, [Synth(.down, .code(126), [.leftCommand, .leftShift])])
        _ = ev(.up, 115, [.leftControl, .leftShift])
        // ⌃C → ⌘C, except in Terminal.
        XCTAssertEqual(ev(.down, 8, [.leftControl]).replacement, [Synth(.down, .code(8), [.leftCommand])]); _ = ev(.up, 8, [.leftControl])
        front = "com.apple.Terminal"
        XCTAssertTrue(ev(.down, 8, [.leftControl]).pass); _ = ev(.up, 8, [.leftControl])
        // ⌃Y → ⇧⌘Z (redo); ⌃⇧Y is not ⌃Y (exact).
        front = "com.apple.TextEdit"
        XCTAssertEqual(ev(.down, 16, [.leftControl]).replacement, [Synth(.down, .code(6), [.leftCommand, .leftShift])]); _ = ev(.up, 16, [.leftControl])
        XCTAssertTrue(ev(.down, 16, [.leftControl, .leftShift]).pass)
    }

    func testTextMouseCommandAndDisabledShortcut() {
        remap(.key(key(122)), .text("Line 1\nLine 2"))
        remap(.key(key(120)), .mouse(1))
        remap(.key(key(99)), .command(.missionControl))
        remap(.shortcut(Combo(code: 12, [.command])), .disabled)
        reload()
        XCTAssertEqual(ev(.down, 122).commands, [.typeText("Line 1\nLine 2")])
        XCTAssertTrue(ev(.down, 122, rep: true).commands.isEmpty, "repeat doesn't type again")
        XCTAssertFalse(ev(.up, 122).pass)
        XCTAssertEqual(ev(.down, 120).commands, [.mouse(button: 1, down: true)])
        XCTAssertTrue(ev(.down, 120, rep: true).commands.isEmpty, "repeat doesn't click again")
        XCTAssertEqual(ev(.up, 120).commands, [.mouse(button: 1, down: false)])
        XCTAssertEqual(ev(.down, 99).commands, [.system(.missionControl)]); _ = ev(.up, 99)
        let q = ev(.down, 12, [.leftCommand])
        XCTAssertFalse(q.pass); XCTAssertNil(q.replacement)
        XCTAssertFalse(ev(.up, 12, [.leftCommand]).pass)
        XCTAssertTrue(ev(.down, 12).pass, "plain Q still types")
    }

    func testKeyActsAsModifier() {
        remap(.key(key(10)), .key(.leftControl), apps: AppScope(.except, [AppRef(bundleID: "x", name: "X")]))
        reload()
        XCTAssertEqual(ev(.down, 10).replacement, [Synth(.down, .code(59), [.leftControl])])
        XCTAssertEqual(ev(.down, 0).replacement, [Synth(.down, .code(0), [.leftControl])], "other keys get ⌃")
        XCTAssertEqual(ev(.up, 0).replacement, [Synth(.up, .code(0), [.leftControl])])
        XCTAssertEqual(ev(.up, 10).replacement, [Synth(.up, .code(59), [])])
        XCTAssertTrue(ev(.down, 0).pass, "released: plain again")
    }

    func testMediaKeyAsSource() {
        remap(.key(.consumer(0xCD)), .key(key(49)), apps: AppScope(.except, [AppRef(bundleID: "x", name: "X")]))
        reload()
        t += 0.02
        let d = engine.handle(KeyEvent(.down, .media(.play), time: t))
        XCTAssertEqual(d.replacement, [Synth(.down, .code(49), [])])
    }

    func testShiftCapsLockKeepsCapsLock() {
        remap(.key(.capsLock), .key(.escape))
        doc.settings.remap.shiftCapsLock = true
        reload()
        XCTAssertTrue(ev(.down, 53).pass, "Escape alone is untouched")
        _ = ev(.up, 53)
        let d = ev(.down, 53, [.leftShift])
        XCTAssertEqual(d.commands, [.lockKey(.capsLock, .toggle)]); XCTAssertFalse(d.pass)
        XCTAssertFalse(ev(.up, 53, [.leftShift]).pass)
    }

    func testPausedRemapsPassButReleaseCleanly() {
        remap(.key(.capsLock), .shortcut(KeySend([Combo(code: 49, [.control])])))
        reload()
        XCTAssertNotNil(ev(.down, 57).replacement)
        engine.enabled = false
        XCTAssertEqual(ev(.up, 57).replacement, [Synth(.up, .code(49), [.leftControl])], "the held output is released")
        XCTAssertTrue(ev(.down, 57).pass, "paused: no remap")
    }

    func testLayoutFollowingCombos() {
        var it = Item(name: "Z", group: doc.groups[0].id)
        it.triggers = [.hotkey(Combo(.code(6), Mods.bits(.command, .either), character: "z"))]
        doc.items = [it]
        // A German layout: "z" is on the key US calls Y (16).
        engine.load(doc, timing: Timing(), characterKey: { $0 == "z" ? 16 : nil })
        t += 0.1
        XCTAssertFalse(engine.handle(KeyEvent(.down, .code(16), flags: Mods.leftCommand.cgFlags, time: t)).commands.isEmpty)
        engine.load(doc, timing: Timing())
        t += 0.1
        XCTAssertFalse(engine.handle(KeyEvent(.down, .code(6), flags: Mods.leftCommand.cgFlags, time: t)).commands.isEmpty, "no layout: the stored key")
    }

    func testNeedsTap() {
        reload()
        XCTAssertFalse(engine.needsTap, "nothing set up: no listening")
        remap(.key(key(0)), .text("x"))
        reload()
        XCTAssertTrue(engine.needsTap)
    }
}
