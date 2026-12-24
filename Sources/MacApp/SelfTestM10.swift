import AppKit
import SwiftUI
import HotkeyCore

/// M10: switchers through the engine host on the fake desktop (hold, step, release, Esc, keys inside, typing, filters,
/// orders, apps, launch list, pointer follow), switchers from actions, the letter switch, the launcher, window hints,
/// Dock badges, dropping files, and the views. Nothing on the Mac switches: the gateway and fake windows record it.
extension SelfTest {
    static func runM10(_ c: AppController) {
        let model = c.model, host = c.host
        guard let fake = c.windowManager.sys as? FakeWindowSystem else { return check(false, "fake window system in use") }
        let sw = c.switcher!
        let globalID = model.doc.groups.first { $0.isGlobal }!.id
        let before = model.doc.items.map(\.id)
        let saved = model.doc.settings.switcher
        fake.reset()
        System.testSwitcherApps = [
            .init(pid: 101, name: "TextEdit", bundleID: "com.apple.TextEdit", hidden: false, path: nil),
            .init(pid: 202, name: "Safari", bundleID: "com.apple.Safari", hidden: false, path: nil),
            .init(pid: 303, name: "Music", bundleID: "com.apple.Music", hidden: false, path: nil),
        ]
        let opt = Mods.leftOption
        func hold(_ m: Mods, _ code: UInt16 = 58) { _ = key(host, .flags, code, m) }
        func letGo(_ code: UInt16 = 58) { _ = key(host, .flags, code, []) }
        func last(_ prefix: String) -> String? { System.recorded.last { $0.hasPrefix(prefix) } }
        func setS(_ body: (inout SwitcherSettings) -> Void) { model.change { body(&$0.settings.switcher) } }
        func run(_ a: SwitcherAction, trigger: TriggerKind? = nil) {
            var it = Item(name: "M10", group: globalID)
            it.triggers = trigger.map { [Trigger($0)] } ?? []
            it.actions = [ActionStep(.switcher(a))]
            c.runner.run(it)
        }

        begin("M10 switcher sessions")
        check(host.engine.switcherOpen == nil, "no switcher open at the start")
        let winSw = SwitcherConfig(name: "Windows", kind: .windows, mods: .bits(.option, .either), key: .code(48))
        setS { $0.switchers = [winSw]; $0.tipShown = false }
        check(model.tapNeeded, "a switcher needs the key listener (H-A1.71)")
        hold(opt)
        var d = key(host, .down, 48, opt)
        check(!d.pass && host.engine.switcherOpen == winSw.id, "⌥Tab opens the switcher and is kept from the app")
        expect("switcher Windows: Notes.txt | Draft.txt | Start Page @Draft.txt", "windows front to back, the second one selected (H-A1.73)")
        check(!key(host, .up, 48, opt).pass, "Tab's release is kept too")
        press(host, 48, opt)
        expect("switcher at Start Page", "Tab again steps")
        letGo()
        expect("win raise Start Page", "letting go of ⌥ switches (H-A1.71)")
        expect("hud Tip:", "the one-time tip (H-A9.88)")
        check(model.doc.settings.switcher.tipShown, "the tip is remembered")
        check(host.engine.switcherOpen == nil, "closed after switching")

        System.resetRecorded()
        hold(opt); press(host, 48, opt); letGo()
        expect("win raise Notes.txt", "a quick ⌥Tab goes back to the previous window")
        check(!System.recorded.contains { $0.hasPrefix("hud Tip") }, "the tip shows once only")
        System.resetRecorded()
        hold(opt); _ = key(host, .down, 48, opt.union(.leftShift))
        check(System.recorded.contains { $0.hasSuffix("@Draft.txt") }, "⇧⌥Tab starts from the end")
        press(host, 53, opt); letGo()
        expect("switcher cancelled", "Esc closes it")
        check(!System.recorded.contains { $0.hasPrefix("win raise") }, "Esc switches to nothing")
        System.resetRecorded()
        hold(opt); press(host, 48, opt)
        expect("@Start Page", "windows by recent use: Notes, Start Page, Draft")
        press(host, 124, opt); press(host, 123, opt); press(host, 123, opt); press(host, 123, opt)
        expect("switcher at Draft.txt", "arrows step both ways and wrap round (H-A1.73)")
        press(host, 36, opt)
        expect("win raise Draft.txt", "Return switches before letting go")
        letGo()

        begin("M10 keys inside the switcher")
        fake.reset()
        hold(opt); press(host, 48, opt)
        press(host, 46, opt)
        expect("win minimise Draft.txt", "M minimises the selected window (H-A5.23)")
        press(host, 46, opt)
        expect("win unminimise Draft.txt", "M again brings it back")
        press(host, 3, opt)
        expect("win full screen on Draft.txt", "F full screen")
        press(host, 13, opt)
        expect("win close Draft.txt", "W closes the window (H-A9.79)")
        expect("switcher now: Notes.txt | Start Page", "the closed window leaves the list")
        press(host, 4, opt)
        expect("win hide app 202", "H hides its app (H-A9.78)")
        press(host, 34, opt)
        expect("hud Safari: 1 windows · /Applications/Safari.app", "I tells about the app")
        press(host, 15, opt)
        expect("reveal Safari.app", "R shows the app in Finder")
        press(host, 12, opt)
        expect("win quit app 202", "Q quits it")
        letGo()
        expect("win raise Notes.txt", "letting go switches to what's left")
        fake.reset()
        System.resetRecorded()
        hold(opt); press(host, 48, opt); press(host, 2, opt)
        expect("win raise Draft.txt", "D switches…")
        expect("win hide app 202", "…and hides the other apps")
        check(!System.recorded.contains("win hide app 101"), "but not the app switched to")
        letGo()
        fake.reset()
        System.resetRecorded()
        hold(opt); press(host, 48, opt); press(host, 37, opt)
        expect("launcher: ", "L opens the launcher (H-A9.78)")
        check(host.engine.switcherOpen == nil, "and closes the switcher")
        letGo()

        begin("M10 type to find")
        fake.reset()
        hold(opt); press(host, 48, opt)
        press(host, 44, opt)
        press(host, 2, opt); press(host, 15, opt)
        expect("switcher filter “dr”: Draft.txt", "/ then letters narrow the list (H-A9.75)")
        press(host, 51, opt)
        expect("switcher filter “d”: Notes.txt | Draft.txt", "Delete takes a letter back")
        press(host, 15, opt)
        press(host, 36, opt)
        expect("win raise Draft.txt", "Return switches to the match")
        letGo()

        begin("M10 filters and orders")
        fake.reset()
        _ = fake.setMinimized(WinRef(id: 2, pid: 101, app: "TextEdit", bundleID: "com.apple.TextEdit", title: "Draft.txt"), true)
        System.resetRecorded()
        hold(opt); press(host, 48, opt)
        expect("switcher Windows: Notes.txt | Start Page | Draft.txt", "minimised windows come last (H-A4.19)")
        press(host, 48, opt); letGo()
        expect("win unminimise Draft.txt", "switching to a minimised window brings it back")
        expect("win raise Draft.txt", "and raises it")
        fake.reset()
        var front = SwitcherConfig(name: "Front", kind: .frontAppWindows, mods: .bits(.option, .either), key: .code(50))
        front.order = .alphabetical
        var appsSw = SwitcherConfig(name: "Apps", kind: .apps, mods: .bits(.control, .either), key: .code(48))
        appsSw.launchList = [AppRef(bundleID: "com.apple.mail", name: "Mail")]
        var others = SwitcherConfig(name: "Others", kind: .windows, mods: Mods.bits(.option, .either).union(.bits(.command, .either)), key: .code(48))
        others.filter.apps = .otherApps; others.cursorFollows = .always
        setS { $0.switchers = [winSw, front, appsSw, others] }
        System.resetRecorded()
        hold(opt); press(host, 50, opt)
        expect("switcher Front: Draft.txt | Notes.txt", "⌥` lists the front app's windows A to Z (H-A1.72, H-A9.76)")
        press(host, 53, opt); letGo()
        System.resetRecorded()
        hold(.leftControl, 59); press(host, 48, .leftControl)
        expect("switcher Apps: ", "⌃Tab: the app switcher (H-A5.21)")
        check(System.recorded.contains { $0.contains("Music") && $0.contains("Mail") && $0.hasPrefix("switcher Apps") }, "running apps and the listed app")
        check(System.recorded.contains { $0.hasPrefix("switcher Apps") && $0.contains("| Mail @") }, "an app that isn't running comes last (H-A5.24)")
        press(host, 123, .leftControl); press(host, 123, .leftControl)
        letGo(59)
        expect("open app com.apple.mail", "choosing it opens it")
        fake.reset()
        System.resetRecorded()
        let om = Mods.leftOption.union(.leftCommand)
        hold(om); press(host, 48, om)
        expect("switcher Others: Start Page", "other apps' windows only (H-A4.19)")
        letGo()
        expect("win raise Start Page", "switched")
        expect("warp 2050,450", "the pointer follows to the window (H-A5.246)")
        System.resetRecorded()
        setS { s in s.switchers[3].cursorFollows = .otherScreen }
        fake.reset()
        fake.pointerAt = CGPoint(x: 2000, y: 400)
        hold(om); press(host, 48, om); letGo()
        check(!System.recorded.contains { $0.hasPrefix("warp") }, "already on that screen: the pointer stays")
        fake.reset()

        begin("M10 switchers from actions")
        System.resetRecorded()
        run(.windows(frontAppOnly: false))
        check(host.engine.switcherOpen != nil, "a hotkey action opens a window switcher (H-A5.22)")
        press(host, 125)
        expect("switcher at Start Page", "the arrows step without a modifier held")
        press(host, 36)
        expect("win raise Start Page", "Return switches")
        fake.reset()
        System.resetRecorded()
        run(.windows(frontAppOnly: true))
        expect("Window switcher: Notes.txt | Draft.txt", "the front app's windows (H-A9.79)")
        press(host, 53)
        check(host.engine.switcherOpen == nil, "Esc closes it")
        System.resetRecorded()
        run(.apps)
        expect("switcher App switcher: ", "an app switcher from an action")
        press(host, 53)
        System.resetRecorded()
        run(.show(front.id))
        expect("switcher Front:", "a switcher from Settings by name")
        press(host, 53)
        System.resetRecorded()
        run(.show(UUID()))
        check(System.recorded.contains { $0.contains("no longer exists") } || model.log.contains { $0.text.contains("no longer exists") }, "a deleted switcher says so")
        System.testHeld = .leftControl
        System.resetRecorded()
        run(.show(winSw.id), trigger: .hotkey(Combo(code: 1, [.control])))
        _ = key(host, .down, 1, .leftControl)
        expect("switcher at", "the hotkey's own key steps while its modifier is held")
        _ = key(host, .up, 1, .leftControl)
        letGo(59)
        expect("win raise", "letting go of the hotkey's modifier switches")
        System.testHeld = []

        begin("M10 empty and no access")
        System.testAccessibility = false
        hold(opt); press(host, 48, opt)
        expect("hud Grabwell Hotkeys needs Accessibility access to list windows.", "without Accessibility it says so (H-A9.79)")
        check(host.engine.switcherOpen == nil, "and doesn't stay open")
        letGo()
        System.testAccessibility = true
        System.testSwitcherApps = [.init(pid: 303, name: "Music", bundleID: "com.apple.Music", hidden: false, path: nil)]
        System.resetRecorded()
        hold(opt); press(host, 50, opt)
        expect("hud No windows available", "nothing to list: “No windows available” (H-A9.79)")
        check(host.engine.switcherOpen == nil, "closed again")
        letGo()
        System.testSwitcherApps = [
            .init(pid: 101, name: "TextEdit", bundleID: "com.apple.TextEdit", hidden: false, path: nil),
            .init(pid: 202, name: "Safari", bundleID: "com.apple.Safari", hidden: false, path: nil),
            .init(pid: 303, name: "Music", bundleID: "com.apple.Music", hidden: false, path: nil),
        ]

        begin("M10 mouse and drops")
        fake.reset()
        hold(opt); press(host, 48, opt)
        sw.drop([URL(fileURLWithPath: "/tmp/notes.txt")], on: 2)
        expect("open /tmp/notes.txt with com.apple.Safari", "files dropped on a tile open with its app (H-A5.245)")
        check(host.engine.switcherOpen == nil, "and the switcher closes")
        letGo()
        System.resetRecorded()
        hold(opt); press(host, 48, opt)
        sw.dragHover(2, true)
        expect("win raise Start Page", "dragging over a tile switches to it (spring-loading)")
        letGo()
        System.resetRecorded()
        hold(opt); press(host, 48, opt)
        expect("@Notes.txt", "the window used before is selected")
        sw.hover(2); sw.click(1)
        expect("win raise Notes.txt", "a click on a tile switches")
        check(host.engine.switcherOpen == nil, "closed")
        letGo()

        begin("M10 letter switch")
        fake.reset()
        setS { $0.letters.enabled = true; $0.letters.trigger = .rightCommand; $0.letters.custom = [] }
        let rc = Mods.rightCommand
        d = key(host, .down, 1, rc)
        check(!d.pass, "Right ⌘ S is kept from the app (H-A1.75)")
        expect("activate Safari", "Right ⌘ S switches to Safari")
        _ = key(host, .up, 1, rc)
        System.resetRecorded()
        press(host, 46, rc)
        expect("activate Music", "Right ⌘ M: Music")
        press(host, 17, rc)
        expect("win hide app 101", "the app already in front hides")
        press(host, 6, rc)
        expect("hud No app has the letter Z", "a letter nobody has says so")
        check(key(host, .down, 1, .leftCommand).pass, "Left ⌘ S still saves")
        _ = key(host, .up, 1, .leftCommand)
        System.resetRecorded()
        press(host, 7, rc.union(.rightOption))
        check(model.doc.settings.switcher.letters.custom.contains { $0.letter == "x" && $0.app.bundleID == "com.apple.TextEdit" }, "Right ⌘ Right ⌥ X gives the front app X (H-A1.76)")
        expect("hud TextEdit is now Right ⌘X", "and says so")
        setS { $0.letters.custom.append(LetterApp("n", AppRef(bundleID: "com.apple.Notes", name: "Notes"))) }
        System.resetRecorded()
        press(host, 45, rc)
        expect("open app com.apple.Notes", "a letter of the user's own opens an app that isn't running")
        check(sw.letters()["s"] == "com.apple.Safari" && sw.letters()["x"] == "com.apple.TextEdit", "letters from names and the user's own")
        setS { $0.letters.enabled = false }
        check(key(host, .down, 1, rc).pass, "off: Right ⌘ S passes")
        _ = key(host, .up, 1, rc)

        begin("M10 launcher and hints")
        fake.reset()
        run(.launcher)
        expect("launcher: TextEdit | Safari | Music | Mail", "running apps then the listed ones (H-A5.24)")
        System.resetRecorded()
        Launcher.shared.pick(query: "saf")
        expect("activate Safari", "typing and Return switches to a running app")
        Launcher.shared.pick(query: "mai")
        expect("open app com.apple.mail", "or opens one that isn't running")
        check(Launcher.filtered(Launcher.shared.state.apps, "s").first?.ref.name == "Safari", "names starting with the text come first")
        System.resetRecorded()
        run(.hints)
        expect("hints: a Notes.txt, s Draft.txt, d Start Page", "a letter over every window (H-A5.25)")
        check(host.engine.capturingKeys, "keys go to the hints")
        d = key(host, .down, 1)
        check(!d.pass, "the letter is kept from the app")
        _ = key(host, .up, 1)
        expect("win raise Draft.txt", "pressing it switches to that window")
        check(!host.engine.capturingKeys, "and the keyboard is back")
        System.resetRecorded()
        run(.hints)
        press(host, 53)
        expect("hints closed", "Esc closes the hints")
        check(!host.engine.capturingKeys, "keys free again")

        begin("M10 Dock badges")
        let sid = model.newItem(in: globalID)
        model.updateItem(sid) { $0.name = "Safari"; $0.triggers = [Trigger(.hotkey(Combo(code: 1, [.control, .option])))]
            $0.actions = [ActionStep(.openApp(AppRef(bundleID: "com.apple.Safari", name: "Safari"), OpenAppOptions()))] }
        sw.dockFlags(.leftControl)
        check(!sw.dockBadgesShown, "off by default")
        setS { $0.dockBadges = true }
        sw.dockFlags(.leftControl)
        expect("dock badges: Safari ⌃⌥S", "holding ⌃ shows our shortcuts over Dock icons (H-A9.22)")
        sw.dockFlags([.leftControl, .leftShift])
        expect("dock badges hidden", "another modifier hides them")
        sw.dockFlags(.leftControl); System.resetRecorded()
        sw.dockFlags([])
        expect("dock badges hidden", "letting go hides them")

        begin("M10 views")
        let state = SwitcherViewState()
        state.all = sw.gather(winSw); state.list = state.all; state.index = 1
        var thumbsCfg = winSw; thumbsCfg.style = .thumbnails; thumbsCfg.preview = true
        var titlesCfg = winSw; titlesCfg.style = .titles
        let actions: [SwitcherAction] = ActionCatalog.all.compactMap { if case .switcher(let a) = $0.blank { return a }; return nil } + [.show(winSw.id)]
        let lstate = LauncherState(); lstate.apps = Launcher.apps(c)
        func sv(_ cfg: SwitcherConfig, filtering: Bool = false) -> AnyView {
            let s = SwitcherViewState(); s.config = cfg; s.all = state.all; s.list = state.list; s.index = 1; s.filtering = filtering; s.text = filtering ? "no" : ""
            return AnyView(SwitcherView(state: s, controller: sw, screenWidth: 1440))
        }
        let views: [(String, AnyView)] = [
            ("Switcher settings", AnyView(SwitcherSettingsTab(model: model, controller: c))),
            ("Switcher config", AnyView(Form { SwitcherConfigFields(model: model, controller: c, id: winSw.id) })),
            ("Switcher action fields", AnyView(Form { ForEach(Array(actions.enumerated()), id: \.offset) { _, a in SwitcherActionFields(model: model, action: a) { _ in } } })),
            ("Switcher icons", sv(winSw)),
            ("Switcher pictures", sv(thumbsCfg)),
            ("Switcher titles", sv(titlesCfg, filtering: true)),
            ("Launcher", AnyView(LauncherView(state: lstate, launcher: Launcher.shared))),
            ("Badges", AnyView(BadgeLayer(badges: [("A", CGPoint(x: 100, y: 100))], big: true))),
        ]
        for (name, view) in views {
            let h = NSHostingView(rootView: view.frame(width: 700, height: 600))
            h.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
            h.layoutSubtreeIfNeeded()
            check(h.fittingSize.width > 0, "\(name) lays out")
        }
        check(ActionCatalog.all.filter { $0.category == "Switchers" }.count == 6, "the switcher actions are in the catalogue")
        check(actions.allSatisfy { a in ActionCatalog.all.contains { $0.name == SwitcherTitles.catalogName(a) } }, "every switcher action has its catalogue title")

        // Clean up for the later sections.
        host.engineCall { e, _ in e.closeSwitcher(); e.capturingKeys = false; return [] }
        sw.close(); sw.hideDockBadges()
        model.change { d in
            d.items.removeAll { !before.contains($0.id) }
            d.settings.switcher = saved
        }
        System.testSwitcherApps = []
        System.testHeld = []
        fake.reset()
        model.selectedGroup = nil
    }
}
