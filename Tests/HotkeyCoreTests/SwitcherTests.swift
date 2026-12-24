import XCTest
@testable import HotkeyCore

/// M10: switcher sessions (hold, step, commit on release, Esc, type to filter, keys inside), letter switching, list
/// building, letters given out, window hints capture and Dock badges.
final class SwitcherTests: XCTestCase {
    var doc = Document.fresh()
    var engine = Engine()
    var t: TimeInterval = 100
    let opt = Mods.leftOption

    func reload() { engine.load(doc, timing: Timing()) }
    @discardableResult func down(_ c: UInt16, _ m: Mods = [], chars: String? = nil) -> Decision {
        t += 0.02; return engine.handle(KeyEvent(.down, .code(c), flags: m.cgFlags, time: t, chars: chars))
    }
    @discardableResult func up(_ c: UInt16, _ m: Mods = []) -> Decision { t += 0.02; return engine.handle(KeyEvent(.up, .code(c), flags: m.cgFlags, time: t)) }
    @discardableResult func flags(_ c: UInt16, _ m: Mods) -> Decision { t += 0.02; return engine.handle(KeyEvent(.flags, .code(c), flags: m.cgFlags, time: t)) }
    func sw(_ d: Decision) -> [SwitcherCommand] { d.commands.compactMap { if case .switcher(let s) = $0 { return s }; return nil } }

    func addSwitcher(_ c: SwitcherConfig = SwitcherConfig()) -> UUID { doc.settings.switcher.switchers.append(c); reload(); return c.id }

    func testNothingSetUpNoTap() {
        reload()
        XCTAssertFalse(engine.needsTap)
        _ = addSwitcher()
        XCTAssertTrue(engine.needsTap)
    }

    func testHoldStepCommitOnRelease() {
        let id = addSwitcher()
        flags(58, opt)
        var d = down(48, opt)
        XCTAssertFalse(d.pass)
        XCTAssertEqual(sw(d), [.open(id, reverse: false)])
        XCTAssertFalse(up(48, opt).pass)
        d = down(48, opt)
        XCTAssertEqual(sw(d), [.step(1)])
        up(48, opt)
        XCTAssertEqual(sw(down(48, opt.union(.leftShift))), [.step(-1)])
        XCTAssertEqual(sw(down(123, opt)), [.step(-1)])
        XCTAssertEqual(sw(down(124, opt)), [.step(1)])
        XCTAssertEqual(sw(down(50, opt)), [.step(-1)])
        // Letting go of ⌥ switches.
        d = flags(58, [])
        XCTAssertEqual(sw(d), [.commit])
        XCTAssertNil(engine.switcherOpen)
        // After that Tab is an ordinary key.
        XCTAssertTrue(down(48).pass)
    }

    func testShiftOpensFromTheEnd() {
        let id = addSwitcher()
        XCTAssertEqual(sw(down(48, opt.union(.leftShift))), [.open(id, reverse: true)])
    }

    func testWrongModifiersDontOpen() {
        _ = addSwitcher()
        XCTAssertTrue(down(48, .leftCommand).pass)
        XCTAssertTrue(down(48).pass)
        var c = SwitcherConfig(); c.enabled = false; doc.settings.switcher.switchers = [c]; reload()
        XCTAssertTrue(down(48, opt).pass)
    }

    func testEscapeCancelsAndReturnCommits() {
        let c = SwitcherConfig(); _ = addSwitcher(c)
        down(48, opt)
        XCTAssertEqual(sw(down(53, opt)), [.cancel])
        XCTAssertNil(engine.switcherOpen)
        XCTAssertTrue(sw(flags(58, [])).isEmpty)
        down(48, opt)
        XCTAssertEqual(sw(down(36, opt)), [.commit])
    }

    func testNotOnReleaseNeedsReturn() {
        var c = SwitcherConfig(); c.focusOnRelease = false; _ = addSwitcher(c)
        down(48, opt)
        XCTAssertTrue(sw(flags(58, [])).isEmpty)
        XCTAssertNotNil(engine.switcherOpen)
        XCTAssertEqual(sw(down(125)), [.step(1)])
        XCTAssertEqual(sw(down(36)), [.commit])
    }

    func testStickyFromAnAction() {
        let id = UUID()
        reload()
        engine.openSwitcher(id, holding: [], key: nil)
        XCTAssertTrue(sw(flags(58, [])).isEmpty)
        XCTAssertEqual(sw(down(125)), [.step(1)])
        XCTAssertEqual(sw(down(53)), [.cancel])
        // From a hotkey still held: its key steps, letting go switches.
        engine.openSwitcher(id, holding: .leftControl, key: .code(1))
        XCTAssertEqual(sw(down(1, .leftControl)), [.step(1)])
        XCTAssertEqual(sw(flags(59, [])), [.commit])
    }

    func testKeysInsideTheSwitcher() {
        _ = addSwitcher()
        down(48, opt)
        XCTAssertEqual(sw(down(12, opt)), [.act(.quit)])
        XCTAssertEqual(sw(down(4, opt)), [.act(.hide)])
        XCTAssertEqual(sw(down(13, opt)), [.act(.close)])
        XCTAssertEqual(sw(down(46, opt)), [.act(.minimize)])
        XCTAssertEqual(sw(down(3, opt)), [.act(.fullScreen)])
        XCTAssertEqual(sw(down(15, opt)), [.act(.reveal)])
        XCTAssertEqual(sw(down(37, opt)), [.act(.launch)])
        XCTAssertEqual(sw(down(34, opt)), [.act(.info)])
        XCTAssertEqual(sw(down(40, opt)), [.step(-1)], "vim k")
        XCTAssertEqual(sw(down(38, opt)), [.step(1)], "vim j")
        XCTAssertEqual(sw(down(2, opt)), [.act(.hideOthers)])
        XCTAssertNil(engine.switcherOpen, "switch and hide the others closes it")
    }

    func testTypeToFilter() {
        _ = addSwitcher()
        down(48, opt)
        XCTAssertEqual(sw(down(44, opt)), [.filter("")])
        XCTAssertEqual(sw(down(1, opt, chars: "s")), [.filter("s")])
        XCTAssertEqual(sw(down(0, opt, chars: "a")), [.filter("sa")])
        // Q types while filtering, it doesn't quit.
        XCTAssertEqual(sw(down(12, opt, chars: "q")), [.filter("saq")])
        XCTAssertEqual(sw(down(51, opt)), [.filter("sa")])
        XCTAssertEqual(sw(down(48, opt)), [.step(1)])
        XCTAssertEqual(sw(down(53, opt)), [.filter("")], "the first Esc clears the text")
        XCTAssertEqual(sw(down(53, opt)), [.cancel])
    }

    func testKeyUpsAreSwallowed() {
        _ = addSwitcher()
        down(48, opt); XCTAssertFalse(up(48, opt).pass)
        down(12, opt); flags(58, [])
        XCTAssertFalse(up(12).pass, "the Q pressed inside stays out of the app")
        XCTAssertTrue(up(12).pass)
    }

    func testLetterSwitch() {
        doc.settings.switcher.letters.enabled = true; reload()
        XCTAssertTrue(engine.needsTap)
        var d = down(1, .rightCommand)
        XCTAssertFalse(d.pass)
        XCTAssertEqual(sw(d), [.letter("s")])
        XCTAssertFalse(up(1, .rightCommand).pass)
        d = down(1, Mods.rightCommand.union(.rightOption))
        XCTAssertEqual(sw(d), [.assignLetter("s")])
        // Left ⌘ is an ordinary shortcut.
        XCTAssertTrue(down(1, .leftCommand).pass)
        XCTAssertTrue(sw(down(1, .leftCommand)).isEmpty)
        // Not letters: passes.
        XCTAssertTrue(down(36, .rightCommand).pass)
    }

    func testLetterTriggers() {
        XCTAssertTrue(Engine.exactly(.fn, LetterTrigger.fn.mods))
        XCTAssertFalse(Engine.exactly([.fn, .leftShift], LetterTrigger.fn.mods))
        XCTAssertTrue(Engine.exactly([.rightCommand, .leftControl], LetterTrigger.commandControl.mods))
        XCTAssertTrue(Engine.exactly([.rightOption, .rightShift], LetterTrigger.rightOption.assignMods))
    }

    func testCapturedKeysForHints() {
        reload()
        engine.capturingKeys = true
        var d = down(40)
        XCTAssertFalse(d.pass)
        XCTAssertEqual(sw(d), [.captured("k")])
        XCTAssertFalse(up(40).pass)
        XCTAssertEqual(sw(down(53)), [.captured(nil)])
        XCTAssertTrue(flags(56, .leftShift).pass)
        engine.capturingKeys = false
        XCTAssertTrue(down(40).pass)
    }

    func testOurOwnKeysIgnored() {
        _ = addSwitcher()
        t += 0.02
        let d = engine.handle(KeyEvent(.down, .code(48), flags: opt.cgFlags, time: t, origin: .ours))
        XCTAssertTrue(d.pass)
        XCTAssertTrue(sw(d).isEmpty)
    }

    // MARK: Lists

    func entries() -> [SwitcherEntry] {
        var a = SwitcherEntry(window: 1, pid: 101, app: "TextEdit", bundleID: "com.apple.TextEdit", title: "Notes", recency: 0, created: 1); a.screen = 0
        var b = SwitcherEntry(window: 2, pid: 101, app: "TextEdit", bundleID: "com.apple.TextEdit", title: "Draft", recency: 2, created: 3); b.screen = 1; b.minimized = true
        var c = SwitcherEntry(window: 3, pid: 202, app: "Safari", bundleID: "com.apple.Safari", title: "Start Page", recency: 1, created: 2); c.screen = 0
        var d = SwitcherEntry(window: nil, pid: 303, app: "Music", bundleID: "com.apple.Music", title: "", recency: 3, created: 0); d.hidden = true
        var e = SwitcherEntry(window: nil, pid: 0, app: "Mail", bundleID: "com.apple.mail", title: "", recency: 9, created: 0); e.running = false
        let ta = SwitcherEntry(window: nil, pid: 101, app: "TextEdit", bundleID: "com.apple.TextEdit", title: "", recency: 0, created: 0)
        let sa = SwitcherEntry(window: nil, pid: 202, app: "Safari", bundleID: "com.apple.Safari", title: "", recency: 1, created: 0)
        return [a, b, c, d, e, ta, sa]
    }
    func titles(_ l: [SwitcherEntry]) -> [String] { l.map { $0.label(.window) } }

    func testWindowListOrderAndFilters() {
        var c = SwitcherConfig()
        var l = SwitcherList.build(entries(), c, frontPID: 101, frontScreen: 0, pointerScreen: 1)
        XCTAssertEqual(titles(l), ["Notes", "Start Page", "Draft", "Mail"], "not-running apps from the launch list go last")
        c.filter.showWindowless = true
        l = SwitcherList.build(entries(), c, frontPID: 101, frontScreen: 0, pointerScreen: 1)
        XCTAssertEqual(titles(l), ["Notes", "Start Page", "Draft", "Music", "Mail"], "apps with windows aren't listed twice")
        c.filter.showMinimized = false; c.filter.showHiddenApps = false
        l = SwitcherList.build(entries(), c, frontPID: 101, frontScreen: 0, pointerScreen: 1)
        XCTAssertEqual(titles(l), ["Notes", "Start Page", "Mail"])
        c = SwitcherConfig(); c.filter.screens = .underPointer
        XCTAssertEqual(titles(SwitcherList.build(entries(), c, frontPID: 101, frontScreen: 0, pointerScreen: 1)), ["Draft", "Mail"])
        c.filter.screens = .front
        XCTAssertEqual(titles(SwitcherList.build(entries(), c, frontPID: 101, frontScreen: 0, pointerScreen: 1)), ["Notes", "Start Page", "Mail"])
        c = SwitcherConfig(); c.filter.currentSpaceOnly = true
        var es = entries(); es[0].onScreen = false
        XCTAssertEqual(titles(SwitcherList.build(es, c, frontPID: 101, frontScreen: 0, pointerScreen: 1)), ["Start Page", "Draft", "Mail"])
        c = SwitcherConfig(); c.filter.apps = .otherApps; c.filter.excluded = ["com.apple.mail"]
        XCTAssertEqual(titles(SwitcherList.build(entries(), c, frontPID: 101, frontScreen: 0, pointerScreen: 1)), ["Start Page"])
    }

    func testOrdersAndGrouping() {
        var c = SwitcherConfig()
        c.order = .created
        XCTAssertEqual(titles(SwitcherList.build(entries(), c, frontPID: 101, frontScreen: 0, pointerScreen: 0)), ["Draft", "Start Page", "Notes", "Mail"])
        c.order = .alphabetical
        XCTAssertEqual(titles(SwitcherList.build(entries(), c, frontPID: 101, frontScreen: 0, pointerScreen: 0)), ["Start Page", "Draft", "Notes", "Mail"])
        c.order = .recent; c.groupByApp = true
        XCTAssertEqual(titles(SwitcherList.build(entries(), c, frontPID: 101, frontScreen: 0, pointerScreen: 0)), ["Notes", "Draft", "Start Page", "Mail"])
    }

    func testAppAndFrontAppLists() {
        var c = SwitcherConfig(); c.kind = .apps
        XCTAssertEqual(SwitcherList.build(entries(), c, frontPID: 101, frontScreen: 0, pointerScreen: 0).map(\.app), ["TextEdit", "Safari", "Music", "Mail"])
        c.kind = .frontAppWindows
        XCTAssertEqual(titles(SwitcherList.build(entries(), c, frontPID: 101, frontScreen: 0, pointerScreen: 0)), ["Notes", "Draft"])
    }

    func testStartIndexAndFilterText() {
        XCTAssertEqual(SwitcherList.startIndex(count: 4, reverse: false), 1)
        XCTAssertEqual(SwitcherList.startIndex(count: 4, reverse: true), 3)
        XCTAssertEqual(SwitcherList.startIndex(count: 1, reverse: false), 0)
        XCTAssertEqual(titles(SwitcherList.filtered(entries(), "text dra")), ["Draft"])
        XCTAssertEqual(SwitcherList.filtered(entries(), "").count, entries().count)
    }

    func testLabels() {
        let e = entries()[0]
        XCTAssertEqual(e.label(.both), "TextEdit – Notes")
        XCTAssertEqual(e.label(.app), "TextEdit")
        XCTAssertEqual(entries()[3].label(.window), "Music")
    }

    func testLetterAssigner() {
        let running = [("com.apple.Safari", "Safari"), ("com.apple.TextEdit", "TextEdit"), ("com.apple.systempreferences", "System Settings"),
                       ("com.apple.Terminal", "Terminal")].map { (bundleID: $0.0, name: $0.1) }
        let m = LetterAssigner.assign(running: running, custom: [LetterApp("t", AppRef(bundleID: "com.apple.Terminal", name: "Terminal"))])
        XCTAssertEqual(m["t"], "com.apple.Terminal", "the user's own letter wins")
        XCTAssertEqual(m["s"], "com.apple.Safari")
        XCTAssertEqual(m["e"], "com.apple.TextEdit", "TextEdit's first letter is taken: the next free letter of its name")
        XCTAssertEqual(m["y"], "com.apple.systempreferences")
        XCTAssertEqual(Set(m.values).count, 4)
        XCTAssertEqual(LetterAssigner.letter(code: 0), "a")
        XCTAssertNil(LetterAssigner.letter(code: 48))
    }

    func testAutoSize() {
        XCTAssertEqual(SwitcherSize.auto.tile(count: 2, screenWidth: 1440), 200)
        XCTAssertEqual(SwitcherSize.auto.tile(count: 40, screenWidth: 1440), 72)
        XCTAssertEqual(SwitcherSize.small.tile(count: 40, screenWidth: 1440), 96)
    }

    func testSwitcherKeys() {
        XCTAssertEqual(SwitcherKey.of(code: 12), .quit)
        XCTAssertNil(SwitcherKey.of(code: 0))
    }

    func testDockBadges() {
        var it = Item(name: "Safari", group: doc.groups[0].id)
        it.triggers = [Trigger(.hotkey(Combo(code: 1, [.control, .option])))]
        it.actions = [ActionStep(.openApp(AppRef(bundleID: "com.apple.Safari", name: "Safari"), OpenAppOptions()))]
        doc.items.append(it)
        var off = it; off.id = UUID(); off.enabled = false
        doc.items.append(off)
        let b = DockBadges.list(doc)
        XCTAssertEqual(b.count, 1)
        XCTAssertEqual(b.first?.bundleID, "com.apple.Safari")
        XCTAssertEqual(b.first?.keys, "⌃⌥S")
    }

    func testOldSettingsFill() throws {
        // Settings files from before M10 get the switcher fields.
        let fresh = Document.fresh()
        var json = try JSONSerialization.jsonObject(with: Store.encoder().encode(fresh)) as! [String: Any]
        var s = json["settings"] as! [String: Any]
        s.removeValue(forKey: "switcher"); json["settings"] = s
        let data = try JSONSerialization.data(withJSONObject: json)
        let filled = try Store.decode(data)
        XCTAssertEqual(filled.settings.switcher, SwitcherSettings())
    }
}
