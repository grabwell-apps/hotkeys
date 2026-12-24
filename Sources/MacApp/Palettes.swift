import AppKit
import HotkeyCore
import SwiftUI

/// Floating palettes of clickable hotkeys: one per group that asks for it (while the group is active, or from
/// launch), palette groups shown for one pick, and ad-hoc palettes from an action (H-A1.83, H-A3.16, H-A5.186,
/// H-A5.187, H-A9.56–H-A9.59, H-A9.65).
final class Palettes: NSObject, NSWindowDelegate {
    static let shared = Palettes()
    private var panels: [String: NSPanel] = [:]
    private(set) var shown: [String: PaletteSource] = [:]
    private var oneShot: Set<String> = []
    private var hiddenUntilSwitch = false
    private var allHidden = false
    weak var controller: AppController?

    static func key(_ s: PaletteSource) -> String {
        switch s {
        case .group(let g): return "group:" + g.uuidString
        case .activeHotkeys: return "active"
        case .allHotkeys: return "all"
        case .items(let ids): return "items:" + ids.map(\.uuidString).joined(separator: ",")
        }
    }

    /// The hotkeys a palette lists, in palette order with dividers (H-A9.57).
    static func items(_ s: PaletteSource, model: AppModel, front: RunningApp?) -> [Item] {
        let doc = model.doc
        let list: [Item]
        switch s {
        case .group(let g): list = doc.items(in: g)
        case .allHotkeys: list = doc.items
        case .items(let ids): list = ids.compactMap { model.item($0) }
        case .activeHotkeys:
            list = doc.items.filter { it in
                guard it.enabled, let g = doc.group(it.group), g.enabled else { return false }
                return g.scope.resolved(doc.appGroups).allows(front) && it.scope.resolved(doc.appGroups).allows(front)
            }
        }
        return PaletteOrder.sorted(list).filter { PaletteOrder.isDivider($0) || !$0.options.hideFromCheatSheet }
    }

    static func title(_ s: PaletteSource, model: AppModel) -> String {
        switch s {
        case .group(let g): return model.doc.group(g)?.name ?? L("Palette")
        case .activeHotkeys: return L("Hotkeys Here")
        case .allHotkeys: return L("All Hotkeys")
        case .items: return L("Palette")
        }
    }

    func show(_ s: PaletteSource, _ c: AppController, forOnePick: Bool) {
        controller = c
        let k = Palettes.key(s)
        shown[k] = s
        if forOnePick { oneShot.insert(k) } else { oneShot.remove(k) }
        allHidden = false; hiddenUntilSwitch = false
        let model = c.model
        let front = c.host.reader.frontApp()
        let items = Palettes.items(s, model: model, front: front)
        if System.selfTest {
            return System.record("palette \(Palettes.title(s, model: model)): " + items.map { PaletteOrder.isDivider($0) ? "—" : PaletteOrder.title($0.name) }.joined(separator: ", "))
        }
        let st = model.doc.settings.palettes
        var position = HotkeyCore.Settings.HUDPosition.topRight
        if case .group(let g) = s, let p = model.doc.group(g)?.palette { position = p.position }
        let view = PaletteView(source: s, title: Palettes.title(s, model: model), model: model, controller: c) { [weak self] in self?.picked(k) }
        let host = NSHostingController(rootView: view)
        let p = panels[k] ?? makePanel(titled: st.showTitle)
        panels[k] = p
        p.contentViewController = host
        p.title = Palettes.title(s, model: model)
        p.alphaValue = st.opacity
        let size = host.view.fittingSize
        p.setContentSize(NSSize(width: max(180, size.width), height: min(size.height, 640)))
        if p.frame.origin == .zero || !p.isVisible { p.setFrameOrigin(Feedback.shared.origin(for: p.frame.size, position: position)) }
        p.orderFrontRegardless()
    }

    func hide(_ s: PaletteSource) { hide(key: Palettes.key(s)) }

    private func hide(key k: String) {
        shown[k] = nil; oneShot.remove(k)
        if System.selfTest { return System.record("palette hidden \(k.hasPrefix("group:") ? "group" : k)") }
        panels[k]?.orderOut(nil)
    }

    /// A pick closes palettes shown for one pick (H-A3.16).
    private func picked(_ k: String) {
        guard let s = shown[k] else { return }
        let closes: Bool = {
            if oneShot.contains(k) { return true }
            if case .group(let g) = s { return controller?.model.doc.group(g)?.palette.closeAfterPick == true && controller?.model.doc.group(g)?.mode.activation == .palette }
            return false
        }()
        if closes {
            hide(key: k)
            if case .group(let g) = s { controller?.host.engineCall { e, t in e.setMode(g, .off, time: t) } }
        }
    }

    /// Show, hide or toggle every palette, or hide them until the next app switch (H-A5.187, H-A9.59).
    func change(_ ch: PalettesChange, _ c: AppController) {
        controller = c
        switch ch {
        case .show: allHidden = false; hiddenUntilSwitch = false; refresh(c)
        case .hide: allHidden = true; hideAllPanels()
        case .toggle: if allHidden || shown.isEmpty { allHidden = false; refresh(c) } else { allHidden = true; hideAllPanels() }
        case .hideUntilAppSwitch: hiddenUntilSwitch = true; hideAllPanels()
        }
        if System.selfTest { System.record("palettes \(ch.rawValue)") }
    }

    private func hideAllPanels() {
        if !System.selfTest { panels.values.forEach { $0.orderOut(nil) } }
    }

    /// Group palettes that should be on screen now: shown at launch, or while the group is active (H-A9.56, H-A9.65).
    func refresh(_ c: AppController) {
        controller = c
        guard !allHidden, !hiddenUntilSwitch else { return }
        let model = c.model
        let modesOn = Set(model.engineState.modes)
        // Apps listed in Settings › Apps & Context › “Left alone” never get palettes over them (H-A11.47).
        let leftAlone = c.host.reader.frontApp().map { f in model.doc.settings.context.excludedApps.contains { $0.matches(f) } } ?? false
        for g in model.doc.groups where g.palette.whileActive || g.palette.atLaunch {
            let active: Bool = {
                guard g.enabled, !leftAlone else { return false }
                if g.palette.atLaunch { return true }
                if g.mode.isMode { return modesOn.contains(g.id) }
                return g.scope.resolved(model.doc.appGroups).allows(c.host.reader.frontApp())
            }()
            let k = Palettes.key(.group(g.id))
            if active, shown[k] == nil { show(.group(g.id), c, forOnePick: false) }
            else if !active, shown[k] != nil, !oneShot.contains(k) { hide(key: k) }
        }
    }

    func frontAppChanged(_ c: AppController) {
        if hiddenUntilSwitch { hiddenUntilSwitch = false; if !System.selfTest { for (k, p) in panels where shown[k] != nil { p.orderFrontRegardless() } } }
        refresh(c)
    }

    /// A palette group's mode went on or off (H-A10.4).
    func modeChanged(_ id: UUID, on: Bool, _ c: AppController) {
        guard let g = c.model.doc.group(id) else { return }
        if g.mode.activation == .palette {
            if on { show(.group(id), c, forOnePick: true) } else if shown[Palettes.key(.group(id))] != nil { hide(.group(id)) }
        } else {
            refresh(c)
        }
    }

    private func makePanel(titled: Bool) -> NSPanel {
        var style: NSWindow.StyleMask = [.nonactivatingPanel, .utilityWindow, .closable]
        style.insert(titled ? .titled : .borderless)
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 220, height: 200), styleMask: style, backing: .buffered, defer: true)
        p.isFloatingPanel = true
        p.level = .floating
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.delegate = self
        return p
    }

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSPanel, let k = panels.first(where: { $0.value === w })?.key else { return }
        shown[k] = nil; oneShot.remove(k)
    }
}

struct PaletteView: View {
    let source: PaletteSource
    let title: String
    let model: AppModel
    let controller: AppController
    let picked: () -> Void
    @State private var away = false

    var body: some View {
        let st = model.doc.settings.palettes
        let items = Palettes.items(source, model: model, front: controller.host.reader.frontApp())
        let modesOn = Set(model.engineState.modes)
        SwiftUI.Group {
            if items.isEmpty {
                Text(L("No hotkeys here")).foregroundStyle(.secondary).padding()
            } else if st.style == .grid {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(96)), count: max(st.columns, 2)), spacing: 6) {
                    ForEach(items.filter { !PaletteOrder.isDivider($0) }) { it in button(it, modesOn: modesOn, grid: true) }
                }
                .padding(8)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(items) { it in
                        if PaletteOrder.isDivider(it) { Divider().padding(.vertical, 2) } else { button(it, modesOn: modesOn, grid: false) }
                    }
                }
                .padding(6)
            }
        }
        .font(.system(size: CGFloat(st.fontSize)))
        .fixedSize()
        // Taller than the screen allows: the list scrolls rather than being cut off (layout rule).
        .modifier(ScrollIfTall(tall: Double(items.count) * Double(st.fontSize + 12) / Double(st.style == .grid ? max(st.columns, 2) : 1) > 600))
        .opacity(st.shrinkWhenAway && away ? 0.35 : 1)
        .onHover { away = !$0 }
    }

    /// Click runs it; ⌥-click opens it in the editor; a check mark shows a mode or toggle that's on (H-A5.218, H-A9.57).
    private func button(_ it: Item, modesOn: Set<UUID>, grid: Bool) -> some View {
        let st = model.doc.settings.palettes
        let first = it.actions.first(where: \.enabled)?.action
        let isOn: Bool = {
            if case .mode(let g, _) = first { return modesOn.contains(g) }
            if case .setEnabled(let id, let isGroup, _) = first { return isGroup ? model.doc.group(id)?.enabled == true : model.item(id)?.enabled == true }
            return false
        }()
        let label = SwiftUI.Group {
            if grid {
                VStack(spacing: 3) {
                    if st.showIcons, let a = first { Image(systemName: it.options.icon.isEmpty ? ActionTitles.title(a).1 : it.options.icon).font(.title3) }
                    Text(PaletteOrder.title(it.name)).lineLimit(2).multilineTextAlignment(.center)
                    if st.showHotkeys, let t = it.triggers.first(where: \.enabled) { Text(t.display).font(.caption2).foregroundStyle(.secondary) }
                }
                .frame(width: 88, height: 64)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark").opacity(isOn ? 1 : 0).font(.caption)
                    if st.showIcons, let a = first { Image(systemName: it.options.icon.isEmpty ? ActionTitles.title(a).1 : it.options.icon).frame(width: 16) }
                    Text(PaletteOrder.title(it.name)).lineLimit(1)
                    Spacer(minLength: 12)
                    if st.showHotkeys, let t = it.triggers.first(where: \.enabled) { Text(t.display).foregroundStyle(.secondary) }
                }
                .frame(minWidth: 160)
            }
        }
        return Button {
            if NSEvent.modifierFlags.contains(.option) {
                controller.windows.showMain(); model.selectedItem = it.id
            } else {
                picked()
                controller.runnerRun(it.id)
            }
        } label: { label.contentShape(Rectangle()) }
            .buttonStyle(.borderless)
            .disabled(!it.enabled)
            .help(it.notes.isEmpty ? L("⌥-click to edit") : it.notes)
    }
}

// MARK: - Run by name

/// A Spotlight-like box over our hotkeys, the front app's menus and the Mac's apps (H-A5.20, H-A5.34, H-A5.188,
/// H-A9.33, H-A9.61, H-A9.80). Return runs, ⌥Return edits, text after " > " is passed to the hotkey as {query}.
final class RunByName: NSObject, NSWindowDelegate {
    static let shared = RunByName()
    private var panel: KeyPanel?
    let state = RunByNameState()

    func show(_ c: AppController) {
        state.query = ""; state.index = 0
        state.menuPaths = []
        state.app = c.host.reader.frontApp()
        if System.selfTest { return System.record("run by name open") }
        if let a = state.app, let pid = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == a.bundleID })?.processIdentifier,
           System.accessibilityGranted {
            DispatchQueue.global(qos: .userInitiated).async {
                let paths = MenuShortcuts.readPaths(pid: pid)
                DispatchQueue.main.async { self.state.menuPaths = paths }
            }
        }
        state.apps = RunByName.installedApps()
        let p = panel ?? {
            let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 360), styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                             backing: .buffered, defer: true)
            p.titleVisibility = .hidden; p.titlebarAppearsTransparent = true
            p.level = .modalPanel; p.isMovableByWindowBackground = true; p.delegate = self
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            return p
        }()
        panel = p
        p.contentViewController = NSHostingController(rootView: RunByNameView(state: state, model: c.model, controller: c))
        p.setContentSize(NSSize(width: 560, height: 360))
        p.center()
        p.makeKeyAndOrderFront(nil)
    }

    func close() { panel?.orderOut(nil) }
    func windowDidResignKey(_ notification: Notification) { close() }

    static func installedApps() -> [AppRef] {
        let fm = FileManager.default
        var out: [AppRef] = []
        for dir in ["/Applications", "/System/Applications", "/System/Applications/Utilities", fm.homeDirectoryForCurrentUser.path + "/Applications"] {
            for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where name.hasSuffix(".app") {
                let path = dir + "/" + name
                guard let b = Bundle(path: path)?.bundleIdentifier else { continue }
                out.append(AppRef(bundleID: b, name: String(name.dropLast(4)), path: path))
            }
        }
        return out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// What the box finds: hotkeys first (aliases, then names that start with the text, then the rest), then
    /// menu commands, then apps.
    enum Hit: Hashable {
        case item(UUID)
        case menu([String])
        case app(AppRef)
    }

    static func hits(_ text: String, model: AppModel, menus: [[String]], apps: [AppRef]) -> [Hit] {
        let q = text.components(separatedBy: " > ")[0].trimmingCharacters(in: .whitespaces).lowercased()
        let items = model.doc.items.filter { !PaletteOrder.isDivider($0) }
        guard !q.isEmpty else {
            return items.sorted { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }.prefix(12).map { .item($0.id) }
        }
        let alias = items.filter { !$0.options.alias.isEmpty && $0.options.alias.lowercased() == q }
        let starts = items.filter { !alias.contains($0) && $0.name.lowercased().hasPrefix(q) }
        let rest = items.filter { !alias.contains($0) && !starts.contains($0) && ListQuery(q).matches($0, model.doc, triggerWords: SearchText.triggerWords) }
        var out: [Hit] = (alias + starts + rest).map { .item($0.id) }
        out += menus.filter { $0.joined(separator: " ").lowercased().contains(q) }.prefix(20).map { .menu($0) }
        out += apps.filter { $0.name.lowercased().contains(q) }.prefix(10).map { .app($0) }
        return out
    }

    /// The value after " > ", passed as {query}.
    static func value(_ text: String) -> String? {
        let parts = text.components(separatedBy: " > ")
        return parts.count > 1 ? parts.dropFirst().joined(separator: " > ") : nil
    }

    static func run(_ h: Hit, text: String, edit: Bool, c: AppController) {
        RunByName.shared.close()
        switch h {
        case .item(let id):
            if edit { c.windows.showMain(); c.model.selectedItem = id; return }
            guard let it = c.model.item(id) else { return }
            let svc = c.pendingServiceText; c.pendingServiceText = nil
            c.runner.run(it, value: value(text) ?? svc, vars: svc.map { ["ServiceText": $0, "TriggerValue": $0] } ?? [:])
        case .menu(let path):
            let front = NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == RunByName.shared.state.app?.bundleID }
            let press = { if let err = System.pressMenu(path, in: front) { c.model.add(.failed, err) } }
            if System.selfTest { press() } else { front?.activate(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: press) }
        case .app(let a):
            System.openApp(a) { err in if let err { c.model.add(.failed, err) } }
        }
    }
}

@Observable
final class RunByNameState {
    var query = ""
    var index = 0
    var app: RunningApp?
    var menuPaths: [[String]] = []
    var apps: [AppRef] = []
}

struct RunByNameView: View {
    @Bindable var state: RunByNameState
    let model: AppModel
    let controller: AppController
    @FocusState private var focused: Bool

    var body: some View {
        let hits = RunByName.hits(state.query, model: model, menus: state.menuPaths, apps: state.apps)
        VStack(spacing: 0) {
            TextField(L("Run a hotkey, menu command or app"), text: $state.query)
                .textFieldStyle(.plain).font(.title2).padding(14).focused($focused)
                .onSubmit { if hits.indices.contains(state.index) { RunByName.run(hits[state.index], text: state.query, edit: NSEvent.modifierFlags.contains(.option), c: controller) } }
                .onChange(of: state.query) { state.index = 0 }
            Divider()
            if hits.isEmpty {
                Text(L("Nothing matches")).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List(Array(hits.enumerated()), id: \.offset) { i, h in
                        row(h).id(i)
                            .listRowBackground(i == state.index ? Color.accentColor.opacity(0.25) : .clear)
                            .onTapGesture { RunByName.run(h, text: state.query, edit: false, c: controller) }
                    }
                    .onChange(of: state.index) { proxy.scrollTo(state.index) }
                }
            }
            Text(L("Return runs · ⌥Return edits · text after “ > ” is passed to the hotkey · Esc closes"))
                .font(.caption).foregroundStyle(.secondary).padding(6)
        }
        .onAppear { focused = true }
        .onKeyPress(.downArrow) { state.index = min(state.index + 1, max(hits.count - 1, 0)); return .handled }
        .onKeyPress(.upArrow) { state.index = max(state.index - 1, 0); return .handled }
        // ⌃N/⌃P or ⌃J/⌃K as set in Settings (H-A3.43).
        .onKeyPress(keys: ["n", "p", "j", "k"]) { press in
            guard press.modifiers == .control else { return .ignored }
            let keys = model.doc.settings.listKeys
            let down: Bool
            switch (keys, press.characters) {
            case (.emacs, "n"), (.vim, "j"): down = true
            case (.emacs, "p"), (.vim, "k"): down = false
            default: return .ignored
            }
            state.index = down ? min(state.index + 1, max(hits.count - 1, 0)) : max(state.index - 1, 0)
            return .handled
        }
        .onKeyPress(.escape) { RunByName.shared.close(); return .handled }
    }

    @ViewBuilder private func row(_ h: RunByName.Hit) -> some View {
        switch h {
        case .item(let id):
            if let it = model.item(id) {
                HStack {
                    Image(systemName: it.actions.first.map { ActionTitles.title($0.action).1 } ?? "bolt").frame(width: 18)
                    Text(it.name)
                    if !it.options.alias.isEmpty { Text(it.options.alias).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    // Often run from here but no shortcut yet: suggest one (H-A9.32).
                    if it.useCount >= 5, !it.triggers.contains(where: { if case .hotkey = $0.kind { return true }; return false }) {
                        Text(L("Often used: give it a shortcut?")).font(.caption).foregroundStyle(.orange)
                    }
                    if let t = it.triggers.first(where: \.enabled) { KeyCap(t.display) }
                }
                .foregroundStyle(it.enabled ? .primary : .secondary)
            }
        case .menu(let p):
            HStack { Image(systemName: "filemenu.and.selection").frame(width: 18); Text(p.joined(separator: " ▸ ")); Spacer(); Text(L("Menu")).font(.caption).foregroundStyle(.secondary) }
        case .app(let a):
            HStack { Image(systemName: "app").frame(width: 18); Text(a.name); Spacer(); Text(L("App")).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

// MARK: - The front app's shortcuts as a pop-up menu

/// Every menu command of the front app that has a shortcut, in its menus, popped up at the pointer (H-A5.35,
/// H-A5.36, H-A9.68).
enum AppShortcutsMenu {
    static func build(_ shortcuts: [MenuShortcut], app: NSRunningApplication?, model: AppModel) -> NSMenu {
        let root = NSMenu()
        var subs: [String: NSMenu] = [:]
        for s in shortcuts where s.path.count >= 2 && s.path[0] != "Apple" {
            let top = s.path[0]
            let menu = subs[top] ?? {
                let m = NSMenu(title: top)
                let it = NSMenuItem(title: top, action: nil, keyEquivalent: "")
                it.submenu = m; root.addItem(it); subs[top] = m
                return m
            }()
            let item = MenuClosureItem(title: s.path.dropFirst().joined(separator: " ▸ ") + "\t" + s.combo.display) {
                if let err = System.pressMenu(s.path, in: app) { model.add(.failed, err) }
            }
            menu.addItem(item)
        }
        if root.items.isEmpty { root.addItem(NSMenuItem(title: L("No menu shortcuts found"), action: nil, keyEquivalent: "")) }
        return root
    }

    static func show(_ c: AppController) -> String? {
        let front = c.host.reader.frontApp()
        if System.selfTest {
            let m = build(MenuShortcuts.shared.shortcuts, app: nil, model: c.model)
            System.record("app shortcuts menu \(front?.name ?? "-"): " + m.items.map(\.title).joined(separator: ", "))
            return nil
        }
        guard System.accessibilityGranted else { return L("Allow Accessibility to read the app's menus.") }
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == front?.bundleID }) else { return L("No app is in front.") }
        let list = MenuShortcuts.read(pid: app.processIdentifier)
        let m = build(list, app: app, model: c.model)
        m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        return nil
    }
}

/// A menu item that runs a closure.
final class MenuClosureItem: NSMenuItem {
    private let run: () -> Void
    init(title: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(go), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func go() { run() }
}

struct ScrollIfTall: ViewModifier {
    let tall: Bool
    func body(content: Content) -> some View {
        if tall { ScrollView { content }.frame(height: 600) } else { content }
    }
}
