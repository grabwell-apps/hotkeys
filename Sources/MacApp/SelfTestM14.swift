import AppKit
import SwiftUI
import HotkeyCore

/// M14: keyboard clicking with made-up elements: hints and the kinds of click, scroll mode, the search palette, the
/// preset hotkeys and the views. Clicks, scrolls and pointer moves are only recorded.
extension SelfTest {
    static func runM14(_ c: AppController) {
        let model = c.model, host = c.host
        let kc = c.keyClick!
        guard let fake = kc.source as? FakeClickSource else { return check(false, "fake element source in use") }
        let before = model.doc.items.map(\.id), groupsBefore = model.doc.groups.map(\.id)
        let saved = model.doc.settings.keyClick
        let globalID = model.doc.groups.first { $0.isGlobal }!.id
        func setK(_ body: (inout KeyClickSettings) -> Void) { model.change { body(&$0.settings.keyClick) } }
        func run(_ m: KeyClickMode) { var it = Item(name: "M14", group: globalID); it.actions = [ActionStep(.keyClick(m))]; c.runner.run(it) }
        func type(_ code: UInt16, _ chars: String?, _ mods: Mods = []) {
            t += 0.02
            _ = host.handle(KeyEvent(.down, .code(code), flags: mods.cgFlags, time: t, chars: chars))
            t += 0.02
            _ = host.handle(KeyEvent(.up, .code(code), flags: mods.cgFlags, time: t, chars: chars))
        }
        func hold(_ m: Mods, _ code: UInt16) { _ = key(host, .flags, code, m) }
        func letGo(_ code: UInt16) { _ = key(host, .flags, code, []) }
        // Letter key codes on a US keyboard.
        let codes: [Character: UInt16] = ["a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
                                          "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40,
                                          "n": 45, "m": 46]
        func typeLabel(_ s: String, _ mods: Mods = []) { for ch in s { type(codes[ch] ?? 0, String(ch), mods) } }

        var window = (0..<30).map { ClickTarget(id: $0, role: .button, title: "Button \($0)", frame: CGRect(x: 20 + $0 * 30, y: 100, width: 24, height: 20)) }
        window[5].title = "Save As…"; window[6] = ClickTarget(id: 6, role: .link, title: "Saved items", frame: CGRect(x: 200, y: 300, width: 80, height: 16))
        window[7].isDefault = true; window[7].title = "OK"
        fake.items = window + [
            ClickTarget(id: 100, role: .menu, title: "File", frame: CGRect(x: 60, y: 0, width: 30, height: 24), place: .menuBar),
            ClickTarget(id: 101, role: .menu, title: "Wi-Fi", frame: CGRect(x: 1300, y: 0, width: 24, height: 24), place: .menuExtra),
            ClickTarget(id: 102, role: .button, title: "Close", frame: CGRect(x: 1200, y: 60, width: 16, height: 16), place: .notification),
        ]
        fake.areas = [CGRect(x: 900, y: 100, width: 200, height: 300), CGRect(x: 0, y: 100, width: 800, height: 600)]
        fake.menuItems = [ClickTarget(id: 200, role: .menu, title: "Export…", frame: .zero, place: .menus, path: "File ▸ Export…")]
        fake.windowItems = [ClickTarget(id: 300, role: .window, title: "Safari — Start Page", frame: CGRect(x: 0, y: 0, width: 800, height: 600), place: .windows)]
        fake.appItems = [ClickTarget(id: 400, role: .app, title: "Music", frame: .zero, place: .apps)]
        let labels = HintLabels.make(33, chars: saved.hintChars)
        func centre(_ i: Int) -> String { let p = window[i].centre; return "\(Int(p.x)),\(Int(p.y))" }

        begin("M14 hints")
        System.resetRecorded()
        run(.hints)
        check(kc.mode == .hints && host.engine.observingKeys, "hints show and every key comes to them (H-A5.172)")
        check(System.recorded.contains { $0.hasPrefix("hint labels: \(labels[0]) Button 0") }, "labels go out home row first")
        check(kc.hints?.targets.count == 33, "the window, the menu bar, a menu extra and a notification all get hints")
        typeLabel(labels[0])
        expect("click Left ×1 \(centre(0))", "typing a label clicks the element")
        check(kc.mode == .off && !host.engine.observingKeys, "and hint mode ends")
        System.resetRecorded()
        run(.hints)
        hold(.leftShift, 56)
        typeLabel(labels[29], .leftShift)
        letGo(56)
        expect("click Right ×1 \(centre(29))", "⇧ with the last letter right-clicks, a two-letter label (H-A5.173)")
        run(.hints)
        hold(.leftCommand, 55); typeLabel(labels[2], .leftCommand); letGo(55)
        expect("click Left ×2 \(centre(2))", "⌘ double-clicks")
        run(.hints)
        hold(.leftOption, 58); typeLabel(labels[3], .leftOption); letGo(58)
        expect("pointer to \(centre(3))", "⌥ only moves the pointer, which stays there (H-A5.248)")
        System.resetRecorded()
        run(.hints)
        type(49, " ")
        check(kc.hints?.rotation == 1, "Space turns overlapping hints")
        type(42, "\\")
        expect("beep", "a key that matches nothing beeps")
        type(36, "\r")
        expect("click Left ×1 \(centre(7))", "Return presses the default button")
        System.resetRecorded()
        run(.hints)
        type(53, nil)
        check(kc.mode == .off && !System.recorded.contains { $0.hasPrefix("click") }, "Esc leaves without clicking")
        setK { $0.includeMenuBar = false; $0.includeMenuExtras = false; $0.includeNotifications = false }
        run(.hints)
        check(kc.hints?.targets.count == 30, "menu bar, extras and notifications can be left out")
        type(53, nil)
        setK { $0.includeMenuBar = true; $0.includeMenuExtras = true; $0.includeNotifications = true }
        setK { $0.usKeyPositions = true }
        System.resetRecorded()
        run(.hints)
        type(0, "ф")
        expect("click Left ×1 \(centre(0))", "letters by key position: a Cyrillic key in the A position picks “a” (H-A11.66)")
        setK { $0.usKeyPositions = false; $0.hintChars = "jkl" }
        run(.hints)
        check(kc.hints?.labels.first == "jj" && kc.hints?.targets.count == 9, "own hint letters; three letters label nine elements (H-A5.174)")
        type(53, nil)
        setK { $0.hintChars = saved.hintChars }
        let keep = fake.items
        fake.items = []
        run(.hints)
        check(model.log.last?.text.contains("Nothing clickable") == true && kc.mode == .off, "nothing clickable: it says so")
        fake.items = keep

        begin("M14 scroll mode")
        System.testPointer = CGPoint(x: 10, y: 10)
        System.resetRecorded()
        run(.scroll)
        expect("scroll area 0,100 800×600", "the biggest area first, outlined (H-A5.175)")
        expect("warp 400,400", "the pointer goes to it")
        type(38, "j")
        expect("scroll points -60 0", "j scrolls down a step")
        type(32, "u")
        expect("scroll points 300 0", "u half a page up")
        type(48, "\t")
        expect("scroll area 900,100 200×300", "Tab: the next area")
        setK { $0.reverseScroll = true }
        run(.scroll)
        System.resetRecorded()
        type(38, "j")
        expect("scroll points 60 0", "reversed")
        type(53, nil)
        expect("warp 10,10", "the pointer goes back where it was")
        check(kc.mode == .off, "Esc ends scroll mode")
        setK { $0.reverseScroll = false }

        begin("M14 search to click")
        System.resetRecorded()
        run(.search)
        expect("search to click: 36 items", "elements, menus, windows and apps in one list (H-A9.84)")
        kc.search.query = "save"; kc.filterSearch()
        check(kc.search.hits.map(\.title) == ["Save As…", "Saved items"], "best matches first (H-A9.82)")
        kc.search.query = "l: save"; kc.filterSearch()
        check(kc.search.hits.map(\.title) == ["Saved items"], "filtered by kind")
        kc.search.query = "ok"; kc.filterSearch()
        check(kc.search.hits.first?.title == "OK", "words match their synonyms too")
        kc.search.query = "save"; kc.search.role = nil; kc.filterSearch()
        System.resetRecorded()
        kc.pickSearch(0)
        expect("click Left ×1 \(centre(5))", "Return clicks the chosen result")
        expect("search to click closed", "and the palette closes")
        run(.search)
        kc.search.query = "export"; kc.filterSearch()
        kc.pickSearch(0)
        expect("activate menus “File ▸ Export…”", "a menu item from the palette")
        run(.search)
        kc.search.query = "music"; kc.filterSearch(); kc.pickSearch(0)
        expect("activate apps “Music”", "an app from the palette")
        setK { $0.continuousSearch = true }
        System.resetRecorded()
        run(.search)
        kc.search.query = "button 1"; kc.filterSearch(); kc.pickSearch(0)
        check(kc.searchOpen, "continuous: it stays open (H-A9.85)")
        expect("search to click: read again", "and reads the window again")
        fake.typing = true
        kc.pickSearch(0)
        check(!kc.searchOpen, "it closes when a text field or menu takes over")
        fake.typing = false
        setK { $0.continuousSearch = false; $0.searchMenus = false; $0.searchApps = false; $0.searchWindows = false }
        System.resetRecorded()
        run(.search)
        expect("search to click: 33 items", "menus, windows and apps can be left out")
        kc.closeSearch()

        begin("M14 preset hotkeys")
        KeyClickPresets.add(model)
        let g = model.doc.groups.first { $0.name == KeyClickPresets.groupName }
        check(g != nil && model.doc.items.filter { $0.group == g?.id }.count == 4, "the Keyboard Clicking group comes with four hotkeys (H-A1.80)")
        check(model.doc.items.first { $0.group == g?.id && $0.name == L("Hold Space for Hints") }?.enabled == false, "holding Space is there but off")
        KeyClickPresets.add(model)
        check(model.doc.groups.filter { $0.name == KeyClickPresets.groupName }.count == 1, "added only once")
        System.resetRecorded()
        hold(Mods.leftShift.union(.leftCommand), 55)
        type(49, " ", Mods.leftShift.union(.leftCommand))
        letGo(55)
        check(kc.mode == .hints, "⇧⌘Space shows hints")
        type(53, nil)

        begin("M14 views")
        let views: [(String, AnyView)] = [
            ("Keyboard Clicking settings", AnyView(KeyClickSettingsTab(model: model, controller: c))),
            ("Search palette", AnyView(ClickSearchView(state: kc.search, controller: kc))),
            ("Hint labels", AnyView(HintLayer(labels: [HintLabel(text: "as", typed: 1, at: CGPoint(x: 40, y: 40))], size: 12))),
            ("Area outline", AnyView(AreaFrame())),
            ("Key clicking action", AnyView(Form { ForEach(KeyClickMode.allCases, id: \.self) { m in ActionFields(model: model, action: .keyClick(m)) { _ in } } })),
        ]
        for (name, view) in views {
            let h = NSHostingView(rootView: view.frame(width: 700, height: 600))
            h.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
            h.layoutSubtreeIfNeeded()
            check(h.fittingSize.width > 0, "\(name) lays out")
        }
        check(ActionCatalog.all.filter { if case .keyClick = $0.blank { return true }; return false }.count == 3, "the three modes are in the action picker")

        model.change { d in
            d.items.removeAll { !before.contains($0.id) }
            d.groups.removeAll { !groupsBefore.contains($0.id) }
            d.settings.keyClick = saved
        }
        kc.end(); kc.closeSearch()
    }
}
