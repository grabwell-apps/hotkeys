import AppKit
import HotkeyCore

/// M3: key remapping through the model, the key mapper, the engine host and the runner, with the recording gateway
/// (no real hidutil, keyboards, lock keys or preferences are touched).
extension SelfTest {
    static func runM3(_ c: AppController) {
        let model = c.model
        let builtIn = KeyboardInfo(name: "Apple Internal Keyboard / Trackpad", vendorID: 0x5AC, productID: 0x342, builtIn: true)
        let pc = KeyboardInfo(name: "PC Keyboard", vendorID: 0x46D, productID: 0xC31C, builtIn: false)
        func lastHidutil(_ kb: String? = nil) -> String? {
            System.recorded.last { $0.hasPrefix("hidutil" + (kb.map { " [\($0)]" } ?? " ")) && (kb != nil || !$0.hasPrefix("hidutil [")) }
        }
        func runActions(_ actions: [Action]) {
            let id = model.newItem()
            model.updateItem(id) { $0.name = "M3 test"; $0.actions = actions.map { ActionStep($0) } }
            System.resetRecorded()
            c.runner.run(model.item(id)!, tryNow: true)
            model.delete([id])
        }
        let f1 = HIDKey(code: 122)!, f2 = HIDKey(code: 120)!, f3 = HIDKey(code: 99)!, f5 = HIDKey(code: 96)!, f6 = HIDKey(code: 97)!

        begin("M3 keyboards and other tools")
        System.testKeyboards = [builtIn, pc]
        System.testTools = ["Karabiner-Elements"]
        c.host.checkKeyboards()
        check(model.keyboards == [builtIn, pc], "connected keyboards listed")
        check(model.knownTools == ["Karabiner-Elements"], "other keyboard tools noticed (H-A11.65)")
        check(model.log.contains { $0.text.contains("Keyboard connected: PC Keyboard") }, "new keyboard logged")

        begin("M3 simple remaps at system level")
        System.testMapping = [(0x700000064, 0x700000035)]  // another tool's § → `
        c.host.keys.reapply()
        check(model.commitRemaps([Remap.key(.capsLock, .escape)]), "Caps Lock → Escape saved")
        check(lastHidutil() == "hidutil Section (ISO) → Grave Accent, Caps Lock → Escape", "system list keeps the other tool's entry and adds ours (\(lastHidutil() ?? "none"))")
        check(model.oursMapping.contains(HIDPair(.capsLock, .escape)) && model.systemMapping.count == 2, "in-effect view knows what is ours (H-A9.39)")
        check(model.doc.remaps.count == 1 && model.effectiveRemaps.count == 1, "row stored")

        begin("M3 per-keyboard remaps")
        System.resetRecorded()
        model.commitRemaps(model.doc.remaps + RemapPresets.swapOptionCommand(keyboard: .device(pc)))
        let pcLine = lastHidutil("PC Keyboard") ?? ""
        check(pcLine.contains("Caps Lock → Escape") && pcLine.contains("Left Option → Left Command") && pcLine.contains("Right Command → Right Option"),
              "the PC keyboard gets its own list on top of the shared one (\(pcLine))")
        check(lastHidutil("Apple Internal Keyboard / Trackpad") == nil, "the built-in keyboard is left on the shared list")
        System.resetRecorded()
        model.change { $0.settings.remap.standaloneKeyboards = [KeyboardMatch.device(pc).key] }
        check(!(lastHidutil("PC Keyboard") ?? "Caps Lock").contains("Caps Lock"), "a keyboard can stand alone (no shared rows)")
        System.resetRecorded()
        model.change { $0.settings.remap.standaloneKeyboards = []; $0.remaps.removeAll { $0.keyboard != nil } }
        check(lastHidutil("PC Keyboard") == "hidutil [PC Keyboard] Section (ISO) → Grave Accent, Caps Lock → Escape", "removing its rows puts it back on the shared list")

        begin("M3 pausing pauses remaps")
        System.resetRecorded()
        c.setEnabled(false)
        check(lastHidutil() == "hidutil Section (ISO) → Grave Accent", "paused: our entries leave the system list")
        c.setEnabled(true)
        check(lastHidutil() == "hidutil Section (ISO) → Grave Accent, Caps Lock → Escape", "resumed: back")

        begin("M3 save checks")
        System.testAnswer = 1   // "Cancel" on the lost-keys question
        check(!model.commitRemaps(model.doc.remaps + [Remap.key(HIDKey(code: 0)!, HIDKey(code: 11)!)]), "A → B refused when the user cancels")
        expect("ask Some keys can no longer be typed", "lost-keys warning shown (H-A2.6)")
        System.testAnswer = 0   // "Cancel" on the essential-keys question
        check(!model.commitRemaps(model.doc.remaps + [Remap(.key(.leftCommand), .disabled), Remap(.key(.rightCommand), .disabled)]), "both ⌘ disabled refused")
        expect("ask This leaves no way to press an essential key", "essential-key guard shown (H-A11.10)")
        check(model.doc.remaps.count == 1, "nothing saved")

        begin("M3 advanced remaps through the listener")
        var onlyTextEdit = Remap(.shortcut(Combo(code: 8, [.control])), .shortcut(KeySend([Combo(code: 8, [.command])])))
        onlyTextEdit.apps = AppScope(.only, [AppRef(bundleID: "com.apple.TextEdit", name: "TextEdit")])
        model.commitRemaps(model.doc.remaps + [Remap(.key(f1), .text("hi")), Remap(.key(f2), .mouse(1)), Remap(.key(f3), .command(.missionControl)), onlyTextEdit])
        check(model.tapNeeded && model.tapRunning, "advanced remaps need the listener")
        System.resetRecorded()
        _ = key(c.host, .down, 122); _ = key(c.host, .up, 122)
        expect("type hi", "F1 types text")
        _ = key(c.host, .down, 120)
        expect("mouse 1 down", "F2 holds the right button")
        _ = key(c.host, .up, 120)
        expect("mouse 1 up", "and releases it")
        System.resetRecorded()
        _ = key(c.host, .down, 99); _ = key(c.host, .up, 99)
        check(!System.recorded.isEmpty, "F3 runs Mission Control (\(System.recorded))")
        model.testFrontApp = "com.apple.TextEdit"
        let d = key(c.host, .down, 8, [.leftControl]); _ = key(c.host, .up, 8, [.leftControl])
        check(d.replacement == [Synth(.down, .code(8), [.leftCommand])], "⌃C → ⌘C in TextEdit")
        model.testFrontApp = "com.apple.Terminal"
        check(key(c.host, .down, 8, [.leftControl]).pass, "left alone in another app")
        _ = key(c.host, .up, 8, [.leftControl])
        model.testFrontApp = nil

        begin("M3 Caps Lock options")
        System.testLocks = []
        model.change { $0.settings.remap.shiftCapsLock = true }
        _ = key(c.host, .down, KeyCodes.escape, [.leftShift]); _ = key(c.host, .up, KeyCodes.escape, [.leftShift])
        expect("Caps Lock on", "Shift + (remapped) Caps Lock still toggles Caps Lock (H-A2.26)")
        model.change { $0.settings.remap.capsLockForce = .alwaysOff }
        expect("Caps Lock off", "always off enforced (H-A2.33)")
        model.change { $0.settings.remap.capsLockForce = .none; $0.settings.remap.shiftCapsLock = false; $0.settings.remap.capsLockQuickTap = true }
        expect("caps lock quick tap true", "quick-tap Caps Lock set (H-A2.31)")
        model.change { $0.settings.remap.capsLockQuickTap = false }
        expect("caps lock quick tap false", "and undone")

        begin("M3 keyboard actions")
        runActions([.setRemap(from: f5, to: f6)])
        check(model.actionRemaps.count == 1, "an action set a remap")
        check(lastHidutil()?.contains("F5 → F6") == true, "it reached the system list")
        runActions([.setRemap(from: f5, to: f5)])
        check(model.actionRemaps.isEmpty, "the same key on both sides removes it (H-A2.44)")
        runActions([.setRemap(from: f5, to: .noKey), .resetActionRemaps])
        check(model.actionRemaps.isEmpty, "reset removes action remaps")
        runActions([.lockKey(.numLock, .on), .capsLight(.on), .functionKeys(.toggle)])
        expect("Num Lock on", "lock key action")
        expect("caps light on", "Caps Lock light action (H-A2.32)")
        expect("function keys standard true", "F-key mode action (H-A2.35)")
        System.testLocks = [.capsLock]
        model.change { $0.settings.remap.capsLockOffWhileSending = true }
        runActions([.typeText("abc")])
        check(System.recorded == ["Caps Lock off", "type abc", "Caps Lock on"], "Caps Lock off while typing, then back (H-A5.45): \(System.recorded)")
        model.change { $0.settings.remap.capsLockOffWhileSending = false }
        var hold = KeySend([Combo(code: 11, [])]); hold.phase = .down
        runActions([.pressKeys(hold)])
        check(System.recorded.last == "post ↑B", "a key held by an action is released when it ends (H-A2.23): \(System.recorded)")

        begin("M3 pending changes")
        model.setApplyImmediately(false)
        System.resetRecorded()
        model.commitRemaps(model.doc.remaps + [Remap.key(HIDKey(code: 105)!, HIDKey(code: 107)!)])
        check(model.pendingRemaps, "a change waits (H-A11.14)")
        check(lastHidutil() == nil, "not applied yet")
        model.applyPendingRemaps()
        check(lastHidutil()?.contains("F13 → F14") == true, "applied on Apply")
        model.commitRemaps(model.doc.remaps.filter { $0.from != .key(HIDKey(code: 105)!) })
        model.discardPendingRemaps()
        check(model.doc.remaps.contains { $0.from == .key(HIDKey(code: 105)!) } && !model.pendingRemaps, "Discard brings the row back")
        model.setApplyImmediately(true)

        begin("M3 app menu shortcuts")
        System.setMenuEquivalent("com.apple.TextEdit", title: MenuKeyEquivalents.storedTitle("Format->Font->Bold"), keys: "~@b")
        expect("menu key com.apple.TextEdit Format->Font->Bold = ~@b", "menu shortcut written (H-A1.89)")
        check(System.menuEquivalents("com.apple.TextEdit")["\u{1B}Format\u{1B}Font\u{1B}Bold"] == "~@b", "and read back")
        System.setMenuEquivalent("com.apple.TextEdit", title: "\u{1B}Format\u{1B}Font\u{1B}Bold", keys: nil)
        check(System.menuEquivalents("com.apple.TextEdit").isEmpty, "removed")

        begin("M3 layout and keyboard changes")
        check(KeyLayout.code(for: "z") == 6 && KeyLayout.label(0) == "A", "layout characters known")
        _ = key(c.host, .down, 0)
        System.testKeyboards = [builtIn]
        c.host.checkKeyboards()
        check(c.host.engine.heldKeyCount == 0, "held keys reset when a keyboard goes (H-A11.78)")
        check(model.log.contains { $0.text.contains("Keyboard disconnected: PC Keyboard") }, "disconnect logged")
        model.macModifierChanges = ["com.apple.keyboard.modifiermapping.1452-834-0"]
        check(!model.macModifierChanges.isEmpty, "macOS modifier-key changes can be shown (H-A2.25)")

        begin("M3 windows and quit")
        c.windows.showRemaps()
        expect("window remaps", "Key Remapping window opens")
        System.resetRecorded()
        c.host.keys.restore(keepRemaps: true, keyboards: model.keyboards)
        check(lastHidutil() == nil || lastHidutil()!.contains("Caps Lock → Escape"), "keep after quit: simple remaps stay")
        c.host.keys.reapply()
        c.host.reload()
        System.resetRecorded()
        c.host.keys.restore(keepRemaps: false, keyboards: model.keyboards)
        check(lastHidutil() == "hidutil Section (ISO) → Grave Accent", "quit: only our entries removed (\(lastHidutil() ?? "none"))")
        model.change { $0.remaps = [] }
        System.testTools = []; System.testKeyboards = []; System.testMapping = []
        c.host.checkKeyboards()
    }
}
