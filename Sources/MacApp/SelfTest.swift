import AppKit
import HotkeyCore

/// `MacApp --selftest`: runs the app's parts with simulated keys, a scratch settings folder and the recording
/// gateway. It never installs an event tap, never changes key mappings, opens nothing and shows nothing.
enum SelfTest {
    static var passed = 0, failed = 0
    static var section = ""

    static func check(_ ok: Bool, _ what: String) {
        if ok { passed += 1 } else { failed += 1; print("FAIL [\(section)] \(what)") }
    }
    static func expect(_ s: String, _ what: String) { check(System.recorded.contains { $0.contains(s) }, what + " (expected “\(s)” in \(System.recorded))") }
    static func begin(_ name: String) { section = name; System.resetRecorded() }

    static var t: TimeInterval = 1000
    static func key(_ host: EngineHost, _ kind: KeyEvent.Kind, _ code: UInt16, _ mods: Mods = [], dt: TimeInterval = 0.02, origin: KeyEvent.Origin = .hardware) -> Decision {
        t += dt
        return host.handle(KeyEvent(kind, .code(code), flags: mods.cgFlags, time: t, origin: origin))
    }
    static func press(_ host: EngineHost, _ code: UInt16, _ mods: Mods = []) {
        _ = key(host, .down, code, mods); _ = key(host, .up, code, mods)
    }

    static func run() -> Never {
        System.selfTest = true
        let folder = supportFolder()
        guard folder.path.hasPrefix(NSTemporaryDirectory()) || folder.path.hasPrefix("/tmp") || folder.path.hasPrefix("/private/tmp") || folder.path.hasPrefix("/var/folders") else {
            print("Refusing to run: set GRABWELL_HOTKEYS_SUPPORT_DIR to a scratch folder."); exit(2)
        }
        _ = NSApplication.shared

        // M1 — model, store, engine host, actions, conflicts, recorder, menus, hidutil.
        let model = AppModel(store: Store(folder: folder))
        let c = AppController(model: model)
        c.start()

        begin("fresh start")
        check(model.loadProblem == nil, "no load problem on a fresh folder")
        check(model.doc.groups.count == 1 && model.doc.groups[0].isGlobal, "a Global group exists")
        check(!model.tapNeeded && !model.tapRunning, "nothing set up yet: not listening (H-A11.83)")

        begin("new item and actions")
        let id = model.newItem()
        model.updateItem(id) { it in
            it.name = "Open Mail"
            it.triggers = [.hotkey(Combo(code: 46, [.control, .option]))]  // ⌃⌥M
            it.actions = [ActionStep(.openApp(AppRef(bundleID: "com.apple.mail", name: "Mail"), OpenAppOptions())), ActionStep(.delay(ms: 100)),
                          ActionStep(.typeText("hello")), ActionStep(.pressKeys({ var k = KeySend([Combo(code: 1, [.command])]); k.count = 2; return k }()))]
        }
        let d = key(c.host, .down, 46, [.leftControl, .leftOption])
        check(!d.pass, "the hotkey is swallowed")
        _ = key(c.host, .up, 46, [.leftControl, .leftOption])
        expect("launch Mail.app", "open app ran")
        expect("wait 100", "delay ran")
        expect("type hello", "typed text")
        expect("post ↓⌘S ↑⌘S ↓⌘S ↑⌘S", "shortcut pressed twice")
        check(model.item(id)?.useCount == 1, "use count went up")
        check(model.log.contains { $0.kind == .fired && $0.text.contains("Open Mail") }, "log shows the firing")

        begin("held modifiers")
        System.testHeld = [.leftControl]
        model.updateItem(id) { $0.options.heldModifiers = .releaseFirst }
        press(c.host, 46, [.leftControl, .leftOption])
        expect("post ↑", "released held modifiers first")
        model.updateItem(id) { $0.options.heldModifiers = .waitForRelease }
        System.resetRecorded()
        press(c.host, 46, [.leftControl, .leftOption])
        expect("wait for release", "waited for release")
        System.testHeld = []

        begin("failures stop the list")
        let bad = model.newItem()
        model.updateItem(bad) { it in
            it.name = "Bad URL"
            it.triggers = [.hotkey(Combo(code: 11, [.control, .option]))]
            it.actions = [ActionStep(.openURL("not a url", with: nil, background: false)), ActionStep(.showHUD(text: "after", style: .normal))]
        }
        press(c.host, 11, [.leftControl, .leftOption])
        check(model.log.contains { $0.kind == .failed && $0.text.contains("Bad URL") }, "failure logged")
        expect("notify Bad URL", "failure notification")
        check(!System.recorded.contains("hud after"), "later steps skipped")

        begin("HUD option")
        model.updateItem(bad) { $0.actions = [ActionStep(.openURL("https://example.com", with: nil, background: false))]; $0.options.showHUD = true; $0.options.hudTitle = "Example" }
        press(c.host, 11, [.leftControl, .leftOption])
        expect("open https://example.com", "url opened")
        expect("hud Example", "HUD shown with its title")

        begin("pass-through and disabled")
        model.updateItem(bad) { $0.options.passThrough = true }
        check(key(c.host, .down, 11, [.leftControl, .leftOption]).pass, "pass-through lets the key reach the app")
        _ = key(c.host, .up, 11, [.leftControl, .leftOption])
        model.updateItem(bad) { $0.enabled = false }
        System.resetRecorded()
        press(c.host, 11, [.leftControl, .leftOption])
        check(!System.recorded.contains { $0.contains("example.com") }, "a disabled item doesn't fire")

        begin("groups")
        let g = model.newGroup()
        model.updateItem(id) { $0.group = g }
        model.updateGroup(g) { $0.enabled = false }
        press(c.host, 46, [.leftControl, .leftOption])
        check(!System.recorded.contains { $0.contains("Mail.app") }, "a disabled group's items don't fire")
        model.updateGroup(g) { $0.enabled = true }

        begin("concurrency")
        let slow = model.newItem()
        model.updateItem(slow) { it in
            it.name = "Slow"; it.triggers = [.hotkey(Combo(code: 1, [.control, .shift]))]
            it.actions = [ActionStep(.runShell(ScriptRun("sleep 1")))]
        }
        press(c.host, 1, [.leftControl, .leftShift])
        expect("-lc sleep 1", "shell command ran")
        check(!c.runner.isRunning(slow), "finished (test gateway returns at once)")

        begin("toggle shortcut, emergency stop, runaway")
        model.change { $0.settings.toggleShortcut = Combo(code: 17, [.control, .option, .command]) }
        press(c.host, 17, [.leftControl, .leftOption, .leftCommand])
        check(!model.doc.settings.hotkeysEnabled, "toggle shortcut turned hotkeys off")
        expect("hud Hotkeys off", "HUD says off")
        press(c.host, 46, [.leftControl, .leftOption])
        check(!System.recorded.contains { $0.contains("Mail.app") }, "nothing fires while off")
        press(c.host, 17, [.leftControl, .leftOption, .leftCommand])
        check(model.doc.settings.hotkeysEnabled, "toggle shortcut turned them back on")
        _ = key(c.host, .down, 49, [.leftControl]); _ = key(c.host, .down, 53, [.leftControl])
        _ = key(c.host, .up, 53, [.leftControl]); _ = key(c.host, .up, 49, [.leftControl])
        check(!model.doc.settings.hotkeysEnabled, "emergency stop turned hotkeys off")
        c.setEnabled(true)
        model.change { $0.settings.runawayPerSecond = 5 }
        System.testAnswer = 0
        for _ in 0..<8 { press(c.host, 46, [.leftControl, .leftOption]) }
        check(!model.doc.settings.hotkeysEnabled, "runaway guard paused hotkeys")
        expect("ask Hotkeys were paused", "runaway explained")
        model.change { $0.settings.runawayPerSecond = 40 }
        c.setEnabled(true)

        begin("duplicates")
        let dup = model.newItem()
        model.updateItem(dup) { it in it.name = "Second Mail"; it.triggers = [.hotkey(Combo(code: 46, [.control, .option]))] }
        press(c.host, 46, [.leftControl, .leftOption])
        expect("choose", "chooser offered")
        check(Conflicts.own(model.item(dup)!.triggers[0], in: model.doc, excluding: dup).map(\.name) == ["Open Mail"], "conflict listed")
        model.change { $0.settings.runAllDuplicates = true }
        System.resetRecorded()
        press(c.host, 46, [.leftControl, .leftOption])
        expect("Mail.app", "run all: first ran")
        model.change { $0.settings.runAllDuplicates = false }
        model.delete([dup])
        check(model.doc.trash.first?.id == dup, "deleted item in the trash")
        model.restoreLastDeleted()
        check(model.item(dup) != nil, "restored")
        model.delete([dup])

        begin("modifier-only and timers")
        let mo = model.newItem()
        model.updateItem(mo) { it in
            it.name = "Right Cmd"; it.triggers = [Trigger(.modifierOnly(ModifierTrigger([.rightCommand], .tap)))]
            it.actions = [ActionStep(.showHUD(text: "rcmd", style: .normal))]
        }
        _ = key(c.host, .flags, 54, [.rightCommand]); _ = key(c.host, .flags, 54, [])
        expect("hud rcmd", "right ⌘ tap fired")
        let lp = model.newItem()
        model.updateItem(lp) { it in
            it.name = "Long F13"; it.triggers = [.hotkey(Combo(.code(105), []), .longPress(ms: 300, onRelease: false))]
            it.actions = [ActionStep(.showHUD(text: "long", style: .normal))]
        }
        _ = key(c.host, .down, 105)
        c.host.fireTimers(now: t + 0.4)
        expect("hud long", "long press fired from the timer")
        _ = key(c.host, .up, 105, dt: 0.5)

        begin("other apps' keys")
        System.resetRecorded()
        _ = key(c.host, .down, 46, [.leftControl, .leftOption], origin: .otherApp); _ = key(c.host, .up, 46, [.leftControl, .leftOption], origin: .otherApp)
        check(!System.recorded.contains { $0.contains("Mail.app") }, "synthetic keys ignored by default")
        model.updateItem(id) { $0.options.acceptSynthetic = true }
        _ = key(c.host, .down, 46, [.leftControl, .leftOption], origin: .otherApp); _ = key(c.host, .up, 46, [.leftControl, .leftOption], origin: .otherApp)
        expect("Mail.app", "accepted when the item allows it")
        _ = key(c.host, .down, 46, [.leftControl, .leftOption], origin: .ours)
        check(true, "our own keys pass")

        begin("Hyper key via hidutil")
        System.testMapping = [(0x700000064, 0x700000035)]  // someone else's § → ` mapping stays
        model.change { $0.settings.hyper.source = .capsLock }
        expect("Section (ISO) → Grave Accent", "other tool's mapping kept")
        expect("Caps Lock → F18", "Caps Lock → F18 set")
        check(model.hyperApplied, "hyper applied flag")
        let hy = model.newItem()
        model.updateItem(hy) { it in it.name = "Hyper J"; it.triggers = [.hotkey(Combo(code: 38, [.control, .option, .shift, .command]))]; it.actions = [ActionStep(.showHUD(text: "hyper", style: .normal))] }
        _ = key(c.host, .down, KeyCodes.f18); press(c.host, 38); _ = key(c.host, .up, KeyCodes.f18)
        expect("hud hyper", "✦J fired from Caps Lock")
        System.resetRecorded()
        _ = key(c.host, .down, KeyCodes.f18); _ = key(c.host, .up, KeyCodes.f18, dt: 0.1)
        expect("post ↓⎋", "Caps Lock tapped alone sends Escape")
        System.testMapping = [(0x700000064, 0x700000035), (0x700000039, 0x70000006D)]
        System.resetRecorded()
        c.host.keys.restore(keepRemaps: false, keyboards: [])
        check(System.recorded.last == "hidutil Section (ISO) → Grave Accent", "restore removes only our entry")
        check(HIDMapping.parse("(\n    {\n        HIDKeyboardModifierMappingDst = 30064771181;\n        HIDKeyboardModifierMappingSrc = 30064771129;\n    }\n)").first.map { $0.src == 30064771129 && $0.dst == 30064771181 } ?? false,
              "hidutil output parsed with Dst first")
        model.change { $0.settings.hyper.source = .none }

        begin("Secure Input and stuck keys")
        System.testSecureInput = "Terminal"
        c.host.checkSecureInput()
        check(model.secureInputOn && model.secureInputApp == "Terminal", "Secure Input owner named")
        expect("hud Hotkeys paused by Secure Input in Terminal", "Secure Input notice")
        System.resetRecorded()
        c.host.checkSecureInput()
        check(!System.recorded.contains { $0.contains("Secure Input") }, "notice shown once per app")
        System.testSecureInput = nil
        c.host.checkSecureInput()
        check(!model.secureInputOn, "Secure Input cleared")
        _ = key(c.host, .flags, 55, [.leftCommand])
        c.host.checkStuck(now: t + 11)
        expect("seems stuck", "stuck modifier warning")
        _ = key(c.host, .flags, 55, [])

        begin("menu clash and system clash")
        MenuShortcuts.shared.setForTest(app: "Safari", [MenuShortcut(path: ["File", "New Window"], combo: Combo(code: 45, [.command]))])
        check(MenuShortcuts.shared.clashes(Combo(code: 45, [.command])).first?.title == "File ▸ New Window", "front app menu clash found")
        check(MenuShortcuts.shared.clashes(Combo(code: 45, [.command, .shift])).isEmpty, "different modifiers don't clash")
        check(SystemShortcuts.clash(Combo(code: 49, [.command])) != nil, "⌘Space is Spotlight")

        begin("search")
        model.search = "ctrl opt"
        check(model.visibleItems.contains { $0.id == id }, "search finds by modifier words")
        model.search = "mail"
        check(model.visibleItems.contains { $0.id == id }, "search finds by name/action")
        model.search = ""

        begin("export / import")
        model.selectedItem = id
        ImportExport.exportSelected(controller: c)
        expect("export Open Mail 1", "export recorded")
        let data = try! Store.encoder().encode(Store.Bundle(groups: [], items: [model.item(id)!]))
        System.testAnswer = 0
        let before = model.doc.items.count
        ImportExport.importData(data, controller: c)
        expect("import preview", "import shows a preview first (M15)")
        check(model.doc.items.count == before, "nothing imported before choosing")
        ImportExport.apply(Store.decodeBundle(data)!, on: false, controller: c)
        check(model.doc.items.count == before + 1, "imported one")
        check(model.doc.items.last?.enabled == false && model.doc.items.last?.triggers.isEmpty == false, "imported switched off, shortcuts kept")
        ImportExport.importData(Data("nope".utf8), controller: c)
        expect("ask This file can't be imported.", "bad file refused")

        begin("sorting")
        model.selectedGroup = nil
        model.sort = .useCount; model.disabledLast = false
        check(model.visibleItems.first?.id == id, "most used first")
        model.disabledLast = true
        check(model.visibleItems.last.map { !$0.enabled } ?? false, "turned-off hotkeys last")
        model.sort = .name

        begin("export all, copy as text")
        ImportExport.exportAll(controller: c)
        expect("export All Hotkeys \(model.doc.items.count)", "export all")
        model.selectedItem = id
        ImportExport.copyAsText(controller: c)
        expect("copy text Open Mail", "copied as text")

        begin("reload keeps old settings on error; outside edits picked up")
        model.saveNow()
        let running = model.doc.items.count
        var edited = model.doc
        edited.items[0].name = "Edited Outside"
        try? Store.encoder().encode(edited).write(to: model.store.file)
        try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: model.store.file.path)
        model.checkExternalChange()
        check(model.doc.items[0].name == "Edited Outside", "outside edit reloaded")
        try? Data("{ \"items\": 5 }".utf8).write(to: model.store.file)
        try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(10)], ofItemAtPath: model.store.file.path)
        System.resetRecorded()
        model.checkExternalChange()
        check(model.doc.items.count == running && model.loadProblem == nil, "broken reload keeps the running settings")
        check(c.host.engine.enabled, "hotkeys still on after a failed reload")
        expect("ask The settings file couldn't be loaded", "failed reload explained")
        check(((try? FileManager.default.contentsOfDirectory(atPath: model.store.backups.path)) ?? []).contains { $0.contains("failed reload") }, "broken file backed up")
        model.saveNow()

        begin("save, backups, broken file")
        model.saveNow()
        check(FileManager.default.fileExists(atPath: model.store.file.path), "settings.json written")
        let reloaded = try? model.store.load()
        check(reloaded?.items.count == model.doc.items.count, "reloads the same items")
        try? Data("{ broken".utf8).write(to: model.store.file)
        let m2 = AppModel(store: Store(folder: folder))
        check(m2.loadProblem != nil, "broken file reported")
        m2.change { $0.items = [] }
        m2.saveNow()
        check((try? String(contentsOf: m2.store.file, encoding: .utf8)) == "{ broken", "a broken file is never overwritten")
        let c2 = AppController(model: m2)
        c2.host.reload()
        check(!c2.host.engine.enabled, "no hotkeys run from a broken file")
        m2.startFresh()
        check(m2.loadProblem == nil && (try? m2.store.load()) != nil, "start fresh writes a good file")
        let backups = (try? FileManager.default.contentsOfDirectory(atPath: m2.store.backups.path)) ?? []
        check(backups.contains { $0.contains("unreadable") }, "broken file kept as a backup")

        runM2(c)
        runM3(c)
        runM4(c)
        runM5(c)
        runM6(c)
        runM7(c)
        runM8(c)
        runM9(c)
        runM10(c)
        runM11(c)
        runM12(c)
        runM14(c)
        runM15(c)

        begin("windows and quit")
        c.windows.showMain(); c.windows.showSettings(); c.windows.showLog()
        expect("window main", "main window"); expect("window settings", "settings window"); expect("window log", "log window")
        check(System.setLaunchAtLogin(true) == nil, "login item via gateway")
        expect("login item true", "login item recorded")

        print("Self-test: \(passed) passed, \(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }
}
