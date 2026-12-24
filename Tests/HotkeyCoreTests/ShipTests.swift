import XCTest
@testable import HotkeyCore

final class ShipTests: XCTestCase {
    func temp() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("hk-ship-\(UUID())")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: d) }
        return d
    }

    func testVersions() {
        XCTAssertLessThan(AppVersion("0.1.0")!, AppVersion("0.1.1")!)
        XCTAssertLessThan(AppVersion("0.9")!, AppVersion("v0.10.0")!)
        XCTAssertLessThan(AppVersion("1.0.0-beta.2")!, AppVersion("1.0.0")!)
        XCTAssertLessThan(AppVersion("1.0.0-beta.2")!, AppVersion("1.0.0-beta.10")!)
        XCTAssertEqual(AppVersion("1.0")!, AppVersion("1.0.0")!)
        XCTAssertNil(AppVersion("abc"))
        XCTAssertEqual(AppVersion("v2.1-rc1")!.description, "2.1-rc1")
    }

    func testUpdateFeeds() {
        let gh = """
        [{"tag_name":"v0.3.0-beta.1","html_url":"https://x/3b","body":"beta","prerelease":true,"draft":false},
         {"tag_name":"v0.2.0","html_url":"https://x/2","body":"Two","prerelease":false,"draft":false},
         {"tag_name":"v0.4.0","html_url":"https://x/4","body":"","draft":true}]
        """
        let r = UpdateCheck.parse(Data(gh.utf8))
        XCTAssertEqual(r.map(\.version), ["0.3.0-beta.1", "0.2.0"])
        XCTAssertEqual(UpdateCheck.newest(r, current: "0.1.0", beta: false, skipped: "")?.version, "0.2.0")
        XCTAssertEqual(UpdateCheck.newest(r, current: "0.1.0", beta: true, skipped: "")?.version, "0.3.0-beta.1")
        XCTAssertNil(UpdateCheck.newest(r, current: "0.1.0", beta: false, skipped: "0.2.0"))
        XCTAssertNil(UpdateCheck.newest(r, current: "0.2.0", beta: false, skipped: ""))
        let feed = UpdateCheck.parse(Data(#"{"version":"1.0","url":"https://y","notes":"n"}"#.utf8))
        XCTAssertEqual(feed, [AppRelease(version: "1.0", page: "https://y", notes: "n", beta: false)])
        XCTAssertTrue(UpdateCheck.parse(Data("nonsense".utf8)).isEmpty)

        var s = ShipSettings()
        let now = Date()
        XCTAssertFalse(UpdateCheck.due(s, now: now), "off by default")
        s.autoUpdateCheck = true
        XCTAssertTrue(UpdateCheck.due(s, now: now))
        s.state.lastUpdateCheck = now.addingTimeInterval(-86_400)
        XCTAssertFalse(UpdateCheck.due(s, now: now), "weekly")
        s.updateInterval = .daily
        XCTAssertTrue(UpdateCheck.due(s, now: now))

        XCTAssertFalse(ReleaseNotes.shouldShow(lastVersion: "", current: "0.1.0"), "first launch")
        XCTAssertTrue(ReleaseNotes.shouldShow(lastVersion: "0.0.9", current: "0.1.0"))
        XCTAssertFalse(ReleaseNotes.shouldShow(lastVersion: "0.1.0", current: "0.1.0"))
        XCTAssertEqual(ReleaseNotes.since("0.0.9", current: "0.1.0").map(\.version), ["0.1.0"])
    }

    func testUsageStats() {
        var d = Document.fresh()
        var a = Item(name: "Sig", group: d.groups[0].id)
        a.triggers = [Trigger(.abbreviation(Abbreviation(";sig")))]
        a.actions = [ActionStep(.typeText(String(repeating: "x", count: 54)))]
        a.useCount = 10
        var b = Item(name: "Open", group: d.groups[0].id)
        b.actions = [ActionStep(.openURL("https://x", with: nil, background: false))]
        b.useCount = 3
        var c = Item(name: "Never", group: d.groups[0].id)
        c.options.secondsSaved = 30
        d.items = [a, b, c]
        XCTAssertEqual(UsageStats.perRun(a), 10)       // (54 − 4) / 5
        XCTAssertEqual(UsageStats.perRun(b), 2)
        XCTAssertEqual(UsageStats.perRun(c), 30)
        XCTAssertEqual(UsageStats.rows(d).map(\.name), ["Sig", "Open"])
        XCTAssertEqual(UsageStats.totalSeconds(d), 106)
        XCTAssertEqual(UsageStats.duration(106), "1 min")
        XCTAssertEqual(UsageStats.duration(7_500), "2 h 5 min")
        XCTAssertEqual(UsageStats.duration(12), "12 s")
    }

    func testSettingsDiffAndReset() {
        var s = Settings()
        XCTAssertTrue(SettingsDiff.changes(s).isEmpty)
        s.hudSeconds = 3
        s.longPressMs = 800
        s.snippets.enabled.toggle()
        s.hotkeysEnabled = false
        s.ship.state.lastVersion = "0.1.0"
        let ch = SettingsDiff.changes(s)
        XCTAssertEqual(Set(ch.map(\.path)), ["hudSeconds", "longPressMs", "snippets.enabled"], "on/off and remembered state are left out")
        XCTAssertEqual(ch.first { $0.path == "longPressMs" }?.tab, .timing)
        XCTAssertEqual(ch.first { $0.path == "longPressMs" }?.now, "800")
        XCTAssertEqual(ch.first { $0.path == "hudSeconds" }?.label, "Hud seconds")
        let r = SettingsDiff.reset(.timing, in: s)
        XCTAssertEqual(r.longPressMs, 500)
        XCTAssertEqual(r.hudSeconds, 3, "other tabs untouched")
        XCTAssertEqual(r.ship.state.lastVersion, "0.1.0")
        var t = s; t.ship.betaUpdates = true
        XCTAssertFalse(SettingsDiff.reset(.app, in: t).ship.betaUpdates)
        XCTAssertEqual(SettingsDiff.reset(.app, in: t).ship.state.lastVersion, "0.1.0", "the app's memory survives a reset")
        // Every top-level setting belongs to a tab (or is deliberately left out).
        let top = Set(SettingsDiff.object(Settings())!.keys)
        let owned = Set(SettingsTab.allCases.flatMap(\.keys))
        XCTAssertEqual(top.subtracting(owned), ["hotkeysEnabled", "launchAtLogin"])
    }

    func testSettingsSearch() {
        XCTAssertEqual(SettingsIndex.search("dark").first?.tab, .general)
        XCTAssertTrue(SettingsIndex.search("icloud").contains { $0.tab == .app })
        XCTAssertTrue(SettingsIndex.search("caps lock").contains { $0.tab == .hyper })
        XCTAssertTrue(SettingsIndex.search("").isEmpty)
        XCTAssertTrue(SettingsIndex.search("zzzz").isEmpty)
    }

    func ok(_ a: [String], cwd: String = "/tmp") -> CLIRequest {
        guard case .success(let r) = CLIRequest.parse(a, cwd: cwd) else { XCTFail("didn't parse \(a)"); return CLIRequest(.help) }
        return r
    }

    func testCommandLine() {
        XCTAssertEqual(ok([]).command, .help)
        XCTAssertEqual(ok(["run", "Open", "Mail"]).command, .run("Open Mail", value: nil))
        XCTAssertEqual(ok(["run", "X", "--value", "42"]).command, .run("X", value: "42"))
        XCTAssertEqual(ok(["off"]).command, .hotkeys(.pause))
        XCTAssertEqual(ok(["hotkeys", "toggle"]).command, .hotkeys(.toggle))
        XCTAssertEqual(ok(["set", "who", "big", "Mac"]).command, .set("who", "big Mac"))
        XCTAssertEqual(ok(["list", "--detailed", "--json"]), { var r = CLIRequest(.list(detailed: true)); r.json = true; return r }())
        XCTAssertEqual(ok(["merge", "a.json"], cwd: "/Users/x").command, .merge("/Users/x/a.json"))
        XCTAssertEqual(ok(["load", "/abs/b.json"]).command, .load("/abs/b.json"))
        XCTAssertEqual(ok(["vkey", "tap", "Nav"]).command, .virtualKey("Nav", .tap))
        XCTAssertEqual(ok(["--list"]).command, .windows(detailed: false))
        XCTAssertEqual(ok(["--detailed-list"]).command, .windows(detailed: true))
        XCTAssertEqual(ok(["--focus", "3"]).command, .focus("3"))
        XCTAssertEqual(ok(["--focusUsingLastFocusOrder"]).command, .focusLast)
        XCTAssertEqual(ok(["--show"]).command, .showSwitcher)
        XCTAssertEqual(ok(["run", "X", "--key", "s3"]).secret, "s3")
        XCTAssertTrue(ok(["list"]).readOnly)
        XCTAssertFalse(ok(["run", "X"]).readOnly)
        if case .failure(let e) = CLIRequest.parse(["run"]) { XCTAssertTrue(e.message.contains("needs")) } else { XCTFail() }
        if case .failure(let e) = CLIRequest.parse(["frobnicate"]) { XCTAssertTrue(e.message.contains("Unknown")) } else { XCTFail() }
        XCTAssertTrue(CLIRequest.usage.contains("focus-last"))
    }

    func testComboText() {
        XCTAssertEqual(ComboText.parse("cmd+shift+4"), [Combo(code: KeyCodes.code(named: "4")!, [.command, .shift])])
        XCTAssertEqual(ComboText.parse("⌘⇧K")?.first?.mods, Combo(code: 0, [.command, .shift]).mods)
        XCTAssertEqual(ComboText.parse("cmd+c cmd+v")?.count, 2)
        XCTAssertEqual(ComboText.parse("ctrl-opt-space")?.first?.key, .code(KeyCodes.space))
        XCTAssertNil(ComboText.parse("hyper+q"))
        XCTAssertNil(ComboText.parse("cmd+nokey"))
    }

    func testRunSnippets() {
        let s = RunSnippets.make("Say \"hi\"", appName: "Grabwell Hotkeys", secret: "")
        XCTAssertEqual(s[0].text, #"tell application "Grabwell Hotkeys" to run hotkey "Say \"hi\"""#)
        XCTAssertEqual(s[1].text, "grabwell-hotkeys run 'Say \"hi\"'")
        XCTAssertEqual(RunSnippets.url("A B", secret: "k"), "grabwell-hotkeys://run?name=A%20B&key=k")
        XCTAssertTrue(RunSnippets.make("X", appName: "A", secret: "it's").contains { $0.text.contains("--key 'it'\\''s'") })
        let plist = try? PropertyListSerialization.propertyList(from: RunSnippets.webloc("grabwell-hotkeys://run?name=X"), format: nil) as? [String: String]
        XCTAssertEqual(plist?["URL"], "grabwell-hotkeys://run?name=X")
    }

    func testImportPreviewAndSafeMerge() {
        var d = Document.fresh()
        var mine = Item(name: "Mine", group: d.groups[0].id)
        mine.triggers = [.hotkey(Combo(code: 40, [.command, .shift]))]
        d.items = [mine]
        var a = Item(name: "Clash", group: UUID())
        a.triggers = [.hotkey(Combo(code: 40, [.command, .shift]))]
        var b = Item(name: "Script", group: UUID())
        b.actions = [ActionStep(.runShell(ScriptRun("echo hi")))]
        let bundle = Store.Bundle(groups: [], items: [a, b], info: BundleInfo(name: "Pack", author: "Me", description: "Two"))
        let p = ImportPreview.make(bundle, bytes: 1234, fileName: "pack.json", into: d)
        XCTAssertEqual(p.title, "Pack")
        XCTAssertEqual(p.items, ["Clash", "Script"])
        XCTAssertEqual(p.warnings.count, 2)
        XCTAssertTrue(p.warnings[0].contains("“Script”"))
        XCTAssertTrue(p.warnings[1].contains("“Mine”"))
        // Round trip with the description, and safe merge.
        let data = try! Store.encoder().encode(bundle)
        let back = Store.decodeBundle(data)!
        XCTAssertEqual(back.info?.author, "Me")
        XCTAssertNil(Store.decodeBundle(try! Store.encoder().encode(Store.Bundle(groups: [], items: [a])))?.info)
        var d2 = d
        XCTAssertEqual(Store.merge(back, into: &d2, keepTriggers: true, enable: false), 2)
        XCTAssertEqual(d2.items.suffix(2).map(\.enabled), [false, false])
        XCTAssertFalse(d2.items.last!.triggers.isEmpty == false && d2.items.last!.name != "Script")
    }

    func testSyncPayload() {
        var d = Document.fresh()
        var it = Item(name: "A", group: d.groups[0].id)
        it.useCount = 5
        d.items = [it]
        let p = SyncPayload(d, writer: "Mac 1")
        XCTAssertEqual(p.items[0].useCount, 0, "use counts are per Mac")
        var p2 = SyncPayload(d, writer: "Mac 2"); p2.written = Date().addingTimeInterval(100)
        XCTAssertEqual(p.hash, p2.hash, "when and where it was written don't count")
        var changed = d; changed.items[0].name = "B"
        XCTAssertNotEqual(SyncPayload(changed, writer: "").hash, p.hash)
        var other = Document.fresh()
        other.items = [it]; other.items[0].useCount = 9
        SyncPayload(changed, writer: "").apply(to: &other)
        XCTAssertEqual(other.items[0].name, "B")
        XCTAssertEqual(other.items[0].useCount, 9, "this Mac's counts are kept")
        let data = try! Store.encoder().encode(p)
        XCTAssertEqual(SyncPayload.decode(data)?.items.count, 1)
    }

    func testManagedPolicy() {
        var s = Settings()
        s.ship.autoUpdateCheck = true
        s.macros.server.enabled = true
        let p = ManagedPolicy(["DisableUpdateChecks": true, "DisableLocalServer": true, "Unknown": true])
        XCTAssertEqual(p.forced.count, 2)
        XCTAssertTrue(p.apply(to: &s))
        XCTAssertFalse(s.ship.autoUpdateCheck)
        XCTAssertFalse(s.macros.server.enabled)
        XCTAssertFalse(p.apply(to: &s), "nothing more to change")
        XCTAssertEqual(p.lines.count, 2)
        XCTAssertTrue(ManagedPolicy().isEmpty)
    }

    func testTroubleshooter() {
        let good = Troubleshooter.Facts(accessibility: true, tapNeeded: true, tapRunning: true, hotkeysOn: true, launchAtLogin: true, secureInputApp: nil,
                                        appPath: "/Applications/Grabwell Hotkeys.app", lastKeyAge: 3, otherTools: [], loadProblem: nil)
        XCTAssertTrue(Troubleshooter.checks(good).allSatisfy(\.ok))
        var f = good
        f.lastKeyAge = nil
        let silent = Troubleshooter.checks(f).first { $0.title == "Keyboard listener" }!
        f.runningFor = 10
        XCTAssertTrue(Troubleshooter.checks(f).allSatisfy(\.ok), "no keys yet right after launch is normal")
        f.runningFor = 3600
        XCTAssertFalse(silent.ok)
        XCTAssertEqual(silent.fix, .resetPermissions)
        f = good; f.appPath = "/private/var/folders/x/AppTranslocation/y/Grabwell Hotkeys.app"
        XCTAssertEqual(Troubleshooter.checks(f).first { !$0.ok }?.fix, .moveToApplications)
        f = good; f.secureInputApp = "Terminal"
        XCTAssertTrue(Troubleshooter.checks(f).first { !$0.ok }!.detail.contains("Terminal"))
        XCTAssertFalse(Troubleshooter.problems.isEmpty)
        XCTAssertTrue(HelpGuide.search("secure input").contains { $0.id == "secure" })
        XCTAssertEqual(HelpGuide.search("").count, HelpGuide.pages.count)
        XCTAssertNotNil(CrashCheck.issueURL(base: "https://github.com/o/r/issues/new", version: "0.1.0", os: "15.0"))
        XCTAssertNil(CrashCheck.issueURL(base: "", version: "0.1.0", os: "15.0"))
        XCTAssertTrue(CrashCheck.shouldAsk(flagFound: true, pref: .ask))
        XCTAssertFalse(CrashCheck.shouldAsk(flagFound: true, pref: .never))
    }

    func testBackupsAndRestore() throws {
        let store = Store(folder: temp())
        var d = Document.fresh()
        d.items = [Item(name: "One", group: d.groups[0].id)]
        try store.save(d)
        store.revertPoint("at launch")
        d.items.append(Item(name: "Two", group: d.groups[0].id))
        try store.save(d)
        store.revertPoint("at launch")
        let list = store.listBackups()
        XCTAssertEqual(list.filter { $0.reason == "at launch" }.count, 1, "one revert point of each kind")
        XCTAssertTrue(list.first { $0.reason == "at launch" }!.isRevertPoint)
        XCTAssertEqual(Store.reason("settings 2026-12-24.json"), "daily")
        XCTAssertEqual(Store.reason("settings 2026-12-24 10.00.00 before update.json"), "before update")
        XCTAssertEqual(Store.reason("settings 2026-12-24 10.00.00.json"), "manual")
        // Restore an older backup: the current file becomes "before revert".
        let older = list.first { $0.reason == "at launch" }!.url
        let restored = try store.restore(older)
        XCTAssertEqual(restored.items.count, 2)
        XCTAssertTrue(store.listBackups().contains { $0.reason == "before revert" })
        // Custom folder.
        let other = temp()
        store.backupFolder = other
        store.revertPoint("before sync")
        XCTAssertEqual(store.listBackups().map(\.reason), ["before sync"])
    }

    func testProfilesAndFullBackup() throws {
        let store = Store(folder: temp())
        var d = Document.fresh()
        d.items = [Item(name: "Work hotkey", group: d.groups[0].id)]
        d.settings.ship.betaUpdates = true
        try store.save(d)
        try store.addProfile("Gaming", from: nil, active: "Default")
        XCTAssertThrowsError(try store.addProfile("gaming", from: nil, active: "Default"))
        XCTAssertThrowsError(try store.addProfile("a/b", from: nil, active: "Default"))
        XCTAssertEqual(store.otherProfiles(), ["Gaming"])
        let g = try store.switchProfile(to: "Gaming", current: d)
        XCTAssertEqual(g.settings.ship.state.profile, "Gaming")
        XCTAssertTrue(g.items.isEmpty)
        XCTAssertTrue(g.settings.ship.betaUpdates, "app-wide settings come along")
        XCTAssertEqual(store.otherProfiles(), ["Default"])
        XCTAssertEqual(try store.load().settings.ship.state.profile, "Gaming")
        let back = try store.switchProfile(to: "Default", current: g)
        XCTAssertEqual(back.items.map(\.name), ["Work hotkey"])
        try store.renameProfile("Gaming", to: "gaming", active: "Default")
        XCTAssertEqual(store.otherProfiles(), ["gaming"])
        let full = store.fullBackup(back, appVersion: "0.1.0")!
        let url = store.folder.appendingPathComponent("full.json")
        try full.write(to: url)
        XCTAssertEqual(try store.readBackup(url).items.map(\.name), ["Work hotkey"])
        XCTAssertTrue(String(decoding: full, as: UTF8.self).contains("\"gaming\""))
        store.deleteProfile("gaming")
        XCTAssertTrue(store.otherProfiles().isEmpty)
        XCTAssertTrue(store.listBackups().contains { $0.reason == "profile gaming" })
    }
}
