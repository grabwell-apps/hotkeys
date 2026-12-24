import AppKit
import HotkeyCore
import Observation

/// One log line (H-A10.30: what fired, what failed, why a key didn't trigger).
struct LogLine: Identifiable, Hashable {
    enum Kind: String { case fired, failed, info, warning }
    let id = UUID()
    let time = Date()
    let kind: Kind
    let text: String
}

/// The app's state shared by the windows, the menu bar item and the engine host.
@Observable
final class AppModel {
    let store: Store
    var doc: Document
    /// Set when the settings file couldn't be read: the app runs with no hotkeys and says why (skhd lesson:
    /// a broken file must never silently mean "nothing works"; H-A10.25).
    var loadProblem: String?

    // Selection in the main window, remembered across launches (H-A11.81).
    var selectedGroup: UUID? { didSet { remember(selectedGroup, "selectedGroup") } }
    var selectedItem: UUID? {
        didSet {
            remember(selectedItem, "selectedItem")
            if selectedItem != oldValue { lastUndoMark = nil }
            if let s = selectedItem, !selection.contains(s) { selection = [s] } else if selectedItem == nil, selection.count == 1 { selection = [] }
        }
    }
    /// Several hotkeys selected at once (H-A10.33); `selectedItem` is the one the editor shows.
    var selection: Set<UUID> = []
    var search = ""
    /// Filters beside the search box (H-A9.26) and recent searches (H-A9.25).
    var filters = ListFilters()
    var recentSearches: [String] = [] { didSet { if !System.selfTest { UserDefaults.standard.set(recentSearches, forKey: "recentSearches") } } }
    /// The list in sections by what the hotkeys do (H-A9.24).
    var groupByKind = false { didSet { if !System.selfTest { UserDefaults.standard.set(groupByKind, forKey: "groupByKind") } } }
    /// Undo and redo of edits (H-A10.34). Edits made within a second of each other undo together.
    @ObservationIgnored let undo: UndoManager = { let u = UndoManager(); u.groupsByEvent = false; u.levelsOfUndo = 100; return u }()
    @ObservationIgnored private var lastUndoMark: Date?
    var sort: ItemSort = .name { didSet { if !System.selfTest { UserDefaults.standard.set(sort.rawValue, forKey: "sort") } } }
    var disabledLast = true { didSet { if !System.selfTest { UserDefaults.standard.set(disabledLast, forKey: "disabledLast") } } }
    var translocated = false

    // Health (H-A10.20–H-A10.24).
    var accessibility = false
    var tapRunning = false
    var tapRestarts = 0
    var secureInputApp: String?
    var secureInputOn = false
    var hyperApplied = false
    var safeStart = false
    var lastKeySeen: Date?
    /// Whether anything needs the keyboard listener right now (H-A11.83).
    var tapNeeded = true

    // Key remapping (M3).
    /// Remaps set by actions: in effect until reset or quit, never saved (H-A2.44).
    var actionRemaps: [Remap] = []
    /// The remaps in effect while "apply right away" is off; edits wait in a pending list (H-A11.14).
    var appliedRemaps: [Remap]?
    var keyboards: [KeyboardInfo] = []
    /// The system-level mapping right now, and which entries are ours (H-A9.39, H-A11.16).
    var systemMapping: [HIDPair] = []
    var oursMapping: Set<HIDPair> = []
    var knownTools: [String] = []
    var macModifierChanges: [String] = []
    @ObservationIgnored var testFrontApp: String?

    // Advanced keys (M4): what the engine reports, for the panels and the menu bar.
    var engineState = EngineState()
    /// Counts key presses, so a key macro can stop on another key (H-A5.51).
    @ObservationIgnored var keyDownCount = 0
    var setupProblems: [String] = []

    private(set) var log: [LogLine] = []
    private var saveWork: DispatchWorkItem?
    /// Called after every change so the engine reloads.
    @ObservationIgnored var onChange: (() -> Void)?
    /// The settings file was read again after a change made outside the app (M11).
    @ObservationIgnored var onReload: (() -> Void)?

    init(store: Store) {
        self.store = store
        do {
            doc = try store.load()
        } catch {
            doc = Document.fresh()
            loadProblem = "\(error)"
        }
        if doc.groups.isEmpty { doc.groups = Document.fresh().groups }
        fileDate = store.modificationDate
        if !System.selfTest {
            let ud = UserDefaults.standard
            selectedGroup = ud.string(forKey: "selectedGroup").flatMap(UUID.init).flatMap { g in doc.group(g)?.id }
            selectedItem = ud.string(forKey: "selectedItem").flatMap(UUID.init).flatMap { i in doc.items.first { $0.id == i }?.id }
            sort = ud.string(forKey: "sort").flatMap(ItemSort.init) ?? .name
            disabledLast = ud.object(forKey: "disabledLast") as? Bool ?? true
            recentSearches = ud.stringArray(forKey: "recentSearches") ?? []
            groupByKind = ud.bool(forKey: "groupByKind")
            translocated = Bundle.main.bundlePath.contains("/AppTranslocation/")
        }
    }

    private func remember(_ id: UUID?, _ key: String) {
        guard !System.selfTest else { return }
        UserDefaults.standard.set(id?.uuidString, forKey: key)
    }

    /// The settings file's date when we last read or wrote it, to notice edits made outside the app.
    @ObservationIgnored private var fileDate: Date?

    // MARK: Remaps

    var effectiveRemaps: [Remap] {
        (doc.settings.remap.applyImmediately ? doc.remaps : (appliedRemaps ?? doc.remaps)) + actionRemaps
    }
    var pendingRemaps: Bool { !doc.settings.remap.applyImmediately && appliedRemaps != nil && appliedRemaps != doc.remaps }

    /// Saves a new remap list after checking what it takes away: essential keys need an explicit "Apply Anyway"
    /// (H-A11.10), other keys that can no longer be typed a "Continue Anyway" (H-A2.6). Returns whether it saved.
    @discardableResult
    func commitRemaps(_ new: [Remap]) -> Bool {
        let essential = RemapRules.essentialLost(new).filter { !RemapRules.essentialLost(doc.remaps).contains($0) }
        if !essential.isEmpty {
            let r = System.ask(L("This leaves no way to press an essential key"),
                               info: String(format: L("After this change nothing types: %@. You may not be able to use your Mac normally until it is undone."), essential.joined(separator: ", ")),
                               buttons: [L("Cancel"), L("Apply Anyway")], style: .critical)
            guard r == 1 else { return false }
        } else {
            let lost = RemapRules.lostKeys(new).filter { !RemapRules.lostKeys(doc.remaps).contains($0) }
            if !lost.isEmpty {
                let r = System.ask(L("Some keys can no longer be typed"),
                                   info: String(format: L("These keys can no longer be typed: %@."), lost.map(\.name).joined(separator: ", ")),
                                   buttons: [L("Continue Anyway"), L("Cancel")], style: .warning)
                guard r == 0 else { return false }
            }
        }
        change { $0.remaps = new }
        return true
    }

    func applyPendingRemaps() {
        appliedRemaps = doc.remaps
        onChange?()
        add(.info, L("Remap changes applied."))
    }

    func discardPendingRemaps() {
        guard let a = appliedRemaps else { return }
        change { $0.remaps = a }
    }

    /// Turning "apply right away" off freezes what is in effect; turning it on applies everything.
    func setApplyImmediately(_ on: Bool) {
        appliedRemaps = on ? nil : doc.remaps
        change { $0.settings.remap.applyImmediately = on }
    }

    /// From the Remap a Key action: a key mapped to itself removes the action's remap of it (H-A2.44).
    func setActionRemap(from: HIDKey, to: HIDKey) {
        actionRemaps.removeAll { $0.from == .key(from) }
        if from != to {
            var r = Remap(.key(from), to == .noKey ? .disabled : .key(to))
            r.origin = L("Set by an action")
            actionRemaps.append(r)
        }
        onChange?()
    }

    func resetActionRemaps() {
        actionRemaps = []
        onChange?()
    }

    // MARK: Changes

    /// Every edit goes through here: the engine reloads at once and the file is saved shortly after.
    func change(_ body: (inout Document) -> Void) {
        let before = doc
        body(&doc)
        if before != doc { registerUndo(before) }
        onChange?()
        scheduleSave()
    }

    private func registerUndo(_ before: Document) {
        if let t = lastUndoMark, Date().timeIntervalSince(t) < 1, undo.canUndo { lastUndoMark = Date(); return }
        lastUndoMark = Date()
        undo.beginUndoGrouping()
        undo.registerUndo(withTarget: self) { m in m.restore(before) }
        undo.setActionName(L("Edit"))
        undo.endUndoGrouping()
    }

    /// Puts back a document from the undo or redo list, and registers the way back.
    private func restore(_ d: Document) {
        let current = doc
        doc = d
        // What the app remembers for itself (last version, sync, profile name) isn't an edit: undo leaves it (M15).
        doc.settings.ship.state = current.settings.ship.state
        lastUndoMark = nil
        undo.registerUndo(withTarget: self) { m in m.restore(current) }
        if let s = selectedItem, item(s) == nil { selectedItem = nil }
        selection = selection.filter { item($0) != nil }
        onChange?()
        scheduleSave()
    }

    /// The next edit starts its own undo step (another hotkey was selected, a window closed).
    func endUndoBurst() { lastUndoMark = nil }

    func noteSearch() {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return }
        recentSearches = Array(([q] + recentSearches.filter { $0 != q }).prefix(8))
    }

    func scheduleSave(after delay: TimeInterval = 0.6) {
        guard loadProblem == nil else { return }  // never overwrite a file we couldn't read
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    func saveNow() {
        saveWork?.cancel(); saveWork = nil
        guard loadProblem == nil else { return }
        do { try store.save(doc); fileDate = store.modificationDate }
        catch { add(.failed, String(format: L("Couldn't save settings: %@"), error.localizedDescription)) }
    }

    /// Replace a broken settings file with a fresh one (the broken file is kept as a backup first).
    func startFresh() {
        if let d = try? Data(contentsOf: store.file) { store.backup(d, reason: "unreadable") }
        loadProblem = nil
        doc = Document.fresh()
        onChange?()
        saveNow()
    }

    /// Reads the file again. If it now has an error, the hotkeys already running stay in effect and the user is
    /// told what's wrong and where (H-A11.13); the broken file is kept as a backup before anything overwrites it.
    func reload() {
        saveWork?.cancel(); saveWork = nil
        do {
            doc = try store.load(); loadProblem = nil
            fileDate = store.modificationDate
            add(.info, L("Settings reloaded from the file."))
            onReload?()
        } catch {
            fileDate = store.modificationDate
            if loadProblem != nil { loadProblem = "\(error)"; onChange?(); return }
            if let d = try? Data(contentsOf: store.file) { store.backup(d, reason: "failed reload") }
            add(.failed, String(format: L("The settings file has an error, so the previous settings stay in effect: %@"), "\(error)"))
            System.ask(L("The settings file couldn't be loaded"),
                       info: String(format: L("Your hotkeys keep working with the previous settings. The file was copied to the Backups folder; the next change you make here saves over it.\n\n%@"), "\(error)"),
                       buttons: [L("OK")], style: .warning)
        }
        onChange?()
    }

    /// Called when the app comes forward and every few seconds: picks up edits made in another editor
    /// (H-A10.40, H-A11.90).
    func checkExternalChange() {
        guard saveWork == nil, let d = store.modificationDate, let known = fileDate, d > known.addingTimeInterval(0.5) else { return }
        reload()
    }

    // MARK: Items and groups

    func item(_ id: UUID?) -> Item? { id.flatMap { i in doc.items.first { $0.id == i } } }
    func index(of id: UUID) -> Int? { doc.items.firstIndex { $0.id == id } }

    func updateItem(_ id: UUID, _ body: (inout Item) -> Void) {
        change { d in
            guard let i = d.items.firstIndex(where: { $0.id == id }) else { return }
            body(&d.items[i]); d.items[i].modified = Date()
        }
    }

    @discardableResult
    func newItem(in group: UUID? = nil) -> UUID {
        let g = group ?? selectedGroup ?? doc.globalGroup?.id ?? doc.groups[0].id
        let it = Item(name: doc.nextName(L("Untitled Hotkey")), group: g)
        change { $0.items.append(it) }
        selectedItem = it.id
        return it.id
    }

    func duplicate(_ id: UUID) {
        guard var it = item(id) else { return }
        it.id = UUID(); it.name += L(" copy"); it.created = Date(); it.modified = Date(); it.useCount = 0; it.lastUsed = nil
        it.triggers = it.triggers.map { var t = $0; t.id = UUID(); t.enabled = false; return t }  // copies start off: no instant clash
        let copy = it
        change { $0.items.append(copy) }
        selectedItem = copy.id
    }

    /// Deleted items go to the trash (last 50), so a slip can be undone (H-A10.12).
    func delete(_ ids: Set<UUID>) {
        // Locked hotkeys stay (H-A10.13).
        let locked = doc.items.filter { ids.contains($0.id) && $0.options.locked }
        if !locked.isEmpty { add(.info, String(format: L("“%@” is locked, so it wasn't deleted."), locked.map(\.name).joined(separator: "”, “"))) }
        let ids = ids.subtracting(locked.map(\.id))
        guard !ids.isEmpty else { return }
        change { d in
            let gone = d.items.filter { ids.contains($0.id) }
            d.items.removeAll { ids.contains($0.id) }
            d.trash = Array((gone + d.trash).prefix(50))
        }
        if let s = selectedItem, ids.contains(s) { selectedItem = nil }
        selection.subtract(ids)
    }

    func restoreLastDeleted() {
        guard let it = doc.trash.first else { return }
        change { d in
            var r = d.trash.removeFirst()
            if d.group(r.group) == nil { r.group = d.globalGroup?.id ?? d.groups[0].id }
            d.items.append(r)
        }
        selectedItem = it.id
    }

    @discardableResult
    func newGroup() -> UUID {
        var name = L("New Group"); var n = 2
        while doc.groups.contains(where: { $0.name == name }) { name = L("New Group") + " \(n)"; n += 1 }
        let g = Group(name: name)
        change { $0.groups.append(g) }
        selectedGroup = g.id
        return g.id
    }

    func deleteGroup(_ id: UUID) {
        guard let g = doc.group(id), !g.isGlobal else { return }
        let count = doc.items(in: id).count
        if count > 0 {
            let r = System.ask(String(format: L("Delete the group “%@” and its %d hotkeys?"), g.name, count),
                               info: L("The hotkeys go to the trash; Edit ▸ Restore Deleted Hotkey brings them back one at a time."),
                               buttons: [L("Delete"), L("Cancel")], style: .warning)
            guard r == 0 else { return }
        }
        delete(Set(doc.items(in: id).map(\.id)))
        change { $0.groups.removeAll { $0.id == id } }
        if selectedGroup == id { selectedGroup = nil }
    }

    func updateGroup(_ id: UUID, _ body: (inout Group) -> Void) {
        change { d in if let i = d.groups.firstIndex(where: { $0.id == id }) { body(&d.groups[i]) } }
    }

    /// Items shown in the middle list: the selected group (or all), filtered by the search text, which also
    /// matches trigger names such as "⌘K" or "cmd k" (H-A6 search).
    var visibleItems: [Item] {
        var list = selectedGroup.map { g in doc.items.filter { $0.group == g } } ?? doc.items
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty {
            // Every word must appear somewhere: name, notes, triggers (glyphs or words) or actions; app:, name:,
            // group:, kind: and key: narrow it (H-A9.25).
            let query = ListQuery(q)
            list = list.filter { query.matches($0, doc, triggerWords: SearchText.triggerWords) }
        }
        if !filters.isEmpty { list = list.filter { filters.matches($0, doc) } }
        return list.sorted { a, b in
            if disabledLast && a.enabled != b.enabled { return a.enabled }
            switch sort {
            case .name: break
            case .nameDescending: return a.name.localizedStandardCompare(b.name) == .orderedDescending
            case .trigger: if a.triggerSummary != b.triggerSummary { return a.triggerSummary.isEmpty ? false : b.triggerSummary.isEmpty ? true : a.triggerSummary < b.triggerSummary }
            case .created: if a.created != b.created { return a.created > b.created }
            case .modified: if a.modified != b.modified { return a.modified > b.modified }
            case .lastUsed: if a.lastUsed != b.lastUsed { return (a.lastUsed ?? .distantPast) > (b.lastUsed ?? .distantPast) }
            case .useCount: if a.useCount != b.useCount { return a.useCount > b.useCount }
            }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    // MARK: Use counts

    func noteUsed(_ id: UUID) {
        guard let i = index(of: id) else { return }
        doc.items[i].useCount += 1
        doc.items[i].lastUsed = Date()
        scheduleSave(after: 5)
    }

    // MARK: Log

    func add(_ kind: LogLine.Kind, _ text: String) {
        log.append(LogLine(kind: kind, text: text))
        if log.count > 500 { log.removeFirst(log.count - 500) }
        LogFile.shared.write("\(kind.rawValue): \(text)", folder: store.folder)
    }
    func clearLog() { log = [] }

    /// The file on disk was just written by someone else in the app (restore, profile switch): not an outside edit.
    func noteFileWritten() { saveWork?.cancel(); saveWork = nil; fileDate = store.modificationDate }
}

/// List order in the main window (H-A10.7).
enum ItemSort: String, CaseIterable {
    case name, nameDescending, trigger, created, modified, lastUsed, useCount
    var label: String {
        switch self {
        case .name: return L("Name, A to Z")
        case .nameDescending: return L("Name, Z to A")
        case .trigger: return L("Shortcut")
        case .created: return L("Date Created")
        case .modified: return L("Date Changed")
        case .lastUsed: return L("Last Used")
        case .useCount: return L("Times Used")
        }
    }
}

extension Store {
    var modificationDate: Date? { (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date }
}

/// Words that let search find a trigger by typing "cmd shift k" or "hyper j".
enum SearchText {
    static func triggerWords(_ t: Trigger) -> String {
        func modWords(_ m: Mods) -> String {
            var w: [String] = []
            if m.has(.control) && m.has(.option) && m.has(.shift) && m.has(.command) { w.append("hyper") }
            if m.has(.control) { w.append("ctrl control") }
            if m.has(.option) { w.append("opt option alt") }
            if m.has(.shift) { w.append("shift") }
            if m.has(.command) { w.append("cmd command") }
            if m.contains(.fn) { w.append("fn") }
            return w.joined(separator: " ")
        }
        switch t.kind {
        case .hotkey(let c): return (modWords(c.mods) + " " + c.key.name).lowercased()
        case .modifierOnly(let m): return modWords(m.mods).lowercased()
        case .sequence(let q): return q.steps.map { modWords($0.mods) + " " + $0.key.name }.joined(separator: " ").lowercased() + " sequence leader"
        case .simultaneous(let c): return c.keys.map(\.name).joined(separator: " ").lowercased() + " together chord"
        case .withHeld(let h): return (h.held.map(\.name).joined(separator: " ") + " " + modWords(h.key.mods) + " " + h.key.key.name).lowercased() + " hold"
        case .typed(let ty): return ty.text.lowercased() + " typed"
        case .condition(let w): return w.display.lowercased() + " condition when"
        case .event(let e): return e.label.lowercased() + " event when"
        case .abbreviation(let a): return a.text.lowercased() + " " + a.readable.lowercased() + " abbreviation snippet"
        case .mouse(let m): return (m.display + " " + m.event.label + " " + (m.button.map(MouseButtons.name) ?? "wheel")).lowercased() + " mouse click"
        case .screenEdge(let z): return z.display.lowercased() + " corner edge hot"
        case .when(let w): return (w.display + " " + w.kind.category.rawValue).lowercased() + " when event automation"
        case .touch(let g): return (g.display + " " + g.device.label).lowercased() + " trackpad gesture touch magic mouse fingers"
        }
    }
}

/// The log file in the settings folder (Logs/hotkeys.log, rotated at 1 MB).
final class LogFile {
    static let shared = LogFile()
    private let q = DispatchQueue(label: "log", qos: .utility)
    private let fmt: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()

    func url(_ folder: URL) -> URL { folder.appendingPathComponent("Logs/hotkeys.log") }

    func write(_ line: String, folder: URL) {
        let file = url(folder)
        let text = "\(fmt.string(from: Date())) \(line)\n"
        q.async {
            let fm = FileManager.default
            try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let size = (try? fm.attributesOfItem(atPath: file.path))?[.size] as? Int, size > 1_000_000 {
                let old = file.deletingPathExtension().appendingPathExtension("old.log")
                try? fm.removeItem(at: old); try? fm.moveItem(at: file, to: old)
            }
            if let h = try? FileHandle(forWritingTo: file) {
                h.seekToEndOfFile(); h.write(Data(text.utf8)); try? h.close()
            } else {
                try? Data(text.utf8).write(to: file)
            }
        }
    }
}
