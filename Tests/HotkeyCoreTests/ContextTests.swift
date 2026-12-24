import XCTest
@testable import HotkeyCore

/// A Mac state for tests: every value is set by hand.
final class FakeContext: ContextReader, WindowDisplayReader {
    var front: RunningApp? = RunningApp(bundleID: "com.apple.finder", name: "Finder", path: "/System/Library/CoreServices/Finder.app")
    var running: [RunningApp] = []
    var window: WindowInfo?
    var allWindows: [WindowInfo] = []
    var element: [ElementField: String] = [:]
    var deviceList: [DeviceInfo] = []
    var kbType = KeyboardType.ansi
    var input: [InputSourceField: String] = [.id: "com.apple.keylayout.US", .name: "U.S.", .language: "en"]
    var locks: Set<LockKey> = []
    var buttons: Set<Int> = []
    var pointerInfo = PointerInfo(display: "Built-in Retina Display")
    var displayNames = ["Built-in Retina Display"]
    var mac = "mac-1"
    var values: Set<SystemValue> = []
    var date = Date()
    var keyDevice: KeyboardInfo?
    var physical: [UInt16: UInt16] = [:]
    var slow = false

    func frontApp() -> RunningApp? { front }
    func runningApps() -> [RunningApp] { running + (front.map { [$0] } ?? []) }
    func frontWindow() -> WindowInfo? { if slow { Thread.sleep(forTimeInterval: 0.05) }; return window }
    func windows(of app: AppRef?) -> [WindowInfo] { allWindows.filter { w in app.map { a in w.app.map(a.matches) ?? false } ?? true } }
    func focusedElement() -> [ElementField: String] { element }
    func devices() -> [DeviceInfo] { deviceList }
    func keyboardType() -> KeyboardType { kbType }
    func inputSource() -> [InputSourceField: String] { input }
    func lockState(_ k: LockKey) -> Bool { locks.contains(k) }
    func mouseButtons() -> Set<Int> { buttons }
    func pointer() -> PointerInfo { pointerInfo }
    func displays() -> [String] { displayNames }
    func macID() -> String { mac }
    func systemValue(_ v: SystemValue) -> Bool { values.contains(v) }
    func now() -> Date { date }
    func device(forKey code: UInt16, at time: TimeInterval) -> KeyboardInfo? { keyDevice }
    func physicalCode(forKey code: UInt16, at time: TimeInterval) -> UInt16? { physical[code] }
    func display(of w: WindowInfo) -> String? { w.frame.minX > 2000 ? "LG UltraFine" : "Built-in Retina Display" }
}

/// M5: apps, conditions, precedence, per-app rules, pause while holding.
final class ContextTests: XCTestCase {
    var doc = Document.fresh()
    var engine = Engine()
    let fake = FakeContext()
    var t: TimeInterval = 100
    let J: UInt16 = 38, K: UInt16 = 40
    let textEdit = AppRef(bundleID: "com.apple.TextEdit", name: "TextEdit")
    let teRunning = RunningApp(bundleID: "com.apple.TextEdit", name: "TextEdit", path: "/System/Applications/TextEdit.app", pid: 42)

    override func setUp() { engine.context = fake }
    func reload() { var tm = Timing(); tm.tapMax = 0.3; tm.multiTapGap = 0.3; tm.longPress = 0.5; engine.load(doc, timing: tm) }
    @discardableResult func add(_ c: Combo, group: UUID? = nil, _ edit: (inout Item) -> Void = { _ in }) -> UUID {
        var it = Item(name: "X", group: group ?? doc.groups[0].id)
        it.triggers = [.hotkey(c)]
        edit(&it)
        doc.items.append(it)
        return it.id
    }
    func group(_ name: String, _ edit: (inout Group) -> Void) -> UUID {
        var g = Group(name: name); edit(&g); doc.groups.append(g); return g.id
    }
    @discardableResult func down(_ c: UInt16, _ m: Mods = []) -> Decision { t += 0.05; return engine.handle(KeyEvent(.down, .code(c), flags: m.cgFlags, time: t)) }
    @discardableResult func up(_ c: UInt16, _ m: Mods = []) -> Decision { t += 0.05; return engine.handle(KeyEvent(.up, .code(c), flags: m.cgFlags, time: t)) }
    func fired(_ d: Decision) -> [UUID] {
        d.commands.flatMap { c -> [UUID] in
            if case .fire(let f) = c { return [f.item] }
            if case .choose(let fs) = c { return fs.map(\.item) }
            return []
        }
    }
    func press(_ c: UInt16, _ m: Mods = []) -> [UUID] { let d = down(c, m); up(c, m); return fired(d) }
    func ev(_ c: ConditionItem) -> Bool { ConditionEvaluator(reader: fake, press: nil, timeoutMs: 500).check(c) }

    // MARK: Text tests and app matching

    func testTextTests() {
        XCTAssertTrue(TextMatch(.contains, "mail").check("Inbox – Mail"))
        XCTAssertTrue(TextMatch(.beginsWith, "inbox").check("Inbox – Mail"))
        XCTAssertTrue(TextMatch(.matches, "^In.*l$").check("Inbox – Mail"))
        XCTAssertTrue(TextMatch(.isLike, "*.swift").check("Engine.swift"))
        XCTAssertTrue(TextMatch(.isIn, "Safari, Chrome").check("chrome"))
        XCTAssertTrue(TextMatch(.isEmpty).check(nil))
        XCTAssertFalse(TextMatch(.matches, "(").isValid)
        XCTAssertFalse(TextMatch(.notContains, "mail").check("Mail"))
    }

    func testAppMatching() {
        var byName = AppRef(bundleID: "", name: "TextEdit"); byName.matchBy = .name
        XCTAssertTrue(byName.matches(teRunning))
        var parent = AppRef(bundleID: "com.google.Chrome", name: "Chrome"); parent.matchBy = .parent
        XCTAssertTrue(parent.matches(RunningApp(bundleID: "com.google.Chrome.helper", name: "Chrome Helper")))
        XCTAssertFalse(textEdit.matches(RunningApp(bundleID: "com.apple.TextEdit.helper")))
        var rx = AppRef(bundleID: "", name: "JetBrains"); rx.matchBy = .regex; rx.pattern = "^com\\.jetbrains\\."
        XCTAssertTrue(rx.matches(RunningApp(bundleID: "com.jetbrains.intellij", name: "IntelliJ IDEA")))
        let browsers = AppGroup(name: "Browsers", apps: [AppRef(bundleID: "com.apple.Safari", name: "Safari"), AppRef(bundleID: "org.mozilla.firefox", name: "Firefox")])
        var sc = AppScope(.only); sc.appGroups = [browsers.id]
        XCTAssertTrue(sc.resolved([browsers]).allows(RunningApp(bundleID: "org.mozilla.firefox")))
        XCTAssertFalse(sc.resolved([browsers]).allows(teRunning))
        XCTAssertTrue(sc.resolved([browsers]).apps.count == 2 && sc.resolved([browsers]).appGroups == nil)
    }

    // MARK: Scopes and precedence

    func testItemAndGroupScopes() {
        let only = add(Combo(code: J, [.control])) { $0.scope = AppScope(.only, [self.textEdit]) }
        let g = group("Not in TextEdit") { $0.scope = AppScope(.except, [self.textEdit]) }
        let notTE = add(Combo(code: K, [.control]), group: g)
        reload()
        XCTAssertEqual(press(J, [.leftControl]), [], "Finder in front: TextEdit-only hotkey passes (H-A1.45)")
        XCTAssertTrue(down(J, [.leftControl]).pass); up(J, [.leftControl])
        XCTAssertEqual(press(K, [.leftControl]), [notTE])
        fake.front = teRunning
        XCTAssertEqual(press(J, [.leftControl]), [only])
        XCTAssertEqual(press(K, [.leftControl]), [], "group's except list")
    }

    func testAppVersionBeatsGlobal() {
        let global = add(Combo(code: J, [.control]))
        let app = group("TextEdit") { $0.scope = AppScope(.only, [self.textEdit]) }
        let teItem = add(Combo(code: J, [.control]), group: app)
        reload()
        XCTAssertEqual(press(J, [.leftControl]), [global], "elsewhere the global version")
        fake.front = teRunning
        XCTAssertEqual(press(J, [.leftControl]), [teItem], "in TextEdit the app's version wins (H-A4.7)")
    }

    func testConflictPolicy() {
        let app = group("TextEdit") { $0.scope = AppScope(.only, [self.textEdit]) }
        let cg = group("Dark") { $0.condition = ConditionSet(.all, [.system(.darkMode, true)]) }
        let a = add(Combo(code: J, [.control]), group: app)
        let c = add(Combo(code: J, [.control]), group: cg)
        fake.front = teRunning
        fake.values = [.darkMode]
        reload()
        XCTAssertEqual(Set(press(J, [.leftControl])), [a, c], "menu: both offered (H-A4.35)")
        doc.settings.context.conflictPolicy = .appWins; reload()
        XCTAssertEqual(press(J, [.leftControl]), [a])
        doc.settings.context.conflictPolicy = .conditionWins; reload()
        XCTAssertEqual(press(J, [.leftControl]), [c])
        fake.values = []
        XCTAssertEqual(press(J, [.leftControl]), [a], "condition false: the group's hotkey is out")
    }

    // MARK: Conditions

    func testConditionKinds() {
        fake.window = WindowInfo(title: "Inbox – Mail", fullScreen: true, frame: CGRect(x: 2500, y: 0, width: 800, height: 600))
        fake.running = [RunningApp(bundleID: "com.spotify.client", name: "Spotify", pid: 7)]
        fake.element = [.role: "AXTextField", .identifier: "search"]
        fake.deviceList = [DeviceInfo(name: "Magic Keyboard", vendorID: 0x5AC, productID: 0x29C, kind: .keyboard)]
        fake.locks = [.capsLock]
        fake.buttons = [1]
        fake.pointerInfo = PointerInfo(overMenuBar: true, fx: 0.9, fy: 0.01, display: "Built-in Retina Display")
        fake.displayNames = ["Built-in Retina Display", "LG UltraFine"]
        fake.values = [.onBattery]
        XCTAssertTrue(ev(.frontWindow(.title(TextMatch(.contains, "inbox")))))
        XCTAssertTrue(ev(.frontWindow(.fullScreen(true))))
        XCTAssertFalse(ev(.frontWindow(.none)))
        XCTAssertTrue(ev(.running([AppRef(bundleID: "com.spotify.client", name: "Spotify")], .runningNotFront)))
        XCTAssertTrue(ev(.running([textEdit], .notRunning)))
        XCTAssertTrue(ev(.focusedElement(.role, TextMatch(.is, "AXTextField"))))
        XCTAssertTrue(ev(.deviceConnected(TextMatch(.contains, "magic"))))
        XCTAssertTrue(ev(.keyboardType(.ansi)))
        XCTAssertTrue(ev(.inputSource(.language, TextMatch(.is, "en"))))
        XCTAssertTrue(ev(.lockKey(.capsLock, true)))
        XCTAssertTrue(ev(.mouseButton(1)))
        XCTAssertTrue(ev(.pointer(.overMenuBar)) && !ev(.pointer(.overNeither)))
        XCTAssertTrue(ev(.pointer(.inArea(x0: 0.5, y0: 0, x1: 1, y1: 0.1))))
        XCTAssertTrue(ev(.display(.windowOn(TextMatch(.contains, "LG")))))
        XCTAssertTrue(ev(.display(.count(atLeast: 2))))
        XCTAssertTrue(ev(.system(.onBattery, true)) && ev(.system(.darkMode, false)))
        XCTAssertTrue(ev(.thisMac([MacRef(id: "mac-1", name: "Studio")])))
        let nested = ConditionSet(.any, [.lockKey(.numLock, true), .group(ConditionSet(.none, [.mouseButton(2)]))])
        XCTAssertTrue(ConditionEvaluator(reader: fake).check(nested), "nested any/none (H-A4.33)")
        XCTAssertFalse(ConditionEvaluator(reader: fake).check(ConditionSet(.notAll, [.lockKey(.capsLock, true)])))
        XCTAssertEqual(ConditionSet(.all, [.lockKey(.capsLock, true), .mouseButton(0)]).text(), "Caps Lock is on and mouse button 1 is down")
    }

    func testTimeWindow() {
        var tw = TimeWindow(); tw.days = [2, 3, 4, 5, 6]; tw.startMinute = 22 * 60; tw.endMinute = 2 * 60
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        func d(_ s: String) -> Date { let f = ISO8601DateFormatter(); return f.date(from: s)! }
        XCTAssertTrue(tw.contains(d("2026-12-21T23:00:00Z"), calendar: cal), "Monday 23:00")
        XCTAssertTrue(tw.contains(d("2026-12-22T01:00:00Z"), calendar: cal), "Tuesday 01:00 belongs to Monday night")
        XCTAssertFalse(tw.contains(d("2026-12-21T01:00:00Z"), calendar: cal), "Monday 01:00 belongs to Sunday night")
        XCTAssertFalse(tw.contains(d("2026-12-22T12:00:00Z"), calendar: cal))
    }

    func testItemConditionAndKeyPressConditions() {
        let it = add(Combo(code: J, [.control])) { $0.condition = ConditionSet(.all, [.keysHeld([.code(49)])]) }
        let after = add(Combo(code: K)) { $0.condition = ConditionSet(.all, [.recentKey(.code(J), withinMs: 200)]) }
        reload()
        XCTAssertEqual(press(J, [.leftControl]), [], "Space not held")
        down(49)
        XCTAssertEqual(press(J, [.leftControl]), [it], "Space held (H-A4.25)")
        up(49)
        t += 1
        XCTAssertEqual(press(K), [], "nothing just before")
        down(J); up(J)
        XCTAssertEqual(press(K), [after], "right after J")
    }

    func testKeyboardConditionAndOriginalKeys() {
        let pc = KeyboardInfo(name: "PC Keyboard", vendorID: 0x46D, productID: 0xC31C, builtIn: false)
        let builtIn = KeyboardInfo(name: "Apple Internal Keyboard", vendorID: 0x5AC, productID: 0x342, builtIn: true)
        let it = add(Combo(code: J, [.control])) { $0.condition = ConditionSet(.all, [.keyboard(.device(pc))]) }
        let f13: UInt16 = 105
        let orig = add(Combo(code: f13)) { $0.options.originalKeysOnly = true }
        reload()
        XCTAssertEqual(press(J, [.leftControl]), [it], "unknown device: the rule still applies")
        fake.keyDevice = builtIn
        XCTAssertEqual(press(J, [.leftControl]), [], "another keyboard (H-A1.19, H-A4.21)")
        fake.keyDevice = pc
        XCTAssertEqual(press(J, [.leftControl]), [it])
        XCTAssertEqual(press(f13), [orig])
        fake.physical[f13] = 57   // F13 came from Caps Lock through a simple remap
        XCTAssertEqual(press(f13), [], "a key made by a simple remap doesn't count (H-A4.38)")
    }

    func testConditionTimeout() {
        fake.slow = true
        doc.settings.context.conditionTimeoutMs = 10
        add(Combo(code: J, [.control])) { $0.condition = ConditionSet(.all, [.frontWindow(.none), .frontWindow(.exists)]) }
        reload()
        XCTAssertTrue(down(J, [.leftControl]).pass, "too slow: false, the key passes (H-A4.37)"); up(J, [.leftControl])
        XCTAssertGreaterThan(engine.takeConditionTimeouts(), 0)
    }

    // MARK: Per-app rules, pause, Macs, modes

    func testAppRules() {
        let global = add(Combo(code: J, [.control]))
        let app = group("TextEdit") { $0.scope = AppScope(.only, [self.textEdit]) }
        let teItem = add(Combo(code: K, [.control]), group: app)
        doc.remaps = [Remap.key(HIDKey(code: 0)!, HIDKey(code: 11)!)]   // advanced in TextEdit only below
        doc.remaps[0].apps = AppScope(.except, [AppRef(bundleID: "com.example.none", name: "None")])
        doc.settings.context.appRules = [AppRule(app: textEdit, globals: .appOnly)]
        fake.front = teRunning
        reload()
        XCTAssertEqual(press(J, [.leftControl]), [], "app only: global hotkeys off (H-A4.9)")
        XCTAssertEqual(press(K, [.leftControl]), [teItem], "the app's own still work")
        doc.settings.context.appRules = [AppRule(app: textEdit, globals: .allOff)]
        reload()
        XCTAssertTrue(engine.frontIgnored)
        XCTAssertTrue(down(K, [.leftControl]).pass, "off: everything goes to the app"); XCTAssertTrue(up(K, [.leftControl]).pass)
        fake.front = nil
        XCTAssertEqual(press(J, [.leftControl]), [global])
    }

    func testPauseWhileHolding() {
        let it = add(Combo(code: J, [.control]))
        doc.settings.context.pauseWhileHolding = Mods.bits(.control, .either)
        reload()
        XCTAssertTrue(down(J, [.leftControl]).pass, "exactly ⌃ held: paused (H-A4.27)")
        XCTAssertTrue(up(J, [.leftControl]).pass)
        doc.settings.context.pauseWhileHolding = [.fn]
        reload()
        XCTAssertEqual(press(J, [.leftControl]), [it])
    }

    func testGroupOnThisMacOnly() {
        let g = group("Studio only") { $0.macs.mode = .only; $0.macs.macs = [MacRef(id: "mac-2", name: "Studio")] }
        let it = add(Combo(code: J, [.control]), group: g)
        reload()
        XCTAssertEqual(press(J, [.leftControl]), [], "another Mac (H-A4.32)")
        fake.mac = "mac-2"; reload()
        XCTAssertEqual(press(J, [.leftControl]), [it])
    }

    func testModeConditionAndModeRank() {
        let m = group("Vim") { $0.mode.activation = .switched }
        let gid = group("Needs Vim") { $0.condition = ConditionSet(.all, [.mode(m, true)]) }
        let viaCond = add(Combo(code: J, [.control]), group: gid)
        let inMode = add(Combo(code: K, [.control]), group: m)
        let global = add(Combo(code: K, [.control]))
        reload()
        XCTAssertEqual(press(J, [.leftControl]), [])
        XCTAssertEqual(press(K, [.leftControl]), [global])
        _ = engine.setMode(m, .on, time: t)
        XCTAssertEqual(press(J, [.leftControl]), [viaCond], "a group that depends on a mode (H-A4.39)")
        XCTAssertEqual(press(K, [.leftControl]), [inMode], "the mode's version beats the global one")
    }

    func testConflictsFollowContext() {
        let global = add(Combo(code: J, [.control]))
        let app = group("TextEdit") { $0.scope = AppScope(.only, [self.textEdit]) }
        let te = add(Combo(code: J, [.control]), group: app)
        let dup = add(Combo(code: J, [.control]))
        let dark = add(Combo(code: J, [.control])) { $0.condition = ConditionSet(.all, [.system(.darkMode, true)]) }
        let t = Trigger.hotkey(Combo(code: J, [.control]))
        let clash = Set(Conflicts.own(t, in: doc, excluding: global).map(\.id))
        XCTAssertTrue(clash.contains(dup), "two all-apps versions clash")
        XCTAssertFalse(clash.contains(te), "the app's own version doesn't (H-A4.7)")
        XCTAssertFalse(clash.contains(dark), "nor one with its own conditions (H-A4.36)")
        _ = te
    }

    func testOldFilesLoadWithNewFields() throws {
        var d = Document.fresh()
        var it = Item(name: "Old", group: d.groups[0].id); it.triggers = [.hotkey(Combo(code: J, [.command]))]
        d.items = [it]
        var json = try JSONSerialization.jsonObject(with: Store.encoder().encode(d)) as! [String: Any]
        json.removeValue(forKey: "appGroups")
        var items = json["items"] as! [[String: Any]]
        items[0].removeValue(forKey: "scope")
        json["items"] = items
        var groups = json["groups"] as! [[String: Any]]
        groups[0].removeValue(forKey: "macs"); groups[0].removeValue(forKey: "scope")
        json["groups"] = groups
        var settings = json["settings"] as! [String: Any]
        settings.removeValue(forKey: "context")
        json["settings"] = settings
        let data = try JSONSerialization.data(withJSONObject: json)
        let back = try Store.decode(data)
        XCTAssertEqual(back.items[0].scope, AppScope())
        XCTAssertEqual(back.settings.context, ContextSettings())
    }
}
