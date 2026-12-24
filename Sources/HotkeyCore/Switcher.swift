import Foundation
import CoreGraphics

// MARK: - Switchers (M10, H-A1.71–H-A1.76, H-A4.19, H-A5.21–H-A5.25, H-A9.22, H-A9.74–H-A9.79)

public enum SwitcherKind: String, Codable, CaseIterable, Sendable {
    case windows, apps, frontAppWindows
    public var label: String {
        switch self {
        case .windows: return "Windows of all apps"
        case .apps: return "Apps"
        case .frontAppWindows: return "Windows of the front app"
        }
    }
}

public struct SwitcherFilter: Codable, Hashable, Sendable {
    public enum Apps: String, Codable, CaseIterable, Sendable {
        case all, frontApp, otherApps
        public var label: String { self == .all ? "All apps" : self == .frontApp ? "The front app only" : "Other apps only" }
    }
    public enum Screens: String, Codable, CaseIterable, Sendable {
        case all, front, underPointer
        public var label: String { self == .all ? "All screens" : self == .front ? "The front window's screen" : "The screen under the pointer" }
    }
    public var apps: Apps = .all
    public var screens: Screens = .all
    public var showMinimized = true
    public var showHiddenApps = true
    /// Apps with no windows, in a window switcher.
    public var showWindowless = false
    /// Bundle IDs never shown.
    public var excluded: [String] = []
    /// Only windows on the current Space (macOS shares only those; minimised windows count as elsewhere).
    public var currentSpaceOnly = false
    public init() {}
}

public enum SwitcherOrder: String, Codable, CaseIterable, Sendable {
    case recent, created, alphabetical
    public var label: String { self == .recent ? "Recently used first" : self == .created ? "Newest first" : "A to Z" }
}

public enum SwitcherStyle: String, Codable, CaseIterable, Sendable {
    case thumbnails, icons, titles
    public var label: String { self == .thumbnails ? "Window pictures" : self == .icons ? "App icons" : "Titles in a list" }
}

public enum SwitcherSize: String, Codable, CaseIterable, Sendable {
    case auto, small, medium, large
    public var label: String { rawValue.capitalized }
    /// Tile width; auto shrinks the tiles as the list grows so one row fits the screen.
    public func tile(count: Int, screenWidth: Double) -> Double {
        switch self {
        case .small: return 96
        case .medium: return 140
        case .large: return 200
        case .auto: return max(72, min(200, (screenWidth * 0.8) / Double(max(count, 1)) - 12))
        }
    }
}

public enum SwitcherTitle: String, Codable, CaseIterable, Sendable {
    case window, app, both
    public var label: String { self == .window ? "Window title" : self == .app ? "App name" : "App name and window title" }
}

public enum CursorFollow: String, Codable, CaseIterable, Sendable {
    case never, always, otherScreen
    public var label: String { self == .never ? "Never" : self == .always ? "Always" : "Only to another screen" }
}

/// One switcher shortcut with its own windows and look (H-A1.72).
public struct SwitcherConfig: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name = "Window switcher"
    public var enabled = true
    /// Held while the key is pressed (H-A1.71).
    public var holdMods: Mods = .bits(.option, .either)
    public var key: KeyID = .code(48)
    public var kind: SwitcherKind = .windows
    public var filter = SwitcherFilter()
    public var order: SwitcherOrder = .recent
    public var groupByApp = false
    public var style: SwitcherStyle = .icons
    public var size: SwitcherSize = .auto
    public var appearance: Settings.Appearance = .system
    public var titleShows: SwitcherTitle = .both
    /// Quick presses switch without showing anything (H-A9.77).
    public var showDelayMs = 150
    /// Switch when the modifier is let go; otherwise Return switches (H-A1.73).
    public var focusOnRelease = true
    public var preview = false
    public var cursorFollows: CursorFollow = .never
    /// Apps shown even when they aren't running, to launch (H-A5.24).
    public var launchList: [AppRef] = []
    public init() {}
    public init(name: String, kind: SwitcherKind, mods: Mods, key: KeyID) { self.name = name; self.kind = kind; holdMods = mods; self.key = key }

    public var shortcut: String { holdMods.glyphs() + key.name }
}

public enum LetterTrigger: String, Codable, CaseIterable, Sendable {
    case rightCommand, rightOption, fn, commandControl
    public var label: String {
        switch self {
        case .rightCommand: return "Right ⌘"
        case .rightOption: return "Right ⌥"
        case .fn: return "fn"
        case .commandControl: return "⌘⌃"
        }
    }
    /// Held exactly, for letters to switch apps.
    public var mods: Mods {
        switch self {
        case .rightCommand: return .rightCommand
        case .rightOption: return .rightOption
        case .fn: return .fn
        case .commandControl: return Mods.bits(.command, .either).union(.bits(.control, .either))
        }
    }
    /// Held with the trigger to give the front app a letter (H-A1.76).
    public var assignMods: Mods { self == .rightOption ? mods.union(.rightShift) : mods.union(.rightOption) }
}

public struct LetterApp: Codable, Hashable, Sendable {
    public var letter: String
    public var app: AppRef
    public init(_ letter: String, _ app: AppRef) { self.letter = letter; self.app = app }
}

public struct LetterSwitchSettings: Codable, Hashable, Sendable {
    public var enabled = false
    public var trigger: LetterTrigger = .rightCommand
    /// Letters given by the user; an app here that isn't running is launched (H-A1.75).
    public var custom: [LetterApp] = []
    public init() {}
}

public struct SwitcherSettings: Codable, Hashable, Sendable {
    public var switchers: [SwitcherConfig] = []
    public var letters = LetterSwitchSettings()
    /// Numbers over Dock icons while the modifiers are held (H-A9.22).
    public var dockBadges = false
    public var dockBadgeMods: Mods = .bits(.control, .either)
    public var dockBadgeDelayMs = 400
    /// The one-time tip about the switcher has been shown (H-A9.88).
    public var tipShown = false
    public init() {}
}

// MARK: - Lists

/// A window or an app as a switcher shows it.
public struct SwitcherEntry: Equatable, Sendable {
    public var window: Int?
    public var pid: Int32
    public var app: String
    public var bundleID: String?
    public var title: String
    public var minimized = false
    public var hidden = false
    public var running = true
    /// Shown on the current Space (on screen now).
    public var onScreen = true
    /// Index of its screen, when known.
    public var screen: Int?
    /// 0 = used most recently.
    public var recency: Int
    /// Bigger = newer.
    public var created: Int
    public init(window: Int?, pid: Int32, app: String, bundleID: String?, title: String, recency: Int, created: Int) {
        self.window = window; self.pid = pid; self.app = app; self.bundleID = bundleID; self.title = title; self.recency = recency; self.created = created
    }
    public func label(_ t: SwitcherTitle) -> String {
        guard window != nil, !title.isEmpty else { return app }
        switch t { case .window: return title; case .app: return app; case .both: return "\(app) – \(title)" }
    }
}

public enum SwitcherList {
    /// Filters and orders what a switcher shows (H-A4.19, H-A9.76).
    public static func build(_ all: [SwitcherEntry], _ c: SwitcherConfig, frontPID: Int32?, frontScreen: Int?, pointerScreen: Int?) -> [SwitcherEntry] {
        let f = c.filter
        var list = all.filter { e in
            if let b = e.bundleID, f.excluded.contains(b) { return false }
            if !f.showMinimized, e.minimized { return false }
            if !f.showHiddenApps, e.hidden { return false }
            if f.currentSpaceOnly, e.window != nil, !e.onScreen { return false }
            switch c.kind {
            case .apps: if e.window != nil { return false }
            case .windows: if e.window == nil, !(f.showWindowless || !e.running) { return false }
            case .frontAppWindows: if e.window == nil || e.pid != frontPID { return false }
            }
            switch f.apps {
            case .all: break
            case .frontApp: if e.pid != frontPID { return false }
            case .otherApps: if e.pid == frontPID { return false }
            }
            switch f.screens {
            case .all: break
            case .front: if let s = e.screen, let fs = frontScreen, s != fs { return false }
            case .underPointer: if let s = e.screen, let ps = pointerScreen, s != ps { return false }
            }
            return true
        }
        // Windowless apps in a window switcher only when no window of theirs is listed.
        if c.kind == .windows { list = list.filter { e in e.window != nil || !list.contains { $0.window != nil && $0.pid == e.pid } } }
        func before(_ a: SwitcherEntry, _ b: SwitcherEntry) -> Bool {
            if a.running != b.running { return a.running }
            switch c.order {
            case .recent: return a.recency < b.recency
            case .created: return a.created > b.created
            case .alphabetical:
                let x = a.label(.both).localizedCaseInsensitiveCompare(b.label(.both))
                return x == .orderedSame ? a.recency < b.recency : x == .orderedAscending
            }
        }
        list.sort(by: before)
        if c.groupByApp {
            // Apps in the order of their first window, each app's windows together.
            var order: [Int32] = []
            for e in list where !order.contains(e.pid) { order.append(e.pid) }
            list = order.flatMap { pid in list.filter { $0.pid == pid } }
        }
        return list
    }

    /// Where the selection starts: the second entry, so a quick press goes back to the previous window (H-A1.73).
    public static func startIndex(count: Int, reverse: Bool) -> Int {
        guard count > 1 else { return 0 }
        return reverse ? count - 1 : 1
    }

    /// Entries whose label contains every typed word (H-A9.75).
    public static func filtered(_ list: [SwitcherEntry], _ text: String) -> [SwitcherEntry] {
        let words = text.lowercased().split(separator: " ")
        guard !words.isEmpty else { return list }
        return list.filter { e in let s = e.label(.both).lowercased(); return words.allSatisfy { s.contains($0) } }
    }
}

// MARK: - Letters (H-A1.75, H-A1.76)

public enum LetterAssigner {
    /// A letter for each running app: the user's own first, then the first free letter of each app's name, then of
    /// its words, then any free letter.
    public static func assign(running: [(bundleID: String, name: String)], custom: [LetterApp]) -> [Character: String] {
        var out: [Character: String] = [:]
        for c in custom { if let l = c.letter.lowercased().first, l.isLetter || l.isNumber { out[l] = c.app.bundleID } }
        let taken = Set(out.values)
        for app in running where !taken.contains(app.bundleID) && !out.values.contains(app.bundleID) {
            let name = app.name.lowercased()
            let firsts = name.split(separator: " ").compactMap(\.first)
            let tries = Array(name.prefix(1)) + firsts + Array(name)
            if let l = tries.first(where: { ($0.isLetter && $0.isASCII) && out[$0] == nil }) { out[l] = app.bundleID }
        }
        return out
    }

    /// The letter a key types on a US layout (letters and digits), for the letter switch.
    public static func letter(code: UInt16) -> Character? {
        let map: [UInt16: Character] = [0: "a", 11: "b", 8: "c", 2: "d", 14: "e", 3: "f", 5: "g", 4: "h", 34: "i", 38: "j", 40: "k", 37: "l", 46: "m",
                                        45: "n", 31: "o", 35: "p", 12: "q", 15: "r", 1: "s", 17: "t", 32: "u", 9: "v", 13: "w", 7: "x", 16: "y", 6: "z",
                                        18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9", 29: "0"]
        return map[code]
    }
}

// MARK: - Dock badges (H-A9.22)

public enum DockBadges {
    /// Our hotkeys that open or switch to an app: the app's name and the shortcut to show over its Dock icon.
    public static func list(_ doc: Document) -> [(app: String, bundleID: String, keys: String)] {
        var out: [(String, String, String)] = []
        for it in doc.items where it.enabled {
            guard let combo = it.triggers.lazy.filter(\.enabled).compactMap({ t -> Combo? in if case .hotkey(let c) = t.kind { return c }; return nil }).first else { continue }
            for s in it.actions where s.enabled {
                if case .openApp(let a, _) = s.action, !a.bundleID.isEmpty, !out.contains(where: { $0.1 == a.bundleID }) {
                    out.append((a.name, a.bundleID, combo.display))
                }
            }
        }
        return out
    }
}

// MARK: - Actions

public enum SwitcherKey: String, Codable, CaseIterable, Sendable {
    case quit, hide, close, minimize, fullScreen, reveal, hideOthers, launch, info
    public var label: String {
        switch self {
        case .quit: return "Quit the app"
        case .hide: return "Hide the app"
        case .close: return "Close the window"
        case .minimize: return "Minimise or bring back"
        case .fullScreen: return "Full screen"
        case .reveal: return "Show the app in Finder"
        case .hideOthers: return "Switch and hide the others"
        case .launch: return "Open an app that isn't running"
        case .info: return "About the app"
        }
    }
    /// Q H W M F R D L I inside the switcher (H-A9.78).
    public static func of(code: UInt16) -> SwitcherKey? {
        switch code {
        case 12: return .quit
        case 4: return .hide
        case 13: return .close
        case 46: return .minimize
        case 3: return .fullScreen
        case 15: return .reveal
        case 2: return .hideOthers
        case 37: return .launch
        case 34: return .info
        default: return nil
        }
    }
}

public enum SwitcherAction: Codable, Hashable, Sendable {
    /// A switcher from Settings (nil = the first), kept open until Return or Esc.
    case show(UUID?)
    case windows(frontAppOnly: Bool)
    case apps
    /// Running, recent and listed apps in one pick list (H-A5.24).
    case launcher
    /// A letter over every window (H-A5.25).
    case hints

    public var summary: String {
        switch self {
        case .show: return "Show a switcher"
        case .windows(let f): return f ? "Switch between the front app's windows" : "Switch between windows"
        case .apps: return "Switch between apps"
        case .launcher: return "Pick an app to open"
        case .hints: return "Window hints: a letter over every window"
        }
    }
}

// MARK: - Engine part

public enum SwitcherCommand: Equatable, Sendable {
    case open(UUID, reverse: Bool)
    case step(Int)
    case filter(String)
    case act(SwitcherKey)
    case commit
    case cancel
    /// A letter with the letter-switch trigger held (H-A1.75); with the assign keys too (H-A1.76).
    case letter(Character)
    case assignLetter(Character)
    /// A key pressed while the app is capturing keys (window hints): its letter, or nil for Esc and the rest.
    case captured(Character?)
    /// A key typed while the app watches typing (Collect Typing, Wait for a Key: M11).
    case keyTyped(code: UInt16, chars: String?)
}

struct SwitcherState {
    var active: UUID?
    var holdMods = Mods()
    var sticky = false
    var key: KeyID?
    var focusOnRelease = true
    var filtering = false
    var text = ""
    var swallowUps: Set<UInt16> = []
    var capturing = false
    var observing = false
    var observePass = true
}

extension Engine {
    var switchers: [SwitcherConfig] { switcherCfg.switchers.filter(\.enabled) }

    public var switcherOpen: UUID? { sw.active }
    var switcherNeedsTap: Bool { !switchers.isEmpty || switcherCfg.letters.enabled }

    /// The app opened a switcher from an action. With modifiers still held from the hotkey, letting go of them
    /// switches and `key` steps; with none held it stays open until Return, Esc or a click.
    public func openSwitcher(_ id: UUID, holding: Mods, key: KeyID?) {
        let ups = sw.swallowUps
        sw = SwitcherState()
        sw.swallowUps = ups
        sw.active = id
        sw.holdMods = holding.subtracting([.capsLock, .fn])
        sw.sticky = sw.holdMods.isEmpty
        sw.key = key
    }
    public func closeSwitcher() { let ups = sw.swallowUps; sw = SwitcherState(); sw.swallowUps = ups }

    /// While the app captures keys (window hints), every key goes to it (H-A5.25).
    public var capturingKeys: Bool {
        get { sw.capturing }
        set { sw.capturing = newValue }
    }

    /// Watch typed keys (M11): each key press is reported; with `pass` off it's kept from the app.
    public func observeKeys(_ on: Bool, pass: Bool = true) { sw.observing = on; sw.observePass = pass }
    public var observingKeys: Bool { sw.observing }

    /// Keys for an open switcher, the switcher shortcuts themselves, and the letter switch; nil = not ours.
    func switcherFeed(_ e: KeyEvent, mods: Mods) -> Decision? {
        guard e.origin != .ours else { return nil }
        var d = Decision()
        if e.kind == .up, let code = e.key.code, sw.swallowUps.remove(code) != nil { d.pass = false; return d }
        if sw.observing, e.kind != .flags {
            guard e.kind == .down, let code = e.key.code, !KeyCodes.isModifierCode(code) else {
                if e.kind == .up, !sw.observePass { d.pass = false; return d }
                return nil
            }
            d.pass = sw.observePass && code != 53 && code != 36 && code != 76
            if !d.pass { sw.swallowUps.insert(code) }
            d.commands = [.switcher(.keyTyped(code: code, chars: e.chars))]
            return d
        }
        if sw.capturing {
            if e.kind == .flags { return nil }
            d.pass = false
            guard e.kind == .down, let code = e.key.code, !KeyCodes.isModifierCode(code) else { return d }
            sw.swallowUps.insert(code)
            d.pass = false
            d.commands = [.switcher(.captured(code == 53 ? nil : LetterAssigner.letter(code: code)))]
            return d
        }
        if sw.active != nil {
            switch e.kind {
            case .flags:
                // Letting go of the held modifier switches (H-A1.71, H-A1.73).
                if !sw.sticky, sw.focusOnRelease, !Self.holds(mods, sw.holdMods) {
                    closeSwitcher(); d.commands = [.switcher(.commit)]
                    return d
                }
                return nil
            case .up:
                return nil
            case .down:
                guard let code = e.key.code else { d.pass = false; return d }
                sw.swallowUps.insert(code)
                d.pass = false
                let shift = mods.has(.shift)
                if e.key == sw.key, !sw.filtering || mods.has(.command) || mods.has(.option) || mods.has(.control) {
                    d.commands = [.switcher(.step(shift ? -1 : 1))]; return d
                }
                switch code {
                case 53:
                    if sw.filtering && !sw.text.isEmpty { sw.text = ""; sw.filtering = false; d.commands = [.switcher(.filter(""))] }
                    else { closeSwitcher(); d.commands = [.switcher(.cancel)] }
                case 36, 76: closeSwitcher(); d.commands = [.switcher(.commit)]
                case 123, 126: d.commands = [.switcher(.step(-1))]
                case 124, 125: d.commands = [.switcher(.step(1))]
                case 50: d.commands = [.switcher(.step(-1))]   // `
                case 40 where !sw.filtering: d.commands = [.switcher(.step(-1))]   // vim k
                case 38 where !sw.filtering: d.commands = [.switcher(.step(1))]    // vim j
                case 44 where !sw.filtering: sw.filtering = true; d.commands = [.switcher(.filter(""))]   // /
                case 51:
                    if sw.filtering { sw.text = String(sw.text.dropLast()); d.commands = [.switcher(.filter(sw.text))] }
                default:
                    if sw.filtering {
                        let ch = e.chars.flatMap { $0.first } ?? LetterAssigner.letter(code: code) ?? (code == 49 ? " " : nil)
                        if let ch, !ch.isNewline { sw.text.append(ch); d.commands = [.switcher(.filter(sw.text))] }
                    } else if let k = SwitcherKey.of(code: code) {
                        d.commands = [.switcher(.act(k))]
                        if k == .hideOthers { closeSwitcher() }
                    }
                }
                return d
            }
        }
        guard e.kind == .down, enabled, !recording, let code = e.key.code else { return nil }
        // A switcher shortcut opens it (H-A1.71); with ⇧ added it starts from the end.
        for c in switchers where e.key == c.key {
            let base = mods.subtracting([.capsLock, .fn])
            let plain = Combo.modsMatch(want: c.holdMods, held: base, loose: false, key: e.key)
            let back = !c.holdMods.has(.shift) && Combo.modsMatch(want: c.holdMods.union(.bits(.shift, .either)), held: base, loose: false, key: e.key)
            guard plain || back else { continue }
            sw = SwitcherState()
            sw.active = c.id; sw.holdMods = c.holdMods; sw.key = c.key; sw.focusOnRelease = c.focusOnRelease
            // Without a modifier to hold there's nothing to let go of: Return switches.
            sw.sticky = c.holdMods.subtracting([.capsLock, .fn]).isEmpty
            sw.swallowUps.insert(code)
            d.pass = false
            d.commands = [.switcher(.open(c.id, reverse: back))]
            return d
        }
        // The letter switch: trigger + letter switches, trigger + assign key + letter gives the front app the letter.
        let l = switcherCfg.letters
        if l.enabled, let ch = LetterAssigner.letter(code: code) {
            let base = mods.subtracting([.capsLock])
            if Self.exactly(base, l.trigger.assignMods) {
                sw.swallowUps.insert(code); d.pass = false; d.commands = [.switcher(.assignLetter(ch))]; return d
            }
            if Self.exactly(base, l.trigger.mods) {
                sw.swallowUps.insert(code); d.pass = false; d.commands = [.switcher(.letter(ch))]; return d
            }
        }
        return nil
    }

    /// Every modifier kind of `want` is still held.
    static func holds(_ held: Mods, _ want: Mods) -> Bool {
        want.kinds.allSatisfy { held.has($0) }
    }
    /// Exactly these modifiers: sided bits must match their side; "either" bits any side; nothing else held.
    public static func exactly(_ held: Mods, _ want: Mods) -> Bool {
        Combo.modsMatch(want: want, held: held, loose: false, key: nil)
    }
}
