import Foundation

// MARK: - App-wide settings for the shell (M15)

/// Updates, crash reports, Dock, scripting, backups, sync and the drop-in folder (M15). These are kept when the user
/// switches profile: a profile is a set of hotkeys and their settings, not a different copy of the app.
public struct ShipSettings: Codable, Hashable, Sendable {
    /// Automatic update checks: off by default, so the app never goes online unless asked (H-A11.27, H-A11.40).
    public var autoUpdateCheck = false
    public var updateInterval: UpdateInterval = .weekly
    public var betaUpdates = false
    public var crashReports: CrashPref = .ask
    /// Always show in the Dock, not only while a window is open (H-A11.5).
    public var showInDock = false
    /// A left click on the menu-bar icon opens the main window; the menu is on a right click (H-A11.1).
    public var leftClickOpensWindow = false
    /// AppleScript and the command-line tool may control the app (H-A11.53).
    public var allowScripting = true
    /// When set, URLs and the command line must carry it as key=… / --key (H-A11.50).
    public var secret = ""
    /// Days of daily backups kept (H-A10.36).
    public var backupDays = 14
    /// Another folder for backups; empty = Backups next to the settings file.
    public var backupFolder = ""
    /// Files dropped in the Drop In folder are imported, switched off (H-A10.29).
    public var dropInFolder = false
    /// The stuck-modifier check also clears held keys after this many idle seconds (H-A11.76); 0 = never.
    public var stuckClearSeconds = 60
    /// Things the app remembers for itself; never shown as settings, never reset.
    public var state = ShipState()
    public init() {}

    public enum UpdateInterval: String, Codable, CaseIterable, Sendable {
        case daily, weekly, monthly
        public var label: String { self == .daily ? "Every day" : self == .weekly ? "Every week" : "Every month" }
        public var seconds: TimeInterval { self == .daily ? 86_400 : self == .weekly ? 7 * 86_400 : 30 * 86_400 }
    }
    /// "Always send" isn't offered: nothing leaves the Mac unless the user clicks Send.
    public enum CrashPref: String, Codable, CaseIterable, Sendable {
        case ask, never
        public var label: String { self == .ask ? "Ask after a crash" : "Never ask" }
    }
}

public struct ShipState: Codable, Hashable, Sendable {
    /// The name of the profile this file is (H-A10.19).
    public var profile = "Default"
    /// The version that last ran, for backups at update and What's New (H-A10.36, H-A11.41).
    public var lastVersion = ""
    public var lastUpdateCheck: Date?
    public var skippedVersion = ""
    /// Remind Me Later: no automatic alert before this time.
    public var remindAfter: Date?
    /// The sync file in a cloud folder; empty = not syncing (H-A10.38).
    public var syncFile = ""
    /// The sync file's content we last wrote or read.
    public var syncHash = ""
    public init() {}
}

// MARK: - Versions and update checks (H-A11.40)

/// "1.2.3", "v1.2", "1.3.0-beta.2". A version with a pre-release part comes before the same version without one.
public struct AppVersion: Comparable, CustomStringConvertible, Sendable {
    public var parts: [Int]
    public var pre: String
    public init?(_ s: String) {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("v") || t.hasPrefix("V") { t.removeFirst() }
        let split = t.split(separator: "-", maxSplits: 1).map(String.init)
        guard let head = split.first, !head.isEmpty else { return nil }
        let nums = head.split(separator: ".").map { Int($0) }
        guard !nums.isEmpty, !nums.contains(nil) else { return nil }
        parts = nums.map { $0! }
        pre = split.count > 1 ? split[1] : ""
    }
    public var description: String { parts.map(String.init).joined(separator: ".") + (pre.isEmpty ? "" : "-" + pre) }
    public var isBeta: Bool { !pre.isEmpty }
    public static func < (a: AppVersion, b: AppVersion) -> Bool {
        let n = max(a.parts.count, b.parts.count)
        for i in 0..<n {
            let x = i < a.parts.count ? a.parts[i] : 0, y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y }
        }
        if a.pre == b.pre { return false }
        if a.pre.isEmpty { return false }
        if b.pre.isEmpty { return true }
        return a.pre.compare(b.pre, options: .numeric) == .orderedAscending
    }
    public static func == (a: AppVersion, b: AppVersion) -> Bool { !(a < b) && !(b < a) }
}

public struct AppRelease: Equatable, Sendable {
    public var version: String
    public var page: String
    public var notes: String
    public var beta: Bool
    public init(version: String, page: String, notes: String, beta: Bool) { self.version = version; self.page = page; self.notes = notes; self.beta = beta }
}

public enum UpdateCheck {
    /// Reads a GitHub releases list, or our own small feed ({"version", "url", "notes", "beta"} or a list of them).
    public static func parse(_ data: Data) -> [AppRelease] {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let list: [[String: Any]] = (json as? [[String: Any]]) ?? ((json as? [String: Any]).map { [$0] } ?? [])
        return list.compactMap { d in
            if d["draft"] as? Bool == true { return nil }
            guard let v = (d["tag_name"] as? String) ?? (d["version"] as? String), let parsed = AppVersion(v) else { return nil }
            let page = (d["html_url"] as? String) ?? (d["url"] as? String) ?? ""
            let notes = (d["body"] as? String) ?? (d["notes"] as? String) ?? ""
            let beta = (d["prerelease"] as? Bool) ?? (d["beta"] as? Bool) ?? parsed.isBeta
            return AppRelease(version: parsed.description, page: page, notes: notes, beta: beta)
        }
    }

    /// The newest release worth offering, or nil.
    public static func newest(_ releases: [AppRelease], current: String, beta: Bool, skipped: String) -> AppRelease? {
        guard let cur = AppVersion(current) else { return nil }
        return releases
            .filter { r in (beta || !r.beta) && r.version != skipped && (AppVersion(r.version).map { $0 > cur } ?? false) }
            .max { AppVersion($0.version)! < AppVersion($1.version)! }
    }

    /// Whether an automatic check is due.
    public static func due(_ s: ShipSettings, now: Date) -> Bool {
        guard s.autoUpdateCheck else { return false }
        guard let last = s.state.lastUpdateCheck else { return true }
        return now.timeIntervalSince(last) >= s.updateInterval.seconds
    }
}

/// What changed in each version, shown once after an update (H-A11.41).
public enum ReleaseNotes {
    public static let all: [(version: String, lines: [String])] = [
        ("0.1.1", [
            "Clicking a Shortcut field records keys again.",
            "Settings has a sidebar, so every page's name shows in full.",
            "The search box in Add Action… takes typing at once; shortcut options no longer get cut off.",
            "Press Keys skips empty key slots; scheduled hotkeys follow clock and time-zone changes and wake from sleep.",
            "Abbreviations forget what was typed after a 5-second pause.",
        ]),
        ("0.1.0", [
            "Hotkeys for anything: keys, sequences, taps, holds, mouse buttons, trackpad gestures and more.",
            "Key remapping, a Hyper key, tap-hold and layers.",
            "Window management, app and window switchers, text expansion and macros.",
            "Click and scroll with the keyboard.",
            "A command-line tool, AppleScript, URL commands and a local web server.",
            "Profiles, automatic backups and sync through a cloud folder.",
        ]),
    ]
    /// Notes for versions after `since` up to `current`, newest first.
    public static func since(_ since: String, current: String) -> [(version: String, lines: [String])] {
        guard let cur = AppVersion(current) else { return [] }
        let from = AppVersion(since)
        return all.filter { n in
            guard let v = AppVersion(n.version) else { return false }
            return v <= cur && (from.map { v > $0 } ?? true)
        }
    }
    /// Whether What's New should show: a real update, not a first launch.
    public static func shouldShow(lastVersion: String, current: String) -> Bool {
        guard !lastVersion.isEmpty, let a = AppVersion(lastVersion), let b = AppVersion(current) else { return false }
        return a < b
    }
}

// MARK: - Usage statistics (H-A10.9)

public enum UsageStats {
    public struct Row: Equatable, Sendable {
        public var id: UUID
        public var name: String
        public var uses: Int
        public var lastUsed: Date?
        public var secondsSaved: Double
    }

    /// Seconds one run saves: the item's own figure, or an estimate. Typed text saves the time to type it at about
    /// 5 characters a second, less the abbreviation; anything else 2 seconds of reaching for menus and the mouse.
    public static func perRun(_ it: Item) -> Double {
        if it.options.secondsSaved > 0 { return it.options.secondsSaved }
        var chars = 0
        for s in it.actions {
            switch s.action {
            case .typeText(let t), .pasteText(let t): chars += t.count
            case .insertSnippet(let sn): chars += sn.text.count
            default: break
            }
        }
        guard chars > 0 else { return 2 }
        let abbr = it.triggers.compactMap { t -> Int? in if case .abbreviation(let a) = t.kind { return a.text.count }; return nil }.first ?? 0
        return max(0.5, Double(chars - abbr) / 5)
    }

    public static func rows(_ doc: Document) -> [Row] {
        doc.items.filter { $0.useCount > 0 }
            .map { Row(id: $0.id, name: $0.name, uses: $0.useCount, lastUsed: $0.lastUsed, secondsSaved: Double($0.useCount) * perRun($0)) }
            .sorted { $0.uses != $1.uses ? $0.uses > $1.uses : $0.name < $1.name }
    }

    public static func totalSeconds(_ doc: Document) -> Double { rows(doc).reduce(0) { $0 + $1.secondsSaved } }

    /// "3 h 20 min", "45 min", "30 s".
    public static func duration(_ s: Double) -> String {
        let t = Int(s.rounded())
        if t < 60 { return "\(t) s" }
        if t < 3600 { return "\(t / 60) min" }
        let h = t / 3600, m = (t % 3600) / 60
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }
}

// MARK: - Settings tabs: search, changed settings, reset per section (H-A9.29, H-A9.31, H-A11.45)

public enum SettingsTab: String, CaseIterable, Sendable {
    case general, timing, hyper, context, cheatSheet, windows, snippets, mouse, trackpad, keyClick, switchers, automation,
         safety, app, keys, status

    public var title: String {
        switch self {
        case .general: return "General"
        case .timing: return "Timing"
        case .hyper: return "Hyper Key"
        case .context: return "Apps & Context"
        case .cheatSheet: return "Cheat Sheet"
        case .windows: return "Windows"
        case .snippets: return "Snippets"
        case .mouse: return "Mouse"
        case .trackpad: return "Trackpad"
        case .keyClick: return "Keyboard Clicking"
        case .switchers: return "Switchers"
        case .automation: return "Automation"
        case .safety: return "Safety"
        case .app: return "App & Updates"
        case .keys: return "Key Remapping"
        case .status: return "Status"
        }
    }

    /// The top-level settings each tab owns. Open-at-login stays out: macOS holds the real state.
    public var keys: [String] {
        switch self {
        case .general: return ["toggleShortcut", "openShortcut", "showMenuBarIcon", "menuBarIcon", "confirmQuit", "appearance",
                               "hudForAll", "hudPosition", "hudSeconds", "notifyOnFailure", "logLevel"]
        case .timing: return ["tapMaxMs", "multiTapGapMs", "longPressMs", "repeatDelayMs", "repeatIntervalMs", "modifierHoldMs"]
        case .hyper: return ["hyper"]
        case .context: return ["context"]
        case .cheatSheet: return ["cheatSheet", "palettes", "presenter", "indexInSpotlight", "listKeys"]
        case .windows: return ["windows"]
        case .snippets: return ["snippets"]
        case .mouse: return ["mouse"]
        case .trackpad: return ["trackpad"]
        case .keyClick: return ["keyClick"]
        case .switchers: return ["switcher"]
        case .automation: return ["macros"]
        case .safety: return ["runawayPerSecond", "emergencyStop", "runAllDuplicates"]
        case .app: return ["ship"]
        case .keys: return ["remap", "advanced"]
        case .status: return []
        }
    }

    public static func owner(of key: String) -> SettingsTab? { allCases.first { $0.keys.contains(key) } }
}

public enum SettingsDiff {
    public struct Change: Equatable, Sendable {
        public var tab: SettingsTab?
        public var path: String
        public var now: String
        public var standard: String
        /// "Hud position", "Snippets › Expand after".
        public var label: String {
            path.split(separator: ".").map { SettingsDiff.words(String($0)) }.joined(separator: " › ")
        }
    }

    /// Paths the user doesn't set as such: hotkeys on/off, open at login, and what the app remembers for itself.
    static let ignored: Set<String> = ["hotkeysEnabled", "launchAtLogin", "ship.state"]

    public static func changes(_ s: Settings) -> [Change] {
        guard let a = flatten(s), let b = flatten(Settings()) else { return [] }
        return Set(a.keys).union(b.keys).sorted().compactMap { k in
            if ignored.contains(where: { k == $0 || k.hasPrefix($0 + ".") }) { return nil }
            let x = a[k] ?? "—", y = b[k] ?? "—"
            guard x != y else { return nil }
            return Change(tab: SettingsTab.owner(of: String(k.split(separator: ".")[0])), path: k, now: x, standard: y)
        }
    }

    /// Puts one tab's settings back to how they come (keeps what the app remembers for itself).
    public static func reset(_ tab: SettingsTab, in s: Settings) -> Settings {
        guard var d = object(s), let def = object(Settings()) else { return s }
        for k in tab.keys { d[k] = def[k] }
        guard let data = try? JSONSerialization.data(withJSONObject: d), var out = try? Store.decoder().decode(Settings.self, from: data) else { return s }
        out.ship.state = s.ship.state
        return out
    }

    static func object(_ s: Settings) -> [String: Any]? {
        guard let data = try? Store.encoder().encode(s) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// "a.b.c" → readable value. Lists are compared whole.
    static func flatten(_ s: Settings) -> [String: String]? {
        guard let o = object(s) else { return nil }
        var out: [String: String] = [:]
        func walk(_ v: Any, _ p: String) {
            if let d = v as? [String: Any], !d.isEmpty {
                for (k, x) in d { walk(x, p.isEmpty ? k : p + "." + k) }
            } else {
                out[p] = text(v)
            }
        }
        walk(o, "")
        return out
    }

    static func text(_ v: Any) -> String {
        if let b = v as? Bool { return b ? "on" : "off" }
        if let n = v as? NSNumber { return n.stringValue }
        if let s = v as? String { return s.isEmpty ? "(empty)" : s }
        if v is NSNull { return "(none)" }
        if let a = v as? [Any], a.isEmpty { return "(none)" }
        if let d = v as? [String: Any], d.isEmpty { return "(none)" }
        if let a = v as? [Any] { return "\(a.count) entries" }
        return "\(v)"
    }

    /// "hudPosition" → "Hud position".
    public static func words(_ key: String) -> String {
        var out = ""
        for ch in key {
            if ch.isUppercase, !out.isEmpty { out += " " + ch.lowercased() } else { out.append(ch) }
        }
        return out.prefix(1).uppercased() + out.dropFirst()
    }
}

/// Words people type when looking for a setting, and the tab that has it (H-A9.29).
public enum SettingsIndex {
    public struct Entry: Equatable, Sendable {
        public var tab: SettingsTab
        public var label: String
        public var words: String
    }

    public static let entries: [Entry] = [
        e(.general, "Turn hotkeys on/off shortcut", "pause enable disable all toggle"),
        e(.general, "Open this window shortcut", "editor main window"),
        e(.general, "Open at login", "startup launch login items boot"),
        e(.general, "Menu bar icon", "status item tray hide icon"),
        e(.general, "Ask before quitting", "confirm quit"),
        e(.general, "Appearance", "dark light mode theme"),
        e(.general, "Notices for every hotkey", "hud toast banner position notify"),
        e(.general, "Notify me when an action fails", "error failure notification"),
        e(.timing, "Quick tap and double tap timing", "tap double triple multi speed ms"),
        e(.timing, "Long press", "hold duration ms"),
        e(.timing, "Repeating hotkeys", "repeat rate delay auto-repeat"),
        e(.hyper, "Hyper key", "caps lock hyper ctrl opt cmd shift meh"),
        e(.hyper, "Caps Lock pressed alone", "escape tap caps"),
        e(.context, "Apps where hotkeys are off", "ignore exclude app blacklist games"),
        e(.context, "Secure Input", "password field login"),
        e(.cheatSheet, "Cheat sheet", "overlay hold cmd list shortcuts help"),
        e(.cheatSheet, "Palettes", "launcher list floating"),
        e(.cheatSheet, "Presenter mode", "show keys screencast recording keystrokes"),
        e(.cheatSheet, "Spotlight", "search index"),
        e(.windows, "Window snapping", "snap drag edge tile half quarter"),
        e(.windows, "Window layouts and gaps", "gap margin grid layout"),
        e(.snippets, "Text expansion", "snippet abbreviation expand autocorrect autotext"),
        e(.snippets, "Clipboard history", "paste history clips"),
        e(.mouse, "Mouse buttons and gestures", "button wheel scroll drag gesture"),
        e(.mouse, "Pointer speed and acceleration", "pointer cursor speed acceleration"),
        e(.mouse, "Scroll direction and smooth scrolling", "natural reverse smooth scroll"),
        e(.trackpad, "Trackpad gestures", "touch fingers tap swipe pinch force click magic"),
        e(.trackpad, "Magic Mouse", "magic mouse middle click"),
        e(.keyClick, "Click with hints", "homerow labels keyboard click vimium"),
        e(.keyClick, "Scroll with the keyboard", "hjkl scroll mode"),
        e(.switchers, "App and window switcher", "alt tab cmd tab switcher windows"),
        e(.automation, "Macros and variables", "macro record variable step"),
        e(.automation, "Local web server and OSC", "http webhook server osc port"),
        e(.safety, "Emergency stop", "panic stop runaway safe"),
        e(.safety, "Several hotkeys on one shortcut", "duplicate conflict chooser"),
        e(.app, "Check for updates", "update version new release beta"),
        e(.app, "Show in the Dock", "dock icon"),
        e(.app, "Crash reports", "crash report quit unexpectedly"),
        e(.app, "Profiles", "profile work gaming set switch"),
        e(.app, "Backups and restore", "backup restore revert undo history"),
        e(.app, "Sync with another Mac", "sync icloud dropbox cloud folder"),
        e(.app, "Command line and AppleScript", "cli terminal script applescript shortcuts url secret"),
        e(.app, "Drop-in folder", "import folder drop"),
        e(.app, "Usage statistics", "stats time saved count"),
        e(.app, "Changed settings", "difference default reset"),
        e(.app, "Privacy", "privacy data online network"),
        e(.status, "Accessibility permission", "permission accessibility not working broken"),
        e(.status, "Troubleshooting", "problem not working help fix reset permissions"),
        e(.status, "Settings file and log", "file folder log finder"),
    ]

    static func e(_ t: SettingsTab, _ l: String, _ w: String) -> Entry { Entry(tab: t, label: l, words: w) }

    /// Entries whose label, words or tab name contain every typed word.
    public static func search(_ q: String) -> [Entry] {
        let words = q.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        return entries.filter { en in
            let hay = (en.label + " " + en.words + " " + en.tab.title).lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }
}

// MARK: - Command line (H-A11.52, H-A11.74, H-A5.57, H-A1.68, H-A3.18, H-A4.40, H-A10.43)

public enum CLICommand: Equatable, Sendable {
    case help, version, status
    case run(String, value: String?)
    case trigger(String, value: String?)
    case enable(String), disable(String), toggle(String)
    case hotkeys(Action.HotkeysSwitch)
    case set(String, String), get(String)
    case list(detailed: Bool), groups
    case type(String), key(String)
    case virtualKey(String, VirtualKeyChange)
    case settings(String?), edit(String)
    case load(String), merge(String)
    case profiles, profile(String)
    case devices
    case windows(detailed: Bool), focus(String), focusLast, showSwitcher, hideSwitcher
    case backup(String?)
    case stats
}

public struct CLIRequest: Equatable, Sendable {
    public var command: CLICommand
    public var json = false
    public var secret: String?
    public init(_ c: CLICommand) { command = c }

    /// Reads arguments as typed after the tool's name. Paths are made absolute from `cwd`.
    public static func parse(_ args: [String], cwd: String = "/") -> Result<CLIRequest, CLIError> {
        var rest: [String] = []
        var json = false, detailed = false
        var value: String?, secret: String?
        var i = 0
        while i < args.count {
            let a = args[i]
            switch a {
            case "--json": json = true
            case "--detailed", "--detailed-list", "-d": detailed = true
            case "--value", "-v":
                guard i + 1 < args.count else { return .failure(CLIError("--value needs a value.")) }
                value = args[i + 1]; i += 1
            case "--key":
                guard i + 1 < args.count else { return .failure(CLIError("--key needs the secret.")) }
                secret = args[i + 1]; i += 1
            // Window switcher spellings (H-A11.74).
            case "--list": rest.insert("windows", at: 0)
            case "--focus": rest.insert("focus", at: 0)
            case "--focusUsingLastFocusOrder", "--focus-last": rest.insert("focus-last", at: 0)
            case "--show": rest.insert("show", at: 0)
            case "--hide": rest.insert("hide", at: 0)
            case "--help", "-h": rest.insert("help", at: 0)
            case "--version": rest.insert("version", at: 0)
            default: rest.append(a)
            }
            i += 1
        }
        if args.contains("--detailed-list"), rest.first != "windows" { rest.insert("windows", at: 0) }
        guard let verb = rest.first?.lowercased() else { return .success(with(.help, json, secret)) }
        let more = Array(rest.dropFirst())
        let arg = more.joined(separator: " ")
        func need(_ what: String) -> CLIError { CLIError("“\(verb)” needs \(what). Try: grabwell-hotkeys help") }
        func path(_ p: String) -> String {
            let x = (p as NSString).expandingTildeInPath
            return x.hasPrefix("/") ? x : (cwd as NSString).appendingPathComponent(x)
        }
        let c: CLICommand
        switch verb {
        case "help": c = .help
        case "version": c = .version
        case "status": c = .status
        case "run": guard !arg.isEmpty else { return .failure(need("a hotkey name")) }; c = .run(arg, value: value)
        case "trigger": guard !arg.isEmpty else { return .failure(need("a trigger name")) }; c = .trigger(arg, value: value)
        case "enable": guard !arg.isEmpty else { return .failure(need("a hotkey name")) }; c = .enable(arg)
        case "disable": guard !arg.isEmpty else { return .failure(need("a hotkey name")) }; c = .disable(arg)
        case "toggle": guard !arg.isEmpty else { return .failure(need("a hotkey name")) }; c = .toggle(arg)
        case "on": c = .hotkeys(.resume)
        case "off": c = .hotkeys(.pause)
        case "hotkeys":
            switch more.first?.lowercased() {
            case "on": c = .hotkeys(.resume)
            case "off": c = .hotkeys(.pause)
            case "toggle": c = .hotkeys(.toggle)
            default: return .failure(need("on, off or toggle"))
            }
        case "set":
            guard more.count >= 1 else { return .failure(need("a variable name and a value")) }
            c = .set(more[0], value ?? more.dropFirst().joined(separator: " "))
        case "get": guard !arg.isEmpty else { return .failure(need("a variable name")) }; c = .get(arg)
        case "list": c = .list(detailed: detailed)
        case "groups": c = .groups
        case "type": guard !arg.isEmpty else { return .failure(need("some text")) }; c = .type(arg)
        case "key", "keys", "press": guard !arg.isEmpty else { return .failure(need("a key like cmd+shift+4")) }; c = .key(arg)
        case "vkey", "virtual-key":
            guard more.count >= 2, let ch = VirtualKeyChange(rawValue: more[0].lowercased()) else { return .failure(need("press, release, tap or toggle and a name")) }
            c = .virtualKey(more.dropFirst().joined(separator: " "), ch)
        case "settings": c = .settings(more.first)
        case "edit": guard !arg.isEmpty else { return .failure(need("a hotkey name")) }; c = .edit(arg)
        case "load": guard !arg.isEmpty else { return .failure(need("a settings file")) }; c = .load(path(arg))
        case "merge", "import": guard !arg.isEmpty else { return .failure(need("a file")) }; c = .merge(path(arg))
        case "profiles": c = .profiles
        case "profile": guard !arg.isEmpty else { return .failure(need("a profile name")) }; c = .profile(arg)
        case "devices": c = .devices
        case "windows": c = .windows(detailed: detailed)
        case "focus": guard !arg.isEmpty else { return .failure(need("a window number or title")) }; c = .focus(arg)
        case "focus-last": c = .focusLast
        case "show": c = .showSwitcher
        case "hide": c = .hideSwitcher
        case "backup": c = .backup(more.first.map(path))
        case "stats": c = .stats
        default: return .failure(CLIError("Unknown command “\(verb)”. Try: grabwell-hotkeys help"))
        }
        return .success(with(c, json, secret))
    }

    static func with(_ c: CLICommand, _ json: Bool, _ secret: String?) -> CLIRequest {
        var r = CLIRequest(c); r.json = json; r.secret = secret; return r
    }

    /// Commands that only read; everything else changes something or acts.
    public var readOnly: Bool {
        switch command {
        case .help, .version, .status, .get, .list, .groups, .profiles, .devices, .windows, .stats: return true
        default: return false
        }
    }

    public static let usage = """
    Usage: grabwell-hotkeys <command> [options]

    Hotkeys
      run <name> [--value v]      Run a hotkey or snippet (name, abbreviation or id)
      trigger <name> [--value v]  Fire a named trigger (When… ▸ a named trigger)
      enable|disable|toggle <name>
      on | off | hotkeys toggle   Turn all hotkeys on or off
      list [--detailed] [--json]  List hotkeys; groups lists groups
      edit <name>                 Open a hotkey in the editor
    Keys and text
      type <text>                 Type text into the front app
      key <keys>                  Press keys, e.g. cmd+shift+4 or "cmd+c cmd+v"
      vkey press|release|tap|toggle <name>
    Variables
      set <name> <value> | get <name>
    Settings
      settings [pane]             Open Settings
      load <file>                 Replace the settings with a file (a backup is kept)
      merge <file>                Add hotkeys from an export (they arrive switched off)
      profiles | profile <name>   List or switch profiles
      backup [file]               Save a full backup
      stats | devices | status | version
    Windows
      windows [--detailed]        List windows (also --list, --detailed-list)
      focus <number|title>        Bring a window forward (also --focus)
      focus-last                  The window used before this one
      show | hide                 Show or hide the window switcher
    Options
      --json                      Answer in JSON
      --key <secret>              The secret, when one is set in Settings ▸ App & Updates
    """
}

public struct CLIError: Error, Equatable, Sendable {
    public var message: String
    public init(_ m: String) { message = m }
}

/// "cmd+shift+4", "⌘⇧4", "ctrl-opt-space": one or more combos separated by spaces.
public enum ComboText {
    public static func parse(_ text: String) -> [Combo]? {
        let parts = text.split(separator: " ").map(String.init)
        guard !parts.isEmpty else { return nil }
        var out: [Combo] = []
        for p in parts {
            guard let c = one(p) else { return nil }
            out.append(c)
        }
        return out
    }

    static func one(_ p: String) -> Combo? {
        var s = p
        var kinds = Set<ModKind>()
        let glyphs: [Character: ModKind] = ["⌘": .command, "⇧": .shift, "⌥": .option, "⌃": .control]
        while let f = s.first, let k = glyphs[f], s.count > 1 { kinds.insert(k); s.removeFirst() }
        var tokens = s.split(whereSeparator: { $0 == "+" || $0 == "-" }).map { $0.lowercased() }
        if s.hasSuffix("+") || s.hasSuffix("-"), s.count > 1 { tokens.append(String(s.last!)) }
        guard let keyName = tokens.popLast() else { return nil }
        let names: [String: ModKind] = ["cmd": .command, "command": .command, "shift": .shift, "opt": .option, "option": .option,
                                        "alt": .option, "ctrl": .control, "control": .control, "fn": .fn]
        for t in tokens {
            guard let k = names[t] else { return nil }
            kinds.insert(k)
        }
        guard let code = KeySimulator.keyCode(keyName) else { return nil }
        return Combo(code: code, kinds)
    }
}

// MARK: - Run from elsewhere (H-A11.55)

public enum RunSnippets {
    public struct Snippet: Equatable, Sendable {
        public var title: String
        public var text: String
    }

    public static func url(_ name: String, secret: String) -> String {
        var c = URLComponents()
        c.scheme = "grabwell-hotkeys"; c.host = "run"
        c.queryItems = [URLQueryItem(name: "name", value: name)] + (secret.isEmpty ? [] : [URLQueryItem(name: "key", value: secret)])
        return c.string ?? ""
    }

    public static func make(_ name: String, appName: String, secret: String) -> [Snippet] {
        let q = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let sh = "'" + name.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let key = secret.isEmpty ? "" : " --key '" + secret.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let u = url(name, secret: secret)
        return [
            Snippet(title: "AppleScript", text: "tell application \"\(appName)\" to run hotkey \"\(q)\""),
            Snippet(title: "Terminal", text: "grabwell-hotkeys run \(sh)\(key)"),
            Snippet(title: "URL", text: u),
            Snippet(title: "Shortcuts app", text: "Add an “Open URLs” action with: \(u)"),
            Snippet(title: "Shell (without the tool)", text: "open '\(u.replacingOccurrences(of: "'", with: "'\\''"))'"),
        ]
    }

    /// A file that runs the hotkey when opened: a web location Finder hands to our URL scheme.
    public static func webloc(_ url: String) -> Data {
        (try? PropertyListSerialization.data(fromPropertyList: ["URL": url], format: .xml, options: 0)) ?? Data()
    }
}

// MARK: - Sharing: libraries and safe import (H-A10.23, H-A10.50)

/// Shown before importing a shared file.
public struct BundleInfo: Codable, Hashable, Sendable {
    public var name = ""
    public var author = ""
    public var description = ""
    public var link = ""
    public var created = Date()
    public var appVersion = ""
    public init(name: String = "", author: String = "", description: String = "", link: String = "", appVersion: String = "") {
        self.name = name; self.author = author; self.description = description; self.link = link; self.appVersion = appVersion
    }
}

public struct ImportPreview: Equatable, Sendable {
    public var title: String
    public var info: BundleInfo?
    public var items: [String]
    public var groups: [String]
    public var bytes: Int
    /// Things worth knowing first: scripts, shell commands, keys taken from the user's own hotkeys.
    public var warnings: [String]

    public static func make(_ b: Store.Bundle, bytes: Int, fileName: String, into doc: Document) -> ImportPreview {
        var w: [String] = []
        let scripted = b.items.filter(runsCode)
        if !scripted.isEmpty {
            w.append("\(scripted.count) of them run scripts or shell commands: " + scripted.prefix(5).map { "“\($0.name)”" }.joined(separator: ", ")
                     + (scripted.count > 5 ? "…" : "") + ". Look at them before turning them on.")
        }
        for it in b.items {
            for t in it.triggers where t.enabled {
                guard case .hotkey = t.kind else { continue }
                if let mine = doc.items.first(where: { $0.enabled && $0.triggers.contains { $0.enabled && $0.kind == t.kind } }) {
                    w.append("“\(it.name)” uses \(t.display), which “\(mine.name)” already uses.")
                }
            }
        }
        let title = b.info.map { $0.name.isEmpty ? fileName : $0.name } ?? fileName
        return ImportPreview(title: title, info: b.info, items: b.items.map(\.name), groups: b.groups.map(\.name), bytes: bytes, warnings: w)
    }

    /// Runs shell, AppleScript, JavaScript, Automator or Shortcuts, directly or inside a macro.
    public static func runsCode(_ it: Item) -> Bool {
        guard let d = try? Store.encoder().encode(it.actions), let s = String(data: d, encoding: .utf8) else { return false }
        return ["\"runShell\"", "\"appleScript\"", "\"javaScript\"", "\"automator\"", "\"runShortcut\"", "\"script\""].contains { s.contains($0) }
    }
}

// MARK: - Sync through a file in a cloud folder (H-A10.38)

/// Only hotkeys and groups are synced, not the app's settings (which may differ per Mac).
public struct SyncPayload: Codable, Equatable, Sendable {
    public var formatVersion = Document.currentVersion
    public var written = Date()
    public var writer = ""
    public var groups: [Group]
    public var items: [Item]

    public init(_ doc: Document, writer: String) {
        self.writer = writer
        groups = doc.groups
        // Use counts are per Mac.
        items = doc.items.map { var it = $0; it.useCount = 0; it.lastUsed = nil; return it }
    }

    /// A fingerprint of what's synced, ignoring when and where it was written.
    public var hash: String {
        var c = self; c.written = Date(timeIntervalSince1970: 0); c.writer = ""
        guard let d = try? Store.encoder().encode(c) else { return "" }
        var h: UInt64 = 1469598103934665603
        for b in d { h = (h ^ UInt64(b)) &* 1099511628211 }
        return String(h, radix: 16)
    }

    public static func decode(_ data: Data) -> SyncPayload? {
        try? Store.decoder().decode(SyncPayload.self, from: data)
    }

    /// Takes the synced hotkeys in, keeping this Mac's use counts.
    public func apply(to doc: inout Document) {
        let counts = Dictionary(doc.items.map { ($0.id, ($0.useCount, $0.lastUsed)) }, uniquingKeysWith: { a, _ in a })
        doc.groups = groups.isEmpty ? doc.groups : groups
        doc.items = items.map { var it = $0; if let c = counts[it.id] { it.useCount = c.0; it.lastUsed = c.1 }; return it }
    }
}

// MARK: - Managed preferences for administrators (H-A10.47)

/// Keys an administrator can force with a configuration profile for the app's id.
public struct ManagedPolicy: Equatable, Sendable {
    public static let keys = ["DisableUpdateChecks", "DisableScripting", "DisableLocalServer", "ImportedHotkeysStayOff", "DisableSync"]
    public var forced: [String: Bool] = [:]
    public init(_ forced: [String: Bool] = [:]) { self.forced = forced.filter { Self.keys.contains($0.key) } }

    public var isEmpty: Bool { !forced.values.contains(true) }
    public func on(_ k: String) -> Bool { forced[k] == true }

    /// Settings with the forced values applied; `true` when something changed.
    public func apply(to s: inout Settings) -> Bool {
        let before = s
        if on("DisableUpdateChecks") { s.ship.autoUpdateCheck = false }
        if on("DisableScripting") { s.ship.allowScripting = false }
        if on("DisableLocalServer") { s.macros.server.enabled = false; s.macros.osc.enabled = false }
        if on("DisableSync") { s.ship.state.syncFile = "" }
        return s != before
    }

    public var lines: [String] {
        forced.filter(\.value).keys.sorted().map { k in
            switch k {
            case "DisableUpdateChecks": return "Update checks are turned off."
            case "DisableScripting": return "AppleScript and the command line are turned off."
            case "DisableLocalServer": return "The local web server and OSC are turned off."
            case "ImportedHotkeysStayOff": return "Imported hotkeys always arrive switched off."
            case "DisableSync": return "Sync is turned off."
            default: return k
            }
        }
    }
}

// MARK: - Troubleshooting (H-A9.55, H-A11.24)

public enum Troubleshooter {
    public struct Facts: Sendable {
        public var accessibility: Bool
        public var tapNeeded: Bool
        public var tapRunning: Bool
        public var hotkeysOn: Bool
        public var launchAtLogin: Bool
        public var secureInputApp: String?
        public var appPath: String
        /// Seconds since the last key the app saw; nil = none yet.
        public var lastKeyAge: Double?
        public var otherTools: [String]
        public var loadProblem: String?
        /// Seconds since the app opened: no keys yet only means something after a minute.
        public var runningFor: Double
        public init(accessibility: Bool, tapNeeded: Bool, tapRunning: Bool, hotkeysOn: Bool, launchAtLogin: Bool, secureInputApp: String?,
                    appPath: String, lastKeyAge: Double?, otherTools: [String], loadProblem: String?, runningFor: Double = 3600) {
            self.runningFor = runningFor
            self.accessibility = accessibility; self.tapNeeded = tapNeeded; self.tapRunning = tapRunning; self.hotkeysOn = hotkeysOn
            self.launchAtLogin = launchAtLogin; self.secureInputApp = secureInputApp; self.appPath = appPath; self.lastKeyAge = lastKeyAge
            self.otherTools = otherTools; self.loadProblem = loadProblem
        }
    }

    public enum Fix: String, Sendable { case openAccessibility, resetPermissions, restartListener, turnOn, openLoginItems, moveToApplications, showLog, none }

    public struct Check: Equatable, Sendable {
        public var title: String
        public var ok: Bool
        public var detail: String
        public var fix: Fix
    }

    public static func checks(_ f: Facts) -> [Check] {
        var out: [Check] = []
        out.append(Check(title: "Hotkeys are on", ok: f.hotkeysOn, detail: f.hotkeysOn ? "" : "All hotkeys are switched off.", fix: .turnOn))
        out.append(Check(title: "Accessibility permission", ok: f.accessibility,
                         detail: f.accessibility ? "" : "macOS hasn't allowed the app to see keys yet.", fix: .openAccessibility))
        if f.accessibility && f.tapNeeded {
            // Granted but no keys arrive: typical after an update replaced the app (H-A11.24).
            let silent = f.tapRunning && f.lastKeyAge == nil && f.runningFor > 60
            out.append(Check(title: "Keyboard listener", ok: f.tapRunning && !silent,
                             detail: !f.tapRunning ? "The listener isn't running." :
                                silent ? "Permission is on but no keys have arrived. macOS may still have the permission of an older copy: reset it." : "",
                             fix: !f.tapRunning ? .restartListener : .resetPermissions))
        }
        out.append(Check(title: "Secure Input", ok: f.secureInputApp == nil,
                         detail: f.secureInputApp.map { "\($0) has Secure Input on (a password field is active), so macOS hides keys from every app. Close that field or app." } ?? "",
                         fix: .none))
        let inApps = f.appPath.hasPrefix("/Applications/") || f.appPath.contains("/Applications/")
        let translocated = f.appPath.contains("/AppTranslocation/")
        out.append(Check(title: "App location", ok: inApps && !translocated,
                         detail: translocated ? "macOS is running the app from a temporary copy, so permissions don't stick. Move it to Applications and open it from there."
                            : inApps ? "" : "The app isn't in Applications. Permissions and Open at Login work best from there.",
                         fix: .moveToApplications))
        out.append(Check(title: "Settings file", ok: f.loadProblem == nil, detail: f.loadProblem ?? "", fix: .showLog))
        if !f.otherTools.isEmpty {
            out.append(Check(title: "Other keyboard tools", ok: false,
                             detail: "Also running: \(f.otherTools.joined(separator: ", ")). Two tools on the same keys can get in each other's way.", fix: .none))
        }
        return out
    }

    /// Known problems and what to do, in plain steps.
    public static let problems: [(title: String, steps: [String])] = [
        ("A hotkey does nothing", [
            "Open the Log (Hotkeys ▸ Log) and press the hotkey: a “fired” line means the action ran, so look at the action.",
            "No line: check the hotkey's group is on, the app it's limited to is in front, and no mode or condition stops it.",
            "Press the keys in the Key Viewer to see what the app receives.",
        ]),
        ("Keys type the wrong characters or are missing", [
            "Another keyboard tool may change the same keys: quit it and try again.",
            "Remaps follow the key's place on the keyboard; switch a hotkey to “match the character” for other layouts.",
            "Typed text goes out faster than some apps read it: raise the typing delay in Snippets.",
        ]),
        ("Nothing works after an update", [
            "macOS keeps the permission of the old copy. Click “Reset Permissions & Restart”, then allow the app again.",
            "Or by hand: System Settings ▸ Privacy & Security ▸ Accessibility, remove Grabwell Hotkeys with −, add it again with +.",
        ]),
        ("Hotkeys stop in some apps", [
            "Password fields and some apps turn on Secure Input, which hides keys from every app. The Status tab names the app.",
            "Games and remote-desktop apps may read the keyboard directly; add them to the apps where hotkeys are off.",
            "Login window, lock screen and FileVault unlock are outside every app's reach.",
        ]),
        ("A key seems stuck", [
            "Press and release ⌘, ⌥, ⌃ and ⇧ once each.",
            "After a minute with no typing the app forgets held keys by itself.",
            "Hold Left ⌃ + Space + Esc to turn every hotkey off.",
        ]),
        ("The app won't open at login", [
            "Look under System Settings ▸ General ▸ Login Items; add the app there if it's missing.",
            "Keep the app in Applications: macOS may forget a login item that moved.",
        ]),
    ]
}

// MARK: - Crash reports (H-A11.63)

public enum CrashCheck {
    public static func shouldAsk(flagFound: Bool, pref: ShipSettings.CrashPref) -> Bool { flagFound && pref == .ask }

    /// A new-issue page with the version and macOS filled in; the user attaches what they choose.
    public static func issueURL(base: String, version: String, os: String) -> URL? {
        guard !base.isEmpty, var c = URLComponents(string: base) else { return nil }
        c.queryItems = [URLQueryItem(name: "title", value: "Crash in \(version)"),
                        URLQueryItem(name: "body", value: "Version: \(version)\nmacOS: \(os)\n\nWhat I was doing:\n\n(Attach the crash report if you like: View shows it.)\n")]
        return c.url
    }
}

// MARK: - Help (H-A11.69, H-A1.63, H-A4.43, H-A11.68, H-A11.73, H-A11.27)

public enum HelpGuide {
    public struct Page: Equatable, Sendable {
        public var id: String
        public var title: String
        public var paragraphs: [String]
    }

    public static let privacy = "Grabwell Hotkeys watches keys, the mouse and the trackpad only to recognise your hotkeys. Nothing you type is stored or sent anywhere. The app goes online only when you check for updates (automatic checks are off unless you turn them on) or when one of your own hotkeys opens a web page, runs a script or uses the network. The local web server is off unless you turn it on, and then needs a secret."

    public static let pages: [Page] = [
        Page(id: "start", title: "Getting started", paragraphs: [
            "Grabwell Hotkeys runs in the menu bar. Click its icon for the menu; choose Open Grabwell Hotkeys to make and change hotkeys.",
            "Make your first hotkey: click +, press the keys in the Shortcut field, then pick what it does under Actions. It works straight away.",
            "macOS asks you to allow the app under Accessibility the first time. Without it the app can't see keys.",
            "Examples (File ▸ Examples…) adds ready-made hotkeys you can change.",
        ]),
        Page(id: "order", title: "How a key press is handled", paragraphs: [
            "Each key press goes through these steps in order, and the first one that takes the key wins:",
            "1. Emergency stop and the on/off shortcut. 2. Key remaps (one key turned into another). 3. Advanced keys: tap-hold, tap dance, one-shot, keys together, caps word. 4. Modes and layers. 5. Hotkeys in the groups active now: app-only groups first, then the Global group. 6. Text expansion, which watches what you type.",
            "Several hotkeys on the same keys: a chooser appears, or all of them run, as set under Safety.",
            "A hotkey's group, app limit, conditions and mode all have to allow it. The Context Inspector shows which groups are active now.",
        ]),
        Page(id: "secure", title: "When hotkeys don't work", paragraphs: [
            "Secure Input: while a password field is active, macOS hides keys from every app. The app tells you which app turned it on.",
            "Places no app can reach: the login window, the lock screen, FileVault unlock, and apps that read the keyboard directly (some games, remote desktops, virtual machines).",
            "Other keyboard tools on the same keys can get in each other's way.",
            "Settings ▸ Status ▸ Troubleshooting runs the checks and offers fixes.",
        ]),
        Page(id: "scripting", title: "Command line, AppleScript and URLs", paragraphs: [
            "Install the command-line tool from Settings ▸ App & Updates, then type grabwell-hotkeys help in Terminal.",
            "AppleScript: tell application \"Grabwell Hotkeys\" to run hotkey \"Name\". Also enable, disable, toggle hotkey, trigger, set variable, get variable and list hotkeys.",
            "URLs: grabwell-hotkeys://run?name=Name, plus enable, disable, toggle, edit, trigger, set and settings. With a secret set, add &key=secret.",
            "Each hotkey's ⋯ menu has Run from Elsewhere, with ready-made lines to copy and a file that runs it when opened.",
            "The Shortcuts app can run a hotkey with an Open URLs action, or with Run Shell Script and the command-line tool.",
        ]),
        Page(id: "backups", title: "Profiles, backups and sync", paragraphs: [
            "Profiles are complete setups (for example Work and Gaming); one is active at a time. Switch from the menu-bar menu.",
            "A backup is saved every day, before each update and when you restore; Settings ▸ App & Updates ▸ Restore… lists them.",
            "Sync keeps your hotkeys the same on several Macs through a file in iCloud Drive or Dropbox. App settings stay per Mac.",
        ]),
        Page(id: "privacy", title: "Privacy", paragraphs: [privacy]),
        Page(id: "uninstall", title: "Uninstalling", paragraphs: [
            "1. Quit Grabwell Hotkeys from its menu.",
            "2. Drag Grabwell Hotkeys from Applications to the Bin.",
            "3. To remove your settings too, delete the folder ~/Library/Application Support/Grabwell Hotkeys (Settings ▸ Status ▸ Show in Finder opens it).",
            "4. Remove it under System Settings ▸ Privacy & Security ▸ Accessibility (and Input Monitoring if listed), and from Login Items.",
            "5. If you installed the command-line tool, delete it: rm ~/bin/grabwell-hotkeys (or where you put it).",
        ]),
    ]

    public static func search(_ q: String) -> [Page] {
        let words = q.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return pages }
        return pages.filter { p in
            let hay = (p.title + " " + p.paragraphs.joined(separator: " ")).lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }
}

// MARK: - The app's own commands as actions (H-A5.219)

public enum AppCommand: Codable, Hashable, Sendable {
    case openMain
    case openSettings(SettingsTab.RawValue)
    case showMenu
    case restart
    case quit
    case exportBackup
    case checkUpdates
    case appearance(Settings.Appearance)
    case toggleAppearance
    case switchProfile(String)
    case nextProfile
    case help

    public var label: String {
        switch self {
        case .openMain: return "Open the hotkey editor"
        case .openSettings(let t): return "Open Settings" + (SettingsTab(rawValue: t).map { " ▸ \($0.title)" } ?? "")
        case .showMenu: return "Show the menu-bar menu"
        case .restart: return "Restart Grabwell Hotkeys"
        case .quit: return "Quit Grabwell Hotkeys"
        case .exportBackup: return "Save a full backup"
        case .checkUpdates: return "Check for updates"
        case .appearance(let a): return "Our windows: \(a == .system ? "same as macOS" : a.rawValue)"
        case .toggleAppearance: return "Our windows: switch light/dark"
        case .switchProfile(let p): return "Switch to profile “\(p)”"
        case .nextProfile: return "Switch to the next profile"
        case .help: return "Open Help"
        }
    }

    public static let samples: [AppCommand] = [.openMain, .openSettings("general"), .showMenu, .restart, .quit, .exportBackup, .checkUpdates,
                                               .appearance(.dark), .toggleAppearance, .switchProfile(""), .nextProfile, .help]
    public var kindLabel: String {
        switch self {
        case .openSettings: return "Open Settings"
        case .appearance: return "Set appearance"
        case .switchProfile: return "Switch profile"
        default: return label
        }
    }
}

// MARK: - Profile names

public enum ProfileNames {
    /// A name that works as a file name and doesn't clash; nil + reason when it can't be used.
    public static func check(_ name: String, existing: [String]) -> String? {
        let n = name.trimmingCharacters(in: .whitespaces)
        if n.isEmpty { return "Give the profile a name." }
        if n.contains("/") || n.contains(":") || n.hasPrefix(".") { return "Profile names can't contain / or : or start with a dot." }
        if existing.contains(where: { $0.caseInsensitiveCompare(n) == .orderedSame }) { return "There's already a profile called “\(n)”." }
        return nil
    }
}
