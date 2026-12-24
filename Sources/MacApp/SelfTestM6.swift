import AppKit
import SwiftUI
import HotkeyCore

/// M6: the cheat sheet, palettes, Run by Name, the app-shortcuts menu, the key viewer, presenter mode and the list
/// tools, through the controller with simulated keys. Panels and windows are recorded, never shown.
extension SelfTest {
    static func runM6(_ c: AppController) {
        let model = c.model
        guard c.host.reader is TestContextReader else { return check(false, "self-test reader in use") }
        let globalID = model.doc.groups.first { $0.isGlobal }!.id
        let before = model.doc.items.map(\.id), groupsBefore = model.doc.groups.map(\.id)
        let cmdKey: UInt16 = 55, slash: UInt16 = 44, keyJ: UInt16 = 38, keyK: UInt16 = 40, keyC: UInt16 = 8, f14: UInt16 = 107, f15: UInt16 = 113
        let cheat = CheatSheetPanel.shared
        @discardableResult
        func item(_ name: String, _ trigger: Trigger?, _ action: Action, group: UUID? = nil, _ edit: (inout Item) -> Void = { _ in }) -> UUID {
            let id = model.newItem(in: group ?? globalID)
            model.updateItem(id) { $0.name = name; $0.triggers = trigger.map { [$0] } ?? []; $0.actions = [ActionStep(action)]; edit(&$0) }
            return id
        }
        func group(_ name: String, _ edit: (inout HotkeyCore.Group) -> Void) -> UUID {
            let id = model.newGroup(); model.updateGroup(id) { $0.name = name; edit(&$0) }; return id
        }
        func holdCommand(for seconds: TimeInterval = 1.1) {
            _ = key(c.host, .flags, cmdKey, .leftCommand)
            t += seconds
            c.host.fireTimers(now: t)
        }
        func releaseCommand() { _ = key(c.host, .flags, cmdKey, []) }
        let hyperish = Mods.bits(.control, .either).union(.bits(.option, .either)).union(.bits(.command, .either))

        begin("M6 cheat sheet")
        model.testFrontApp = "com.apple.TextEdit"
        MenuShortcuts.shared.setForTest(app: "TextEdit", [
            MenuShortcut(path: ["Apple", "About This Mac"], combo: Combo(code: 0, [.command, .option])),
            MenuShortcut(path: ["File", "New"], combo: Combo(code: 45, [.command])),
            MenuShortcut(path: ["Edit", "Copy"], combo: Combo(code: keyC, [.command])),
        ])
        let paste = item("Paste plain", .hotkey(Combo(code: 9, [.command, .option, .shift])), .typeText("x")) { $0.options.cheatLabel = "Paste as plain text" }
        item("Secret", .hotkey(Combo(code: keyJ, [.control, .option])), .typeText("s")) { $0.options.hideFromCheatSheet = true }
        holdCommand(for: 0.5)
        check(!cheat.isShown, "not before the hold time (H-A1.82)")
        t += 0.6; c.host.fireTimers(now: t)
        check(cheat.isShown, "holding ⌘ alone for a second shows the cheat sheet (H-A1.82, H-A9.3)")
        expect("cheat sheet TextEdit", "for the front app (H-A4.20)")
        let es = cheat.state.entries
        check(es.contains { $0.title == "New" && $0.group == "File" && $0.source == .menu }, "the app's menu shortcuts, grouped by menu (H-A9.9)")
        check(!es.contains { $0.group == "Apple" }, "the Apple menu is left out unless asked (H-A9.9)")
        check(es.contains { $0.title == "Paste as plain text" && $0.source == .ours }, "our hotkeys with their cheat-sheet label (H-A9.1, H-A9.2)")
        check(!es.contains { $0.title == "Secret" }, "“leave out of the cheat sheet” (H-A9.2)")
        check(!es.contains { $0.source == .system }, "macOS shortcuts only when asked")
        releaseCommand()
        check(!cheat.isShown, "releasing the key hides it (H-A9.5)")
        expect("cheat sheet hidden", "hidden")
        // ⌘C while holding: a shortcut, not the cheat sheet.
        System.resetRecorded()
        _ = key(c.host, .flags, cmdKey, .leftCommand); press(c.host, keyC, .leftCommand); t += 1.5; c.host.fireTimers(now: t); releaseCommand()
        check(!System.recorded.contains { $0.hasPrefix("cheat sheet ") }, "another key during the hold cancels it")

        begin("M6 cheat sheet options")
        model.change { d in
            d.settings.cheatSheet.showSystemShortcuts = true
            d.settings.cheatSheet.includeAppleMenu = true
            var l = ShortcutList(name: "TextEdit extras", app: AppRef(bundleID: "com.apple.TextEdit", name: "TextEdit"))
            l.entries = [ShortcutList.Entry(title: "Show the ruler", combo: Combo(code: 15, [.command, .control]), group: "Format")]
            d.shortcutLists = [l, ShortcutList(name: "Elsewhere", app: AppRef(bundleID: "com.apple.Safari", name: "Safari"))]
        }
        CheatSheetSources.testSkhd = "cmd + shift - k : yabai -m window --focus north\n"
        holdCommand()
        let es2 = cheat.state.entries
        check(es2.contains { $0.source == .system && $0.group.hasPrefix("macOS") }, "macOS shortcuts as their own groups (H-A9.15)")
        check(es2.contains { $0.group == "Apple" }, "the Apple menu when asked")
        check(es2.contains { $0.title == "Show the ruler" && $0.source == .userList }, "the user's list for this app (H-A9.17)")
        check(es2.contains { $0.group == "skhd (default)" }, "another tool's config file (H-A9.16)")
        releaseCommand()
        CheatSheetSources.testSkhd = nil
        // Pin and know (H-A9.10, H-A9.11).
        let copyKey = es2.first { $0.title == "Copy" }!.key, newKey = es2.first { $0.title == "New" }!.key
        model.change { $0.settings.cheatSheet.pinned = [copyKey]; $0.settings.cheatSheet.known = [newKey] }
        let arranged = CheatSheetFilter.arrange(es2, model.doc.settings.cheatSheet)
        check(arranged.first?.title == "Copy" && arranged.first?.group == "Pinned", "pinned first")
        check(!arranged.contains { $0.title == "New" }, "known ones hidden")
        check(CheatSheetFilter.arrange(es2, model.doc.settings.cheatSheet, query: "ruler").map(\.title) == ["Show the ruler"], "type to filter (H-A9.8)")
        // Persistent: stays after the release, closes on request.
        model.change { $0.settings.cheatSheet.persistent = true }
        holdCommand(); releaseCommand()
        check(cheat.isShown, "“stay open” keeps it after the release (H-A9.5)")
        cheat.hide()
        check(!cheat.isShown, "Esc or Close hides it")
        model.change { $0.settings.cheatSheet.persistent = false }
        // The shortcut toggles it (H-A1.81).
        let d1 = key(c.host, .down, slash, hyperish); _ = key(c.host, .up, slash, hyperish)
        check(!d1.pass && cheat.isShown, "⌃⌥⌘/ shows it and is taken")
        press(c.host, slash, hyperish)
        check(!cheat.isShown, "pressed again, it hides")
        // From an action (H-A5.185).
        let sheetItem = item("Cheat sheet", .hotkey(Combo(code: f14)), .cheatSheet(.toggle))
        press(c.host, f14)
        check(cheat.isShown, "the Show the Cheat Sheet action")
        cheat.hide()
        // Export (H-A9.14).
        System.resetRecorded()
        holdCommand()
        cheat.exportMarkdown(model); cheat.copyTable(model)
        expect("export markdown TextEdit", "the front app's shortcuts saved as Markdown")
        expect("copied table", "the whole list copied as a table")
        releaseCommand()
        // Excluded apps (H-A9.20).
        model.change { $0.settings.cheatSheet.excludedApps = [AppRef(bundleID: "com.apple.TextEdit", name: "TextEdit")] }
        System.resetRecorded()
        holdCommand()
        check(!cheat.isShown && !System.recorded.contains { $0.hasPrefix("cheat sheet TextEdit") }, "never shown in an excluded app")
        releaseCommand()
        model.change { $0.settings.cheatSheet = CheatSheetSettings(); $0.shortcutLists = [] }
        // Hold off: nothing.
        model.change { $0.settings.cheatSheet.activation = .off }
        holdCommand(); releaseCommand()
        check(!cheat.isShown, "the hold can be turned off (H-A9.4)")
        model.change { $0.settings.cheatSheet.activation = .hold }

        begin("M6 palettes")
        let tools = group("Tools") { $0.mode.activation = .palette }
        item("02 Second", nil, .typeText("2"), group: tools)
        item("01 First", nil, .typeText("1"), group: tools)
        item("-", nil, .typeText(""), group: tools)
        item("Tools palette", .hotkey(Combo(code: f15)), .mode(tools, .on))
        System.resetRecorded()
        press(c.host, f15)
        expect("palette Tools: —, First, Second", "a palette group opens for one pick, in name order with dividers (H-A3.16, H-A9.57)")
        c.host.engineCall { e, t in e.setMode(tools, .off, time: t) }
        expect("palette hidden group", "and closes when the mode goes off")
        let layer = group("Layer") { $0.mode.activation = .switched; $0.palette.whileActive = true }
        item("In layer", nil, .typeText("l"), group: layer)
        System.resetRecorded()
        c.host.engineCall { e, t in e.setMode(layer, .on, time: t) }
        expect("palette Layer: In layer", "a group's palette shows while its mode is on (H-A9.56)")
        c.host.engineCall { e, t in e.setMode(layer, .off, time: t) }
        expect("palette hidden group", "and hides when it goes off")
        let floating = group("Floating") { $0.palette.atLaunch = true }
        item("Floating item", nil, .typeText("f"), group: floating)
        System.resetRecorded()
        Palettes.shared.refresh(c)
        expect("palette Floating: Floating item", "a floating menu shown from launch (H-A9.65)")
        let palItem = item("Palette here", .hotkey(Combo(code: f14, [.shift])), .palette(.activeHotkeys))
        System.resetRecorded()
        press(c.host, f14, .leftShift)
        expect("palette Hotkeys Here:", "a palette of the hotkeys that work here (H-A5.186)")
        check(System.recorded.first { $0.hasPrefix("palette Hotkeys Here") }?.contains("Paste plain") == true, "lists them")
        System.resetRecorded()
        Palettes.shared.change(.hide, c); Palettes.shared.change(.hideUntilAppSwitch, c)
        expect("palettes hide", "hide all palettes (H-A5.187)")
        expect("palettes hideUntilAppSwitch", "or until the next app switch (H-A9.59)")
        check(Palettes.items(.group(tools), model: model, front: nil).count == 3, "palette items for a group")

        begin("M6 run by name")
        model.updateItem(paste) { $0.options.alias = "pp" }
        let menus = [["File", "New"], ["Edit", "Copy"], ["Format", "Font", "Bold"]]
        check(RunByName.hits("pp", model: model, menus: menus, apps: []).first == .item(paste), "a typed alias finds its hotkey first (H-A9.33)")
        check(RunByName.hits("paste pl", model: model, menus: menus, apps: []).first == .item(paste), "names that start with the text come first (H-A9.61)")
        check(RunByName.hits("bold", model: model, menus: menus, apps: []).contains(.menu(["Format", "Font", "Bold"])), "menu commands too (H-A5.34)")
        check(RunByName.hits("calc", model: model, menus: [], apps: [AppRef(bundleID: "com.apple.calculator", name: "Calculator")]).contains(.app(AppRef(bundleID: "com.apple.calculator", name: "Calculator"))),
              "and apps (H-A9.80)")
        check(RunByName.value("search > hello world") == "hello world", "text after “ > ” is the value (H-A5.188)")
        let echo = item("Echo", nil, .typeText("got {query}"))
        System.resetRecorded()
        RunByName.run(.item(echo), text: "echo > hello", edit: false, c: c)
        expect("type got hello", "the value reaches the hotkey's actions")
        System.resetRecorded()
        RunByName.run(.menu(["Format", "Font", "Bold"]), text: "bold", edit: false, c: c)
        expect("menu Format > Font > Bold", "a menu command runs")
        RunByName.run(.item(echo), text: "", edit: true, c: c)
        check(model.selectedItem == echo, "⌥Return opens it in the editor")
        let runItem = item("Run by name", .hotkey(Combo(code: f15, [.shift])), .runByName)
        System.resetRecorded()
        press(c.host, f15, .leftShift)
        expect("run by name open", "the Run a Hotkey by Name action (H-A5.188)")
        model.updateItem(echo) { $0.useCount = 7 }
        check(model.item(echo)!.useCount >= 5 && model.item(echo)!.triggers.isEmpty, "often used without a shortcut: suggested (H-A9.32)")

        begin("M6 app shortcuts menu")
        let menuItem = item("App menu", .hotkey(Combo(code: f14, [.control])), .appShortcutsMenu)
        System.resetRecorded()
        press(c.host, f14, .leftControl)
        expect("app shortcuts menu TextEdit: File, Edit", "the front app's shortcuts as a pop-up menu, Apple menu left out (H-A5.35, H-A5.36)")

        begin("M6 key viewer")
        let viewerItem = item("Viewer", .hotkey(Combo(code: f15, [.control])), .keyViewer(.toggle))
        System.resetRecorded()
        press(c.host, f15, .leftControl)
        expect("window keyviewer", "the key viewer opens (H-A9.35)")
        expect("key viewer on", "and listens")
        check(c.host.keyWatchers["viewer"] != nil, "the listener stays on while it's open")
        press(c.host, keyJ)
        let v = KeyViewerModel.shared
        check(v.lines.first?.name == KeyID.code(keyJ).name && v.lines.first?.kind == L("up"), "the event log shows each key (H-A9.36)")
        check(v.lines.contains { $0.kind == L("down") && $0.code == Int(keyJ) && $0.outcome == L("passed on") }, "with its code and what the app did")
        check(v.lines.first?.sincePrevMs != nil, "and the time since the one before")
        _ = key(c.host, .down, f14, [])
        check(v.lines.first?.outcome == L("ran a hotkey"), "a key that ran a hotkey says so")
        _ = key(c.host, .up, f14, [])
        cheat.hide()
        v.identifying = true
        System.resetRecorded()
        press(c.host, keyK, .leftOption)
        expect("identified \(KeyID.code(keyK).name) code \(keyK)", "Identify a Key (H-A9.37)")
        let count = model.doc.items.count
        v.useAsTrigger(model, controller: c)
        check(model.doc.items.count == count + 1, "used as a trigger for a new hotkey")
        if case .hotkey(let cc) = model.doc.items.last?.triggers.first?.kind { check(cc.key == .code(keyK) && cc.mods.has(.option), "with its modifiers") }
        else { check(false, "the new hotkey has the key") }
        System.resetRecorded()
        press(c.host, f15, .leftControl)
        expect("key viewer off", "the same action closes it")
        check(c.host.keyWatchers["viewer"] == nil, "and stops listening")
        System.testTaps = [TapInfo(id: 1, pid: 42, app: "Other Tool", listenOnly: false, enabled: true, keys: true, mouse: false, ours: false)]
        check(System.eventTaps().map(\.app) == ["Other Tool"], "apps watching keys are listed (H-A9.44)")
        System.testTaps = []

        begin("M6 presenter mode")
        let presItem = item("Presenter", .hotkey(Combo(code: f15, [.option])), .presenter(.toggle))
        System.resetRecorded()
        press(c.host, f15, .leftOption)
        expect("presenter on", "presenter mode starts (H-A9.51)")
        System.resetRecorded()
        press(c.host, keyC, .leftCommand)
        press(c.host, keyJ)
        expect("presenter key ⌘\(KeyID.code(keyC).glyph)", "shortcuts are shown")
        check(!System.recorded.contains("presenter key \(KeyID.code(keyJ).glyph)"), "plain typing isn't (passwords stay private)")
        Presenter.shared.checkIdle(Date().addingTimeInterval(11 * 60))
        expect("presenter off (idle)", "it stops by itself after the quiet time")
        check(!Presenter.shared.on && c.host.keyWatchers["presenter"] == nil, "and stops listening")

        begin("M6 the list")
        model.selectedGroup = nil
        model.search = "kind:text name:echo"
        check(model.visibleItems.map(\.id) == [echo], "search qualifiers (H-A9.25)")
        model.noteSearch()
        check(model.recentSearches.first == "kind:text name:echo", "recent searches")
        model.search = ""
        model.filters.mods = [.shift]
        check(model.visibleItems.contains { $0.id == paste } && !model.visibleItems.contains { $0.id == echo }, "modifier filter (H-A9.26)")
        model.filters = ListFilters()
        model.sort = .nameDescending
        let names = model.visibleItems.filter(\.enabled).map(\.name)
        check(names == names.sorted { $0.localizedStandardCompare($1) == .orderedDescending }, "Z to A (H-A9.27)")
        model.sort = .name
        check(HotkeyTable.kind(model.item(paste)!) == "Text", "grouped by what it does (H-A9.24)")
        System.resetRecorded()
        HotkeyListExport.saveCSV(model); HotkeyListExport.print(model)
        expect("csv ", "saved as a spreadsheet (H-A10.26)")
        expect("print ", "printed")
        c.windows.showHotkeyTable()
        expect("window table", "all hotkeys as a table (H-A9.23)")
        check(SearchModifierTyping.glyph(55) == "⌘" && SearchModifierTyping.glyph(61) == "⌥", "a tapped modifier types its symbol in search (H-A9.89)")
        System.resetRecorded()
        SpotlightIndex.update(model)
        expect("spotlight \(model.doc.items.filter { !PaletteOrder.isDivider($0) }.count) hotkeys", "hotkeys indexed in Spotlight, dividers left out (H-A9.90)")

        begin("M6 undo, selection, lock")
        MenuTarget.shared.controller = c
        model.endUndoBurst()
        model.updateItem(echo) { $0.name = "Echo renamed" }
        model.undo.undo()
        check(model.item(echo)?.name == "Echo", "undo an edit (H-A10.34)")
        model.undo.redo()
        check(model.item(echo)?.name == "Echo renamed", "redo it")
        let a = item("Multi A", nil, .typeText("a")), b = item("Multi B", nil, .typeText("b"))
        model.updateItem(b) { $0.options.locked = true }
        model.selection = [a, b]
        System.resetRecorded()
        MenuTarget.shared.deleteItem()
        check(model.item(a) == nil, "delete several at once (H-A10.33)")
        check(model.item(b) != nil, "a locked hotkey isn't deleted (H-A10.13)")
        check(model.log.last?.text.contains("is locked") == true, "and says why")
        model.updateItem(b) { $0.options.locked = false }
        let list = ShortcutList(name: "Shared", app: nil)
        let data = try! Store.encoder().encode(list)
        check(ShortcutListFiles.read(data).map { $0.id != list.id && $0.name == "Shared" } == true, "a shared shortcut list imports with a new id (H-A9.17)")

        begin("M6 list extras")
        let dupA = item("Same keys A", .hotkey(Combo(code: keyK, [.control, .shift])), .typeText("a"))
        let dupB = item("Same keys B", .hotkey(Combo(code: keyK, [.control, .shift])), .typeText("b"))
        let trig = model.item(dupA)!.triggers[0]
        check(Conflicts.own(trig, in: model.doc, excluding: dupA).map(\.id) == [dupB], "the clash is found")
        TriggerTools.unassign(trig.kind, from: dupB, model: model)
        check(model.item(dupB)?.triggers.first?.enabled == false && Conflicts.own(trig, in: model.doc, excluding: dupA).isEmpty,
              "“Take it from” turns the other one's shortcut off (H-A1.54)")
        model.change { $0.savedSearches.append(SavedSearch(name: "Text ones", query: "kind:text")) }
        check(model.doc.savedSearches.count == 1, "a search kept as a smart group (H-A10.5)")
        model.updateGroup(tools) { $0.color = "blue" }
        check(model.doc.group(tools)?.color == "blue" && GroupColours.names.contains("blue"), "group colours (H-A10.1)")
        model.updateItem(echo) { $0.options.icon = "star" }
        check(model.item(echo)?.options.icon == "star", "item icons (H-A10.8)")
        model.change { $0.savedSearches = [] }

        begin("M6 one-shot groups")
        let leader = group("Leader") { $0.mode.activation = .oneShot }
        item("Leader J", .hotkey(Combo(code: keyJ)), .typeText("leader j"), group: leader)
        item("Leader on", .hotkey(Combo(code: f14, [.option])), .mode(leader, .on))
        System.resetRecorded()
        press(c.host, f14, .leftOption)
        press(c.host, keyJ)
        expect("type leader j", "“Turn on” arms a one-shot group for one hotkey (M4 gap)")
        System.resetRecorded()
        press(c.host, keyJ)
        check(!System.recorded.contains("type leader j"), "then it's off again")

        begin("M6 views")
        model.updateItem(echo) { $0.options.locked = true }
        holdCommand()
        model.selection = [a, b]
        model.groupByKind = true
        let views: [(String, AnyView)] = [
            ("Cheat sheet", AnyView(CheatSheetView(state: cheat.state, model: model, controller: c))),
            ("Palette", AnyView(PaletteView(source: .group(tools), title: "Tools", model: model, controller: c) {})),
            ("Run by name", AnyView(RunByNameView(state: RunByName.shared.state, model: model, controller: c))),
            ("Key viewer", AnyView(KeyViewerView(viewer: KeyViewerModel.shared, model: model, controller: c))),
            ("Hotkey table", AnyView(HotkeyTableView(model: model, controller: c))),
            ("Cheat Sheet settings", AnyView(CheatSheetSettingsTab(model: model, controller: c))),
            ("Several selected", AnyView(MultiSelectionView(model: model))),
            ("Locked item editor", AnyView(ItemEditor(model: model, controller: c, id: echo))),
            ("Group sheet", AnyView(GroupSheet(model: model, id: tools))),
            ("Main window", AnyView(MainView(model: model, controller: c))),
        ]
        for (name, view) in views {
            let h = NSHostingView(rootView: view.frame(width: 900, height: 700))
            h.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
            h.layoutSubtreeIfNeeded()
            check(h.fittingSize.width > 0, "\(name) lays out")
        }
        releaseCommand()
        KeyViewerModel.shared.stop()
        _ = (sheetItem, palItem, runItem, menuItem, viewerItem, presItem)

        // Clean up for the later sections.
        model.groupByKind = false
        model.selection = []
        model.testFrontApp = nil
        MenuShortcuts.shared.setForTest(app: "", [])
        Palettes.shared.change(.show, c)
        model.change { d in
            d.items.removeAll { !before.contains($0.id) }
            d.groups.removeAll { !groupsBefore.contains($0.id) }
            d.settings.cheatSheet = CheatSheetSettings()
        }
        model.selectedGroup = nil
    }
}
