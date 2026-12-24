import AppKit
import HotkeyCore
import Observation

/// Reads the trackpads while a gesture, a "fingers on the trackpad" condition, Magic Mouse taps or Live View need
/// them, and passes every frame to the engine (M12).
///
/// Timers: while reading, the list of surfaces is checked every 15 s, so a Magic Trackpad or Magic Mouse connected
/// later is picked up; after the Mac wakes, reading starts again 2 s later ("Start again after waking", on by
/// default). Both stop when nothing needs the trackpads.
@Observable
final class TrackpadController {
    @ObservationIgnored weak var controller: AppController?
    /// The fingers on the trackpad now, for conditions (read by the context readers).
    static var resting = RestingFingers()

    struct Line: Identifiable, Equatable {
        let id = UUID()
        let time: Date
        let text: String
        let fired: Bool
    }
    /// The last 50 recognised gestures (H-A4.31).
    private(set) var history: [Line] = []
    /// The latest frame, kept only while Live View is open (H-A6.66).
    private(set) var liveFrame: TouchFrame?
    private(set) var liveSeen = ""
    var liveOpen = false { didSet { if liveOpen != oldValue { reload() } } }
    private(set) var running = false
    private(set) var devices: [TouchDeviceKind] = []
    @ObservationIgnored private var rescan: Timer?
    @ObservationIgnored private var wake: NSObjectProtocol?
    @ObservationIgnored private var count = 0
    /// Self-test: the surfaces "connected".
    @ObservationIgnored var testDevices: [TouchDeviceKind] = [.builtIn]

    init(controller: AppController) { self.controller = controller }

    var available: Bool { System.selfTest || Multitouch.shared.available }

    var needed: Bool {
        guard let c = controller else { return false }
        return c.host.engine.touchNeeded || (liveOpen && c.model.doc.settings.trackpad.enabled)
    }

    func reload() {
        if needed { start() } else { stop() }
    }

    private func start() {
        if System.selfTest {
            if !running { System.record("trackpads: reading") }
            running = true; devices = testDevices
            return
        }
        guard !running else { return }
        guard Multitouch.shared.available else { return }
        Multitouch.shared.onFrame = { [weak self] f in self?.feed(f) }
        Multitouch.shared.start()
        running = Multitouch.shared.running
        devices = Multitouch.shared.devices
        count = Multitouch.shared.deviceCount()
        rescan = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.checkDevices() }
        wake = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.controller?.model.doc.settings.trackpad.relaunchAfterWake ?? true else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.restart() }
        }
    }

    private func stop() {
        if System.selfTest {
            if running { System.record("trackpads: stopped") }
            running = false
            return
        }
        guard running else { return }
        Multitouch.shared.stop()
        Multitouch.shared.onFrame = nil
        rescan?.invalidate(); rescan = nil
        if let w = wake { NSWorkspace.shared.notificationCenter.removeObserver(w) }
        wake = nil
        running = false
        Self.resting = RestingFingers()
        controller?.host.engine.touchReset()
    }

    func restart() {
        stop()
        reload()
    }

    private func checkDevices() {
        let n = Multitouch.shared.deviceCount()
        if n != count { restart() }
    }

    private var externalTrackpad: Bool {
        (System.selfTest ? testDevices : devices).contains { $0 == .magicTrackpad || $0 == .other }
    }

    /// One frame: to the engine, then the history and Live View.
    func feed(_ f: TouchFrame) {
        guard let c = controller else { return }
        if c.model.doc.settings.trackpad.ignoreBuiltInWithExternal, f.kind == .builtIn, externalTrackpad { return }
        if liveOpen { liveFrame = f }
        var res = TouchResult()
        c.host.engineCall { e, _ in res = e.handleTouch(f); return res.commands }
        Self.resting = c.host.engine.restingFingers
        for seen in res.recognised where seen.worthKeeping {
            let text = seen.event.label + (seen.event.device == .builtIn ? "" : " (\(L(seen.event.device.label)))")
            if c.model.doc.settings.trackpad.keepHistory {
                history.append(Line(time: Date(), text: text, fired: seen.fired))
                if history.count > 50 { history.removeFirst(history.count - 50) }
            }
            if liveOpen { liveSeen = text }
        }
    }

    func clearHistory() { history = [] }
}
