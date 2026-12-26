import AppKit
import SwiftUI
import HotkeyCore

/// M15: the shell. Launch and crash checks, update checks with a fake feed, the command-line service, profiles, app
/// commands, URL secret, safe import, backups and restore, sync and the drop-in folder (files only in the scratch
/// folder), settings search and reset, troubleshooting, stuck keys, the AppleScript bridge and the views. Nothing goes
/// online, nothing opens: the gateway records it.
extension SelfTest {
    static func runM15(_ c: AppController) {
        let model = c.model, host = c.host
        let ship = c.ship!, cli = c.cli!
        let folder = model.store.folder
        let fm = FileManager.default
        let itemsBefore = Set(model.doc.items.map(\.id))
        let savedSettings = model.doc.settings
        let globalID = model.doc.groups.first { $0.isGlobal }!.id
        func setS(_ body: (inout ShipSettings) -> Void) { model.change { body(&$0.settings.ship) } }
        func run(_ args: [String]) -> (Int32, String) { cli.respond(args, cwd: folder.path) }
        func logged(_ s: String) -> Bool { model.log.contains { $0.text.contains(s) } }

        begin("launch: version, running flag, revert point")
        // (The M1 tests write a fresh file into this folder, so the version remembered at launch is checked again below.)
        check(fm.fileExists(atPath: ship.flagFile.path), "a running flag is written at launch")
        ship.checkCrash()
        expect("crashed last time", "a flag left behind means the last run didn't quit")
        expect("window crash", "the crash window is offered (Ask)")
        check(ship.crashedLastTime, "crash remembered for the menu")
        setS { $0.crashReports = .never }
        System.resetRecorded()
        ship.checkCrash()
        check(!System.recorded.contains("window crash"), "Never: no crash window")
        setS { $0.crashReports = .ask }
        ship.willTerminate()
        check(!fm.fileExists(atPath: ship.flagFile.path), "a clean quit removes the flag")
        ship.crashedLastTime = false
        ship.remember { $0.lastVersion = "0.1.0" }
        model.saveNow()
        System.resetRecorded()
        ship.start()
        expect("window whatsnew", "What's New after an update")
        check(model.store.listBackups().contains { $0.reason == "before update" }, "a backup before the update")
        check(model.store.listBackups().contains { $0.reason == "at launch" }, "a revert point at launch")
        check(model.doc.settings.ship.state.lastVersion == ShipController.testVersion, "the new version is remembered")
        System.resetRecorded()
        ship.remember { $0.lastVersion = "" }
        ship.start()
        check(!System.recorded.contains("window whatsnew"), "no What's New on a first launch")

        begin("update checks (fake feed)")
        guard let fake = ship.fetcher as? FakeFetcher else { return check(false, "fake fetcher in use") }
        fake.data = Data("""
        [{"tag_name":"v0.4.0-beta.1","html_url":"https://x/4b","body":"beta","prerelease":true},
         {"tag_name":"v0.3.0","html_url":"https://x/3","body":"Faster.","prerelease":false},
         {"tag_name":"v0.1.0","html_url":"https://x/1","body":"","prerelease":false}]
        """.utf8)
        check(model.doc.settings.ship.autoUpdateCheck == false, "automatic checks are off by default")
        ship.autoCheck()
        check(!System.recorded.contains { $0.hasPrefix("update check") }, "off means no check")
        ship.checkNow(manual: false)
        expect("update check https://example.invalid/releases", "the feed is asked")
        check(ship.available?.version == "0.3.0", "newest non-beta offered")
        expect("update offered 0.3.0", "the update window opens")
        check(model.doc.settings.ship.state.lastUpdateCheck != nil, "time of the check kept")
        ship.skip(ship.available!)
        check(ship.available == nil && model.doc.settings.ship.state.skippedVersion == "0.3.0", "Skip This Version")
        System.resetRecorded()
        ship.checkNow(manual: false)
        check(ship.available == nil && ship.lastResult?.contains("newest") == true, "a skipped version isn't offered again automatically")
        ship.checkNow(manual: true)
        expect("update offered 0.3.0", "Check Now offers it anyway")
        setS { $0.betaUpdates = true }
        ship.checkNow(manual: true)
        check(ship.available?.version == "0.4.0-beta.1", "betas when asked")
        ship.remindLater()
        System.resetRecorded()
        ship.checkNow(manual: false)
        check(ship.available != nil && !System.recorded.contains { $0.hasPrefix("update offered") }, "Remind Me Later holds the alert")
        System.resetRecorded()
        ship.download(AppRelease(version: "0.3.0", page: "https://x/3", notes: "", beta: false))
        expect("open https://x/3", "Download opens the release page")
        fake.error = "offline"
        ship.checkNow(manual: true)
        check(ship.lastResult?.contains("offline") == true, "a failed check says why")
        fake.error = nil
        setS { $0.autoUpdateCheck = true }
        ShipController.testPolicy = ["DisableUpdateChecks": true, "DisableLocalServer": true]
        ship.readPolicy()
        check(!model.doc.settings.ship.autoUpdateCheck, "administrator: update checks off")
        ship.checkNow(manual: true)
        check(ship.lastResult?.contains("administrator") == true, "administrator: Check Now refused")
        check(!ship.policy.isEmpty && ship.policy.lines.count == 2, "administrator lines shown")
        ShipController.testPolicy = [:]
        ship.readPolicy()
        check(ship.policy.isEmpty, "no administrator settings")
        setS { $0.betaUpdates = false; $0.state.skippedVersion = ""; $0.state.remindAfter = nil }

        begin("command line")
        let tid = model.newItem()
        model.updateItem(tid) { it in
            it.name = "CLI Test"
            it.triggers = [.hotkey(Combo(code: 38, [.control, .option, .command]))]
            it.actions = [ActionStep(.showHUD(text: "cli ran", style: .normal))]
        }
        var (code, out) = run(["run", "CLI Test"])
        check(code == 0 && out.contains("Ran"), "run answers")
        expect("hud cli ran", "run ran the hotkey")
        check(run(["run", "No Such"]).0 == 1, "unknown hotkey: exit 1")
        _ = run(["disable", "CLI Test"])
        check(model.item(tid)?.enabled == false, "disable")
        _ = run(["toggle", "CLI Test"])
        check(model.item(tid)?.enabled == true, "toggle")
        (code, out) = run(["list", "--json"])
        let listed = (try? JSONSerialization.jsonObject(with: Data(out.utf8))) as? [[String: Any]]
        check(code == 0 && listed?.contains { $0["name"] as? String == "CLI Test" } == true, "list --json")
        check(run(["list", "--detailed"]).1.contains("Show"), "list --detailed shows actions")
        check(run(["groups"]).1.contains("Global"), "groups")
        _ = run(["set", "cliVar", "42"])
        check(run(["get", "cliVar"]).1 == "42", "set and get a variable")
        check(run(["get", "nothingHere"]).0 == 1, "unknown variable")
        System.resetRecorded()
        _ = run(["type", "hi there"])
        expect("type hi there", "type text")
        _ = run(["key", "cmd+shift+4"])
        check(System.recorded.contains { $0.hasPrefix("post ↓") && $0.contains("4") }, "press keys")
        check(run(["key", "cmd+nokey"]).0 == 1, "a key that doesn't exist")
        check(run(["vkey", "tap", "NoSuch"]).0 == 1, "unknown virtual key")
        _ = run(["off"])
        check(!model.doc.settings.hotkeysEnabled, "off")
        _ = run(["on"])
        check(model.doc.settings.hotkeysEnabled, "on")
        System.resetRecorded()
        _ = run(["settings", "app"])
        expect("settings tab app", "settings opens a tab")
        expect("window settings", "settings window")
        _ = run(["edit", "CLI Test"])
        check(model.selectedItem == tid, "edit selects the hotkey")
        check(run(["status"]).1.contains("Hotkeys on"), "status")
        check(run(["status", "--json"]).1.contains("\"profile\""), "status --json")
        check(run(["windows"]).0 == 0, "windows")
        check(run(["focus", "zzzz-nothing"]).0 == 1, "focus: no match")
        check(run(["devices"]).0 == 0, "devices")
        check(run(["stats"]).1.contains("Time saved"), "stats")
        check(run(["version"]).1 == ShipController.testVersion, "version")
        check(run(["frobnicate"]).0 == 2, "a typo: exit 2")
        _ = run(["backup"])
        check(model.store.listBackups().contains { $0.reason == "full backup" }, "backup into Backups")
        let fullFile = folder.appendingPathComponent("full.json")
        _ = run(["backup", "full.json"])
        check(fm.fileExists(atPath: fullFile.path), "backup to a file, relative to the current folder")
        setS { $0.secret = "s3" }
        check(run(["status"]).0 == 4, "secret: refused without --key")
        check(run(["status", "--key", "s3"]).0 == 0, "secret: accepted with --key")
        check(run(["help"]).0 == 0, "help needs no secret")
        check(cli.respond(["list"], cwd: "/", viaScript: true).0 == 0, "AppleScript needs no secret (macOS asks)")
        setS { $0.secret = ""; $0.allowScripting = false }
        check(run(["status"]).0 == 5, "scripting off refuses")
        setS { $0.allowScripting = true }
        // Merge and load from files.
        var shared = Item(name: "Shared one", group: UUID())
        shared.actions = [ActionStep(.showHUD(text: "x", style: .normal))]
        let bundleFile = folder.appendingPathComponent("shared.json")
        try? Store.encoder().encode(Store.Bundle(groups: [], items: [shared])).write(to: bundleFile)
        let n0 = model.doc.items.count
        _ = run(["merge", "shared.json"])
        check(model.doc.items.count == n0 + 1 && model.doc.items.last?.enabled == false, "merge adds hotkeys switched off")
        var other = Document.fresh()
        other.items = [Item(name: "Loaded", group: other.groups[0].id)]
        let docFile = folder.appendingPathComponent("other.json")
        try? Store.encoder().encode(other).write(to: docFile)
        let keepCount = model.doc.items.count
        (code, out) = run(["load", "other.json"])
        check(code == 0 && model.doc.items.map(\.name) == ["Loaded"], "load replaces the settings")
        let point = model.store.listBackups().first { $0.reason == "before load" }
        check(point != nil, "load keeps a revert point")
        if let p = point { check(ship.restore(p.url) == nil && model.doc.items.count == keepCount, "restoring the revert point brings everything back") }
        check(model.store.listBackups().contains { $0.reason == "before revert" }, "restore keeps a “before revert” point")

        begin("profiles")
        check(ship.addProfile("Gaming", copy: false) == nil, "add an empty profile")
        check(ship.addProfile("gaming", copy: false) != nil, "names are unique")
        check(ship.profiles == ["Default", "Gaming"], "profiles listed")
        check(run(["profiles"]).1.contains("* Default"), "profiles from the command line")
        let count = model.doc.items.count
        System.resetRecorded()
        _ = run(["profile", "gaming"])
        check(ship.activeProfile == "Gaming" && model.doc.items.isEmpty, "switch to the empty profile")
        expect("hud Profile: Gaming", "switching shows a notice")
        check(model.doc.settings.ship.allowScripting, "app-wide settings stay")
        check(c.runApp(.nextProfile) == nil && ship.activeProfile == "Default" && model.doc.items.count == count, "next profile goes back")
        check(ship.renameProfile("Gaming", to: "Play") == nil && ship.profiles.contains("Play"), "rename")
        check(c.runApp(.switchProfile("Nope")) != nil, "an unknown profile")
        ship.deleteProfile("Play")
        check(ship.profiles == ["Default"], "delete")

        begin("the app's own commands as actions")
        var appItem = Item(name: "M15 app", group: globalID)
        appItem.actions = [ActionStep(.app(.openSettings("trackpad")))]
        c.runner.run(appItem)
        expect("settings tab trackpad", "Open Settings at a tab")
        model.updateItem(tid) { $0.options.inStatusMenu = true }
        System.resetRecorded()
        _ = c.runApp(.showMenu)
        expect("status menu:", "show the menu-bar menu")
        expect("CLI Test", "chosen hotkeys are in the menu")
        expect("Check for Updates…", "Check for Updates in the menu")
        _ = c.runApp(.quit); expect("quit", "quit")
        _ = c.runApp(.restart); expect("relaunch", "restart")
        _ = c.runApp(.toggleAppearance)
        check(model.doc.settings.appearance == .dark, "light/dark switch")
        _ = c.runApp(.toggleAppearance)
        check(model.doc.settings.appearance == .light, "and back")
        model.change { $0.settings.appearance = .system }
        check(c.runApp(.exportBackup) == nil, "save a full backup")
        _ = c.runApp(.help); expect("help start", "help")
        _ = c.runApp(.checkUpdates); expect("update check", "check for updates")
        check(ActionCatalog.all.filter { if case .app = $0.blank { return true }; return false }.count == 11, "app commands in the action picker")
        check(Action.app(.switchProfile("Work")).summary == "Switch to profile “Work”", "summary")

        begin("URL commands: secret, edit, settings")
        setS { $0.secret = "k1" }
        System.resetRecorded()
        c.handleURL(URL(string: "grabwell-hotkeys://run?name=CLI%20Test")!)
        check(!System.recorded.contains("hud cli ran") && logged("without the right key"), "without the secret: ignored")
        c.handleURL(URL(string: "grabwell-hotkeys://run?name=CLI%20Test&key=k1")!)
        expect("hud cli ran", "with the secret: runs")
        model.selectedItem = nil
        c.handleURL(URL(string: "grabwell-hotkeys://edit?name=CLI%20Test&key=k1")!)
        check(model.selectedItem == tid, "edit opens the hotkey")
        c.handleURL(URL(string: "grabwell-hotkeys://settings?pane=snippets&key=k1")!)
        expect("settings tab snippets", "settings at a pane")
        setS { $0.secret = "" }

        begin("safe import and libraries")
        var clash = Item(name: "Clash", group: UUID())
        clash.triggers = [.hotkey(Combo(code: 38, [.control, .option, .command]))]
        var script = Item(name: "Script", group: UUID())
        script.actions = [ActionStep(.runShell(ScriptRun("echo hi")))]
        let pack = Store.Bundle(groups: [], items: [clash, script], info: BundleInfo(name: "Pack", author: "Someone", description: "Two things"))
        let packData = try! Store.encoder().encode(pack)
        System.resetRecorded()
        ImportExport.importData(packData, controller: c, fileName: "pack.json")
        expect("import preview Pack: 2 items, 2 warnings", "a preview with a script and a clash warning")
        let n1 = model.doc.items.count
        ImportExport.apply(Store.decodeBundle(packData)!, on: true, controller: c)
        check(model.doc.items.count == n1 + 2 && model.doc.items.suffix(2).allSatisfy(\.enabled), "⌥: imported switched on")
        ImportExport.exportLibrary(controller: c)
        expect("form Export as a library", "Export as Library asks for a name and description")

        begin("backups, custom folder")
        let otherBackups = folder.appendingPathComponent("OtherBackups")
        setS { $0.backupFolder = otherBackups.path; $0.backupDays = 3 }
        check(model.store.keepDays == 3 && model.store.backupFolder?.path == otherBackups.path, "the store follows the settings")
        model.store.revertPoint("before sync")
        check(((try? fm.contentsOfDirectory(atPath: otherBackups.path)) ?? []).contains { $0.contains("before sync") }, "backups go to the chosen folder")
        setS { $0.backupFolder = ""; $0.backupDays = 14 }

        begin("sync through a file")
        let syncFile = folder.appendingPathComponent("sync.json")
        check(ship.startSync(syncFile, createNew: true) == nil && fm.fileExists(atPath: syncFile.path), "start: a new sync file")
        check(model.doc.settings.ship.state.syncFile == syncFile.path, "sync file remembered")
        var remote = model.doc
        remote.items.append(Item(name: "From other Mac", group: globalID))
        var payload = SyncPayload(remote, writer: "Other Mac")
        payload.written = Date().addingTimeInterval(60)
        try? Store.encoder().encode(payload).write(to: syncFile)
        ship.syncNow()
        check(model.doc.items.contains { $0.name == "From other Mac" }, "another Mac's change arrives")
        check(model.store.listBackups().contains { $0.reason == "before sync" }, "a revert point before sync")
        check(logged("Other Mac"), "the log names the other Mac")
        model.updateItem(tid) { $0.name = "CLI Test renamed" }
        model.saveNow()
        ship.syncNow()
        let onDisk = (try? Data(contentsOf: syncFile)).flatMap(SyncPayload.decode)
        check(onDisk?.items.contains { $0.name == "CLI Test renamed" } == true, "a local change is written out")
        model.updateItem(tid) { $0.name = "CLI Test" }
        ship.stopSync()
        check(model.doc.settings.ship.state.syncFile.isEmpty, "stop syncing")
        check(ship.startSync(syncFile, createNew: false) == nil, "use an existing file")
        check(model.doc.items.contains { $0.name == "CLI Test renamed" }, "an existing file replaces the hotkeys")
        ship.stopSync()
        model.updateItem(tid) { $0.name = "CLI Test" }
        let notSync = folder.appendingPathComponent("not-sync.json")
        try? Data("{}".utf8).write(to: notSync)
        check(ship.startSync(notSync, createNew: false) != nil, "a file that isn't a sync file is refused")

        begin("drop-in folder")
        setS { $0.dropInFolder = true }
        try? fm.createDirectory(at: ship.dropInFolder, withIntermediateDirectories: true)
        try? Store.encoder().encode(Store.Bundle(groups: [], items: [Item(name: "Dropped", group: UUID())])).write(to: ship.dropInFolder.appendingPathComponent("drop.json"))
        try? Data("junk".utf8).write(to: ship.dropInFolder.appendingPathComponent("junk.txt"))
        ship.scanDropIn()
        check(model.doc.items.last { $0.name == "Dropped" }?.enabled == false, "a dropped file is imported switched off")
        check(fm.fileExists(atPath: ship.dropInFolder.appendingPathComponent("Imported/drop.json").path), "then moved to Imported")
        check(fm.fileExists(atPath: ship.dropInFolder.appendingPathComponent("Not Imported/junk.txt").path), "a bad file goes to Not Imported")
        setS { $0.dropInFolder = false }

        begin("settings search, changed settings, reset per section")
        check(SettingsIndex.search("icloud").first?.tab == .app, "search finds sync")
        model.change { $0.settings.longPressMs = 900 }
        check(SettingsDiff.changes(model.doc.settings).contains { $0.path == "longPressMs" }, "changed settings lists it")
        model.change { $0.settings = SettingsDiff.reset(.timing, in: $0.settings) }
        check(model.doc.settings.longPressMs == 500, "reset the section")
        System.resetRecorded()
        c.windows.showSettings(tab: .keys)
        expect("window remaps", "the Key Remapping section opens its window")

        begin("troubleshooting and permissions")
        System.testAnswer = 0
        System.resetRecorded()
        TroubleshootingSection.resetPermissions(c)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        expect("run /usr/bin/tccutil reset Accessibility", "reset the permission")
        expect("relaunch", "then restart")
        check(System.moveToApplications() == nil, "move to Applications (recorded)")
        expect("move to Applications", "recorded")

        begin("stuck keys")
        model.clearLog()
        _ = key(host, .flags, 55, [.leftCommand])
        host.checkStuck(now: t + 61)
        check(logged("held keys were reset"), "held 60 s with nothing typed: held keys forgotten")
        _ = key(host, .flags, 55, [])
        _ = key(host, .flags, 55, [.leftCommand])
        host.stuckReleasedForTest = true
        host.checkStuck(now: t + 3)
        check(logged("released without the app seeing it"), "macOS says the key is up: in sync again")
        host.stuckReleasedForTest = false
        _ = key(host, .flags, 55, [])

        begin("AppleScript bridge")
        check(ScriptBridge.args(verb: "run", direct: "CLI Test", params: ["value": "7"]) == ["run", "CLI Test", "--value", "7"], "run hotkey with value")
        check(ScriptBridge.args(verb: "set", direct: "who", params: ["to": "Mac"]) == ["set", "who", "Mac"], "set variable to")
        check(ScriptBridge.args(verb: "do", direct: "list --detailed", params: [:]) == ["list", "--detailed"], "do command")
        check(ScriptBridge.split("run \"My hotkey\" --value 'a b'") == ["run", "My hotkey", "--value", "a b"], "quoting")
        check(ScriptBridge.split("set x \"\"") == ["set", "x", ""], "an empty quoted value")

        begin("help, feedback, tool, views")
        System.resetRecorded()
        ship.sendFeedback(); expect("open https://example.invalid/issues/new", "feedback opens the issue page")
        ship.sendCrashReport(); expect("issues/new?title=Crash", "crash report page has the version")
        check(ship.installTool() == nil, "install the command-line tool"); expect("install tool", "recorded")
        RunElsewhereView.copy("x"); expect("copy x", "copy a snippet")
        c.windows.showStats(); c.windows.showRestore(); c.windows.showChangedSettings(); c.windows.showHelp(page: "order")
        c.windows.showRunElsewhere(model.item(tid)!); c.windows.showCrash(); c.windows.showWhatsNew(since: "")
        for w in ["stats", "restore", "changed", "help", "elsewhere", "crash", "whatsnew"] { expect("window \(w)", "\(w) window") }
        let r = AppRelease(version: "0.3.0", page: "https://x", notes: "Notes", beta: false)
        let preview = ImportPreview.make(pack, bytes: 900, fileName: "pack.json", into: model.doc)
        let views: [(String, AnyView)] = [
            ("App & Updates tab", AnyView(AppSettingsTab(model: model, controller: c))),
            ("Settings with search", AnyView(SettingsView(model: model, controller: c))),
            ("Update window", AnyView(UpdateView(release: r, ship: ship))),
            ("What's New", AnyView(WhatsNewView(since: ""))),
            ("Crash window", AnyView(CrashView(model: model, controller: c))),
            ("Restore window", AnyView(RestoreView(model: model, controller: c))),
            ("Statistics", AnyView(StatsView(model: model))),
            ("Changed settings", AnyView(ChangedSettingsView(model: model, controller: c))),
            ("Help", AnyView(HelpView(controller: c, page: "scripting"))),
            ("Troubleshooting", AnyView(Form { TroubleshootingSection(model: model, controller: c) })),
            ("Import preview", AnyView(ImportPreviewView(preview: preview, onImport: { _ in }, onCancel: {}, forcedOff: false))),
            ("Run from elsewhere", AnyView(RunElsewhereView(item: model.item(tid)!, model: model))),
            ("App command action", AnyView(Form { ForEach(AppCommand.samples, id: \.self) { a in ActionFields(model: model, action: .app(a)) { _ in } } })),
        ]
        for (name, view) in views {
            let h = NSHostingView(rootView: view.frame(width: 700, height: 600))
            h.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
            h.layoutSubtreeIfNeeded()
            check(h.fittingSize.width > 0, "\(name) lays out")
        }

        begin("shortcut field: only a click or Tab starts recording")
        // Found on a real Mac: a window that opens gives its first focus to the field, which started recording by
        // itself, and the click meant to start it then stopped it. The window here is never shown.
        let rwin = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 60), styleMask: [.titled], backing: .buffered, defer: true)
        rwin.isReleasedWhenClosed = false
        let rec = RecorderView(frame: NSRect(x: 10, y: 10, width: 160, height: 24))
        rwin.contentView?.addSubview(rec)
        _ = rwin.makeFirstResponder(rec)
        check(!rec.isListening, "focus handed over without a click doesn't start recording")
        if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 20, y: 20), modifierFlags: [], timestamp: 0,
                                         windowNumber: rwin.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
            rec.mouseDown(with: down)
            check(rec.isListening, "a click starts recording")
            rec.mouseDown(with: down)
            check(!rec.isListening, "a second click stops it")
        } else { check(false, "mouse event made") }
        rec.removeFromSuperview()
        rwin.close()

        // Put things back for the tests after this one.
        model.change { d in
            d.items.removeAll { !itemsBefore.contains($0.id) }
            var s = savedSettings
            s.ship.state = d.settings.ship.state
            s.ship.state.syncFile = ""
            d.settings = s
        }
        for f in [fullFile, bundleFile, docFile, syncFile, notSync] { try? fm.removeItem(at: f) }
    }
}
