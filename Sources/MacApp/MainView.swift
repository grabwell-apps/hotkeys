import AppKit
import HotkeyCore
import SwiftUI

/// Groups on the left, hotkeys in the middle, the selected hotkey's editor on the right (H-A10.10–H-A10.16).
struct MainView: View {
    @Bindable var model: AppModel
    let controller: AppController
    @FocusState private var searchFocused: Bool
    @State private var editingGroup: UUID?
    @State private var showingExamples = false
    @State private var showingWizard = false

    var body: some View {
        VStack(spacing: 0) {
            Banners(model: model, controller: controller)
            NavigationSplitView {
                sidebar.navigationSplitViewColumnWidth(min: 170, ideal: 200, max: 280)
            } content: {
                itemList.navigationSplitViewColumnWidth(min: 240, ideal: 300, max: 420)
            } detail: {
                if model.selection.count > 1 {
                    MultiSelectionView(model: model)
                } else if let id = model.selectedItem, model.item(id) != nil {
                    ItemEditor(model: model, controller: controller, id: id).id(id)
                } else {
                    EmptyDetail(model: model)
                }
            }
        }
        .searchable(text: $model.search, placement: .toolbar, prompt: L("Search names, shortcuts, actions"))
        .searchSuggestions {
            // Recent searches and the qualifiers (H-A9.25).
            if model.search.isEmpty {
                ForEach(model.recentSearches, id: \.self) { s in Label(s, systemImage: "clock").searchCompletion(s) }
                ForEach(["app:", "group:", "kind:", "key:", "name:"], id: \.self) { q in Text(q).searchCompletion(q) }
            }
        }
        .onSubmit(of: .search) { model.noteSearch() }
        .toolbar {
            ToolbarItemGroup {
                Toggle(isOn: Binding(get: { model.doc.settings.hotkeysEnabled && !model.safeStart }, set: { controller.setEnabled($0) })) {
                    Label(L("Hotkeys On"), systemImage: "power")
                }
                .toggleStyle(.switch)
                .help(L("Turn all hotkeys on or off"))
                Menu {
                    Button(L("Blank Hotkey")) { model.newItem() }
                    Button(L("Step by Step…")) { showingWizard = true }
                    Button(L("From Examples…")) { showingExamples = true }
                } label: { Label(L("New Hotkey"), systemImage: "plus") } primaryAction: { model.newItem() }
                    .help(L("New hotkey (⌘N); hold for more ways"))
            }
        }
        .sheet(item: Binding(get: { editingGroup.map(IDBox.init) }, set: { editingGroup = $0?.id })) { box in
            GroupSheet(model: model, id: box.id)
        }
        .sheet(isPresented: $showingExamples) { ExamplesView(model: model) }
        .sheet(isPresented: $showingWizard) { NewHotkeyWizard(model: model, controller: controller) }
        .onReceive(NotificationCenter.default.publisher(for: .showExamples)) { _ in showingExamples = true }
        .onReceive(NotificationCenter.default.publisher(for: .showWizard)) { _ in showingWizard = true }
        .onAppear { MenuShortcuts.shared.startWatching(); SearchModifierTyping.shared.start() }
    }

    // MARK: Sidebar

    /// An app entry: a group that works only in that app (H-A4.1). An app already there is just selected.
    private func addApp(_ a: AppRef) {
        if let g = model.doc.groups.first(where: { $0.scope.singleApp == a }) { model.selectedGroup = g.id; return }
        let id = model.newGroup()
        model.updateGroup(id) { $0.name = a.name; $0.icon = "app"; $0.scope = AppScope(.only, [a]) }
        model.selectedGroup = id
    }

    private var sidebar: some View {
        List(selection: Binding(get: { model.selectedGroup.map(GroupSel.group) ?? .all },
                                set: { model.selectedGroup = { if case .group(let g) = $0 { return g }; return nil }($0 ?? .all) })) {
            Label(L("All Hotkeys"), systemImage: "square.stack").tag(GroupSel.all)
                .badge(model.doc.items.count)
            // Apps (H-A4.1): a group that works only in one app is that app's entry.
            let appGroups = model.doc.groups.filter { !$0.isGlobal && $0.scope.singleApp != nil }
            if !appGroups.isEmpty {
                Section(L("Apps")) {
                    ForEach(appGroups) { g in
                        HStack {
                            AppBadge(app: g.scope.singleApp!).foregroundStyle(g.enabled ? .primary : .secondary)
                            Spacer()
                            Text("\(model.doc.items(in: g.id).count)").foregroundStyle(.secondary).font(.caption)
                        }
                        .tag(GroupSel.group(g.id))
                        .dropDestination(for: String.self) { ids, _ in moveDragged(ids, to: g.id) }
                        .contextMenu {
                            Button(L("Group Settings…")) { editingGroup = g.id }
                            Button(g.enabled ? L("Turn Group Off") : L("Turn Group On")) { model.updateGroup(g.id) { $0.enabled.toggle() } }
                            Button(L("New Hotkey for This App")) { model.newItem(in: g.id) }
                            Divider(); Button(L("Remove App…"), role: .destructive) { model.deleteGroup(g.id) }
                        }
                    }
                }
            }
            // Saved searches as smart groups (H-A10.5).
            if !model.doc.savedSearches.isEmpty {
                Section(L("Saved Searches")) {
                    ForEach(model.doc.savedSearches) { s in
                        Button { model.selectedGroup = nil; model.search = s.query } label: { Label(s.name, systemImage: "magnifyingglass") }
                            .buttonStyle(.plain)
                            .contextMenu { Button(L("Remove"), role: .destructive) { model.change { $0.savedSearches.removeAll { $0.id == s.id } } } }
                    }
                }
            }
            Section(L("Groups")) {
                ForEach(model.doc.groups.filter { $0.isGlobal || $0.scope.singleApp == nil }) { g in
                    HStack {
                        Label { Text(g.name) } icon: { Image(systemName: g.icon).foregroundStyle(g.enabled ? GroupColours.colour(g.color) : .secondary) }
                            .foregroundStyle(g.enabled ? .primary : .secondary)
                        Spacer()
                        Text("\(model.doc.items(in: g.id).count)").foregroundStyle(.secondary).font(.caption)
                    }
                    .tag(GroupSel.group(g.id))
                    // Hotkeys dragged onto a group move there (H-A10.1).
                    .dropDestination(for: String.self) { ids, _ in moveDragged(ids, to: g.id) }
                    .contextMenu {
                        Button(L("Group Settings…")) { editingGroup = g.id }
                        Button(g.enabled ? L("Turn Group Off") : L("Turn Group On")) { model.updateGroup(g.id) { $0.enabled.toggle() } }
                        Button(L("New Hotkey in Group")) { model.newItem(in: g.id) }
                        if !g.isGlobal { Divider(); Button(L("Delete Group…"), role: .destructive) { model.deleteGroup(g.id) } }
                    }
                }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            // An app dragged in from Finder gets its own entry (H-A4.1).
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, url.pathExtension == "app", let b = Bundle(url: url), let id = b.bundleIdentifier else { return }
                    let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
                    DispatchQueue.main.async { addApp(AppRef(bundleID: id, name: name, path: url.path)) }
                }
            }
            return true
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button { model.newGroup() } label: { Image(systemName: "plus") }.help(L("New group (⇧⌘N)"))
                Menu {
                    RunningAppsMenu { a in addApp(a) }
                    Button(L("Point at a Window…")) { PointAtWindow.pick { a in if let a { addApp(a) } } }
                    Button(L("Other…")) { if let a = AppPicker.pick() { addApp(a) } }
                } label: { Image(systemName: "app.badge") }
                    .menuStyle(.borderlessButton).fixedSize().help(L("Add an app with its own hotkeys"))
                Button { if let g = model.selectedGroup { editingGroup = g } } label: { Image(systemName: "slider.horizontal.3") }
                    .disabled(model.selectedGroup == nil).help(L("Group settings"))
                Spacer()
                Button { controller.windows.showRemaps() } label: {
                    Label(model.doc.remaps.isEmpty ? L("Key Remapping") : String(format: L("Key Remapping (%d)"), model.doc.remaps.filter(\.enabled).count),
                          systemImage: "keyboard")
                }
                .help(L("Remap keys, Caps Lock, function keys and app menu shortcuts (⇧⌘K)"))
            }
            .buttonStyle(.borderless).padding(8)
        }
    }

    // MARK: Item list

    /// The hotkeys a context-menu command acts on: the selection when the row is part of it, else that row.
    private func targets(_ id: UUID) -> Set<UUID> { model.selection.contains(id) ? model.selection : [id] }

    /// Dragged hotkeys (the selection when the dragged one is part of it) move to a group.
    private func moveDragged(_ ids: [String], to group: UUID) -> Bool {
        var move = Set(ids.compactMap(UUID.init))
        if let first = move.first, model.selection.contains(first) { move = model.selection }
        guard !move.isEmpty else { return false }
        for id in move { model.updateItem(id) { if !$0.options.locked { $0.group = group } } }
        return true
    }

    private func row(_ it: Item) -> some View {
        ItemRow(model: model, item: it, showGroup: model.selectedGroup == nil).tag(it.id)
            .draggable(it.id.uuidString)
            .contextMenu {
                let ids = targets(it.id)
                if ids.count == 1 { Button(L("Try Now")) { controller.tryNow(it.id) } }
                Button(it.enabled ? L("Turn Off") : L("Turn On")) { let on = !it.enabled; for id in ids { model.updateItem(id) { if !$0.options.locked { $0.enabled = on } } } }
                Button(L("Duplicate")) { for id in ids { model.duplicate(id) } }
                Menu(L("Duplicate to Group")) {
                    // A copy straight into another group (H-A10.16).
                    ForEach(model.doc.groups) { g in Button(g.name) { for id in ids { model.duplicate(id); if let c = model.selectedItem { model.updateItem(c) { $0.group = g.id } } } } }
                }
                Menu(L("Move to Group")) {
                    ForEach(model.doc.groups) { g in Button(g.name) { for id in ids { model.updateItem(id) { if !$0.options.locked { $0.group = g.id } } } } }
                }
                if ids.count == 1 {
                    Button(it.options.locked ? L("Unlock") : L("Lock")) { model.updateItem(it.id) { $0.options.locked.toggle() } }
                }
                Divider()
                Button(ids.count > 1 ? String(format: L("Delete %d Hotkeys"), ids.count) : L("Delete"), role: .destructive) { model.delete(ids) }
            }
    }

    private var itemList: some View {
        let items = model.visibleItems
        return List(selection: Binding(get: { model.selection }, set: { s in
            model.selection = s
            model.selectedItem = s.count == 1 ? s.first : (model.selectedItem.map { s.contains($0) } == true ? model.selectedItem : s.first)
        })) {
            if model.groupByKind {
                // In sections by what they do (H-A9.24).
                let kinds = ["Keys and shortcuts", "Text", "Apps", "Links", "Files", "Other actions", "Nothing yet", "Turned off"]
                ForEach(kinds, id: \.self) { k in
                    let inKind = items.filter { HotkeyTable.kind($0) == k }
                    if !inKind.isEmpty { Section(L(k)) { ForEach(inKind) { row($0) } } }
                }
            } else {
                ForEach(items) { row($0) }
            }
        }
        .safeAreaInset(edge: .top) { ListFilterBar(model: model) }
        .overlay {
            if items.isEmpty {
                VStack(spacing: 8) {
                    let filtered = !model.search.isEmpty || !model.filters.isEmpty
                    Text(filtered ? L("Nothing matches") : L("No hotkeys here yet")).foregroundStyle(.secondary)
                    if filtered {
                        Text(L("Try fewer words, or search with app:, group:, kind: or key:.")).font(.caption).foregroundStyle(.tertiary)
                        Button(L("Clear Search and Filters")) { model.search = ""; model.filters = ListFilters() }
                    } else {
                        Button(L("New Hotkey")) { model.newItem() }
                    }
                }
                .padding()
            }
        }
        .onDeleteCommand { model.delete(model.selection.isEmpty ? Set(model.selectedItem.map { [$0] } ?? []) : model.selection) }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Text(String(format: L("%d hotkeys"), items.count)).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if !model.search.trimmingCharacters(in: .whitespaces).isEmpty, !model.doc.savedSearches.contains(where: { $0.query == model.search }) {
                    Button { model.change { $0.savedSearches.append(SavedSearch(name: model.search, query: model.search)) } } label: { Image(systemName: "plus.magnifyingglass") }
                        .buttonStyle(.borderless).help(L("Keep this search in the sidebar"))
                }
                Menu {
                    Picker(L("Sort by"), selection: $model.sort) { ForEach(ItemSort.allCases, id: \.self) { Text($0.label).tag($0) } }
                        .pickerStyle(.inline)
                    Toggle(L("Turned-off hotkeys last"), isOn: $model.disabledLast)
                    Toggle(L("In sections by what they do"), isOn: $model.groupByKind)
                    Divider()
                    Button(L("All Hotkeys as a Table…")) { controller.windows.showHotkeyTable() }
                } label: { Image(systemName: "arrow.up.arrow.down") }
                .menuStyle(.borderlessButton).fixedSize().help(L("Sort the list"))
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
        }
    }
}

struct IDBox: Identifiable { let id: UUID }
enum GroupSel: Hashable { case all, group(UUID) }

struct ItemRow: View {
    let model: AppModel
    let item: Item
    let showGroup: Bool
    var body: some View {
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(get: { item.enabled }, set: { v in model.updateItem(item.id) { $0.enabled = v } }))
                .labelsHidden().toggleStyle(.checkbox)
            if !item.options.icon.isEmpty { Image(systemName: item.options.icon).frame(width: 16).foregroundStyle(.secondary) }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(item.name).lineLimit(1).foregroundStyle(item.enabled ? .primary : .secondary)
                    if item.options.locked { Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.secondary) }
                }
                HStack(spacing: 4) {
                    if item.triggers.isEmpty { Text(L("No trigger")).font(.caption).foregroundStyle(.tertiary) }
                    ForEach(item.triggers.filter(\.enabled).prefix(3)) { t in KeyCap(t.display) }
                    if showGroup, let g = model.doc.group(item.group) { Text(g.name).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
        .padding(.vertical, 2)
    }
}

struct KeyCap: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        Text(text).font(.system(.caption, design: .rounded).weight(.medium))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
    }
}

struct EmptyDetail: View {
    let model: AppModel
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkle").font(.system(size: 40)).foregroundStyle(.secondary)
            Text(model.doc.items.isEmpty ? L("Make your first hotkey") : L("Select a hotkey")).font(.title3)
            Text(L("A hotkey is a shortcut and what it does: open an app, type text, run a command, press other keys…"))
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 340)
            HStack {
                Button(L("New Hotkey")) { model.newItem() }.controlSize(.large)
                Button(L("Step by Step…")) { NotificationCenter.default.post(name: .showWizard, object: nil) }.controlSize(.large)
            }
            if model.doc.items.isEmpty {
                // First run: offer the starter set, inserted switched off (H-A10.48).
                Button(L("Add the Starter Set (switched off)")) { ExampleInserter.insert(Examples.starters, into: model, enabled: false) }
                Button(L("Browse Examples…")) { NotificationCenter.default.post(name: .showExamples, object: nil) }.buttonStyle(.link)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Problems shown across the top of the window until they're dealt with.
struct Banners: View {
    let model: AppModel
    let controller: AppController
    var body: some View {
        VStack(spacing: 0) {
            if let p = model.loadProblem {
                Banner(icon: "exclamationmark.triangle.fill", tint: .red,
                       text: String(format: L("The settings file couldn't be read, so no hotkeys are running. Nothing has been overwritten. %@"), p)) {
                    Button(L("Show File")) { System.reveal(model.store.file) }
                    Button(L("Try Again")) { model.reload() }
                    Button(L("Start Fresh…")) {
                        if System.ask(L("Start with no hotkeys?"), info: L("The unreadable file is kept in the Backups folder."), buttons: [L("Start Fresh"), L("Cancel")]) == 0 {
                            model.startFresh()
                        }
                    }
                }
            }
            if model.translocated {
                Banner(icon: "exclamationmark.triangle.fill", tint: .orange,
                       text: L("Grabwell Hotkeys is running from a temporary place macOS made for apps opened straight from a download. Move it to the Applications folder and open it from there, or permissions and Open at Login won't stick.")) {}
            }
            if model.accessibility && model.tapNeeded && !model.tapRunning && !System.selfTest {
                Banner(icon: "exclamationmark.triangle.fill", tint: .red, text: L("The keyboard listener isn't running, so hotkeys are off.")) {
                    Button(L("Restart")) { controller.host.start(); controller.host.reload() }
                }
            }
            if !model.accessibility && !System.selfTest {
                Banner(icon: "lock.fill", tint: .orange, text: L("Grabwell Hotkeys needs Accessibility permission to see and send keys.")) {
                    Button(L("Set Up…")) { controller.windows.showOnboarding() }
                }
            }
            if model.secureInputOn {
                Banner(icon: "lock.shield", tint: .orange,
                       text: String(format: L("Secure Input is on in %@: macOS hides keys from hotkey apps until you leave its password field or quit it."), model.secureInputApp ?? L("another app"))) {}
            }
            if !(model.doc.settings.hotkeysEnabled && !model.safeStart) && model.loadProblem == nil {
                Banner(icon: "pause.circle.fill", tint: .secondary,
                       text: model.safeStart ? L("Hotkeys are off because ⇧ was held when the app opened.") : L("Hotkeys are off.")) {
                    Button(L("Turn On")) { controller.setEnabled(true) }
                }
            }
        }
    }
}

struct Banner<Buttons: View>: View {
    let icon: String
    let tint: Color
    let text: String
    @ViewBuilder let buttons: () -> Buttons
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer()
            buttons()
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(tint.opacity(0.12))
    }
}

struct GroupSheet: View {
    let model: AppModel
    let id: UUID
    @Environment(\.dismiss) private var dismiss
    private let icons = ["globe", "folder", "star", "bolt", "keyboard", "terminal", "safari", "music.note", "paintbrush", "gearshape", "doc.text", "gamecontroller"]
    var body: some View {
        if let g = model.doc.group(id) {
            Form {
                TextField(L("Name"), text: Binding(get: { g.name }, set: { v in model.updateGroup(id) { $0.name = v } }))
                Toggle(L("Group is on"), isOn: Binding(get: { g.enabled }, set: { v in model.updateGroup(id) { $0.enabled = v } }))
                Picker(L("Icon"), selection: Binding(get: { g.icon }, set: { v in model.updateGroup(id) { $0.icon = v } })) {
                    ForEach(icons, id: \.self) { Label($0, systemImage: $0).labelStyle(.iconOnly).tag($0) }
                }
                Picker(L("Colour"), selection: Binding(get: { g.color }, set: { v in model.updateGroup(id) { $0.color = v } })) {
                    ForEach(GroupColours.names, id: \.self) { n in Label(L(n.capitalized), systemImage: "circle.fill").foregroundStyle(GroupColours.colour(n)).tag(n) }
                }
                TextField(L("Notes"), text: Binding(get: { g.notes }, set: { v in model.updateGroup(id) { $0.notes = v } }), axis: .vertical)
                    .lineLimit(3...6)
                if g.isGlobal { Text(L("The Global group is always there; its hotkeys work in every app.")).font(.caption).foregroundStyle(.secondary) }
                if !g.isGlobal { ModeSection(model: model, group: g) }
                if !g.isGlobal {
                    // Where and when its hotkeys work (M5, H-A4.2, H-A4.32, H-A4.34).
                    Section {
                        AppScopeEditor(model: model, scope: g.scope) { s in model.updateGroup(id) { $0.scope = s } }
                        if let c = g.condition, let ctl = MenuTarget.shared.controller {
                            ConditionEditor(model: model, controller: ctl, condition: c) { n in model.updateGroup(id) { $0.condition = n } }
                            Button(L("Remove Conditions"), role: .destructive) { model.updateGroup(id) { $0.condition = nil } }.buttonStyle(.link).font(.caption)
                        } else {
                            Button(L("Make It a Condition Group…")) { model.updateGroup(id) { $0.condition = ConditionSet(.all, [.system(.externalDisplay, true)]) } }
                        }
                        MacScopeFields(scope: g.macs) { s in model.updateGroup(id) { $0.macs = s } }
                    } header: { Text(L("Works in")) } footer: {
                        Text(L("“Only in” one app makes the group that app's entry in the sidebar. A condition group's hotkeys work only while its conditions hold."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                PaletteSection(model: model, group: g)
                GroupMenuBarSection(model: model, group: g)
            }
            .formStyle(.grouped)
            .frame(width: 420)
            .frame(minHeight: 300, idealHeight: 520)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Done")) { dismiss() } } }
        }
    }
}


/// A group can be a mode (a layer): its hotkeys and layer remaps work only while it is on (M4, H-A1.43, H-A10.4).
struct ModeSection: View {
    let model: AppModel
    let group: HotkeyCore.Group
    private func set(_ body: @escaping (inout ModeSettings) -> Void) { model.updateGroup(group.id) { body(&$0.mode) } }

    var body: some View {
        Section(L("Mode")) {
            Picker(L("Works"), selection: Binding(get: { group.mode.activation }, set: { v in set { $0.activation = v } })) {
                ForEach(ModeSettings.Activation.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }
            if group.mode.isMode {
                Toggle(L("Block keys the mode doesn't use"), isOn: Binding(get: { group.mode.captureAll }, set: { v in set { $0.captureAll = v } }))
                    .help(L("While the mode is on, keys with no hotkey in it do nothing (modifiers still work)."))
                HStack {
                    Text(L("Leave with"))
                    Spacer()
                    RecorderField(display: group.mode.exitKey?.display ?? "", keepSides: false, hyper: model.doc.settings.hyper, allowModifierOnly: false,
                                  host: MenuTarget.shared.controller?.host) { r in
                        switch r {
                        case .combo(let c): set { $0.exitKey = c }
                        case .cleared: set { $0.exitKey = nil }
                        default: break
                        }
                    }
                    .frame(width: 150, height: 24)
                }
                Toggle(L("Show a notice when it goes on and off"), isOn: Binding(get: { group.mode.showHUD }, set: { v in set { $0.showHUD = v } }))
                Toggle(L("Show its initial in the menu bar while on"), isOn: Binding(get: { group.mode.indicator }, set: { v in set { $0.indicator = v } }))
                Stepper(group.mode.timeoutSeconds == 0 ? L("Stays on until turned off") : String(format: L("Turns off by itself after %d s"), group.mode.timeoutSeconds),
                        value: Binding(get: { group.mode.timeoutSeconds }, set: { v in set { $0.timeoutSeconds = v } }), in: 0...3600, step: 5)
                Text(L("Turn it on with a hotkey that runs “Turn a Mode On/Off”, from the menu bar menu, or with a key rule that holds it (Key Remapping › Advanced Keys). Remaps can belong to it too."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A group shown as a floating palette of its hotkeys (M6, H-A3.16, H-A9.56, H-A9.65).
struct PaletteSection: View {
    let model: AppModel
    let group: HotkeyCore.Group
    private func set(_ body: @escaping (inout GroupPalette) -> Void) { model.updateGroup(group.id) { body(&$0.palette) } }
    var body: some View {
        Section {
            Toggle(L("Show a palette of its hotkeys while it's active"), isOn: Binding(get: { group.palette.whileActive }, set: { v in set { $0.whileActive = v } }))
            Toggle(L("Show it from the moment the app starts"), isOn: Binding(get: { group.palette.atLaunch }, set: { v in set { $0.atLaunch = v } }))
            Picker(L("Place"), selection: Binding(get: { group.palette.position }, set: { v in set { $0.position = v } })) {
                ForEach(HotkeyCore.Settings.HUDPosition.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }
            if group.mode.activation == .palette {
                Toggle(L("Close it after a pick"), isOn: Binding(get: { group.palette.closeAfterPick }, set: { v in set { $0.closeAfterPick = v } }))
            }
        } header: { Text(L("Palette")) } footer: {
            Text(L("A palette is a small floating window with a button for each hotkey. Set the group's Mode to “A palette of its hotkeys, for one pick” to open it with a hotkey that turns the mode on."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Group colours (H-A10.1).
enum GroupColours {
    static let names = ["orange", "red", "yellow", "green", "teal", "blue", "purple", "pink", "grey"]
    static func colour(_ n: String) -> Color {
        switch n {
        case "red": return .red
        case "yellow": return .yellow
        case "green": return .green
        case "teal": return .teal
        case "blue": return .blue
        case "purple": return .purple
        case "pink": return .pink
        case "grey": return .gray
        default: return .orange
        }
    }
}
