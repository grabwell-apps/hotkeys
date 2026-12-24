import Foundation

/// One keyboard event as the event tap sees it.
public struct KeyEvent: Sendable {
    public enum Kind: Sendable { case down, up, flags }
    /// Where it came from: the keyboard, our own actions, or other software (H-A1.46, H-A1.47).
    public enum Origin: Sendable { case hardware, ours, otherApp }
    public var kind: Kind
    public var key: KeyID
    public var flags: UInt64
    public var isRepeat: Bool
    public var time: TimeInterval
    public var origin: Origin
    /// The characters the key types in the current layout (for snippets, M8).
    public var chars: String?
    public init(_ kind: Kind, _ key: KeyID, flags: UInt64 = 0, isRepeat: Bool = false, time: TimeInterval, origin: Origin = .hardware, chars: String? = nil) {
        self.kind = kind; self.key = key; self.flags = flags; self.isRepeat = isRepeat; self.time = time; self.origin = origin; self.chars = chars
    }
    public var mods: Mods { Mods(cgFlags: flags) }
}

/// A key event the engine asks the app to post (marked as ours so it never triggers anything).
public struct Synth: Equatable, Sendable {
    public enum Kind: Sendable { case down, up }
    public var kind: Kind
    public var key: KeyID
    public var mods: Mods
    public init(_ kind: Kind, _ key: KeyID, _ mods: Mods) { self.kind = kind; self.key = key; self.mods = mods }
}

/// An item firing.
public struct Firing: Equatable, Sendable {
    public var item: UUID
    public var trigger: UUID
    /// The key that actually set it off (for "any key" triggers and the HUD).
    public var key: KeyID?
    /// Continuous gestures: where along the movement (M12); the item sees it as {var:TriggerValue}.
    public var value: Double?
    public init(item: UUID, trigger: UUID, key: KeyID?) { self.item = item; self.trigger = trigger; self.key = key }
}

public enum EngineCommand: Equatable, Sendable {
    case fire(Firing)
    /// Several items share the trigger: let the user choose (H-A1.55).
    case choose([Firing])
    case post([Synth])
    case emergencyStop
    case runaway(count: Int)
    case toggleHotkeys
    case openEditor
    // Advanced remaps (M3): what a remapped key turns into when it isn't simply another key.
    case typeText(String)
    case mouse(button: Int, down: Bool)
    case system(SystemCommand)
    case sendKeys(KeySend)
    case lockKey(LockKey, LockChange)
    // Advanced keys (M4).
    /// A mode or layer went on or off (H-A1.43, H-A9.48).
    case modeChanged(UUID, on: Bool)
    /// The trigger of an item that wants to know was released (H-A3.27, H-A5.51, H-A5.177).
    case released(Firing)
    /// A line for the log: tap/hold decisions, layer changes (H-A3.12, H-A9.46).
    case log(String)
    /// A click for Slow Keys (H-A3.35).
    case sound(String)
    /// Modes, one-shot modifiers, caps word or a sequence in progress changed: panels refresh (H-A9.49, H-A11.36).
    case stateChanged
    /// A snippet abbreviation, emoji shortcode or chorded word was typed (M8).
    case snippet(SnippetFire)
    /// Autoscroll, or scrolling from pointer moves (M9).
    case pointer(PointerCommand)
    /// A switcher opened, stepped, filtered or closed, a letter switch, or a key captured for window hints (M10).
    case switcher(SwitcherCommand)
    /// A tap felt on the trackpad (M12, H-A5.183).
    case haptic
}

public struct Decision: Equatable, Sendable {
    /// false = swallow the event.
    public var pass = true
    /// Post these instead of the original (the original is swallowed).
    public var replacement: [Synth]?
    public var commands: [EngineCommand] = []
    public init() {}
    static var passed: Decision { Decision() }
}

/// Timing values with the system's defaults already filled in (the app reads them from macOS).
public struct Timing: Equatable, Sendable {
    public var tapMax: TimeInterval = 0.5
    public var multiTapGap: TimeInterval = 0.5
    public var longPress: TimeInterval = 0.5
    public var repeatDelay: TimeInterval = 0.5
    public var repeatInterval: TimeInterval = 0.083
    public var modifierHold: TimeInterval = 0.4
    public init() {}

    /// Settings with 0 meaning "the system's value".
    public static func from(_ s: Settings, doubleClick: TimeInterval, keyRepeatDelay: TimeInterval, keyRepeatInterval: TimeInterval) -> Timing {
        var t = Timing()
        t.tapMax = s.tapMaxMs > 0 ? Double(s.tapMaxMs) / 1000 : doubleClick
        t.multiTapGap = s.multiTapGapMs > 0 ? Double(s.multiTapGapMs) / 1000 : doubleClick
        t.longPress = Double(max(s.longPressMs, 50)) / 1000
        t.repeatDelay = s.repeatDelayMs > 0 ? Double(s.repeatDelayMs) / 1000 : keyRepeatDelay
        t.repeatInterval = s.repeatIntervalMs > 0 ? Double(s.repeatIntervalMs) / 1000 : keyRepeatInterval
        t.modifierHold = Double(max(s.modifierHoldMs, 50)) / 1000
        return t
    }
}

/// The hotkey matcher: a state machine with no side effects. The app feeds it events and the time, posts what it
/// asks for, runs what fires, and calls `tick` at `nextDeadline`.
public final class Engine {
    struct Entry {
        var item: UUID
        var trigger: Trigger
        var options: ItemOptions
        /// The modes it works in; empty = not in a mode (always on).
        var modes: [UUID] = []
        var wantsRelease = false
    }

    // Configuration (set by `load`).
    var keyEntries: [KeyID: [Entry]] = [:]
    var modEntries: [(Entry, ModifierTrigger)] = []
    var toggleCombo: Combo?
    var openCombo: Combo?
    // Cheat sheet (M6): its shortcut, and the modifier held alone for a while.
    var cheatShortcut: Combo?
    var cheatHold: (mods: Mods, after: TimeInterval)?
    var cheatArmed: Mods?
    public internal(set) var cheatShown = false
    /// Groups that switch on for one hotkey only (M4 one-shot and M6 palette groups).
    var oneShotGroups: Set<UUID> = []
    var snipCfg = SnippetConfig()
    /// The app's say before a snippet fires: not in our own windows, password fields, or (emoji = true) apps with their
    /// own shortcodes (H-A7.21, H-A7.35).
    public var snippetAllowed: ((_ emoji: Bool) -> Bool)?
    var snip = SnippetState()
    var mouseCfg = MouseConfig()
    var mouse = MouseState()
    var touchCfg = TouchConfig()
    var touchRec = TouchRecognizer()
    var touchWaiting: [TouchDef]?
    /// The screens, for hot corners and edges (M9); the app keeps it current.
    public var mouseScreens = MouseScreens()
    /// The system's double-click speed in seconds (the app reads it).
    public var systemDoubleClick = 0.5
    var switcherCfg = SwitcherSettings()
    var sw = SwitcherState()
    public private(set) var timing = Timing()
    var hyper = HyperSettings()
    var hyperCode: UInt16?
    var runAll = false
    var runawayLimit = 40
    var emergencyEnabled = true

    /// Off: everything passes except the on/off shortcut (H-A1.64, H-A10.18).
    public var enabled = true
    /// While a recorder field has focus, keys reach it instead of firing (H-A1.4).
    public var recording = false
    /// Context filter (M5): whether an item may fire right now.
    public var isActive: ((UUID) -> Bool)?
    /// Reads the Mac's state for conditions (M5); nil = conditions are not checked.
    public var context: ContextReader?
    var ctx = ContextConfig()
    var ctxState = ContextState()
    /// The front app's bundle id, for per-app remaps (H-A2.43).
    public var frontApp: () -> String? = { nil }

    // Advanced remaps (event-tap part of M3).
    var keyRemaps: [KeyID: [Remap]] = [:]
    var comboRemaps: [KeyID: [Remap]] = [:]
    var seeOriginal = false
    var capsShiftKey: KeyID?
    /// What a held remapped key turned into, so its repeats and release match its press.
    enum Held {
        case rewrite(KeyID), key(KeyID, Mods), swallow, mouse(Int), modifier(UInt16, Mods)
        case lazyModifier(Mods), keys([KeyID], Mods, reverse: Bool)
    }
    /// Remapped keys whose hardware repeats are dropped (H-A3.30).
    var noRepeat: Set<KeyID> = []
    // Advanced keys (M4): configuration and state, used by EngineAdvanced.swift.
    var cfg = AdvancedConfig()
    var adv = AdvancedState()
    var held: [KeyID: Held] = [:]
    /// Modifiers held through "key acts as a modifier" remaps (H-A3.25).
    var extraMods = Mods()

    // State.
    struct Down {
        var time: TimeInterval
        var entries: [Entry]
        var swallowed: Bool
        var longReached = false
        var longFired = false
        var mods: Mods
        var replaced: Mods?
        /// A typing key with long-press items: typed on a short press, flushed when another key comes (H-A1.24).
        var typingSafe = false
    }
    var downs: [KeyID: Down] = [:]
    var physical: Set<UInt16> = []
    struct TapRun { var key: KeyID; var mods: Mods; var count: Int; var lastUp: TimeInterval }
    var tapRun: TapRun?
    var hyperDown = false, hyperUsed = false, hyperStart: TimeInterval = 0
    var modSession: (start: TimeInterval, peak: Mods, other: Bool)?
    var lastModTap: (mods: Mods, time: TimeInterval)?
    var prevMods = Mods()
    var fireTimes: [TimeInterval] = []

    enum Pending {
        case long(KeyID)
        case repeatFire(KeyID, Entry)
        case tapOnly(KeyID, Mods, Int, [Entry])
        case modHold(Mods)
        // M4
        case holdTimeout(KeyID)
        case chordTimeout
        case danceTimeout(KeyID)
        case slowAccept(KeyID)
        case seqTimeout
        case oneShotTimeout
        case capsWordTimeout
        case modeTimeout(UUID)
        case cheatHold(Mods)
        // M9
        case mouse(MousePending)
        // M12
        case touch(TouchPending)
    }
    var pending: [(at: TimeInterval, what: Pending)] = []
    public var nextDeadline: TimeInterval? { pending.map(\.at).min() }

    public init() {}

    // MARK: Loading

    /// `remaps`: the remaps in effect (nil = the document's). `characterKey` finds the key that types a character
    /// in the current layout, for combos that follow the layout (H-A1.15, H-A2.48).
    public func load(_ doc: Document, timing: Timing, remaps: [Remap]? = nil, characterKey: ((String) -> UInt16?)? = nil) {
        self.timing = timing
        keyEntries = [:]
        modEntries = []
        func resolve(_ c: Combo) -> Combo {
            guard let ch = c.character, !ch.isEmpty, let code = characterKey?(ch) else { return c }
            var out = c
            out.key = .code(code)
            return out
        }
        let groupsOn = Set(doc.groups.filter { $0.enabled && Engine.groupOnThisMac($0, context) }.map(\.id))
        let modeGroups = Set(doc.groups.filter { $0.enabled && $0.mode.isMode }.map(\.id))
        cfg = AdvancedConfig()
        for item in doc.items where item.enabled && groupsOn.contains(item.group) {
            let modes = modeGroups.contains(item.group) ? [item.group] + item.alsoIn.filter { modeGroups.contains($0) } : []
            cfg.names[item.id] = item.name
            for var t in item.triggers where t.enabled {
                if case .hotkey(let c) = t.kind { t.kind = .hotkey(resolve(c)) }
                let e = Entry(item: item.id, trigger: t, options: item.options, modes: modes, wantsRelease: item.wantsRelease)
                switch t.kind {
                case .hotkey(let c): keyEntries[c.key, default: []].append(e)
                case .modifierOnly(let m): modEntries.append((e, m))
                case .sequence(var q):
                    q.steps = q.steps.map(resolve)
                    if !q.steps.isEmpty { cfg.sequences.append((e, q)) }
                case .simultaneous(let c):
                    if c.keys.count >= 2 { cfg.chords.append(ChordDef(chord: c, output: nil, entry: e, apps: AppScope(), layer: nil)) }
                case .withHeld(var h):
                    h.key = resolve(h.key)
                    if !h.held.isEmpty { cfg.withHeld.append((e, h)) }
                case .typed(let ty):
                    let keys = Engine.typedKeys(ty.text, characterKey)
                    if !keys.isEmpty { cfg.typed.append(TypedDef(entry: e, typed: ty, keys: keys)) }
                case .condition, .event:
                    break   // watched by the app (M5, H-A4.81; M7)
                case .abbreviation:
                    break   // loadSnippets
                case .mouse, .screenEdge:
                    break   // loadMouse
                case .when:
                    break   // watched by the app (M11)
                case .touch:
                    break   // loadTouch
                }
            }
        }
        loadSnippets(doc, groupsOn: groupsOn, modeGroups: modeGroups)
        loadMouse(doc, groupsOn: groupsOn, modeGroups: modeGroups)
        loadTouch(doc, groupsOn: groupsOn, modeGroups: modeGroups)
        switcherCfg = doc.settings.switcher
        toggleCombo = doc.settings.toggleShortcut.map(resolve)
        openCombo = doc.settings.openShortcut.map(resolve)
        let cs = doc.settings.cheatSheet
        cheatShortcut = cs.shortcut.map(resolve)
        cheatHold = cs.activation == .hold ? (cs.holdMods, Double(max(cs.holdMs, 100)) / 1000) : nil
        oneShotGroups = Set(doc.groups.filter { $0.mode.activation.forOneHotkey }.map(\.id))
        // Remaps the event tap carries out: advanced ones, plus disabled keys as a back-up to the system mapping.
        keyRemaps = [:]; comboRemaps = [:]; capsShiftKey = nil
        let all = (remaps ?? doc.remaps).filter { $0.enabled && $0.keyboard == nil }
        for r in all {
            switch r.from {
            case .key(let k):
                guard let id = k.keyID, !k.isModifier else { continue }
                if r.isSimple, r.to != .disabled { continue }
                keyRemaps[id, default: []].append(r)
            case .shortcut(let c):
                let c = resolve(c)
                var r = r
                r.from = .shortcut(c)
                comboRemaps[c.key, default: []].append(r)
            }
        }
        seeOriginal = doc.settings.remap.hotkeysSeeOriginal
        if doc.settings.remap.shiftCapsLock, let caps = all.first(where: { $0.isSimple && $0.from == .key(.capsLock) }),
           case .key(let t) = caps.to {
            capsShiftKey = t.keyID
        }
        hyper = doc.settings.hyper
        // Caps Lock reaches us as F18: the app maps it at system level with hidutil (Caps Lock can't be held otherwise).
        hyperCode = hyper.source.viaF18 ? KeyCodes.f18 : hyper.source.keyCode
        runAll = doc.settings.runAllDuplicates
        runawayLimit = doc.settings.runawayPerSecond
        emergencyEnabled = doc.settings.emergencyStop
        enabled = doc.settings.hotkeysEnabled
        loadAdvanced(doc, remaps: all, modeGroups: modeGroups)
        loadContext(doc)
    }

    /// Forget all held keys and timers (sleep/wake, event tap restarted, keyboard unplugged: H-A11.78, H-A11.79).
    public func reset() {
        downs = [:]; physical = []; tapRun = nil; pending = []; held = [:]; extraMods = []; noRepeat = []
        resetAdvanced()
        sw.swallowUps = []
        hyperDown = false; hyperUsed = false; modSession = nil; lastModTap = nil; prevMods = []
        cheatArmed = nil
    }

    public var heldKeyCount: Int { physical.count }
    /// Whether anything needs the keyboard listener; with nothing set up we don't listen (H-A11.83).
    public var needsTap: Bool {
        !keyEntries.isEmpty || !modEntries.isEmpty || toggleCombo != nil || openCombo != nil || hyperCode != nil
            || !keyRemaps.isEmpty || !comboRemaps.isEmpty || capsShiftKey != nil || cfg.needsTap || snipCfg.active || mouseCfg.needs.any || switcherNeedsTap
            || touchCfg.wantsClicks || touchCfg.wantsForce
    }
    public var isHyperDown: Bool { hyperDown }

    // MARK: Events

    public func handle(_ e: KeyEvent) -> Decision {
        beginContext(pressContext(e))
        defer { endContext() }
        touchKeyTyped(e)
        var d = handleCore(e)
        d.commands += flushAdvancedNotes()
        d.commands += cheatFeed(e)
        snippetFeed(e, &d)
        // What reached the app, for "repeat the last key" (H-A1.28).
        if e.origin == .hardware, e.kind == .down, !e.isRepeat {
            // Key history for "right after" conditions (the advanced stage adds its own while it runs).
            if adv.history.last.map({ $0.key != e.key || $0.time != e.time }) ?? true {
                adv.history.append((e.key, e.time))
                if adv.history.count > 8 { adv.history.removeFirst() }
            }
            if d.pass && d.replacement == nil, let c = e.key.code, !KeyCodes.isModifierCode(c) {
                adv.lastKey = Combo(e.key, e.mods.subtracting([.capsLock, .fn]))
            } else if let s = d.replacement?.last(where: { $0.kind == .down && !($0.key.code.map(KeyCodes.isModifierCode) ?? true) }) {
                adv.lastKey = Combo(s.key, s.mods)
            }
        }
        return d
    }

    func handleCore(_ e: KeyEvent) -> Decision {
        // Our own keys never trigger anything (H-A1.46).
        if e.origin == .ours { return .passed }
        if e.kind == .down, let c = e.key.code { physical.insert(c) }
        if e.kind == .up, let c = e.key.code { physical.remove(c) }

        // Emergency stop: Left ⌃ + Space + Esc held together, checked before anything else (H-A1.66).
        if emergencyEnabled, e.kind == .down, e.mods.contains(.leftControl),
           physical.contains(KeyCodes.space), physical.contains(KeyCodes.escape) {
            reset()
            var d = Decision(); d.commands = [.emergencyStop]; return d
        }
        if recording { return .passed }
        // An open switcher, the switcher shortcuts and the letter switch come before everything else (M10).
        if let d = switcherFeed(e, mods: e.mods) { return d }
        // Apps set to "Off" and the pause-while-holding modifiers: keys go straight to the app (M5).
        if rawPass(e) { return .passed }

        let mods = e.mods
        // The on/off shortcut works even while hotkeys are off.
        if e.kind == .down, !e.isRepeat, let t = toggleCombo, t.matches(e.key, held: mods) {
            var d = Decision(); d.pass = false; d.commands = [.toggleHotkeys]
            downs[e.key] = Down(time: e.time, entries: [], swallowed: true, mods: mods)
            return d
        }
        // The cheat sheet's shortcut shows or hides it (H-A1.81).
        if enabled, e.kind == .down, !e.isRepeat, let c = cheatShortcut, c.matches(e.key, held: mods) {
            var d = Decision(); d.pass = false
            d.commands = [.fire(Firing(item: CheatSheet.itemID, trigger: CheatSheet.shortcutTrigger, key: e.key))]
            downs[e.key] = Down(time: e.time, entries: [], swallowed: true, mods: mods)
            return d
        }
        // Advanced keys come first: chatter, Slow Keys, keys together, tap-hold (M4).
        if e.origin == .hardware, frontActive, enabled || frontTracks(e.key) {
            return front(e)
        }
        return afterFront(e)
    }

    /// Remaps, then hotkeys.
    func afterFront(_ e: KeyEvent) -> Decision {
        // Remaps come first; pausing pauses them too, but a key held from before still releases its output (H-A2.44).
        if e.origin == .hardware, e.kind != .flags, enabled || held[e.key] != nil {
            switch remapStage(e) {
            case .decided(let d): return d
            case .rewrite(let t): return rewritten(e, to: t)
            case .none: break
            }
        }
        return hotkeyStage(e)
    }

    func hotkeyStage(_ e: KeyEvent) -> Decision {
        if !enabled {
            if e.kind == .up, let dn = downs.removeValue(forKey: e.key), dn.swallowed { var d = Decision(); d.pass = false; return d }
            return .passed
        }
        if e.origin == .otherApp { return handleSynthetic(e) }

        if e.kind == .flags { return handleFlags(e) }

        // Hyper key that is a normal key (F18, or Caps Lock mapped to F18).
        if let hc = hyperCode, !KeyCodes.isModifierCode(hc), e.key == .code(hc) {
            return hyperKey(down: e.kind == .down, repeatEvent: e.isRepeat, time: e.time)
        }
        var mods = e.mods.union(extraMods)
        if hyperDown {
            hyperUsed = true
            mods = hyperRewrite(mods)
        }
        if e.kind == .down { modSession?.other = true }

        switch e.kind {
        case .down:
            var pre = flushTypingSafe(except: e.key, time: e.time)
            if let d = advancedDown(e, mods: mods, pre: &pre) { return merged(pre, d, e, mods) }
            var d = keyDown(e, mods: withTappedMods(mods, e))
            advancedAfterDown(e, mods: mods, &d)
            return merged(pre, d, e, mods)
        case .up:
            if let d = advancedUp(e) { return d }
            var d = keyUp(e, mods: mods)
            d.commands += releasedCommands(e.key)
            return d
        case .flags: return .passed
        }
    }

    /// Commands that must come before this event's own output: when the event would pass untouched, it is posted
    /// instead so the order holds.
    func merged(_ pre: [EngineCommand], _ d: Decision, _ e: KeyEvent, _ mods: Mods) -> Decision {
        guard !pre.isEmpty else { return d }
        var d = d
        d.commands = pre + d.commands
        if d.pass && d.replacement == nil && pre.contains(where: { if case .post = $0 { return true }; return false }) {
            d.pass = false
            d.replacement = [Synth(e.kind == .up ? .up : .down, e.key, mods.subtracting(.capsLock))]
        }
        return d
    }

    func hyperRewrite(_ m: Mods) -> Mods {
        var out = m
        if let hc = hyperCode, let (_, bit) = KeyCodes.modifierKind[hc] { out.subtract(bit) }
        out.formUnion(hyper.mods)
        return out
    }

    func hyperKey(down: Bool, repeatEvent: Bool, time: TimeInterval) -> Decision {
        var d = Decision(); d.pass = false
        if down {
            if !repeatEvent { hyperDown = true; hyperUsed = false; hyperStart = time }
            return d
        }
        let heldFor = time - hyperStart
        let quick = !hyperUsed && heldFor <= Double(hyper.tapMs) / 1000
        hyperDown = false
        if quick && hyper.tap == .escape {
            d.commands = [.post([Synth(.down, .code(KeyCodes.escape), []), Synth(.up, .code(KeyCodes.escape), [])])]
        }
        // A long hold released alone toggles the real Caps Lock (H-A1.32, H-A3.6).
        if !hyperUsed && hyper.longHoldTogglesCapsLock && heldFor >= Double(hyper.longHoldMs) / 1000 {
            d.commands.append(.lockKey(.capsLock, .toggle))
            note("Caps Lock toggled (long hold of the Hyper key)", always: true)
        }
        return d
    }

    func candidates(_ key: KeyID, _ mods: Mods, synthetic: Bool = false) -> [Entry] {
        let specific = (keyEntries[key] ?? []).filter { e in
            guard case .hotkey(let c) = e.trigger.kind, c.matches(key, held: mods) else { return false }
            if synthetic && !e.options.acceptSynthetic { return false }
            return entryLive(e)
        }
        if !specific.isEmpty || key.isModifier || synthetic { return mostSpecific(specific) }
        // "Any key" triggers come last (H-A1.18).
        return (keyEntries[.code(KeyCodes.anyKey)] ?? []).filter { e in
            guard case .hotkey(let c) = e.trigger.kind else { return false }
            return Combo.modsMatch(want: c.mods, held: mods, loose: c.loose, key: key) && entryLive(e)
        }.mostSpecificIn(self)
    }

    /// The item's context allows it and, for items in modes, one of its modes is on.
    func entryLive(_ e: Entry) -> Bool {
        guard isActive?(e.item) ?? true else { return false }
        guard e.modes.isEmpty || e.modes.contains(where: layerOn) else { return false }
        return contextAllows(e.item)
    }

    func keyDown(_ e: KeyEvent, mods: Mods) -> Decision {
        var d = Decision()
        if e.isRepeat, let dn = downs[e.key] {
            // System auto-repeat of a key we own: swallowed; our own repeat timer does the repeating.
            if dn.swallowed { d.pass = false } else if let r = dn.replaced { d.replacement = [Synth(.down, e.key, r)] }
            return d
        }
        if let o = openCombo, o.matches(e.key, held: mods) {
            downs[e.key] = Down(time: e.time, entries: [], swallowed: true, mods: mods)
            d.pass = false; d.commands = [.openEditor]; return d
        }
        let cands = candidates(e.key, mods)
        // In a mode: its exit key leaves it, and a capturing mode swallows keys it doesn't use (H-A1.43, H-A1.88).
        if cands.isEmpty, let md = modeKeyWithoutHotkey(e) {
            downs[e.key] = Down(time: e.time, entries: [], swallowed: true, mods: mods)
            return md
        }
        // A new press of a key with a pending "only N taps" ends the wait if it's a different key.
        if let run = tapRun, run.key != e.key || run.mods != mods {
            d.commands += flushTapOnly(except: nil)
            tapRun = nil
        }
        if cands.isEmpty {
            if hyperDown || !extraMods.isEmpty {
                downs[e.key] = Down(time: e.time, entries: [], swallowed: true, mods: mods, replaced: mods)
                d.replacement = [Synth(.down, e.key, mods)]
            }
            return d
        }
        let swallow = !cands.allSatisfy(\.options.passThrough)
        var dn = Down(time: e.time, entries: cands, swallowed: swallow, mods: mods)
        dn.typingSafe = swallow && Engine.typingSafe(e.key, mods, cands)
        downs[e.key] = dn
        d.pass = !swallow
        // Press-time firings.
        let now = cands.filter { if case .pressed = $0.trigger.fire { return true }; if case .repeating = $0.trigger.fire { return true }; return false }
        d.commands += fire(now, key: e.key, time: e.time)
        registerRelease(now, key: e.key)
        for c in cands {
            switch c.trigger.fire {
            case .repeating(let delay, _):
                let dl = delay > 0 ? Double(delay) / 1000 : timing.repeatDelay
                pending.append((e.time + dl, .repeatFire(e.key, c)))
            case .longPress(let ms, _):
                let t = ms > 0 ? Double(ms) / 1000 : timing.longPress
                if !pending.contains(where: { if case .long(let k) = $0.what { return k == e.key }; return false }) {
                    pending.append((e.time + t, .long(e.key)))
                }
                _ = t
            default: break
            }
        }
        return d
    }

    func keyUp(_ e: KeyEvent, mods: Mods) -> Decision {
        var d = Decision()
        guard let dn = downs.removeValue(forKey: e.key) else { return d }
        pending.removeAll { p in
            switch p.what {
            case .long(let k): return k == e.key
            case .repeatFire(let k, _): return k == e.key
            default: return false
            }
        }
        if let r = dn.replaced { d.replacement = [Synth(.up, e.key, r)]; return d }
        d.pass = !dn.swallowed
        let held = e.time - dn.time
        let tapMax = dn.entries.lazy.map(\.trigger.tapMs).first { $0 > 0 }.map { Double($0) / 1000 } ?? timing.tapMax
        // A typing key with only long-press items types itself on a short press (H-A1.24).
        if dn.typingSafe && !dn.longReached && !dn.entries.contains(where: { if case .tapped = $0.trigger.fire { return true }; return false }) {
            d.commands.append(.post([Synth(.down, e.key, dn.mods.subtracting(.capsLock)), Synth(.up, e.key, dn.mods.subtracting(.capsLock))]))
        }
        var now: [Entry] = []
        for c in dn.entries {
            switch c.trigger.fire {
            case .released: now.append(c)
            case .longPress(_, let onRelease) where onRelease && dn.longReached: now.append(c)
            default: break
            }
        }
        d.commands += fire(now, key: e.key, time: e.time)
        // Taps (H-A1.23, H-A1.25): a short press with no long press reached.
        let tapEntries = dn.entries.filter { if case .tapped = $0.trigger.fire { return true }; return false }
        if !tapEntries.isEmpty && held <= tapMax && !dn.longReached {
            var run = tapRun ?? TapRun(key: e.key, mods: dn.mods, count: 0, lastUp: e.time)
            if run.key != e.key || run.mods != dn.mods || e.time - run.lastUp > timing.multiTapGap + tapMax { run = TapRun(key: e.key, mods: dn.mods, count: 0, lastUp: e.time) }
            run.count += 1
            run.lastUp = e.time
            tapRun = run
            let exact = tapEntries.filter { if case .tapped(let n, let only) = $0.trigger.fire { return n == run.count && !only }; return false }
            d.commands += fire(exact, key: e.key, time: e.time)
            let only = tapEntries.filter { if case .tapped(let n, let o) = $0.trigger.fire { return n == run.count && o }; return false }
            pending.removeAll { if case .tapOnly = $0.what { return true }; return false }
            let maxCount = tapEntries.compactMap { t -> Int? in if case .tapped(let n, _) = t.trigger.fire { return n }; return nil }.max() ?? 0
            if !only.isEmpty {
                if run.count >= maxCount {
                    d.commands += fire(only, key: e.key, time: e.time); tapRun = nil
                } else {
                    pending.append((e.time + timing.multiTapGap, .tapOnly(e.key, dn.mods, run.count, only)))
                }
            } else if run.count >= maxCount {
                tapRun = nil
            }
        } else if !tapEntries.isEmpty {
            tapRun = nil
        }
        return d
    }

    func flushTapOnly(except: KeyID?) -> [EngineCommand] {
        var out: [EngineCommand] = []
        pending.removeAll { p in
            if case .tapOnly(let k, _, _, let es) = p.what, k != except {
                out += fire(es, key: k, time: p.at)
                return true
            }
            return false
        }
        return out
    }

    // MARK: Remaps (event-tap part)

    enum RemapOutcome { case none, decided(Decision), rewrite(KeyID) }

    func effectiveMods(_ m: Mods) -> Mods {
        let out = m.union(extraMods)
        return hyperDown ? hyperRewrite(out) : out
    }

    func remapStage(_ e: KeyEvent) -> RemapOutcome {
        // Repeats and the release follow what the press turned into.
        if e.kind == .up || e.isRepeat, let h = held[e.key] {
            var d = Decision(); d.pass = false
            if e.isRepeat && noRepeat.contains(e.key) { return .decided(d) }
            if e.kind == .up { held[e.key] = nil; noRepeat.remove(e.key) }
            switch h {
            case .rewrite(let t): return .rewrite(t)
            case .key(let t, let m): d.replacement = [Synth(e.kind == .up ? .up : .down, t, m)]
            case .swallow: break
            case .mouse(let b): if e.kind == .up { d.commands = [.mouse(button: b, down: false)] }
            case .modifier(let c, let bit):
                if e.kind == .up {
                    extraMods.subtract(bit)
                    d.replacement = [Synth(.up, .code(c), e.mods.union(extraMods))]
                }
            case .lazyModifier(let bit): if e.kind == .up { extraMods.subtract(bit) }
            case .keys(let ks, let m, let rev):
                if e.kind == .up { d.replacement = (rev ? ks.reversed() : ks).map { Synth(.up, $0, m) } }
                else if let last = ks.last { d.replacement = [Synth(.down, last, m)] }
            }
            return .decided(d)
        }
        guard e.kind == .down, !e.isRepeat else { return .none }
        let mods = effectiveMods(e.mods)
        // Shift+Caps Lock keeps a real Caps Lock when Caps Lock is remapped (H-A2.26).
        if let ck = capsShiftKey, e.key == ck, mods.has(.shift) {
            held[e.key] = .swallow
            var d = Decision(); d.pass = false; d.commands = [.lockKey(.capsLock, .toggle)]
            return .decided(d)
        }
        let combosHere = comboRemaps[e.key] ?? [], keysHere = keyRemaps[e.key] ?? []
        guard !combosHere.isEmpty || !keysHere.isEmpty else { return .none }
        // Most specific first: an app's own row before an all-apps row, an exact shortcut before a loose one.
        func rank(_ r: Remap) -> Int {
            var n = r.apps.isAll ? 0 : 2
            if case .shortcut(let c) = r.from, !c.loose { n += 1 }
            if r.layer != nil { n += 4 }   // a layer's own row beats the base layer (H-A3.14)
            if !(r.condition?.isEmpty ?? true) { n += 8 }
            return n
        }
        let combos = combosHere.filter { r in
            guard case .shortcut(let c) = r.from else { return false }
            return c.matches(e.key, held: mods) && inScope(r.apps) && remapAllowed(r, e)
        }.sorted { rank($0) > rank($1) }
        let keys = keysHere.filter { inScope($0.apps) && remapAllowed($0, e) }.sorted { rank($0) > rank($1) }
        guard let r = combos.first ?? keys.first else { return .none }
        // Optionally our hotkeys see the original key first (H-A2.9).
        if seeOriginal && !candidates(e.key, mods).isEmpty { return .none }
        if hyperDown { hyperUsed = true }
        modSession?.other = true
        var d = Decision(); d.pass = false
        var carry = mods.subtracting(.capsLock)
        if case .shortcut(let c) = r.from { carry = mods.extra(beyond: c.mods) }
        if r.options.plainOutput { carry = [] }   // H-A2.21
        if r.options.repeatMode == .noRepeat { noRepeat.insert(e.key) }
        let once = r.options.repeatMode == .once
        switch r.to {
        case .key(let h):
            guard let t = h.keyID else { return .none }
            if let c = t.code, let (_, bit) = KeyCodes.modifierKind[c], r.options.lazy {
                // Lazy: the modifier only rides on other keys; nothing is sent for it alone (H-A3.26).
                extraMods.insert(bit)
                held[e.key] = .lazyModifier(bit)
                return .decided(d)
            }
            if once {
                held[e.key] = .swallow
                d.replacement = [Synth(.down, t, carry), Synth(.up, t, carry)]
                return .decided(d)
            }
            if let c = t.code, let (_, bit) = KeyCodes.modifierKind[c] {
                // The key acts as a modifier, held exactly as long as the key (H-A3.25).
                extraMods.insert(bit)
                held[e.key] = .modifier(c, bit)
                d.replacement = [Synth(.down, t, carry.union(extraMods))]
                return .decided(d)
            }
            if case .key = r.from, !seeOriginal, !r.options.plainOutput {
                held[e.key] = .rewrite(t)
                return .rewrite(t)
            }
            held[e.key] = .key(t, carry)
            d.replacement = [Synth(.down, t, carry)]
        case .disabled:
            held[e.key] = .swallow
        case .shortcut(let ks):
            if ks.heldStyle, let c = ks.keys.first {
                let m = c.mods.concrete.union(carry)
                held[e.key] = .key(c.key, m)
                d.replacement = [Synth(.down, c.key, m)]
            } else {
                held[e.key] = .swallow
                d.commands = [.sendKeys(ks)]
            }
        case .text(let s):
            held[e.key] = .swallow
            d.commands = [.typeText(s)]
        case .mouse(let b):
            held[e.key] = .mouse(b)
            d.commands = [.mouse(button: b, down: true)]
        case .command(let c):
            held[e.key] = .swallow
            d.commands = [.system(c)]
        case .keys(let hs, let rev):
            let ks = hs.compactMap(\.keyID)
            guard !ks.isEmpty else { return .none }
            let downs = ks.map { Synth(.down, $0, carry) }
            if once {
                held[e.key] = .swallow
                d.replacement = downs + (rev ? ks.reversed() : ks).map { Synth(.up, $0, carry) }
            } else {
                held[e.key] = .keys(ks, carry, reverse: rev)
                d.replacement = downs
            }
        }
        return .decided(d)
    }

    /// A key remapped to another key: our hotkeys see the new key (H-A2.9); if none takes it, the new key is posted
    /// with the held modifiers (Ctrl+source gives Ctrl+target, H-A2.1).
    func rewritten(_ e: KeyEvent, to t: KeyID) -> Decision {
        var e2 = e
        e2.key = t
        var d = hotkeyStage(e2)
        if d.pass && d.replacement == nil {
            d.pass = false
            d.replacement = [Synth(e.kind == .up ? .up : .down, t, effectiveMods(e.mods).subtracting(.capsLock))]
        }
        return d
    }

    // MARK: Modifiers

    func handleFlags(_ e: KeyEvent) -> Decision {
        var d = Decision()
        let now = e.mods.subtracting(.capsLock)
        // Hyper key that is itself a modifier (Right ⌘ …).
        if let hc = hyperCode, KeyCodes.isModifierCode(hc), e.key == .code(hc), let (_, bit) = KeyCodes.modifierKind[hc] {
            let down = now.contains(bit)
            if down != hyperDown {
                let r = hyperKey(down: down, repeatEvent: false, time: e.time)
                d.pass = false
                d.commands += r.commands
                prevMods = now
                return d
            }
        }
        if hyperDown { prevMods = now; return d }

        let before = prevMods
        prevMods = now
        if before.isEmpty && !now.isEmpty {
            modSession = (e.time, now, false)
        } else if !now.isEmpty, var s = modSession {
            s.peak.formUnion(now); modSession = s
        }
        // Pressed / released kinds fire on the change itself.
        for (entry, mt) in modEntries {
            switch mt.kind {
            case .pressed where modsExactly(now, mt.mods) && !modsExactly(before, mt.mods):
                d.commands += fire([entry], key: e.key, time: e.time)
            case .released where modsExactly(before, mt.mods) && !now.isSuperset(of: before) && modSession?.other == false:
                d.commands += fire([entry], key: e.key, time: e.time)
            default: break
            }
        }
        // Holds are timed from the moment the exact combination is down.
        pending.removeAll { if case .modHold = $0.what { return true }; return false }
        if !now.isEmpty, modEntries.contains(where: { $0.1.kind == .hold && modsExactly(now, $0.1.mods) }) {
            let ms = modEntries.first(where: { $0.1.kind == .hold && modsExactly(now, $0.1.mods) })!.1.holdMs
            pending.append((e.time + (ms > 0 ? Double(ms) / 1000 : timing.modifierHold), .modHold(now)))
        }
        if now.isEmpty, let s = modSession {
            modSession = nil
            if !s.other && e.time - s.start <= timing.tapMax {
                noteModifierTap(s.peak, time: e.time)
                let taps = modEntries.filter { $0.1.kind == .tap && modsExactly(s.peak, $0.1.mods) }.map(\.0)
                d.commands += fire(taps, key: e.key, time: e.time)
                // Each tap must match the trigger on its own (⇧⇧ may use either Shift each time).
                let dbl = lastModTap.map { last in
                    e.time - last.time <= timing.multiTapGap + timing.tapMax
                        ? modEntries.filter { $0.1.kind == .doubleTap && modsExactly(s.peak, $0.1.mods) && modsExactly(last.mods, $0.1.mods) }.map(\.0)
                        : []
                } ?? []
                if !dbl.isEmpty {
                    d.commands += fire(dbl, key: e.key, time: e.time)
                    lastModTap = nil
                } else {
                    lastModTap = (s.peak, e.time)
                }
            } else {
                lastModTap = nil
            }
        }
        return d
    }

    /// The held modifiers are exactly the trigger's (sides respected; "either" accepts one side or both).
    func modsExactly(_ held: Mods, _ want: Mods) -> Bool {
        guard !held.isEmpty else { return false }
        return Combo.modsMatch(want: want, held: held, loose: false, key: nil) && held.kinds == want.kinds
    }

    // MARK: Other apps' keys

    func handleSynthetic(_ e: KeyEvent) -> Decision {
        guard e.kind == .down, !e.isRepeat else {
            if e.kind == .up, let dn = downs.removeValue(forKey: e.key), dn.swallowed { var d = Decision(); d.pass = false; return d }
            return .passed
        }
        let cands = candidates(e.key, e.mods, synthetic: true).filter { if case .pressed = $0.trigger.fire { return true }; return false }
        guard !cands.isEmpty else { return .passed }
        var d = Decision()
        let swallow = !cands.allSatisfy(\.options.passThrough)
        d.pass = !swallow
        downs[e.key] = Down(time: e.time, entries: [], swallowed: swallow, mods: e.mods)
        d.commands = fire(cands, key: e.key, time: e.time)
        return d
    }

    // MARK: Timers

    public func tick(_ now: TimeInterval) -> [EngineCommand] {
        beginContext(nil)
        defer { endContext() }
        var out: [EngineCommand] = []
        let due = pending.filter { $0.at <= now + 0.0005 }.sorted { $0.at < $1.at }
        pending.removeAll { $0.at <= now + 0.0005 }
        for p in due {
            switch p.what {
            case .long(let k):
                guard var dn = downs[k] else { continue }
                dn.longReached = true
                let longs = dn.entries.filter { if case .longPress(_, let r) = $0.trigger.fire { return !r }; return false }
                if !longs.isEmpty { dn.longFired = true; out += fire(longs, key: k, time: p.at) }
                downs[k] = dn
            case .repeatFire(let k, let entry):
                guard downs[k] != nil, case .repeating(_, let iv) = entry.trigger.fire else { continue }
                out += fire([entry], key: k, time: p.at, countsForRunaway: false)
                let interval = iv > 0 ? Double(iv) / 1000 : timing.repeatInterval
                pending.append((p.at + interval, .repeatFire(k, entry)))
            case .tapOnly(let k, let m, let count, let es):
                if let run = tapRun, run.key == k, run.mods == m, run.count == count {
                    out += fire(es, key: k, time: p.at); tapRun = nil
                }
            case .modHold(let m):
                guard prevMods == m, modSession?.other == false else { continue }
                let holds = modEntries.filter { $0.1.kind == .hold && modsExactly(m, $0.1.mods) }.map(\.0)
                out += fire(holds, key: nil, time: p.at)
                modSession?.other = true   // a hold is not also a tap
            case .cheatHold(let m):
                guard cheatArmed == m, prevMods.subtracting([.capsLock]) == m || modsExactly(prevMods.subtracting([.capsLock]), m) else { continue }
                cheatArmed = nil; cheatShown = true
                out.append(.fire(Firing(item: CheatSheet.itemID, trigger: CheatSheet.holdTrigger, key: nil)))
            case .mouse(let m):
                out += tickMouse(m, at: p.at)
            case .touch(let t):
                out += tickTouch(t, at: p.at)
            case .holdTimeout, .chordTimeout, .danceTimeout, .slowAccept, .seqTimeout, .oneShotTimeout, .capsWordTimeout, .modeTimeout:
                out += tickAdvanced(p.what, at: p.at)
            }
        }
        return out + flushAdvancedNotes()
    }

    // MARK: Firing

    func fire(_ entries: [Entry], key: KeyID?, time: TimeInterval, countsForRunaway: Bool = true) -> [EngineCommand] {
        guard !entries.isEmpty else { return [] }
        let firings = entries.map { Firing(item: $0.item, trigger: $0.trigger.id, key: key) }
        var out: [EngineCommand]
        if firings.count > 1 && !runAll && Set(firings.map(\.item)).count > 1 {
            out = [.choose(firings)]
        } else {
            out = firings.map { .fire($0) }
        }
        if countsForRunaway && runawayLimit > 0 {
            fireTimes.append(time)
            fireTimes.removeAll { $0 < time - 1 }
            if fireTimes.count > runawayLimit {
                let n = fireTimes.count
                fireTimes = []
                enabled = false
                out.append(.runaway(count: n))
            }
        }
        return out
    }
}

extension KeyCodes {
    public static func isModifierCode(_ c: UInt16) -> Bool { modifierKind[c] != nil || c == capsLock }
}
