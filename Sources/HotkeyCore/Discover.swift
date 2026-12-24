import Foundation

// MARK: - Cheat sheet (M6)

/// The fixed id the engine fires for the cheat sheet's own hold and shortcut.
public enum CheatSheet {
    public static let itemID = UUID(uuidString: "00000000-0000-0000-0000-00000000C5EE")!
    public static let shortcutTrigger = UUID(uuidString: "00000000-0000-0000-0000-00000000C5E1")!
    public static let holdTrigger = UUID(uuidString: "00000000-0000-0000-0000-00000000C5E2")!
}

extension Side: CaseIterable {
    public static var allCases: [Side] { [.either, .left, .right] }
    public var label: String { self == .either ? "Either side" : self == .left ? "Left" : "Right" }
}

extension Engine {
    /// The modifier held alone: after the set time the cheat sheet shows; releasing every modifier hides it
    /// (H-A1.82, H-A9.4, H-A9.5). The keys still reach the app: holding ⌘ is never swallowed.
    func cheatFeed(_ e: KeyEvent) -> [EngineCommand] {
        guard let hold = cheatHold, e.origin == .hardware, !recording else { return [] }
        var out: [EngineCommand] = []
        let mods = e.mods.subtracting([.capsLock])
        switch e.kind {
        case .flags:
            if mods.isEmpty || !(modsExactly(mods, hold.mods) || mods == hold.mods) {
                cheatArmed = nil
                if mods.isEmpty, cheatShown {
                    cheatShown = false
                    out.append(.released(Firing(item: CheatSheet.itemID, trigger: CheatSheet.holdTrigger, key: nil)))
                }
            } else if cheatArmed == nil, !cheatShown, enabled, physical.allSatisfy(KeyCodes.isModifierCode) {
                cheatArmed = mods
                pending.append((e.time + hold.after, .cheatHold(mods)))
            }
        case .down:
            // Another key: the hold was for a shortcut, not the cheat sheet.
            cheatArmed = nil
        case .up:
            break
        }
        return out
    }

    /// The app closed the cheat sheet itself (Esc, click outside, a pick).
    public func cheatSheetClosed() { cheatShown = false; cheatArmed = nil }
}

/// Cheat sheet settings (H-A1.81, H-A1.82, H-A9.4–H-A9.21, H-A11.48).
public struct CheatSheetSettings: Codable, Hashable, Sendable {
    public enum Activation: String, Codable, CaseIterable, Sendable {
        case off, hold
        public var label: String { self == .off ? "Only by its shortcut or an action" : "Hold a modifier key" }
    }
    public var activation: Activation = .hold
    public var holdKey: ModKind = .command
    public var holdSide: Side = .either
    public var holdMs = 1000
    /// A shortcut that shows and hides it, nil = none.
    public var shortcut: Combo? = Combo(code: 44, [.control, .option, .command])   // ⌃⌥⌘/
    /// Stays open after the key is released, until Esc or a click outside (H-A9.5).
    public var persistent = false
    public var showOurHotkeys = true
    public var showMenuShortcuts = true
    public var showSystemShortcuts = false
    public var showUserLists = true
    public var includeAppleMenu = false
    public var showDisabled = true
    public var colourKeys = true
    public var highlightHeld = true
    /// Light up shortcuts that use at least the held modifiers, not exactly them (H-A9.6).
    public var highlightAtLeast = false
    public var columns = 3
    public var widthPercent = 80
    public var heightPercent = 70
    public var onPointerScreen = true
    public var showAppIcon = true
    public var opacity = 0.96
    public var maxItems = 400
    public var excludedApps: [AppRef] = []
    /// Pinned and known entries, by `ShortcutEntry.key` (H-A9.10, H-A9.11).
    public var pinned: [String] = []
    public var known: [String] = []
    public var hideKnown = true
    public init() {}

    public var holdMods: Mods { holdKey == .fn ? .fn : Mods.bits(holdKey, holdSide) }
}

/// One line of the cheat sheet.
public struct ShortcutEntry: Hashable, Identifiable, Sendable {
    public enum Source: String, Sendable { case ours, menu, system, userList, curated, otherTool }
    public var title: String
    public var keys: String
    public var mods = Mods()
    public var group: String
    public var source: Source
    public var enabled = true
    /// Our item, for "edit" and "run" (H-A9.34).
    public var item: UUID?
    /// The app it belongs to, nil = everywhere.
    public var bundleID: String?
    /// The menu path, for "change this shortcut" (H-A9.19).
    public var menuPath: [String] = []
    public init(title: String, keys: String, mods: Mods = [], group: String, source: Source, enabled: Bool = true, item: UUID? = nil,
                bundleID: String? = nil, menuPath: [String] = []) {
        self.title = title; self.keys = keys; self.mods = mods; self.group = group; self.source = source; self.enabled = enabled
        self.item = item; self.bundleID = bundleID; self.menuPath = menuPath
    }
    public var id: String { key }
    /// Stable across sessions: where it comes from, its title and keys.
    public var key: String { "\(bundleID ?? "*")|\(source.rawValue)|\(group)|\(title)|\(keys)" }

    /// Uses exactly (or, loosely, at least) the held modifiers (H-A9.6).
    public func uses(_ held: Mods, exactly: Bool = true) -> Bool {
        guard !held.isEmpty else { return false }
        let kinds: [ModKind] = [.control, .option, .shift, .command]
        let want = Set(kinds.filter { held.has($0) }), mine = Set(kinds.filter { mods.has($0) })
        return exactly ? want == mine : want.isSubset(of: mine)
    }
}

public enum CheatSheetFilter {
    /// Type to filter: every word in the title, group or keys (glyphs or words) (H-A9.8).
    public static func matches(_ e: ShortcutEntry, _ query: String) -> Bool {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return true }
        let hay = (e.title + " " + e.group + " " + e.keys + " " + modWords(e.mods)).lowercased()
        return words.allSatisfy { hay.contains($0) }
    }
    static func modWords(_ m: Mods) -> String {
        var w: [String] = []
        if m.has(.control) { w.append("ctrl control") }
        if m.has(.option) { w.append("opt option alt") }
        if m.has(.shift) { w.append("shift") }
        if m.has(.command) { w.append("cmd command") }
        return w.joined(separator: " ")
    }

    /// Pinned first, known hidden, capped (H-A9.10, H-A9.11, H-A9.20).
    public static func arrange(_ entries: [ShortcutEntry], _ s: CheatSheetSettings, query: String = "") -> [ShortcutEntry] {
        var list = entries.filter { matches($0, query) }
        if s.hideKnown { list.removeAll { s.known.contains($0.key) } }
        if !s.showDisabled { list.removeAll { !$0.enabled } }
        let pinned = list.filter { s.pinned.contains($0.key) }
        list = pinned.map { var e = $0; e.group = "Pinned"; return e } + list.filter { !s.pinned.contains($0.key) }
        return Array(list.prefix(max(20, s.maxItems)))
    }

    /// Entries grouped in order of first appearance.
    public static func grouped(_ entries: [ShortcutEntry]) -> [(String, [ShortcutEntry])] {
        var order: [String] = []
        var by: [String: [ShortcutEntry]] = [:]
        for e in entries {
            if by[e.group] == nil { order.append(e.group) }
            by[e.group, default: []].append(e)
        }
        return order.map { ($0, by[$0]!) }
    }
}

/// A search kept in the sidebar as a smart group (H-A10.5).
public struct SavedSearch: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var query: String
    public init(name: String, query: String) { self.name = name; self.query = query }
}

/// A list the user keeps for apps without menus, shareable as a file (H-A9.17).
public struct ShortcutList: Codable, Hashable, Identifiable, Sendable {
    public struct Entry: Codable, Hashable, Sendable {
        public var title: String
        public var combo: Combo
        public var group = ""
        public init(title: String, combo: Combo, group: String = "") { self.title = title; self.combo = combo; self.group = group }
    }
    public var id = UUID()
    public var name: String
    /// nil = shown in every app.
    public var app: AppRef?
    public var entries: [Entry] = []
    public init(name: String, app: AppRef? = nil) { self.name = name; self.app = app }
}

/// Short built-in lists for popular apps whose handy shortcuts aren't all in their menus (H-A9.18). Written from
/// the apps' own published help, in our words; they may change with new versions.
public enum CuratedShortcuts {
    public static let lists: [String: [(String, Combo, String)]] = {
        let browser: [(String, Combo, String)] = [
            ("Go to tab 1–8", Combo(code: 18, [.command]), "Tabs"),
            ("Go to the last tab", Combo(code: 25, [.command]), "Tabs"),
            ("Next tab", Combo(code: 124, [.command, .option]), "Tabs"),
            ("Previous tab", Combo(code: 123, [.command, .option]), "Tabs"),
            ("Address bar", Combo(code: 37, [.command]), "Navigation"),
            ("Find on page", Combo(code: 3, [.command]), "Page"),
        ]
        return [
            "com.google.Chrome": browser, "com.microsoft.edgemac": browser, "company.thebrowser.Browser": browser, "com.brave.Browser": browser,
            "org.mozilla.firefox": browser, "com.apple.Safari": browser,
            "com.tinyspeck.slackmacgap": [
                ("Jump to a conversation", Combo(code: 40, [.command]), "Navigation"),
                ("All unreads", Combo(code: 0, [.command, .shift]), "Navigation"),
                ("Previous unread", Combo(code: 126, [.option, .shift]), "Navigation"),
                ("Next unread", Combo(code: 125, [.option, .shift]), "Navigation"),
                ("Edit your last message", Combo(code: 126), "Messages"),
            ],
            "com.microsoft.VSCode": [
                ("Go to file", Combo(code: 35, [.command]), "Navigation"),
                ("Command palette", Combo(code: 35, [.command, .shift]), "General"),
                ("Toggle the terminal", Combo(code: 50, [.control]), "View"),
                ("Add cursor below", Combo(code: 125, [.command, .option]), "Editing"),
                ("Select next match", Combo(code: 2, [.command]), "Editing"),
            ],
        ]
    }()

    public static func entries(for bundleID: String?) -> [ShortcutEntry] {
        guard let b = bundleID, let l = lists[b] else { return [] }
        return l.map { ShortcutEntry(title: $0.0, keys: $0.1.display, mods: $0.1.mods, group: $0.2, source: .curated, bundleID: b) }
    }
}

/// skhd's config: "cmd + shift - k : command" lines and ":: mode" declarations (H-A9.16). Read-only.
public enum SkhdConfig {
    public static func entries(_ text: String) -> [ShortcutEntry] {
        var out: [ShortcutEntry] = []
        for raw in text.split(separator: "\n") {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") || line.hasPrefix("::") || line.hasPrefix(".") || line.isEmpty { continue }
            var mode = "default"
            if let r = line.range(of: "<") { mode = String(line[..<r.lowerBound]).trimmingCharacters(in: .whitespaces); line = String(line[r.upperBound...]) }
            guard let colon = line.range(of: ":") else { continue }
            let trigger = line[..<colon.lowerBound].trimmingCharacters(in: .whitespaces)
            let command = line[colon.upperBound...].trimmingCharacters(in: .whitespaces)
            let parts = trigger.components(separatedBy: " - ")
            let key = (parts.last ?? trigger).trimmingCharacters(in: .whitespaces)
            var mods = Mods()
            if parts.count > 1 {
                for m in parts[0].split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }) {
                    switch m {
                    case "cmd", "lcmd", "rcmd": mods.formUnion(Mods.bits(.command, .either))
                    case "alt", "lalt", "ralt": mods.formUnion(Mods.bits(.option, .either))
                    case "ctrl", "lctrl", "rctrl": mods.formUnion(Mods.bits(.control, .either))
                    case "shift", "lshift", "rshift": mods.formUnion(Mods.bits(.shift, .either))
                    case "hyper": mods.formUnion(Mods.bits(.command, .either).union(Mods.bits(.option, .either)).union(Mods.bits(.control, .either)).union(Mods.bits(.shift, .either)))
                    case "meh": mods.formUnion(Mods.bits(.option, .either).union(Mods.bits(.control, .either)).union(Mods.bits(.shift, .either)))
                    case "fn": mods.insert(.fn)
                    default: break
                    }
                }
            }
            let title = command.count > 60 ? String(command.prefix(57)) + "…" : command
            out.append(ShortcutEntry(title: title, keys: mods.glyphs() + key.uppercased(), mods: mods, group: "skhd (\(mode))", source: .otherTool))
        }
        return out
    }
}

// MARK: - Palettes (M6)

/// How palettes look (H-A9.58).
public struct PaletteSettings: Codable, Hashable, Sendable {
    public enum Style: String, Codable, CaseIterable, Sendable {
        case list, grid
        public var label: String { self == .list ? "List" : "Grid of buttons" }
    }
    public var style: Style = .list
    public var columns = 1
    public var fontSize = 13
    public var showIcons = true
    public var showHotkeys = true
    public var showTitle = true
    public var shrinkWhenAway = false
    public var opacity = 0.95
    public init() {}
}

/// A group shown as a palette of its hotkeys (H-A3.16, H-A9.56, H-A9.65).
public struct GroupPalette: Codable, Hashable, Sendable {
    /// Shown while the group is active (always, or while its mode is on).
    public var whileActive = false
    /// Shown when the app starts (a floating menu).
    public var atLaunch = false
    public var position: Settings.HUDPosition = .topRight
    /// Picking an item closes it (palette for one action).
    public var closeAfterPick = true
    public init() {}
}

/// A group's own menu-bar item listing its hotkeys (M11: H-A9.63, H-A4.93).
public struct GroupMenuBar: Codable, Hashable, Sendable {
    public var enabled = false
    /// Text next to the icon; may hold {var:Name} and {date}-style variables. Empty = icon only.
    public var title = ""
    public var icon = "bolt.circle"
    /// Seconds between title refreshes (0 = when settings or variables change).
    public var refreshS = 0
    public init() {}
}

public enum PaletteSource: Codable, Hashable, Sendable {
    case group(UUID)
    case activeHotkeys
    case allHotkeys
    case items([UUID])
    public var label: String {
        switch self {
        case .group: return "a group's hotkeys"
        case .activeHotkeys: return "the hotkeys that work here"
        case .allHotkeys: return "all hotkeys"
        case .items(let i): return "\(i.count) chosen hotkeys"
        }
    }
}

public enum PalettesChange: String, Codable, CaseIterable, Sendable {
    case show, hide, toggle, hideUntilAppSwitch
    public var label: String {
        switch self {
        case .show: return "Show all palettes"
        case .hide: return "Hide all palettes"
        case .toggle: return "Show or hide all palettes"
        case .hideUntilAppSwitch: return "Hide palettes until the next app switch"
        }
    }
}

/// Palette order: a hidden "01 " name prefix sorts; items named "-" are dividers (H-A9.57).
public enum PaletteOrder {
    public static func sorted(_ items: [Item]) -> [Item] {
        items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    public static func title(_ name: String) -> String {
        guard let r = name.range(of: #"^\d+\s+"#, options: .regularExpression) else { return name }
        return String(name[r.upperBound...])
    }
    public static func isDivider(_ i: Item) -> Bool { i.name.trimmingCharacters(in: .whitespaces) == "-" }
}

// MARK: - The hotkey list (M6)

/// One row of the list as a table: what it is, what it does, where (H-A9.23, H-A9.24, H-A10.26).
public struct HotkeyRow: Sendable {
    public var name: String
    public var triggers: String
    public var does: String
    public var kind: String
    public var whereText: String
    public var group: String
    public var uses: Int
    public var lastUsed: Date?
    public var state: String
    public var notes: String
}

public enum HotkeyTable {
    /// What an item does, as a kind ("Keys and shortcuts", "Text", "Apps", "Links") for grouping (H-A9.24).
    public static func kind(_ it: Item) -> String {
        guard it.enabled else { return "Turned off" }
        guard let a = it.actions.first(where: \.enabled)?.action else { return "Nothing yet" }
        switch a {
        case .pressKeys, .keyMacro, .setRemap, .command: return "Keys and shortcuts"
        case .typeText, .pasteText: return "Text"
        case .openApp, .appCommand, .switchApp: return "Apps"
        case .openURL, .webSearch: return "Links"
        case .openFile: return "Files"
        default: return "Other actions"
        }
    }

    public static func rows(_ doc: Document, _ items: [Item]? = nil) -> [HotkeyRow] {
        (items ?? doc.items).map { it in
            let g = doc.group(it.group)
            var whereParts: [String] = []
            if let g, !g.scope.isAll { whereParts.append(g.scope.label) }
            if !it.scope.isAll { whereParts.append(it.scope.label) }
            if let c = g?.condition, !c.isEmpty { whereParts.append("when " + c.text()) }
            if let c = it.condition, !c.isEmpty { whereParts.append("when " + c.text()) }
            let on = it.triggers.filter(\.enabled).count
            let state = !it.enabled || g?.enabled == false ? "Off" : (on < it.triggers.count ? "Partly off" : "On")
            return HotkeyRow(name: it.name, triggers: it.triggerSummary, does: it.actions.filter(\.enabled).map(\.action.summary).joined(separator: "; "),
                             kind: kind(it), whereText: whereParts.isEmpty ? "All apps" : whereParts.joined(separator: ", "), group: g?.name ?? "",
                             uses: it.useCount, lastUsed: it.lastUsed, state: state, notes: it.notes)
        }
    }

    static let header = ["Name", "Shortcut", "Does", "Works in", "Group", "Used", "Last used", "State", "Notes"]
    static func fields(_ r: HotkeyRow) -> [String] {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withFullDate]
        return [r.name, r.triggers, r.does, r.whereText, r.group, String(r.uses), r.lastUsed.map(f.string) ?? "", r.state, r.notes]
    }

    /// Spreadsheet form (H-A10.26).
    public static func csv(_ rows: [HotkeyRow]) -> String {
        func q(_ s: String) -> String { s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s }
        return ([header] + rows.map(fields)).map { $0.map(q).joined(separator: ",") }.joined(separator: "\n") + "\n"
    }
    /// Tab-separated, for pasting into a spreadsheet or table (H-A9.14).
    public static func tsv(_ rows: [HotkeyRow]) -> String {
        ([header] + rows.map(fields)).map { $0.map { $0.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\t") }
            .joined(separator: "\n") + "\n"
    }
    /// A Markdown table of cheat-sheet entries, by group (H-A9.14).
    public static func markdown(title: String, _ entries: [ShortcutEntry]) -> String {
        var out = "# \(title)\n"
        for (g, es) in CheatSheetFilter.grouped(entries) {
            out += "\n## \(g)\n\n| Shortcut | Command |\n|---|---|\n"
            for e in es { out += "| `\(e.keys.replacingOccurrences(of: "|", with: "\\|"))` | \(e.title.replacingOccurrences(of: "|", with: "\\|")) |\n" }
        }
        return out
    }
}

/// Search with qualifiers: app:, name:, group:, kind:, key: (H-A9.25).
public struct ListQuery: Equatable, Sendable {
    public var words: [String] = []
    public var app: String?
    public var name: String?
    public var group: String?
    public var kind: String?
    public var key: String?

    public init(_ text: String) {
        for part in text.lowercased().split(separator: " ").map(String.init) {
            if let r = part.range(of: ":"), r.lowerBound != part.startIndex {
                let k = String(part[..<r.lowerBound]), v = String(part[r.upperBound...])
                guard !v.isEmpty else { continue }
                switch k {
                case "app", "in": app = v
                case "name": name = v
                case "group": group = v
                case "kind", "does": kind = v
                case "key", "keys": key = v
                default: words.append(part)
                }
            } else {
                words.append(part)
            }
        }
    }

    public func matches(_ it: Item, _ doc: Document, triggerWords: (Trigger) -> String) -> Bool {
        if let n = name, !it.name.lowercased().contains(n) { return false }
        if let g = group, !(doc.group(it.group)?.name.lowercased().contains(g) ?? false) { return false }
        if let k = kind, !HotkeyTable.kind(it).lowercased().contains(k) { return false }
        if let a = app {
            let scopes = [it.scope, doc.group(it.group)?.scope ?? AppScope()]
            let named = scopes.flatMap(\.apps).contains { $0.name.lowercased().contains(a) || $0.bundleID.lowercased().contains(a) }
            if !named { return false }
        }
        if let k = key, !(it.triggers.map(triggerWords).joined(separator: " ") + " " + it.triggerSummary.lowercased()).contains(k) { return false }
        guard !words.isEmpty else { return true }
        let hay = ([it.name, it.notes, it.triggerSummary] + it.triggers.map(triggerWords) + it.actions.map(\.action.summary)).joined(separator: " ").lowercased()
        return words.allSatisfy { hay.contains($0) }
    }
}

/// Filters beside the search box (H-A9.26).
public struct ListFilters: Equatable, Sendable {
    public enum Apps: Equatable, Sendable { case all, globalOnly, app(String) }
    public var mods = Set<ModKind>()
    public var apps: Apps = .all
    public init() {}
    public var isEmpty: Bool { mods.isEmpty && apps == .all }

    public func matches(_ it: Item, _ doc: Document) -> Bool {
        if !mods.isEmpty {
            let ok = it.triggers.contains { t in
                guard case .hotkey(let c) = t.kind else { return false }
                return mods.allSatisfy { c.mods.has($0) }
            }
            if !ok { return false }
        }
        let scopes = [it.scope, doc.group(it.group)?.scope ?? AppScope()]
        switch apps {
        case .all: return true
        case .globalOnly: return scopes.allSatisfy(\.isAll)
        case .app(let b): return scopes.allSatisfy { $0.allows(RunningApp(bundleID: b)) } && scopes.contains { !$0.isAll }
        }
    }
}

/// "About N minutes saved": each run counts a few seconds (H-A9.30).
public enum TimeSaved {
    public static let secondsPerRun = 3
    public static func label(_ uses: Int) -> String {
        let s = uses * secondsPerRun
        if s < 120 { return "about \(s) s" }
        if s < 7200 { return "about \(s / 60) min" }
        return String(format: "about %.1f h", Double(s) / 3600)
    }
}

/// Presenter mode: pressed keys on screen, the pointer and clicks highlighted, a spotlight (H-A9.51).
public struct PresenterSettings: Codable, Hashable, Sendable {
    public var showKeys = true
    /// Only shortcuts (keys with ⌘ ⌃ ⌥), not plain typing (so passwords and text don't show).
    public var shortcutsOnly = true
    public var showClicks = true
    public var ringPointer = false
    public var spotlight = false
    public var position: Settings.HUDPosition = .bottomCentre
    /// Stops by itself after this many minutes without keys or clicks, 0 = never.
    public var autoStopMinutes = 10
    public init() {}
}
