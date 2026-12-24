import Foundation

// MARK: - Advanced keys in the engine (M4)
//
// Order for keyboard events: chatter filter → Slow Keys → keys together → tap-hold / tap dance / one-shot / caps word
// → remaps → hotkeys (sequences, hold-a-key combos, typed strings, modes). Keys held back while a decision is pending
// are replayed in order once it is made; a replayed key that would have passed untouched is posted instead.

struct ChordDef {
    var chord: KeyChord
    var output: RemapTarget?
    var entry: Engine.Entry?
    var apps: AppScope
    var layer: UUID?
}

struct TypedDef {
    var entry: Engine.Entry
    var typed: TypedSequence
    /// Key code and, for letters, whether Shift is part of it (nil = either).
    var keys: [(code: UInt16, shift: Bool?)]
}

struct AdvancedConfig {
    var settings = AdvancedKeySettings()
    var rules: [KeyID: [KeyRule]] = [:]
    var chords: [ChordDef] = []
    var sequences: [(Engine.Entry, KeySequence)] = []
    var typed: [TypedDef] = []
    var withHeld: [(Engine.Entry, HeldCombo)] = []
    var prefixKeys: Set<KeyID> = []
    var modes: [UUID: ModeSettings] = [:]
    var modeNames: [UUID: String] = [:]
    var overrides: [OutputOverride] = []
    var virtualModes: [String: UUID] = [:]
    var names: [UUID: String] = [:]
    var verbose = false

    /// Whether keyboard events go through the front stage at all.
    var front: Bool {
        !rules.isEmpty || !chords.isEmpty || settings.chatterMs > 0 || !settings.chatterKeys.isEmpty || settings.slowKeysMs > 0
            || !overrides.isEmpty
    }
    var needsTap: Bool { front || !sequences.isEmpty || !typed.isEmpty || !withHeld.isEmpty }
}

/// What a decided hold is doing until its key comes up.
struct HoldInfo {
    var output: HoldOutput
    var tapHold: TapHold
    var bits = Mods()
    var posted = Mods()
    var out: OutHeld = .none
    /// Another key was pressed since the hold began (a hold released alone may do something else).
    var used: Bool
}

/// A key output held down until its source key comes up.
enum OutHeld {
    case none
    case keys([KeyID], Mods, reverse: Bool)
    case mouse(Int)
    case modifier(Mods, UInt16)
}

struct AdvancedState {
    var now: TimeInterval = 0
    // Modes and layers.
    var modesOn: Set<UUID> = []
    var momentary: [UUID: Int] = [:]
    var oneShotModes: Set<UUID> = []
    var lastModes: Set<UUID> = []
    // Chatter and Slow Keys.
    var lastDown: [KeyID: TimeInterval] = [:]
    var chatterSwallow: Set<KeyID> = []
    var slow: [KeyID: (event: KeyEvent, accepted: Bool)] = [:]
    // Keys together.
    struct ChordPending { var keys: [KeyID]; var events: [KeyEvent]; var start: TimeInterval; var threshold: TimeInterval }
    struct ChordSession { var def: ChordDef; var down: Set<KeyID>; var out: OutHeld; var released: Bool }
    var chord: ChordPending?
    var chordSession: ChordSession?
    // Tap-hold.
    struct PendingHold {
        var key: KeyID
        var rule: KeyRule
        var tapHold: TapHold
        var time: TimeInterval
        var mods: Mods
        var decision: TapHoldDecision
        var othersDown: Set<KeyID> = []
    }
    var hold: PendingHold?
    var buffer: [KeyEvent] = []
    var holdActive: [KeyID: HoldInfo] = [:]
    var tapActive: [KeyID: (out: OutHeld, group: Int)] = [:]
    var holdMods = Mods()
    var outMods = Mods()
    var lastTap: [KeyID: TimeInterval] = [:]
    var lastTypingDown: TimeInterval = -1_000
    var swallowUps: Set<KeyID> = []
    // Tap dance.
    struct Dance { var key: KeyID; var dance: TapDance; var count: Int; var down: Bool }
    var dance: Dance?
    // One-shot.
    struct OneShotDown { var time: TimeInterval; var other: Bool; var shot: OneShot; var heldActive: Bool }
    var oneShotDown: [KeyID: OneShotDown] = [:]
    var oneShotMods = Mods()
    var oneShotLayers: Set<UUID> = []
    var oneShotHeldMods = Mods()
    var stripMods = Mods()
    // Caps word.
    var capsWord = false
    var capsWordAt: TimeInterval = 0
    // Sequences.
    struct SeqCand {
        var entry: Engine.Entry
        var seq: KeySequence
        var next: Int
        var remaining: [Int]
        var finished: Bool { seq.anyOrder ? remaining.isEmpty : next >= seq.steps.count }
    }
    struct SeqState {
        var cands: [SeqCand]
        var exact: [SeqCand]
        var last: TimeInterval
        var leaderKey: KeyID
        var leaderMods: Mods
        var typed: [Synth] = []
        var visible = 0
        var afterMatch = false
        var input: SequenceInput { cands.first?.seq.input ?? exact.first?.seq.input ?? .hidden }
    }
    var seq: SeqState?
    var seqSwallowUps: Set<KeyID> = []
    // Typed strings.
    var typed: [(code: UInt16, shift: Bool, time: TimeInterval)] = []
    // Hold-a-key combos.
    struct Prefix { var time: TimeInterval; var mods: Mods; var used: Bool; var flushed: Bool }
    var prefix: [KeyID: Prefix] = [:]
    var comboSwallowUps: Set<KeyID> = []
    // Output overrides.
    var overrideHeld: [KeyID: Combo] = [:]
    // History.
    var history: [(key: KeyID, time: TimeInterval)] = []
    var lastKey: Combo?
    var tappedMods: (mods: Mods, time: TimeInterval)?
    var virtualDown: Set<String> = []
    var releaseOnUp: [KeyID: [Firing]] = [:]
    // Notes for the log and the panels.
    var notes: [String] = []
    var lastState = EngineState()
}

/// What the panels show: modes on, one-shot modifiers, caps word, a sequence in progress (H-A9.48, H-A9.49, H-A11.36).
public struct EngineState: Equatable, Sendable {
    public var modes: [UUID] = []
    public var oneShotMods = Mods()
    public var holdMods = Mods()
    public var capsWord = false
    public var hints: [SequenceHint] = []
    public var virtualKeys: [String] = []
    public init() {}
    public var isEmpty: Bool { modes.isEmpty && oneShotMods.isEmpty && holdMods.isEmpty && !capsWord && hints.isEmpty && virtualKeys.isEmpty }
}

public struct SequenceHint: Equatable, Sendable, Hashable {
    public var keys: String
    public var name: String
    public var item: UUID
}

extension Decision {
    static var swallowed: Decision { var d = Decision(); d.pass = false; return d }
    static func swallowed(_ c: [EngineCommand]) -> Decision { var d = Decision(); d.pass = false; d.commands = c; return d }
}

extension Engine {
    // MARK: Loading

    func loadAdvanced(_ doc: Document, remaps: [Remap], modeGroups: Set<UUID>) {
        cfg.settings = doc.settings.advanced
        for r in doc.keyRules where r.enabled {
            if case .simultaneous(let s) = r.kind {
                if s.chord.keys.count >= 2 { cfg.chords.append(ChordDef(chord: s.chord, output: s.output, entry: nil, apps: r.apps, layer: r.layer)) }
            } else {
                // Caps Lock can't be held as itself: the app maps it to F19 at system level and the rule listens there.
                let key = r.key == .code(KeyCodes.capsLock) ? .code(KeyCodes.capsRuleCode) : r.key
                cfg.rules[key, default: []].append(r)
            }
        }
        cfg.prefixKeys = Set(cfg.withHeld.flatMap(\.1.held).filter { !$0.isModifier })
        for g in doc.groups where modeGroups.contains(g.id) {
            cfg.modes[g.id] = g.mode
            cfg.modeNames[g.id] = g.name
        }
        cfg.overrides = doc.overrides.filter(\.enabled)
        for v in doc.virtualKeys { if let m = v.mode, !v.name.isEmpty { cfg.virtualModes[v.name] = m } }
        cfg.verbose = doc.settings.advanced.logDecisions || doc.settings.logLevel == .verbose
        adv.modesOn = adv.modesOn.filter { cfg.modes[$0] != nil }
        adv.oneShotModes = adv.oneShotModes.filter { cfg.modes[$0] != nil }
    }

    /// Forget everything in progress (switched modes stay on).
    func resetAdvanced() {
        let keep = adv.modesOn, virt = adv.virtualDown, last = adv.lastModes, st = adv.lastState
        adv = AdvancedState()
        adv.modesOn = keep; adv.virtualDown = virt; adv.lastModes = last; adv.lastState = st
    }

    /// The text of a typed trigger as key presses in the current layout.
    static func typedKeys(_ text: String, _ characterKey: ((String) -> UInt16?)?) -> [(code: UInt16, shift: Bool?)] {
        var out: [(UInt16, Bool?)] = []
        for ch in text {
            let s = String(ch)
            let lower = s.lowercased()
            let code = s == " " ? KeyCodes.space : (characterKey?(s) ?? characterKey?(lower) ?? KeyCodes.code(named: lower))
            guard let c = code else { return [] }
            out.append((c, ch.isUppercase ? true : ch.isLowercase ? false : nil))
        }
        return out
    }

    // MARK: Notes and state

    func note(_ s: String, always: Bool = false) {
        if always || cfg.verbose { adv.notes.append(s) }
    }

    func activeModes() -> Set<UUID> {
        var s = adv.modesOn.union(adv.oneShotModes).union(adv.oneShotLayers)
        for (id, n) in adv.momentary where n > 0 { s.insert(id) }
        for (name, id) in cfg.virtualModes where adv.virtualDown.contains(name) { s.insert(id) }
        return s
    }

    func layerOn(_ id: UUID) -> Bool {
        if adv.modesOn.contains(id) || adv.oneShotModes.contains(id) || adv.oneShotLayers.contains(id) || (adv.momentary[id] ?? 0) > 0 { return true }
        return cfg.virtualModes.contains { $0.value == id && adv.virtualDown.contains($0.key) }
    }

    func modeName(_ id: UUID) -> String { cfg.modeNames[id].map { "“\($0)”" } ?? "a mode" }

    /// Mode changes, log lines and a state change, as commands (end of every event, tick and call).
    func flushAdvancedNotes() -> [EngineCommand] {
        var out: [EngineCommand] = []
        let now = activeModes()
        if now != adv.lastModes {
            for id in now.subtracting(adv.lastModes).sorted(by: { $0.uuidString < $1.uuidString }) {
                out.append(.modeChanged(id, on: true))
                note("Mode \(modeName(id)) on", always: cfg.verbose)
                if let t = cfg.modes[id]?.timeoutSeconds, t > 0, adv.modesOn.contains(id) || adv.oneShotModes.contains(id) {
                    pending.append((adv.now + Double(t), .modeTimeout(id)))
                }
            }
            for id in adv.lastModes.subtracting(now).sorted(by: { $0.uuidString < $1.uuidString }) {
                out.append(.modeChanged(id, on: false))
                note("Mode \(modeName(id)) off", always: cfg.verbose)
                pending.removeAll { if case .modeTimeout(let m) = $0.what { return m == id }; return false }
            }
            adv.lastModes = now
        }
        out += adv.notes.map { .log($0) }
        adv.notes = []
        let st = state
        if st != adv.lastState { adv.lastState = st; out.append(.stateChanged) }
        return out
    }

    public var state: EngineState {
        var s = EngineState()
        s.modes = activeModes().sorted { (cfg.modeNames[$0] ?? "") < (cfg.modeNames[$1] ?? "") }
        s.oneShotMods = adv.oneShotMods
        s.holdMods = adv.holdMods.union(adv.oneShotHeldMods)
        s.capsWord = adv.capsWord
        s.virtualKeys = adv.virtualDown.sorted()
        if let q = adv.seq, !q.afterMatch || !q.cands.isEmpty {
            for c in q.cands {
                let next: String
                if c.seq.anyOrder { next = c.remaining.map { c.seq.steps[$0].display }.joined(separator: " ") }
                else { next = c.seq.steps[c.next...].map(\.display).joined(separator: ", ") }
                s.hints.append(SequenceHint(keys: next, name: cfg.names[c.entry.item] ?? "", item: c.entry.item))
            }
        }
        return s
    }

    /// The last key typed with its modifiers, for "repeat the last key" (H-A1.28).
    public var lastTypedKey: Combo? { adv.lastKey }

    var frontActive: Bool { cfg.front || adv.capsWord || !adv.oneShotMods.isEmpty || !adv.oneShotLayers.isEmpty }

    /// Whether the front stage still owes this key something (its release, repeats).
    func frontTracks(_ k: KeyID) -> Bool {
        adv.hold?.key == k || adv.buffer.contains { $0.key == k } || adv.holdActive[k] != nil || adv.tapActive[k] != nil
            || adv.swallowUps.contains(k) || adv.chordSession?.down.contains(k) == true || adv.chord?.keys.contains(k) == true
            || adv.slow[k] != nil || adv.chatterSwallow.contains(k) || adv.dance?.key == k || adv.oneShotDown[k] != nil
    }

    // MARK: Front stage

    func front(_ e: KeyEvent) -> Decision {
        adv.now = e.time
        if e.kind == .flags { return frontFlags(e) }
        // Chatter: a second press of the same key too soon is ignored (H-A3.34).
        if adv.chatterSwallow.contains(e.key) {
            if e.kind == .up { adv.chatterSwallow.remove(e.key) }
            return .swallowed
        }
        if e.kind == .down, !e.isRepeat {
            let ms = e.key.code.flatMap { c in cfg.settings.chatterKeys.first { $0.key == c }?.ms } ?? cfg.settings.chatterMs
            if ms > 0 {
                if let last = adv.lastDown[e.key], e.time - last < Double(ms) / 1000 {
                    adv.chatterSwallow.insert(e.key)
                    note("Ignored a repeated press of \(e.key.name) (\(Int((e.time - last) * 1000)) ms)")
                    return .swallowed
                }
                adv.lastDown[e.key] = e.time
            }
        }
        // Slow Keys: a key counts once held long enough (H-A3.35).
        if cfg.settings.slowKeysMs > 0, !e.key.isModifier {
            if e.kind == .down {
                if let s = adv.slow[e.key], !s.accepted { return .swallowed }
                if !e.isRepeat {
                    adv.slow[e.key] = (e, false)
                    pending.append((e.time + Double(cfg.settings.slowKeysMs) / 1000, .slowAccept(e.key)))
                    return .swallowed
                }
            } else if let s = adv.slow.removeValue(forKey: e.key) {
                pending.removeAll { if case .slowAccept(let k) = $0.what { return k == e.key }; return false }
                if !s.accepted { return .swallowed }
            }
        }
        return chordStage(e)
    }

    /// Modifier keys arrive as flag changes: one-shot rules on them are watched here (H-A3.20).
    func frontFlags(_ e: KeyEvent) -> Decision {
        if let c = e.key.code, let (_, bit) = KeyCodes.modifierKind[c], let rule = liveRule(e.key, nil), case .oneShot(let o) = rule.kind {
            let down = !e.mods.intersection(bit).isEmpty
            if down {
                adv.oneShotDown[e.key] = AdvancedState.OneShotDown(time: e.time, other: false, shot: o, heldActive: false)
                if o.holdingDisabled { adv.stripMods.formUnion(bit) }
            } else if let od = adv.oneShotDown.removeValue(forKey: e.key) {
                adv.stripMods.subtract(bit)
                if !od.other { toggleOneShot(o, time: e.time) }
            }
        }
        return afterFront(e)
    }

    /// A replayed event's decision as commands (the original was swallowed, so "pass" means post it).
    func emitted(_ e: KeyEvent, _ d: Decision) -> [EngineCommand] {
        var out = d.commands
        if let r = d.replacement { out.append(.post(r)) }
        else if d.pass, e.kind != .flags { out.append(.post([Synth(e.kind == .up ? .up : .down, e.key, e.mods.subtracting(.capsLock))])) }
        return out
    }

    // MARK: Keys together (H-A1.40)

    func chordThreshold(_ c: ChordDef) -> TimeInterval {
        Double(c.chord.thresholdMs > 0 ? c.chord.thresholdMs : cfg.settings.simultaneousMs) / 1000
    }

    func chordUsable(_ c: ChordDef) -> Bool {
        if let e = c.entry { return entryLive(e) }
        return inScope(c.apps) && (c.layer.map(layerOn) ?? true)
    }

    func chordCandidates(_ keys: [KeyID]) -> [ChordDef] {
        guard Set(keys).count == keys.count else { return [] }
        return cfg.chords.filter { c in
            guard chordUsable(c), Set(keys).isSubset(of: Set(c.chord.keys)) else { return false }
            switch c.chord.order {
            case .any: return true
            case .strict: return Array(c.chord.keys.prefix(keys.count)) == keys
            case .strictReverse: return Array(c.chord.keys.reversed().prefix(keys.count)) == keys
            }
        }
    }

    func exactChord(_ keys: [KeyID]) -> ChordDef? {
        chordCandidates(keys).first { Set($0.chord.keys) == Set(keys) }
    }

    func chordStage(_ e: KeyEvent) -> Decision {
        if cfg.chords.isEmpty && adv.chord == nil && adv.chordSession == nil { return holdStage(e) }
        if var s = adv.chordSession, s.down.contains(e.key) {
            guard e.kind == .up else { return .swallowed }
            s.down.remove(e.key)
            var cmds: [EngineCommand] = []
            if !s.released { cmds += release(s.out); s.released = true }
            if s.down.isEmpty {
                if s.def.chord.onRelease { cmds += fireChord(s.def, time: e.time).0 ; _ = 0 }
                adv.chordSession = nil
            } else {
                adv.chordSession = s
            }
            return .swallowed(cmds)
        }
        if var p = adv.chord {
            if e.kind == .down && e.isRepeat { return p.keys.contains(e.key) ? .swallowed : holdStage(e) }
            if e.kind == .down {
                let keys = p.keys + [e.key]
                let cands = e.time - p.start <= p.threshold ? chordCandidates(keys) : []
                if !cands.isEmpty {
                    p.keys = keys
                    p.events.append(e)
                    adv.chord = p
                    if cands.count == 1, let exact = cands.first, Set(exact.chord.keys) == Set(keys) {
                        return .swallowed(completeChord(exact, time: e.time))
                    }
                    return .swallowed
                }
                let pre = flushChord()
                return merged(pre, holdStage(e), e, e.mods)
            }
            if p.keys.contains(e.key) {
                if p.keys.count >= 2, let exact = exactChord(p.keys) {
                    var cmds = completeChord(exact, time: e.time)
                    cmds += emitted(e, chordStage(e))
                    return .swallowed(cmds)
                }
                let pre = flushChord()
                return merged(pre, holdStage(e), e, e.mods)
            }
            return holdStage(e)
        }
        if e.kind == .down, !e.isRepeat {
            let cands = chordCandidates([e.key])
            if !cands.isEmpty {
                let th = cands.map(chordThreshold).max() ?? 0.05
                adv.chord = AdvancedState.ChordPending(keys: [e.key], events: [e], start: e.time, threshold: th)
                pending.append((e.time + th, .chordTimeout))
                return .swallowed
            }
        }
        return holdStage(e)
    }

    func completeChord(_ def: ChordDef, time: TimeInterval) -> [EngineCommand] {
        pending.removeAll { if case .chordTimeout = $0.what { return true }; return false }
        let keys = adv.chord?.keys ?? def.chord.keys
        adv.chord = nil
        var session = AdvancedState.ChordSession(def: def, down: Set(keys), out: .none, released: false)
        var cmds: [EngineCommand] = []
        if !def.chord.onRelease {
            let (c, out) = fireChord(def, time: time)
            cmds = c
            session.out = out
        }
        note("Keys together: \(def.chord.display)")
        adv.chordSession = session
        return cmds
    }

    func fireChord(_ def: ChordDef, time: TimeInterval) -> ([EngineCommand], OutHeld) {
        if let e = def.entry { return (fire([e], key: nil, time: time), .none) }
        guard let t = def.output else { return ([], .none) }
        return press(t, mods: frontMods(Mods()))
    }

    func flushChord() -> [EngineCommand] {
        pending.removeAll { if case .chordTimeout = $0.what { return true }; return false }
        guard let p = adv.chord else { return [] }
        adv.chord = nil
        return p.events.flatMap { emitted($0, holdStage($0)) }
    }

    // MARK: Tap-hold, tap dance, one-shot, caps word (H-A3.1–H-A3.23)

    /// The rule for a key right now, or nil when the key should stay plain.
    func liveRule(_ key: KeyID, _ e: KeyEvent?) -> KeyRule? {
        guard let rules = cfg.rules[key] else { return nil }
        for r in rules where inScope(r.apps) && (r.layer.map(layerOn) ?? true) {
            if case .tapHold(let th) = r.kind, let e, KeyCodes.isTypingKey(key) {
                // Typing keys stay plain with a real ⌘⌥⌃fn or Hyper held, while typing fast, and while a key of the
                // same roll group is down (H-A3.9–H-A3.11).
                let real = e.mods.intersection(Mods.bits(.command, .either).union(Mods.bits(.option, .either)).union(Mods.bits(.control, .either)).union(.fn))
                if !real.isEmpty || hyperDown { continue }
                let idle = th.idleMs >= 0 ? th.idleMs : cfg.settings.typingIdleMs
                if idle > 0, e.time - adv.lastTypingDown < Double(idle) / 1000 {
                    note("\(key.name): plain key while typing")
                    continue
                }
                if th.rollGroup > 0, adv.tapActive.values.contains(where: { $0.group == th.rollGroup }) { continue }
            }
            return r
        }
        return nil
    }

    func resolvedDecision(_ th: TapHold) -> TapHoldDecision {
        th.decision ?? (cfg.settings.permissiveHold ? .permissive : .holdOnOtherKey)
    }

    func holdMs(_ th: TapHold) -> TimeInterval { Double(th.holdMs > 0 ? th.holdMs : cfg.settings.holdMs) / 1000 }

    /// Held modifiers plus what our holds, outputs and one-shots add.
    func frontMods(_ m: Mods) -> Mods {
        m.union(adv.holdMods).union(adv.outMods).union(adv.oneShotHeldMods).union(extraMods).subtracting(.capsLock)
    }

    func holdStage(_ e: KeyEvent) -> Decision {
        if let p = adv.hold { return pendingHoldEvent(p, e) }
        var pre: [EngineCommand] = []
        // A tap dance waiting for more taps ends when another key comes.
        if let d = adv.dance, d.key != e.key, e.kind == .down, !e.isRepeat { pre += finishDance() }
        if var h = adv.holdActive[e.key] {
            if e.kind == .up {
                adv.holdActive[e.key] = nil
                return .swallowed(pre + releaseHold(&h, key: e.key, time: e.time))
            }
            if case .keys(let ks, let m, _) = h.out, let last = ks.last { return .swallowed(pre + [out([Synth(.down, last, m)])]) }
            return .swallowed(pre)
        }
        if let t = adv.tapActive[e.key] {
            if e.kind == .up {
                adv.tapActive[e.key] = nil
                return .swallowed(pre + release(t.out))
            }
            // Held again right after a tap: the tap key repeats (H-A3.4).
            if case .keys(let ks, let m, _) = t.out, let last = ks.last { return .swallowed(pre + [out([Synth(.down, last, m)])]) }
            return .swallowed(pre)
        }
        if adv.swallowUps.contains(e.key) {
            if e.kind == .up { adv.swallowUps.remove(e.key) }
            return .swallowed(pre)
        }
        if adv.dance?.key == e.key { return .swallowed(pre + danceEvent(e)) }
        if let od = adv.oneShotDown[e.key] {
            guard e.kind == .up else { return .swallowed(pre) }
            adv.oneShotDown[e.key] = nil
            if od.heldActive { endOneShotHold(od.shot) } else if !od.other { toggleOneShot(od.shot, time: e.time) }
            return .swallowed(pre)
        }
        if e.kind == .down, !e.isRepeat, let rule = liveRule(e.key, e) {
            switch rule.kind {
            case .tapHold(let th):
                return merged(pre, startTapHold(e, rule, th), e, e.mods)
            case .tapDance(let td):
                adv.dance = AdvancedState.Dance(key: e.key, dance: td, count: 0, down: true)
                return .swallowed(pre)
            case .oneShot(let o):
                adv.oneShotDown[e.key] = AdvancedState.OneShotDown(time: e.time, other: false, shot: o, heldActive: false)
                return .swallowed(pre)
            case .capsWord:
                adv.swallowUps.insert(e.key)
                setCapsWordState(!adv.capsWord, time: e.time)
                return .swallowed(pre)
            case .simultaneous:
                break
            }
        }
        return merged(pre, postHold(e), e, e.mods)
    }

    func startTapHold(_ e: KeyEvent, _ rule: KeyRule, _ th: TapHold) -> Decision {
        if th.repressMs > 0, let last = adv.lastTap[e.key], e.time - last <= Double(th.repressMs) / 1000 {
            let (cmds, o) = press(th.tap, mods: frontMods(e.mods))
            adv.tapActive[e.key] = (o, th.rollGroup)
            note("\(e.key.name): pressed again right after a tap, holds the tap key")
            return .swallowed(cmds)
        }
        let decision = resolvedDecision(th)
        adv.hold = AdvancedState.PendingHold(key: e.key, rule: rule, tapHold: th, time: e.time, mods: e.mods, decision: decision)
        if decision != .holdOnOtherKey { pending.append((e.time + holdMs(th), .holdTimeout(e.key))) }
        return .swallowed
    }

    enum HoldVerdict { case tap, hold, wait }

    func verdict(_ p: AdvancedState.PendingHold, other e: KeyEvent) -> HoldVerdict {
        if p.tapHold.tapKeys.contains(e.key) { return .tap }
        if p.tapHold.rollGroup > 0, let r = cfg.rules[e.key]?.first, case .tapHold(let o) = r.kind, o.rollGroup == p.tapHold.rollGroup { return .tap }
        switch p.decision {
        case .holdOnOtherKey: return .hold
        case .permissive, .timeout: return .wait
        case .oppositeHand:
            guard let a = Hands.isLeft(p.key), let b = Hands.isLeft(e.key) else { return .hold }
            return a == b ? .tap : .hold
        }
    }

    func pendingHoldEvent(_ p: AdvancedState.PendingHold, _ e: KeyEvent) -> Decision {
        if e.key == p.key {
            guard e.kind == .up else { return .swallowed }
            return .swallowed(decideTap(released: true, time: e.time, mods: e.mods) + replayBuffer())
        }
        if e.kind == .down && e.isRepeat {
            return adv.buffer.contains(where: { $0.key == e.key }) ? .swallowed : postHold(e)
        }
        if e.kind == .down {
            switch verdict(p, other: e) {
            case .tap:
                return .swallowed(decideTap(released: false, time: e.time, mods: e.mods) + replayBuffer(adding: e))
            case .hold:
                return .swallowed(decideHold(time: e.time, reason: "another key", otherKey: true) + replayBuffer(adding: e))
            case .wait:
                adv.buffer.append(e)
                adv.hold?.othersDown.insert(e.key)
                return .swallowed
            }
        }
        if p.othersDown.contains(e.key) {
            if p.decision == .permissive {
                return .swallowed(decideHold(time: e.time, reason: "another key tapped", otherKey: true) + replayBuffer(adding: e))
            }
            adv.buffer.append(e)
            return .swallowed
        }
        return postHold(e)
    }

    func replayBuffer(adding e: KeyEvent? = nil) -> [EngineCommand] {
        var buf = adv.buffer
        adv.buffer = []
        if let e { buf.append(e) }
        return buf.flatMap { emitted($0, holdStage($0)) }
    }

    func decideTap(released: Bool, time: TimeInterval, mods: Mods) -> [EngineCommand] {
        guard let p = adv.hold else { return [] }
        adv.hold = nil
        pending.removeAll { if case .holdTimeout(let k) = $0.what { return k == p.key }; return false }
        let th = p.tapHold
        let m = frontMods(mods)
        if released {
            let limit = th.tapTimeoutMs == 0 ? cfg.settings.tapTimeoutMs : th.tapTimeoutMs
            if limit > 0, time - p.time > Double(limit) / 1000 {
                note("\(p.key.name): released alone after the tap time, no tap")
                return aloneOutputs(th, mods: m)
            }
            adv.lastTap[p.key] = time
            if KeyCodes.isTypingKey(p.key) { adv.lastTypingDown = time }
            note("\(p.key.name): tap (\(Int((time - p.time) * 1000)) ms)")
            return tapOut(th.tap, mods: m)
        }
        let (cmds, o) = press(th.tap, mods: m)
        adv.tapActive[p.key] = (o, th.rollGroup)
        if KeyCodes.isTypingKey(p.key) { adv.lastTypingDown = time }
        note("\(p.key.name): tap (another key decided)")
        return cmds
    }

    func aloneOutputs(_ th: TapHold, mods: Mods) -> [EngineCommand] {
        var cmds: [EngineCommand] = []
        if let a = th.holdAlone { cmds += tapOut(a, mods: mods) }
        if th.capsLockOnLongHold {
            cmds.append(.lockKey(.capsLock, .toggle))
            note("Caps Lock toggled (long hold)", always: true)
        }
        return cmds
    }

    func decideHold(time: TimeInterval, reason: String, otherKey: Bool) -> [EngineCommand] {
        guard let p = adv.hold else { return [] }
        adv.hold = nil
        pending.removeAll { if case .holdTimeout(let k) = $0.what { return k == p.key }; return false }
        var info = HoldInfo(output: p.tapHold.hold, tapHold: p.tapHold, used: otherKey)
        var cmds: [EngineCommand] = []
        switch p.tapHold.hold {
        case .modifiers(let m): info.bits = m.concrete
        case .hyper: info.bits = hyper.mods
        case .layer(let id): adv.momentary[id, default: 0] += 1
        case .target(let t):
            let (c, o) = press(t, mods: frontMods(p.mods))
            cmds += c
            info.out = o
        }
        if !info.bits.isEmpty {
            adv.holdMods.formUnion(info.bits)
            if !p.tapHold.lazy {
                info.posted = info.bits
                cmds.append(out(modifierSynths(info.bits, down: true, mods: frontMods(p.mods))))
            }
        }
        if otherKey, let o = p.tapHold.otherKey { cmds += tapOut(o, mods: frontMods(p.mods)) }
        adv.holdActive[p.key] = info
        note("\(p.key.name): hold (\(reason))")
        return cmds
    }

    func releaseHold(_ h: inout HoldInfo, key: KeyID, time: TimeInterval) -> [EngineCommand] {
        var cmds: [EngineCommand] = []
        switch h.output {
        case .layer(let id): adv.momentary[id, default: 1] -= 1
        case .target: cmds += release(h.out)
        default: break
        }
        if !h.bits.isEmpty {
            adv.holdMods = adv.holdActive.values.reduce(Mods()) { $0.union($1.bits) }
            if !h.posted.isEmpty { cmds.append(out(modifierSynths(h.posted, down: false, mods: frontMods(Mods())))) }
        }
        if !h.used { cmds += aloneOutputs(h.tapHold, mods: frontMods(Mods())) }
        note("\(key.name): released")
        return cmds
    }

    /// Modifier key presses for these bits, so apps see the modifier itself (⌘-click, ⌥ menus).
    func modifierSynths(_ bits: Mods, down: Bool, mods: Mods) -> [Synth] {
        let codes: [(Mods, UInt16)] = [(.leftControl, KeyCodes.leftControl), (.rightControl, KeyCodes.rightControl),
                                        (.leftOption, KeyCodes.leftOption), (.rightOption, KeyCodes.rightOption),
                                        (.leftShift, KeyCodes.leftShift), (.rightShift, KeyCodes.rightShift),
                                        (.leftCommand, KeyCodes.leftCommand), (.rightCommand, KeyCodes.rightCommand),
                                        (.fn, KeyCodes.fn)]
        return codes.filter { bits.contains($0.0) }.map { Synth(down ? .down : .up, .code($0.1), down ? mods.union(bits) : mods) }
    }

    // Tap dance (H-A3.7).

    func danceEvent(_ e: KeyEvent) -> [EngineCommand] {
        guard var d = adv.dance else { return [] }
        var cmds: [EngineCommand] = []
        switch e.kind {
        case .down:
            d.down = true
            pending.removeAll { if case .danceTimeout = $0.what { return true }; return false }
            adv.dance = d
        case .up:
            d.count += 1
            d.down = false
            adv.dance = d
            if d.dance.eager, d.count <= d.dance.steps.count { cmds += tapOut(d.dance.steps[d.count - 1], mods: frontMods(e.mods)) }
            if d.count >= d.dance.steps.count {
                cmds += finishDance()
            } else {
                let t = d.dance.timeoutMs > 0 ? Double(d.dance.timeoutMs) / 1000 : timing.multiTapGap
                pending.append((e.time + t, .danceTimeout(e.key)))
            }
        case .flags: break
        }
        return cmds
    }

    func finishDance() -> [EngineCommand] {
        guard let d = adv.dance else { return [] }
        adv.dance = nil
        pending.removeAll { if case .danceTimeout = $0.what { return true }; return false }
        guard d.count > 0, !d.dance.eager, !d.dance.steps.isEmpty else { return [] }
        note("\(d.key.name): tap dance ×\(d.count)")
        return tapOut(d.dance.steps[min(d.count, d.dance.steps.count) - 1], mods: frontMods(Mods()))
    }

    // One-shot (H-A3.20, H-A3.21).

    func toggleOneShot(_ o: OneShot, time: TimeInterval) {
        switch o.output {
        case .modifiers(let m):
            let bits = m.concrete
            if adv.oneShotMods.isSuperset(of: bits) { adv.oneShotMods.subtract(bits); note("One-shot \(bits.glyphs()) cancelled"); return }
            adv.oneShotMods.formUnion(bits)
        case .hyper:
            if adv.oneShotMods.isSuperset(of: hyper.mods) { adv.oneShotMods.subtract(hyper.mods); return }
            adv.oneShotMods.formUnion(hyper.mods)
        case .layer(let id):
            if adv.oneShotLayers.contains(id) { adv.oneShotLayers.remove(id); return }
            adv.oneShotLayers.insert(id)
        case .target:
            return
        }
        pending.removeAll { if case .oneShotTimeout = $0.what { return true }; return false }
        let ms = o.timeoutMs > 0 ? o.timeoutMs : cfg.settings.oneShotTimeoutMs
        if ms > 0 { pending.append((time + Double(ms) / 1000, .oneShotTimeout)) }
        note("One-shot \(o.output.label) for the next key")
    }

    func startOneShotHold(_ o: OneShot) {
        switch o.output {
        case .modifiers(let m): adv.oneShotHeldMods.formUnion(m.concrete)
        case .hyper: adv.oneShotHeldMods.formUnion(hyper.mods)
        case .layer(let id): adv.momentary[id, default: 0] += 1
        case .target: break
        }
    }

    func endOneShotHold(_ o: OneShot) {
        switch o.output {
        case .layer(let id): adv.momentary[id, default: 1] -= 1
        default:
            adv.oneShotHeldMods = []
            for (_, od) in adv.oneShotDown where od.heldActive { startOneShotHold(od.shot) }
        }
    }

    func clearOneShots() {
        adv.oneShotMods = []
        adv.oneShotLayers = []
        pending.removeAll { if case .oneShotTimeout = $0.what { return true }; return false }
    }

    // Caps word (H-A3.23).

    func setCapsWordState(_ on: Bool, time: TimeInterval) {
        adv.capsWord = on
        pending.removeAll { if case .capsWordTimeout = $0.what { return true }; return false }
        if on { touchCapsWord(time) }
        note("Caps word \(on ? "on" : "off")")
    }

    func touchCapsWord(_ time: TimeInterval) {
        adv.capsWordAt = time
        pending.removeAll { if case .capsWordTimeout = $0.what { return true }; return false }
        if cfg.settings.capsWordTimeoutMs > 0 { pending.append((time + Double(cfg.settings.capsWordTimeoutMs) / 1000, .capsWordTimeout)) }
    }

    // MARK: After the hold stage

    func postHold(_ e: KeyEvent) -> Decision {
        var e2 = e
        let keyDown = e.kind == .down && !e.isRepeat && !e.key.isModifier
        if keyDown {
            for k in adv.holdActive.keys { adv.holdActive[k]?.used = true }
            for (k, od) in adv.oneShotDown where !od.other {
                adv.oneShotDown[k]?.other = true
                // A one-shot key held while another key is pressed acts as a held key, unless holding is disabled.
                if !od.shot.holdingDisabled, k.code.map({ KeyCodes.modifierKind[$0] == nil }) ?? true {
                    adv.oneShotDown[k]?.heldActive = true
                    startOneShotHold(od.shot)
                }
            }
        }
        var add = adv.holdMods.union(adv.outMods).union(adv.oneShotHeldMods)
        let usesOneShot = keyDown && (!adv.oneShotMods.isEmpty || !adv.oneShotLayers.isEmpty)
        if e.kind == .down { add.formUnion(adv.oneShotMods) }
        if adv.capsWord, e.kind == .down, !e.key.isModifier {
            let code = e.key.code ?? 0
            if e.mods.has(.command) || e.mods.has(.control) {
                setCapsWordState(false, time: e.time)
            } else if KeyCodes.isLetter(e.key) || cfg.settings.capsWordShifted.contains(code) {
                add.formUnion(.leftShift)
                touchCapsWord(e.time)
            } else if cfg.settings.capsWordContinue.contains(code) {
                touchCapsWord(e.time)
            } else {
                setCapsWordState(false, time: e.time)
            }
        }
        if e.kind != .flags {
            e2.flags = (e.flags | add.cgFlags) & ~adv.stripMods.cgFlags
        }
        var d = afterFront(e2)
        if d.pass && d.replacement == nil && e2.flags != e.flags {
            d.pass = false
            d.replacement = [Synth(e.kind == .up ? .up : .down, e.key, e2.mods.subtracting(.capsLock))]
        }
        d = overridePassing(e2, d)
        if keyDown {
            if KeyCodes.isTypingKey(e.key) { adv.lastTypingDown = e.time }
            adv.history.append((e.key, e.time))
            if adv.history.count > 8 { adv.history.removeFirst() }
            if usesOneShot { clearOneShots() }
        }
        return d
    }

    // MARK: Outputs

    func out(_ s: [Synth]) -> EngineCommand { .post(applyOverrides(s)) }

    func press(_ t: RemapTarget, mods: Mods) -> ([EngineCommand], OutHeld) {
        switch t {
        case .key(let h):
            guard let k = h.keyID else { return ([], .none) }
            if let c = k.code, let (_, bit) = KeyCodes.modifierKind[c] {
                adv.outMods.formUnion(bit)
                return ([out([Synth(.down, k, mods.union(bit))])], .modifier(bit, c))
            }
            return ([out([Synth(.down, k, mods)])], .keys([k], mods, reverse: false))
        case .keys(let hs, let rev):
            let ks = hs.compactMap(\.keyID)
            return ([out(ks.map { Synth(.down, $0, mods) })], .keys(ks, mods, reverse: rev))
        case .disabled:
            return ([], .none)
        case .shortcut(let ks):
            if ks.heldStyle, let c = ks.keys.first {
                let m = c.mods.concrete.union(mods)
                return ([out([Synth(.down, c.key, m)])], .keys([c.key], m, reverse: false))
            }
            return ([.sendKeys(ks)], .none)
        case .text(let s): return ([.typeText(s)], .none)
        case .mouse(let b): return ([.mouse(button: b, down: true)], .mouse(b))
        case .command(let c): return ([.system(c)], .none)
        }
    }

    func release(_ h: OutHeld) -> [EngineCommand] {
        switch h {
        case .none: return []
        case .keys(let ks, let m, let rev): return [out((rev ? ks.reversed() : ks).map { Synth(.up, $0, m) })]
        case .mouse(let b): return [.mouse(button: b, down: false)]
        case .modifier(let bit, let c):
            adv.outMods.subtract(bit)
            return [out([Synth(.up, .code(c), frontMods(Mods()))])]
        }
    }

    func tapOut(_ t: RemapTarget, mods: Mods) -> [EngineCommand] {
        let (a, h) = press(t, mods: mods)
        return a + release(h)
    }

    // Output overrides (H-A2.22).

    func overrideFor(_ key: KeyID, _ mods: Mods) -> OutputOverride? {
        guard !cfg.overrides.isEmpty else { return nil }
        return cfg.overrides.first { inScope($0.apps) && $0.from.matches(key, held: mods.subtracting(.capsLock)) }
    }

    func applyOverrides(_ s: [Synth]) -> [Synth] {
        guard !cfg.overrides.isEmpty else { return s }
        return s.map { x in
            if x.kind == .down, let o = overrideFor(x.key, x.mods) {
                adv.overrideHeld[x.key] = o.to
                return Synth(.down, o.to.key, o.to.mods.concrete.union(x.mods.extra(beyond: o.from.mods)))
            }
            if x.kind == .up, let to = adv.overrideHeld.removeValue(forKey: x.key) { return Synth(.up, to.key, to.mods.concrete) }
            return x
        }
    }

    /// Overrides for what actions send (the app runs its key output through here).
    public func applyOutputOverrides(_ s: [Synth]) -> [Synth] { applyOverrides(s) }

    func overridePassing(_ e: KeyEvent, _ d: Decision) -> Decision {
        guard !cfg.overrides.isEmpty, e.kind != .flags else { return d }
        var d = d
        if let r = d.replacement { d.replacement = applyOverrides(r) }
        else if d.pass {
            let s = [Synth(e.kind == .up ? .up : .down, e.key, e.mods.subtracting(.capsLock))]
            let o = applyOverrides(s)
            if o != s { d.pass = false; d.replacement = o }
        }
        return d
    }

    // MARK: Remap layers and conditions (H-A3.14, H-A3.17)

    func remapAllowed(_ r: Remap, _ e: KeyEvent) -> Bool {
        if let l = r.layer, !layerOn(l) { return false }
        guard let c = r.condition, !c.isEmpty else { return true }
        func isDown(_ k: KeyID) -> Bool {
            guard let code = k.code else { return false }
            if let (_, bit) = KeyCodes.modifierKind[code] { return !e.mods.intersection(bit).isEmpty }
            return physical.contains(code) || (code == KeyCodes.capsRuleCode && physical.contains(KeyCodes.capsRuleCode))
        }
        if !c.held.allSatisfy(isDown) { return false }
        if c.notHeld.contains(where: isDown) { return false }
        if let a = c.after {
            guard let last = adv.history.last, last.key == a, e.time - last.time <= Double(c.withinMs) / 1000 else { return false }
        }
        return c.virtualKeys.allSatisfy(adv.virtualDown.contains)
    }

    // MARK: Hotkey stage additions

    /// Modifiers tapped one after another still count for the next hotkey (H-A3.22).
    func noteModifierTap(_ m: Mods, time: TimeInterval) {
        let win = Double(cfg.settings.sequentialModifiersMs) / 1000
        guard win > 0 else { return }
        if let t = adv.tappedMods, time - t.time <= win { adv.tappedMods = (t.mods.union(m), time) } else { adv.tappedMods = (m, time) }
    }

    func withTappedMods(_ mods: Mods, _ e: KeyEvent) -> Mods {
        guard let t = adv.tappedMods else { return mods }
        adv.tappedMods = nil
        guard e.time - t.time <= Double(cfg.settings.sequentialModifiersMs) / 1000 else { return mods }
        return mods.union(t.mods)
    }

    static func typingSafe(_ key: KeyID, _ mods: Mods, _ cands: [Entry]) -> Bool {
        guard KeyCodes.isTypingKey(key) else { return false }
        let strong = Mods.bits(.command, .either).union(Mods.bits(.option, .either)).union(Mods.bits(.control, .either)).union(.fn)
        guard mods.intersection(strong).isEmpty else { return false }
        return cands.allSatisfy { c in
            switch c.trigger.fire {
            case .longPress, .tapped: return true
            default: return false
            }
        }
    }

    /// Another key while a typing key waits for its long press: the typing key is typed first (H-A1.24).
    func flushTypingSafe(except: KeyID, time: TimeInterval) -> [EngineCommand] {
        var out: [EngineCommand] = []
        for (k, dn) in downs where dn.typingSafe && !dn.longReached && k != except {
            var d = dn
            d.typingSafe = false
            d.replaced = dn.mods.subtracting(.capsLock)
            d.entries = []
            downs[k] = d
            pending.removeAll { if case .long(let x) = $0.what { return x == k }; return false }
            out.append(.post([Synth(.down, k, dn.mods.subtracting(.capsLock))]))
        }
        return out
    }

    func registerRelease(_ entries: [Entry], key: KeyID) {
        let w = entries.filter(\.wantsRelease)
        guard !w.isEmpty else { return }
        adv.releaseOnUp[key, default: []] += w.map { Firing(item: $0.item, trigger: $0.trigger.id, key: key) }
    }

    func releasedCommands(_ key: KeyID) -> [EngineCommand] {
        (adv.releaseOnUp.removeValue(forKey: key) ?? []).map { .released($0) }
    }

    /// Exit key and capture-all for modes, for a key no hotkey takes.
    func modeKeyWithoutHotkey(_ e: KeyEvent) -> Decision? {
        let active = activeModes()
        guard !active.isEmpty else { return nil }
        let mods = e.mods.union(extraMods)
        for id in active.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard let ms = cfg.modes[id], adv.modesOn.contains(id) || adv.oneShotModes.contains(id), let x = ms.exitKey, x.matches(e.key, held: mods) else { continue }
            adv.modesOn.remove(id)
            adv.oneShotModes.remove(id)
            return .swallowed
        }
        if !e.key.isModifier, active.contains(where: { cfg.modes[$0]?.captureAll == true }) {
            note("\(e.key.name) blocked by a mode that captures all keys")
            return .swallowed
        }
        return nil
    }

    func advancedDown(_ e: KeyEvent, mods: Mods, pre: inout [EngineCommand]) -> Decision? {
        if e.isRepeat {
            if adv.seqSwallowUps.contains(e.key) || adv.comboSwallowUps.contains(e.key) { return .swallowed }
            if let p = adv.prefix[e.key], !p.flushed { return .swallowed }
            return nil
        }
        if let d = sequenceDown(e, mods, &pre) { return d }
        if let d = withHeldDown(e, mods, &pre) { return d }
        return nil
    }

    func advancedUp(_ e: KeyEvent) -> Decision? {
        if adv.seqSwallowUps.remove(e.key) != nil { return .swallowed(releasedCommands(e.key)) }
        if adv.comboSwallowUps.remove(e.key) != nil { return .swallowed(releasedCommands(e.key)) }
        if let p = adv.prefix.removeValue(forKey: e.key) {
            if p.flushed { return nil }
            if p.used { return .swallowed }
            // Pressed and released alone: the key does its own job (H-A1.41).
            return .swallowed([.post([Synth(.down, e.key, p.mods.subtracting(.capsLock)), Synth(.up, e.key, p.mods.subtracting(.capsLock))])])
        }
        return nil
    }

    func advancedAfterDown(_ e: KeyEvent, mods: Mods, _ d: inout Decision) {
        if !e.isRepeat { typedObserve(e, mods, &d) }
        // A group armed for one action is disarmed by the next key (H-A5.214, H-A3.21).
        if !e.isRepeat, !adv.oneShotModes.isEmpty {
            adv.oneShotModes = []
        }
    }

    // Sequences and leader keys (H-A1.33–H-A1.36).

    func stepMatches(_ step: Combo, _ key: KeyID, _ mods: Mods) -> Bool {
        if step.key == .code(KeyCodes.anyKey) { return !key.isModifier && Combo.modsMatch(want: step.mods, held: mods, loose: step.loose, key: key) }
        return step.matches(key, held: mods)
    }

    func advance(_ c: AdvancedState.SeqCand, _ key: KeyID, _ mods: Mods) -> AdvancedState.SeqCand? {
        var c = c
        if c.seq.anyOrder {
            guard let i = c.remaining.firstIndex(where: { stepMatches(c.seq.steps[$0], key, mods) }) else { return nil }
            c.remaining.remove(at: i)
            return c
        }
        guard c.next < c.seq.steps.count, stepMatches(c.seq.steps[c.next], key, mods) else { return nil }
        c.next += 1
        return c
    }

    func seqTimeout(_ s: AdvancedState.SeqState) -> TimeInterval {
        let ms = (s.cands + s.exact).map { $0.seq.timeoutMs > 0 ? $0.seq.timeoutMs : cfg.settings.sequenceTimeoutMs }.max() ?? cfg.settings.sequenceTimeoutMs
        return Double(ms) / 1000
    }

    func scheduleSeqTimeout() {
        pending.removeAll { if case .seqTimeout = $0.what { return true }; return false }
        guard let s = adv.seq else { return }
        let t = seqTimeout(s)
        if t > 0 { pending.append((s.last + t, .seqTimeout)) }
    }

    func sequenceDown(_ e: KeyEvent, _ mods: Mods, _ pre: inout [EngineCommand]) -> Decision? {
        guard !cfg.sequences.isEmpty else { return nil }
        if var s = adv.seq {
            let t = seqTimeout(s)
            if t > 0 && e.time - s.last > t {
                pre += seqFail(time: e.time)
            } else {
                let next = s.cands.compactMap { advance($0, e.key, mods) }
                if next.isEmpty {
                    pre += seqFail(time: e.time)
                } else {
                    let done = next.filter(\.finished), more = next.filter { !$0.finished }
                    if more.isEmpty { return finishSeq(done, e, mods, before: s) }
                    s.cands = more
                    s.exact = done
                    s.last = e.time
                    s.afterMatch = false
                    adv.seq = s
                    scheduleSeqTimeout()
                    if s.input == .visibleErase {
                        adv.seq?.visible += 1
                        return Decision()
                    }
                    adv.seq?.typed.append(Synth(.down, e.key, mods.subtracting(.capsLock)))
                    adv.seqSwallowUps.insert(e.key)
                    return .swallowed
                }
            }
        }
        let starts = cfg.sequences.filter { entryLive($0.0) && stepMatches($0.1.steps[0], e.key, mods) }
        guard !starts.isEmpty else { return nil }
        let cands = starts.map { AdvancedState.SeqCand(entry: $0.0, seq: $0.1, next: 1, remaining: Array(1..<$0.1.steps.count)) }
        let done = cands.filter(\.finished), more = cands.filter { !$0.finished }
        if more.isEmpty {
            adv.seqSwallowUps.insert(e.key)
            return .swallowed(fire(done.map(\.entry), key: e.key, time: e.time))
        }
        adv.seq = AdvancedState.SeqState(cands: more, exact: done, last: e.time, leaderKey: e.key, leaderMods: mods)
        adv.seqSwallowUps.insert(e.key)
        scheduleSeqTimeout()
        note("Sequence started with \(Combo(e.key, mods).display)")
        return .swallowed
    }

    func finishSeq(_ done: [AdvancedState.SeqCand], _ e: KeyEvent, _ mods: Mods, before: AdvancedState.SeqState) -> Decision {
        pending.removeAll { if case .seqTimeout = $0.what { return true }; return false }
        var cmds: [EngineCommand] = []
        if before.input == .visibleErase, before.visible > 0 {
            cmds.append(.post(Array(repeating: [Synth(.down, .code(KeyCodes.delete), []), Synth(.up, .code(KeyCodes.delete), [])], count: before.visible).flatMap { $0 }))
        }
        cmds += fire(done.map(\.entry), key: e.key, time: e.time)
        registerRelease(done.map(\.entry), key: e.key)
        adv.seqSwallowUps.insert(e.key)
        // Keep the prefix while the last step's modifiers are held, for several follow-up keys (H-A1.35).
        let lastStep: Combo? = done.first.map { c in c.seq.anyOrder ? c.seq.steps.last! : c.seq.steps[c.next - 1] }
        if let ls = lastStep, !ls.mods.subtracting(.capsLock).isEmpty {
            var keep = before
            keep.afterMatch = true
            keep.exact = []
            keep.last = e.time
            keep.visible = 0
            keep.typed = []
            adv.seq = keep
            scheduleSeqTimeout()
        } else {
            adv.seq = nil
        }
        note("Sequence matched")
        return .swallowed(cmds)
    }

    /// No match or too slow: the leader goes out as itself (or runs its own hotkey), typed keys too if asked.
    func seqFail(time: TimeInterval) -> [EngineCommand] {
        guard let s = adv.seq else { return [] }
        adv.seq = nil
        pending.removeAll { if case .seqTimeout = $0.what { return true }; return false }
        if s.afterMatch { return [] }
        var cmds: [EngineCommand] = []
        let normal = candidates(s.leaderKey, s.leaderMods)
        if !normal.isEmpty {
            cmds += fire(normal, key: s.leaderKey, time: time)
        } else {
            cmds.append(.post([Synth(.down, s.leaderKey, s.leaderMods.subtracting(.capsLock)), Synth(.up, s.leaderKey, s.leaderMods.subtracting(.capsLock))]))
        }
        if s.input == .typeOutOnFail {
            for t in s.typed { cmds.append(.post([t, Synth(.up, t.key, t.mods)])) }
        }
        note("Sequence cancelled")
        return cmds
    }

    /// Forget a sequence or typed string in progress (H-A5.50).
    public func resetSequences() -> [EngineCommand] {
        adv.seq = nil
        adv.typed = []
        pending.removeAll { if case .seqTimeout = $0.what { return true }; return false }
        return flushAdvancedNotes()
    }

    // Hold one key, press another (H-A1.41, H-A3.13).

    func withHeldDown(_ e: KeyEvent, _ mods: Mods, _ pre: inout [EngineCommand]) -> Decision? {
        guard !cfg.withHeld.isEmpty else { return nil }
        if let d = matchHeld(e, mods) { return d }
        if cfg.prefixKeys.contains(e.key), adv.prefix[e.key] == nil {
            adv.prefix[e.key] = AdvancedState.Prefix(time: e.time, mods: mods, used: false, flushed: false)
            return .swallowed
        }
        // Not a combo: keys held back so far are typed now, before this one, so fast typing keeps its order.
        for (k, p) in adv.prefix where !p.used && !p.flushed {
            pre.append(.post([Synth(.down, k, p.mods.subtracting(.capsLock))]))
            adv.prefix[k]?.flushed = true
        }
        return nil
    }

    func matchHeld(_ e: KeyEvent, _ mods: Mods) -> Decision? {
        for (entry, h) in cfg.withHeld where entryLive(entry) && h.key.key == e.key {
            var want = mods
            let ok = h.held.allSatisfy { k in
                guard let c = k.code else { return false }
                if let (_, bit) = KeyCodes.modifierKind[c] { want.subtract(bit); return !e.mods.intersection(bit).isEmpty }
                return adv.prefix[k] != nil
            }
            guard ok, Combo.modsMatch(want: h.key.mods, held: want, loose: true, key: e.key) else { continue }
            for k in h.held where adv.prefix[k] != nil { adv.prefix[k]?.used = true }
            adv.comboSwallowUps.insert(e.key)
            registerRelease([entry], key: e.key)
            return .swallowed(fire([entry], key: e.key, time: e.time))
        }
        return nil
    }

    // Typed strings (H-A1.37, H-A1.39).

    func typedObserve(_ e: KeyEvent, _ mods: Mods, _ d: inout Decision) {
        guard !cfg.typed.isEmpty, let code = e.key.code else { return }
        if code == KeyCodes.delete { if !adv.typed.isEmpty { adv.typed.removeLast() }; return }
        let strong = Mods.bits(.command, .either).union(Mods.bits(.option, .either)).union(Mods.bits(.control, .either)).union(.fn)
        guard mods.intersection(strong).isEmpty, KeyCodes.isTypingKey(e.key) else { adv.typed = []; return }
        adv.typed.append((code, mods.has(.shift), e.time))
        if adv.typed.count > 64 { adv.typed.removeFirst(adv.typed.count - 64) }
        for def in cfg.typed where entryLive(def.entry) {
            let n = def.keys.count
            guard adv.typed.count >= n else { continue }
            let start = adv.typed.count - n
            let tail = Array(adv.typed[start...])
            guard zip(tail, def.keys).allSatisfy({ $0.code == $1.code && ($1.shift == nil || $0.shift == $1.shift) }) else { continue }
            let gap = Double(def.typed.maxGapMs > 0 ? def.typed.maxGapMs : cfg.settings.sequenceTimeoutMs) / 1000
            if gap > 0, zip(tail.dropFirst(), tail).contains(where: { $0.time - $1.time > gap }) { continue }
            if def.typed.pauseBeforeMs > 0, start > 0, tail[0].time - adv.typed[start - 1].time < Double(def.typed.pauseBeforeMs) / 1000 { continue }
            adv.typed = []
            var cmds: [EngineCommand] = []
            if def.typed.deleteTyped || def.typed.undo {
                d.pass = false
                d.replacement = nil
                adv.comboSwallowUps.insert(e.key)
                if def.typed.deleteTyped, n > 1 {
                    cmds.append(.post(Array(repeating: [Synth(.down, .code(KeyCodes.delete), []), Synth(.up, .code(KeyCodes.delete), [])], count: n - 1).flatMap { $0 }))
                }
                if def.typed.undo { cmds.append(.post([Synth(.down, .code(6), [.leftCommand]), Synth(.up, .code(6), [.leftCommand])])) }
            }
            cmds += fire([def.entry], key: e.key, time: e.time)
            d.commands += cmds
            note("Typed “\(def.typed.text)”")
            return
        }
    }

    // MARK: Timers

    func tickAdvanced(_ what: Pending, at: TimeInterval) -> [EngineCommand] {
        adv.now = at
        switch what {
        case .holdTimeout(let k):
            guard adv.hold?.key == k else { return [] }
            return decideHold(time: at, reason: "held \(Int(holdMs(adv.hold!.tapHold) * 1000)) ms", otherKey: false) + replayBuffer()
        case .chordTimeout:
            guard let p = adv.chord else { return [] }
            if p.keys.count >= 2, let exact = exactChord(p.keys) { return completeChord(exact, time: at) }
            return flushChord()
        case .danceTimeout(let k):
            guard let d = adv.dance, d.key == k, !d.down else { return [] }
            return finishDance()
        case .slowAccept(let k):
            guard let s = adv.slow[k], !s.accepted else { return [] }
            adv.slow[k] = (s.event, true)
            var out = emitted(s.event, chordStage(s.event))
            if cfg.settings.slowKeysSound { out.append(.sound("Tink")) }
            return out
        case .seqTimeout:
            guard let s = adv.seq else { return [] }
            if !s.exact.isEmpty {
                adv.seq = nil
                return fire(s.exact.map(\.entry), key: nil, time: at)
            }
            return seqFail(time: at)
        case .oneShotTimeout:
            if !adv.oneShotMods.isEmpty || !adv.oneShotLayers.isEmpty { note("One-shot timed out") }
            clearOneShots()
            return []
        case .capsWordTimeout:
            if adv.capsWord { setCapsWordState(false, time: at) }
            return []
        case .modeTimeout(let id):
            adv.modesOn.remove(id)
            adv.oneShotModes.remove(id)
            return []
        default:
            return []
        }
    }

    // MARK: Calls from actions and the app

    /// Turn a mode on, off, or on for the next hotkey (H-A1.43, H-A3.15, H-A5.214).
    public func setMode(_ id: UUID, _ change: ModeChange, time: TimeInterval) -> [EngineCommand] {
        adv.now = time
        switch change {
        case .on: if oneShotGroups.contains(id) { adv.oneShotModes.insert(id) } else { adv.modesOn.insert(id) }
        case .off: adv.modesOn.remove(id); adv.oneShotModes.remove(id)
        case .toggle:
            if adv.modesOn.contains(id) || adv.oneShotModes.contains(id) { adv.modesOn.remove(id); adv.oneShotModes.remove(id) }
            else if oneShotGroups.contains(id) { adv.oneShotModes.insert(id) } else { adv.modesOn.insert(id) }
        case .oneShot: adv.oneShotModes.insert(id)
        }
        return flushAdvancedNotes()
    }

    /// Press, release, tap or toggle a virtual key (H-A3.18).
    public func setVirtualKey(_ name: String, _ change: VirtualKeyChange, time: TimeInterval) -> [EngineCommand] {
        adv.now = time
        switch change {
        case .press: adv.virtualDown.insert(name)
        case .release: adv.virtualDown.remove(name)
        case .toggle: if adv.virtualDown.contains(name) { adv.virtualDown.remove(name) } else { adv.virtualDown.insert(name) }
        case .tap: adv.virtualDown.remove(name)
        }
        note("Virtual key “\(name)” \(change.label.lowercased())")
        return flushAdvancedNotes()
    }

    public func setCapsWord(_ s: Switch, time: TimeInterval) -> [EngineCommand] {
        adv.now = time
        setCapsWordState(s == .toggle ? !adv.capsWord : s == .on, time: time)
        return flushAdvancedNotes()
    }

    /// A mouse button went down: a pending tap-hold key becomes its hold and one-shots are cancelled (H-A3.2,
    /// H-A3.11, H-A3.20). Returns the modifiers our holds add, for the click itself.
    public func mouseDown(time: TimeInterval) -> (mods: Mods, commands: [EngineCommand]) {
        adv.now = time
        if snipCfg.settings.resetOnClick { snippetReset() }
        var cmds: [EngineCommand] = []
        if adv.hold != nil { cmds = decideHold(time: time, reason: "mouse click", otherKey: true) + replayBuffer() }
        for k in adv.holdActive.keys { adv.holdActive[k]?.used = true }
        if !adv.oneShotMods.isEmpty || !adv.oneShotLayers.isEmpty {
            clearOneShots()
            note("One-shot cancelled by a click")
        }
        return (adv.holdMods.union(adv.outMods).union(adv.oneShotHeldMods).union(extraMods), cmds + flushAdvancedNotes())
    }

    public var hasMouseInterest: Bool { !cfg.rules.isEmpty || (snipCfg.active && snipCfg.settings.resetOnClick) }
}

extension KeyCodes {
    /// Where Caps Lock rules listen: Caps Lock is mapped to F19 at system level, since it can't be held as itself.
    public static let capsRuleCode: UInt16 = 80
}

// MARK: - System-level pairs for advanced keys

public enum AdvancedSystem {
    /// The system mappings the Hyper key and Caps Lock rules need (hidutil): Caps Lock or F1–F12 → F18 for Hyper,
    /// Caps Lock → F19 for rules on Caps Lock. Under Secure Input with a fallback set, the Hyper key becomes that
    /// one modifier instead (H-A2.30).
    public static func pairs(_ doc: Document, secureInput: Bool = false) -> [HIDPair] {
        var out: [HIDPair] = []
        let h = doc.settings.hyper
        if let code = h.source.keyCode, h.source.viaF18, let src = HIDKey(code: code) {
            if secureInput, let m = h.secureInputFallback {
                out.append(HIDPair(src, modifierKey(m)))
            } else {
                out.append(HIDPair(src, HIDKey(code: KeyCodes.f18)!))
            }
        }
        let capsRule = doc.keyRules.contains { $0.enabled && $0.key == .code(KeyCodes.capsLock) }
        if capsRule && h.source != .capsLock { out.append(HIDPair(.capsLock, HIDKey(code: KeyCodes.capsRuleCode)!)) }
        return out
    }

    static func modifierKey(_ m: ModKind) -> HIDKey {
        switch m {
        case .control: return .leftControl
        case .option: return .leftOption
        case .shift: return .leftShift
        case .command: return .leftCommand
        case .fn: return .fn
        }
    }
}
