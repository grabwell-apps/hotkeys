import AppKit
import SwiftUI
import HotkeyCore

/// M5: apps and conditions through the model, the engine host, the watcher and the controller, with the self-test's
/// own Mac state (nothing is read from or changed on the real Mac). Views are laid out off screen only.
extension SelfTest {
    static func runM5(_ c: AppController) {
        let model = c.model
        guard let reader = c.host.reader as? TestContextReader else { return check(false, "self-test reader in use") }
        let globalID = model.doc.groups.first { $0.isGlobal }!.id
        let before = model.doc.items.map(\.id), groupsBefore = model.doc.groups.map(\.id)
        let textEdit = AppRef(bundleID: "com.apple.TextEdit", name: "TextEdit")
        let pc = KeyboardInfo(name: "PC Keyboard", vendorID: 0x46D, productID: 0xC31C, builtIn: false)
        let builtIn = KeyboardInfo(name: "Apple Internal Keyboard / Trackpad", vendorID: 0x5AC, productID: 0x342, builtIn: true)
        let keyJ: UInt16 = 38, keyK: UInt16 = 40, keyL: UInt16 = 37, f13: UInt16 = 105
        @discardableResult
        func item(_ name: String, _ trigger: Trigger, _ text: String, group: UUID? = nil, _ edit: (inout Item) -> Void = { _ in }) -> UUID {
            let id = model.newItem(in: group ?? globalID)
            model.updateItem(id) { $0.name = name; $0.triggers = [trigger]; $0.actions = [ActionStep(.typeText(text))]; edit(&$0) }
            return id
        }
        func group(_ name: String, _ edit: (inout HotkeyCore.Group) -> Void) -> UUID {
            let id = model.newGroup(); model.updateGroup(id) { $0.name = name; edit(&$0) }; return id
        }
        func typed(_ code: UInt16, _ mods: Mods = [.leftControl]) -> [String] {
            System.resetRecorded()
            press(c.host, code, mods)
            return System.recorded.filter { $0.hasPrefix("type ") }
        }
        func lastHidutil() -> String? { System.recorded.last { $0.hasPrefix("hidutil ") } }

        begin("M5 apps")
        let teOnly = Combo(code: keyJ, [.control])
        item("All apps J", .hotkey(teOnly), "global J")
        let app = group("TextEdit") { $0.scope = AppScope(.only, [textEdit]); $0.icon = "app" }
        item("TextEdit J", .hotkey(teOnly), "textedit J", group: app)
        item("Only TextEdit K", .hotkey(Combo(code: keyK, [.control])), "only K") { $0.scope = AppScope(.only, [textEdit]) }
        check(model.doc.group(app)?.scope.singleApp == textEdit, "a group only in one app is that app's entry (H-A4.1)")
        model.testFrontApp = "com.apple.finder"
        check(typed(keyJ) == ["type global J"], "elsewhere: the all-apps version")
        check(typed(keyK).isEmpty, "a TextEdit-only hotkey does nothing in Finder (H-A4.2)")
        check(key(c.host, .down, keyK, [.leftControl]).pass, "and the key reaches the app (H-A1.45)"); _ = key(c.host, .up, keyK, [.leftControl])
        model.testFrontApp = "com.apple.TextEdit"
        check(typed(keyJ) == ["type textedit J"], "in TextEdit: the app's version wins (H-A4.7)")
        check(typed(keyK) == ["type only K"], "the TextEdit-only hotkey works there")

        begin("M5 app groups")
        let editors = AppGroup(name: "Editors", apps: [textEdit, AppRef(bundleID: "com.microsoft.VSCode", name: "VS Code")])
        model.change { $0.appGroups = [editors] }
        var inEditors = AppScope(.only); inEditors.appGroups = [editors.id]
        item("Editors L", .hotkey(Combo(code: keyL, [.control])), "editors L") { $0.scope = inEditors }
        model.testFrontApp = "com.microsoft.VSCode"
        check(typed(keyL) == ["type editors L"], "an app group in an app list (H-A4.6)")
        model.testFrontApp = "com.apple.Safari"
        check(typed(keyL).isEmpty, "not in the group")

        begin("M5 condition groups")
        let cg = group("Meetings") { $0.condition = ConditionSet(.all, [.frontWindow(.title(TextMatch(.contains, "zoom")))]) }
        item("Mute", .hotkey(Combo(code: f13)), "mute", group: cg)
        reader.window = WindowInfo(title: "Inbox")
        check(typed(f13, []).isEmpty, "condition false: nothing")
        reader.window = WindowInfo(title: "Zoom Meeting")
        check(typed(f13, []) == ["type mute"], "condition true: the group's hotkey (H-A4.34)")
        check(c.activeGroups().contains { $0.id == cg }, "listed as active now (H-A9.64)")
        reader.window = WindowInfo(title: "Inbox")
        check(!c.activeGroups().contains { $0.id == cg }, "and not when false")

        begin("M5 hotkey conditions")
        item("Space+J", .hotkey(Combo(code: keyJ, [.option])), "with space") { $0.condition = ConditionSet(.all, [.keysHeld([.code(KeyCodes.space)])]) }
        check(typed(keyJ, [.leftOption]).isEmpty, "Space not held")
        _ = key(c.host, .down, KeyCodes.space)
        check(typed(keyJ, [.leftOption]) == ["type with space"], "Space held (H-A4.25, H-A4.36)")
        _ = key(c.host, .up, KeyCodes.space)

        begin("M5 keyboards")
        item("PC only", .hotkey(Combo(code: keyK, [.option])), "pc K") { $0.condition = ConditionSet(.all, [.keyboard(.device(pc))]) }
        HIDTracker.shared.testDevice = builtIn
        check(typed(keyK, [.leftOption]).isEmpty, "the built-in keyboard doesn't count (H-A1.19, H-A4.21)")
        HIDTracker.shared.testDevice = pc
        check(typed(keyK, [.leftOption]) == ["type pc K"], "the PC keyboard does")
        check(model.doc.needsKeyTracking, "keyboard rules turn the key tracking on")
        item("Real F14", .hotkey(Combo(code: 107)), "real F14") { $0.options.originalKeysOnly = true }
        check(typed(107, []) == ["type real F14"], "a real F14")
        HIDTracker.shared.testPhysical = [107: KeyCodes.capsLock]
        check(typed(107, []).isEmpty, "F14 made from Caps Lock by a simple remap doesn't count (H-A4.38)")
        HIDTracker.shared.testPhysical = [:]; HIDTracker.shared.testDevice = nil

        begin("M5 Macs")
        let other = group("Studio only") { $0.macs.mode = .only; $0.macs.macs = [MacRef(id: "another-mac", name: "Studio")] }
        item("Studio L", .hotkey(Combo(code: keyL, [.option])), "studio L", group: other)
        check(typed(keyL, [.leftOption]).isEmpty, "a group for another Mac is off here (H-A4.32)")
        model.updateGroup(other) { $0.macs.macs.append(MacRef(id: System.macID, name: System.macName)) }
        check(typed(keyL, [.leftOption]) == ["type studio L"], "and on once this Mac is added")

        begin("M5 per-app rules")
        model.change { $0.remaps = [Remap.key(.capsLock, .escape)] }
        model.testFrontApp = "com.apple.TextEdit"
        c.toggleIgnore(RunningApp(bundleID: "com.apple.TextEdit", name: "TextEdit"))
        check(model.doc.settings.context.appRules.first?.globals == .allOff, "Ignore TextEdit adds an Off rule (H-A4.9)")
        check(c.host.engine.frontIgnored, "TextEdit in front is ignored")
        check(!(lastHidutil() ?? "Caps Lock").contains("Caps Lock → Escape"), "simple remaps pause while it is in front (\(lastHidutil() ?? "none"))")
        check(key(c.host, .down, keyK, [.leftControl]).pass, "keys go straight to the app"); _ = key(c.host, .up, keyK, [.leftControl])
        check(model.log.contains { $0.text.contains("off while TextEdit is in front") }, "logged")
        System.resetRecorded()
        model.testFrontApp = "com.apple.finder"
        c.host.frontAppChanged(how: "self-test")
        check(lastHidutil()?.contains("Caps Lock → Escape") == true, "back when another app is in front")
        item("Global M", .hotkey(Combo(code: 46, [.control])), "global M")
        model.change { $0.settings.context.appRules = [AppRule(app: textEdit, globals: .appOnly)] }
        model.testFrontApp = "com.apple.TextEdit"
        check(typed(keyJ) == ["type textedit J"] && typed(keyL) == ["type editors L"], "TextEdit's own hotkeys (its group, its app group) still work")
        check(typed(46).isEmpty, "all-apps hotkeys are off while it is in front")
        model.change { $0.settings.context.appRules = []; $0.remaps = [] }
        check(FrontAppHistory.shared.entries.contains { $0.how == "self-test" }, "front app history kept (H-A9.40)")

        begin("M5 pause while holding")
        model.change { $0.settings.context.pauseWhileHolding = Mods.bits(.control, .either) }
        check(typed(keyJ).isEmpty, "exactly ⌃ held: paused (H-A4.27)")
        model.change { $0.settings.context.pauseWhileHolding = [] }
        check(typed(keyJ) == ["type textedit J"], "back")

        begin("M5 condition changes")
        var w = ConditionWatch(); w.condition = ConditionSet(.all, [.frontWindow(.title(TextMatch(.contains, "zoom")))]); w.edge = .becomesTrue
        item("Meeting started", Trigger(.condition(w)), "meeting")
        var wg = ConditionWatch(); wg.group = cg; wg.edge = .becomesFalse
        item("Meeting ended", Trigger(.condition(wg)), "ended")
        check(c.watcher.watchCount == 2, "two watches")
        System.resetRecorded()
        c.watcher.check()
        check(!System.recorded.contains { $0.hasPrefix("type ") }, "nothing on the first look")
        reader.window = WindowInfo(title: "Zoom Meeting")
        c.watcher.check()
        expect("type meeting", "runs when the condition becomes true (H-A4.81)")
        System.resetRecorded()
        c.watcher.check()
        check(!System.recorded.contains { $0.hasPrefix("type ") }, "only once")
        reader.window = nil
        c.watcher.check()
        expect("type ended", "the group's condition becoming false")

        begin("M5 excluded apps, devices, pointing")
        model.change { $0.settings.context.excludedApps = [AppRef(bundleID: "com.spotify.client", name: "Spotify")] }
        check(System.excludedApps.count == 1 && System.excludedApps[0].matches(RunningApp(bundleID: "com.spotify.client")), "Hide/Quit Others leave the list alone (H-A11.47)")
        model.change { $0.settings.context.excludedApps = [] }
        System.testKeyboards = [builtIn]
        c.host.checkKeyboards()
        model.change { $0.remaps = [{ var r = Remap.key(HIDKey(code: 0)!, HIDKey(code: 11)!); r.keyboard = .device(pc); return r }()] }
        check(DeviceCleanup.stale(model.doc, connected: model.keyboards) == 1, "a remap for a keyboard not connected is counted (H-A10.45)")
        model.change { DeviceCleanup.remove(&$0, connected: model.keyboards) }
        check(model.doc.remaps.isEmpty, "and removed")
        System.testDevices = [DeviceInfo(name: "Magic Mouse", vendorID: 0x5AC, productID: 0x269, kind: .pointer, serial: "X1", location: 0x14200000, transport: "Bluetooth")]
        check(c.host.engine.checkNow(ConditionSet(.all, [.deviceConnected(TextMatch(.contains, "mouse"))])), "device connected condition (H-A4.22)")
        System.testDevices = []; System.testKeyboards = []
        c.host.checkKeyboards()
        PointAtWindow.testApp = AppRef(bundleID: "com.apple.Notes", name: "Notes")
        var picked: AppRef?
        PointAtWindow.pick { picked = $0 }
        expect("point at window", "Point at a Window waits for a click (H-A4.5)")
        check(picked?.bundleID == "com.apple.Notes", "and adds the app under it")

        begin("M5 views lay out")
        let all: [ConditionItem] = [.frontApp(AppScope(.only, [textEdit])), .running([textEdit], .running), .frontWindow(.title(TextMatch())), .anyWindow(nil, TextMatch()),
                                    .focusedElement(.role, TextMatch()), .keyboard(.builtIn), .deviceConnected(TextMatch()), .keyboardType(.iso),
                                    .inputSource(.id, TextMatch()), .lockKey(.capsLock, true), .keysHeld([.code(49)]), .mouseButton(1),
                                    .recentKey(.code(53), withinMs: 300), .mode(cg, true), .system(.darkMode, true), .pointer(.inArea(x0: 0, y0: 0, x1: 0.1, y1: 0.1)),
                                    .display(.count(atLeast: 2)), .thisMac([MacRef(id: System.macID, name: System.macName)]), .time(TimeWindow()),
                                    .group(ConditionSet(.any, [.lockKey(.numLock, false)]))]
        let editID = item("Every condition", Trigger(.condition(w)), "x") { $0.condition = ConditionSet(.all, all); $0.scope = inEditors }
        let views: [(String, AnyView)] = [
            ("Item editor", AnyView(ItemEditor(model: model, controller: c, id: editID))),
            ("Group sheet", AnyView(GroupSheet(model: model, id: cg))),
            ("Apps & Context", AnyView(ContextSettingsTab(model: model, controller: c))),
            ("Inspector", AnyView(InspectorView(controller: c))),
            ("Main window", AnyView(MainView(model: model, controller: c))),
        ]
        for (name, v) in views {
            let h = NSHostingView(rootView: v.frame(width: 900, height: 700))
            h.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
            h.layoutSubtreeIfNeeded()
            check(h.fittingSize.width > 0, "\(name) lays out")
        }
        check(ConditionSet(.all, all).text().contains("the front app is TextEdit"), "view as text (H-A4.33)")
        c.windows.showInspector()
        expect("window inspector", "Context Inspector opens (H-A4.18)")

        // Clean up for the later sections.
        model.testFrontApp = nil
        reader.window = nil
        model.change { d in
            d.items.removeAll { !before.contains($0.id) }
            d.groups.removeAll { !groupsBefore.contains($0.id) }
            d.appGroups = []; d.remaps = []; d.settings.context = ContextSettings()
        }
        model.selectedGroup = nil
    }
}
