import Foundation

// MARK: - Advanced triggers (M4)

/// How a leader or sequence treats the keys typed while it waits (H-A1.36).
public enum SequenceInput: String, Codable, CaseIterable, Sendable {
    case hidden, typeOutOnFail, visibleErase
    public var label: String {
        switch self {
        case .hidden: return "Hidden (keys swallowed)"
        case .typeOutOnFail: return "Hidden, typed out if no match"
        case .visibleErase: return "Visible, erased on a match"
        }
    }
}

/// Shortcuts pressed in turn: ⌃A then S; a leader key then letters (H-A1.33–H-A1.36).
public struct KeySequence: Codable, Hashable, Sendable {
    public var steps: [Combo]
    /// The steps after the first may come in any order (H-A1.36).
    public var anyOrder = false
    /// 0 = the global sequence timeout.
    public var timeoutMs = 0
    public var input: SequenceInput = .hidden
    public init(_ steps: [Combo]) { self.steps = steps }
    public var display: String { steps.map(\.display).joined(separator: ", ") }
    /// A leader sequence starts with a plain key, which is sent as itself when nothing matches.
    public var isLeader: Bool { steps.first.map { $0.mods.subtracting(.capsLock).isEmpty } ?? false }
}

/// Order rule for keys pressed together (H-A1.40).
public enum ChordOrder: String, Codable, CaseIterable, Sendable {
    case any, strict, strictReverse
    public var label: String { self == .any ? "Any order" : self == .strict ? "In the order listed" : "In reverse order" }
}

/// Two or more keys pressed together within a threshold (H-A1.40).
public struct KeyChord: Codable, Hashable, Sendable {
    public var keys: [KeyID]
    /// 0 = the global threshold (50 ms).
    public var thresholdMs = 0
    public var order: ChordOrder = .any
    /// Fire when all keys are released instead of when they are all down.
    public var onRelease = false
    public init(_ keys: [KeyID]) { self.keys = keys }
    public var display: String { keys.map(\.glyph).joined(separator: "+") }
}

/// Hold one or two keys, press another: Space + J (H-A1.41, H-A3.13). A held key keeps its own job on a tap.
public struct HeldCombo: Codable, Hashable, Sendable {
    public var held: [KeyID]
    public var key: Combo
    public init(held: [KeyID], key: Combo) { self.held = held; self.key = key }
    public var display: String { (held.map(\.glyph) + [key.display]).joined(separator: "+") }
}

/// A typed string fires the item; the keys still reach the app (H-A1.37, H-A1.39).
public struct TypedSequence: Codable, Hashable, Sendable {
    public var text: String
    /// Delete what was typed once it is recognised.
    public var deleteTyped = false
    /// Press ⌘Z once it is recognised.
    public var undo = false
    /// Longest pause between keys, 0 = no limit ("reset delay").
    public var maxGapMs = 0
    /// Shortest pause before the first key, 0 = none (so "fd" inside a word doesn't count).
    public var pauseBeforeMs = 0
    public init(_ text: String) { self.text = text }
    public var display: String { "“\(text)”" }
}

// MARK: - Modes and layers

public enum ModeChange: String, Codable, CaseIterable, Sendable {
    case on, off, toggle, oneShot
    public var label: String {
        switch self {
        case .on: return "Turn on"
        case .off: return "Turn off"
        case .toggle: return "Toggle"
        case .oneShot: return "For the next hotkey only"
        }
    }
}

/// A group can be a mode (a layer): its hotkeys and remaps only work while it is on (H-A1.43, H-A3.14, H-A10.4).
public struct ModeSettings: Codable, Hashable, Sendable {
    public enum Activation: String, Codable, CaseIterable, Sendable {
        case always, switched, oneShot, palette
        public var label: String {
            switch self {
            case .always: return "Always on (a normal group)"
            case .switched: return "A mode, switched on and off"
            case .oneShot: return "A mode for one hotkey, then off"
            case .palette: return "A palette of its hotkeys, for one pick"
            }
        }
        /// Switching it on arms it for one hotkey.
        public var forOneHotkey: Bool { self == .oneShot || self == .palette }
    }
    public var activation: Activation = .always
    /// Keys not used in the mode do nothing while it is on (H-A1.43, H-A1.88).
    public var captureAll = false
    /// Leaves the mode (when the mode doesn't use it itself).
    public var exitKey: Combo? = Combo(code: 53)
    public var showHUD = true
    /// Shown in the menu bar while on (H-A9.48).
    public var indicator = true
    /// Leaves by itself after this many seconds, 0 = never.
    public var timeoutSeconds = 0
    public init() {}
    public var isMode: Bool { activation != .always }
}

// MARK: - Key rules (tap-hold, tap dance, one-shot, simultaneous, caps word)

/// What a held key becomes (H-A3.1, H-A3.8, H-A3.14).
public enum HoldOutput: Codable, Hashable, Sendable {
    case modifiers(Mods)
    case hyper
    case layer(UUID)
    case target(RemapTarget)
}

/// How a held key decides between its tap and its hold (H-A3.5).
public enum TapHoldDecision: String, Codable, CaseIterable, Sendable {
    case holdOnOtherKey, permissive, timeout, oppositeHand
    public var label: String {
        switch self {
        case .holdOnOtherKey: return "Hold as soon as another key is pressed"
        case .permissive: return "Hold when another key is pressed and released"
        case .timeout: return "Hold only after the hold time"
        case .oppositeHand: return "Hold only for keys on the other hand"
        }
    }
}

public struct TapHold: Codable, Hashable, Sendable {
    public var tap: RemapTarget
    public var hold: HoldOutput
    /// Sent once when another key is pressed while held (H-A3.3).
    public var otherKey: RemapTarget?
    /// Sent when held past the hold time and released with nothing else pressed (H-A3.6, H-A1.32).
    public var holdAlone: RemapTarget?
    /// Held longer than this = hold; 0 = the global default ("hold after", 200 ms).
    public var holdMs = 0
    /// nil = the global choice (permissive or hold on another key).
    public var decision: TapHoldDecision?
    /// Released alone after longer than this = no tap (0 = the global tap-alone timeout, -1 = no limit) (H-A3.2, H-A3.4).
    public var tapTimeoutMs = 0
    /// Tap, then press again within this = the tap key held, so it repeats (H-A3.4); 0 = off.
    public var repressMs = 0
    /// Pressed within this after the previous key = plain key (typing streak, H-A3.9); -1 = the global value.
    public var idleMs = -1
    /// Other keys that force the tap at once (H-A3.5).
    public var tapKeys: [KeyID] = []
    /// Keys of the same roll group stay plain while another of the group is held (H-A3.10); 0 = none.
    public var rollGroup = 0
    /// A held modifier is only sent with another key (H-A3.26).
    public var lazy = false
    /// Held past the hold time and released alone = toggle the real Caps Lock (H-A3.6, H-A1.32).
    public var capsLockOnLongHold = false
    public init(tap: RemapTarget, hold: HoldOutput) { self.tap = tap; self.hold = hold }
}

/// 1, 2, 3… taps of one key give different outputs (H-A3.7).
public struct TapDance: Codable, Hashable, Sendable {
    public var steps: [RemapTarget]
    /// The wait after each tap; 0 = the system's double-click time.
    public var timeoutMs = 0
    /// Each step is sent as the taps arrive.
    public var eager = false
    public init(_ steps: [RemapTarget]) { self.steps = steps }
}

/// A key or modifier that applies to the next key only (H-A3.20, H-A3.21).
public struct OneShot: Codable, Hashable, Sendable {
    public var output: HoldOutput
    /// 0 = the global one-shot timeout.
    public var timeoutMs = 0
    /// Holding the key doesn't act as the modifier.
    public var holdingDisabled = false
    public init(_ output: HoldOutput) { self.output = output }
}

/// Keys pressed together give an output (H-A1.40, rule form).
public struct SimultaneousRule: Codable, Hashable, Sendable {
    public var chord: KeyChord
    public var output: RemapTarget
    public init(_ chord: KeyChord, _ output: RemapTarget) { self.chord = chord; self.output = output }
}

public enum KeyRuleKind: Codable, Hashable, Sendable {
    case tapHold(TapHold)
    case tapDance(TapDance)
    case oneShot(OneShot)
    case simultaneous(SimultaneousRule)
    /// The key turns caps-word on and off (H-A3.23).
    case capsWord

    public var label: String {
        switch self {
        case .tapHold: return "Tap / hold"
        case .tapDance: return "Tap dance"
        case .oneShot: return "One-shot"
        case .simultaneous: return "Keys together"
        case .capsWord: return "Caps word"
        }
    }
}

/// One advanced key rule (H-A10.44: a rules list with its own JSON form).
public struct KeyRule: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var enabled = true
    public var name = ""
    /// The key it works on (simultaneous rules use their chord's keys instead).
    public var key: KeyID
    public var kind: KeyRuleKind
    public var apps = AppScope()
    /// Only while this mode/layer is on; nil = always.
    public var layer: UUID?
    public var note = ""
    public var origin: String?
    public init(_ key: KeyID, _ kind: KeyRuleKind) { self.key = key; self.kind = kind }

    public var summary: String {
        let k = key.name
        switch kind {
        case .tapHold(let t): return "\(k): tap → \(t.tap.label), hold → \(t.hold.label)"
        case .tapDance(let d): return "\(k): " + d.steps.enumerated().map { "×\($0.offset + 1) \($0.element.label)" }.joined(separator: ", ")
        case .oneShot(let o): return "\(k): one-shot \(o.output.label)"
        case .simultaneous(let s): return "\(s.chord.display) → \(s.output.label)"
        case .capsWord: return "\(k): caps word on/off"
        }
    }
}

extension HoldOutput {
    public var label: String {
        switch self {
        case .modifiers(let m): return m.glyphs()
        case .hyper: return "Hyper"
        case .layer: return "a layer"
        case .target(let t): return t.label
        }
    }
}

/// Whenever a shortcut would be output (by a key, a remap or an action), output another (H-A2.22).
public struct OutputOverride: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var enabled = true
    public var from: Combo
    public var to: Combo
    public var apps = AppScope()
    public init(from: Combo, to: Combo) { self.from = from; self.to = to }
}

/// A key with its own chatter time (H-A3.34).
public struct KeyTime: Codable, Hashable, Sendable {
    public var key: UInt16
    public var ms: Int
    public init(_ key: UInt16, _ ms: Int) { self.key = key; self.ms = ms }
}

/// Timing defaults and switches for advanced keys (H-A3.32 and friends); every rule can override its own.
public struct AdvancedKeySettings: Codable, Hashable, Sendable {
    public var holdMs = 200
    public var tapTimeoutMs = 1000
    public var simultaneousMs = 50
    public var sequenceTimeoutMs = 1000
    /// Plain key while typing within this after the previous key (home-row mods), 0 = off.
    public var typingIdleMs = 150
    /// "Modifier right away when another key is tapped while held" (permissive hold), else hold on any other key.
    public var permissiveHold = true
    public var oneShotTimeoutMs = 3000
    public var capsWordTimeoutMs = 5000
    /// Keys shifted in caps word besides letters (Minus → underscore).
    public var capsWordShifted: [UInt16] = [27]
    /// Keys that don't end caps word (digits, Delete, Forward Delete).
    public var capsWordContinue: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25, 29, 51, 117]
    /// Ignore a repeat press of the same key within this (chatter filter), 0 = off.
    public var chatterMs = 0
    public var chatterKeys: [KeyTime] = []
    /// A key counts only once held this long (Slow Keys), 0 = off.
    public var slowKeysMs = 0
    public var slowKeysSound = false
    /// Modifiers pressed one after another still trigger hotkeys within this (Sticky Keys habit), 0 = off.
    public var sequentialModifiersMs = 0
    /// Show the possible next keys while a sequence is in progress (H-A9.49).
    public var sequenceHints = true
    /// A small window shows modes, one-shot modifiers and caps word while on (H-A11.36).
    public var statePanel = true
    public var statePanelPosition: Settings.HUDPosition = .topRight
    public var statePanelFontSize = 13
    /// The mode HUD appears near the pointer instead of the usual place (H-A9.48).
    public var modeHUDAtPointer = false
    /// Write each tap/hold decision and layer change to the log (H-A3.12, H-A9.46).
    public var logDecisions = false
    public init() {}
}

// MARK: - Remap options and conditions

/// Per-remap output options (H-A2.21, H-A3.26, H-A3.28, H-A3.30).
public struct RemapOptions: Codable, Hashable, Sendable {
    public enum Repeat: String, Codable, CaseIterable, Sendable {
        case normal, once, noRepeat
        public var label: String {
            switch self {
            case .normal: return "Repeats while held"
            case .once: return "Once (pressed and released at once)"
            case .noRepeat: return "Held, but doesn't repeat"
            }
        }
    }
    public var repeatMode: Repeat = .normal
    /// Send the output with the held modifiers released first (⌃A → plain “b”) (H-A2.21).
    public var plainOutput = false
    /// A key remapped to a modifier is only sent with another key (H-A3.26).
    public var lazy = false
    public init() {}
    public var isDefault: Bool { self == RemapOptions() }
}

/// When a remap applies: keys held or not held, a key pressed just before, a virtual key (H-A3.17).
public struct RemapCondition: Codable, Hashable, Sendable {
    public var held: [KeyID] = []
    public var notHeld: [KeyID] = []
    /// Only right after this key (within `withinMs`).
    public var after: KeyID?
    public var withinMs = 300
    public var virtualKeys: [String] = []
    public init() {}
    public var isEmpty: Bool { held.isEmpty && notHeld.isEmpty && after == nil && virtualKeys.isEmpty }
    public var label: String {
        var parts: [String] = []
        if !held.isEmpty { parts.append("while " + held.map(\.glyph).joined(separator: "+") + " held") }
        if !notHeld.isEmpty { parts.append("unless " + notHeld.map(\.glyph).joined(separator: "+") + " held") }
        if let a = after { parts.append("right after \(a.glyph)") }
        if !virtualKeys.isEmpty { parts.append("while “" + virtualKeys.joined(separator: "”, “") + "” is down") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Virtual keys

/// A key that exists only in our app, pressed and released by actions; it can hold a mode on and be a condition (H-A3.18).
public struct VirtualKey: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    /// A mode that is on while the virtual key is down.
    public var mode: UUID?
    public init(name: String) { self.name = name }
}

public enum VirtualKeyChange: String, Codable, CaseIterable, Sendable {
    case press, release, tap, toggle
    public var label: String { self == .press ? "Press" : self == .release ? "Release" : self == .tap ? "Tap" : "Toggle" }
}

/// Repeat the last typed key or the last action (H-A1.28).
public enum RepeatWhat: String, Codable, CaseIterable, Sendable {
    case key, action
    public var label: String { self == .key ? "The last key typed" : "The last action" }
}

/// Keys with timing, cancellable, optionally repeated while held (H-A5.51).
public struct KeyMacro: Codable, Hashable, Sendable {
    public struct Step: Codable, Hashable, Sendable {
        public var combo: Combo
        public var delayMs: Int
        public init(_ c: Combo, delayMs: Int = 50) { combo = c; self.delayMs = delayMs }
    }
    public var steps: [Step]
    public var cancelOnRelease = false
    public var cancelOnOtherKey = false
    public var repeatWhileHeld = false
    public init(_ steps: [Step]) { self.steps = steps }
}

// MARK: - Presets

public enum AdvancedPresets {
    /// Home-row mods: letters type on a tap and act as modifiers while held (H-A3.8).
    public enum HomeRowOrder: String, CaseIterable, Sendable {
        case cags, gacs, scag
        public var label: String { self == .cags ? "⌃ ⌥ ⌘ ⇧ (A S D F)" : self == .gacs ? "⌘ ⌥ ⌃ ⇧ (A S D F)" : "⇧ ⌃ ⌥ ⌘ (A S D F)" }
        var kinds: [ModKind] {
            switch self {
            case .cags: return [.control, .option, .command, .shift]
            case .gacs: return [.command, .option, .control, .shift]
            case .scag: return [.shift, .control, .option, .command]
            }
        }
    }

    public static func homeRowMods(_ order: HomeRowOrder) -> [KeyRule] {
        let left: [UInt16] = [0, 1, 2, 3], right: [UInt16] = [41, 37, 40, 38]   // A S D F, ; L K J
        var out: [KeyRule] = []
        for (i, kind) in order.kinds.enumerated() {
            for (codes, side, group) in [(left, Side.left, 1), (right, Side.right, 2)] {
                var th = TapHold(tap: .key(HIDKey(code: codes[i])!), hold: .modifiers(Mods.bits(kind, side)))
                th.decision = .permissive
                th.rollGroup = group
                var r = KeyRule(.code(codes[i]), .tapHold(th))
                r.name = "\(KeyCodes.name(codes[i])) → \(kind.name)"
                r.origin = "Home-row mods"
                out.append(r)
            }
        }
        return out
    }

    /// Caps Lock: Escape on a tap, Control (or Hyper) while held; a long hold alone still toggles Caps Lock (H-A3.6).
    public static func capsTapHold(hyper: Bool) -> KeyRule {
        var th = TapHold(tap: .key(.escape), hold: hyper ? .hyper : .modifiers([.leftControl]))
        th.decision = .holdOnOtherKey
        var r = KeyRule(.code(KeyCodes.capsLock), .tapHold(th))
        r.name = hyper ? "Caps Lock: Escape / Hyper" : "Caps Lock: Escape / Control"
        r.origin = "Caps Lock"
        return r
    }

    /// A layer turned on while Space is held, with arrows and navigation on the right hand (SpaceFN, H-A3.14).
    public static func spaceFN(layer: UUID) -> (KeyRule, [Remap]) {
        var th = TapHold(tap: .key(HIDKey(code: KeyCodes.space)!), hold: .layer(layer))
        th.decision = .holdOnOtherKey
        var rule = KeyRule(.code(KeyCodes.space), .tapHold(th))
        rule.name = "Space: tap types, hold = SpaceFN layer"
        rule.origin = "SpaceFN"
        let pairs: [(UInt16, UInt16)] = [(34, 126), (38, 123), (40, 125), (37, 124), (32, 115), (31, 119), (35, 116), (41, 121), (51, 117)]
        let remaps = pairs.map { from, to -> Remap in
            var r = Remap.key(HIDKey(code: from)!, HIDKey(code: to)!)
            r.layer = layer
            r.origin = "SpaceFN"
            return r
        }
        return (rule, remaps)
    }

    /// Caps Lock held = Vim arrows on H J K L (H-A3.14).
    public static func viArrows(layer: UUID) -> (KeyRule, [Remap]) {
        var th = TapHold(tap: .key(.escape), hold: .layer(layer))
        th.decision = .holdOnOtherKey
        var rule = KeyRule(.code(KeyCodes.capsLock), .tapHold(th))
        rule.name = "Caps Lock: tap = Escape, hold = Vim arrows"
        rule.origin = "Vim arrows"
        let pairs: [(UInt16, UInt16)] = [(4, 123), (38, 125), (40, 126), (37, 124)]
        let remaps = pairs.map { from, to -> Remap in
            var r = Remap.key(HIDKey(code: from)!, HIDKey(code: to)!)
            r.layer = layer
            r.origin = "Vim arrows"
            return r
        }
        return (rule, remaps)
    }
}

// MARK: - Hands (for the opposite-hand rule)

public enum Hands {
    static let left: Set<UInt16> = [50, 18, 19, 20, 21, 23, 12, 13, 14, 15, 17, 0, 1, 2, 3, 5, 6, 7, 8, 9, 11, 48, 57, 10]
    /// true = left hand, false = right hand, nil = neither (modifiers, Space, F-keys).
    public static func isLeft(_ k: KeyID) -> Bool? {
        guard let c = k.code, KeyCodes.modifierKind[c] == nil, c != KeyCodes.space else { return nil }
        if left.contains(c) { return true }
        let right: Set<UInt16> = [22, 26, 28, 25, 29, 27, 24, 51, 16, 32, 34, 31, 35, 33, 30, 42, 4, 38, 40, 37, 41, 39, 36, 45, 46, 43, 47, 44]
        return right.contains(c) ? false : nil
    }
}

extension KeyCodes {
    /// A wildcard key for "any key" triggers and sequence steps (H-A1.18).
    public static let anyKey: UInt16 = 0xFFFF
    /// Keys that type something: letters, digits, symbols and Space (for tap-hold typing rules and long presses).
    public static func isTypingKey(_ k: KeyID) -> Bool {
        guard let c = k.code, let u = hidUsage(c), u >> 32 == 7 else { return false }
        let low = u & 0xFFFF
        return (0x04...0x38).contains(low) && low != 0x28 && low != 0x29 && low != 0x2A && low != 0x2B
    }
    public static func isLetter(_ k: KeyID) -> Bool {
        guard let c = k.code, let u = hidUsage(c), u >> 32 == 7 else { return false }
        return (0x04...0x1D).contains(u & 0xFFFF)
    }
}

extension Item {
    /// Whether an action needs to know when the trigger is released (H-A3.27, H-A5.51, H-A5.177).
    public var wantsRelease: Bool {
        actions.contains { s in
            switch s.action {
            case .pressKeys(let k): return k.phase == .whileHeld
            case .keyMacro(let m): return m.cancelOnRelease || m.repeatWhileHeld
            case .showHUD(_, let style): return style == .whileHeld
            case .pointer(let p): return p.wantsRelease
            default: return false
            }
        }
    }
}
