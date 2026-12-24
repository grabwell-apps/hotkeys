import Foundation

/// M5: which apps and conditions let a hotkey fire, precedence between versions of the same keys, apps that turn
/// our hotkeys off, and pausing while modifiers are held.
struct ItemContext {
    var scope = AppScope()
    var groupScope = AppScope()
    var conditions: [ConditionSet] = []
    var inConditionGroup = false
    var originalOnly = false
}

struct ContextConfig {
    var items: [UUID: ItemContext] = [:]
    var appGroups: [AppGroup] = []
    var rules: [AppRule] = []
    var policy: ConflictPolicy = .menu
    var timeoutMs = 250
    var pauseMods = Mods()
    var appOnlyUsed: Bool { rules.contains { $0.globals == .appOnly } }
}

struct ContextState {
    /// Per event: the front app (looked up once) and an evaluator with its cache.
    var front: RunningApp??
    var evaluator: ConditionEvaluator?
    var press: KeyPressContext?
    var inEvent = false
    /// Keys whose press went straight to the app (ignored app, pause while holding): their release does too.
    var passedRaw: Set<KeyID> = []
    /// Times a condition ran out of time (shown in the log).
    var timeouts = 0
}

extension Engine {
    func loadContext(_ doc: Document) {
        var c = ContextConfig()
        c.appGroups = doc.appGroups
        let s = doc.settings.context
        c.rules = s.appRules
        c.policy = s.conflictPolicy
        c.timeoutMs = max(10, min(s.conditionTimeoutMs, 1000))
        c.pauseMods = s.pauseWhileHolding
        for item in doc.items {
            guard let g = doc.group(item.group) else { continue }
            var ic = ItemContext()
            ic.scope = item.scope.resolved(doc.appGroups)
            ic.groupScope = g.scope.resolved(doc.appGroups)
            if let gc = g.condition, !gc.isEmpty { ic.conditions.append(gc); ic.inConditionGroup = true }
            if let cnd = item.condition, !cnd.isEmpty { ic.conditions.append(cnd) }
            ic.originalOnly = item.options.originalKeysOnly
            c.items[item.id] = ic
        }
        ctx = c
    }

    /// Whether a group is on for this Mac (H-A4.32).
    static func groupOnThisMac(_ g: Group, _ reader: ContextReader?) -> Bool {
        g.macs.mode == .all || g.macs.allows(reader?.macID() ?? "")
    }

    // MARK: Per-event context

    func beginContext(_ press: KeyPressContext?) {
        ctxState.inEvent = true
        ctxState.front = nil
        ctxState.evaluator = nil
        ctxState.press = press
    }
    func endContext() {
        if let ev = ctxState.evaluator, ev.timedOut { ctxState.timeouts += 1 }
        ctxState.inEvent = false
        ctxState.front = nil
        ctxState.evaluator = nil
        ctxState.press = nil
    }

    /// The front app with its name and path when the reader knows them, else only the bundle ID.
    func frontRunning() -> RunningApp? {
        if ctxState.inEvent, let f = ctxState.front { return f }
        let f = context?.frontApp() ?? frontApp().map { RunningApp(bundleID: $0) }
        if ctxState.inEvent { ctxState.front = .some(f) }
        return f
    }

    func inScope(_ s: AppScope) -> Bool { s.isAll || s.resolved(ctx.appGroups).allows(frontRunning()) }

    func evaluator() -> ConditionEvaluator? {
        guard let r = context else { return nil }
        if ctxState.inEvent, let e = ctxState.evaluator { return e }
        let press = ctxState.press ?? KeyPressContext(time: 0, held: physical, history: adv.history.map { ($0.key, $0.time) }, modesOn: activeModes())
        let e = ConditionEvaluator(reader: r, press: press, timeoutMs: ctx.timeoutMs, appGroups: ctx.appGroups)
        if ctxState.inEvent { ctxState.evaluator = e }
        return e
    }

    func pressContext(_ e: KeyEvent) -> KeyPressContext {
        KeyPressContext(key: e.key.code, time: e.time, held: physical, history: adv.history.map { ($0.key, $0.time) } + [(e.key, e.time)],
                        modesOn: activeModes())
    }

    /// The rule for the app in front, if any (H-A4.9).
    func frontRule() -> AppRule? {
        guard !ctx.rules.isEmpty, let f = frontRunning() else { return nil }
        return ctx.rules.first { $0.app.matches(f) }
    }

    /// The app in front has "Off: all keys go to the app" (H-A4.9).
    public var frontIgnored: Bool { frontRule()?.globals == .allOff }

    /// An item made for the app in front ("only in" that app, by its own list or its group's).
    func appSpecific(_ ic: ItemContext) -> Bool {
        (ic.scope.mode == .only && inScope(ic.scope)) || (ic.groupScope.mode == .only && inScope(ic.groupScope))
    }

    /// Apps, conditions and per-app rules allow the item right now (H-A1.45, H-A4.2, H-A4.8, H-A4.36).
    func contextAllows(_ item: UUID) -> Bool {
        guard let ic = ctx.items[item] else { return true }
        if !inScope(ic.groupScope) || !inScope(ic.scope) { return false }
        if ctx.appOnlyUsed, frontRule()?.globals == .appOnly, !appSpecific(ic) { return false }
        if ic.originalOnly, let p = ctxState.press, let code = p.key, let phys = context?.physicalCode(forKey: code, at: p.time), phys != code {
            return false
        }
        guard !ic.conditions.isEmpty else { return true }
        guard let ev = evaluator() else { return true }
        return ic.conditions.allSatisfy(ev.check)
    }

    /// Most specific first (H-A4.7, H-A4.35): a mode's hotkey, then the app's or the condition group's, then the rest.
    func contextRank(_ e: Entry) -> Int {
        var r = e.modes.isEmpty ? 0 : 8
        guard let ic = ctx.items[e.item] else { return r }
        let app = appSpecific(ic) ? 1 : 0
        let cond = ic.inConditionGroup || !ic.conditions.isEmpty ? 1 : 0
        switch ctx.policy {
        case .menu: r += (app + cond) > 0 ? 2 : 0
        case .appWins: r += app * 2 + cond
        case .conditionWins: r += cond * 2 + app
        }
        return r
    }

    func mostSpecific(_ list: [Entry]) -> [Entry] {
        guard list.count > 1 else { return list }
        let ranks = list.map(contextRank)
        let top = ranks.max() ?? 0
        return zip(list, ranks).filter { $0.1 == top }.map(\.0)
    }

    /// Keys that go straight to the app: an app set to "Off", or the pause-while-holding modifiers (H-A4.9, H-A4.27).
    func rawPass(_ e: KeyEvent) -> Bool {
        guard e.origin == .hardware else { return false }
        if e.kind == .up, ctxState.passedRaw.remove(e.key) != nil { return true }
        guard e.kind != .up else { return false }
        var pass = false
        if !ctx.pauseMods.isEmpty, Combo.modsMatch(want: ctx.pauseMods, held: e.mods, loose: false, key: nil),
           ctx.pauseMods.contains(.fn) == e.mods.contains(.fn) {
            pass = true
        }
        if !pass, !ctx.rules.isEmpty, frontIgnored { pass = true }
        if pass, e.kind == .down { ctxState.passedRaw.insert(e.key) }
        return pass
    }

    /// Times conditions ran out of time since the last call (for the log).
    public func takeConditionTimeouts() -> Int {
        defer { ctxState.timeouts = 0 }
        return ctxState.timeouts
    }

    /// Evaluate a condition now, as a key press would (for the editor's "currently true" badge and watches).
    public func checkNow(_ s: ConditionSet) -> Bool {
        guard let ev = evaluator() else { return true }
        return ev.check(s)
    }
}

extension Array where Element == Engine.Entry {
    func mostSpecificIn(_ e: Engine) -> [Engine.Entry] { e.mostSpecific(self) }
}
