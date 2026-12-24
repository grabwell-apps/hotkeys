import XCTest
@testable import HotkeyCore

/// M4: tap-hold, layers, sequences, keys together, one-shot, caps word and the rest, fed with explicit times.
final class AdvancedTests: XCTestCase {
    var doc = Document.fresh()
    var engine = Engine()
    var t: TimeInterval = 100

    // Key codes.
    let A: UInt16 = 0, S: UInt16 = 1, D: UInt16 = 2, F: UInt16 = 3, J: UInt16 = 38, K: UInt16 = 40, U: UInt16 = 32
    let space: UInt16 = 49, esc: UInt16 = 53, minus: UInt16 = 27, B: UInt16 = 11

    func reload() {
        var tm = Timing(); tm.tapMax = 0.3; tm.multiTapGap = 0.3; tm.longPress = 0.5
        engine.load(doc, timing: tm)
    }
    @discardableResult func add(_ trig: Trigger, group: UUID? = nil, name: String = "X") -> UUID {
        var it = Item(name: name, group: group ?? doc.groups[0].id)
        it.triggers = [trig]
        doc.items.append(it)
        return it.id
    }
    @discardableResult func down(_ c: UInt16, _ m: Mods = [], after dt: TimeInterval = 0.01, repeatEvent: Bool = false) -> Decision {
        t += dt; return engine.handle(KeyEvent(.down, .code(c), flags: m.cgFlags, isRepeat: repeatEvent, time: t))
    }
    @discardableResult func up(_ c: UInt16, _ m: Mods = [], after dt: TimeInterval = 0.01) -> Decision {
        t += dt; return engine.handle(KeyEvent(.up, .code(c), flags: m.cgFlags, time: t))
    }
    @discardableResult func flags(_ c: UInt16, _ m: Mods, after dt: TimeInterval = 0.01) -> Decision {
        t += dt; return engine.handle(KeyEvent(.flags, .code(c), flags: m.cgFlags, time: t))
    }
    func tick(_ dt: TimeInterval) -> [EngineCommand] { t += dt; return engine.tick(t) }

    func s(_ x: Synth) -> String { "\(x.kind == .down ? "↓" : "↑")\(x.mods.glyphs())\(x.key.glyph)" }
    /// What reaches apps, in order: posted keys from commands, then the replacement, then "pass" if the original goes on.
    func outs(_ cs: [EngineCommand]) -> [String] { cs.flatMap { c -> [String] in if case .post(let p) = c { return p.map(s) }; return [] } }
    func outs(_ d: Decision) -> [String] { outs(d.commands) + (d.replacement ?? []).map(s) + (d.pass && d.replacement == nil ? ["pass"] : []) }
    func fired(_ cs: [EngineCommand]) -> [UUID] { cs.compactMap { if case .fire(let f) = $0 { return f.item }; return nil } }
    func fired(_ d: Decision) -> [UUID] { fired(d.commands) }
    func g(_ c: UInt16) -> String { KeyCodes.glyph(c) }

    // MARK: Tap-hold

    func testCapsLockEscapeControl() {
        doc.keyRules = [AdvancedPresets.capsTapHold(hyper: false)]
        reload()
        let caps = KeyCodes.capsRuleCode
        XCTAssertEqual(outs(down(caps)), [])
        XCTAssertEqual(outs(up(caps, after: 0.1)), ["↓\(g(esc))", "↑\(g(esc))"], "a tap gives Escape")
        down(caps, after: 0.5)
        let d = down(J, after: 0.05)
        XCTAssertEqual(outs(d), ["↓⌃\(g(59))", "↓⌃\(g(J))"], "another key: Control is posted, then ⌃J")
        XCTAssertEqual(outs(up(J)), ["↑⌃\(g(J))"])
        XCTAssertEqual(outs(up(caps)), ["↑\(g(59))"], "Control released, no Escape")
    }

    func testTapTimeoutMeansNoTap() {
        doc.keyRules = [AdvancedPresets.capsTapHold(hyper: false)]
        reload()
        down(KeyCodes.capsRuleCode)
        XCTAssertEqual(outs(up(KeyCodes.capsRuleCode, after: 1.5)), [], "held past the 1 s tap-alone timeout: no Escape")
    }

    func testHomeRowModsPermissiveAndRoll() {
        doc.keyRules = AdvancedPresets.homeRowMods(.cags)
        reload()
        // A held, J tapped inside: A is Control.
        down(A, after: 1)
        XCTAssertEqual(outs(down(J, after: 0.03)), [])
        let d = up(J, after: 0.03)
        XCTAssertEqual(outs(d), ["↓⌃\(g(59))", "↓⌃\(g(J))", "↑⌃\(g(J))"])
        XCTAssertEqual(outs(up(A)), ["↑\(g(59))"])
        // Roll D then U, D released first: types "du".
        down(D, after: 1)
        down(U, after: 0.03)
        XCTAssertEqual(outs(up(D, after: 0.03)), ["↓\(g(D))", "↑\(g(D))", "↓\(g(U))"])
        XCTAssertEqual(outs(up(U)), ["pass"])
    }

    func testPlainWhileTyping() {
        doc.keyRules = AdvancedPresets.homeRowMods(.cags)
        reload()
        down(J, after: 1); up(J)
        XCTAssertEqual(outs(down(A, after: 0.05)), ["pass"], "within 150 ms of the last key: plain A")
        XCTAssertEqual(outs(up(A)), ["pass"])
    }

    func testHoldTimeoutAndHoldAlone() {
        var rule = AdvancedPresets.homeRowMods(.cags)[0]
        if case .tapHold(var th) = rule.kind { th.holdAlone = .key(.escape); rule.kind = .tapHold(th) }
        doc.keyRules = [rule]
        reload()
        down(A, after: 1)
        XCTAssertEqual(outs(tick(0.25)), ["↓⌃\(g(59))"], "held past 200 ms: Control")
        XCTAssertEqual(outs(up(A, after: 0.1)), ["↑\(g(59))", "↓\(g(esc))", "↑\(g(esc))"], "released alone: the hold-alone output")
    }

    func testOppositeHandAndTapKeys() {
        var rule = AdvancedPresets.homeRowMods(.cags)[0]   // A, left hand
        if case .tapHold(var th) = rule.kind { th.decision = .oppositeHand; th.tapKeys = [.code(B)]; rule.kind = .tapHold(th) }
        doc.keyRules = [rule]
        reload()
        down(A, after: 1)
        XCTAssertEqual(outs(down(S, after: 0.03)), ["↓\(g(A))", "↓\(g(S))"], "same hand: A types")
        up(S); up(A)
        down(A, after: 1)
        XCTAssertEqual(outs(down(J, after: 0.03)), ["↓⌃\(g(59))", "↓⌃\(g(J))"], "other hand: Control")
        up(J); up(A)
    }

    func testLayerFromHeldSpace() {
        var layer = Group(name: "SpaceFN")
        layer.mode.activation = .switched
        doc.groups.append(layer)
        let (rule, remaps) = AdvancedPresets.spaceFN(layer: layer.id)
        doc.keyRules = [rule]
        doc.remaps = remaps
        reload()
        down(space, after: 1)
        let d = down(J, after: 0.03)
        XCTAssertEqual(outs(d), ["↓\(g(123))"], "Space held: J is the left arrow")
        XCTAssertTrue(d.commands.contains(.modeChanged(layer.id, on: true)))
        up(J)
        let r = up(space)
        XCTAssertTrue(r.commands.contains(.modeChanged(layer.id, on: false)))
        XCTAssertEqual(outs(down(J, after: 1)), ["pass"], "layer off: J is J")
    }

    func testRepressHoldsTapKey() {
        var rule = AdvancedPresets.homeRowMods(.cags)[0]
        if case .tapHold(var th) = rule.kind { th.repressMs = 200; th.idleMs = 0; rule.kind = .tapHold(th) }
        doc.keyRules = [rule]
        reload()
        down(A, after: 1); up(A, after: 0.05)
        XCTAssertEqual(outs(down(A, after: 0.1)), ["↓\(g(A))"], "tapped then held: A held down")
        XCTAssertEqual(outs(down(A, after: 0.5, repeatEvent: true)), ["↓\(g(A))"], "and it repeats")
        XCTAssertEqual(outs(up(A)), ["↑\(g(A))"])
    }

    func testCapsLongHoldTogglesCapsLock() {
        var rule = AdvancedPresets.capsTapHold(hyper: true)
        if case .tapHold(var th) = rule.kind { th.capsLockOnLongHold = true; th.decision = .timeout; rule.kind = .tapHold(th) }
        doc.keyRules = [rule]
        reload()
        down(KeyCodes.capsRuleCode)
        _ = tick(0.3)
        let d = up(KeyCodes.capsRuleCode, after: 0.5)
        XCTAssertTrue(d.commands.contains(.lockKey(.capsLock, .toggle)))
        XCTAssertTrue(d.commands.contains(.log("Caps Lock toggled (long hold)")))
    }

    func testMouseClickDecidesHold() {
        doc.keyRules = [AdvancedPresets.capsTapHold(hyper: false)]
        reload()
        down(KeyCodes.capsRuleCode)
        t += 0.05
        let (m, cmds) = engine.mouseDown(time: t)
        XCTAssertEqual(m, [.leftControl])
        XCTAssertEqual(outs(cmds), ["↓⌃\(g(59))"])
        XCTAssertEqual(outs(up(KeyCodes.capsRuleCode)), ["↑\(g(59))"], "no Escape after a click")
    }

    // MARK: Tap dance, one-shot, caps word

    func testTapDance() {
        doc.keyRules = [KeyRule(.code(F), .tapDance(TapDance([.key(HIDKey(code: F)!), .key(.escape), .text("hello")])))]
        reload()
        down(F); up(F)
        down(F, after: 0.1); up(F)
        XCTAssertEqual(outs(tick(0.35)), ["↓\(g(esc))", "↑\(g(esc))"], "two taps: step 2 after the wait")
        down(F, after: 1); up(F); down(F, after: 0.1); up(F); down(F, after: 0.1)
        XCTAssertTrue(up(F).commands.contains(.typeText("hello")), "three taps: the last step at once")
    }

    func testOneShotShift() {
        doc.keyRules = [KeyRule(.code(KeyCodes.leftShift), .oneShot(OneShot(.modifiers([.leftShift]))))]
        reload()
        flags(KeyCodes.leftShift, [.leftShift]); flags(KeyCodes.leftShift, [])
        XCTAssertEqual(engine.state.oneShotMods, [.leftShift])
        XCTAssertEqual(outs(down(J)), ["↓⇧\(g(J))"])
        up(J)
        XCTAssertEqual(outs(down(K)), ["pass"], "only the next key")
        up(K)
        flags(KeyCodes.leftShift, [.leftShift]); flags(KeyCodes.leftShift, [])
        flags(KeyCodes.leftShift, [.leftShift]); flags(KeyCodes.leftShift, [])
        XCTAssertEqual(engine.state.oneShotMods, [], "pressed again: cancelled")
        flags(KeyCodes.leftShift, [.leftShift]); flags(KeyCodes.leftShift, [])
        _ = tick(3.5)
        XCTAssertEqual(engine.state.oneShotMods, [], "timed out")
    }

    func testCapsWord() {
        reload()
        _ = engine.setCapsWord(.on, time: t)
        XCTAssertEqual(outs(down(A)), ["↓⇧\(g(A))"])
        up(A)
        XCTAssertEqual(outs(down(minus)), ["↓⇧\(g(minus))"], "minus becomes underscore")
        up(minus)
        XCTAssertEqual(outs(down(18)), ["pass"], "digits carry on")
        up(18)
        XCTAssertEqual(outs(down(space)), ["pass"])
        XCTAssertFalse(engine.state.capsWord, "space ends it")
    }

    // MARK: Keys together

    func testChordAndReplay() {
        doc.keyRules = [KeyRule(.code(J), .simultaneous(SimultaneousRule(KeyChord([.code(J), .code(K)]), .key(.escape))))]
        reload()
        XCTAssertEqual(outs(down(J)), [])
        XCTAssertEqual(outs(down(K, after: 0.02)), ["↓\(g(esc))"])
        XCTAssertEqual(outs(up(J)), ["↑\(g(esc))"])
        XCTAssertEqual(outs(up(K)), [])
        // J alone: replayed after the threshold.
        down(J, after: 1)
        XCTAssertEqual(outs(tick(0.06)), ["↓\(g(J))"])
        XCTAssertEqual(outs(up(J)), ["pass"])
        // J then K too slowly: both type.
        down(J, after: 1)
        XCTAssertEqual(outs(down(K, after: 0.1)), ["↓\(g(J))", "↓\(g(K))"])
    }

    func testChordItem() {
        let id = add(Trigger(.simultaneous(KeyChord([.code(S), .code(D)]))))
        reload()
        down(D)
        XCTAssertEqual(fired(down(S, after: 0.01)), [id])
    }

    // MARK: Sequences

    func testShortcutSequence() {
        let id = add(Trigger(.sequence(KeySequence([Combo(code: A, [.control]), Combo(code: S)]))))
        reload()
        XCTAssertEqual(outs(down(A, [.leftControl])), [])
        up(A, [.leftControl])
        XCTAssertEqual(engine.state.hints.map(\.keys), [g(S)])
        let d = down(S, after: 0.2)
        XCTAssertEqual(fired(d), [id]); XCTAssertFalse(d.pass)
        XCTAssertFalse(up(S).pass)
        // Wrong follow-up: ⌃A goes out, then the key.
        down(A, [.leftControl], after: 1); up(A, [.leftControl])
        XCTAssertEqual(outs(down(K)), ["↓⌃\(g(A))", "↑⌃\(g(A))", "↓\(g(K))"])
        // Too slow.
        up(K)
        down(A, [.leftControl], after: 1); up(A, [.leftControl])
        XCTAssertEqual(outs(tick(1.1)), ["↓⌃\(g(A))", "↑⌃\(g(A))"])
    }

    func testLeaderTypeOutAndKeepPartial() {
        var q = KeySequence([Combo(code: 42), Combo(code: F), Combo(code: D)])   // \ f d
        q.input = .typeOutOnFail
        let id = add(Trigger(.sequence(q)))
        reload()
        down(42); up(42); down(F); up(F)
        XCTAssertEqual(fired(down(D)), [id])
        up(D)
        down(42, after: 1); up(42); down(F); up(F)
        XCTAssertEqual(outs(down(J)), ["↓\(g(42))", "↑\(g(42))", "↓\(g(F))", "↑\(g(F))", "↓\(g(J))"], "no match: everything typed out")
        up(J)
        // ⌃K then ⌃1, ⌃2 while ⌃ stays down.
        let one = add(Trigger(.sequence(KeySequence([Combo(code: K, [.control]), Combo(code: 18, [.control])]))))
        let two = add(Trigger(.sequence(KeySequence([Combo(code: K, [.control]), Combo(code: 19, [.control])]))))
        reload()
        down(K, [.leftControl], after: 1); up(K, [.leftControl])
        XCTAssertEqual(fired(down(18, [.leftControl])), [one]); up(18, [.leftControl])
        XCTAssertEqual(fired(down(19, [.leftControl])), [two]); up(19, [.leftControl])
        XCTAssertEqual(outs(down(J)), ["pass"], "afterwards a plain key passes without the prefix")
    }

    func testAnyOrderAndAnyKeyStep() {
        var q = KeySequence([Combo(code: 42), Combo(code: A), Combo(code: S)])
        q.anyOrder = true
        let id = add(Trigger(.sequence(q)))
        let anyID = add(Trigger(.sequence(KeySequence([Combo(code: 50), Combo(.code(KeyCodes.anyKey))]))))
        reload()
        down(42); up(42); down(S); up(S)
        XCTAssertEqual(fired(down(A)), [id])
        up(A)
        down(50, after: 1); up(50)
        let d = down(K)
        XCTAssertEqual(fired(d), [anyID])
        if case .fire(let f) = d.commands.first { XCTAssertEqual(f.key, .code(K), "the key pressed is passed on") }
    }

    // MARK: Typed strings, hold-a-key combos, any key

    func testTypedString() {
        var ty = TypedSequence("fd")
        ty.deleteTyped = true
        let id = add(Trigger(.typed(ty)))
        reload()
        XCTAssertEqual(outs(down(F)), ["pass"]); up(F)
        let d = down(D, after: 0.1)
        XCTAssertEqual(fired(d), [id])
        XCTAssertEqual(outs(d), ["↓\(g(51))", "↑\(g(51))"], "the f is deleted and the d never typed")
        XCTAssertFalse(up(D).pass)
        // Too slow between keys: no match.
        down(F, after: 1); up(F)
        XCTAssertTrue(fired(down(D, after: 1.5)).isEmpty)
    }

    func testHoldSpacePressJ() {
        let id = add(Trigger(.withHeld(HeldCombo(held: [.code(space)], key: Combo(code: J)))))
        reload()
        XCTAssertEqual(outs(down(space)), [])
        let d = down(J, after: 0.05)
        XCTAssertEqual(fired(d), [id]); XCTAssertFalse(d.pass)
        up(J)
        XCTAssertEqual(outs(up(space)), [], "used: Space does nothing")
        down(space, after: 1)
        XCTAssertEqual(outs(up(space)), ["↓\(g(space))", "↑\(g(space))"], "alone: Space types")
        down(space, after: 1)
        XCTAssertEqual(outs(down(B, after: 0.02)), ["↓\(g(space))", "↓\(g(B))"], "another key: Space first, order kept")
        XCTAssertEqual(outs(up(space)), ["pass"])
    }

    func testAnyKeyTrigger() {
        let id = add(.hotkey(Combo(.code(KeyCodes.anyKey), [.leftControl, .rightControl, .leftOption, .rightOption])))
        let specific = add(.hotkey(Combo(code: J, [.control, .option])))
        reload()
        XCTAssertEqual(fired(down(J, [.leftControl, .leftOption])), [specific], "a specific hotkey wins")
        up(J, [.leftControl, .leftOption])
        let d = down(K, [.leftControl, .leftOption])
        XCTAssertEqual(fired(d), [id])
    }

    func testLongPressKeepsTyping() {
        let id = add(.hotkey(Combo(code: J), .longPress(ms: 0, onRelease: false)))
        reload()
        XCTAssertFalse(down(J).pass)
        XCTAssertEqual(outs(up(J, after: 0.1)), ["↓\(g(J))", "↑\(g(J))"], "a short press types J")
        down(J, after: 1)
        XCTAssertEqual(fired(tick(0.6)), [id])
        XCTAssertEqual(outs(up(J)), [], "a long press doesn't type")
        down(J, after: 1)
        XCTAssertEqual(outs(down(K, after: 0.05)), ["↓\(g(J))", "↓\(g(K))"], "typing on: J goes out before K")
        XCTAssertEqual(outs(up(J)), ["↑\(g(J))"])
    }

    // MARK: Modes

    func testModeCaptureAndExit() {
        var mode = Group(name: "Window mode")
        mode.mode.activation = .switched
        mode.mode.captureAll = true
        doc.groups.append(mode)
        let id = add(.hotkey(Combo(code: J)), group: mode.id)
        reload()
        XCTAssertEqual(outs(down(J)), ["pass"], "mode off: J types")
        up(J)
        let on = engine.setMode(mode.id, .on, time: t)
        XCTAssertTrue(on.contains(.modeChanged(mode.id, on: true)))
        XCTAssertEqual(fired(down(J)), [id]); up(J)
        XCTAssertFalse(down(K).pass, "captures keys it doesn't use"); up(K)
        let ex = down(esc)
        XCTAssertFalse(ex.pass)
        XCTAssertTrue(ex.commands.contains(.modeChanged(mode.id, on: false)), "Escape leaves")
        up(esc)
        XCTAssertTrue(down(J).pass)
    }

    func testOneShotModeArmedForOneKey() {
        var mode = Group(name: "Leader group")
        mode.mode.activation = .oneShot
        doc.groups.append(mode)
        let id = add(.hotkey(Combo(code: J)), group: mode.id)
        reload()
        _ = engine.setMode(mode.id, .oneShot, time: t)
        let d = down(J)
        XCTAssertEqual(fired(d), [id])
        XCTAssertTrue(d.commands.contains(.modeChanged(mode.id, on: false)))
        up(J)
        XCTAssertTrue(down(J).pass)
    }

    func testModeTimeoutAndAlsoIn() {
        var mode = Group(name: "M")
        mode.mode.activation = .switched
        mode.mode.timeoutSeconds = 2
        doc.groups.append(mode)
        var other = Group(name: "N")
        other.mode.activation = .switched
        doc.groups.append(other)
        var it = Item(name: "both", group: mode.id)
        it.triggers = [.hotkey(Combo(code: J))]
        it.alsoIn = [other.id]
        doc.items.append(it)
        reload()
        _ = engine.setMode(other.id, .on, time: t)
        XCTAssertEqual(fired(down(J)), [it.id], "also works in its second mode"); up(J)
        _ = engine.setMode(other.id, .off, time: t)
        _ = engine.setMode(mode.id, .on, time: t)
        XCTAssertTrue(tick(2.1).contains(.modeChanged(mode.id, on: false)), "times out")
    }

    // MARK: Remap options, conditions, overrides

    func testRemapOptions() {
        var once = Remap.key(HIDKey(code: F)!, HIDKey(code: J)!)
        once.options.repeatMode = .once
        var plain = Remap(.shortcut(Combo(code: A, [.control])), .key(HIDKey(code: B)!))
        plain.options.plainOutput = true
        var keys = Remap(.key(HIDKey(code: D)!), .keys([.leftShift, HIDKey(code: K)!], reverseRelease: true))
        keys.options.repeatMode = .normal
        doc.remaps = [once, plain, keys]
        reload()
        XCTAssertEqual(outs(down(F)), ["↓\(g(J))", "↑\(g(J))"], "once: pressed and released at once")
        XCTAssertEqual(outs(down(F, repeatEvent: true)), [], "no repeats")
        up(F)
        XCTAssertEqual(outs(down(A, [.leftControl])), ["↓\(g(B))"], "⌃A → plain b")
        up(A, [.leftControl])
        XCTAssertEqual(outs(down(D)), ["↓\(g(56))", "↓\(g(K))"])
        XCTAssertEqual(outs(up(D)), ["↑\(g(K))", "↑\(g(56))"], "released in reverse order")
    }

    func testLastTypedKey() {
        doc.remaps = [Remap(.key(HIDKey(code: F)!), .shortcut(KeySend([Combo(code: J, [.shift])])))]
        reload()
        XCTAssertNil(engine.lastTypedKey)
        down(K, [.leftCommand]); up(K, [.leftCommand])
        XCTAssertEqual(engine.lastTypedKey, Combo(.code(K), [.leftCommand]), "the key as typed, with its modifiers")
        flags(56, [.leftShift]); flags(56, [])
        XCTAssertEqual(engine.lastTypedKey?.key, .code(K), "modifier presses don't count")
        down(F); up(F)
        XCTAssertEqual(engine.lastTypedKey?.key, .code(J), "a remapped key counts as what it sent (H-A1.28)")
    }

    func testRemapConditionAndOverride() {
        var r = Remap.key(HIDKey(code: J)!, HIDKey(code: 123)!)
        var c = RemapCondition(); c.after = .code(K); c.withinMs = 200
        r.condition = c
        doc.remaps = [r]
        doc.overrides = [OutputOverride(from: Combo(code: 51, [.shift]), to: Combo(code: 117))]
        reload()
        XCTAssertEqual(outs(down(J)), ["pass"]); up(J)
        down(K); up(K)
        XCTAssertEqual(outs(down(J, after: 0.05)), ["↓\(g(123))"], "right after K: J is ←"); up(J)
        XCTAssertEqual(outs(down(51, [.leftShift])), ["↓\(g(117))"], "⇧⌫ becomes ⌦")
        XCTAssertEqual(outs(up(51, [.leftShift])), ["↑\(g(117))"])
    }

    func testVirtualKeyCondition() {
        var r = Remap.key(HIDKey(code: J)!, HIDKey(code: 123)!)
        var c = RemapCondition(); c.virtualKeys = ["nav"]
        r.condition = c
        doc.remaps = [r]
        reload()
        XCTAssertEqual(outs(down(J)), ["pass"]); up(J)
        _ = engine.setVirtualKey("nav", .press, time: t)
        XCTAssertEqual(outs(down(J)), ["↓\(g(123))"]); up(J)
    }

    // MARK: Chatter, Slow Keys, sticky habit, releases

    func testChatterFilter() {
        doc.settings.advanced.chatterMs = 40
        reload()
        XCTAssertTrue(down(J).pass); up(J, after: 0.005)
        XCTAssertFalse(down(J, after: 0.01).pass, "bounce ignored")
        XCTAssertFalse(up(J).pass)
        XCTAssertTrue(down(J, after: 0.1).pass)
    }

    func testSlowKeys() {
        doc.settings.advanced.slowKeysMs = 300
        doc.settings.advanced.slowKeysSound = true
        reload()
        XCTAssertFalse(down(J).pass)
        XCTAssertFalse(up(J, after: 0.1).pass, "too short: nothing")
        down(J, after: 1)
        let acc = tick(0.31)
        XCTAssertEqual(outs(acc), ["↓\(g(J))"])
        XCTAssertTrue(acc.contains(.sound("Tink")))
        XCTAssertTrue(up(J).pass)
    }

    func testSequentialModifiers() {
        doc.settings.advanced.sequentialModifiersMs = 1000
        let id = add(.hotkey(Combo(code: J, [.control, .shift])))
        reload()
        flags(59, [.leftControl]); flags(59, [])
        flags(56, [.leftShift]); flags(56, [])
        XCTAssertEqual(fired(down(J, after: 0.2)), [id])
    }

    func testReleasedForWhileHeld() {
        var it = Item(name: "HUD", group: doc.groups[0].id)
        it.triggers = [.hotkey(Combo(code: J, [.control]))]
        it.actions = [ActionStep(.showHUD(text: "held", style: .whileHeld))]
        doc.items.append(it)
        reload()
        down(J, [.leftControl])
        let d = up(J, [.leftControl])
        XCTAssertTrue(d.commands.contains { if case .released(let f) = $0 { return f.item == it.id }; return false })
    }

    func testHyperLongHold() {
        doc.settings.hyper.source = .f18
        doc.settings.hyper.longHoldTogglesCapsLock = true
        reload()
        down(KeyCodes.f18)
        XCTAssertTrue(up(KeyCodes.f18, after: 0.8).commands.contains(.lockKey(.capsLock, .toggle)))
        down(KeyCodes.f18, after: 1)
        XCTAssertFalse(up(KeyCodes.f18, after: 0.2).commands.contains(.lockKey(.capsLock, .toggle)))
    }

    func testSystemPairs() {
        doc.settings.hyper.source = .f5
        doc.keyRules = [AdvancedPresets.capsTapHold(hyper: false)]
        let p = AdvancedSystem.pairs(doc)
        XCTAssertTrue(p.contains(HIDPair(HIDKey(code: 96)!, HIDKey(code: KeyCodes.f18)!)))
        XCTAssertTrue(p.contains(HIDPair(.capsLock, HIDKey(code: KeyCodes.capsRuleCode)!)))
        doc.settings.hyper.source = .capsLock
        doc.settings.hyper.secureInputFallback = .control
        XCTAssertEqual(AdvancedSystem.pairs(doc, secureInput: true), [HIDPair(.capsLock, .leftControl)])
    }

    func testRulesRoundTripAsJSON() throws {
        doc.keyRules = AdvancedPresets.homeRowMods(.gacs) + [AdvancedPresets.capsTapHold(hyper: true)]
        let data = try JSONEncoder().encode(doc)
        let back = try JSONDecoder().decode(Document.self, from: data)
        XCTAssertEqual(back.keyRules, doc.keyRules)
    }

    // MARK: Simulator and setup check (H-A9.47)

    func testSimulatorTimeline() {
        doc.keyRules = [AdvancedPresets.capsTapHold(hyper: false)]
        let (steps, errors) = KeySimulator.parse("0 caps down\n+50 j↓\n+30 j up\n120 caps up\nbad line")
        XCTAssertEqual(steps.count, 4)
        XCTAssertEqual(errors.count, 1)
        let lines = KeySimulator.run(doc, steps: steps)
        XCTAssertEqual(lines.count, 4)
        XCTAssertTrue(lines[0].contains("held back"))
        XCTAssertTrue(lines[1].contains("sends ↓⌃\(g(59)); sends ↓⌃\(g(J))"), lines[1])
        XCTAssertTrue(lines[3].contains("sends ↑\(g(59))"), lines[3])
    }

    func testSetupCheck() {
        var mode = Group(name: "Nav"); mode.mode.activation = .switched
        doc.groups.append(mode)
        var ghost = Remap.key(HIDKey(code: J)!, HIDKey(code: 123)!); ghost.layer = UUID()
        doc.remaps = [ghost, Remap.key(HIDKey(code: F)!, HIDKey(code: J)!)]
        doc.keyRules = [KeyRule(.code(F), .capsWord), KeyRule(.code(F), .capsWord)]
        add(Trigger(.typed(TypedSequence("f"))))
        add(Trigger(.typed(TypedSequence("ab")))); add(Trigger(.typed(TypedSequence("abc"))))
        let p = SetupCheck.problems(doc)
        XCTAssertTrue(p.contains { $0.contains("no longer exists") }, "\(p)")
        XCTAssertTrue(p.contains { $0.contains("only the first works") })
        XCTAssertTrue(p.contains { $0.contains("simple remap too") })
        XCTAssertTrue(p.contains { $0.contains("at least two characters") })
        XCTAssertTrue(p.contains { $0.contains("can never fire") })
        XCTAssertTrue(p.contains { $0.contains("Nothing turns on the mode “Nav”") })
    }
}
