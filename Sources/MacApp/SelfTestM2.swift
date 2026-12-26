import AppKit
import HotkeyCore

/// M2: every action family through the runner, with the recording gateway.
extension SelfTest {
    static func runM2(_ c: AppController) {
        let model = c.model
        func runActions(_ actions: [Action], name: String = "M2 test") {
            let id = model.newItem()
            model.updateItem(id) { $0.name = name; $0.actions = actions.map { ActionStep($0) } }
            System.resetRecorded()
            c.runner.run(model.item(id)!, tryNow: true)
            model.delete([id])
        }
        func failed(_ text: String) -> Bool { model.log.suffix(5).contains { $0.kind == .failed && $0.text.contains(text) } }

        begin("M2 apps")
        runActions([.appCommand(.front, .hide), .switchApp(.previous), .appCommand(.underPointer, .quit)])
        expect("app hide the front app", "hide front app")
        expect("switch previous", "previous app")
        expect("app quit the app under the pointer", "quit under pointer")
        runActions([.openApp(AppRef(bundleID: "", name: ""), OpenAppOptions())], name: "No app")
        check(failed("No app chosen"), "empty app refused")
        var o = OpenAppOptions(); o.newInstance = true; o.hidden = true; o.arguments = ["-x"]
        runActions([.openApp(AppRef(bundleID: "com.apple.TextEdit", name: "TextEdit"), o)])
        expect("launch TextEdit.app new hidden -x", "launch options passed")

        begin("M2 files and web")
        runActions([.openFile("~/Documents", with: AppRef(bundleID: "com.apple.TextEdit", name: "TextEdit")), .openURL("https://example.com/{clipboard}", with: nil, background: true)])
        expect("with com.apple.TextEdit", "open with a chosen app")
        System.testClipboard = "a b"
        runActions([.openURL("https://example.com/?q={clipboard}", with: nil, background: true)])
        expect("open https://example.com/?q=a%20b background", "URL token encoded, opened in background")
        System.testSelection = "hello world"
        runActions([.webSearch(WebSearches.engines[0].template)])
        expect("copy selection", "selection copied")
        expect("open https://www.google.com/search?q=hello%20world", "searched the selection")
        System.testSelection = nil; System.testClipboard = "from clip"
        runActions([.webSearch(WebSearches.engines[1].template)])
        expect("duckduckgo.com/?q=from%20clip", "falls back to the clipboard")
        System.testClipboard = nil
        runActions([.webSearch(WebSearches.engines[0].template)], name: "Nothing to search")
        check(failed("Nothing to search for"), "empty query explained")
        runActions([.openSettingsPane("com.apple.Keyboard-Settings.extension"), .setDefaultBrowser(AppRef(bundleID: "org.mozilla.firefox", name: "Firefox"))])
        expect("open x-apple.systempreferences:com.apple.Keyboard-Settings.extension", "settings pane")
        expect("default browser org.mozilla.firefox", "default browser")

        begin("M2 menus and services")
        runActions([.menuItem(path: MenuPath.parse("File ▸ New Window"), app: nil), .contextMenu])
        expect("menu File > New Window", "menu path parsed and chosen")
        expect("right click", "context menu")
        System.testSelection = "note text"
        runActions([.runService("Make New Sticky Note")])
        expect("service Make New Sticky Note", "service run")

        begin("M2 keys and text")
        var ks = KeySend([Combo(code: 0, [.command]), Combo(code: 8, [.command])]); ks.toApp = AppRef(bundleID: "com.apple.TextEdit", name: "TextEdit")
        runActions([.pressKeys(ks)])
        expect("post to 0 ↓⌘A ↑⌘A ↓⌘C ↑⌘C", "key series sent to a chosen app")
        runActions([.pressKeys(KeySend([Combo(code: 0), .blank]))])
        expect("post ↓A ↑A", "a plain \"a\" can be pressed; an unset slot is skipped")
        runActions([.pressKeys(KeySend([.blank]))], name: "No keys")
        check(failed("No keys chosen"), "only unset slots: nothing is pressed")
        runActions([.modifierKeys([.leftShift], .down), .modifierKeys([.leftShift], .up)])
        expect("post ↓⇧⇧", "shift held"); expect("post ↑⇧", "shift released")
        System.testClipboard = "clip"
        runActions([.typeText("x {clipboard}"), .pasteText("p {clipboard}"), .command(.undo)])
        expect("type x clip", "typed with token"); expect("paste p clip", "pasted"); expect("post ↓⌘Z ↑⌘Z", "undo command")
        System.testSymbolic = [:]
        runActions([.macShortcut(32), .system(.spaceRight)])
        expect("post ↓⌃↑ ↑⌃↑", "Mission Control with default keys")
        expect("post ↓⌃→ ↑⌃→", "space right with default keys")
        System.testSymbolic = ["32": ["enabled": false]]
        runActions([.macShortcut(32)], name: "MC off")
        check(failed("turned off"), "a switched-off macOS shortcut is explained")
        System.testSymbolic = [:]
        runActions([.desktop(2)], name: "Desktop 2")
        check(failed("off by default"), "Desktop 2 needs turning on first")
        System.testSymbolic = ["119": ["enabled": true, "value": ["parameters": [50, 19, 262144]]]]
        runActions([.desktop(2)])
        expect("post ↓⌃2 ↑⌃2", "Desktop 2 with the user's keys")
        System.testSymbolic = [:]

        begin("M2 Secure Input refusal")
        System.testSecureInput = "1Password"
        runActions([.typeText("secret")], name: "Typing")
        check(failed("Secure Input is on in 1Password"), "typing refused under Secure Input")
        check(!System.recorded.contains { $0.hasPrefix("type ") }, "nothing typed")
        System.testSecureInput = nil

        begin("M2 scripts")
        System.testRunOutput = "result text"
        var sr = ScriptRun("echo {clipboard}"); sr.output = .copy
        System.testClipboard = "it's"
        runActions([.runShell(sr)])
        expect("-lc echo 'it'\\''s'", "shell token quoted")
        check(System.testClipboard == "result text", "output copied")
        System.testRunStatus = 3
        runActions([.runShell(ScriptRun("false")), .showHUD(text: "after", style: .normal)], name: "Failing script")
        check(failed("status 3"), "script failure logged")
        check(!System.recorded.contains("hud after"), "steps after a failure skipped")
        System.testRunStatus = 0
        var bg = ScriptRun("sleep 5"); bg.wait = false
        runActions([.runShell(bg), .showHUD(text: "next", style: .normal)])
        expect("hud next", "background script doesn't hold up the list")
        runActions([.appleScript(ScriptRun("beep")), .javaScript(ScriptRun("1+1")), .runShortcut(name: "My Shortcut", input: ""), .automator("~/x.workflow")])
        expect("applescript beep", "AppleScript"); expect("osascript -l JavaScript -e 1+1", "JavaScript")
        expect("run /usr/bin/shortcuts run My Shortcut", "Shortcut"); expect("run /usr/bin/automator", "Automator")
        System.testRunOutput = ""

        begin("M2 system")
        runActions([.system(.volumeUpSmall), .system(.mute), .system(.keyboardLightToggle)])
        expect("media ⌥⇧Volume Up down", "small volume step with ⌥⇧")
        expect("media Mute down", "mute"); expect("media Keyboard Light On/Off down", "keyboard light")
        System.testAnswer = 1
        runActions([.system(.restart)])
        check(!System.recorded.contains { $0.contains("aevtrrst") }, "restart cancelled")
        System.testAnswer = 0
        runActions([.system(.restart), .system(.sleep), .system(.notificationCenter), .system(.lockScreen)])
        expect("aevtrrst", "restart asked, then sent"); expect("pmset sleepnow", "sleep")
        expect("menu extra com.apple.menuextra.clock", "Notification Centre via the clock")
        expect("post ↓⌃⌘Q ↑⌃⌘Q", "lock screen")
        runActions([.system(.colorPicker)])
        check(System.testClipboard == "#FF8800", "colour copied"); expect("hud Copied #FF8800", "colour shown")
        runActions([.system(.keyboardCleaner)])
        check(c.host.swallowAll, "keyboard cleaner swallows keys")
        check(c.host.handle(KeyEvent(.down, .code(0), time: 1)).pass == true, "engine itself untouched")
        c.host.swallowAll = false
        runActions([.setVolume(30), .audioDevice(AudioChoice(.output, "Test Speakers")), .audioDevice(AudioChoice(.toggleMicMute)),
                    .music(.next), .inputSource(""), .wifi(.toggle)])
        expect("set volume output volume 30", "set volume"); expect("audio output Test Speakers", "output device")
        expect("hud Microphone muted", "mic mute"); expect("tell application \"Music\" to next track", "music")
        expect("input source next", "input source"); expect("wifi toggle", "wifi")
        runActions([.keepAwake(minutes: 0)]); expect("keep awake 0", "keep awake on")
        runActions([.keepAwake(minutes: 0)]); expect("keep awake off", "keep awake off again")

        begin("M2 feedback")
        System.testSelection = "read me"
        runActions([.showHUD(text: "Big", style: .large), .notify(title: "T", text: "x", subtitle: "s", sound: true), .playSound("Glass"), .speak("{selection}")])
        expect("large Big", "large type"); expect("notify T", "notification"); expect("sound Glass", "sound"); expect("speak read me", "speak selection")
        System.testSelection = nil

        begin("M2 control")
        runActions([.hotkeysOnOff(.pause, seconds: 5)])
        expect("hud Hotkeys paused for 5 s", "timed pause shown")
        check(model.doc.settings.hotkeysEnabled, "back on after the pause (immediate in tests)")
        let gid = model.newGroup()
        runActions([.setEnabled(target: gid, group: true, .toggle)])
        check(model.doc.group(gid)?.enabled == false, "group switched off by an action")
        model.updateGroup(gid) { $0.enabled = true }
        let callee = model.newItem()
        model.updateItem(callee) { $0.name = "Callee"; $0.actions = [ActionStep(.showHUD(text: "called", style: .normal))]; $0.triggers = [.hotkey(Combo(code: 105, [.command]))] }
        runActions([.runItem(callee)])
        expect("hud called", "ran another hotkey")
        runActions([.fireShortcut(Combo(code: 105, [.command]))])
        expect("hud called", "ran the owner of a shortcut")
        model.delete([callee])
        runActions([.reloadSettings])
        check(model.log.contains { $0.text.contains("reloaded") }, "settings reloaded")

        begin("M2 drag in, favourites, examples")
        if case .openApp(let a, _) = DropAction.action(for: URL(fileURLWithPath: "/System/Applications/Calculator.app")) { check(a.bundleID == "com.apple.calculator", "dropped app becomes Open App") }
        else { check(false, "dropped app becomes Open App") }
        if case .runShell = DropAction.action(for: URL(fileURLWithPath: "/tmp/x.sh")) { check(true, "") } else { check(false, "dropped script runs") }
        if case .openFile = DropAction.action(for: URL(fileURLWithPath: "/tmp/x.pdf")) { check(true, "") } else { check(false, "dropped file opens") }
        model.change { $0.favourites.append(FavouriteAction(name: "Fav", action: .system(.mute))) }
        model.saveNow()
        check((try? model.store.load())?.favourites.first?.name == "Fav", "favourite saved")
        let before = model.doc.items.count
        ExampleInserter.insert(Examples.starters, into: model, enabled: false)
        check(model.doc.items.count == before + Examples.starters.count, "starter set inserted")
        let exGroup = model.doc.groups.first { $0.name == "Examples" }
        check(exGroup != nil && model.doc.items(in: exGroup!.id).allSatisfy { !$0.enabled }, "starters arrive switched off")
        check(ActionCatalog.all.allSatisfy { ActionTitles.title($0.blank).0 == $0.name || $0.name.hasPrefix("Hide") || $0.name.hasPrefix("Next Window") }, "every catalogue entry has a title")
    }
}
