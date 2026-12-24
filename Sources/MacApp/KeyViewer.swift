import AppKit
import HotkeyCore
import SwiftUI

/// One line of the event viewer (H-A9.36).
struct KeyEventLine: Identifiable, Hashable {
    let id = UUID()
    var time: Date
    var name: String
    var code: Int?
    var mods: String
    var kind: String
    var isRepeat: Bool
    var sincePrevMs: Int?
    var app: String
    var origin: String
    var outcome: String
    var keyboard: String
    var combo: Combo?
}

/// The key viewer and event viewer: keys as macOS sees them right now, what the app made of them, and a log of the
/// recent ones (H-A9.35–H-A9.37, H-A5.144). Listening only while the window is open.
@Observable
final class KeyViewerModel {
    static let shared = KeyViewerModel()
    var lines: [KeyEventLine] = []
    var held: [String] = []
    var paused = false
    var identifying = false
    var identified: KeyEventLine?
    @ObservationIgnored private var heldCodes: [Int: String] = [:]
    @ObservationIgnored private var lastTime: TimeInterval?
    @ObservationIgnored weak var host: EngineHost?

    var isOn: Bool { host?.keyWatchers["viewer"] != nil }

    func start(_ h: EngineHost) {
        host = h
        h.keyWatchers["viewer"] = { [weak self] e, d in self?.add(e, d) }
        if System.selfTest { System.record("key viewer on") }
    }
    func stop() {
        host?.keyWatchers["viewer"] = nil
        heldCodes = [:]; held = []
        if System.selfTest { System.record("key viewer off") }
    }

    func add(_ e: KeyEvent, _ d: Decision) {
        guard let h = host else { return }
        let code = e.key.code.map(Int.init)
        let name = e.key.name
        switch e.kind {
        case .down: if let c = code { heldCodes[c] = name }
        case .up: if let c = code { heldCodes[c] = nil }
        case .flags:
            if let c = code { if heldCodes[c] == nil { heldCodes[c] = name } else { heldCodes[c] = nil } }
        }
        held = heldCodes.sorted { $0.key < $1.key }.map(\.value)
        let outcome: String = {
            if d.replacement != nil { return L("changed") }
            if !d.pass { return d.commands.contains { if case .fire = $0 { return true }; return false } ? L("ran a hotkey") : L("taken") }
            return d.commands.contains { if case .fire = $0 { return true }; return false } ? L("ran a hotkey, passed on") : L("passed on")
        }()
        let since = lastTime.map { Int((e.time - $0) * 1000) }
        lastTime = e.time
        var line = KeyEventLine(time: Date(), name: name, code: code, mods: e.mods.glyphs(), kind: e.kind == .down ? L("down") : e.kind == .up ? L("up") : L("modifier"),
                                isRepeat: e.isRepeat, sincePrevMs: since, app: h.reader.frontApp()?.name ?? "",
                                origin: e.origin == .hardware ? L("keyboard") : e.origin == .ours ? L("this app") : L("another app"),
                                outcome: outcome, keyboard: "", combo: nil)
        if e.origin == .hardware, let c = e.key.code, let dev = h.reader.device(forKey: c, at: e.time) { line.keyboard = dev.name }
        if e.kind == .down { line.combo = Combo(e.key, e.mods.subtracting([.capsLock])) }
        if identifying, e.kind == .down, e.origin == .hardware {
            identifying = false; identified = line
            if System.selfTest { System.record("identified \(name) code \(code ?? -1)") }
        }
        guard !paused else { return }
        lines.insert(line, at: 0)
        if lines.count > 300 { lines.removeLast(lines.count - 300) }
    }

    /// Makes a hotkey from the identified key (H-A9.37).
    func useAsTrigger(_ model: AppModel, controller: AppController) {
        guard let c = identified?.combo else { return }
        let id = model.newItem(in: model.doc.globalGroup?.id)
        model.updateItem(id) { $0.triggers = [Trigger(.hotkey(c))] }
        controller.windows.showMain()
    }
}

/// Apps that watch the keyboard or mouse through event taps, to find the one that gets in the way (H-A9.44).
struct TapInfo: Identifiable, Hashable {
    var id: UInt32
    var pid: Int32
    var app: String
    var listenOnly: Bool
    var enabled: Bool
    var keys: Bool
    var mouse: Bool
    var ours: Bool
}

extension System {
    static var testTaps: [TapInfo] = []

    static func eventTaps() -> [TapInfo] {
        if selfTest { return testTaps }
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success, count > 0 else { return [] }
        var list = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(count))
        guard CGGetEventTapList(count, &list, &count) == .success else { return [] }
        let me = ProcessInfo.processInfo.processIdentifier
        let keyMask: UInt64 = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
        let mouseMask: UInt64 = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.rightMouseDown.rawValue) | (1 << CGEventType.mouseMoved.rawValue)
            | (1 << CGEventType.scrollWheel.rawValue) | (1 << CGEventType.otherMouseDown.rawValue)
        return list.prefix(Int(count)).map { t in
            let name = NSRunningApplication(processIdentifier: t.tappingProcess)?.localizedName ?? String(format: L("Process %d"), t.tappingProcess)
            return TapInfo(id: t.eventTapID, pid: t.tappingProcess, app: name, listenOnly: t.options == .listenOnly, enabled: t.enabled,
                           keys: t.eventsOfInterest & keyMask != 0, mouse: t.eventsOfInterest & mouseMask != 0, ours: t.tappingProcess == me)
        }
    }
}

struct KeyViewerView: View {
    @Bindable var viewer: KeyViewerModel
    let model: AppModel
    let controller: AppController
    @State private var tab = 0
    @State private var taps: [TapInfo] = []

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                Text(L("Keys")).tag(0); Text(L("Event Log")).tag(1); Text(L("Apps Watching Keys")).tag(2)
            }
            .pickerStyle(.segmented).labelsHidden().padding(10).fixedSize()
            switch tab {
            case 0: keys
            case 1: log
            default: tapList
            }
        }
        .frame(minWidth: 520, minHeight: 340)
        .onAppear { viewer.start(controller.host) }
        .onDisappear { viewer.stop() }
    }

    private var keys: some View {
        VStack(spacing: 16) {
            Text(viewer.held.isEmpty ? L("Press keys…") : viewer.held.joined(separator: " + "))
                .font(.system(size: 34, weight: .semibold, design: .rounded)).frame(maxWidth: .infinity, minHeight: 60)
            if let l = viewer.lines.first {
                Text("\(l.mods)\(l.name) · \(l.kind) · \(l.outcome)").foregroundStyle(.secondary)
            }
            // Keys still to press in a sequence (H-A9.35).
            if !model.engineState.hints.isEmpty {
                VStack(alignment: .leading) {
                    Text(L("Sequence in progress: next keys")).font(.headline)
                    ForEach(model.engineState.hints.prefix(8), id: \.keys) { h in Text("\(h.keys)  →  \(h.name)") }
                }
            }
            GroupBox(L("Identify a Key")) {
                VStack(alignment: .leading, spacing: 6) {
                    if viewer.identifying {
                        Text(L("Press the key now…")).font(.headline)
                    } else if let k = viewer.identified {
                        Text("\(k.mods)\(k.name)").font(.title2.weight(.semibold))
                        Text(String(format: L("Key code %d · from %@"), k.code ?? -1, k.keyboard.isEmpty ? L("a keyboard") : k.keyboard)).foregroundStyle(.secondary)
                        Button(L("Use as Trigger for a New Hotkey")) { viewer.useAsTrigger(model, controller: controller) }
                    }
                    HStack {
                        Button(viewer.identifying ? L("Cancel") : L("Identify a Key…")) { viewer.identifying.toggle(); if viewer.identifying { viewer.identified = nil } }
                        Spacer()
                    }
                    Text(L("A key that shows nothing here sends nothing macOS can see (some Fn, Globe and media keys), so it can't be used as a trigger."))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal)
            Spacer()
        }
    }

    private var log: some View {
        VStack(spacing: 0) {
            Table(viewer.lines) {
                TableColumn(L("Key")) { l in Text("\(l.mods)\(l.name)") }
                TableColumn(L("Code")) { l in Text(l.code.map(String.init) ?? "–") }.width(44)
                TableColumn(L("Event")) { l in Text(l.kind + (l.isRepeat ? L(" (repeat)") : "")) }.width(90)
                TableColumn(L("ms since")) { l in Text(l.sincePrevMs.map(String.init) ?? "") }.width(60)
                TableColumn(L("App")) { l in Text(l.app) }
                TableColumn(L("From")) { l in Text(l.keyboard.isEmpty ? l.origin : l.keyboard) }
                TableColumn(L("This app")) { l in Text(l.outcome) }
            }
            HStack {
                Toggle(L("Pause"), isOn: $viewer.paused)
                Spacer()
                Button(L("Copy")) {
                    System.clipboardText = viewer.lines.map { "\($0.mods)\($0.name)\t\($0.code ?? -1)\t\($0.kind)\t\($0.sincePrevMs ?? 0)\t\($0.app)\t\($0.outcome)" }.joined(separator: "\n")
                }
                Button(L("Clear")) { viewer.lines = [] }
            }
            .padding(8)
        }
    }

    private var tapList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Apps that watch or change keys and clicks. If keys act strangely, one of these may be taking them first."))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Table(taps) {
                TableColumn(L("App")) { t in Text(t.app + (t.ours ? L(" (this app)") : "")) }
                TableColumn(L("Watches")) { t in Text([t.keys ? L("keys") : nil, t.mouse ? L("mouse") : nil].compactMap { $0 }.joined(separator: ", ")) }
                TableColumn(L("Can change them")) { t in Text(t.listenOnly ? L("No, only reads") : L("Yes")) }
                TableColumn(L("On")) { t in Text(t.enabled ? L("Yes") : L("No")) }.width(40)
            }
            HStack { Spacer(); Button(L("Refresh")) { taps = System.eventTaps() } }
        }
        .padding(10)
        .onAppear { taps = System.eventTaps() }
    }
}

// MARK: - Presenter mode

/// Shortcuts on screen for recordings, clicks and the pointer highlighted, a spotlight; stops by itself after a
/// quiet spell (H-A9.51, H-A5.144).
final class Presenter {
    static let shared = Presenter()
    private(set) var on = false
    private var keyPanel: NSPanel?
    private var ring: NSPanel?
    private var spot: NSPanel?
    private var monitors: [Any] = []
    private var timer: Timer?
    private var fade: DispatchWorkItem?
    private(set) var recent: [String] = []
    var lastActivity = Date()
    weak var controller: AppController?

    func set(_ sw: Switch, _ c: AppController) {
        let want = sw == .toggle ? !on : sw == .on
        want ? start(c) : stop(why: nil)
    }

    func start(_ c: AppController) {
        guard !on else { return }
        controller = c; on = true; lastActivity = Date(); recent = []
        c.host.keyWatchers["presenter"] = { [weak self] e, _ in self?.key(e) }
        c.model.add(.info, L("Presenter mode on."))
        if System.selfTest { return System.record("presenter on") }
        let s = c.model.doc.settings.presenter
        if s.showClicks {
            monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] e in self?.click(e) } as Any)
        }
        if s.ringPointer || s.spotlight {
            monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in self?.follow() } as Any)
            follow()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.checkIdle(Date()) }
    }

    func stop(why: String?) {
        guard on else { return }
        on = false
        controller?.host.keyWatchers["presenter"] = nil
        controller?.model.add(.info, why ?? L("Presenter mode off."))
        if System.selfTest { return System.record("presenter off" + (why == nil ? "" : " (idle)")) }
        monitors.forEach { NSEvent.removeMonitor($0) }; monitors = []
        timer?.invalidate(); timer = nil
        [keyPanel, ring, spot].forEach { $0?.orderOut(nil) }
    }

    /// No keys or clicks for the set time: stops by itself.
    func checkIdle(_ now: Date) {
        guard on, let m = controller?.model.doc.settings.presenter.autoStopMinutes, m > 0 else { return }
        if now.timeIntervalSince(lastActivity) >= Double(m) * 60 {
            stop(why: String(format: L("Presenter mode stopped after %d minutes without keys or clicks."), m))
        }
    }

    private func key(_ e: KeyEvent) {
        guard e.kind == .down, !e.isRepeat, e.origin == .hardware, let c = controller else { return }
        lastActivity = Date()
        let s = c.model.doc.settings.presenter
        guard s.showKeys else { return }
        let mods = e.mods.subtracting([.capsLock])
        // Only shortcuts by default, so passwords and typed text never show.
        if s.shortcutsOnly, !(mods.has(.command) || mods.has(.control) || mods.has(.option)) { return }
        let text = mods.glyphs() + e.key.glyph
        recent.append(text); if recent.count > 4 { recent.removeFirst() }
        if System.selfTest { return System.record("presenter key \(text)") }
        showKeys(c, position: s.position)
    }

    private func showKeys(_ c: AppController, position: HotkeyCore.Settings.HUDPosition) {
        let host = NSHostingView(rootView: Text(recent.joined(separator: "   "))
            .font(.system(size: 34, weight: .semibold, design: .rounded)).foregroundStyle(.white)
            .padding(.horizontal, 22).padding(.vertical, 12)
            .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 14)).fixedSize())
        let p = keyPanel ?? overlayPanel()
        keyPanel = p
        p.contentView = host
        p.setContentSize(host.fittingSize)
        p.setFrameOrigin(Feedback.shared.origin(for: host.fittingSize, position: position))
        p.alphaValue = 1
        p.orderFrontRegardless()
        fade?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.recent = []; self?.keyPanel?.orderOut(nil) }
        fade = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: w)
    }

    private func click(_ e: NSEvent) {
        lastActivity = Date()
        let size: CGFloat = 46
        let colour: NSColor = e.type == .rightMouseDown ? .systemRed : .systemYellow
        let v = NSHostingView(rootView: Circle().stroke(Color(nsColor: colour), lineWidth: 4).frame(width: size, height: size))
        let p = overlayPanel()
        p.contentView = v
        let at = NSEvent.mouseLocation
        p.setFrame(NSRect(x: at.x - size / 2, y: at.y - size / 2, width: size, height: size), display: true)
        p.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { p.orderOut(nil) }
    }

    private func follow() {
        guard let s = controller?.model.doc.settings.presenter else { return }
        let at = NSEvent.mouseLocation
        if s.ringPointer {
            let size: CGFloat = 60
            let p = ring ?? overlayPanel()
            ring = p
            if p.contentView == nil { p.contentView = NSHostingView(rootView: Circle().fill(Color.yellow.opacity(0.3)).frame(width: size, height: size)) }
            p.setFrame(NSRect(x: at.x - size / 2, y: at.y - size / 2, width: size, height: size), display: true)
            p.orderFrontRegardless()
        }
        if s.spotlight, let screen = NSScreen.screens.first(where: { NSMouseInRect(at, $0.frame, false) }) {
            let p = spot ?? overlayPanel()
            spot = p
            p.setFrame(screen.frame, display: false)
            let local = CGPoint(x: at.x - screen.frame.minX, y: screen.frame.maxY - at.y)
            p.contentView = NSHostingView(rootView: Canvas { ctx, size in
                var path = Path(CGRect(origin: .zero, size: size))
                path.addEllipse(in: CGRect(x: local.x - 120, y: local.y - 120, width: 240, height: 240))
                ctx.fill(path, with: .color(.black.opacity(0.45)), style: FillStyle(eoFill: true))
            })
            p.orderFrontRegardless()
        }
    }

    private func overlayPanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.level = .screenSaver
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        return p
    }
}
