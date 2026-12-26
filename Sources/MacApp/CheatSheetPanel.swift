import AppKit
import HotkeyCore
import SwiftUI

/// Where the cheat sheet's lines come from: the front app's menus, our hotkeys that work there, the system's,
/// lists the user keeps, short built-in lists and other tools' config files (H-A4.20, H-A9.1, H-A9.3, H-A9.9,
/// H-A9.15–H-A9.18).
enum CheatSheetSources {
    /// For the self-test: stands in for ~/.skhdrc.
    static var testSkhd: String?

    static func entries(model: AppModel, front: RunningApp?, menu: [MenuShortcut]) -> [ShortcutEntry] {
        let s = model.doc.settings.cheatSheet, doc = model.doc
        var out: [ShortcutEntry] = []
        let bundle = front?.bundleID
        if s.showMenuShortcuts {
            for m in menu where !m.path.isEmpty {
                if !s.includeAppleMenu, m.path.first == "Apple" { continue }
                out.append(ShortcutEntry(title: m.path.dropFirst().joined(separator: " ▸ "), keys: m.combo.display, mods: m.combo.mods,
                                         group: m.path[0], source: .menu, bundleID: bundle, menuPath: m.path))
            }
        }
        out += CuratedShortcuts.entries(for: bundle).filter { c in !out.contains { $0.keys == c.keys } }
        if s.showUserLists {
            for l in doc.shortcutLists where l.app == nil || l.app?.bundleID == bundle {
                for e in l.entries where !e.title.isEmpty && !e.combo.isBlank {
                    out.append(ShortcutEntry(title: e.title, keys: e.combo.display, mods: e.combo.mods, group: e.group.isEmpty ? l.name : e.group,
                                             source: .userList, bundleID: l.app?.bundleID))
                }
            }
        }
        if s.showOurHotkeys { out += ours(doc, front: front) }
        if s.showSystemShortcuts {
            out += SystemShortcuts.all.map { ShortcutEntry(title: $0.name, keys: $0.combo.display, mods: $0.combo.mods, group: "macOS: " + $0.category, source: .system) }
        }
        if let text = testSkhd ?? skhdText() { out += SkhdConfig.entries(text) }
        return out
    }

    /// Our hotkeys that work in the front app, by group; turned-off ones dimmed (H-A9.1, H-A9.2).
    static func ours(_ doc: HotkeyCore.Document, front: RunningApp?) -> [ShortcutEntry] {
        var out: [ShortcutEntry] = []
        for it in doc.items where !it.options.hideFromCheatSheet {
            guard let g = doc.group(it.group) else { continue }
            guard g.scope.resolved(doc.appGroups).allows(front), it.scope.resolved(doc.appGroups).allows(front) else { continue }
            for t in it.triggers {
                let mods: Mods
                switch t.kind {
                case .hotkey(let c): mods = c.mods
                case .modifierOnly(let m): mods = m.mods
                case .sequence, .simultaneous, .withHeld, .typed, .abbreviation: mods = []
                case .mouse(let m): mods = m.mods
                case .touch(let g): mods = g.mods
                case .condition, .event, .screenEdge, .when: continue
                }
                out.append(ShortcutEntry(title: it.options.cheatLabel.isEmpty ? it.name : it.options.cheatLabel, keys: t.display, mods: mods,
                                         group: "Grabwell Hotkeys: " + g.name, source: .ours,
                                         enabled: it.enabled && t.enabled && g.enabled, item: it.id))
            }
        }
        return out
    }

    static func skhdText() -> String? {
        guard !System.selfTest else { return nil }
        let home = FileManager.default.homeDirectoryForCurrentUser
        for p in [".skhdrc", ".config/skhd/skhdrc"] {
            if let t = try? String(contentsOf: home.appendingPathComponent(p), encoding: .utf8) { return t }
        }
        return nil
    }
}

/// The overlay: a wide panel in the middle of the screen with the shortcuts in columns. It's built once at launch
/// so it opens at once (H-A11.91), never takes focus while a modifier is held, and takes the keyboard for typing
/// to filter when opened by its shortcut or kept open (H-A9.5, H-A9.8).
final class CheatSheetPanel: NSObject, NSWindowDelegate {
    static let shared = CheatSheetPanel()
    private var panel: KeyPanel?
    private(set) var isShown = false
    private(set) var byHold = false
    let state = CheatSheetState()
    weak var controller: AppController?

    /// Builds the panel ahead of time.
    func prepare(_ controller: AppController) {
        self.controller = controller
        guard !System.selfTest, panel == nil else { return }
        panel = makePanel()
    }

    func toggle(_ c: AppController) { isShown ? hide() : show(c, byHold: false) }

    func show(_ c: AppController, byHold: Bool) {
        controller = c
        let model = c.model, s = model.doc.settings.cheatSheet
        let front = c.host.reader.frontApp()
        if let f = front, s.excludedApps.contains(where: { $0.matches(f) }) {
            model.add(.info, String(format: L("The cheat sheet is off in %@."), f.name))
            c.host.engine.cheatSheetClosed()
            return
        }
        state.app = front
        state.query = ""
        state.accessDenied = !System.accessibilityGranted
        state.menu = System.selfTest ? MenuShortcuts.shared.shortcuts : []
        state.reload(model)
        isShown = true
        self.byHold = byHold
        if System.selfTest {
            let shown = CheatSheetFilter.arrange(state.entries, s)
            System.record("cheat sheet \(front?.name ?? "-"): \(shown.count) entries")
            return
        }
        if let f = front, let pid = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == f.bundleID })?.processIdentifier,
           System.accessibilityGranted {
            DispatchQueue.global(qos: .userInitiated).async {
                let list = MenuShortcuts.read(pid: pid, limit: max(200, s.maxItems * 3))
                DispatchQueue.main.async { self.state.menu = list; self.state.reload(model) }
            }
        }
        let p = panel ?? makePanel()
        panel = p
        p.contentViewController = NSHostingController(rootView: CheatSheetView(state: state, model: model, controller: c))
        p.alphaValue = s.opacity
        let screen = (s.onPointerScreen ? NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } : nil) ?? NSScreen.main
        let f = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: f.width * CGFloat(min(max(s.widthPercent, 30), 100)) / 100,
                          height: f.height * CGFloat(min(max(s.heightPercent, 30), 100)) / 100)
        p.setFrame(NSRect(x: f.midX - size.width / 2, y: f.midY - size.height / 2, width: size.width, height: size.height), display: true)
        if byHold && !s.persistent { p.orderFrontRegardless() } else { p.makeKeyAndOrderFront(nil) }
    }

    /// The hold was released: closes unless set to stay (H-A9.5).
    func released(_ c: AppController) {
        guard isShown, byHold, !c.model.doc.settings.cheatSheet.persistent else { return }
        hide()
    }

    func hide() {
        guard isShown else { return }
        isShown = false
        controller?.host.engine.cheatSheetClosed()
        if System.selfTest { return System.record("cheat sheet hidden") }
        panel?.orderOut(nil)
    }

    /// Clicking outside closes it (H-A9.5).
    func windowDidResignKey(_ notification: Notification) { if isShown, !byHold || controller?.model.doc.settings.cheatSheet.persistent == true { hide() } }

    private func makePanel() -> KeyPanel {
        let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                         backing: .buffered, defer: true)
        p.titleVisibility = .hidden; p.titlebarAppearsTransparent = true
        p.standardWindowButton(.closeButton)?.isHidden = true
        p.standardWindowButton(.miniaturizeButton)?.isHidden = true
        p.standardWindowButton(.zoomButton)?.isHidden = true
        p.level = .modalPanel
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isMovableByWindowBackground = false
        p.hidesOnDeactivate = false
        p.delegate = self
        return p
    }

    // MARK: Actions from the overlay

    func exportMarkdown(_ model: AppModel) {
        let title = state.app?.name ?? L("Shortcuts")
        let md = HotkeyTable.markdown(title: title, CheatSheetFilter.arrange(state.entries, model.doc.settings.cheatSheet, query: state.query))
        if System.selfTest { System.record("export markdown \(title) \(md.split(separator: "\n").count) lines"); return }
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let url = folder.appendingPathComponent("\(title) shortcuts.md")
        do {
            try md.write(to: url, atomically: true, encoding: .utf8)
            System.notify(title: L("Shortcuts saved"), body: url.lastPathComponent)
            model.add(.info, String(format: L("Saved the shortcuts of %@ to %@."), title, url.path))
            System.reveal(url)
        } catch {
            model.add(.failed, String(format: L("Couldn't save the shortcuts: %@"), error.localizedDescription))
        }
    }

    func copyTable(_ model: AppModel) {
        let tsv = HotkeyTable.tsv(HotkeyTable.rows(model.doc))
        System.clipboardText = tsv
        if System.selfTest { System.record("copied table \(tsv.split(separator: "\n").count) lines") }
        Feedback.shared.hud(L("All hotkeys copied as a table"), model: model)
    }
}

@Observable
final class CheatSheetState {
    var app: RunningApp?
    var query = ""
    var menu: [MenuShortcut] = []
    var entries: [ShortcutEntry] = []
    var accessDenied = false
    func reload(_ model: AppModel) { entries = CheatSheetSources.entries(model: model, front: app, menu: menu) }
}

struct CheatSheetView: View {
    @Bindable var state: CheatSheetState
    let model: AppModel
    let controller: AppController
    @FocusState private var searchFocused: Bool
    @State private var showInfo = false

    private var settings: CheatSheetSettings { model.doc.settings.cheatSheet }

    var body: some View {
        let list = CheatSheetFilter.arrange(state.entries, settings, query: state.query)
        VStack(spacing: 0) {
            header
            Divider()
            if list.isEmpty {
                emptyText.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                    let held = settings.highlightHeld ? System.heldModifiers : Mods()
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .top), count: min(max(settings.columns, 1), 7)),
                                  alignment: .leading, spacing: 16) {
                            ForEach(CheatSheetFilter.grouped(list), id: \.0) { group, es in
                                CheatGroupView(title: group, entries: es, held: held, settings: settings, model: model, controller: controller)
                            }
                        }
                        .padding(16)
                    }
                }
            }
            Divider()
            commandBar
        }
        .background(.regularMaterial)
        .onKeyPress(.escape) {
            // Esc clears the text first, then closes (H-A9.8).
            if !state.query.isEmpty { state.query = ""; return .handled }
            CheatSheetPanel.shared.hide(); return .handled
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            if settings.showAppIcon, let b = state.app?.bundleID, let p = NSWorkspace.shared.urlForApplication(withBundleIdentifier: b) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: p.path)).resizable().frame(width: 28, height: 28)
            }
            Text(state.app?.name ?? L("Shortcuts")).font(.title2.weight(.semibold))
            Spacer()
            TextField(L("Type to filter"), text: $state.query).textFieldStyle(.roundedBorder).frame(maxWidth: 260).focused($searchFocused)
            Button { showInfo.toggle() } label: { Image(systemName: "info.circle") }.buttonStyle(.borderless)
                .popover(isPresented: $showInfo) {
                    Text(L("Shortcuts come from the app's own menus, your hotkeys, your lists and short built-in lists written from the apps' public help. Apps change; some shortcuts may be missing or out of date."))
                        .frame(width: 280).padding()
                }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .onAppear { searchFocused = !CheatSheetPanel.shared.byHold || settings.persistent }
    }

    @ViewBuilder private var emptyText: some View {
        VStack(spacing: 8) {
            if !state.query.isEmpty {
                Text(L("No results")).font(.title3).foregroundStyle(.secondary)
                Button(L("Clear")) { state.query = "" }
            } else if state.accessDenied {
                Text(L("Allow Accessibility to see the app's menu shortcuts.")).foregroundStyle(.secondary)
                Button(L("Open Privacy Settings…")) { System.open(.accessibility) }
            } else {
                Text(String(format: L("No shortcuts found for %@."), state.app?.name ?? L("this app"))).foregroundStyle(.secondary)
                Text(L("Some apps draw their own menus, which macOS can't read. Add a list in Settings ▸ Cheat Sheet.")).font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    /// Quick toggles, settings and export (H-A9.13, H-A9.14, H-A11.48).
    private var commandBar: some View {
        HStack(spacing: 12) {
            Toggle(L("macOS shortcuts"), isOn: setting(\.showSystemShortcuts))
            Toggle(L("Turned off"), isOn: setting(\.showDisabled))
            Toggle(L("Hide ones I know"), isOn: setting(\.hideKnown))
            Spacer()
            Button(L("Export as Markdown")) { CheatSheetPanel.shared.exportMarkdown(model) }
            Button(L("Copy All Hotkeys as a Table")) { CheatSheetPanel.shared.copyTable(model) }
            Button(L("Settings…")) { CheatSheetPanel.shared.hide(); controller.windows.showSettings() }
            Button(L("Close")) { CheatSheetPanel.shared.hide() }
        }
        .toggleStyle(.checkbox).buttonStyle(.borderless).font(.caption)
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private func setting(_ k: WritableKeyPath<CheatSheetSettings, Bool>) -> Binding<Bool> {
        Binding(get: { model.doc.settings.cheatSheet[keyPath: k] }, set: { v in model.change { $0.settings.cheatSheet[keyPath: k] = v }; state.reload(model) })
    }
}

struct CheatGroupView: View {
    let title: String
    let entries: [ShortcutEntry]
    let held: Mods
    let settings: CheatSheetSettings
    let model: AppModel
    let controller: AppController
    @State private var collapsed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Button { collapsed.toggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: collapsed ? "chevron.right" : "chevron.down").font(.caption2)
                    Text(title).font(.headline)
                }
            }
            .buttonStyle(.plain)
            if !collapsed {
                ForEach(entries) { e in row(e) }
            }
        }
    }

    private func row(_ e: ShortcutEntry) -> some View {
        let lit = settings.highlightHeld && e.uses(held, exactly: !settings.highlightAtLeast)
        let pinned = settings.pinned.contains(e.key)
        return HStack(spacing: 6) {
            Text(e.keys).font(.system(.body, design: .rounded).weight(.semibold))
                .foregroundStyle(settings.colourKeys ? CheatColours.colour(e.mods) : .primary)
                .frame(minWidth: 64, alignment: .trailing)
            Text(e.title).lineLimit(1).truncationMode(.middle)
            if pinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary) }
            Spacer(minLength: 0)
        }
        .opacity(e.enabled ? 1 : 0.4)
        .padding(.horizontal, 4).padding(.vertical, 1)
        .background(lit ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 4))
        .contextMenu {
            Button(pinned ? L("Unpin") : L("Pin to the Top")) { toggle(\.pinned, e.key) }
            Button(L("I Know This One")) { toggle(\.known, e.key) }
            if e.source == .menu {
                Button(L("Change This Shortcut…")) {
                    // App menu shortcuts are changed in Key Remapping ▸ App Shortcuts or in System Settings (H-A9.19).
                    CheatSheetPanel.shared.hide(); System.open(.shortcuts)
                }
            }
            if let id = e.item {
                Button(L("Run")) { CheatSheetPanel.shared.hide(); controller.runnerRun(id) }
                Button(L("Edit Hotkey…")) { CheatSheetPanel.shared.hide(); controller.windows.showMain(); model.selectedItem = id }
            }
        }
    }

    private func toggle(_ k: WritableKeyPath<CheatSheetSettings, [String]>, _ key: String) {
        model.change { d in
            if let i = d.settings.cheatSheet[keyPath: k].firstIndex(of: key) { d.settings.cheatSheet[keyPath: k].remove(at: i) }
            else { d.settings.cheatSheet[keyPath: k].append(key) }
        }
    }
}

/// Key colours by how many modifiers a shortcut uses, from a colour-blind-safe set (H-A9.7).
enum CheatColours {
    static func colour(_ m: Mods) -> Color {
        switch m.kinds.count {
        case 0: return .primary
        case 1: return Color(red: 0.0, green: 0.45, blue: 0.70)     // blue
        case 2: return Color(red: 0.80, green: 0.47, blue: 0.0)     // orange
        default: return Color(red: 0.80, green: 0.40, blue: 0.65)   // reddish purple
        }
    }
}
