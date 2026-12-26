import Foundation

// MARK: - Combos

/// A key with modifiers. For each modifier kind both side bits set means "either side", one bit means that side only
/// (H-A1.10, H-A1.12). `loose` lets it fire while extra modifiers are also held (H-A1.13).
public struct Combo: Codable, Hashable, Sendable {
    public var key: KeyID
    public var mods: Mods
    public var loose: Bool
    /// Match the character the key types in the current layout instead of its position (H-A1.15). The app resolves
    /// the character to a key code when the layout changes (H-A2.48); the core only stores the choice.
    public var character: String?

    public init(_ key: KeyID, _ mods: Mods = [], loose: Bool = false, character: String? = nil) {
        self.key = key; self.mods = mods; self.loose = loose; self.character = character
    }
    public init(code: UInt16, _ kinds: Set<ModKind> = []) {
        var m = Mods()
        for k in kinds { m.formUnion(Mods.bits(k, .either)) }
        self.init(.code(code), m)
    }

    /// An empty key slot in an editor (Press Keys, Run Whatever a Shortcut Does, shortcut lists). Key code 0 is "A",
    /// so empty slots use a code no keyboard sends, and a plain "a" stays possible.
    public static let blank = Combo(.code(0xFFFF))
    public var isBlank: Bool { key == .code(0xFFFF) && mods.isEmpty }

    public var sided: Bool {
        ModKind.allCases.contains { k in k != .fn && mods.has(k) && mods.side(k) != .either }
    }

    /// Whether this combo fires for `key` with `held` modifiers down.
    public func matches(_ k: KeyID, held: Mods) -> Bool {
        guard k == key else { return false }
        return Combo.modsMatch(want: mods, held: held, loose: loose, key: k)
    }

    public static func modsMatch(want: Mods, held: Mods, loose: Bool, key: KeyID?) -> Bool {
        for kind in [ModKind.control, .option, .shift, .command] {
            let w = want.intersection(Mods.bits(kind, .either))
            let h = held.intersection(Mods.bits(kind, .either))
            if w.isEmpty {
                if !h.isEmpty && !loose { return false }
            } else if w == Mods.bits(kind, .either) {
                if h.isEmpty { return false }
            } else {
                if !h.contains(w) { return false }               // the asked-for side must be down
                if !loose && h != w { return false }             // the other side too = an extra modifier
            }
        }
        if want.contains(.fn) {
            if !held.contains(.fn) { return false }
        } else if held.contains(.fn) && !loose {
            // fn rides along with F-keys, arrows and the like on Mac keyboards (H-A1.14).
            if let c = key?.code, KeyCodes.fnImplied.contains(c) { return true }
            return false
        }
        return true
    }

    /// "⌃⌥K", "✦J", "R⌘Space".
    public var display: String { mods.glyphs(sided: sided) + key.glyph }
}

// MARK: - Triggers

/// When a key trigger fires (H-A1.20–H-A1.27).
public enum Fire: Codable, Hashable, Sendable {
    case pressed
    case released
    /// Fires on press, then again while held. 0 = use the system's key-repeat settings (H-A1.21).
    case repeating(delayMs: Int, intervalMs: Int)
    /// Fires once the key has been held `ms` (0 = global default). `onRelease`: wait for the release after the
    /// threshold instead of firing while still held (H-A1.22).
    case longPress(ms: Int, onRelease: Bool)
    /// Fires after `count` quick taps. `only`: waits to be sure no further tap follows (H-A1.23, H-A1.25).
    case tapped(count: Int, only: Bool)

    public var label: String {
        switch self {
        case .pressed: return "When pressed"
        case .released: return "When released"
        case .repeating: return "Repeats while held"
        case .longPress(_, let r): return r ? "Released after a long press" : "Long press"
        case .tapped(let n, let only):
            let base = n == 1 ? "Tapped" : n == 2 ? "Tapped twice" : "Tapped \(n) times"
            return only ? base + " (only)" : base
        }
    }
}

/// A modifier used on its own: tapped, double-tapped, held, pressed or released (H-A1.29, H-A1.30).
public struct ModifierTrigger: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case tap, doubleTap, hold, pressed, released }
    /// The modifier(s); side bits as in Combo. Several kinds = pressed together (⌃⌥).
    public var mods: Mods
    public var kind: Kind
    public var holdMs: Int
    public init(_ mods: Mods, _ kind: Kind, holdMs: Int = 0) { self.mods = mods; self.kind = kind; self.holdMs = holdMs }

    public var display: String {
        let m = mods.glyphs(sided: ModKind.allCases.contains { mods.has($0) && mods.side($0) != .either && $0 != .fn }, hyper: false)
        switch kind {
        case .tap: return m + " tap"
        case .doubleTap: return m + " double"
        case .hold: return m + " hold"
        case .pressed: return m + " down"
        case .released: return m + " up"
        }
    }
}

public enum TriggerKind: Codable, Hashable, Sendable {
    case hotkey(Combo)
    case modifierOnly(ModifierTrigger)
    /// Shortcuts pressed in turn, or a leader key then keys (M4, H-A1.33–H-A1.36).
    case sequence(KeySequence)
    /// Keys pressed together (M4, H-A1.40).
    case simultaneous(KeyChord)
    /// Hold one or two keys, press another (M4, H-A1.41, H-A3.13).
    case withHeld(HeldCombo)
    /// A typed string (M4, H-A1.37).
    case typed(TypedSequence)
    /// A condition turns true or false (M5, H-A4.81).
    case condition(ConditionWatch)
    /// Something happens on the Mac: a window drag starts or ends (M7, H-A4.63); more events come with M11.
    case event(EventTrigger)
    /// A typed abbreviation (M8, H-A7.1, H-A1.79).
    case abbreviation(Abbreviation)
    /// A mouse button, the wheel, a drag or a drawn gesture (M9, H-A6.1–H-A6.16).
    case mouse(MouseTrigger)
    /// The pointer moves into or away from a corner, edge, the notch, the menu bar or a Dock icon (M9, H-A4.87).
    case screenEdge(EdgeTrigger)
    /// Something happens: apps, windows, sleep, power, devices, schedules, files, scripts and other apps (M11).
    case when(WhenTrigger)
    /// A trackpad or Magic Mouse gesture (M12, H-A6.40–H-A6.62).
    case touch(TouchTrigger)

    public var kindLabel: String {
        switch self {
        case .hotkey: return "Shortcut"
        case .modifierOnly: return "Modifier key"
        case .sequence: return "Key sequence"
        case .simultaneous: return "Keys together"
        case .withHeld: return "Hold a key, press another"
        case .typed: return "Typed text"
        case .condition: return "Condition changes"
        case .event: return "Event"
        case .abbreviation: return "Abbreviation"
        case .mouse: return "Mouse"
        case .screenEdge: return "Pointer at a place"
        case .when: return "When…"
        case .touch: return "Trackpad gesture"
        }
    }
}

public struct Trigger: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var kind: TriggerKind
    public var fire: Fire
    public var enabled = true
    /// Longest press that still counts as a tap for this trigger, 0 = the global setting (H-A1.26).
    public var tapMs = 0
    public init(_ kind: TriggerKind, fire: Fire = .pressed) { self.kind = kind; self.fire = fire }
    public static func hotkey(_ c: Combo, _ fire: Fire = .pressed) -> Trigger { Trigger(.hotkey(c), fire: fire) }

    /// Short form for lists (H-A1.8).
    public var display: String {
        switch kind {
        case .hotkey(let c):
            switch fire {
            case .pressed: return c.display
            case .released: return c.display + " ↑"
            case .repeating: return c.display + " ↻"
            case .longPress: return c.display + " (long)"
            case .tapped(let n, _): return n == 1 ? c.display + " (tap)" : c.display + " ×\(n)"
            }
        case .modifierOnly(let m): return m.display
        case .sequence(let q): return q.display
        case .simultaneous(let c): return c.display + (c.onRelease ? " ↑" : "")
        case .withHeld(let h): return h.display
        case .typed(let t): return t.display
        case .condition(let w): return w.display
        case .event(let e): return e.label
        case .when(let w): return w.display
        case .touch(let t): return t.display
        case .abbreviation(let a): return "“\(a.display)”"
        case .mouse(let m): return m.display
        case .screenEdge(let z): return z.display
        }
    }
}

/// Events the app watches (not keys).
public enum EventTrigger: String, Codable, CaseIterable, Sendable {
    case windowDragStarted, windowDragEnded
    public var label: String {
        switch self {
        case .windowDragStarted: return "A window drag starts"
        case .windowDragEnded: return "A window drag ends"
        }
    }
}

// MARK: - Actions

/// An app, by bundle id with a path to fall back on.
public struct AppRef: Codable, Hashable, Sendable {
    public var bundleID: String
    public var name: String
    public var path: String?
    /// How it is recognised, nil = by bundle ID (M5, H-A4.4).
    public var matchBy: AppMatchBy?
    /// Name, executable or regular expression for the other ways of matching.
    public var pattern: String?
    public init(bundleID: String, name: String, path: String? = nil) { self.bundleID = bundleID; self.name = name; self.path = path }
}

public struct ActionStep: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var action: Action
    public var enabled = true
    public var note = ""
    public init(_ a: Action) { action = a }
}

// MARK: - Items and groups

public struct ItemOptions: Codable, Hashable, Sendable {
    /// The key still reaches the front app after the action (H-A1.44).
    public var passThrough = false
    /// Show the HUD when it fires: nil = follow the global setting (H-A1.53, H-A9.50).
    public var showHUD: Bool?
    public var hudTitle = ""
    /// What to do with modifiers still held when the actions send keys (H-A1.48, H-A3.24).
    public var heldModifiers: HeldModifiers = .waitForRelease
    /// A second press while the actions run: ignored, queued, or run alongside (H-A1.49).
    public var concurrency: Concurrency = .ignore
    /// Also fire for keys other software sends (H-A1.47); keys we send never fire (H-A1.46).
    public var acceptSynthetic = false
    /// Each press runs the next action in turn instead of all of them (H-A5.208).
    public var cycle = false
    /// Only keys typed as they are, not keys produced by a simple remap (M5, H-A4.38).
    public var originalKeysOnly = false
    /// Shown in the cheat sheet instead of the name; empty = the name (M6, H-A9.2).
    public var cheatLabel = ""
    public var hideFromCheatSheet = false
    /// A symbol shown beside it in the list and palettes, empty = none (H-A10.8).
    public var icon = ""
    /// A short name typed in Run by Name to find it first (H-A9.33).
    public var alias = ""
    /// Locked: can't be edited or deleted until unlocked (H-A10.13).
    public var locked = false
    /// What the hotkey passes to its actions as {input} (M11, H-A1.51).
    public var input: ItemInput = .none
    public var inputText = ""
    /// A pause between every action (M11, H-A5.193).
    public var stepDelayMs = 0
    /// All actions at once instead of one after another (M11, H-A5.9).
    public var concurrentSteps = false
    /// Names of the values it takes when run as a subroutine (M11, H-A5.68).
    public var parameters: [String] = []
    /// Seconds one run saves, for usage statistics; 0 = estimate (M15, H-A10.9).
    public var secondsSaved = 0.0
    /// Listed in the menu-bar menu to click (M15, H-A9.62).
    public var inStatusMenu = false
    public init() {}

    public enum HeldModifiers: String, Codable, Sendable { case waitForRelease, releaseFirst, keep }
    public enum Concurrency: String, Codable, Sendable { case ignore, queue, parallel }
}

public struct Item: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var notes = ""
    public var enabled = true
    public var group: UUID
    public var triggers: [Trigger] = []
    public var actions: [ActionStep] = []
    public var options = ItemOptions()
    /// Modes this hotkey also works in, besides its own group (H-A1.43).
    public var alsoIn: [UUID] = []
    /// Which apps it works in (M5, H-A4.2).
    public var scope = AppScope()
    /// Extra conditions checked when it is pressed (M5, H-A4.36).
    public var condition: ConditionSet?
    public var created = Date()
    public var modified = Date()
    public var lastUsed: Date?
    public var useCount = 0
    public init(name: String, group: UUID) { self.name = name; self.group = group }

    public var triggerSummary: String { triggers.filter(\.enabled).map(\.display).joined(separator: ", ") }
}

public struct Group: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var notes = ""
    public var enabled = true
    public var icon = "folder"
    public var color = "orange"
    /// The Global group can be switched off but not deleted (H-A10.2).
    public var isGlobal = false
    /// Always on, or a mode/layer switched on and off (M4, H-A10.4).
    public var mode = ModeSettings()
    /// Which apps its hotkeys work in (M5, H-A4.2); "only in" one app makes it that app's entry (H-A4.1).
    public var scope = AppScope()
    /// A condition group: its hotkeys work only while this holds (M5, H-A4.34).
    public var condition: ConditionSet?
    /// Which Macs it is on (M5, H-A4.32).
    public var macs = MacScope()
    /// Shown as a palette of its hotkeys (M6, H-A3.16, H-A9.56, H-A9.65).
    public var palette = GroupPalette()
    /// Snippet options for the group's snippets (blank = the app's) (M8, H-A7.18).
    public var snippetDefaults = SnippetOptions()
    /// Its own menu-bar item (M11).
    public var menuBar = GroupMenuBar()
    public init(name: String) { self.name = name }
}

// MARK: - Settings

public struct HyperSettings: Codable, Hashable, Sendable {
    /// The key that becomes Hyper (H-A1.31, H-A2.27).
    public enum Source: String, Codable, CaseIterable, Sendable {
        case none, capsLock, rightCommand, rightOption, rightControl, rightShift, f18
        // M4 (H-A2.27): left modifiers and F1–F12 too.
        case leftCommand, leftOption, leftControl, leftShift
        case f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12
        static let fCodes: [HyperSettings.Source: UInt16] = [.f1: 122, .f2: 120, .f3: 99, .f4: 118, .f5: 96, .f6: 97, .f7: 98, .f8: 100,
                                                            .f9: 101, .f10: 109, .f11: 103, .f12: 111]
        public var label: String {
            switch self {
            case .none: return "Off"
            case .capsLock: return "Caps Lock"
            case .rightCommand: return "Right ⌘"
            case .rightOption: return "Right ⌥"
            case .rightControl: return "Right ⌃"
            case .rightShift: return "Right ⇧"
            case .f18: return "F18"
            case .leftCommand: return "Left ⌘"
            case .leftOption: return "Left ⌥"
            case .leftControl: return "Left ⌃"
            case .leftShift: return "Left ⇧"
            default: return rawValue.uppercased()
            }
        }
        public var keyCode: UInt16? {
            switch self {
            case .none: return nil
            case .capsLock: return KeyCodes.capsLock
            case .rightCommand: return KeyCodes.rightCommand
            case .rightOption: return KeyCodes.rightOption
            case .rightControl: return KeyCodes.rightControl
            case .rightShift: return KeyCodes.rightShift
            case .f18: return KeyCodes.f18
            case .leftCommand: return KeyCodes.leftCommand
            case .leftOption: return KeyCodes.leftOption
            case .leftControl: return KeyCodes.leftControl
            case .leftShift: return KeyCodes.leftShift
            default: return Source.fCodes[self]
            }
        }
        /// Keys that reach us as F18 through a system-level mapping (they can't be held as themselves otherwise).
        public var viaF18: Bool { self == .capsLock || Source.fCodes[self] != nil }
    }
    /// What a quick press of the Hyper key alone does (H-A1.32, H-A2.28).
    public enum Tap: String, Codable, CaseIterable, Sendable {
        case nothing, escape, original
        public var label: String { self == .nothing ? "Nothing" : self == .escape ? "Escape" : "The key's own action" }
    }
    public var source: Source = .none
    public var includeShift = true
    public var tap: Tap = .escape
    public var tapMs = 300
    /// Released alone after a long hold (past `longHoldMs`): nothing, or toggle the real Caps Lock (H-A1.32, H-A3.6).
    public var longHoldTogglesCapsLock = false
    public var longHoldMs = 650
    /// Keyboards the Hyper key is not set on (each keyboard separately, H-A2.27).
    public var skipKeyboards: [KeyboardMatch] = []
    /// Under Secure Input our listener is blind; the key can become one modifier there instead (H-A2.30).
    public var secureInputFallback: ModKind?
    public init() {}

    public var mods: Mods {
        var m: Mods = [.leftControl, .leftOption, .leftCommand]
        if includeShift { m.insert(.leftShift) }
        return m
    }
}

public struct Settings: Codable, Hashable, Sendable {
    public var hotkeysEnabled = true
    /// Recordable shortcut that turns all hotkeys on and off (H-A1.64); it works while paused.
    public var toggleShortcut: Combo?
    /// Opens our main window (H-A11.18).
    public var openShortcut: Combo?
    /// 0 = use the system's double-click interval (H-A1.26).
    public var tapMaxMs = 0
    public var multiTapGapMs = 0
    public var longPressMs = 500
    /// 0 = use the system's key-repeat delay and rate (H-A1.21; KM follows the system too).
    public var repeatDelayMs = 0
    public var repeatIntervalMs = 0
    public var modifierHoldMs = 400
    public var hyper = HyperSettings()
    /// Show a HUD for every hotkey unless the item says otherwise (H-A9.50).
    public var hudForAll = false
    public var hudPosition: HUDPosition = .bottomCentre
    public var hudSeconds = 1.2
    /// Pause and ask when hotkeys fire more than this many times in one second (H-A11.12); 0 = off.
    public var runawayPerSecond = 40
    /// Holding Left ⌃ + Space + Esc turns everything off (H-A1.66).
    public var emergencyStop = true
    /// Several items on the same trigger: show a chooser, or run them all (H-A1.55, H-A1.56).
    public var runAllDuplicates = false
    public var launchAtLogin = false
    public var showMenuBarIcon = true
    public var menuBarIcon: MenuBarIcon = .star
    public var confirmQuit = true
    public var appearance: Appearance = .system
    public var logLevel: LogLevel = .normal
    public var notifyOnFailure = true
    /// A list-navigation style for our own panels (H-A3.43).
    public var listKeys: ListKeys = .arrows
    /// Key remapping options (M3).
    public var remap = RemapSettings()
    /// Advanced keys: timing defaults and switches (M4, H-A3.32).
    public var advanced = AdvancedKeySettings()
    public var context = ContextSettings()
    public var cheatSheet = CheatSheetSettings()
    public var palettes = PaletteSettings()
    public var presenter = PresenterSettings()
    /// Hotkeys searchable in Spotlight (H-A9.90).
    public var indexInSpotlight = true
    /// Window management (M7).
    public var windows = WindowSettings()
    /// Text expansion (M8).
    public var snippets = SnippetSettings()
    public var mouse = MouseSettings()
    /// App and window switchers (M10).
    public var switcher = SwitcherSettings()
    /// Macros and automation (M11).
    public var macros = MacroSettings()
    /// Trackpad and Magic Mouse gestures (M12).
    public var trackpad = TrackpadSettings()
    /// Keyboard clicking (M14).
    public var keyClick = KeyClickSettings()
    /// Updates, backups, sync, scripting and the rest of the app shell (M15).
    public var ship = ShipSettings()
    public init() {}

    public enum HUDPosition: String, Codable, CaseIterable, Sendable {
        case topLeft, topCentre, topRight, centre, bottomLeft, bottomCentre, bottomRight
        public var label: String {
            switch self {
            case .topLeft: return "Top left"
            case .topCentre: return "Top centre"
            case .topRight: return "Top right"
            case .centre: return "Centre"
            case .bottomLeft: return "Bottom left"
            case .bottomCentre: return "Bottom centre"
            case .bottomRight: return "Bottom right"
            }
        }
    }
    public enum MenuBarIcon: String, Codable, CaseIterable, Sendable { case star, keyboard, command }
    public enum Appearance: String, Codable, CaseIterable, Sendable { case system, light, dark }
    public enum LogLevel: String, Codable, CaseIterable, Sendable { case normal, verbose }
    public enum ListKeys: String, Codable, CaseIterable, Sendable { case arrows, emacs, vim }
}

// MARK: - Document

/// Everything the user sets up, saved as one readable JSON file (H-A10.39, H-A11.49).
public struct Document: Codable, Hashable, Sendable {
    public static let currentVersion = 1
    public var formatVersion = Document.currentVersion
    public var settings = Settings()
    public var groups: [Group] = []
    public var items: [Item] = []
    /// Deleted items, restorable (H-A10.35).
    public var trash: [Item] = []
    /// Configured actions saved under a name, to add again later (H-A5.3).
    public var favourites: [FavouriteAction] = []
    /// Key remaps (M3, H-A2.1).
    public var remaps: [Remap] = []
    /// Tap-hold, tap dance, one-shot, keys-together and caps-word rules (M4, H-A10.44).
    public var keyRules: [KeyRule] = []
    /// Output overrides (M4, H-A2.22).
    public var overrides: [OutputOverride] = []
    /// Virtual keys (M4, H-A3.18).
    public var virtualKeys: [VirtualKey] = []
    /// Named app lists (M5, H-A4.6).
    public var appGroups: [AppGroup] = []
    /// Shortcut lists for apps without menus (M6, H-A9.17).
    public var shortcutLists: [ShortcutList] = []
    /// Saved searches shown as smart groups in the sidebar (M6, H-A10.5).
    public var savedSearches: [SavedSearch] = []
    /// Saved window arrangements (M7, H-A5.80).
    public var windowLayouts: [WindowLayout] = []
    /// Variables kept across restarts (M11, H-A4.44).
    public var variables: [String: String] = [:]
    public init() {}

    /// A fresh setup: the Global group and nothing else (starter presets are offered on the welcome page).
    public static func fresh() -> Document {
        var d = Document()
        var g = Group(name: "Global")
        g.isGlobal = true
        g.icon = "globe"
        d.groups = [g]
        return d
    }

    /// One of everything, used to fill fields missing from older files (Store.fillDefaults).
    public static var template: Document {
        var d = Document()
        d.groups = [Group(name: "")]
        var it = Item(name: "", group: d.groups[0].id)
        it.triggers = [.hotkey(Combo(code: 0, [.command]))]
        it.actions = [ActionStep(.delay(ms: 0))]
        d.items = [it]
        d.trash = [it]
        d.favourites = [FavouriteAction(name: "", action: .delay(ms: 0))]
        d.remaps = [Remap.key(.capsLock, .escape)]
        d.keyRules = [AdvancedPresets.capsTapHold(hyper: false)]
        d.overrides = [OutputOverride(from: Combo(code: 51, [.shift]), to: Combo(code: 117))]
        d.virtualKeys = [VirtualKey(name: "")]
        d.appGroups = [AppGroup(name: "", apps: [AppRef(bundleID: "", name: "")])]
        var list = ShortcutList(name: "")
        list.entries = [ShortcutList.Entry(title: "", combo: Combo(code: 0, [.command]))]
        d.shortcutLists = [list]
        d.savedSearches = [SavedSearch(name: "", query: "")]
        var layout = WindowLayout(name: "")
        layout.windows = [WindowLayout.Entry(app: AppRef(bundleID: "", name: ""), title: "", frame: .zero)]
        d.windowLayouts = [layout]
        d.settings.windows.snapAreas = [SnapArea(name: "", zone: .zero, target: .zero)]
        d.settings.snippets.chords.words = [ChordWord("", "")]
        d.settings.mouse.scrollModifiers = [ScrollModifier([], .faster)]
        d.settings.mouse.devices = [MouseDeviceRule(name: "")]
        var sw = SwitcherConfig()
        sw.launchList = [AppRef(bundleID: "", name: "")]
        sw.filter.excluded = [""]
        d.settings.switcher.switchers = [sw]
        d.settings.switcher.letters.custom = [LetterApp("", AppRef(bundleID: "", name: ""))]
        d.settings.macros.clipboardRules = [ClipboardRule()]
        d.settings.macros.quick.events = [RecEvent(at: 0, .move(x: 0, y: 0))]
        d.items[0].options.parameters = [""]
        return d
    }

    public var globalGroup: Group? { groups.first(where: \.isGlobal) ?? groups.first }
    public func items(in g: UUID) -> [Item] { items.filter { $0.group == g } }
    public func group(_ id: UUID) -> Group? { groups.first { $0.id == id } }
    /// Groups set up as modes or layers.
    public var modes: [Group] { groups.filter(\.mode.isMode) }

    /// "Untitled Hotkey N" (H-A10.12).
    public func nextName(_ base: String = "Untitled Hotkey") -> String {
        let used = Set(items.map(\.name))
        if !used.contains(base) { return base }
        var n = 2
        while used.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }
}
