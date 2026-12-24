import AppKit
import HotkeyCore

/// Connects the engine to the keyboard: a session event tap feeds it, its decisions swallow, pass or replace keys,
/// and what fires goes to the action runner. Also watches tap health, Secure Input, stuck modifiers and wake.
final class EngineHost {
    let engine = Engine()
    let model: AppModel
    var onCommand: ((EngineCommand) -> Void)?

    private var tap: CFMachPort?
    private var tapMask: CGEventMask = 0
    /// The pointer side (M9): wheel shaping, look-ups under the pointer, warps.
    weak var mouse: MouseController?
    private var lastMoveLookup: TimeInterval = 0
    private var movePlaces: [MousePlace] = []
    private var source: CFRunLoopSource?
    private var timer: DispatchSourceTimer?
    private var pollTimer: Timer?
    private var lastSecureNotice: String?
    private var modsSince: (Mods, TimeInterval)?
    private var stuckWarned = false
    private var stuckCleared = false
    let keys: KeyMapper
    /// Keyboard cleaner: swallow every key (ours still pass).
    var swallowAll = false { didSet { ensureTap() } }
    /// Block Keyboard and Mouse (M11): every click, move and scroll is swallowed too.
    var swallowMouse = false { didSet { ensureTap() } }
    /// The macro recorder sees every mouse event (M11).
    var mouseSink: ((CGEventType, CGEvent) -> Void)? { didSet { if (mouseSink == nil) != (oldValue == nil) { ensureTap() } } }
    /// Keys typed while a long snippet is typed out wait and follow it (M8, H-A7.25).
    private var holding = false
    private var heldKeys: [CGEvent] = []
    private var holdSafety: DispatchWorkItem?
    func holdTyping(_ on: Bool) {
        if System.selfTest { if on != holding { System.record("hold typing \(on ? "on" : "off")") }; holding = on; return }
        guard on != holding else { return }
        holding = on
        holdSafety?.cancel()
        if on {
            // Never longer than 10 s, whatever happens.
            let w = DispatchWorkItem { [weak self] in self?.holdTyping(false) }
            holdSafety = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: w)
        } else {
            let keys = heldKeys; heldKeys = []
            for e in keys {
                e.setIntegerValueField(.eventSourceUserData, value: ourEventMark)
                e.post(tap: .cgSessionEventTap)
            }
        }
    }
    /// Something shows the keys as they come (key viewer, presenter mode): keeps the listener on (M6).
    var keyWatchers: [String: (KeyEvent, Decision) -> Void] = [:] { didSet { if keyWatchers.isEmpty != oldValue.isEmpty { ensureTap() } } }
    private var started = false
    private var capsQuickTap: Bool?
    private var layoutObserver: NSObjectProtocol?

    /// The Mac's state for conditions (M5); the self-test uses its own values.
    let reader: ContextReader
    /// The app in front changed (conditions, watches, the inspector).
    var onFrontAppChanged: (() -> Void)?
    private var frontObserver: NSObjectProtocol?
    private var lastIgnored = false
    private var lastTimeoutNotice: Date?

    init(model: AppModel) {
        self.model = model
        keys = KeyMapper(model: model)
        reader = System.selfTest ? TestContextReader(model: model) : SystemContext(model: model)
        engine.frontApp = { System.selfTest ? model.testFrontApp : NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
        engine.context = reader
        if !System.selfTest {
            frontObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                self?.frontAppChanged(how: L("app activated"))
            }
        }
    }

    /// The front app changed: history, apps set to "Off" (simple remaps pause too), watches (M5).
    func frontAppChanged(how: String) {
        if let a = reader.frontApp() { FrontAppHistory.shared.add(a, how: how) }
        if noteIgnored() { applyKeys() }
        onFrontAppChanged?()
    }

    /// Notes and logs a change of "an app set to Off is in front"; true when it changed.
    @discardableResult
    private func noteIgnored() -> Bool {
        let ignored = engine.frontIgnored
        guard ignored != lastIgnored else { return false }
        lastIgnored = ignored
        let name = reader.frontApp()?.name ?? L("this app")
        model.add(.info, String(format: ignored ? L("Hotkeys and remaps are off while %@ is in front.") : L("Hotkeys and remaps are back on (%@ left the front)."), name))
        return true
    }

    /// Simple remaps at system level; paused while hotkeys are off or an app set to "Off" is in front (H-A4.9).
    func applyKeys() {
        let s = model.doc.settings
        keys.apply(remaps: model.effectiveRemaps, system: AdvancedSystem.pairs(model.doc, secureInput: model.secureInputOn), skip: s.hyper.skipKeyboards,
                   paused: !engine.enabled || engine.frontIgnored, keyboards: model.keyboards, standalone: s.remap.standaloneKeyboards)
    }

    // MARK: Configuration

    func reload() {
        let s = model.doc.settings
        let timing = Timing.from(s, doubleClick: System.doubleClickInterval, keyRepeatDelay: System.keyRepeatDelay,
                                 keyRepeatInterval: System.keyRepeatInterval)
        let remaps = model.effectiveRemaps
        engine.load(model.doc, timing: timing, remaps: remaps, characterKey: { KeyLayout.code(for: $0) })
        // What actions send goes through the output overrides of the engine in use (H-A2.22).
        System.outputFilter = { [weak self] s in self?.engine.applyOutputOverrides(s) ?? s }
        engine.enabled = s.hotkeysEnabled && !model.safeStart && model.loadProblem == nil
        noteIgnored()
        applyKeys()
        HIDTracker.shared.setNeeded(model.doc.needsKeyTracking)
        System.excludedApps = model.doc.settings.context.excludedApps
        model.setupProblems = SetupCheck.problems(model.doc)
        model.engineState = engine.state
        if capsQuickTap != s.remap.capsLockQuickTap {
            if capsQuickTap != nil || s.remap.capsLockQuickTap { System.setCapsLockQuickTap(s.remap.capsLockQuickTap) }
            capsQuickTap = s.remap.capsLockQuickTap
        }
        enforceLocks()
        ensureTap()
        reschedule()
    }

    /// Keeps Caps Lock / Num Lock always on or off when asked (H-A2.33).
    func enforceLocks() {
        let r = model.doc.settings.remap
        for (k, f) in [(LockKey.capsLock, r.capsLockForce), (.numLock, r.numLockForce)] where f != .none {
            let want = f == .alwaysOn
            if System.lockState(k) != want { System.setLock(k, want ? .on : .off) }
        }
    }

    // MARK: The event tap

    /// Starts watching; false when Accessibility isn't granted yet. The tap itself only runs while something
    /// needs it (H-A11.83).
    @discardableResult
    func start() -> Bool {
        started = true
        model.keyboards = System.keyboards()
        model.knownTools = System.knownTools()
        model.macModifierChanges = System.macModifierChanges()
        KeyLayout.refresh()
        if !System.selfTest && layoutObserver == nil {
            // A new input source changes which key types which character (H-A2.48).
            layoutObserver = DistributedNotificationCenter.default().addObserver(
                forName: NSNotification.Name("com.apple.Carbon.TISNotifySelectedKeyboardInputSourceChanged"), object: nil, queue: .main) { [weak self] _ in
                KeyLayout.refresh()
                self?.reload()
            }
        }
        reload()
        if System.selfTest { return true }
        model.accessibility = System.accessibilityGranted
        startPolling()
        return model.accessibility
    }

    /// Creates the tap when something needs it and Accessibility allows it; removes it when nothing does.
    func ensureTap() {
        let need = engine.needsTap || swallowAll || swallowMouse || mouseSink != nil || !keyWatchers.isEmpty || mouseShaping
        model.tapNeeded = need
        guard started else { return }
        if System.selfTest { model.tapRunning = need; return }
        if !need { if tap != nil { removeTap(); model.add(.info, L("Nothing needs the keyboard right now, so the app stopped listening.")) }; return }
        // The mouse events looked at depend on the settings (M9): the tap is made again when they change.
        if tap != nil, tapMask != wantedMask { removeTap() }
        _ = createTap()
    }

    /// Scroll blocking or an axis lock is on (from actions, not settings).
    private var mouseShaping: Bool {
        (mouse?.shaper.block ?? false) || mouse?.shaper.axisLock != nil
            || (engine.mouseSettings.mirroringSmooth && engine.frontApp() == ScrollShaper.mirroringApp)
    }

    private var wantedMask: CGEventMask {
        func bit(_ t: CGEventType) -> CGEventMask { 1 << CGEventMask(t.rawValue) }
        var m: CGEventMask = bit(.keyDown) | bit(.keyUp) | bit(.flagsChanged) | (1 << 14 /* systemDefined: media keys */)
        // Mouse presses always: a held tap-hold key decides on a click, and a click cancels one-shot modifiers (M4).
        m |= bit(.leftMouseDown) | bit(.rightMouseDown) | bit(.otherMouseDown)
        let n = engine.mouseNeeds
        if swallowMouse || mouseSink != nil {
            m |= bit(.leftMouseUp) | bit(.rightMouseUp) | bit(.otherMouseUp) | bit(.mouseMoved) | bit(.scrollWheel)
            m |= bit(.leftMouseDragged) | bit(.rightMouseDragged) | bit(.otherMouseDragged)
        }
        if n.buttons {
            m |= bit(.leftMouseUp) | bit(.rightMouseUp) | bit(.otherMouseUp)
            m |= bit(.leftMouseDragged) | bit(.rightMouseDragged) | bit(.otherMouseDragged)
        }
        if n.moves { m |= bit(.mouseMoved) | bit(.leftMouseDragged) | bit(.rightMouseDragged) | bit(.otherMouseDragged) }
        if n.scroll || mouseShaping || engine.mouseSettings.hyperForMouse && engine.hasHeldModifiers { m |= bit(.scrollWheel) }
        if engine.touchWantsForce { m |= 1 << CGEventMask(Self.pressureType) }
        return m
    }

    private func removeTap() {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil; source = nil
        model.tapRunning = false
    }

    @discardableResult
    private func createTap() -> Bool {
        guard tap == nil else { return true }
        model.accessibility = System.accessibilityGranted
        guard model.accessibility else { return false }
        let mask = wantedMask
        tapMask = mask
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: tapCallback, userInfo: me) else {
            model.add(.failed, L("Couldn't start listening to the keyboard. Check Accessibility in System Settings."))
            return false
        }
        tap = t
        source = CFMachPortCreateRunLoopSource(nil, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        model.tapRunning = true
        model.add(.info, L("Listening to the keyboard."))
        return true
    }

    func stop() {
        removeTap()
        started = false
        pollTimer?.invalidate(); pollTimer = nil
        timer?.cancel(); timer = nil
        keys.restore(keepRemaps: model.doc.settings.remap.keepAfterQuit, keyboards: model.keyboards)
        if capsQuickTap == true { System.setCapsLockQuickTap(false) }
    }

    fileprivate func handleTapEvent(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // macOS switches a slow tap off; switch it back on and forget half-seen presses (H-A10.21).
            if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
            engine.reset()
            model.tapRestarts += 1
            model.add(.warning, L("macOS paused the keyboard listener; it was restarted."))
            return Unmanaged.passUnretained(event)
        }
        if type.rawValue == Self.pressureType {
            // Force Touch pressure (M12): stage 2 is a force click. The event itself always goes on.
            if let stage = NSEvent(cgEvent: event)?.stage { touchPressure(stage) }
            return Unmanaged.passUnretained(event)
        }
        if let r = handleMouseTap(type, event) { return r.pass ? Unmanaged.passUnretained(event) : nil }
        guard let ke = keyEvent(type, event) else { return Unmanaged.passUnretained(event) }
        if ke.kind == .flags, ke.key == .code(KeyCodes.capsLock), model.doc.settings.remap.capsLockForce != .none {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.enforceLocks() }
        }
        if swallowAll && ke.origin != .ours { return nil }
        if holding, ke.origin == .hardware, ke.kind != .flags, let copy = event.copy() { heldKeys.append(copy); return nil }
        let d = handle(ke)
        if let r = d.replacement { System.post(r, filtered: false); return nil }
        return d.pass ? Unmanaged.passUnretained(event) : nil
    }

    /// Turns a CGEvent into the engine's KeyEvent (nil for events we don't look at).
    func keyEvent(_ type: CGEventType, _ event: CGEvent) -> KeyEvent? {
        let now = ProcessInfo.processInfo.systemUptime
        let origin: KeyEvent.Origin
        if event.getIntegerValueField(.eventSourceUserData) == ourEventMark { origin = .ours }
        else if event.getIntegerValueField(.eventSourceUnixProcessID) == 0
                    || event.getIntegerValueField(.eventSourceStateID) == Int64(CGEventSourceStateID.hidSystemState.rawValue) { origin = .hardware }
        else { origin = .otherApp }
        let flags = event.flags.rawValue
        switch type {
        case .keyDown, .keyUp:
            let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            // The characters it types, for snippets (M8).
            var length = 0
            var units = [UniChar](repeating: 0, count: 4)
            event.keyboardGetUnicodeString(maxStringLength: 4, actualStringLength: &length, unicodeString: &units)
            let chars = length > 0 ? String(utf16CodeUnits: units, count: length) : nil
            return KeyEvent(type == .keyDown ? .down : .up, .code(code), flags: flags,
                            isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0, time: now, origin: origin, chars: chars)
        case .flagsChanged:
            let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            return KeyEvent(.flags, .code(code), flags: flags, time: now, origin: origin)
        default:
            guard type.rawValue == 14, let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else { return nil }
            let data1 = ns.data1
            guard let media = MediaKey(rawValue: (data1 & 0xFFFF_0000) >> 16) else { return nil }
            let state = (data1 & 0xFF00) >> 8
            guard state == 0xA || state == 0xB else { return nil }
            return KeyEvent(state == 0xA ? .down : .up, .media(media), flags: flags, isRepeat: data1 & 1 != 0, time: now, origin: origin)
        }
    }

    /// One event through the engine (also used by the self-test, with no tap).
    @discardableResult
    func handle(_ e: KeyEvent) -> Decision {
        if e.origin == .hardware {
            model.lastKeySeen = Date(); trackStuck(e)
            if e.kind == .down && !e.isRepeat { model.keyDownCount += 1 }
        }
        let d = engine.handle(e)
        if engine.takeConditionTimeouts() > 0, lastTimeoutNotice.map({ Date().timeIntervalSince($0) > 10 }) ?? true {
            lastTimeoutNotice = Date()
            model.add(.warning, String(format: L("A condition took longer than %d ms and counted as false; the key went to the app."),
                                       model.doc.settings.context.conditionTimeoutMs))
        }
        for c in d.commands { dispatch(c) }
        reschedule()
        for w in keyWatchers.values { w(e, d) }
        return d
    }

    // MARK: Mouse events (M9)

    private static let mouseTypes: Set<CGEventType> = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .rightMouseUp, .otherMouseUp,
                                                         .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .mouseMoved, .scrollWheel]

    /// A mouse event from the tap; nil when it isn't one. The event may be changed in place.
    private func handleMouseTap(_ type: CGEventType, _ event: CGEvent) -> (pass: Bool, Void)? {
        guard Self.mouseTypes.contains(type) else { return nil }
        let isDown = type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown
        if isDown {
            let m = mouseDown()
            if !m.isEmpty { event.flags = CGEventFlags(rawValue: event.flags.rawValue | m.cgFlags) }
        } else if !engine.mouseExtraMods.isEmpty, type != .mouseMoved {
            // Hyper and held remaps apply to drags and scrolls too (H-A6.12).
            event.flags = CGEventFlags(rawValue: event.flags.rawValue | engine.mouseExtraMods.cgFlags)
        }
        let ours = event.getIntegerValueField(.eventSourceUserData) == ourEventMark
        if ours { return (true, ()) }
        mouseSink?(type, event)
        if swallowMouse { return (false, ()) }
        let kind: MouseEvent.Kind
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: kind = .down
        case .leftMouseUp, .rightMouseUp, .otherMouseUp: kind = .up
        case .mouseMoved: kind = .moved
        case .scrollWheel: kind = .scroll
        default: kind = .dragged
        }
        var e = MouseEvent(kind, button: Int(event.getIntegerValueField(.mouseEventButtonNumber)), at: event.location, flags: event.flags.rawValue,
                           time: ProcessInfo.processInfo.systemUptime)
        e.device = MouseDevices.shared.lastUsed
        let needs = engine.mouseNeeds
        if kind == .scroll {
            e.scrollY = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
            e.scrollX = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2)
            e.continuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
        }
        if kind == .down, needs.lookupOnClick { e.places = System.placesUnder(event.location) }
        if kind == .moved, needs.lookupOnMove {
            // Dock hovering: look under the pointer at most ten times a second.
            if e.time - lastMoveLookup > 0.1 { lastMoveLookup = e.time; movePlaces = System.placesUnder(event.location) }
            e.places = movePlaces
        }
        let d = handleMouse(e)
        if let w = d.warp { System.warpPointer(w) }
        if !d.before.isEmpty { System.postMouse(d.before) }
        if let r = d.replacement { System.postMouse(r); return (false, ()) }
        guard d.pass else { return (false, ()) }
        if let b = d.button, b != e.button {
            // Swapped buttons: the same event as the other button (H-A6.9).
            let newType: CGEventType
            switch (kind, b) {
            case (.down, 0): newType = .leftMouseDown
            case (.down, 1): newType = .rightMouseDown
            case (.up, 0): newType = .leftMouseUp
            case (.up, 1): newType = .rightMouseUp
            case (.dragged, 0): newType = .leftMouseDragged
            case (.dragged, 1): newType = .rightMouseDragged
            default: newType = type
            }
            event.type = newType
            event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(b))
        }
        if kind == .scroll, let m = mouse { return (m.shape(event, mods: Mods(cgFlags: event.flags.rawValue), device: e.device), ()) }
        return (true, ())
    }

    /// NSEvent.EventType.pressure: Force Touch stages, from trackpads that have them.
    static let pressureType: UInt32 = 34

    /// A pressure stage through the engine (also used by the self-test).
    func touchPressure(_ stage: Int) {
        for c in engine.touchPressure(stage: stage, time: ProcessInfo.processInfo.systemUptime) { dispatch(c) }
        reschedule()
    }

    /// One mouse event through the engine (also used by the self-test, with no tap).
    @discardableResult
    func handleMouse(_ e: MouseEvent) -> MouseDecision {
        if e.kind == .down || e.kind == .up { model.lastKeySeen = Date() }
        let d = engine.handleMouse(e)
        for c in d.commands { dispatch(c) }
        reschedule()
        return d
    }

    /// A mouse press: returns the modifiers our holds add to the click (also used by the self-test).
    @discardableResult
    func mouseDown() -> Mods {
        guard engine.hasMouseInterest || engine.state.oneShotMods != [] else { return [] }
        let (m, cmds) = engine.mouseDown(time: ProcessInfo.processInfo.systemUptime)
        for c in cmds { dispatch(c) }
        reschedule()
        return m
    }

    /// Mode, virtual key and caps word calls from actions; their commands go out like the engine's own.
    func engineCall(_ body: (Engine, TimeInterval) -> [EngineCommand]) {
        for c in body(engine, ProcessInfo.processInfo.systemUptime) { dispatch(c) }
        reschedule()
    }

    private func dispatch(_ c: EngineCommand) {
        if case .post(let s) = c { System.post(s, filtered: false); return }
        if case .stateChanged = c { model.engineState = engine.state }
        // Mouse buttons from remapped keys go out at once, so a held key holds the button (H-A2.19).
        if case .mouse(let b, let down) = c { System.mouse(b, down: down); return }
        if System.selfTest { onCommand?(c) } else { DispatchQueue.main.async { self.onCommand?(c) } }
    }

    // MARK: Timers (long press, repeat, only-once taps, holds)

    func reschedule() {
        timer?.cancel(); timer = nil
        guard let deadline = engine.nextDeadline, !System.selfTest else { return }
        let delay = max(0, deadline - ProcessInfo.processInfo.systemUptime)
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + delay, leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in self?.fireTimers(now: ProcessInfo.processInfo.systemUptime) }
        t.resume()
        timer = t
    }

    func fireTimers(now: TimeInterval) {
        for c in engine.tick(now) { dispatch(c) }
        reschedule()
    }

    // MARK: Watching

    private func startPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.poll() }
    }

    /// Every 2 s: Accessibility still granted, tap still on, Secure Input, stuck modifiers.
    func poll() {
        let granted = System.accessibilityGranted
        if granted != model.accessibility {
            model.accessibility = granted
            if !granted { model.add(.warning, L("Accessibility was turned off for Grabwell Hotkeys; hotkeys stop until it's back on.")) }
        }
        if let t = tap, !CGEvent.tapIsEnabled(tap: t) { CGEvent.tapEnable(tap: t, enable: true); model.tapRestarts += 1 }
        if granted && tap == nil && model.tapNeeded { createTap() }
        checkKeyboards()
        enforceLocks()
        checkSecureInput()
        checkStuck(now: ProcessInfo.processInfo.systemUptime)
        model.checkExternalChange()
    }

    /// Names the app holding Secure Input, once per app, instead of failing silently (H-A1.60).
    func checkSecureInput() {
        let (on, app) = System.secureInput()
        let name = app?.localizedName ?? System.testSecureInput ?? (on ? L("another app") : nil)
        let changed = model.secureInputOn != on
        model.secureInputOn = on
        model.secureInputApp = on ? name : nil
        // The Hyper key's Secure Input fallback swaps the system mapping while Secure Input is on (H-A2.30).
        if changed, model.doc.settings.hyper.secureInputFallback != nil { reload() }
        guard on, let name, name != lastSecureNotice else { if !on { lastSecureNotice = nil }; return }
        lastSecureNotice = name
        model.add(.warning, String(format: L("Secure Input is on in %@: macOS hides keys from all hotkey apps until it's off."), name))
        Feedback.shared.hud(String(format: L("Hotkeys paused by Secure Input in %@"), name), model: model)
    }

    private func trackStuck(_ e: KeyEvent) {
        let m = e.mods.subtracting([.capsLock, .fn])
        if m.isEmpty { modsSince = nil; stuckWarned = false; stuckCleared = false; return }
        if e.kind != .flags { modsSince = (m, e.time); return }  // used with a key: not stuck
        if modsSince?.0 != m { modsSince = (m, e.time) }
    }

    /// A modifier held 10 s with nothing else typed usually means a stuck key (H-A10.26). macOS is asked too: when it
    /// says the key is up, the release was missed and held keys are forgotten; after the idle limit in Settings ▸ App &
    /// Updates (60 s by default) they're forgotten anyway (M15, H-A11.76).
    func checkStuck(now: TimeInterval) {
        guard let (m, since) = modsSince else { return }
        let osHeld = System.selfTest ? !stuckReleasedForTest : System.heldModifiers.intersection(m) == m
        guard osHeld else {
            if now - since > 2 {
                engine.reset()
                model.add(.info, String(format: L("%@ was released without the app seeing it; held keys were reset."), m.glyphs()))
            }
            modsSince = nil; stuckWarned = false; stuckCleared = false
            return
        }
        if !stuckWarned, now - since > 10 {
            stuckWarned = true
            Feedback.shared.hud(String(format: L("%@ seems stuck: press and release it"), m.glyphs()), model: model)
            model.add(.warning, String(format: L("%@ held for over 10 seconds."), m.glyphs()))
        }
        let limit = model.doc.settings.ship.stuckClearSeconds
        if limit > 0, !stuckCleared, now - since > Double(limit) {
            stuckCleared = true
            engine.reset()
            model.add(.warning, String(format: L("%@ held for %d s with nothing typed: held keys were reset."), m.glyphs(), limit))
        }
    }
    /// The self-test's stand-in for macOS saying the keys are up.
    var stuckReleasedForTest = false

    /// A keyboard plugged in or out: forget held keys (H-A11.78) and write the mapping again for the new set
    /// (per-keyboard lists, H-A2.42). Also refreshes the other-tools notice (H-A11.65).
    func checkKeyboards() {
        let now = System.keyboards()
        model.knownTools = System.knownTools()
        guard now != model.keyboards else { return }
        let added = now.filter { !model.keyboards.contains($0) }, gone = model.keyboards.filter { !now.contains($0) }
        model.keyboards = now
        engine.reset()
        for k in added { model.add(.info, String(format: L("Keyboard connected: %@."), k.name)) }
        for k in gone { model.add(.info, String(format: L("Keyboard disconnected: %@. Held keys were reset."), k.name)) }
        keys.reapply()
        reload()
    }

    /// After sleep: forget half-seen presses and re-apply the key mapping, which macOS may have dropped.
    func didWake() {
        engine.reset()
        keys.reapply()
        reload()
        model.add(.info, L("Woke from sleep: hotkeys reset."))
    }
}

private func tapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let host = Unmanaged<EngineHost>.fromOpaque(refcon).takeUnretainedValue()
    return host.handleTapEvent(type, event)
}

