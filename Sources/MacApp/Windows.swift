import AppKit
import HotkeyCore
import SwiftUI

/// Opens and remembers the app's windows. The app shows in the Dock only while one of its windows is open.
final class Windows: NSObject, NSWindowDelegate {
    unowned let controller: AppController
    private var open: [String: NSWindow] = [:]

    init(controller: AppController) { self.controller = controller }

    /// Sizes follow the layout rule: a designed size, a minimum at which everything fits, and scrolling inside
    /// when the screen is smaller (A12).
    private func show<V: View>(_ key: String, title: String, size: NSSize, min: NSSize, resizable: Bool = true, _ view: () -> V) {
        if System.selfTest { return System.record("window \(key)") }
        if let w = open[key] { w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        if resizable { style.insert(.resizable) }
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        w.title = title
        w.contentViewController = NSHostingController(rootView: view())
        w.setContentSize(size)
        w.contentMinSize = min
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.setFrameAutosaveName("GrabwellHotkeys." + key)
        if w.frame.origin == .zero { w.center() }
        open[key] = w
        NSApp.setActivationPolicy(.regular)
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Edits in any of our windows undo through the model (H-A10.34).
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { controller.model.undo }

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow else { return }
        open = open.filter { $0.value !== w }
        if w.title == L("Grabwell Hotkeys") { controller.host.engine.recording = false }
        if w.title == L("Trackpad Live View") { controller.trackpad?.liveOpen = false }
        if open.isEmpty, !controller.model.doc.settings.ship.showInDock { DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) } }
    }

    var anyOpen: Bool { !open.isEmpty }

    func showMain() {
        show("main", title: L("Grabwell Hotkeys"), size: NSSize(width: 980, height: 620), min: NSSize(width: 760, height: 460)) {
            MainView(model: controller.model, controller: controller)
        }
    }

    func showMacros() {
        show("macros", title: L("Running Macros and Variables"), size: NSSize(width: 640, height: 520), min: NSSize(width: 480, height: 340)) {
            MacrosView(model: controller.model, controller: controller)
        }
    }

    /// The fingers on the trackpad as the app sees them (M12, H-A6.66).
    func showTrackpadLive() {
        controller.trackpad?.liveOpen = true
        show("trackpadLive", title: L("Trackpad Live View"), size: NSSize(width: 520, height: 420), min: NSSize(width: 360, height: 300)) {
            TrackpadLiveView(trackpad: controller.trackpad, model: controller.model)
        }
    }

    func showSettings(tab: SettingsTab? = nil) {
        if tab == .keys { return showRemaps() }
        if let tab { SettingsNav.shared.tab = tab }
        if System.selfTest, let tab { System.record("settings tab \(tab.rawValue)") }
        show("settings", title: L("Grabwell Hotkeys Settings"), size: NSSize(width: 620, height: 560), min: NSSize(width: 560, height: 380)) {
            SettingsView(model: controller.model, controller: controller)
        }
    }

    func showRemaps() {
        show("remaps", title: L("Key Remapping"), size: NSSize(width: 920, height: 640), min: NSSize(width: 780, height: 500)) {
            RemapsView(model: controller.model, controller: controller)
        }
    }

    func showLog() {
        show("log", title: L("Log"), size: NSSize(width: 640, height: 420), min: NSSize(width: 460, height: 260)) {
            LogView(model: controller.model)
        }
    }

    func showOnboarding() {
        show("onboarding", title: L("Welcome to Grabwell Hotkeys"), size: NSSize(width: 540, height: 430), min: NSSize(width: 540, height: 430), resizable: false) {
            OnboardingView(model: controller.model, controller: controller)
        }
    }

    func showInspector() {
        show("inspector", title: L("Context Inspector"), size: NSSize(width: 620, height: 640), min: NSSize(width: 480, height: 360)) {
            InspectorView(controller: controller)
        }
    }

    func showKeyViewer() {
        show("keyviewer", title: L("Key Viewer"), size: NSSize(width: 640, height: 460), min: NSSize(width: 520, height: 340)) {
            KeyViewerView(viewer: KeyViewerModel.shared, model: controller.model, controller: controller)
        }
    }

    func showGesturePractice() {
        show("gestures", title: L("Practise Drawn Gestures"), size: NSSize(width: 480, height: 400), min: NSSize(width: 420, height: 340)) {
            GesturePracticeView(model: controller.model)
        }
    }

    func showSnippets() {
        show("snippets", title: L("Snippets"), size: NSSize(width: 860, height: 560), min: NSSize(width: 640, height: 400)) {
            SnippetsView(model: controller.model, controller: controller)
        }
    }

    func showHotkeyTable() {
        show("table", title: L("All Hotkeys as a Table"), size: NSSize(width: 980, height: 560), min: NSSize(width: 640, height: 320)) {
            HotkeyTableView(model: controller.model, controller: controller)
        }
    }

    func showAbout() {
        show("about", title: L("About Grabwell Hotkeys"), size: NSSize(width: 340, height: 300), min: NSSize(width: 340, height: 260), resizable: false) {
            AboutView()
        }
    }

    // MARK: M15 windows

    func showWhatsNew(since: String) {
        show("whatsnew", title: L("What's New"), size: NSSize(width: 480, height: 400), min: NSSize(width: 400, height: 300)) { WhatsNewView(since: since) }
    }

    func showUpdate(_ r: AppRelease) {
        if System.selfTest { System.record("update offered \(r.version)") }
        show("update", title: L("Software Update"), size: NSSize(width: 520, height: 420), min: NSSize(width: 440, height: 320)) {
            UpdateView(release: r, ship: controller.ship)
        }
    }

    func showCrash() {
        show("crash", title: L("Grabwell Hotkeys Quit Unexpectedly"), size: NSSize(width: 480, height: 230), min: NSSize(width: 420, height: 210)) {
            CrashView(model: controller.model, controller: controller)
        }
    }

    func showRestore() {
        show("restore", title: L("Restore a Backup"), size: NSSize(width: 560, height: 460), min: NSSize(width: 460, height: 320)) {
            RestoreView(model: controller.model, controller: controller)
        }
    }

    func showStats() {
        show("stats", title: L("Usage Statistics"), size: NSSize(width: 640, height: 460), min: NSSize(width: 480, height: 300)) { StatsView(model: controller.model) }
    }

    func showChangedSettings() {
        show("changed", title: L("Changed Settings"), size: NSSize(width: 600, height: 480), min: NSSize(width: 460, height: 300)) {
            ChangedSettingsView(model: controller.model, controller: controller)
        }
    }

    func showHelp(page: String = "start") {
        if System.selfTest { System.record("help \(page)") }
        close("help")
        show("help", title: L("Grabwell Hotkeys Help"), size: NSSize(width: 760, height: 520), min: NSSize(width: 560, height: 360)) {
            HelpView(controller: controller, page: page)
        }
    }

    func showRunElsewhere(_ it: Item) {
        close("elsewhere")
        show("elsewhere", title: L("Run from Elsewhere"), size: NSSize(width: 560, height: 480), min: NSSize(width: 460, height: 360)) {
            RunElsewhereView(item: it, model: controller.model)
        }
    }

    func showImportPreview(_ p: ImportPreview, forcedOff: Bool, onImport: @escaping (Bool) -> Void) {
        if System.selfTest { System.record("import preview \(p.title): \(p.items.count) items, \(p.warnings.count) warnings") }
        close("import")
        show("import", title: L("Import Hotkeys"), size: NSSize(width: 520, height: 480), min: NSSize(width: 440, height: 360)) {
            ImportPreviewView(preview: p, onImport: { [weak self] on in onImport(on); self?.close("import") },
                              onCancel: { [weak self] in self?.close("import") }, forcedOff: forcedOff)
        }
    }

    func close(_ key: String) { open[key]?.close() }
}

/// The app menu while a window is open (H-A10.9).
enum MainMenu {
    static func install(controller: AppController) {
        let main = NSMenu()
        let target = MenuTarget.shared
        target.controller = controller

        let app = NSMenu()
        app.addItem(withTitle: L("About Grabwell Hotkeys"), action: #selector(MenuTarget.about), keyEquivalent: "").target = target
        app.addItem(.separator())
        app.addItem(withTitle: L("Settings…"), action: #selector(MenuTarget.settings), keyEquivalent: ",").target = target
        app.addItem(.separator())
        app.addItem(withTitle: L("Hide Grabwell Hotkeys"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: L("Quit Grabwell Hotkeys"), action: #selector(MenuTarget.quit), keyEquivalent: "q").target = target
        main.addItem(submenu(app, ""))

        let file = NSMenu(title: L("File"))
        file.addItem(withTitle: L("New Hotkey"), action: #selector(MenuTarget.newItem), keyEquivalent: "n").target = target
        file.addItem(withTitle: L("New Hotkey Step by Step…"), action: #selector(MenuTarget.wizard), keyEquivalent: "").target = target
        file.addItem(withTitle: L("Examples…"), action: #selector(MenuTarget.examples), keyEquivalent: "").target = target
        let ng = file.addItem(withTitle: L("New Group"), action: #selector(MenuTarget.newGroup), keyEquivalent: "n")
        ng.keyEquivalentModifierMask = [.command, .shift]; ng.target = target
        file.addItem(.separator())
        file.addItem(withTitle: L("Import…"), action: #selector(MenuTarget.importFile), keyEquivalent: "o").target = target
        file.addItem(withTitle: L("Export Selected…"), action: #selector(MenuTarget.exportSelected), keyEquivalent: "e").target = target
        let ea = file.addItem(withTitle: L("Export All…"), action: #selector(MenuTarget.exportAll), keyEquivalent: "e")
        ea.keyEquivalentModifierMask = [.command, .shift]; ea.target = target
        file.addItem(withTitle: L("Export as Library…"), action: #selector(MenuTarget.exportLibrary), keyEquivalent: "").target = target
        file.addItem(.separator())
        file.addItem(withTitle: L("Restore a Backup…"), action: #selector(MenuTarget.restoreBackup), keyEquivalent: "").target = target
        file.addItem(withTitle: L("Save Full Backup…"), action: #selector(MenuTarget.fullBackup), keyEquivalent: "").target = target
        file.addItem(.separator())
        file.addItem(withTitle: L("Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        main.addItem(submenu(file, L("File")))

        let edit = NSMenu(title: L("Edit"))
        edit.addItem(withTitle: L("Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: L("Redo"), action: Selector(("redo:")), keyEquivalent: "z"); redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: L("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        let ct = edit.addItem(withTitle: L("Copy Hotkey as Text"), action: #selector(MenuTarget.copyAsText), keyEquivalent: "c")
        ct.keyEquivalentModifierMask = [.command, .option]; ct.target = target
        let pt = edit.addItem(withTitle: L("Paste Hotkeys"), action: #selector(MenuTarget.pasteText), keyEquivalent: "v")
        pt.keyEquivalentModifierMask = [.command, .option]; pt.target = target
        edit.addItem(withTitle: L("Duplicate Hotkey"), action: #selector(MenuTarget.duplicate), keyEquivalent: "d").target = target
        let del = edit.addItem(withTitle: L("Delete Hotkey"), action: #selector(MenuTarget.deleteItem), keyEquivalent: "\u{8}")
        del.keyEquivalentModifierMask = [.command]; del.target = target
        edit.addItem(withTitle: L("Restore Deleted Hotkey"), action: #selector(MenuTarget.restore), keyEquivalent: "").target = target
        edit.addItem(.separator())
        edit.addItem(withTitle: L("Find"), action: #selector(MenuTarget.find), keyEquivalent: "f").target = target
        main.addItem(submenu(edit, L("Edit")))

        let hk = NSMenu(title: L("Hotkeys"))
        hk.addItem(withTitle: L("Hotkeys On/Off"), action: #selector(MenuTarget.toggle), keyEquivalent: "").target = target
        hk.addItem(withTitle: L("Try Selected Hotkey"), action: #selector(MenuTarget.tryNow), keyEquivalent: "r").target = target
        hk.addItem(.separator())
        let km = hk.addItem(withTitle: L("Key Remapping…"), action: #selector(MenuTarget.remaps), keyEquivalent: "k")
        km.keyEquivalentModifierMask = [.command, .shift]; km.target = target
        hk.addItem(withTitle: L("Log"), action: #selector(MenuTarget.log), keyEquivalent: "l").target = target
        hk.addItem(withTitle: L("Show Settings Folder"), action: #selector(MenuTarget.reveal), keyEquivalent: "").target = target
        hk.addItem(.separator())
        let tb = hk.addItem(withTitle: L("All Hotkeys as a Table…"), action: #selector(MenuTarget.table), keyEquivalent: "t")
        tb.keyEquivalentModifierMask = [.command, .option]; tb.target = target
        hk.addItem(withTitle: L("Print Hotkey List…"), action: #selector(MenuTarget.printList), keyEquivalent: "p").target = target
        hk.addItem(withTitle: L("Show Cheat Sheet"), action: #selector(MenuTarget.cheatSheet), keyEquivalent: "").target = target
        hk.addItem(withTitle: L("Run a Hotkey by Name…"), action: #selector(MenuTarget.runByName), keyEquivalent: "").target = target
        hk.addItem(withTitle: L("Key Viewer…"), action: #selector(MenuTarget.keyViewer), keyEquivalent: "").target = target
        hk.addItem(withTitle: L("Snippets…"), action: #selector(MenuTarget.snippets), keyEquivalent: "").target = target
        hk.addItem(.separator())
        hk.addItem(withTitle: L("Record a Macro…"), action: #selector(MenuTarget.recordMacro), keyEquivalent: "").target = target
        hk.addItem(withTitle: L("Running Macros and Variables…"), action: #selector(MenuTarget.macros), keyEquivalent: "").target = target
        main.addItem(submenu(hk, L("Hotkeys")))

        let win = NSMenu(title: L("Window"))
        win.addItem(withTitle: L("Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: L("Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        main.addItem(submenu(win, L("Window")))
        NSApp.windowsMenu = win

        // Help (M15, H-A11.69, H-A11.64, H-A11.73).
        let help = NSMenu(title: L("Help"))
        help.addItem(withTitle: L("Grabwell Hotkeys Help"), action: #selector(MenuTarget.help), keyEquivalent: "?").target = target
        help.addItem(withTitle: L("How a Key Press Is Handled"), action: #selector(MenuTarget.helpOrder), keyEquivalent: "").target = target
        help.addItem(withTitle: L("Troubleshooting…"), action: #selector(MenuTarget.troubleshoot), keyEquivalent: "").target = target
        help.addItem(withTitle: L("Command Line and AppleScript"), action: #selector(MenuTarget.helpScripting), keyEquivalent: "").target = target
        help.addItem(.separator())
        help.addItem(withTitle: L("What's New…"), action: #selector(MenuTarget.whatsNew), keyEquivalent: "").target = target
        help.addItem(withTitle: L("Check for Updates…"), action: #selector(MenuTarget.checkUpdates), keyEquivalent: "").target = target
        help.addItem(withTitle: L("Privacy"), action: #selector(MenuTarget.privacy), keyEquivalent: "").target = target
        help.addItem(withTitle: L("Send Feedback…"), action: #selector(MenuTarget.feedback), keyEquivalent: "").target = target
        help.addItem(withTitle: L("Uninstalling Grabwell Hotkeys"), action: #selector(MenuTarget.uninstall), keyEquivalent: "").target = target
        main.addItem(submenu(help, L("Help")))
        NSApp.helpMenu = help

        NSApp.mainMenu = main
    }

    private static func submenu(_ m: NSMenu, _ title: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""); i.submenu = m; return i
    }
}

final class MenuTarget: NSObject, NSMenuItemValidation {
    static let shared = MenuTarget()
    weak var controller: AppController?
    var model: AppModel? { controller?.model }

    @objc func about() { controller?.windows.showAbout() }
    @objc func settings() { controller?.windows.showSettings() }
    @objc func quit() { controller?.quit() }
    @objc func newItem() { controller?.windows.showMain(); model?.newItem() }
    @objc func wizard() { controller?.windows.showMain(); NotificationCenter.default.post(name: .showWizard, object: nil) }
    @objc func examples() { controller?.windows.showMain(); NotificationCenter.default.post(name: .showExamples, object: nil) }
    @objc func newGroup() { controller?.windows.showMain(); model?.newGroup() }
    @objc func duplicate() { for id in model?.selection ?? [] { model?.duplicate(id) } }
    @objc func deleteItem() { if let m = model { m.delete(m.selection.isEmpty ? Set(m.selectedItem.map { [$0] } ?? []) : m.selection) } }
    @objc func table() { controller?.windows.showHotkeyTable() }
    @objc func printList() { if let m = model { HotkeyListExport.print(m) } }
    @objc func cheatSheet() { if let c = controller { CheatSheetPanel.shared.show(c, byHold: false) } }
    @objc func runByName() { if let c = controller { RunByName.shared.show(c) } }
    @objc func keyViewer() { controller?.windows.showKeyViewer() }
    @objc func snippets() { controller?.windows.showSnippets() }
    @objc func recordMacro() {
        guard let c = controller else { return }
        let r = Recorder.shared
        if r.state.recording || r.state.countdown > 0 { r.stop(save: true) } else { r.start(c, quick: false) }
    }
    @objc func macros() { controller?.windows.showMacros() }
    @objc func restore() { model?.restoreLastDeleted() }
    @objc func find() { NotificationCenter.default.post(name: .focusSearch, object: nil) }
    @objc func toggle() { controller?.handle(.toggleHotkeys) }
    @objc func tryNow() { if let id = model?.selectedItem { controller?.tryNow(id) } }
    @objc func log() { controller?.windows.showLog() }
    @objc func remaps() { controller?.windows.showRemaps() }
    @objc func reveal() { if let m = model { System.reveal(m.store.file) } }
    @objc func importFile() { if let c = controller { ImportExport.importFile(controller: c) } }
    @objc func exportSelected() { if let c = controller { ImportExport.exportSelected(controller: c) } }
    @objc func exportAll() { if let c = controller { ImportExport.exportAll(controller: c) } }
    @objc func copyAsText() { if let c = controller { ImportExport.copyAsText(controller: c) } }
    @objc func pasteText() { if let c = controller { ImportExport.pasteText(controller: c) } }
    @objc func exportLibrary() { if let c = controller { ImportExport.exportLibrary(controller: c) } }
    @objc func restoreBackup() { controller?.windows.showRestore() }
    @objc func fullBackup() {
        guard let c = controller, let u = FilePick.save(name: L("Grabwell Hotkeys backup") + ".json") else { return }
        if let why = c.ship.saveFullBackup(to: u) { c.model.add(.failed, why) }
    }
    @objc func help() { controller?.windows.showHelp(page: "start") }
    @objc func helpOrder() { controller?.windows.showHelp(page: "order") }
    @objc func helpScripting() { controller?.windows.showHelp(page: "scripting") }
    @objc func privacy() { controller?.windows.showHelp(page: "privacy") }
    @objc func uninstall() { controller?.windows.showHelp(page: "uninstall") }
    @objc func troubleshoot() { controller?.windows.showSettings(tab: .status) }
    @objc func whatsNew() { controller?.windows.showWhatsNew(since: "") }
    @objc func checkUpdates() { controller?.ship.checkNow(manual: true) }
    @objc func feedback() { controller?.ship.sendFeedback() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(duplicate), #selector(deleteItem), #selector(tryNow), #selector(copyAsText): return model?.selectedItem != nil
        case #selector(restore): return !(model?.doc.trash.isEmpty ?? true)
        case #selector(exportSelected): return model?.selectedItem != nil || model?.selectedGroup != nil
        default: return true
        }
    }
}

extension Notification.Name {
    static let focusSearch = Notification.Name("GrabwellHotkeys.focusSearch")
    static let showExamples = Notification.Name("GrabwellHotkeys.showExamples")
    static let showWizard = Notification.Name("GrabwellHotkeys.showWizard")
}

/// Sharing hotkeys as small files (H-A10.22, H-A10.23). Imported items arrive with their triggers switched off
/// unless the user chooses to keep them, so a shared file never takes over keys by surprise.
enum ImportExport {
    static func exportSelected(controller: AppController) {
        let m = controller.model
        let items: [Item]; let groups: [HotkeyCore.Group]; let name: String
        if let id = m.selectedItem, let it = m.item(id) { items = [it]; groups = []; name = it.name }
        else if let g = m.selectedGroup, let grp = m.doc.group(g) { items = m.doc.items(in: g); groups = [grp]; name = grp.name }
        else { return }
        save(Store.Bundle(groups: groups, items: items), name: name, controller: controller)
    }

    static func exportAll(controller: AppController) {
        let m = controller.model
        save(Store.Bundle(groups: m.doc.groups, items: m.doc.items), name: L("All Hotkeys"), controller: controller)
    }

    static func save(_ bundle: Store.Bundle, name: String, controller: AppController) {
        guard let data = try? Store.encoder().encode(bundle) else { return }
        if System.selfTest { System.record("export \(name) \(bundle.items.count)"); return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name + ".grabwellhotkeys"
        panel.allowedContentTypes = [.json]
        panel.allowsOtherFileTypes = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try data.write(to: url, options: .atomic) } catch { controller.model.add(.failed, error.localizedDescription) }
    }

    /// The selected hotkey as text, to paste into a message or a note; pasting such text creates hotkeys (H-A10.24).
    static func copyAsText(controller: AppController) {
        let m = controller.model
        guard let id = m.selectedItem, let it = m.item(id),
              let data = try? Store.encoder().encode(Store.Bundle(groups: [], items: [it])) else { return }
        let text = String(decoding: data, as: UTF8.self)
        if System.selfTest { System.record("copy text \(it.name)"); return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    static func pasteText(controller: AppController) {
        if System.selfTest { return }
        importData(NSPasteboard.general.string(forType: .string).map { Data($0.utf8) }, controller: controller)
    }

    static func importFile(controller: AppController) {
        if System.selfTest { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsOtherFileTypes = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importData(try? Data(contentsOf: url), controller: controller, fileName: url.lastPathComponent)
    }

    static func importData(_ data: Data?, controller: AppController, fileName: String = L("Pasted hotkeys")) {
        let m = controller.model
        guard let data, let bundle = Store.decodeBundle(data) else {
            System.ask(L("This file can't be imported."), info: L("It isn't a Grabwell Hotkeys export."), buttons: [L("OK")]); return
        }
        // A preview first, with what the file does and where it clashes; items arrive switched off unless ⌥ is held
        // (M15, H-A10.23).
        let preview = ImportPreview.make(bundle, bytes: data.count, fileName: fileName, into: m.doc)
        let forcedOff = controller.ship.policy.on("ImportedHotkeysStayOff")
        controller.windows.showImportPreview(preview, forcedOff: forcedOff) { on in apply(bundle, on: on && !forcedOff, controller: controller) }
    }

    static func apply(_ bundle: Store.Bundle, on: Bool, controller: AppController) {
        let m = controller.model
        var n = 0
        m.change { n = Store.merge(bundle, into: &$0, keepTriggers: true, enable: on) }
        m.add(.info, String(format: on ? L("Imported %d hotkeys, switched on.") : L("Imported %d hotkeys, switched off."), n))
    }

    /// A shareable file with a name, author, description and link shown before importing (H-A10.50).
    static func exportLibrary(controller: AppController) {
        let m = controller.model
        let items: [Item]; let groups: [HotkeyCore.Group]
        if let g = m.selectedGroup, let grp = m.doc.group(g) { items = m.doc.items(in: g); groups = [grp] }
        else if !m.selection.isEmpty { items = m.doc.items.filter { m.selection.contains($0.id) }; groups = [] }
        else { items = m.doc.items; groups = m.doc.groups }
        guard let f = TextPrompt.form(L("Export as a library"), fields: [L("Name"), L("Author"), L("Description"), L("Link (optional)")],
                                      info: String(format: L("%d hotkeys. People who import it see this first."), items.count)) else { return }
        let info = BundleInfo(name: f[0], author: f[1], description: f[2], link: f[3], appVersion: ShipController.appVersion)
        save(Store.Bundle(groups: groups, items: items, info: info), name: f[0].isEmpty ? L("Hotkey library") : f[0], controller: controller)
    }
}
