import Foundation

// MARK: - Test and validate (M4, H-A9.47)

/// Plays a timed list of key presses through a fresh engine and says what our app would do, step by step.
public enum KeySimulator {
    public struct Step: Equatable, Sendable {
        public var ms: Int
        public var key: UInt16
        public var down: Bool
        public init(ms: Int, key: UInt16, down: Bool) { self.ms = ms; self.key = key; self.down = down }
    }

    /// Lines like “0 a down”, “40 j↓”, “+30 j up” (+ = after the previous line), “120 caps up”. Returns the steps and
    /// one message per line it couldn't read.
    public static func parse(_ text: String) -> ([Step], [String]) {
        var steps: [Step] = [], errors: [String] = []
        var last = 0
        for (i, raw) in text.components(separatedBy: .newlines).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            var parts = line.split(separator: " ").map(String.init)
            guard parts.count >= 2 else { errors.append("Line \(i + 1): write a time, a key and down or up."); continue }
            var ms: Int
            if parts[0].hasPrefix("+"), let n = Int(parts[0].dropFirst()) { ms = last + n }
            else if let n = Int(parts[0]) { ms = n }
            else { errors.append("Line \(i + 1): “\(parts[0])” isn't a time in milliseconds."); continue }
            parts.removeFirst()
            var dir = parts.last!.lowercased()
            var keyName = parts.dropLast().joined(separator: " ")
            if dir.hasSuffix("↓") || dir.hasSuffix("↑"), parts.count == 1 {
                keyName = String(dir.dropLast()); dir = String(dir.last!)
            }
            let down: Bool
            switch dir {
            case "down", "↓", "d": down = true
            case "up", "↑", "u": down = false
            default: errors.append("Line \(i + 1): end with down or up."); continue
            }
            guard let code = keyCode(keyName) else { errors.append("Line \(i + 1): no key called “\(keyName)”."); continue }
            if ms < last { ms = last }
            last = ms
            steps.append(Step(ms: ms, key: code, down: down))
        }
        return (steps, errors)
    }

    static func keyCode(_ n: String) -> UInt16? {
        let l = n.lowercased()
        let extra: [String: UInt16] = ["caps": KeyCodes.capsLock, "capslock": KeyCodes.capsLock, "space": KeyCodes.space, "esc": KeyCodes.escape,
                                       "cmd": KeyCodes.leftCommand, "command": KeyCodes.leftCommand, "rcmd": KeyCodes.rightCommand,
                                       "shift": KeyCodes.leftShift, "rshift": KeyCodes.rightShift, "ctrl": KeyCodes.leftControl,
                                       "control": KeyCodes.leftControl, "opt": KeyCodes.leftOption, "option": KeyCodes.leftOption,
                                       "alt": KeyCodes.leftOption, "ropt": KeyCodes.rightOption, "fn": KeyCodes.fn, "return": KeyCodes.returnKey,
                                       "tab": KeyCodes.tab, "delete": KeyCodes.delete]
        return extra[l] ?? KeyCodes.code(named: l)
    }

    /// The timeline: one line per thing that happened.
    public static func run(_ doc: Document, timing: Timing = Timing(), steps: [Step], characterKey: ((String) -> UInt16?)? = nil) -> [String] {
        let engine = Engine()
        engine.load(doc, timing: timing, characterKey: characterKey)
        var lines: [String] = []
        var held = Mods()
        let base: TimeInterval = 1000
        func t(_ ms: Int) -> TimeInterval { base + Double(ms) / 1000 }
        func ms(_ time: TimeInterval) -> Int { Int(((time - base) * 1000).rounded()) }
        func tickUntil(_ time: TimeInterval) {
            while let dl = engine.nextDeadline, dl <= time + 0.0005 {
                let out = engine.tick(dl)
                let text = describe(out, doc)
                if !text.isEmpty { lines.append("\(pad(ms(dl))) ms   (time)  → \(text)") }
            }
        }
        for s in steps {
            tickUntil(t(s.ms))
            let e: KeyEvent
            // Caps Lock rules listen on F19, where the app maps Caps Lock at system level.
            let code = s.key == KeyCodes.capsLock && AdvancedSystem.pairs(doc).contains(where: { $0.src == .capsLock }) ? (doc.settings.hyper.source == .capsLock ? KeyCodes.f18 : KeyCodes.capsRuleCode) : s.key
            if let (_, bit) = KeyCodes.modifierKind[code] {
                if s.down { held.formUnion(bit) } else { held.subtract(bit) }
                e = KeyEvent(.flags, .code(code), flags: held.cgFlags, time: t(s.ms))
            } else {
                e = KeyEvent(s.down ? .down : .up, .code(code), flags: held.cgFlags, time: t(s.ms))
            }
            let d = engine.handle(e)
            var parts: [String] = []
            let cmds = describe(d.commands, doc)
            if !cmds.isEmpty { parts.append(cmds) }
            if let r = d.replacement { parts.append("sends " + r.map(synth).joined(separator: " ")) }
            else if d.pass { parts.append(e.kind == .flags ? "modifier passes" : "passes") }
            else if cmds.isEmpty { parts.append("held back or blocked") }
            lines.append("\(pad(s.ms)) ms   \(KeyCodes.glyph(s.key))\(s.down ? "↓" : "↑")  → " + parts.joined(separator: "; "))
        }
        tickUntil(t((steps.last?.ms ?? 0) + 5000))
        return lines
    }

    static func pad(_ n: Int) -> String { let s = String(n); return String(repeating: " ", count: max(0, 5 - s.count)) + s }
    static func synth(_ x: Synth) -> String { "\(x.kind == .down ? "↓" : "↑")\(x.mods.glyphs())\(x.key.glyph)" }

    static func describe(_ cs: [EngineCommand], _ doc: Document) -> String {
        cs.compactMap { c -> String? in
            switch c {
            case .post(let s): return "sends " + s.map(synth).joined(separator: " ")
            case .fire(let f): return "runs “\(doc.items.first { $0.id == f.item }?.name ?? "?")”"
            case .choose(let fs): return "asks which of \(fs.count) hotkeys to run"
            case .typeText(let s): return "types “\(s)”"
            case .sendKeys(let k): return "presses " + k.keys.map(\.display).joined(separator: " ")
            case .system(let s): return s.label
            case .mouse(let b, let dn): return "\(KeyID.mouse(b).name) \(dn ? "down" : "up")"
            case .lockKey(let k, let ch): return "\(k.label): \(ch.label)"
            case .modeChanged(let id, let on): return "mode “\(doc.group(id)?.name ?? "?")” \(on ? "on" : "off")"
            case .released(let f): return "“\(doc.items.first { $0.id == f.item }?.name ?? "?")” released"
            case .sound(let n): return "sound \(n)"
            case .emergencyStop: return "emergency stop"
            case .toggleHotkeys: return "hotkeys on/off"
            case .openEditor: return "opens Grabwell Hotkeys"
            case .runaway: return "runaway pause"
            case .snippet(let f):
                switch f.kind {
                case .items(let fs): return "expands “\(doc.items.first { $0.id == fs.first?.item }?.name ?? "?")”"
                case .text(let t): return "types “\(t)”"
                }
            case .pointer(let p):
                switch p {
                case .autoscroll(let a): return a == nil ? "stops autoscroll" : "starts autoscroll"
                case .scroll: return "scrolls"
                }
            case .switcher(let w): return "switcher: \(w)"
            case .haptic: return "haptic tap"
            case .log, .stateChanged: return nil
            }
        }.joined(separator: "; ")
    }
}

/// Looks over the advanced setup and points at problems (H-A9.47).
public enum SetupCheck {
    public static func problems(_ doc: Document) -> [String] {
        var out: [String] = []
        let modes = Set(doc.groups.filter(\.mode.isMode).map(\.id))
        func modeOK(_ id: UUID?, _ what: String) {
            guard let id else { return }
            if doc.group(id) == nil { out.append("\(what) uses a mode that no longer exists.") }
            else if !modes.contains(id) { out.append("\(what) uses the group “\(doc.group(id)!.name)”, which isn't set up as a mode.") }
        }
        // Rules.
        var seen: [String: String] = [:]
        let systemKeys = Set(doc.remaps.filter { $0.enabled && $0.isSimple }.compactMap { r -> KeyID? in if case .key(let k) = r.from { return k.keyID }; return nil })
        for r in doc.keyRules where r.enabled {
            let name = r.name.isEmpty ? r.summary : r.name
            if case .simultaneous(let s) = r.kind {
                if s.chord.keys.count < 2 { out.append("“\(name)” needs at least two keys.") }
            } else {
                let sig = "\(r.key)|\(r.layer?.uuidString ?? "")|\(r.apps.label)"
                if let other = seen[sig] { out.append("“\(name)” and “\(other)” are both on \(r.key.name); only the first works.") }
                seen[sig] = name
                if systemKeys.contains(r.key) { out.append("\(r.key.name) has a simple remap too, which changes the key before “\(name)” sees it.") }
            }
            modeOK(r.layer, "“\(name)”")
            if case .tapHold(let th) = r.kind, case .layer(let id) = th.hold { modeOK(id, "“\(name)”") }
            if r.key == .code(KeyCodes.capsLock), doc.settings.hyper.source == .capsLock {
                out.append("Caps Lock is the Hyper key and also has the rule “\(name)”; turn one of them off.")
            }
        }
        for r in doc.remaps where r.enabled { modeOK(r.layer, "The remap \(r.summary)") }
        for v in doc.virtualKeys { modeOK(v.mode, "The virtual key “\(v.name)”") }
        // Triggers.
        var typed: [String] = []
        for it in doc.items where it.enabled {
            for t in it.triggers where t.enabled {
                switch t.kind {
                case .typed(let ty):
                    if ty.text.count < 2 { out.append("“\(it.name)”: a typed trigger needs at least two characters, or it fires all the time.") }
                    typed.append(ty.text)
                case .sequence(let q):
                    if q.steps.count < 2 { out.append("“\(it.name)”: a sequence needs at least two steps.") }
                    if let first = q.steps.first, doc.items.contains(where: { o in o.id != it.id && o.enabled && o.triggers.contains { $0.enabled && $0.kind == .hotkey(first) } }) {
                        out.append("“\(it.name)” starts with \(first.display), which is also a hotkey: that hotkey only runs when no next key follows in time.")
                    }
                case .simultaneous(let c):
                    if c.keys.count < 2 { out.append("“\(it.name)”: keys together need at least two keys.") }
                default: break
                }
            }
            for a in it.actions {
                if case .mode(let id, _) = a.action { modeOK(id, "“\(it.name)”") }
            }
        }
        for a in typed { for b in typed where a != b && b.hasPrefix(a) { out.append("Typed trigger “\(a)” is the start of “\(b)”, so “\(b)” can never fire.") } }
        // Modes with no way in.
        for g in doc.groups where g.mode.isMode && g.enabled {
            let byRule = doc.keyRules.contains { r in
                guard r.enabled else { return false }
                switch r.kind {
                case .tapHold(let th): if case .layer(let id) = th.hold { return id == g.id }
                case .oneShot(let o): if case .layer(let id) = o.output { return id == g.id }
                default: break
                }
                return false
            }
            let byAction = doc.items.contains { $0.enabled && $0.actions.contains { if case .mode(let id, _) = $0.action { return id == g.id }; return false } }
            let byVirtual = doc.virtualKeys.contains { $0.mode == g.id }
            if !byRule && !byAction && !byVirtual { out.append("Nothing turns on the mode “\(g.name)”: add a hotkey with the “Turn a Mode On/Off” action, or a key rule that holds it.") }
        }
        return Array(NSOrderedSet(array: out)) as? [String] ?? out
    }
}
