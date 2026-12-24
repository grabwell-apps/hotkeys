import AppKit
import CoreSpotlight
import HotkeyCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - All hotkeys as a table

/// Every hotkey in a sortable table: what it does, where, how often it ran, its state; saved as a spreadsheet,
/// printed or copied (H-A9.23, H-A9.30, H-A10.26).
struct HotkeyTableView: View {
    let model: AppModel
    let controller: AppController
    @State private var sortOrder = [KeyPathComparator(\TableRow.name)]
    @State private var selection: Set<UUID> = []

    struct TableRow: Identifiable {
        let id: UUID
        let row: HotkeyRow
        var name: String { row.name }
        var triggers: String { row.triggers }
        var does: String { row.does }
        var whereText: String { row.whereText }
        var group: String { row.group }
        var uses: Int { row.uses }
        var lastUsed: Date { row.lastUsed ?? .distantPast }
        var state: String { row.state }
    }

    var body: some View {
        let rows = zip(model.doc.items, HotkeyTable.rows(model.doc)).map { TableRow(id: $0.0.id, row: $0.1) }.sorted(using: sortOrder)
        VStack(spacing: 0) {
            Table(rows, selection: $selection, sortOrder: $sortOrder) {
                TableColumn(L("Name"), value: \.name)
                TableColumn(L("Shortcut"), value: \.triggers)
                TableColumn(L("Does"), value: \.does)
                TableColumn(L("Works in"), value: \.whereText)
                TableColumn(L("Group"), value: \.group)
                TableColumn(L("Used"), value: \.uses) { r in Text("\(r.uses)") }.width(50)
                TableColumn(L("Last used"), value: \.lastUsed) { r in Text(r.row.lastUsed.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "") }.width(90)
                TableColumn(L("State"), value: \.state).width(70)
            }
            .contextMenu(forSelectionType: UUID.self) { _ in } primaryAction: { ids in
                if let id = ids.first { controller.windows.showMain(); model.selectedItem = id }
            }
            HStack {
                Text(String(format: L("%d hotkeys · %@ saved so far"), rows.count, UsageStats.duration(UsageStats.totalSeconds(model.doc))))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L("Copy as Table")) { CheatSheetPanel.shared.copyTable(model) }
                Button(L("Save as Spreadsheet…")) { HotkeyListExport.saveCSV(model) }
                Button(L("Print…")) { HotkeyListExport.print(model) }
            }
            .padding(8)
        }
    }
}

enum HotkeyListExport {
    static func saveCSV(_ model: AppModel) {
        let csv = HotkeyTable.csv(HotkeyTable.rows(model.doc))
        if System.selfTest { return System.record("csv \(csv.split(separator: "\n").count) lines") }
        let p = NSSavePanel()
        p.nameFieldStringValue = L("Hotkeys") + ".csv"
        p.allowedContentTypes = [.commaSeparatedText]
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try csv.write(to: url, atomically: true, encoding: .utf8) }
        catch { model.add(.failed, String(format: L("Couldn't save: %@"), error.localizedDescription)) }
    }

    /// A plain printable list, by group.
    static func printable(_ model: AppModel) -> String {
        var out = L("Grabwell Hotkeys") + "\n\n"
        for g in model.doc.groups {
            let items = model.doc.items(in: g.id)
            guard !items.isEmpty else { continue }
            out += g.name + "\n"
            for r in HotkeyTable.rows(model.doc, items) { out += "  \(r.triggers.isEmpty ? "–" : r.triggers)\t\(r.name)\t\(r.does)\n" }
            out += "\n"
        }
        return out
    }

    static func print(_ model: AppModel) {
        let text = printable(model)
        if System.selfTest { return System.record("print \(text.split(separator: "\n").count) lines") }
        let v = NSTextView(frame: NSRect(x: 0, y: 0, width: 520, height: 700))
        v.string = text
        v.font = .systemFont(ofSize: 10)
        NSPrintOperation(view: v).run()
    }
}

// MARK: - Several hotkeys selected

struct MultiSelectionView: View {
    let model: AppModel
    var body: some View {
        let ids = model.selection
        VStack(spacing: 12) {
            Image(systemName: "square.stack.3d.up").font(.system(size: 40)).foregroundStyle(.secondary)
            Text(String(format: L("%d hotkeys selected"), ids.count)).font(.title3)
            HStack {
                Button(L("Turn On")) { set(ids) { $0.enabled = true } }
                Button(L("Turn Off")) { set(ids) { $0.enabled = false } }
            }
            Menu(L("Move to Group")) {
                ForEach(model.doc.groups) { g in Button(g.name) { set(ids) { $0.group = g.id } } }
            }
            .fixedSize()
            HStack {
                Button(L("Duplicate")) { for id in ids { model.duplicate(id) } }
                Button(L("Delete"), role: .destructive) { model.delete(ids) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func set(_ ids: Set<UUID>, _ body: @escaping (inout Item) -> Void) {
        model.change { d in for i in d.items.indices where ids.contains(d.items[i].id) && !d.items[i].options.locked { body(&d.items[i]); d.items[i].modified = Date() } }
    }
}

// MARK: - Filters beside the search box

struct ListFilterBar: View {
    @Bindable var model: AppModel
    var body: some View {
        HStack(spacing: 4) {
            ForEach([ModKind.command, .option, .control, .shift], id: \.self) { k in
                Toggle(k.glyph, isOn: Binding(get: { model.filters.mods.contains(k) }, set: { on in if on { model.filters.mods.insert(k) } else { model.filters.mods.remove(k) } }))
                    .toggleStyle(.button).controlSize(.small)
            }
            Menu {
                Button(L("All Apps")) { model.filters.apps = .all }
                Button(L("Everywhere Only")) { model.filters.apps = .globalOnly }
                Divider()
                ForEach(appsInUse, id: \.bundleID) { a in Button(a.name) { model.filters.apps = .app(a.bundleID) } }
            } label: { Text(appsLabel).font(.caption) }
                .menuStyle(.borderlessButton).fixedSize()
            Spacer()
            if !model.filters.isEmpty { Button(L("Clear Filters")) { model.filters = ListFilters() }.buttonStyle(.borderless).font(.caption) }
        }
        .padding(.horizontal, 10).padding(.top, 4)
    }
    private var appsInUse: [AppRef] {
        var seen = Set<String>()
        return (model.doc.groups.flatMap(\.scope.apps) + model.doc.items.flatMap(\.scope.apps)).filter { !$0.bundleID.isEmpty && seen.insert($0.bundleID).inserted }
    }
    private var appsLabel: String {
        switch model.filters.apps {
        case .all: return L("All Apps")
        case .globalOnly: return L("Everywhere Only")
        case .app(let b): return appsInUse.first { $0.bundleID == b }?.name ?? b
        }
    }
}

/// Tapping a modifier alone while the search box has focus types its symbol, so hotkeys can be found by their
/// keys (H-A9.89).
final class SearchModifierTyping {
    static let shared = SearchModifierTyping()
    private var monitor: Any?
    private var downAt: (UInt16, Date)?

    static func glyph(_ code: UInt16) -> String? {
        switch code {
        case 55, 54: return "⌘"
        case 58, 61: return "⌥"
        case 59, 62: return "⌃"
        case 56, 60: return "⇧"
        default: return nil
        }
    }

    func start() {
        guard monitor == nil, !System.selfTest else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] e in
            self?.handle(e); return e
        }
    }

    private func handle(_ e: NSEvent) {
        if e.type == .keyDown { downAt = nil; return }
        guard let g = SearchModifierTyping.glyph(e.keyCode) else { return }
        let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        if !flags.isEmpty { downAt = flags.rawValue.nonzeroBitCount == 1 ? (e.keyCode, Date()) : nil; return }
        guard let (code, at) = downAt, code == e.keyCode, Date().timeIntervalSince(at) < 0.4 else { downAt = nil; return }
        downAt = nil
        // Only in a search field.
        guard let tv = NSApp.keyWindow?.firstResponder as? NSTextView, tv.delegate is NSSearchField else { return }
        tv.insertText(g, replacementRange: tv.selectedRange())
    }
}

// MARK: - Spotlight

/// Hotkeys in Spotlight: a result opens the hotkey in the editor (H-A9.90).
enum SpotlightIndex {
    static let domain = "hotkeys"
    private static var work: DispatchWorkItem?

    static func items(_ doc: HotkeyCore.Document) -> [CSSearchableItem] {
        doc.items.filter { !PaletteOrder.isDivider($0) }.map { it in
            let a = CSSearchableItemAttributeSet(contentType: .content)
            a.title = it.name
            a.contentDescription = [it.triggerSummary, it.actions.filter(\.enabled).map(\.action.summary).joined(separator: "; ")]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            a.keywords = [it.options.alias, doc.group(it.group)?.name ?? ""].filter { !$0.isEmpty }
            return CSSearchableItem(uniqueIdentifier: it.id.uuidString, domainIdentifier: domain, attributeSet: a)
        }
    }

    /// Updates a few seconds after the last edit.
    static func update(_ model: AppModel) {
        let on = model.doc.settings.indexInSpotlight
        if System.selfTest { return System.record(on ? "spotlight \(items(model.doc).count) hotkeys" : "spotlight off") }
        work?.cancel()
        let doc = model.doc
        let w = DispatchWorkItem {
            let index = CSSearchableIndex.default()
            index.deleteSearchableItems(withDomainIdentifiers: [domain]) { _ in
                if on { index.indexSearchableItems(items(doc)) }
            }
        }
        work = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: w)
    }

    /// A Spotlight result was opened.
    static func open(_ activity: NSUserActivity, controller: AppController) -> Bool {
        guard activity.activityType == CSSearchableItemActionType,
              let s = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String, let id = UUID(uuidString: s),
              controller.model.item(id) != nil else { return false }
        controller.windows.showMain()
        controller.model.selectedGroup = nil
        controller.model.selectedItem = id
        return true
    }
}

// MARK: - Settings ▸ Cheat Sheet

struct CheatSheetSettingsTab: View {
    @Bindable var model: AppModel
    let controller: AppController

    private var c: CheatSheetSettings { model.doc.settings.cheatSheet }
    private func set(_ body: (inout CheatSheetSettings) -> Void) { model.change { body(&$0.settings.cheatSheet) } }
    private func bind<T>(_ k: WritableKeyPath<CheatSheetSettings, T>) -> Binding<T> {
        Binding(get: { model.doc.settings.cheatSheet[keyPath: k] }, set: { v in model.change { $0.settings.cheatSheet[keyPath: k] = v } })
    }
    private func pbind<T>(_ k: WritableKeyPath<PaletteSettings, T>) -> Binding<T> {
        Binding(get: { model.doc.settings.palettes[keyPath: k] }, set: { v in model.change { $0.settings.palettes[keyPath: k] = v } })
    }
    private func prbind<T>(_ k: WritableKeyPath<PresenterSettings, T>) -> Binding<T> {
        Binding(get: { model.doc.settings.presenter[keyPath: k] }, set: { v in model.change { $0.settings.presenter[keyPath: k] = v } })
    }

    var body: some View {
        Form {
            Section(L("Opening the cheat sheet")) {
                Picker(L("Hold"), selection: bind(\.activation)) { ForEach(CheatSheetSettings.Activation.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                if c.activation == .hold {
                    HStack {
                        Picker(L("Key"), selection: bind(\.holdKey)) { ForEach([ModKind.command, .option, .control, .shift, .fn], id: \.self) { Text($0.glyph).tag($0) } }
                            .fixedSize()
                        Picker(L("Side"), selection: bind(\.holdSide)) { ForEach(Side.allCases, id: \.self) { Text(L($0.label)).tag($0) } }.fixedSize()
                    }
                    Stepper(String(format: L("For %.1f s"), Double(c.holdMs) / 1000), value: bind(\.holdMs), in: 300...3000, step: 100)
                }
                LabeledContent(L("Shortcut")) {
                    HStack {
                        RecorderField(display: c.shortcut?.display ?? "", keepSides: false, hyper: model.doc.settings.hyper, allowModifierOnly: false, host: controller.host) { r in
                            if case .combo(let cc) = r { set { $0.shortcut = cc } }
                        }
                        .frame(width: 160, height: 24)
                        if c.shortcut != nil { Button(L("None")) { set { $0.shortcut = nil } } }
                    }
                }
                Toggle(L("Stay open after the key is released (close with Esc or a click outside)"), isOn: bind(\.persistent))
                Text(L("The cheat sheet's keys work only while the app is listening for at least one hotkey or remap."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(L("What it shows")) {
                Toggle(L("The front app's menu shortcuts"), isOn: bind(\.showMenuShortcuts))
                Toggle(L("The Apple menu too"), isOn: bind(\.includeAppleMenu)).padding(.leading, 18).disabled(!c.showMenuShortcuts)
                Toggle(L("Your hotkeys that work in that app"), isOn: bind(\.showOurHotkeys))
                Toggle(L("macOS shortcuts"), isOn: bind(\.showSystemShortcuts))
                Toggle(L("Your shortcut lists"), isOn: bind(\.showUserLists))
                Toggle(L("Turned-off items, dimmed"), isOn: bind(\.showDisabled))
                Toggle(L("Hide shortcuts marked “I know this one”"), isOn: bind(\.hideKnown))
                Toggle(L("Light up shortcuts that use the modifiers being held"), isOn: bind(\.highlightHeld))
                Toggle(L("Also ones that use more modifiers"), isOn: bind(\.highlightAtLeast)).padding(.leading, 18).disabled(!c.highlightHeld)
                Toggle(L("Colour the keys by how many modifiers they use"), isOn: bind(\.colourKeys))
                Stepper(String(format: L("At most %d items (for huge menus such as bookmarks)"), c.maxItems), value: bind(\.maxItems), in: 50...2000, step: 50)
                HStack {
                    Text(String(format: L("%d pinned, %d marked as known"), c.pinned.count, c.known.count)).foregroundStyle(.secondary)
                    Spacer()
                    Button(L("Reset")) { set { $0.pinned = []; $0.known = [] } }.disabled(c.pinned.isEmpty && c.known.isEmpty)
                }
            }
            Section(L("Look")) {
                Stepper(String(format: L("%d columns"), c.columns), value: bind(\.columns), in: 1...7)
                Stepper(String(format: L("Width: %d%% of the screen"), c.widthPercent), value: bind(\.widthPercent), in: 30...100, step: 5)
                Stepper(String(format: L("Height: %d%% of the screen"), c.heightPercent), value: bind(\.heightPercent), in: 30...100, step: 5)
                Toggle(L("On the screen with the pointer"), isOn: bind(\.onPointerScreen))
                Toggle(L("Show the app's icon"), isOn: bind(\.showAppIcon))
                Slider(value: bind(\.opacity), in: 0.5...1) { Text(L("Opacity")) }
            }
            Section {
                ForEach(c.excludedApps, id: \.self) { a in
                    HStack { AppBadge(app: a); Spacer(); Button { set { $0.excludedApps.removeAll { $0 == a } } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless) }
                }
                HStack { Spacer(); RunningAppsMenu { a in set { if !$0.excludedApps.contains(a) { $0.excludedApps.append(a) } } } }
            } header: { Text(L("Never shown in")) }
            ShortcutListsSection(model: model, controller: controller)
            Section(L("Palettes")) {
                Picker(L("Style"), selection: pbind(\.style)) { ForEach(PaletteSettings.Style.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                if model.doc.settings.palettes.style == .grid { Stepper(String(format: L("%d columns"), model.doc.settings.palettes.columns), value: pbind(\.columns), in: 2...6) }
                Stepper(String(format: L("Text size %d"), model.doc.settings.palettes.fontSize), value: pbind(\.fontSize), in: 10...24)
                Toggle(L("Icons"), isOn: pbind(\.showIcons))
                Toggle(L("Shortcuts"), isOn: pbind(\.showHotkeys))
                Toggle(L("Title bar"), isOn: pbind(\.showTitle))
                Toggle(L("Fade when the pointer leaves"), isOn: pbind(\.shrinkWhenAway))
                Slider(value: pbind(\.opacity), in: 0.4...1) { Text(L("Opacity")) }
                Text(L("A group becomes a palette in its settings (Works in ▸ Palette). Name items “01 …” to set their order; an item named “-” is a divider."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(L("Presenter mode")) {
                Toggle(L("Show the shortcuts pressed"), isOn: prbind(\.showKeys))
                Toggle(L("Only shortcuts (never plain typing, so passwords don't show)"), isOn: prbind(\.shortcutsOnly)).padding(.leading, 18)
                Toggle(L("Highlight clicks"), isOn: prbind(\.showClicks))
                Toggle(L("Ring around the pointer"), isOn: prbind(\.ringPointer))
                Toggle(L("Spotlight around the pointer"), isOn: prbind(\.spotlight))
                Picker(L("Keys shown at"), selection: prbind(\.position)) { ForEach(HotkeyCore.Settings.HUDPosition.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                Stepper(model.doc.settings.presenter.autoStopMinutes == 0 ? L("Never stops by itself") :
                            String(format: L("Stops after %d min without keys or clicks"), model.doc.settings.presenter.autoStopMinutes),
                        value: prbind(\.autoStopMinutes), in: 0...120, step: 5)
            }
            Section(L("Finding hotkeys")) {
                Toggle(L("Hotkeys in Spotlight"), isOn: Binding(get: { model.doc.settings.indexInSpotlight }, set: { v in model.change { $0.settings.indexInSpotlight = v }; SpotlightIndex.update(model) }))
                Picker(L("Move in lists with"), selection: Binding(get: { model.doc.settings.listKeys }, set: { v in model.change { $0.settings.listKeys = v } })) {
                    Text(L("Arrow keys")).tag(HotkeyCore.Settings.ListKeys.arrows)
                    Text(L("Arrows, ⌃N and ⌃P (Emacs)")).tag(HotkeyCore.Settings.ListKeys.emacs)
                    Text(L("Arrows, ⌃J and ⌃K (Vim)")).tag(HotkeyCore.Settings.ListKeys.vim)
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// User-made shortcut lists for apps without menus, shareable as files (H-A9.17).
struct ShortcutListsSection: View {
    let model: AppModel
    let controller: AppController
    var body: some View {
        Section {
            ForEach(model.doc.shortcutLists) { l in ShortcutListRow(model: model, controller: controller, list: l) }
            HStack {
                Button(L("New List")) { model.change { $0.shortcutLists.append(ShortcutList(name: L("Untitled List"))) } }
                Button(L("Import…")) { ShortcutListFiles.importList(model) }
                Spacer()
            }
        } header: { Text(L("Your shortcut lists")) } footer: {
            Text(L("For apps whose shortcuts aren't in their menus. Lists show in the cheat sheet for their app, or everywhere."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct ShortcutListRow: View {
    let model: AppModel
    let controller: AppController
    let list: ShortcutList
    private func set(_ body: @escaping (inout ShortcutList) -> Void) {
        model.change { d in if let i = d.shortcutLists.firstIndex(where: { $0.id == list.id }) { body(&d.shortcutLists[i]) } }
    }
    var body: some View {
        DisclosureGroup {
            OptionalAppField(label: L("For"), none: L("Every app"), app: list.app) { a in set { $0.app = a } }
            ForEach(Array(list.entries.enumerated()), id: \.offset) { i, e in
                HStack {
                    TextField(L("What it does"), text: Binding(get: { e.title }, set: { v in set { $0.entries[i].title = v } }))
                    RecorderField(display: e.combo.key == .code(0) && e.combo.mods.isEmpty ? "" : e.combo.display, keepSides: false, hyper: model.doc.settings.hyper,
                                  allowModifierOnly: false, host: controller.host) { r in if case .combo(let c) = r { set { $0.entries[i].combo = c } } }
                        .frame(width: 120, height: 22)
                    TextField(L("Group"), text: Binding(get: { e.group }, set: { v in set { $0.entries[i].group = v } })).frame(width: 90)
                    Button { set { $0.entries.remove(at: i) } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
            }
            HStack {
                Button(L("Add Shortcut")) { set { $0.entries.append(ShortcutList.Entry(title: "", combo: Combo(.code(0), []))) } }
                Button(L("Export…")) { ShortcutListFiles.export(list, model) }
                Spacer()
                Button(L("Delete List"), role: .destructive) { model.change { $0.shortcutLists.removeAll { $0.id == list.id } } }
            }
        } label: {
            TextField(L("Name"), text: Binding(get: { list.name }, set: { v in set { $0.name = v } }))
        }
    }
}

enum ShortcutListFiles {
    static func export(_ l: ShortcutList, _ model: AppModel) {
        guard let data = try? Store.encoder().encode(l) else { return }
        if System.selfTest { return System.record("export list \(l.name) \(l.entries.count)") }
        let p = NSSavePanel()
        p.nameFieldStringValue = l.name + ".shortcuts.json"
        p.allowedContentTypes = [.json]
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try data.write(to: url) } catch { model.add(.failed, String(format: L("Couldn't save: %@"), error.localizedDescription)) }
    }

    /// Reads a shared list; it gets a new id so the same file can come in twice.
    static func read(_ data: Data) -> ShortcutList? {
        guard var l = try? JSONDecoder().decode(ShortcutList.self, from: data) else { return nil }
        l.id = UUID()
        return l
    }

    static func importList(_ model: AppModel) {
        guard !System.selfTest else { return }
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json]
        guard p.runModal() == .OK, let url = p.url, let data = try? Data(contentsOf: url) else { return }
        guard let l = read(data) else { return model.add(.failed, L("That file isn't a shortcut list.")) }
        model.change { $0.shortcutLists.append(l) }
    }
}
