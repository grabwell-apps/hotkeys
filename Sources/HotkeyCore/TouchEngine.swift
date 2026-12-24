import Foundation
import CoreGraphics

// MARK: - Gestures in the engine (M12)

struct TouchDef { var entry: Engine.Entry; var trigger: TouchTrigger }

struct TouchConfig {
    var defs: [TouchDef] = []
    var settings = TrackpadSettings()
    var wantsClicks = false
    var wantsForce = false
    var usesFingers = false
}

enum TouchPending: Equatable {
    /// A single tap waiting to see whether a double tap follows.
    case tap
    /// The recogniser wants to look again (long touch, release delay).
    case tick
}

/// What the app gets back for a frame: commands, and what was recognised (for the history and Live View).
public struct TouchResult: Sendable {
    public var commands: [EngineCommand] = []
    public var recognised: [TouchSeen] = []
    public init() {}
}

/// A recognised gesture and whether a hotkey ran for it.
public struct TouchSeen: Equatable, Sendable {
    public var event: TouchEvent
    public var fired: Bool
    /// Worth a line in the history: anything that ran a hotkey, and gestures other than steps, touches and lifts.
    public var worthKeeping: Bool {
        if fired { return true }
        guard let g = event.choices.first else { return false }
        switch g {
        case .touchStart, .release: return false
        default: return !g.isContinuous
        }
    }
}

extension Engine {
    func loadTouch(_ doc: Document, groupsOn: Set<UUID>, modeGroups: Set<UUID>) {
        var c = TouchConfig()
        c.settings = doc.settings.trackpad
        var wants = TouchWants()
        for item in doc.items where item.enabled && groupsOn.contains(item.group) {
            let modes = modeGroups.contains(item.group) ? [item.group] + item.alsoIn.filter { modeGroups.contains($0) } : []
            for t in item.triggers where t.enabled {
                guard case .touch(var g) = t.kind else { continue }
                if case .drawing(let n, let p) = g.gesture { g.gesture = .drawing(n, GestureRecognizer.normalise(p)); wants.drawings.insert(n) }
                if case .circle = g.gesture { wants.shapes = true }
                if case .triangle = g.gesture { wants.shapes = true }
                c.defs.append(TouchDef(entry: Entry(item: item.id, trigger: t, options: item.options, modes: modes, wantsRelease: false), trigger: g))
            }
        }
        c.wantsClicks = c.defs.contains { d in
            if case .clickSwipe = d.trigger.gesture { return true }
            return d.trigger.gesture.isClick || d.trigger.gesture.isForce
        }
        c.wantsForce = c.defs.contains { $0.trigger.gesture.isForce }
        c.usesFingers = doc.needsFingers
        touchCfg = c
        let keep = touchRec
        touchRec = TouchRecognizer(settings: c.settings)
        touchRec.wants = wants
        if keep.fingersDown == 0 { touchWaiting = nil }
    }

    /// Whether the app should read the trackpads at all.
    public var touchNeeded: Bool {
        touchCfg.settings.enabled && (!touchCfg.defs.isEmpty || touchCfg.usesFingers || touchCfg.settings.magicMouseClicks)
    }
    public var touchSettings: TrackpadSettings { touchCfg.settings }
    /// The tap should also pass pressure events (force clicks).
    public var touchWantsForce: Bool { touchCfg.wantsForce }
    public var touchWantsClicks: Bool { touchCfg.wantsClicks }
    public var restingFingers: RestingFingers { touchRec.resting }

    /// One frame from a trackpad or Magic Mouse.
    public func handleTouch(_ f: TouchFrame) -> TouchResult {
        guard touchCfg.settings.uses(f.kind) else { return TouchResult() }
        beginContext(nil)
        defer { endContext() }
        let events = touchRec.feed(f)
        return touchFire(events)
    }

    /// The key was typed: gestures pause if the typing guard is on (H-A6.65).
    func touchKeyTyped(_ e: KeyEvent) {
        guard touchCfg.settings.typingGuardMs > 0, e.kind == .down, e.origin == .hardware, let c = e.key.code, !KeyCodes.isModifierCode(c) else { return }
        touchRec.keyTyped(at: e.time)
    }

    /// Force Touch pressure from the event tap: stage 2 is a force click.
    public func touchPressure(stage: Int, time: TimeInterval) -> [EngineCommand] {
        guard let ev = touchRec.pressure(stage: stage, at: time) else { return [] }
        beginContext(nil)
        defer { endContext() }
        return touchFire([ev]).commands
    }

    func touchMods() -> Mods { prevMods.subtracting([.capsLock, .fn]) }

    func touchDefs(_ g: TouchGesture, _ device: TouchDeviceKind) -> [TouchDef] {
        let mods = touchMods()
        return touchCfg.defs.filter { d in
            d.trigger.gesture.matches(g) && d.trigger.device.allows(device)
                && Combo.modsMatch(want: d.trigger.mods, held: mods, loose: false, key: nil) && entryLive(d.entry)
        }
    }

    func touchFire(_ events: [TouchEvent]) -> TouchResult {
        var r = TouchResult()
        guard enabled, !recording, !frontIgnored else { return r }
        for ev in events {
            var hit = false
            for g in ev.choices {
                if case .doubleTap = g, touchWaiting != nil {
                    // The second tap came: the single tap waiting is dropped.
                    touchWaiting = nil
                    pending.removeAll { $0.what.touch == .tap }
                }
                let defs = touchDefs(g, ev.device)
                guard !defs.isEmpty else { continue }
                hit = true
                if let n = g.tapFingers, !touchDefs(.doubleTap(n), ev.device).isEmpty {
                    touchWaiting = defs
                    pending.removeAll { $0.what.touch == .tap }
                    pending.append((ev.time + Double(touchCfg.settings.doubleTapMs) / 1000, .touch(.tap)))
                } else {
                    r.commands += touchRun(defs, value: ev.value, time: ev.time, continuous: g.isContinuous)
                }
                break
            }
            if !hit, ev.device == .magicMouse { r.commands += magicMouseClick(ev) }
            r.recognised.append(TouchSeen(event: ev, fired: hit))
        }
        if let d = touchRec.nextDeadline {
            pending.removeAll { $0.what.touch == .tick }
            pending.append((d, .touch(.tick)))
        }
        return r
    }

    func touchRun(_ defs: [TouchDef], value: Double?, time: TimeInterval, continuous: Bool) -> [EngineCommand] {
        var out = fire(defs.map(\.entry), key: nil, time: time, countsForRunaway: !continuous)
        if let v = value {
            out = out.map { c in
                if case .fire(var f) = c { f.value = v; return .fire(f) }
                return c
            }
        }
        if defs.contains(where: { $0.trigger.haptic }) { out.append(.haptic) }
        return out
    }

    /// Magic Mouse taps as clicks, when nothing else uses the tap (H-A6.67).
    func magicMouseClick(_ ev: TouchEvent) -> [EngineCommand] {
        let s = touchCfg.settings
        var button: Int?
        if ev.choices.contains(.tap(2)), s.magicMouseTwoFingerRightClick { button = 1 }
        else if ev.choices.contains(.tap(1)) {
            let right = ev.choices.contains { if case .tapAt(let p) = $0 { return p.onRight }; return false }
            if right, s.magicMouseRightSideRightClick { button = 1 } else if s.magicMouseTapToClick { button = 0 }
        }
        guard let b = button else { return [] }
        return [.mouse(button: b, down: true), .mouse(button: b, down: false)]
    }

    func tickTouch(_ p: TouchPending, at time: TimeInterval) -> [EngineCommand] {
        switch p {
        case .tap:
            guard let w = touchWaiting else { return [] }
            touchWaiting = nil
            return touchRun(w, value: nil, time: time, continuous: false)
        case .tick:
            return touchFire(touchRec.tick(at: time)).commands
        }
    }

    /// A button press: from a trackpad when fingers are on it. Returns true when a click gesture took it.
    func touchClickDown(_ e: MouseEvent, _ d: inout MouseDecision) -> Bool {
        guard e.button <= 1, let ev = touchRec.click(down: true, at: e.time) else { return false }
        guard enabled, !recording, !frontIgnored else { return false }
        for g in ev.choices {
            let defs = touchDefs(g, ev.device)
            guard !defs.isEmpty else { continue }
            d.commands += touchRun(defs, value: nil, time: e.time, continuous: false)
            if defs.contains(where: { !$0.trigger.passThrough }) {
                d.pass = false
                mouse.swallowUp.insert(e.button)
            }
            return true
        }
        return false
    }

    func touchClickUp() { _ = touchRec.click(down: false, at: 0) }

    /// Forget the fingers (the trackpads were started again).
    public func touchReset() {
        touchRec.reset(); touchWaiting = nil
        pending.removeAll { $0.what.touch != nil }
    }
}

extension Engine.Pending {
    var touch: TouchPending? { if case .touch(let t) = self { return t }; return nil }
}

extension Document {
    /// Some condition asks about fingers on the trackpad (H-A4.30).
    public var needsFingers: Bool {
        let f: (ConditionItem) -> Bool = { if case .fingers = $0 { return true }; return false }
        return items.contains { $0.enabled && ($0.condition?.contains(where: f) ?? false) }
            || groups.contains { $0.enabled && ($0.condition?.contains(where: f) ?? false) }
    }
}
