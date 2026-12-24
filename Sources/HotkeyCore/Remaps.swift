import Foundation

// MARK: - HID keys (M3)

/// A key as the HID system addresses it: usage page << 32 | usage (Apple TN2450). System-level remaps (hidutil)
/// work on these, so they follow the physical key, not the typed character (H-A2.8).
public struct HIDKey: Codable, Hashable, Sendable, Comparable {
    public var usage: UInt64
    public init(_ usage: UInt64) { self.usage = usage }
    public init?(code: UInt16) {
        guard let u = HIDKeys.usage(forCode: code) else { return nil }
        usage = u
    }
    public static func keyboard(_ u: UInt32) -> HIDKey { HIDKey(0x7_0000_0000 | UInt64(u)) }
    public static func consumer(_ u: UInt32) -> HIDKey { HIDKey(0xC_0000_0000 | UInt64(u)) }
    public static func < (a: HIDKey, b: HIDKey) -> Bool { a.usage < b.usage }

    public var page: UInt32 { UInt32(usage >> 32) }
    public var low: UInt32 { UInt32(usage & 0xFFFF_FFFF) }
    public var info: HIDKeys.Info? { HIDKeys.info(usage) }
    /// A key the system can't name shows as its raw page and usage (H-A2.11, H-A2.14).
    public var name: String { info?.name ?? String(format: "Key 0x%X:0x%X", page, low) }
    public var glyph: String { info?.glyph ?? String(format: "0x%X:%X", page, low) }
    public var hex: String { String(format: "0x%llX", usage) }
    /// The macOS key code, when the key has one (needed for event-tap remaps).
    public var keyCode: UInt16? { info?.keyCode }
    public var media: MediaKey? { info?.media }
    public var keyID: KeyID? { keyCode.map { .code($0) } ?? media.map { .media($0) } }
    public var isModifier: Bool { (page == 7 && (0xE0...0xE7).contains(low)) || self == .fn }
    /// Keys that type something (letters, digits, symbols, space, Return, Tab, Delete…).
    public var types: Bool {
        guard page == 7 else { return false }
        return (0x04...0x38).contains(low) || low == 0x64 || (0x54...0x63).contains(low) || low == 0x67 || (0x87...0x89).contains(low)
    }

    public static let fn = HIDKey(0xFF_0000_0003)
    public static let capsLock = HIDKey.keyboard(0x39)
    public static let escape = HIDKey.keyboard(0x29)
    public static let leftCommand = HIDKey.keyboard(0xE3), rightCommand = HIDKey.keyboard(0xE7)
    public static let leftOption = HIDKey.keyboard(0xE2), rightOption = HIDKey.keyboard(0xE6)
    public static let leftControl = HIDKey.keyboard(0xE0), rightControl = HIDKey.keyboard(0xE4)
    public static let leftShift = HIDKey.keyboard(0xE1), rightShift = HIDKey.keyboard(0xE5)
    /// The key left of 1 on ISO keyboards (§±) and the one left of Z on ANSI (`~), swapped by the ISO preset (H-A2.40).
    public static let isoSection = HIDKey.keyboard(0x64), grave = HIDKey.keyboard(0x35)
    /// What a disabled key is mapped to at system level (usage 0 on the keyboard page; hypothesis, not tested).
    public static let noKey = HIDKey(0x7_0000_0000)
}

/// The catalogue of keys the remap picker offers, by category (H-A2.12, H-A2.39).
public enum HIDKeys {
    public enum Category: String, CaseIterable, Sendable {
        case modifiers, letters, numbers, controls, symbols, navigation, function, keypad, media, mac, pc, international, launch, other
        public var label: String {
            switch self {
            case .modifiers: return "Modifiers"
            case .letters: return "Letters"
            case .numbers: return "Numbers"
            case .controls: return "Controls"
            case .symbols: return "Symbols"
            case .navigation: return "Arrows and Navigation"
            case .function: return "Function Keys"
            case .keypad: return "Keypad"
            case .media: return "Media"
            case .mac: return "Mac Keys"
            case .pc: return "PC Keyboard Keys"
            case .international: return "International and Japanese"
            case .launch: return "App Launch Keys"
            case .other: return "Other"
            }
        }
    }

    public struct Info: Hashable, Sendable, Identifiable {
        public let usage: UInt64
        public let name: String
        public let glyph: String
        public let category: Category
        public let keyCode: UInt16?
        public let media: MediaKey?
        /// Only offered as a target (H-A2.12: "some entries only on the to side").
        public let toOnly: Bool
        /// Usage taken from Apple's HID tables but not yet tried on a real Mac.
        public let hypothesis: Bool
        public var id: UInt64 { usage }
        public var key: HIDKey { HIDKey(usage) }
    }

    public static let all: [Info] = {
        var out: [Info] = []
        func cat(_ u: UInt32) -> Category {
            switch u {
            case 0x04...0x1D: return .letters
            case 0x1E...0x27: return .numbers
            case 0x28...0x2C, 0x39: return .controls
            case 0x2D...0x38, 0x64: return .symbols
            case 0x3A...0x45, 0x68...0x73: return .function
            case 0x4A...0x52: return .navigation
            case 0x53...0x63, 0x67, 0x85: return .keypad
            case 0x7F...0x81: return .media
            case 0x65, 0x75: return .pc
            case 0x87...0x91: return .international
            case 0xE0...0xE7: return .modifiers
            default: return .other
            }
        }
        for (code, name, glyph, hid) in KeyCodes.table {
            guard let hid else { continue }
            let n = hid == 0x75 ? "Help / Insert" : name
            out.append(Info(usage: 0x7_0000_0000 | UInt64(hid), name: n, glyph: glyph, category: cat(hid), keyCode: code,
                            media: nil, toOnly: false, hypothesis: false))
        }
        out.append(Info(usage: HIDKey.fn.usage, name: "fn / Globe", glyph: "fn", category: .modifiers, keyCode: KeyCodes.fn,
                        media: nil, toOnly: false, hypothesis: true))
        func add(_ u: UInt64, _ n: String, _ g: String, _ c: Category, code: UInt16? = nil, media: MediaKey? = nil, toOnly: Bool = false, hyp: Bool = false) {
            out.append(Info(usage: u, name: n, glyph: g, category: c, keyCode: code, media: media, toOnly: toOnly, hypothesis: hyp))
        }
        // PC keyboards: macOS turns these into F13–F15 and Help (H-A2.39).
        add(0x7_0000_0046, "Print Screen", "PrtSc", .pc, code: 105)
        add(0x7_0000_0047, "Scroll Lock", "ScrLk", .pc, code: 107)
        add(0x7_0000_0048, "Pause / Break", "Pause", .pc, code: 113)
        add(0x7_0000_0049, "Insert", "Ins", .pc, code: 114)
        for (i, u) in (0x70...0x73).enumerated() { add(0x7_0000_0000 | UInt64(u), "F\(21 + i)", "F\(21 + i)", .function) }
        add(0x7_0000_0088, "Katakana/Hiragana (JIS)", "カナ", .international)
        add(0x7_0000_008A, "Henkan 変換 (JIS)", "変換", .international)
        add(0x7_0000_008B, "Muhenkan 無変換 (JIS)", "無変換", .international)
        // Media keys (consumer page).
        let consumer: [(UInt32, String, String, MediaKey)] = [
            (0xE9, "Volume Up", "🔊", .volumeUp), (0xEA, "Volume Down", "🔉", .volumeDown), (0xE2, "Mute", "🔇", .mute),
            (0xCD, "Play/Pause", "⏯", .play), (0xB5, "Next Track", "⏭", .next), (0xB6, "Previous Track", "⏮", .previous),
            (0xB3, "Fast Forward", "⏩", .fast), (0xB4, "Rewind", "⏪", .rewind), (0xB8, "Eject", "⏏", .eject),
            (0x6F, "Brightness Up", "🔆", .brightnessUp), (0x70, "Brightness Down", "🔅", .brightnessDown),
        ]
        for (u, n, g, m) in consumer { add(0xC_0000_0000 | UInt64(u), n, g, .media, media: m) }
        // Apple keyboard keys (Apple's vendor pages; hypothesis until tried).
        add(0xFF_0000_0008, "Keyboard Brightness Up", "⌨︎+", .mac, media: .illuminationUp, hyp: true)
        add(0xFF_0000_0009, "Keyboard Brightness Down", "⌨︎−", .mac, media: .illuminationDown, hyp: true)
        add(0xFF_0000_0007, "Keyboard Light On/Off", "⌨︎", .mac, media: .illuminationToggle, hyp: true)
        add(0xFF01_0000_0010, "Mission Control", "MC", .mac, hyp: true)
        add(0xFF01_0000_0004, "Launchpad", "LP", .mac, hyp: true)
        add(0xFF01_0000_0001, "Spotlight", "🔍", .mac, hyp: true)
        add(0xC_0000_00CF, "Dictation", "🎤", .mac, hyp: true)
        // App launch keys (consumer page): open the app macOS links to each (H-A2.39).
        add(0xC_0000_0183, "Music App", "♫", .launch, hyp: true)
        add(0xC_0000_018A, "Mail App", "✉︎", .launch, hyp: true)
        add(0xC_0000_0192, "Calculator", "🖩", .launch, hyp: true)
        add(0xC_0000_0194, "Finder (My Computer)", "🖥", .launch, hyp: true)
        add(0xC_0000_0196, "Web Browser", "🌐", .launch, hyp: true)
        add(0xC_0000_0223, "Home (iPad keyboard)", "⌂", .other, hyp: true)
        return out
    }()

    private static let byUsage: [UInt64: Info] = {
        var d: [UInt64: Info] = [:]
        for i in all where d[i.usage] == nil { d[i.usage] = i }
        return d
    }()

    public static func info(_ u: UInt64) -> Info? { byUsage[u] }

    /// The usage for a macOS key code (the main one, when several usages share a code).
    public static func usage(forCode c: UInt16) -> UInt64? { KeyCodes.hidUsage(c) }

    public static func search(_ q: String, target: Bool) -> [Info] {
        let words = q.lowercased().split(separator: " ").map(String.init)
        return all.filter { i in
            (target || !i.toOnly) && (words.isEmpty || words.allSatisfy { w in
                (i.name + " " + i.glyph + " " + i.category.label + " " + String(format: "%llx", i.usage)).lowercased().contains(w)
            })
        }
    }

    /// Parses "0x700000039", "7:39" or "0x7:0x39" typed by the user for a raw key (H-A2.14).
    public static func parse(_ s: String) -> HIDKey? {
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        func num(_ x: Substring) -> UInt64? {
            let v = x.hasPrefix("0x") ? x.dropFirst(2) : x
            return UInt64(v, radix: 16)
        }
        let parts = t.split(separator: ":")
        if parts.count == 2, let p = num(parts[0]), let u = num(parts[1]), p <= 0xFFFF, u <= 0xFFFF { return HIDKey(p << 32 | u) }
        if parts.count == 1, let v = num(parts[0]), v > 0xFFFF { return HIDKey(v) }
        return nil
    }
}

// MARK: - Keyboards and apps

/// A connected keyboard (from the I/O Registry).
public struct KeyboardInfo: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var vendorID: Int
    public var productID: Int
    public var builtIn: Bool
    public init(name: String, vendorID: Int, productID: Int, builtIn: Bool) {
        self.name = name; self.vendorID = vendorID; self.productID = productID; self.builtIn = builtIn
    }
    public var id: String { "\(vendorID):\(productID):\(name)" }
    public var detail: String { String(format: "vendor 0x%04X, product 0x%04X", vendorID, productID) + (builtIn ? ", built in" : "") }
}

/// Which keyboards a remap applies to: a device, a product-name pattern (`*` and `?`), or the built-in one (H-A2.42).
public struct KeyboardMatch: Codable, Hashable, Sendable {
    public var name = "*"
    public var vendorID: Int?
    public var productID: Int?
    public var builtInOnly = false
    public init(name: String = "*", vendorID: Int? = nil, productID: Int? = nil, builtInOnly: Bool = false) {
        self.name = name; self.vendorID = vendorID; self.productID = productID; self.builtInOnly = builtInOnly
    }
    public static func device(_ k: KeyboardInfo) -> KeyboardMatch { KeyboardMatch(name: k.name, vendorID: k.vendorID, productID: k.productID) }
    public static let builtIn = KeyboardMatch(builtInOnly: true)

    public func matches(_ k: KeyboardInfo) -> Bool {
        if builtInOnly && !k.builtIn { return false }
        if let v = vendorID, v != k.vendorID { return false }
        if let p = productID, p != k.productID { return false }
        return name == "*" || NSPredicate(format: "SELF LIKE[c] %@", name).evaluate(with: k.name)
    }
    public var label: String {
        if builtInOnly { return "Built-in keyboard" }
        return name == "*" ? "Keyboards matching vendor/product" : name
    }
    /// Stable key for the "doesn't inherit" list.
    public var key: String { "\(vendorID ?? -1):\(productID ?? -1):\(name):\(builtInOnly)" }
}

/// Which apps a remap applies in (H-A2.43).
public struct AppScope: Codable, Hashable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Sendable {
        case all, only, except
        public var label: String { self == .all ? "All apps" : self == .only ? "Only in" : "All apps except" }
    }
    public var mode: Mode = .all
    public var apps: [AppRef] = []
    /// Named app groups in the list (M5, H-A4.6); expanded with `resolved`.
    public var appGroups: [UUID]?
    public init(_ mode: Mode = .all, _ apps: [AppRef] = []) { self.mode = mode; self.apps = apps }

    public func allows(_ bundleID: String?) -> Bool {
        switch mode {
        case .all: return true
        case .only: return allows(RunningApp(bundleID: bundleID, name: ""))
        case .except: return allows(RunningApp(bundleID: bundleID, name: ""))
        }
    }
    public var isAll: Bool { mode == .all || (mode == .except && apps.isEmpty && (appGroups ?? []).isEmpty) }
    public var label: String { isAll ? "All apps" : "\(mode.label) " + apps.map(\.name).joined(separator: ", ") }
    public func overlaps(_ o: AppScope) -> Bool {
        if isAll || o.isAll { return true }
        if mode == .only && o.mode == .only { return !Set(apps.map(\.bundleID)).isDisjoint(with: o.apps.map(\.bundleID)) }
        return true
    }
}

// MARK: - Remaps

public enum RemapSource: Codable, Hashable, Sendable {
    case key(HIDKey)
    case shortcut(Combo)
    public var label: String {
        switch self {
        case .key(let k): return k.name
        case .shortcut(let c): return c.display
        }
    }
    /// The key that starts it, as the event tap sees it.
    public var keyID: KeyID? {
        switch self {
        case .key(let k): return k.keyID
        case .shortcut(let c): return c.key
        }
    }
}

public enum RemapTarget: Codable, Hashable, Sendable {
    /// Another key: held while held, repeats, combines with held modifiers (H-A2.1).
    case key(HIDKey)
    /// "No key (disabled)" (H-A2.4, H-A2.5).
    case disabled
    /// A shortcut; with options (count, hold, to an app) it is sent once per press (H-A2.15, H-A2.16).
    case shortcut(KeySend)
    /// Typed text, any Unicode, several lines (H-A2.18).
    case text(String)
    /// A mouse button held while the key is held (H-A2.19).
    case mouse(Int)
    /// A Mac function (brightness, Mission Control…), used by the function-key table (H-A2.36).
    case command(SystemCommand)
    /// Several keys pressed together, released in the same or the reverse order (M4, H-A3.19).
    case keys([HIDKey], reverseRelease: Bool)

    public var label: String {
        switch self {
        case .key(let k): return k.name
        case .disabled: return "No key (disabled)"
        case .shortcut(let k): return k.keys.map(\.display).joined(separator: " ") + (k.count > 1 ? " ×\(k.count)" : "")
        case .text(let t): return "Type “\(t.count > 24 ? String(t.prefix(24)) + "…" : t)”"
        case .mouse(let b): return KeyID.mouse(b).name
        case .command(let c): return c.label
        case .keys(let ks, _): return ks.map(\.glyph).joined(separator: "+")
        }
    }
}

extension KeySend {
    /// A plain one-shortcut send: the remap holds it down while the source key is held.
    public var heldStyle: Bool { keys.count == 1 && count <= 1 && gapMs == 0 && holdMs == 0 && phase == .press && toApp == nil }
}

/// One remap row (H-A2.1).
public struct Remap: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var enabled = true
    public var from: RemapSource
    public var to: RemapTarget
    /// nil = all keyboards (H-A2.42).
    public var keyboard: KeyboardMatch?
    public var apps = AppScope()
    public var note = ""
    /// Set when a preset or an action added it ("Windows habits", "Set by an action").
    public var origin: String?
    /// Only while this mode/layer is on; nil = the base layer (M4, H-A3.14).
    public var layer: UUID?
    public var options = RemapOptions()
    /// Extra conditions over held keys and key history (M4, H-A3.17).
    public var condition: RemapCondition?
    public init(_ from: RemapSource, _ to: RemapTarget) { self.from = from; self.to = to }
    public static func key(_ a: HIDKey, _ b: HIDKey) -> Remap { Remap(.key(a), .key(b)) }

    /// Simple remaps go to the system (hidutil): they work everywhere, including password fields (H-A2.51).
    public var isSimple: Bool {
        guard case .key = from, apps.isAll, layer == nil, options.isDefault, condition?.isEmpty ?? true else { return false }
        switch to {
        case .key, .disabled: return true
        default: return false
        }
    }

    /// Why a remap needs the event tap, for the badge and the editor (H-A2.51).
    public var advancedReason: String? {
        if isSimple { return nil }
        if case .shortcut = from { return "Shortcuts as the source need the keyboard listener." }
        if !apps.isAll { return "Remaps for chosen apps need the keyboard listener." }
        if layer != nil { return "Remaps in a layer need the keyboard listener." }
        if !(condition?.isEmpty ?? true) { return "Remaps with conditions need the keyboard listener." }
        if !options.isDefault { return "Remaps with output options need the keyboard listener." }
        switch to {
        case .shortcut: return "Sending a shortcut needs the keyboard listener."
        case .text: return "Typing text needs the keyboard listener."
        case .mouse: return "Mouse buttons need the keyboard listener."
        case .command: return "Mac functions need the keyboard listener."
        case .keys: return "Several keys at once need the keyboard listener."
        default: return nil
        }
    }

    public var summary: String { "\(from.label) → \(to.label)" }

    /// The system-level pair this remap adds (simple remaps only).
    public var pair: HIDPair? {
        guard isSimple, case .key(let s) = from else { return nil }
        switch to {
        case .key(let d): return HIDPair(s, d)
        case .disabled: return HIDPair(s, .noKey)
        default: return nil
        }
    }
}

/// One system-level key mapping: what hidutil holds.
public struct HIDPair: Hashable, Sendable {
    public var src: HIDKey
    public var dst: HIDKey
    public init(_ s: HIDKey, _ d: HIDKey) { src = s; dst = d }
    public init(src: UInt64, dst: UInt64) { self.src = HIDKey(src); self.dst = HIDKey(dst) }
    /// "Caps Lock → Escape" in plain words (H-A9.39).
    public var description: String { "\(src.name) → \(dst == .noKey ? "nothing (disabled)" : dst.name)" }
}

// MARK: - Lock keys

public enum LockKey: String, Codable, CaseIterable, Sendable {
    case capsLock, numLock
    public var label: String { self == .capsLock ? "Caps Lock" : "Num Lock" }
}
public enum LockChange: String, Codable, CaseIterable, Sendable {
    case on, off, toggle
    public var label: String { self == .on ? "On" : self == .off ? "Off" : "Toggle" }
}
/// Keep a lock key always on or always off (H-A2.33).
public enum LockForce: String, Codable, CaseIterable, Sendable {
    case none, alwaysOn, alwaysOff
    public var label: String { self == .none ? "Leave it alone" : self == .alwaysOn ? "Always on" : "Always off" }
}

public struct RemapSettings: Codable, Hashable, Sendable {
    /// Changes take effect when saved; off = a pending list with Apply / Discard (H-A11.14).
    public var applyImmediately = true
    /// Our own hotkeys see the key before advanced remaps change it (H-A2.9).
    public var hotkeysSeeOriginal = false
    /// Leave simple remaps in place after quitting (they last until restart).
    public var keepAfterQuit = false
    /// With Caps Lock remapped, Shift+Caps Lock still turns Caps Lock on and off (H-A2.26).
    public var shiftCapsLock = false
    /// Caps Lock toggles on a quick tap instead of needing a short hold (H-A2.31; hypothesis).
    public var capsLockQuickTap = false
    public var capsLockForce: LockForce = .none
    public var numLockForce: LockForce = .none
    /// Turn Caps Lock off while actions send keys, so letters arrive as asked (H-A5.45).
    public var capsLockOffWhileSending = false
    /// Keyboards whose own list doesn't add the All Keyboards list (H-A2.42).
    public var standaloneKeyboards: [String] = []
    public init() {}
}

// MARK: - Rules

public enum RemapRules {
    /// Problems with one row among the others (H-A2.3). An empty list means it can be saved.
    public static func problems(_ r: Remap, among all: [Remap], hyper: HyperSettings) -> [String] {
        var out: [String] = []
        if case .key(let s) = r.from {
            if case .key(let d) = r.to, d == s { out.append("A key can't be mapped to itself.") }
            if s == .capsLock && hyper.source == .capsLock { out.append("Caps Lock is the Hyper key. Choose another Hyper key in Settings first.") }
            if s.isModifier && !r.apps.isAll { out.append("Modifier keys can only be remapped for all apps.") }
            if !r.isSimple && s.keyID == nil { out.append("\(s.name) has no macOS key code, so it can only become another key, for all apps.") }
        }
        if case .shortcut(let c) = r.from {
            if c.mods.isEmpty { out.append("A shortcut needs at least one modifier; to remap a single key, choose Key as the source.") }
            if case .shortcut(let k) = r.to, k.keys == [c] { out.append("A shortcut can't be mapped to itself.") }
        }
        if case .key(let d) = r.to, !r.isSimple, d.keyID == nil { out.append("\(d.name) has no macOS key code; it can only be a target of a simple remap.") }
        if r.keyboard != nil && !r.isSimple { out.append("Remaps for one keyboard work for key → key only (the keyboard listener can't tell keyboards apart).") }
        if case .text(let t) = r.to, t.isEmpty { out.append("No text written.") }
        if case .shortcut(let k) = r.to, k.keys.isEmpty { out.append("No shortcut recorded.") }
        // A key can be a source only once in the same place; several sources may share a target.
        for o in all where o.id != r.id && o.enabled && o.from == r.from && o.keyboard == r.keyboard && o.apps.overlaps(r.apps) {
            out.append("\(r.from.label) is already remapped (to \(o.to.label)).")
            break
        }
        return out
    }

    /// Typing keys that remaps leave with no way to type them (H-A2.6).
    public static func lostKeys(_ remaps: [Remap]) -> [HIDKey] {
        let global = remaps.filter { $0.enabled && $0.keyboard == nil && $0.apps.isAll }
        var gone = Set<HIDKey>(), made = Set<HIDKey>()
        for r in global {
            guard case .key(let s) = r.from else { continue }
            gone.insert(s)
            if case .key(let d) = r.to { made.insert(d) }
        }
        return gone.subtracting(made).filter(\.types).sorted()
    }

    /// Essential keys lost entirely: both ⌘, Escape, Return, Delete, both ⇧ (H-A11.10).
    public static func essentialLost(_ remaps: [Remap]) -> [String] {
        let global = remaps.filter { $0.enabled && $0.keyboard == nil && $0.apps.isAll }
        var gone = Set<HIDKey>(), made = Set<HIDKey>()
        for r in global {
            guard case .key(let s) = r.from else { continue }
            gone.insert(s)
            if case .key(let d) = r.to { made.insert(d) }
        }
        func lost(_ k: HIDKey) -> Bool { gone.contains(k) && !made.contains(k) }
        var out: [String] = []
        if lost(.leftCommand) && lost(.rightCommand) { out.append("Command (both)") }
        if lost(.leftShift) && lost(.rightShift) { out.append("Shift (both)") }
        if lost(.escape) { out.append("Escape") }
        if lost(.keyboard(0x28)) { out.append("Return") }
        if lost(.keyboard(0x2A)) { out.append("Delete") }
        return out
    }

    /// The system-level list for all keyboards (nil) or for one keyboard: its own rows on top of the All
    /// Keyboards rows, unless it stands alone (H-A2.42). nil when the keyboard has no rows of its own.
    public static func pairs(_ remaps: [Remap], keyboard: KeyboardInfo? = nil, standalone: [String] = []) -> [HIDPair]? {
        let on = remaps.filter(\.enabled)
        let global = on.filter { $0.keyboard == nil }.compactMap(\.pair)
        guard let k = keyboard else { return global }
        let own = on.filter { $0.keyboard?.matches(k) == true }
        guard !own.isEmpty else { return nil }
        let alone = own.contains { standalone.contains($0.keyboard!.key) }
        var out = alone ? [] : global
        for p in own.compactMap(\.pair) {
            out.removeAll { $0.src == p.src }
            out.append(p)
        }
        return out
    }
}

// MARK: - Presets

public enum RemapPresets {
    static let terminals = [AppRef(bundleID: "com.apple.Terminal", name: "Terminal"),
                            AppRef(bundleID: "com.googlecode.iterm2", name: "iTerm2")]

    static func combo(_ code: UInt16, _ kinds: Set<ModKind>, loose: Bool = false) -> Combo {
        var c = Combo(code: code, kinds)
        c.loose = loose
        return c
    }

    static func send(_ code: UInt16, _ kinds: Set<ModKind>) -> RemapTarget { .shortcut(KeySend([Combo(code: code, kinds)])) }

    /// PC habits as ordinary editable rows (H-A2.46): Home/End, Ctrl shortcuts (not in terminals), word moves.
    public static func windowsHabits() -> [Remap] {
        let name = "Windows habits"
        var out: [Remap] = []
        func add(_ from: Combo, _ to: RemapTarget, apps: AppScope = AppScope()) {
            var r = Remap(.shortcut(from), to)
            r.apps = apps
            r.origin = name
            out.append(r)
        }
        func addKey(_ code: UInt16, _ to: RemapTarget) {
            var r = Remap(.key(HIDKey(code: code)!), to)
            r.origin = name
            out.append(r)
        }
        // Home/End move within the line; Shift extends the selection (carried by the remap).
        addKey(115, send(123, [.command]))
        addKey(119, send(124, [.command]))
        add(combo(115, [.control], loose: true), send(126, [.command]))
        add(combo(119, [.control], loose: true), send(125, [.command]))
        // Ctrl shortcuts become ⌘ shortcuts, except in terminals where ⌃C means interrupt.
        let notTerminals = AppScope(.except, terminals)
        let ctrlKeys: [(UInt16, UInt16, Set<ModKind>)] = [
            (8, 8, [.command]), (7, 7, [.command]), (9, 9, [.command]), (6, 6, [.command]), (16, 6, [.command, .shift]),
            (0, 0, [.command]), (1, 1, [.command]), (3, 3, [.command]), (45, 45, [.command]), (31, 31, [.command]),
            (35, 35, [.command]), (13, 13, [.command]), (17, 17, [.command]),
        ]
        for (from, to, mods) in ctrlKeys { add(combo(from, [.control]), send(to, mods), apps: notTerminals) }
        // Ctrl+arrows move by word; Ctrl+Backspace deletes a word.
        add(combo(123, [.control], loose: true), send(123, [.option]))
        add(combo(124, [.control], loose: true), send(124, [.option]))
        add(combo(51, [.control]), send(51, [.option]))
        return out
    }

    /// Swap ⌥ and ⌘ on a PC keyboard, both sides (H-A2.24).
    public static func swapOptionCommand(keyboard: KeyboardMatch?) -> [Remap] {
        let pairs: [(HIDKey, HIDKey)] = [(.leftOption, .leftCommand), (.rightOption, .rightCommand)]
        return pairs.flatMap { a, b in swap(a, b, keyboard: keyboard, origin: "Swap ⌥ and ⌘") }
    }

    /// Both directions in one step (H-A2.2).
    public static func swap(_ a: HIDKey, _ b: HIDKey, keyboard: KeyboardMatch? = nil, origin: String? = nil) -> [Remap] {
        [Remap.key(a, b), Remap.key(b, a)].map { r in
            var r = r
            r.keyboard = keyboard
            r.origin = origin
            return r
        }
    }

    /// The function-key table: what each top-row key does on a recent Mac (H-A2.36).
    public static let macTopRow: [SystemCommand?] = [
        .brightnessDown, .brightnessUp, .missionControl, .spotlight, nil, nil,
        .previousTrack, .playPause, .nextTrack, .mute, .volumeDown, .volumeUp,
    ]
    public static let fKeyCodes: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
}

// MARK: - App menu shortcuts

/// Writing menu shortcuts the way System Settings › Keyboard Shortcuts › App Shortcuts does: a title and a key
/// string in the app's `NSUserKeyEquivalents` (H-A1.89).
public enum MenuKeyEquivalents {
    /// "File->Export…" → the stored title (submenus joined by ESC, with a leading ESC for a path).
    public static func storedTitle(_ typed: String) -> String {
        let parts = typed.components(separatedBy: "->").map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "...", with: "…") }
        return parts.count > 1 ? "\u{1B}" + parts.joined(separator: "\u{1B}") : parts[0]
    }
    public static func typedTitle(_ stored: String) -> String {
        stored.split(separator: "\u{1B}").joined(separator: "->")
    }

    static let special: [UInt16: String] = [
        123: "\u{F702}", 124: "\u{F703}", 125: "\u{F701}", 126: "\u{F700}", 51: "\u{08}", 117: "\u{F728}", 36: "\u{0D}",
        48: "\u{09}", 53: "\u{1B}", 115: "\u{F729}", 119: "\u{F72B}", 116: "\u{F72C}", 121: "\u{F72D}", 49: " ",
    ]

    /// "@~k" for ⌥⌘K; nil for keys a menu can't show.
    public static func encode(_ c: Combo) -> String? {
        var s = ""
        if c.mods.has(.control) { s += "^" }
        if c.mods.has(.option) { s += "~" }
        if c.mods.has(.shift) { s += "$" }
        if c.mods.has(.command) { s += "@" }
        guard let code = c.key.code else { return nil }
        if let sp = special[code] { return s + sp }
        if let i = RemapPresets.fKeyCodes.firstIndex(of: code) { return s + String(UnicodeScalar(0xF704 + UInt32(i))!) }
        let g = KeyCodes.glyph(code)
        guard g.count == 1 else { return nil }
        return s + g.lowercased()
    }

    public static func decode(_ s: String) -> Combo? {
        var kinds = Set<ModKind>()
        var rest = Substring(s)
        while let f = rest.first, "^~$@".contains(f), rest.count > 1 {
            kinds.insert(f == "^" ? .control : f == "~" ? .option : f == "$" ? .shift : .command)
            rest = rest.dropFirst()
        }
        let k = String(rest)
        if let code = special.first(where: { $0.value == k })?.key { return Combo(code: code, kinds) }
        if let u = k.unicodeScalars.first?.value, (0xF704...0xF70F).contains(u) { return Combo(code: RemapPresets.fKeyCodes[Int(u - 0xF704)], kinds) }
        if let code = KeyCodes.code(named: k) { return Combo(code: code, kinds) }
        return nil
    }
}
