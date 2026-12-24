import Foundation

// MARK: - Modifiers

/// One modifier kind, regardless of side.
public enum ModKind: String, Codable, CaseIterable, Sendable {
    case control, option, shift, command, fn

    public var glyph: String {
        switch self {
        case .control: return "⌃"
        case .option: return "⌥"
        case .shift: return "⇧"
        case .command: return "⌘"
        case .fn: return "fn"
        }
    }
    public var name: String {
        switch self {
        case .control: return "Control"
        case .option: return "Option"
        case .shift: return "Shift"
        case .command: return "Command"
        case .fn: return "fn"
        }
    }
    /// Display order used by macOS menus: ⌃ ⌥ ⇧ ⌘ (fn first).
    public static let displayOrder: [ModKind] = [.fn, .control, .option, .shift, .command]
}

/// Which side of a modifier a trigger asks for (H-A1.12).
public enum Side: String, Codable, Sendable { case either, left, right }

/// Modifiers as the keyboard reports them: each side separately, plus fn and Caps Lock (H-A1.12, H-A1.14).
public struct Mods: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }
    public static let leftControl = Mods(rawValue: 1 << 0), rightControl = Mods(rawValue: 1 << 1)
    public static let leftOption = Mods(rawValue: 1 << 2), rightOption = Mods(rawValue: 1 << 3)
    public static let leftShift = Mods(rawValue: 1 << 4), rightShift = Mods(rawValue: 1 << 5)
    public static let leftCommand = Mods(rawValue: 1 << 6), rightCommand = Mods(rawValue: 1 << 7)
    public static let fn = Mods(rawValue: 1 << 8), capsLock = Mods(rawValue: 1 << 9)

    public static func bits(_ k: ModKind, _ s: Side) -> Mods {
        switch (k, s) {
        case (.control, .left): return .leftControl
        case (.control, .right): return .rightControl
        case (.control, .either): return [.leftControl, .rightControl]
        case (.option, .left): return .leftOption
        case (.option, .right): return .rightOption
        case (.option, .either): return [.leftOption, .rightOption]
        case (.shift, .left): return .leftShift
        case (.shift, .right): return .rightShift
        case (.shift, .either): return [.leftShift, .rightShift]
        case (.command, .left): return .leftCommand
        case (.command, .right): return .rightCommand
        case (.command, .either): return [.leftCommand, .rightCommand]
        case (.fn, _): return .fn
        }
    }
    public func has(_ k: ModKind) -> Bool { !intersection(Mods.bits(k, .either)).isEmpty }
    public func side(_ k: ModKind) -> Side? {
        if k == .fn { return contains(.fn) ? .either : nil }
        let l = contains(Mods.bits(k, .left)), r = contains(Mods.bits(k, .right))
        if l && r { return .either }   // both held: shown as either
        return l ? .left : (r ? .right : nil)
    }
    /// The kinds held, ignoring sides and Caps Lock.
    public var kinds: Set<ModKind> { Set(ModKind.allCases.filter { has($0) }) }

    // CGEventFlags bits (generic and device-dependent). Kept here so the core can read raw flags in tests.
    public static let cgShift: UInt64 = 0x20000, cgControl: UInt64 = 0x40000, cgOption: UInt64 = 0x80000
    public static let cgCommand: UInt64 = 0x100000, cgFn: UInt64 = 0x800000, cgCaps: UInt64 = 0x10000
    static let dLCtl: UInt64 = 0x1, dLShift: UInt64 = 0x2, dRShift: UInt64 = 0x4, dLCmd: UInt64 = 0x8
    static let dRCmd: UInt64 = 0x10, dLAlt: UInt64 = 0x20, dRAlt: UInt64 = 0x40, dRCtl: UInt64 = 0x2000

    /// Reads raw event flags. When only the generic bit is set (some synthetic events), the left side is assumed.
    public init(cgFlags f: UInt64) {
        var m = Mods()
        func pair(_ generic: UInt64, _ l: UInt64, _ r: UInt64, _ ml: Mods, _ mr: Mods) {
            guard f & generic != 0 else { return }
            if f & l != 0 { m.insert(ml) }
            if f & r != 0 { m.insert(mr) }
            if f & (l | r) == 0 { m.insert(ml) }
        }
        pair(Mods.cgControl, Mods.dLCtl, Mods.dRCtl, .leftControl, .rightControl)
        pair(Mods.cgOption, Mods.dLAlt, Mods.dRAlt, .leftOption, .rightOption)
        pair(Mods.cgShift, Mods.dLShift, Mods.dRShift, .leftShift, .rightShift)
        pair(Mods.cgCommand, Mods.dLCmd, Mods.dRCmd, .leftCommand, .rightCommand)
        if f & Mods.cgFn != 0 { m.insert(.fn) }
        if f & Mods.cgCaps != 0 { m.insert(.capsLock) }
        self = m
    }

    /// Raw event flags for these modifiers (generic and device bits), for posting events.
    public var cgFlags: UInt64 {
        var f: UInt64 = 0
        if contains(.leftControl) { f |= Mods.cgControl | Mods.dLCtl }
        if contains(.rightControl) { f |= Mods.cgControl | Mods.dRCtl }
        if contains(.leftOption) { f |= Mods.cgOption | Mods.dLAlt }
        if contains(.rightOption) { f |= Mods.cgOption | Mods.dRAlt }
        if contains(.leftShift) { f |= Mods.cgShift | Mods.dLShift }
        if contains(.rightShift) { f |= Mods.cgShift | Mods.dRShift }
        if contains(.leftCommand) { f |= Mods.cgCommand | Mods.dLCmd }
        if contains(.rightCommand) { f |= Mods.cgCommand | Mods.dRCmd }
        if contains(.fn) { f |= Mods.cgFn }
        if contains(.capsLock) { f |= Mods.cgCaps }
        return f
    }

    /// "Either side" bits become the left key, for posting.
    public var concrete: Mods {
        var out: Mods = contains(.fn) ? [.fn] : []
        for k in ModKind.allCases where k != .fn && has(k) {
            out.formUnion(side(k) == .right ? Mods.bits(k, .right) : Mods.bits(k, .left))
        }
        return out
    }

    /// The held modifiers other than the kinds `used` asks for (any side), without Caps Lock: what a shortcut
    /// remap carries through to its output (H-A2.17).
    public func extra(beyond used: Mods) -> Mods {
        var out = subtracting(.capsLock)
        for k in used.kinds { out.subtract(Mods.bits(k, .either)) }
        return out
    }

    /// "⌃⌥⇧⌘" in menu order; with `sided`, right-side modifiers get a small "R" prefix (e.g. "R⌘").
    public func glyphs(sided: Bool = false, hyper: Bool = true) -> String {
        if hyper && kinds.isSuperset(of: [.control, .option, .shift, .command]) && !sided {
            return (contains(.fn) ? "fn" : "") + "✦"
        }
        var s = ""
        for k in ModKind.displayOrder where has(k) {
            if sided, let sd = side(k), sd == .right { s += "R" }
            s += k.glyph
        }
        return s
    }
}

// MARK: - Keys

/// A media or special key that macOS reports as a "system defined" event rather than a key code (H-A1.16).
public enum MediaKey: Int, Codable, CaseIterable, Sendable {
    case volumeUp = 0, volumeDown = 1, brightnessUp = 2, brightnessDown = 3, capsLock = 4, help = 5, power = 6
    case mute = 7, numLock = 10, eject = 14, mirror = 15, play = 16, next = 17, previous = 18, fast = 19, rewind = 20
    case illuminationUp = 21, illuminationDown = 22, illuminationToggle = 23

    public var name: String {
        switch self {
        case .volumeUp: return "Volume Up"
        case .volumeDown: return "Volume Down"
        case .brightnessUp: return "Brightness Up"
        case .brightnessDown: return "Brightness Down"
        case .capsLock: return "Caps Lock"
        case .help: return "Help"
        case .power: return "Power"
        case .mute: return "Mute"
        case .numLock: return "Num Lock"
        case .eject: return "Eject"
        case .mirror: return "Display Mirroring"
        case .play: return "Play/Pause"
        case .next: return "Next Track"
        case .previous: return "Previous Track"
        case .fast: return "Fast Forward"
        case .rewind: return "Rewind"
        case .illuminationUp: return "Keyboard Brightness Up"
        case .illuminationDown: return "Keyboard Brightness Down"
        case .illuminationToggle: return "Keyboard Light On/Off"
        }
    }
    public var glyph: String {
        switch self {
        case .volumeUp: return "🔊"
        case .volumeDown: return "🔉"
        case .mute: return "🔇"
        case .brightnessUp: return "🔆"
        case .brightnessDown: return "🔅"
        case .play: return "⏯"
        case .next: return "⏭"
        case .previous: return "⏮"
        case .fast: return "⏩"
        case .rewind: return "⏪"
        case .eject: return "⏏"
        default: return name
        }
    }
}

/// A key: a macOS virtual key code, a media key, or a mouse button (M9).
public enum KeyID: Hashable, Codable, Sendable {
    case code(UInt16)
    case media(MediaKey)
    case mouse(Int)

    public var code: UInt16? { if case .code(let c) = self { return c }; return nil }
    public var isModifier: Bool { code.map { KeyCodes.modifierKind[$0] != nil } ?? false }
    public var name: String {
        switch self {
        case .code(let c): return KeyCodes.name(c)
        case .media(let m): return m.name
        case .mouse(let b): return b == 0 ? "Left Click" : b == 1 ? "Right Click" : b == 2 ? "Middle Click" : "Mouse Button \(b + 1)"
        }
    }
    /// Short symbol for shortcut displays (⌫, ↩, F5, A…).
    public var glyph: String {
        switch self {
        case .code(let c): return KeyCodes.glyph(c)
        case .media(let m): return m.glyph
        case .mouse(let b): return "🖱\(b + 1)"
        }
    }
}

/// Key code tables: names, glyphs, modifier keys and HID usages (for system-level remaps via hidutil, Apple TN2450).
public enum KeyCodes {
    public static let leftCommand: UInt16 = 55, rightCommand: UInt16 = 54, leftShift: UInt16 = 56, rightShift: UInt16 = 60
    public static let leftOption: UInt16 = 58, rightOption: UInt16 = 61, leftControl: UInt16 = 59, rightControl: UInt16 = 62
    public static let fn: UInt16 = 63, capsLock: UInt16 = 57, escape: UInt16 = 53, space: UInt16 = 49, f18: UInt16 = 79
    public static let returnKey: UInt16 = 36, tab: UInt16 = 48, delete: UInt16 = 51

    /// Modifier key codes and the side-specific bit each one sets.
    public static let modifierKind: [UInt16: (ModKind, Mods)] = [
        leftCommand: (.command, .leftCommand), rightCommand: (.command, .rightCommand),
        leftShift: (.shift, .leftShift), rightShift: (.shift, .rightShift),
        leftOption: (.option, .leftOption), rightOption: (.option, .rightOption),
        leftControl: (.control, .leftControl), rightControl: (.control, .rightControl),
        fn: (.fn, .fn),
    ]

    /// (code, name, glyph, HID usage on page 7, or nil). Names follow the US layout; the app shows the character of the
    /// current layout where it differs (H-A1.15, H-A1.17).
    static let table: [(UInt16, String, String, UInt32?)] = [
        (0, "A", "A", 0x04), (11, "B", "B", 0x05), (8, "C", "C", 0x06), (2, "D", "D", 0x07), (14, "E", "E", 0x08),
        (3, "F", "F", 0x09), (5, "G", "G", 0x0A), (4, "H", "H", 0x0B), (34, "I", "I", 0x0C), (38, "J", "J", 0x0D),
        (40, "K", "K", 0x0E), (37, "L", "L", 0x0F), (46, "M", "M", 0x10), (45, "N", "N", 0x11), (31, "O", "O", 0x12),
        (35, "P", "P", 0x13), (12, "Q", "Q", 0x14), (15, "R", "R", 0x15), (1, "S", "S", 0x16), (17, "T", "T", 0x17),
        (32, "U", "U", 0x18), (9, "V", "V", 0x19), (13, "W", "W", 0x1A), (7, "X", "X", 0x1B), (16, "Y", "Y", 0x1C),
        (6, "Z", "Z", 0x1D),
        (18, "1", "1", 0x1E), (19, "2", "2", 0x1F), (20, "3", "3", 0x20), (21, "4", "4", 0x21), (23, "5", "5", 0x22),
        (22, "6", "6", 0x23), (26, "7", "7", 0x24), (28, "8", "8", 0x25), (25, "9", "9", 0x26), (29, "0", "0", 0x27),
        (36, "Return", "↩", 0x28), (53, "Escape", "⎋", 0x29), (51, "Delete", "⌫", 0x2A), (48, "Tab", "⇥", 0x2B),
        (49, "Space", "Space", 0x2C), (27, "Minus", "-", 0x2D), (24, "Equals", "=", 0x2E), (33, "Left Bracket", "[", 0x2F),
        (30, "Right Bracket", "]", 0x30), (42, "Backslash", "\\", 0x31), (41, "Semicolon", ";", 0x33),
        (39, "Quote", "'", 0x34), (50, "Grave Accent", "`", 0x35), (43, "Comma", ",", 0x36), (47, "Period", ".", 0x37),
        (44, "Slash", "/", 0x38), (57, "Caps Lock", "⇪", 0x39),
        (122, "F1", "F1", 0x3A), (120, "F2", "F2", 0x3B), (99, "F3", "F3", 0x3C), (118, "F4", "F4", 0x3D),
        (96, "F5", "F5", 0x3E), (97, "F6", "F6", 0x3F), (98, "F7", "F7", 0x40), (100, "F8", "F8", 0x41),
        (101, "F9", "F9", 0x42), (109, "F10", "F10", 0x43), (103, "F11", "F11", 0x44), (111, "F12", "F12", 0x45),
        (105, "F13", "F13", 0x68), (107, "F14", "F14", 0x69), (113, "F15", "F15", 0x6A), (106, "F16", "F16", 0x6B),
        (64, "F17", "F17", 0x6C), (79, "F18", "F18", 0x6D), (80, "F19", "F19", 0x6E), (90, "F20", "F20", 0x6F),
        (114, "Help", "Help", 0x75), (115, "Home", "↖", 0x4A), (116, "Page Up", "⇞", 0x4B),
        (117, "Forward Delete", "⌦", 0x4C), (119, "End", "↘", 0x4D), (121, "Page Down", "⇟", 0x4E),
        (124, "Right Arrow", "→", 0x4F), (123, "Left Arrow", "←", 0x50), (125, "Down Arrow", "↓", 0x51),
        (126, "Up Arrow", "↑", 0x52),
        (71, "Keypad Clear", "⌧", 0x53), (75, "Keypad Divide", "⌧/", 0x54), (67, "Keypad Multiply", "⌧*", 0x55),
        (78, "Keypad Minus", "⌧-", 0x56), (69, "Keypad Plus", "⌧+", 0x57), (76, "Keypad Enter", "⌤", 0x58),
        (83, "Keypad 1", "⌧1", 0x59), (84, "Keypad 2", "⌧2", 0x5A), (85, "Keypad 3", "⌧3", 0x5B),
        (86, "Keypad 4", "⌧4", 0x5C), (87, "Keypad 5", "⌧5", 0x5D), (88, "Keypad 6", "⌧6", 0x5E),
        (89, "Keypad 7", "⌧7", 0x5F), (91, "Keypad 8", "⌧8", 0x60), (92, "Keypad 9", "⌧9", 0x61),
        (82, "Keypad 0", "⌧0", 0x62), (65, "Keypad Decimal", "⌧.", 0x63), (81, "Keypad Equals", "⌧=", 0x67),
        (10, "Section (ISO)", "§", 0x64), (110, "Menu (PC)", "☰", 0x65),
        (93, "Yen (JIS)", "¥", 0x89), (94, "Underscore (JIS)", "_", 0x87), (95, "Keypad Comma (JIS)", "⌧,", 0x85),
        (102, "Eisu (JIS)", "英数", 0x91), (104, "Kana (JIS)", "かな", 0x90),
        (72, "Volume Up (key)", "🔊", 0x80), (73, "Volume Down (key)", "🔉", 0x81), (74, "Mute (key)", "🔇", 0x7F),
        (59, "Left Control", "⌃", 0xE0), (56, "Left Shift", "⇧", 0xE1), (58, "Left Option", "⌥", 0xE2),
        (55, "Left Command", "⌘", 0xE3), (62, "Right Control", "R⌃", 0xE4), (60, "Right Shift", "R⇧", 0xE5),
        (61, "Right Option", "R⌥", 0xE6), (54, "Right Command", "R⌘", 0xE7), (63, "fn", "fn", nil),
    ]
    static let byCode: [UInt16: (String, String, UInt32?)] = {
        var d: [UInt16: (String, String, UInt32?)] = [:]
        for (c, n, g, u) in table { d[c] = (n, g, u) }
        return d
    }()
    public static var allCodes: [UInt16] { table.map(\.0) }
    public static func name(_ c: UInt16) -> String { byCode[c]?.0 ?? "Key \(c)" }
    public static func glyph(_ c: UInt16) -> String { byCode[c]?.1 ?? "#\(c)" }

    /// The HID usage hidutil uses for this key (0x7000000xx), or the Apple vendor usage for fn.
    public static func hidUsage(_ c: UInt16) -> UInt64? {
        if c == fn { return 0xFF0000_0003 }
        return byCode[c]?.2.map { 0x7_0000_0000 | UInt64($0) }
    }
    public static func code(forHIDUsage u: UInt64) -> UInt16? {
        if u == 0xFF0000_0003 { return fn }
        guard u >> 32 == 7 else { return nil }
        let low = UInt32(u & 0xFFFF_FFFF)
        return table.first { $0.3 == low }?.0
    }
    public static func code(named n: String) -> UInt16? {
        let l = n.lowercased()
        return table.first { $0.1.lowercased() == l || $0.2.lowercased() == l }?.0
    }

    /// Keys that macOS shortcuts automatically carry fn on (F-keys, arrows, Home/End, Page Up/Down, Forward Delete,
    /// Help): fn is ignored when matching these unless a trigger asks for it (H-A1.14).
    public static let fnImplied: Set<UInt16> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113,
                                               106, 64, 79, 80, 90, 114, 115, 116, 117, 119, 121, 123, 124, 125, 126]
}
