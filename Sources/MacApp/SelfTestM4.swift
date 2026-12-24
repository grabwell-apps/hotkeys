import AppKit
import SwiftUI
import HotkeyCore

/// M4: advanced keys (tap-hold, modes, held-key actions, macros, virtual keys, overrides) through the model, the
/// engine host, the runner and the controller, with the recording gateway. Views are laid out off screen only.
extension SelfTest {
    static func runM4(_ c: AppController) {
        let model = c.model
        let pc = KeyboardInfo(name: "PC Keyboard", vendorID: 0x46D, productID: 0xC31C, builtIn: false)
        func lastHidutil(_ kb: String? = nil) -> String? {
            System.recorded.last { $0.hasPrefix("hidutil" + (kb.map { " [\($0)]" } ?? " ")) && (kb != nil || !$0.hasPrefix("hidutil [")) }
        }
        func runActions(_ actions: [Action]) {
            let id = model.newItem(in: model.doc.groups.first { $0.isGlobal }!.id)
            model.updateItem(id) { $0.name = "M4 test"; $0.actions = actions.map { ActionStep($0) } }
            System.resetRecorded()
            c.runner.run(model.item(id)!, tryNow: true)
            model.delete([id])
        }
        @discardableResult
        func item(_ name: String, _ trigger: Trigger, _ actions: [Action], group: UUID? = nil, _ edit: (inout Item) -> Void = { _ in }) -> UUID {
            let id = model.newItem(in: group ?? globalID)
            model.updateItem(id) { $0.name = name; $0.triggers = [trigger]; $0.actions = actions.map { ActionStep($0) }; edit(&$0) }
            return id
        }
        func g(_ code: UInt16) -> String { KeyID.code(code).glyph }
        let esc = KeyCodes.escape, caps = KeyCodes.capsRuleCode
        let f13: UInt16 = 105, f14: UInt16 = 107, f15: UInt16 = 113, f16: UInt16 = 106, f17: UInt16 = 64
        let keyA: UInt16 = 0, keyB: UInt16 = 11, keyC: UInt16 = 8, keyH: UInt16 = 4, keyJ: UInt16 = 38, keyK: UInt16 = 40
        let before = model.doc.items.map(\.id)
        let globalID = model.doc.groups.first { $0.isGlobal }!.id

        begin("M4 Caps Lock rule at system level")
        model.change { $0.keyRules = [AdvancedPresets.capsTapHold(hyper: false)] }
        check(lastHidutil()?.contains("Caps Lock → F19") == true, "a Caps Lock rule maps Caps Lock to F19 (\(lastHidutil() ?? "none"))")
        check(model.tapNeeded && model.tapRunning, "key rules need the listener")
        System.resetRecorded()
        _ = key(c.host, .down, caps); _ = key(c.host, .up, caps, dt: 0.05)
        check(System.recorded.filter { $0.hasPrefix("post") }.joined(separator: " ") == "post ↓\(g(esc)) post ↑\(g(esc))", "a tap sends Escape (H-A3.6): \(System.recorded)")
        System.resetRecorded()
        _ = key(c.host, .down, caps)
        let held = key(c.host, .down, keyC)
        check(System.recorded.contains { $0.contains("↓\(g(59))") } || held.replacement?.contains { $0.mods.has(.control) } == true,
              "held with another key: Control (\(System.recorded), \(String(describing: held.replacement)))")
        _ = key(c.host, .up, keyC)
        check(model.engineState.holdMods.has(.control), "the hold shows in the state")
        System.resetRecorded()
        _ = key(c.host, .up, caps)
        expect("↑\(g(59))", "released: Control goes up")
        check(!System.recorded.contains { $0.contains(g(esc)) }, "no Escape after a hold")

        begin("M4 clicks while a key is held")
        _ = key(c.host, .down, caps)
        let clickMods = c.host.mouseDown()
        check(clickMods.has(.control), "a click while Caps Lock is held is a ⌃-click (\(clickMods.glyphs()))")
        System.resetRecorded()
        _ = key(c.host, .up, caps, dt: 0.05)
        check(!System.recorded.contains { $0.contains("↓\(g(esc))") }, "no Escape after a click (\(System.recorded))")

        begin("M4 decision log")
        model.change { $0.settings.advanced.logDecisions = true }
        let logCount = model.log.count
        _ = key(c.host, .down, caps); _ = key(c.host, .up, caps, dt: 0.05)
        check(model.log.count > logCount, "tap/hold decisions go to the log when asked (H-A3.12)")
        model.change { $0.settings.advanced.logDecisions = false }

        begin("M4 setup check")
        model.change { $0.keyRules.append(AdvancedPresets.capsTapHold(hyper: true)) }
        check(!model.setupProblems.isEmpty, "two rules on Caps Lock are reported (\(model.setupProblems))")
        model.change { $0.keyRules = [] }
        check(model.setupProblems.isEmpty, "and cleared")
        check(!(lastHidutil() ?? "F19").contains("F19"), "no rule: Caps Lock is left alone")

        begin("M4 Hyper from Caps Lock and the F-keys")
        model.change { $0.settings.hyper.source = .capsLock }
        check(lastHidutil()?.contains("Caps Lock → F18") == true, "Hyper from Caps Lock goes through F18 (\(lastHidutil() ?? "none"))")
        check(model.hyperApplied, "mapping shown as active")
        model.change { $0.settings.hyper.secureInputFallback = .control }
        model.secureInputOn = true
        c.host.reload()
        check(lastHidutil()?.contains("Caps Lock → Left Control") == true, "Secure Input on: the fallback modifier (H-A2.30) (\(lastHidutil() ?? "none"))")
        model.secureInputOn = false
        c.host.reload()
        check(lastHidutil()?.contains("Caps Lock → F18") == true, "Secure Input off: Hyper again")
        System.testKeyboards = [pc]
        c.host.checkKeyboards()
        model.change { $0.settings.hyper.skipKeyboards = [.device(pc)] }
        let pcLine = lastHidutil("PC Keyboard")
        check(pcLine != nil && !pcLine!.contains("F18"), "a skipped keyboard keeps its Caps Lock (\(pcLine ?? "none"))")
        model.change { $0.settings.hyper.skipKeyboards = []; $0.settings.hyper.source = .f1 }
        check(lastHidutil()?.contains("F1 → F18") == true, "Hyper from F1 (\(lastHidutil() ?? "none"))")
        model.change { $0.settings.hyper = HyperSettings() }
        System.testKeyboards = []
        c.host.checkKeyboards()

        begin("M4 modes")
        let gid = model.newGroup()
        model.updateGroup(gid) { $0.name = "Window mode"; $0.mode.activation = .switched }
        item("Toggle window mode", .hotkey(Combo(code: f13)), [.mode(gid, .toggle)])
        item("In mode", .hotkey(Combo(code: keyJ)), [.typeText("in mode")], group: gid)
        System.resetRecorded()
        press(c.host, keyJ)
        check(!System.recorded.contains("type in mode"), "mode off: J is left alone")
        press(c.host, f13)
        expect("hud Mode “Window mode” on", "notice when the mode goes on (H-A9.48)")
        expect("panel Mode: Window mode", "state panel shows the mode (H-A11.36)")
        check(model.engineState.modes == [gid], "engine state knows the mode")
        check(model.log.contains { $0.text.contains("Mode “Window mode” on") }, "logged")
        System.resetRecorded()
        press(c.host, keyJ)
        expect("type in mode", "the mode's hotkey works")
        let exit = key(c.host, .down, esc); _ = key(c.host, .up, esc)
        check(!exit.pass, "Escape leaves the mode")
        expect("hud Mode “Window mode” off", "notice when it goes off")
        check(model.engineState.modes.isEmpty, "state cleared")
        check(key(c.host, .down, keyJ).pass, "J types again"); _ = key(c.host, .up, keyJ)

        begin("M4 while-held actions")
        var hold = KeySend([Combo(code: keyB)]); hold.phase = .whileHeld
        item("Hold B", .hotkey(Combo(code: f14)), [.pressKeys(hold), .showHUD(text: "Holding", style: .whileHeld)])
        System.resetRecorded()
        _ = key(c.host, .down, f14)
        expect("post ↓B", "B goes down with the trigger (H-A3.27)")
        expect("hud Holding", "notice while held (H-A5.177)")
        check(!System.recorded.contains("post ↑B"), "and stays down")
        _ = key(c.host, .up, f14)
        expect("post ↑B", "B goes up when the trigger is released")
        expect("hud hidden", "the notice goes")

        begin("M4 key macro")
        item("Macro", .hotkey(Combo(code: f15)), [.keyMacro(KeyMacro([.init(Combo(code: keyA), delayMs: 20), .init(Combo(code: keyB, [.shift]), delayMs: 20)]))])
        System.resetRecorded()
        press(c.host, f15)
        expect("post ↓A ↑A", "first macro key")
        expect("post ↓⇧B ↑⇧B", "second macro key with Shift (H-A5.51)")

        begin("M4 cycle and repeat")
        item("Cycle", .hotkey(Combo(code: f16)), [.typeText("one"), .typeText("two")]) { $0.options.cycle = true }
        System.resetRecorded()
        press(c.host, f16); press(c.host, f16); press(c.host, f16)
        check(System.recorded.filter { $0.hasPrefix("type ") } == ["type one", "type two", "type one"], "each press runs the next action (H-A5.208): \(System.recorded)")
        item("Repeat", .hotkey(Combo(code: f17)), [.repeatLast(.action)])
        System.resetRecorded()
        press(c.host, f17)
        expect("type two", "repeat runs the last item again (H-A1.28)")
        press(c.host, keyK)
        runActions([.repeatLast(.key)])
        expect("post ↓K ↑K", "repeat the last key typed")

        begin("M4 virtual keys and caps word")
        var nav = Remap.key(HIDKey(code: keyH)!, HIDKey(code: 123)!)
        var navIf = RemapCondition(); navIf.virtualKeys = ["Nav"]; nav.condition = navIf
        model.change { $0.virtualKeys = [VirtualKey(name: "Nav")]; $0.remaps = [nav] }
        check(key(c.host, .down, keyH).pass, "virtual key up: H types"); _ = key(c.host, .up, keyH)
        runActions([.virtualKey("Nav", .press)])
        expect("panel Virtual keys down: Nav", "virtual key shown while down (H-A3.18)")
        let navDown = key(c.host, .down, keyH)
        check(navDown.replacement?.first?.key == .code(123) || System.recorded.contains { $0.contains(g(123)) }, "virtual key down: H is ←")
        _ = key(c.host, .up, keyH)
        runActions([.virtualKey("Nav", .release)])
        check(model.engineState.virtualKeys.isEmpty, "released")
        runActions([.capsWord(.on)])
        expect("panel CAPS WORD", "caps word shown (H-A3.23)")
        runActions([.capsWord(.off)])
        check(!model.engineState.capsWord, "caps word off")
        model.change { $0.remaps = []; $0.virtualKeys = [] }

        begin("M4 output overrides")
        model.change { $0.overrides = [OutputOverride(from: Combo(code: keyC, [.command]), to: Combo(code: 9, [.command]))] }
        runActions([.pressKeys(KeySend([Combo(code: keyC, [.command])]))])
        expect("post ↓⌘V ↑⌘V", "an action's ⌘C goes out as ⌘V (H-A2.22)")
        model.change { $0.overrides = [] }
        runActions([.pressKeys(KeySend([Combo(code: keyC, [.command])]))])
        expect("post ↓⌘C ↑⌘C", "no override: as set")

        begin("M4 views lay out")
        var space = AdvancedPresets.spaceFN(layer: gid)
        space.0.layer = nil
        model.change { $0.keyRules = AdvancedPresets.homeRowMods(.cags) + [space.0]; $0.remaps = space.1 }
        let views: [(String, AnyView)] = [
            ("Advanced Keys", AnyView(AdvancedKeysTab(model: model, controller: c))),
            ("Timing", AnyView(TimingTab(model: model))),
            ("Test", AnyView(TestSheet(model: model))),
            ("Rule editor", AnyView(KeyRuleEditor(model: model, controller: c, original: model.doc.keyRules[0], isNew: false, done: {}))),
            ("Remaps", AnyView(RemapsView(model: model, controller: c))),
            ("Settings", AnyView(SettingsView(model: model, controller: c))),
        ]
        for (name, v) in views {
            let h = NSHostingView(rootView: v.frame(width: 900, height: 620))
            h.frame = NSRect(x: 0, y: 0, width: 900, height: 620)
            h.layoutSubtreeIfNeeded()
            check(h.fittingSize.width > 0, "\(name) lays out")
        }
        c.windows.showRemaps()
        expect("window remaps", "Key Remapping window (Advanced Keys and Timing tabs) opens")

        // Clean up for the later sections.
        model.change { d in
            d.keyRules = []; d.remaps = []; d.overrides = []
            d.items.removeAll { !before.contains($0.id) }
            d.groups.removeAll { $0.id == gid }
        }
        StatePanel.shared.update(model)
    }
}
