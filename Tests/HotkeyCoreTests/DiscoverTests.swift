import XCTest
@testable import HotkeyCore

/// M6: the cheat sheet's hold and shortcut, its filter and order, other sources, the list as a table, search
/// qualifiers and filters.
final class DiscoverTests: XCTestCase {
    var doc = Document.fresh()
    var engine = Engine()
    var t: TimeInterval = 100
    let cmd: UInt16 = 55, C: UInt16 = 8, J: UInt16 = 38, slash: UInt16 = 44

    func reload() { engine.load(doc, timing: Timing()) }
    @discardableResult func flags(_ c: UInt16, _ m: Mods, after dt: TimeInterval = 0.01) -> Decision {
        t += dt; return engine.handle(KeyEvent(.flags, .code(c), flags: m.cgFlags, time: t))
    }
    @discardableResult func down(_ c: UInt16, _ m: Mods = [], after dt: TimeInterval = 0.01) -> Decision {
        t += dt; return engine.handle(KeyEvent(.down, .code(c), flags: m.cgFlags, time: t))
    }
    @discardableResult func up(_ c: UInt16, _ m: Mods = [], after dt: TimeInterval = 0.01) -> Decision {
        t += dt; return engine.handle(KeyEvent(.up, .code(c), flags: m.cgFlags, time: t))
    }
    func tick(_ dt: TimeInterval) -> [EngineCommand] { t += dt; return engine.tick(t) }
    func cheat(_ cs: [EngineCommand]) -> [String] {
        cs.compactMap {
            switch $0 {
            case .fire(let f) where f.item == CheatSheet.itemID: return "show"
            case .released(let f) where f.item == CheatSheet.itemID: return "hide"
            default: return nil
            }
        }
    }
    /// Something else that needs the keyboard, so the engine listens.
    func addHotkey() {
        var it = Item(name: "J", group: doc.groups[0].id); it.triggers = [.hotkey(Combo(code: J, [.command, .shift]))]
        doc.items.append(it)
    }

    // MARK: Engine

    func testHoldCommandShowsThenReleaseHides() {
        addHotkey(); reload()
        let d = flags(cmd, .leftCommand)
        XCTAssertTrue(d.pass, "holding ⌘ is never swallowed")
        XCTAssertEqual(cheat(tick(0.5)), [], "not yet")
        XCTAssertEqual(cheat(tick(0.6)), ["show"])
        XCTAssertTrue(engine.cheatShown)
        XCTAssertEqual(cheat(flags(cmd, []).commands), ["hide"])
        XCTAssertFalse(engine.cheatShown)
    }

    func testAnotherKeyCancelsTheHold() {
        addHotkey(); reload()
        flags(cmd, .leftCommand)
        down(C, .leftCommand); up(C, .leftCommand)
        XCTAssertEqual(cheat(tick(1.5)), [], "⌘C was a shortcut, not a hold")
        flags(cmd, [])
        XCTAssertEqual(cheat(flags(cmd, .leftCommand).commands), [])
        XCTAssertEqual(cheat(tick(1.1)), ["show"], "a fresh hold works again")
    }

    func testOtherModifierOrSideDoesNotShow() {
        doc.settings.cheatSheet.holdSide = .right
        addHotkey(); reload()
        flags(cmd, .leftCommand)
        XCTAssertEqual(cheat(tick(1.5)), [], "left ⌘ while right is chosen")
        flags(cmd, [])
        flags(54, .rightCommand)
        XCTAssertEqual(cheat(tick(1.1)), ["show"])
        flags(54, [])
        flags(58, .leftOption)
        XCTAssertEqual(cheat(tick(1.5)), [])
    }

    func testHoldOffAndShortcut() {
        doc.settings.cheatSheet.activation = .off
        addHotkey(); reload()
        flags(cmd, .leftCommand)
        XCTAssertEqual(cheat(tick(1.5)), [], "hold is off")
        flags(cmd, [])
        let m = Mods.bits(.control, .either).union(.bits(.option, .either)).union(.bits(.command, .either))
        let d = down(slash, m)
        XCTAssertFalse(d.pass, "the shortcut is swallowed")
        XCTAssertEqual(cheat(d.commands), ["show"])
        XCTAssertFalse(up(slash, m).pass)
    }

    func testCheatSheetClosedByTheApp() {
        addHotkey(); reload()
        flags(cmd, .leftCommand); _ = tick(1.1)
        engine.cheatSheetClosed()
        XCTAssertEqual(cheat(flags(cmd, []).commands), [], "already closed: no second hide")
    }

    func testOneShotAndPaletteGroupsSwitchOnForOneHotkey() {
        var g = HotkeyCore.Group(name: "Leader"); g.mode.activation = .oneShot
        var p = HotkeyCore.Group(name: "Palette"); p.mode.activation = .palette
        var s = HotkeyCore.Group(name: "Switched"); s.mode.activation = .switched
        doc.groups += [g, p, s]
        reload()
        _ = engine.setMode(g.id, .on, time: t)
        _ = engine.setMode(p.id, .toggle, time: t)
        _ = engine.setMode(s.id, .on, time: t)
        XCTAssertEqual(engine.adv.oneShotModes, [g.id, p.id])
        XCTAssertEqual(engine.adv.modesOn, [s.id])
        _ = engine.setMode(p.id, .toggle, time: t)
        XCTAssertFalse(engine.adv.oneShotModes.contains(p.id), "toggling again turns it off")
    }

    // MARK: Cheat sheet contents

    func entry(_ title: String, _ c: Combo, group: String = "Edit", source: ShortcutEntry.Source = .menu) -> ShortcutEntry {
        ShortcutEntry(title: title, keys: c.display, mods: c.mods, group: group, source: source, bundleID: "com.example")
    }

    func testFilterPinKnownCap() {
        let copy = entry("Copy", Combo(code: C, [.command]))
        let find = entry("Find Next", Combo(code: 5, [.command]), group: "Find")
        let hidden = entry("Hidden", Combo(code: 4, [.command, .shift]), group: "View")
        var s = CheatSheetSettings()
        XCTAssertTrue(CheatSheetFilter.matches(copy, "cop"))
        XCTAssertTrue(CheatSheetFilter.matches(copy, "cmd edit"), "modifier words and the group match")
        XCTAssertFalse(CheatSheetFilter.matches(copy, "shift"))
        XCTAssertTrue(CheatSheetFilter.matches(hidden, "⇧"), "glyphs match too")
        s.pinned = [find.key]; s.known = [hidden.key]
        let list = CheatSheetFilter.arrange([copy, find, hidden], s)
        XCTAssertEqual(list.map(\.title), ["Find Next", "Copy"])
        XCTAssertEqual(list[0].group, "Pinned")
        s.hideKnown = false
        XCTAssertEqual(CheatSheetFilter.arrange([copy, find, hidden], s).count, 3)
        s.maxItems = 1
        let many = (0..<50).map { entry("Item \($0)", Combo(code: UInt16($0 % 40), [.command])) }
        XCTAssertEqual(CheatSheetFilter.arrange(many, s).count, 20, "the cap never goes under 20")
        XCTAssertEqual(CheatSheetFilter.grouped([copy, find, copy]).map(\.0), ["Edit", "Find"])
    }

    func testHeldModifiersHighlight() {
        let e = entry("Paste and Match", Combo(code: 9, [.command, .option, .shift]))
        XCTAssertTrue(e.uses(Mods.bits(.command, .either).union(.bits(.option, .either)).union(.bits(.shift, .either))))
        XCTAssertFalse(e.uses(.bits(.command, .either)), "exactly")
        XCTAssertTrue(e.uses(.bits(.command, .either), exactly: false), "or at least")
        XCTAssertFalse(e.uses([]))
    }

    func testOtherSources() {
        let skhd = """
        # comment
        :: window : echo w
        cmd + shift - k : yabai -m window --focus north
        window < h : yabai -m window --focus west
        hyper - t : open -a Terminal
        """
        let es = SkhdConfig.entries(skhd)
        XCTAssertEqual(es.count, 3)
        XCTAssertEqual(es[0].group, "skhd (default)")
        XCTAssertTrue(es[0].mods.has(.command) && es[0].mods.has(.shift))
        XCTAssertEqual(es[1].group, "skhd (window)")
        XCTAssertEqual(es[1].keys, "H")
        XCTAssertTrue(es[2].mods.has(.control) && es[2].mods.has(.option))
        XCTAssertFalse(CuratedShortcuts.entries(for: "com.google.Chrome").isEmpty)
        XCTAssertTrue(CuratedShortcuts.entries(for: "com.example.none").isEmpty)
    }

    // MARK: The list

    func testTableExports() {
        var it = Item(name: "Open, Notes", group: doc.groups[0].id)
        it.triggers = [.hotkey(Combo(code: J, [.command, .option]))]
        it.actions = [ActionStep(.openURL("https://example.com", with: nil, background: false))]
        it.useCount = 40
        doc.items = [it]
        let rows = HotkeyTable.rows(doc)
        XCTAssertEqual(rows[0].kind, "Links")
        XCTAssertEqual(rows[0].whereText, "All apps")
        XCTAssertEqual(rows[0].state, "On")
        let csv = HotkeyTable.csv(rows)
        XCTAssertTrue(csv.hasPrefix("Name,Shortcut,Does"))
        XCTAssertTrue(csv.contains("\"Open, Notes\""), "commas are quoted")
        XCTAssertEqual(HotkeyTable.tsv(rows).split(separator: "\n")[1].split(separator: "\t", omittingEmptySubsequences: false).count, 9)
        let md = HotkeyTable.markdown(title: "Safari", [entry("A|B", Combo(code: C, [.command]))])
        XCTAssertTrue(md.contains("## Edit") && md.contains("A\\|B"))
        XCTAssertEqual(TimeSaved.label(it.useCount), "about 2 min")
        it.enabled = false
        XCTAssertEqual(HotkeyTable.kind(it), "Turned off")
    }

    func testQueryQualifiersAndFilters() {
        var safari = HotkeyCore.Group(name: "Browsing"); safari.scope = AppScope(.only, [AppRef(bundleID: "com.apple.Safari", name: "Safari")])
        doc.groups.append(safari)
        var a = Item(name: "Reader", group: safari.id); a.triggers = [.hotkey(Combo(code: 15, [.command, .shift]))]
        var b = Item(name: "Type sig", group: doc.groups[0].id); b.triggers = [.hotkey(Combo(code: 1, [.control]))]
        b.actions = [ActionStep(.typeText("Best"))]
        doc.items = [a, b]
        func q(_ s: String) -> [String] { doc.items.filter { ListQuery(s).matches($0, doc) { _ in "" } }.map(\.name) }
        XCTAssertEqual(q("app:safari"), ["Reader"])
        XCTAssertEqual(q("group:brows"), ["Reader"])
        XCTAssertEqual(q("kind:text"), ["Type sig"])
        XCTAssertEqual(q("name:type best"), ["Type sig"], "qualifiers and plain words together")
        XCTAssertEqual(q("key:⌃"), ["Type sig"])
        var f = ListFilters(); f.mods = [.command]
        XCTAssertEqual(doc.items.filter { f.matches($0, doc) }.map(\.name), ["Reader"])
        f = ListFilters(); f.apps = .globalOnly
        XCTAssertEqual(doc.items.filter { f.matches($0, doc) }.map(\.name), ["Type sig"])
        f.apps = .app("com.apple.Safari")
        XCTAssertEqual(doc.items.filter { f.matches($0, doc) }.map(\.name), ["Reader"])
    }

    func testPaletteOrder() {
        let g = doc.groups[0].id
        let items = ["10 Last", "2 Second", "-", "1 First"].map { Item(name: $0, group: g) }
        XCTAssertEqual(PaletteOrder.sorted(items).map(\.name), ["-", "1 First", "2 Second", "10 Last"])
        XCTAssertEqual(PaletteOrder.title("2 Second"), "Second")
        XCTAssertEqual(PaletteOrder.title("Plain"), "Plain")
        XCTAssertTrue(PaletteOrder.isDivider(items[2]))
    }

    func testOldFilesLoadWithM6Fields() throws {
        var d = Document.fresh()
        d.items = [Item(name: "Old", group: d.groups[0].id)]
        var json = try JSONSerialization.jsonObject(with: Store.encoder().encode(d)) as! [String: Any]
        json.removeValue(forKey: "shortcutLists"); json.removeValue(forKey: "savedSearches")
        var items = json["items"] as! [[String: Any]]
        var opts = items[0]["options"] as! [String: Any]
        for k in ["cheatLabel", "hideFromCheatSheet", "alias", "locked", "icon"] { opts.removeValue(forKey: k) }
        items[0]["options"] = opts
        json["items"] = items
        var groups = json["groups"] as! [[String: Any]]
        groups[0].removeValue(forKey: "palette")
        json["groups"] = groups
        var settings = json["settings"] as! [String: Any]
        for k in ["cheatSheet", "palettes", "presenter", "indexInSpotlight"] { settings.removeValue(forKey: k) }
        json["settings"] = settings
        let back = try Store.decode(JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(back.settings.cheatSheet, CheatSheetSettings())
        XCTAssertEqual(back.groups[0].palette, GroupPalette())
        XCTAssertFalse(back.items[0].options.hideFromCheatSheet)
        XCTAssertTrue(back.shortcutLists.isEmpty)
        XCTAssertTrue(back.savedSearches.isEmpty)
        XCTAssertTrue(back.settings.indexInSpotlight)
        XCTAssertFalse(back.items[0].options.locked)
    }
}
