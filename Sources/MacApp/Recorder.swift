import AppKit
import HotkeyCore
import SwiftUI
import UniformTypeIdentifiers

/// Records keys and mouse into a macro, and plays recordings back (M11: H-A8.1–H-A8.21, H-A5.211).
final class Recorder {
    static let shared = Recorder()
    @Observable final class State {
        var recording = false
        var countdown = 0
        var events = 0
        var quick = false
        var playing = false
    }
    let state = State()
    private var started: TimeInterval = 0
    private var events: [RecEvent] = []
    private weak var controller: AppController?
    private var panel: NSPanel?
    private var lastClick: (button: Int, at: CGPoint, time: TimeInterval, count: Int)?
    private var stopPlaying = false
    private var frontFrame: CGRect?
    private var offset = CGPoint.zero

    // MARK: Recording

    /// Starts recording after the countdown; a quick recording replaces the quick macro when stopped.
    func start(_ c: AppController, quick: Bool) {
        guard !state.recording, state.countdown == 0 else { return }
        controller = c
        state.quick = quick
        let s = c.model.doc.settings.macros.recorder
        if System.selfTest || s.countdownS <= 0 { return begin(c) }
        showPanel(c)
        state.countdown = s.countdownS
        func tick() {
            guard state.countdown > 0 else { return }
            if s.sounds { NSSound(named: "Tink")?.play() }
            state.countdown -= 1
            if state.countdown == 0 { begin(c) } else { DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: tick) }
        }
        tick()
    }

    func toggleQuick(_ c: AppController) {
        if state.recording { stop(save: true) } else { start(c, quick: true) }
    }

    private func begin(_ c: AppController) {
        events = []
        state.events = 0
        state.recording = true
        started = ProcessInfo.processInfo.systemUptime
        frontFrame = System.selfTest ? nil : System.frontWindowFrame()
        let s = c.model.doc.settings.macros.recorder
        if System.selfTest { System.record("recording started\(state.quick ? " (quick)" : "")") }
        else {
            if s.sounds { NSSound(named: "Pop")?.play() }
            showPanel(c)
        }
        c.host.keyWatchers["recorder"] = { [weak self] e, _ in self?.feedKey(e) }
        c.host.mouseSink = { [weak self] type, ev in self?.feedMouse(type, ev) }
        c.status?.refresh()
    }

    /// A key seen while recording (the self-test calls it directly).
    func feedKey(_ e: KeyEvent) {
        guard state.recording, e.origin != .ours, case .code(let code) = e.key else { return }
        let t = e.time - started
        switch e.kind {
        case .down: if !e.isRepeat { add(t, .key(code: code, down: true, mods: Mods(cgFlags: e.flags), chars: e.chars)) }
        case .up: add(t, .key(code: code, down: false, mods: Mods(cgFlags: e.flags), chars: nil))
        case .flags: break  // modifiers go with the keys they change
        }
    }

    private func feedMouse(_ type: CGEventType, _ ev: CGEvent) {
        guard state.recording, let c = controller else { return }
        // Clicks on the recorder's own panel aren't part of the macro.
        if let p = panel, p.isVisible, let main = NSScreen.screens.first {
            let flipped = CGPoint(x: ev.location.x, y: main.frame.maxY - ev.location.y)
            if p.frame.contains(flipped) { return }
        }
        let s = c.model.doc.settings.macros.recorder
        let at = ev.location
        let b = Int(ev.getIntegerValueField(.mouseEventButtonNumber))
        feedMouse(type, at: at, button: b, scroll: (ev.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2), ev.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)),
                  time: ProcessInfo.processInfo.systemUptime, settings: s)
    }

    func feedMouse(_ type: CGEventType, at: CGPoint, button b: Int, scroll: (Double, Double) = (0, 0), time: TimeInterval, settings s: RecorderSettings) {
        guard state.recording else { return }
        let t = time - started
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            var n = 1
            if let l = lastClick, l.button == b, time - l.time < System.doubleClickInterval, hypot(l.at.x - at.x, l.at.y - at.y) < 5 { n = l.count + 1 }
            lastClick = (b, at, time, n)
            add(t, .button(b, down: true, x: at.x, y: at.y, clicks: n))
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            add(t, .button(b, down: false, x: at.x, y: at.y, clicks: lastClick?.count ?? 1))
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            add(t, .drag(b, x: at.x, y: at.y))
        case .mouseMoved:
            if s.recordMoves { add(t, .move(x: at.x, y: at.y)) }
        case .scrollWheel:
            if s.recordScroll { add(t, .scroll(dx: scroll.0, dy: scroll.1)) }
        default: break
        }
    }

    private func add(_ t: Double, _ k: RecEvent.Kind) {
        events.append(RecEvent(at: max(0, t), k))
        state.events = events.count
    }

    /// Stops; with `save` the recording becomes a new hotkey (or the quick recording).
    func stop(save: Bool) {
        guard let c = controller else { return }
        if state.countdown > 0 { state.countdown = 0; hidePanel(); return }
        guard state.recording else { return }
        state.recording = false
        c.host.keyWatchers["recorder"] = nil
        c.host.mouseSink = nil
        hidePanel()
        let s = c.model.doc.settings.macros.recorder
        if s.sounds, !System.selfTest { NSSound(named: "Bottle")?.play() }
        c.status?.refresh()
        guard save else { if System.selfTest { System.record("recording cancelled") }; return }
        var rec = Recording(name: "", events: events)
        rec = RecordingTools.simplify(rec)
        if s.collapseTyping { rec = RecordingTools.collapseTyping(rec) }
        if !s.absoluteClicks, let f = frontFrame, f == System.frontWindowFrame() { rec = RecordingTools.relative(rec, to: f); rec.relativeToWindow = true }
        if System.selfTest { System.record("recorded \(rec.events.count) events: " + rec.events.map(\.label).joined(separator: " | ")) }
        guard !rec.events.isEmpty else { return c.model.add(.info, L("Nothing was recorded.")) }
        if state.quick {
            rec.name = L("Quick recording")
            c.model.change { $0.settings.macros.quick = rec }
            Feedback.shared.hud(String(format: L("Quick recording saved (%d events)"), rec.events.count), model: c.model)
            return
        }
        rec.name = String(format: L("Recording %@"), Date().formatted(date: .abbreviated, time: .shortened))
        let id = c.model.newItem()
        let named = rec
        c.model.change { d in
            guard let i = d.items.firstIndex(where: { $0.id == id }) else { return }
            d.items[i].name = named.name
            d.items[i].actions = [ActionStep(.macro(.play(named)))]
        }
        c.model.add(.info, String(format: L("“%@” was added with %d events."), rec.name, rec.events.count))
    }

    // MARK: Playing

    /// Plays a recording; Esc stops it (H-A8.15).
    func play(_ r: Recording, _ c: AppController, run: MacroRun?, done: @escaping () -> Void) {
        let sched = RecordingTools.schedule(r)
        guard !sched.isEmpty else { return done() }
        // Clicks recorded relative to a window land relative to the front window now.
        offset = r.relativeToWindow ? (System.selfTest ? .zero : (System.frontWindowFrame()?.origin ?? .zero)) : .zero
        let loops = max(1, r.loops)
        if System.selfTest {
            for _ in 0..<loops { for e in sched { post(e.kind) } }
            return done()
        }
        stopPlaying = false
        state.playing = true
        c.host.keyWatchers["player"] = { [weak self] e, _ in if e.origin == .hardware, e.kind == .down, e.key == .code(53) { self?.stopPlaying = true } }
        var loop = 0
        func finish() { state.playing = false; c.host.keyWatchers["player"] = nil; done() }
        func runLoop() {
            let start = DispatchTime.now()
            var i = 0
            func next() {
                if stopPlaying || run?.signal != nil { return finish() }
                guard i < sched.count else {
                    loop += 1
                    return loop < loops ? runLoop() : finish()
                }
                let e = sched[i]; i += 1
                DispatchQueue.main.asyncAfter(deadline: start + e.at) { [weak self] in
                    guard let self, !self.stopPlaying else { return finish() }
                    self.post(e.kind); next()
                }
            }
            next()
        }
        runLoop()
    }

    private func post(_ k: RecEvent.Kind) {
        switch k {
        case .key(let code, let down, let mods, _):
            System.post([Synth(down ? .down : .up, .code(code), mods)])
        case .button(let b, let down, let x, let y, let n):
            System.postMouse([MouseSynth(down ? .down : .up, b, at: CGPoint(x: x + offset.x, y: y + offset.y))], clickCount: n)
        case .move(let x, let y): System.movePointer(CGPoint(x: x + offset.x, y: y + offset.y), dragging: false)
        case .drag(_, let x, let y): System.movePointer(CGPoint(x: x + offset.x, y: y + offset.y), dragging: true)
        case .scroll(let dx, let dy):
            if System.selfTest { return System.record("scroll \(Int(dx)),\(Int(dy))") }
            guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0) else { return }
            e.setIntegerValueField(.eventSourceUserData, value: ourEventMark)
            e.post(tap: .cghidEventTap)
        case .text(let t): System.type(t)
        }
    }

    // MARK: Files (.ghmacro)

    static let fileType = UTType(exportedAs: "com.grabwell.hotkeys.macro", conformingTo: .json)

    static func export(_ r: Recording) {
        let p = NSSavePanel()
        p.nameFieldStringValue = (r.name.isEmpty ? L("Recording") : r.name) + ".ghmacro"
        p.allowedContentTypes = [fileType]
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let url = p.url, let data = try? JSONEncoder().encode(r) else { return }
        try? data.write(to: url)
    }

    static func load(_ url: URL) -> Recording? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Recording.self, from: d)
    }

    // MARK: Panel

    private func showPanel(_ c: AppController) {
        if System.selfTest { return }
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 64), styleMask: [.titled, .nonactivatingPanel, .utilityWindow], backing: .buffered, defer: false)
            p.title = L("Recording")
            p.level = .floating
            p.isFloatingPanel = true
            p.hidesOnDeactivate = false
            p.contentView = NSHostingView(rootView: RecorderPanel(state: state, stop: { [weak self] in self?.stop(save: true) }, cancel: { [weak self] in self?.stop(save: false) }))
            if let s = NSScreen.main?.visibleFrame { p.setFrameTopLeftPoint(NSPoint(x: s.maxX - 280, y: s.maxY - 20)) }
            panel = p
        }
        panel?.orderFrontRegardless()
    }
    private func hidePanel() { panel?.orderOut(nil) }
}

struct RecorderPanel: View {
    @Bindable var state: Recorder.State
    let stop: () -> Void
    let cancel: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(state.recording ? Color.red : Color.orange).frame(width: 10, height: 10)
            if state.countdown > 0 {
                Text(String(format: L("Starts in %d…"), state.countdown)).monospacedDigit()
            } else {
                Text(String(format: L("%d events"), state.events)).monospacedDigit()
            }
            Spacer()
            Button(L("Cancel"), action: cancel)
            Button(L("Stop"), action: stop).keyboardShortcut(.defaultAction)
        }
        .padding(12)
        .frame(width: 260)
    }
}
