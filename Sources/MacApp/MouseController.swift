import AppKit
import HotkeyCore
import IOKit
import IOKit.hid
import SwiftUI

/// The pointer side of M9: wheel events shaped and smoothed, autoscroll, mouse keys, clicks and moves from actions,
/// look-ups under the pointer, devices and battery, pointer speed, and the small windows (highlight, position,
/// gesture practice). Everything that would move or click goes through System, which records in the self-test.
final class MouseController {
    weak var c: AppController?
    var shaper = ScrollShaper()
    private var scroller = SmoothScroller()
    private var scrollTimer: Timer?
    private var scrollPhases = false
    private var scrollBegan = false
    private var lastFrame: TimeInterval = 0
    private(set) var autoscrollAnchor: CGPoint?
    private var autoscrollTimer: Timer?
    private var autoscrollPanel: NSPanel?
    private struct Mover { var dir: Direction4; var speed: PointerSpeed; var start: TimeInterval }
    private var movers: [UUID: Mover] = [:]
    private var moveTimer: Timer?
    private var heldClicks: [UUID: (Int, Mods)] = [:]
    private(set) var clickLocked = false
    private var saved: [String: CGPoint] = [:]
    private var originalAcceleration: String?
    private var appliedPointer: (Double?, Bool)?
    private var batteryTimer: Timer?
    private var warned: Set<String> = []

    init(_ c: AppController) { self.c = c }

    var settings: MouseSettings { c?.model.doc.settings.mouse ?? MouseSettings() }

    // MARK: Screens

    /// Screens for hot corners and edges, with the notch where there is one.
    func screens() -> MouseScreens {
        guard let c else { return MouseScreens() }
        var s = MouseScreens(frames: c.windowManager.sys.screens().map(\.frame))
        if !System.selfTest {
            let h = NSScreen.screens.first?.frame.height ?? 0
            for scr in NSScreen.screens where scr.safeAreaInsets.top > 0 {
                guard let l = scr.auxiliaryTopLeftArea, let r = scr.auxiliaryTopRightArea else { continue }
                let notch = CGRect(x: l.maxX, y: h - scr.frame.maxY, width: r.minX - l.maxX, height: scr.safeAreaInsets.top)
                if notch.width > 0 { s.notches.append(notch) }
            }
            s.menuBarHeight = NSApp.mainMenu?.menuBarHeight ?? 25
        } else {
            s.notches = System.testNotches
        }
        return s
    }

    // MARK: Wheel events (H-A6.17–H-A6.22)

    /// Shapes one wheel event from the tap; returns false to swallow it (it may have been changed in place).
    func shape(_ e: CGEvent, mods: Mods, device: String?) -> Bool {
        let input = ScrollInput(lineY: e.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1), lineX: e.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2),
                                pointY: e.getDoubleValueField(.scrollWheelEventPointDeltaAxis1), pointX: e.getDoubleValueField(.scrollWheelEventPointDeltaAxis2),
                                continuous: e.getIntegerValueField(.scrollWheelEventIsContinuous) != 0, mods: mods,
                                app: NSWorkspace.shared.frontmostApplication?.bundleIdentifier, device: device, time: ProcessInfo.processInfo.systemUptime)
        let r = shaper.shape(input, settings)
        switch r.kind {
        case .pass: return true
        case .swallow: return false
        case .zoom(let n):
            zoom(n); return false
        case .replace:
            if r.smoothY != 0 || r.smoothX != 0 { smooth(y: r.smoothY, x: r.smoothX, phases: r.phases) }
            if r.lineY == 0 && r.lineX == 0 && r.pointY == 0 && r.pointX == 0 { return false }
            if r.lineY == 0 && r.lineX == 0 {
                System.postScroll(points: r.pointY, r.pointX); return false
            }
            e.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: r.lineY)
            e.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: r.lineX)
            e.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: Int64(r.lineY.rounded(r.lineY > 0 ? .up : .down)))
            e.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: Int64(r.lineX.rounded(r.lineX > 0 ? .up : .down)))
            e.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(r.pointY))
            e.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(r.pointX))
            return true
        }
    }

    /// The self-test's way in: what shaping a wheel turn would post.
    func shapeForTest(_ i: ScrollInput) -> ScrollResult {
        let r = shaper.shape(i, settings)
        if case .zoom(let n) = r.kind { zoom(n) }
        if r.smoothY != 0 || r.smoothX != 0 { smooth(y: r.smoothY, x: r.smoothX, phases: r.phases) }
        return r
    }

    private func zoom(_ n: Int) {
        guard n != 0 else { return }
        let code: UInt16 = n > 0 ? 24 : 27   // = and -
        System.post([Synth(.down, .code(code), .leftCommand), Synth(.up, .code(code), .leftCommand)])
    }

    func smooth(y: Double, x: Double, phases: Bool) {
        scroller.durationMs = settings.smooth.durationMs
        scroller.add(y: y, x: x)
        scrollPhases = phases
        if System.selfTest {
            System.record("smooth scroll \(Int(y)) \(Int(x))" + (phases ? " phases" : ""))
            return
        }
        guard scrollTimer == nil else { return }
        lastFrame = ProcessInfo.processInfo.systemUptime
        let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in self?.scrollFrame() }
        RunLoop.main.add(t, forMode: .common)
        scrollTimer = t
    }

    private func scrollFrame() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(now - lastFrame, 0.05)
        lastFrame = now
        let (y, x) = scroller.step(dt)
        if y != 0 || x != 0 {
            let phase: Int64? = scrollPhases ? (scrollBegan ? 2 : 1) : nil
            scrollBegan = true
            System.postScroll(points: Double(y), Double(x), phase: phase)
        }
        if scroller.idle {
            if scrollPhases && scrollBegan { System.postScroll(points: 0, 0, phase: 4) }
            scrollBegan = false
            scrollTimer?.invalidate(); scrollTimer = nil
        }
    }

    // MARK: Engine pointer commands

    func handle(_ cmd: PointerCommand) {
        switch cmd {
        case .autoscroll(let anchor): setAutoscroll(anchor)
        case .scroll(let dx, let dy): System.postScroll(points: dy, dx)
        }
    }

    /// Autoscroll: the farther the pointer from the anchor, the faster it scrolls (H-A6.24).
    func setAutoscroll(_ anchor: CGPoint?) {
        autoscrollAnchor = anchor
        autoscrollTimer?.invalidate(); autoscrollTimer = nil
        autoscrollPanel?.orderOut(nil)
        if System.selfTest { return System.record(anchor.map { "autoscroll on \(Int($0.x)),\(Int($0.y))" } ?? "autoscroll off") }
        guard let a = anchor else { return }
        let p = autoscrollPanel ?? Overlay.panel()
        autoscrollPanel = p
        let size: CGFloat = 34
        p.contentView = NSHostingView(rootView: ZStack {
            Circle().fill(.regularMaterial)
            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right").font(.system(size: 14, weight: .semibold))
        }.frame(width: size, height: size))
        let h = NSScreen.screens.first?.frame.height ?? 0
        p.setFrame(NSRect(x: a.x - size / 2, y: h - a.y - size / 2, width: size, height: size), display: true)
        p.orderFrontRegardless()
        var last = ProcessInfo.processInfo.systemUptime
        var carry = (x: 0.0, y: 0.0)
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            guard let self, let a = self.autoscrollAnchor, let c = self.c else { return }
            let now = ProcessInfo.processInfo.systemUptime, dt = min(now - last, 0.05)
            last = now
            let p = c.windowManager.sys.pointer()
            let v = PointerMotion.autoscroll(dx: p.x - a.x, dy: p.y - a.y)
            carry.x += -v.x * dt; carry.y += -v.y * dt
            let wy = carry.y.rounded(.towardZero), wx = carry.x.rounded(.towardZero)
            carry.y -= wy; carry.x -= wx
            if wy != 0 || wx != 0 { System.postScroll(points: wy, wx) }
        }
        RunLoop.main.add(t, forMode: .common)
        autoscrollTimer = t
    }

    // MARK: Actions

    /// Carries out a pointer action; `done` gets an error message or nil.
    func perform(_ p: PointerAction, item: Item, done: @escaping (String?) -> Void) {
        guard let c else { return done(nil) }
        let sys = c.windowManager.sys
        switch p {
        case .move(let d, let speed, let held):
            if held {
                movers[item.id] = Mover(dir: d, speed: speed, start: ProcessInfo.processInfo.systemUptime)
                if System.selfTest { System.record("pointer move \(d.rawValue) held") } else { startMover() }
            } else {
                let at = sys.pointer()
                let s = speed.step
                let to = CGPoint(x: at.x + (d == .left ? -s : d == .right ? s : 0), y: at.y + (d == .up ? -s : d == .down ? s : 0))
                System.movePointer(to, dragging: clickLocked)
            }
        case .moveTo(let spot):
            guard let to = point(spot) else { return done(L("That place isn't on screen right now.")) }
            System.movePointer(to, dragging: clickLocked)
        case .click(let b, let n, let mods, let phase):
            let at = sys.pointer()
            switch phase {
            case .click: System.click(b, count: max(1, n), mods: mods, at: at)
            case .down: System.postMouse([MouseSynth(.down, b, at: at, mods: mods)])
            case .up: System.postMouse([MouseSynth(.up, b, at: at, mods: mods)])
            case .hold:
                System.postMouse([MouseSynth(.down, b, at: at, mods: mods)])
                heldClicks[item.id] = (b, mods)
            }
        case .clickLock(let s):
            let on = s == .toggle ? !clickLocked : s == .on
            guard on != clickLocked else { return done(nil) }
            clickLocked = on
            System.postMouse([MouseSynth(on ? .down : .up, 0, at: sys.pointer())])
            Feedback.shared.hud(on ? L("Click lock on") : L("Click lock off"), model: c.model)
        case .scroll(let d, let amount, let unit, let smoothly):
            let lines = unit == .pages ? amount * 20 : amount
            let sign: Double = d == .up || d == .left ? 1 : -1
            let vertical = d == .up || d == .down
            if smoothly || unit == .pixels {
                let pts = unit == .pixels ? amount * sign : lines * sign * 12
                if smoothly { smooth(y: vertical ? pts : 0, x: vertical ? 0 : pts, phases: false) }
                else { System.postScroll(points: vertical ? pts : 0, vertical ? 0 : pts) }
            } else {
                System.postScroll(lines: vertical ? lines * sign : 0, vertical ? 0 : lines * sign)
            }
        case .save(let name):
            saved[name] = sys.pointer()
            if System.selfTest { System.record("pointer saved \(name)") }
        case .restore(let name):
            guard let at = saved[name] else { return done(L("No pointer position has been remembered yet.")) }
            System.movePointer(at, dragging: clickLocked)
        case .highlight:
            highlight(sys.pointer())
        case .positionWindow:
            PointerPositionWindow.shared.toggle(c)
        case .copyPosition:
            let at = sys.pointer()
            System.clipboardText = "\(Int(at.x)), \(Int(at.y))"
        case .autoscroll(let s):
            let on = s == .toggle ? autoscrollAnchor == nil : s == .on
            setAutoscroll(on ? sys.pointer() : nil)
        case .scrollBlock(let s):
            shaper.block = s == .toggle ? !shaper.block : s == .on
            c.host.ensureTap()
            Feedback.shared.hud(shaper.block ? L("Scrolling blocked") : L("Scrolling back on"), model: c.model)
        case .axisLock(let a, let s):
            let on = s == .toggle ? shaper.axisLock != a : s == .on
            shaper.axisLock = on ? a : nil
            c.host.ensureTap()
            Feedback.shared.hud(on ? L(a.label) : L("Scrolling both ways"), model: c.model)
        case .speed(let v):
            c.model.change { $0.settings.mouse.pointerSpeed = v }
            Feedback.shared.hud(v.map { String(format: L("Pointer speed %@"), $0.formatted()) } ?? L("Pointer speed: the system's"), model: c.model)
        case .acceleration(let s):
            let on = s == .toggle ? !settings.pointerAcceleration : s == .on
            c.model.change { $0.settings.mouse.pointerAcceleration = on }
            Feedback.shared.hud(on ? L("Pointer acceleration on") : L("Pointer acceleration off"), model: c.model)
        case .snapTo(let target, let back):
            guard let r = System.windowButtonFrame(target) else { return done(String(format: L("The front window has no %@."), L(target.label))) }
            let from = sys.pointer(), to = CGPoint(x: r.midX, y: r.midY)
            System.movePointer(to, dragging: false)
            if back {
                System.click(0, count: 1, mods: [], at: to)
                System.movePointer(from, dragging: false)
            }
        case .battery:
            let list = System.mouseBatteries()
            let text = list.isEmpty ? L("No mouse or trackpad reports its battery.") : list.map { "\($0.name): \($0.percent)%" }.joined(separator: "\n")
            Feedback.shared.hud(text, model: c.model, seconds: 3)
        case .practiceGestures:
            c.windows.showGesturePractice()
        }
        done(nil)
    }

    /// The trigger of a held action was released: stop moving, let go of the button.
    func released(_ id: UUID) {
        if movers.removeValue(forKey: id) != nil {
            if System.selfTest { System.record("pointer stop") }
            if movers.isEmpty { moveTimer?.invalidate(); moveTimer = nil }
        }
        if let (b, mods) = heldClicks.removeValue(forKey: id), let c {
            System.postMouse([MouseSynth(.up, b, at: c.windowManager.sys.pointer(), mods: mods)])
        }
    }

    /// Mouse keys while held: speeds up, and two directions at once go diagonally (H-A6.33).
    private func startMover() {
        guard moveTimer == nil else { return }
        var last = ProcessInfo.processInfo.systemUptime
        var carry = CGPoint.zero
        let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
            guard let self, let c = self.c else { return }
            let now = ProcessInfo.processInfo.systemUptime, dt = min(now - last, 0.05)
            last = now
            var v = CGPoint.zero
            for m in self.movers.values {
                let s = PointerMotion.mouseKeys(m.speed, heldFor: now - m.start)
                switch m.dir {
                case .left: v.x -= s
                case .right: v.x += s
                case .up: v.y -= s
                case .down: v.y += s
                }
            }
            if v.x != 0 && v.y != 0 { v.x *= 0.7071; v.y *= 0.7071 }
            carry.x += v.x * dt; carry.y += v.y * dt
            let dx = carry.x.rounded(.towardZero), dy = carry.y.rounded(.towardZero)
            carry.x -= dx; carry.y -= dy
            guard dx != 0 || dy != 0 else { return }
            let at = c.windowManager.sys.pointer()
            System.movePointer(CGPoint(x: at.x + dx, y: at.y + dy), dragging: self.clickLocked)
        }
        RunLoop.main.add(t, forMode: .common)
        moveTimer = t
    }

    /// A spot's point: the screen under the pointer, the front window, or a control of it (H-A5.159).
    func point(_ spot: PointerSpot) -> CGPoint? {
        guard let c else { return nil }
        let sys = c.windowManager.sys
        let at = sys.pointer()
        let screens = sys.screens()
        guard let screen = (screens.first { $0.frame.contains(at) } ?? screens.first)?.frame else { return nil }
        let window = sys.frontWindow().flatMap { sys.frame($0) }
        let element = spot.anchor.usesElement ? System.elementFrame(spot.anchor) : nil
        return spot.point(screen: screen, window: window, element: element)
    }

    func highlight(_ at: CGPoint) {
        if System.selfTest { return System.record("highlight \(Int(at.x)),\(Int(at.y))") }
        let h = NSScreen.screens.first?.frame.height ?? 0
        let p = Overlay.panel()
        let size: CGFloat = 180
        let state = HighlightState()
        p.contentView = NSHostingView(rootView: HighlightView(state: state).frame(width: size, height: size))
        p.setFrame(NSRect(x: at.x - size / 2, y: h - at.y - size / 2, width: size, height: size), display: true)
        p.orderFrontRegardless()
        withAnimation(.easeOut(duration: 0.8)) { state.shrunk = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { p.orderOut(nil) }
    }

    // MARK: Pointer speed (H-A5.165, H-A6.26)

    /// Applies the pointer speed and acceleration settings; puts the system's back when they're cleared.
    func applyPointerSettings() {
        let s = settings
        let want: (Double?, Bool) = (s.pointerSpeed, s.pointerAcceleration)
        if let a = appliedPointer, a.0 == want.0, a.1 == want.1 { return }
        appliedPointer = want
        if want.0 == nil && want.1 {
            if let o = originalAcceleration { System.setPointerAcceleration(raw: o); originalAcceleration = nil }
            return
        }
        if originalAcceleration == nil { originalAcceleration = System.pointerAccelerationRaw() ?? "45056" }
        let speed = want.0 ?? (Double(originalAcceleration ?? "") ?? 45056) / 65536
        System.setPointerAcceleration(raw: want.1 ? String(Int(max(0, min(speed, 3)) * 65536)) : "-65536")
    }

    func restorePointer() {
        if let o = originalAcceleration { System.setPointerAcceleration(raw: o); originalAcceleration = nil }
        if clickLocked, let c { System.postMouse([MouseSynth(.up, 0, at: c.windowManager.sys.pointer())]); clickLocked = false }
        for id in Array(heldClicks.keys) { released(id) }
    }

    // MARK: Battery (H-A6.37)

    func startBatteryWatch() {
        batteryTimer?.invalidate(); batteryTimer = nil
        guard settings.batteryWarnPercent > 0, !System.selfTest else { return }
        let t = Timer(timeInterval: 600, repeats: true) { [weak self] _ in self?.checkBatteries() }
        RunLoop.main.add(t, forMode: .common)
        batteryTimer = t
        checkBatteries()
    }

    /// A notice once per device when its battery falls to the warning level.
    func checkBatteries() {
        guard let c else { return }
        let level = settings.batteryWarnPercent
        for b in System.mouseBatteries() {
            if b.percent <= level, !warned.contains(b.name) {
                warned.insert(b.name)
                let text = String(format: L("%@ battery is low (%d%%)"), b.name, b.percent)
                c.model.add(.warning, text); Feedback.shared.hud(text, model: c.model, seconds: 3)
            } else if b.percent > level + 5 { warned.remove(b.name) }
        }
    }
}

// MARK: - Overlays and small windows

enum Overlay {
    static func panel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.level = .screenSaver
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        return p
    }
}

@Observable final class HighlightState { var shrunk = false }

struct HighlightView: View {
    let state: HighlightState
    var body: some View {
        Circle().stroke(Color.accentColor, lineWidth: 6)
            .scaleEffect(state.shrunk ? 0.15 : 1)
            .opacity(state.shrunk ? 0.2 : 1)
    }
}

@Observable final class PointerPositionState {
    enum Origin: String, CaseIterable { case screenTopLeft, screenBottomLeft, window }
    var origin = Origin.screenTopLeft
    var point = CGPoint.zero
    var lockAfter5 = false
    var locked = false
    var opened = Date()
}

/// A small window with the pointer's coordinates, from the main screen or the front window (H-A6.31).
final class PointerPositionWindow: NSObject, NSWindowDelegate {
    static let shared = PointerPositionWindow()
    private var panel: NSPanel?
    private var timer: Timer?
    let state = PointerPositionState()
    var isOpen: Bool { panel?.isVisible ?? false }

    func toggle(_ c: AppController) {
        if System.selfTest { return System.record(isOpen ? "position window closed" : "position window") }
        if isOpen { return close() }
        let p = panel ?? {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 130), styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
                            backing: .buffered, defer: true)
            p.title = L("Pointer Position"); p.level = .floating; p.delegate = self
            p.isReleasedWhenClosed = false
            return p
        }()
        panel = p
        state.opened = Date(); state.locked = false
        p.contentViewController = NSHostingController(rootView: PointerPositionView(state: state))
        p.center(); p.orderFrontRegardless()
        timer?.invalidate()
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self, weak c] _ in
            guard let self, let c else { return }
            if self.state.lockAfter5, Date().timeIntervalSince(self.state.opened) > 5 { self.state.locked = true }
            guard !self.state.locked else { return }
            let at = c.windowManager.sys.pointer()
            switch self.state.origin {
            case .screenTopLeft: self.state.point = at
            case .screenBottomLeft: self.state.point = CGPoint(x: at.x, y: (c.windowManager.sys.screens().first?.frame.height ?? 0) - at.y)
            case .window:
                let f = c.windowManager.sys.frontWindow().flatMap { c.windowManager.sys.frame($0) } ?? .zero
                self.state.point = CGPoint(x: at.x - f.minX, y: at.y - f.minY)
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    func close() { panel?.orderOut(nil); timer?.invalidate(); timer = nil }
    func windowWillClose(_ notification: Notification) { timer?.invalidate(); timer = nil }
}

struct PointerPositionView: View {
    @Bindable var state: PointerPositionState
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(Int(state.point.x)), \(Int(state.point.y))").font(.system(size: 26, weight: .medium, design: .monospaced))
            Picker(L("From"), selection: $state.origin) {
                Text(L("Main screen, top-left")).tag(PointerPositionState.Origin.screenTopLeft)
                Text(L("Main screen, bottom-left")).tag(PointerPositionState.Origin.screenBottomLeft)
                Text(L("Front window, top-left")).tag(PointerPositionState.Origin.window)
            }
            HStack {
                Toggle(L("Stop after 5 s"), isOn: $state.lockAfter5).toggleStyle(.checkbox)
                Spacer()
                Button(L("Copy")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("\(Int(state.point.x)), \(Int(state.point.y))", forType: .string)
                }
            }
        }
        .padding(12)
        .frame(minWidth: 240)
    }
}

// MARK: - System parts

extension System {
    static var testPlaces: [MousePlace] = []
    static var testNotches: [CGRect] = []
    static var testElementFrames: [PointerAnchor: CGRect] = [:]
    static var testButtonFrames: [SnapButton: CGRect] = [:]
    static var testBatteries: [(name: String, percent: Int)] = []
    static var testMouseDevices: [MouseDeviceInfo] = []
    static var testLastDevice: String?
    static var testAcceleration = "45056"

    /// Posts mouse presses and releases, marked as ours.
    static func postMouse(_ synths: [MouseSynth], clickCount: Int = 1) {
        if selfTest {
            return record("mouse " + synths.map { "\($0.kind == .down ? "↓" : "↑")\($0.mods.glyphs())\(MouseButtons.short($0.button)) \(Int($0.location.x)),\(Int($0.location.y))" }.joined(separator: " "))
        }
        let src = CGEventSource(stateID: .hidSystemState)
        for s in synths {
            let type: CGEventType
            switch s.button {
            case 0: type = s.kind == .down ? .leftMouseDown : .leftMouseUp
            case 1: type = s.kind == .down ? .rightMouseDown : .rightMouseUp
            default: type = s.kind == .down ? .otherMouseDown : .otherMouseUp
            }
            guard let e = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: s.location,
                                  mouseButton: CGMouseButton(rawValue: UInt32(max(0, s.button))) ?? .center) else { continue }
            e.setIntegerValueField(.mouseEventButtonNumber, value: Int64(s.button))
            e.setIntegerValueField(.mouseEventClickState, value: Int64(clickCount))
            e.flags = CGEventFlags(rawValue: s.mods.cgFlags)
            e.setIntegerValueField(.eventSourceUserData, value: ourEventMark)
            e.post(tap: .cghidEventTap)
        }
    }

    /// Single, double or triple click (H-A5.158).
    static func click(_ b: Int, count: Int, mods: Mods, at: CGPoint) {
        if selfTest { return record("click \(mods.glyphs())\(MouseButtons.short(b)) ×\(count) \(Int(at.x)),\(Int(at.y))") }
        for n in 1...count {
            postMouse([MouseSynth(.down, b, at: at, mods: mods), MouseSynth(.up, b, at: at, mods: mods)], clickCount: n)
        }
    }

    /// Moves the pointer (as a drag while click lock holds the button).
    static func movePointer(_ to: CGPoint, dragging: Bool) {
        if selfTest { return record("pointer to \(Int(to.x)),\(Int(to.y))" + (dragging ? " dragging" : "")) }
        let src = CGEventSource(stateID: .hidSystemState)
        guard let e = CGEvent(mouseEventSource: src, mouseType: dragging ? .leftMouseDragged : .mouseMoved, mouseCursorPosition: to, mouseButton: .left) else { return }
        e.setIntegerValueField(.eventSourceUserData, value: ourEventMark)
        e.post(tap: .cghidEventTap)
    }

    /// Keeps the pointer where it is (hold to scroll).
    static func warpPointer(_ to: CGPoint) {
        if selfTest { return record("warp \(Int(to.x)),\(Int(to.y))") }
        CGWarpMouseCursorPosition(to)
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    static func postScroll(lines y: Double, _ x: Double) {
        if selfTest { return record("scroll lines \(fmt(y)) \(fmt(x))") }
        let src = CGEventSource(stateID: .hidSystemState)
        guard let e = CGEvent(scrollWheelEvent2Source: src, units: .line, wheelCount: 2, wheel1: Int32(y.rounded()), wheel2: Int32(x.rounded()), wheel3: 0) else { return }
        e.setIntegerValueField(.eventSourceUserData, value: ourEventMark)
        e.post(tap: .cghidEventTap)
    }

    /// Point scrolls; `phase` makes them look like a trackpad's (1 began, 2 changed, 4 ended) (H-A6.21).
    static func postScroll(points y: Double, _ x: Double, phase: Int64? = nil) {
        if selfTest { return record("scroll points \(fmt(y)) \(fmt(x))" + (phase.map { " phase \($0)" } ?? "")) }
        let src = CGEventSource(stateID: .hidSystemState)
        guard let e = CGEvent(scrollWheelEvent2Source: src, units: .pixel, wheelCount: 2, wheel1: Int32(y.rounded()), wheel2: Int32(x.rounded()), wheel3: 0) else { return }
        if let phase {
            e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        }
        e.setIntegerValueField(.eventSourceUserData, value: ourEventMark)
        e.post(tap: .cghidEventTap)
    }

    private static func fmt(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }

    /// Window buttons, the title bar and Dock icons under a point, by Accessibility (H-A4.91, H-A4.92).
    static func placesUnder(_ p: CGPoint) -> [MousePlace] {
        if selfTest { return testPlaces }
        guard accessibilityGranted else { return [] }
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.05)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(sys, Float(p.x), Float(p.y), &hit) == .success, let el = hit else { return [] }
        func str(_ e: AXUIElement, _ a: String) -> String? {
            var v: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v as? String : nil
        }
        var out: [MousePlace] = []
        switch str(el, kAXSubroleAttribute) {
        case kAXCloseButtonSubrole: out.append(.windowButton(.close))
        case kAXMinimizeButtonSubrole: out.append(.windowButton(.minimize))
        case kAXZoomButtonSubrole: out.append(.windowButton(.zoom))
        case kAXFullScreenButtonSubrole: out.append(.windowButton(.fullScreen))
        default: break
        }
        let role = str(el, kAXRoleAttribute)
        if role == "AXDockItem" { out.append(.dockIcon(str(el, kAXTitleAttribute) ?? "")) }
        if out.isEmpty, role != kAXButtonRole {
            // The title bar: the top strip of the window under the pointer.
            var w: CFTypeRef?
            var win: AXUIElement? = role == kAXWindowRole ? el : nil
            if win == nil, AXUIElementCopyAttributeValue(el, kAXWindowAttribute as CFString, &w) == .success, let w { win = (w as! AXUIElement) }
            if let win {
                var pos: CFTypeRef?
                if AXUIElementCopyAttributeValue(win, kAXPositionAttribute as CFString, &pos) == .success, let pos {
                    var pt = CGPoint.zero
                    AXValueGetValue(pos as! AXValue, .cgPoint, &pt)
                    if p.y - pt.y < 28 { out.append(.titleBar) }
                }
            }
        }
        return out
    }

    /// The frame of the text cursor, the focused control or the default button (H-A5.159).
    static func elementFrame(_ anchor: PointerAnchor) -> CGRect? {
        if selfTest { return testElementFrames[anchor] }
        guard accessibilityGranted else { return nil }
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.2)
        var v: CFTypeRef?
        switch anchor {
        case .defaultButton:
            return windowButtonFrame(.defaultButton)
        case .textCursor:
            guard AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &v) == .success, let el = v else { return nil }
            let e = el as! AXUIElement
            var range: CFTypeRef?
            guard AXUIElementCopyAttributeValue(e, kAXSelectedTextRangeAttribute as CFString, &range) == .success, let range else { return frame(of: e) }
            var bounds: CFTypeRef?
            guard AXUIElementCopyParameterizedAttributeValue(e, kAXBoundsForRangeParameterizedAttribute as CFString, range, &bounds) == .success,
                  let bounds else { return frame(of: e) }
            var r = CGRect.zero
            AXValueGetValue(bounds as! AXValue, .cgRect, &r)
            return r
        default:
            guard AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &v) == .success, let el = v else { return nil }
            return frame(of: el as! AXUIElement)
        }
    }

    static func frame(of e: AXUIElement) -> CGRect? {
        var pos: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, kAXPositionAttribute as CFString, &pos) == .success, let pos,
              AXUIElementCopyAttributeValue(e, kAXSizeAttribute as CFString, &size) == .success, let size else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(pos as! AXValue, .cgPoint, &p); AXValueGetValue(size as! AXValue, .cgSize, &s)
        return CGRect(origin: p, size: s)
    }

    /// A button of the front window (H-A5.166).
    static func windowButtonFrame(_ b: SnapButton) -> CGRect? {
        if selfTest { return testButtonFrames[b] }
        guard accessibilityGranted, let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.2)
        var w: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, kAXFocusedWindowAttribute as CFString, &w) == .success, let w else { return nil }
        let attr: String
        switch b {
        case .defaultButton: attr = kAXDefaultButtonAttribute
        case .close: attr = kAXCloseButtonAttribute
        case .minimize: attr = kAXMinimizeButtonAttribute
        case .zoom: attr = kAXZoomButtonAttribute
        case .fullScreen: attr = kAXFullScreenButtonAttribute
        }
        var btn: CFTypeRef?
        guard AXUIElementCopyAttributeValue(w as! AXUIElement, attr as CFString, &btn) == .success, let btn else { return nil }
        return frame(of: btn as! AXUIElement)
    }

    /// Battery levels of Bluetooth mice, trackpads and keyboards (IORegistry) (H-A6.37).
    static func mouseBatteries() -> [(name: String, percent: Int)] {
        if selfTest { return testBatteries }
        var out: [(String, Int)] = []
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &it) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(it) }
        while case let s = IOIteratorNext(it), s != 0 {
            defer { IOObjectRelease(s) }
            guard let pct = IORegistryEntryCreateCFProperty(s, "BatteryPercent" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int else { continue }
            let name = IORegistryEntryCreateCFProperty(s, "Product" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String ?? "Device"
            if !out.contains(where: { $0.0 == name }) { out.append((name, pct)) }
        }
        return out
    }

    /// hidutil's pointer acceleration value (65536 = 1.0; -65536 = acceleration off) (hypothesis until tried on a Mac).
    static func pointerAccelerationRaw() -> String? {
        if selfTest { return testAcceleration }
        return hidutil(["property", "--matching", "{\"PrimaryUsagePage\":1,\"PrimaryUsage\":2}", "--get", "HIDMouseAcceleration"])?
            .components(separatedBy: .whitespacesAndNewlines).first { Int($0) != nil }
    }
    static func setPointerAcceleration(raw: String) {
        if selfTest { record("pointer acceleration \(raw)"); testAcceleration = raw; return }
        _ = hidutil(["property", "--matching", "{\"PrimaryUsagePage\":1,\"PrimaryUsage\":2}", "--set", "{\"HIDMouseAcceleration\":\(raw)}"])
    }
}

// MARK: - Devices (H-A4.12, H-A6.34, H-A6.35)

struct MouseDeviceInfo: Identifiable, Hashable {
    var id: String { "\(name)-\(vendor)-\(product)" }
    var name: String
    var vendor: Int
    var product: Int
    var transport: String
    var buttons: Int
    var trackpad: Bool
}

/// Pointing devices, and which one was used last (needs Input Monitoring, so it only runs when a rule asks).
final class MouseDevices {
    static let shared = MouseDevices()
    private var manager: IOHIDManager?
    private(set) var last: String?
    var onChange: (() -> Void)?

    var lastUsed: String? { System.selfTest ? System.testLastDevice : last }

    func list() -> [MouseDeviceInfo] {
        if System.selfTest { return System.testMouseDevices }
        let m = manager ?? IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatchingMultiple(m, [[kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 2], [kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 1]] as CFArray)
        guard let set = IOHIDManagerCopyDevices(m) as? Set<IOHIDDevice> else { return [] }
        return set.map { d in
            func prop<T>(_ k: String) -> T? { IOHIDDeviceGetProperty(d, k as CFString) as? T }
            let buttons = (IOHIDDeviceCopyMatchingElements(d, [kIOHIDElementUsagePageKey: 9] as CFDictionary, 0) as? [IOHIDElement])?.count ?? 0
            let name: String = prop(kIOHIDProductKey) ?? "Pointing device"
            return MouseDeviceInfo(name: name, vendor: prop(kIOHIDVendorIDKey) ?? 0, product: prop(kIOHIDProductIDKey) ?? 0,
                                   transport: prop(kIOHIDTransportKey) ?? "", buttons: buttons, trackpad: name.localizedCaseInsensitiveContains("trackpad"))
        }.sorted { $0.name < $1.name }
    }

    /// Starts or stops noting the last device used.
    func setWatching(_ on: Bool) {
        guard !System.selfTest else { return }
        if !on { if let m = manager { IOHIDManagerClose(m, IOOptionBits(kIOHIDOptionsTypeNone)); manager = nil }; return }
        guard manager == nil else { return }
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatchingMultiple(m, [[kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 2], [kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 1]] as CFArray)
        let me = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputValueCallback(m, { ctx, _, _, value in
            guard let ctx else { return }
            let me = Unmanaged<MouseDevices>.fromOpaque(ctx).takeUnretainedValue()
            let dev = IOHIDElementGetDevice(IOHIDValueGetElement(value))
            let name = IOHIDDeviceGetProperty(dev, kIOHIDProductKey as CFString) as? String
            if name != me.last { me.last = name; me.onChange?() }
        }, me)
        IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = m
    }
}
