import AppKit
import ApplicationServices
import HotkeyCore
import ScreenCaptureKit
import SwiftUI

/// What an open switcher shows (M10).
@Observable final class SwitcherViewState {
    var config = SwitcherConfig()
    /// Everything the switcher lists, before typing narrows it.
    var all: [SwitcherEntry] = []
    var list: [SwitcherEntry] = []
    var index = 0
    var filtering = false
    var text = ""
    var thumbs: [Int: NSImage] = [:]
    var current: SwitcherEntry? { list.indices.contains(index) ? list[index] : nil }
}

/// App and window switchers, the letter switch, the launcher, window hints and Dock badges (M10). The engine
/// decides which keys belong to an open switcher; this turns its commands into panels and window changes.
final class SwitcherController {
    unowned let c: AppController
    let state = SwitcherViewState()
    private var panel: NSPanel?
    private var showWork: DispatchWorkItem?
    private var springWork: DispatchWorkItem?
    private var refs: [Int: WinRef] = [:]
    /// Apps by most recent use, ours included (seeded from the system's activation order).
    private var appMRU: [Int32] = []
    private var hintMap: [Character: WinRef] = [:]
    private var hintPanels: [NSPanel] = []
    private var dockPanel: NSPanel?
    private var dockWork: DispatchWorkItem?
    private var flagsMonitors: [Any] = []
    /// The open switcher came from Settings (for the one-time tip).
    private var fromSettings = false
    /// Shown, for the self-test.
    private(set) var isShown = false
    private(set) var hintsShown = false
    private(set) var dockBadgesShown = false

    var sys: WindowSystem { c.windowManager.sys }
    var settings: SwitcherSettings { c.model.doc.settings.switcher }

    init(_ c: AppController) { self.c = c }

    // MARK: Engine commands

    func handle(_ cmd: SwitcherCommand) {
        switch cmd {
        case .open(let id, let reverse):
            guard let cfg = settings.switchers.first(where: { $0.id == id }) else { return endEngineSession() }
            fromSettings = true
            open(cfg, reverse: reverse)
        case .step(let n): step(n)
        case .filter(let t):
            state.filtering = true; state.text = t
            state.list = SwitcherList.filtered(state.all, t)
            state.index = 0
            if System.selfTest { System.record("switcher filter “\(t)”: " + state.list.map { $0.label(.window) }.joined(separator: " | ")) }
        case .act(let k): act(k)
        case .commit: commit()
        case .cancel: close(); if System.selfTest { System.record("switcher cancelled") }
        case .letter(let ch): letter(ch)
        case .assignLetter(let ch): assignLetter(ch)
        case .captured(let ch): hintPicked(ch)
        case .keyTyped: break  // typing collected by a macro: AppController sends it to the runner
        }
    }

    /// Actions from hotkeys (H-A5.21–H-A5.25); returns an error or nil.
    func run(_ a: SwitcherAction, item: Item) -> String? {
        let key = item.triggers.lazy.compactMap { t -> KeyID? in if case .hotkey(let cb) = t.kind { return cb.key }; return nil }.first
        let holding = System.heldModifiers
        func openTransient(_ cfg: SwitcherConfig) {
            fromSettings = false
            c.host.engineCall { e, _ in e.openSwitcher(cfg.id, holding: holding, key: key); return [] }
            open(cfg, reverse: false)
        }
        switch a {
        case .show(let id):
            let cfg = id.flatMap { i in settings.switchers.first { $0.id == i } } ?? settings.switchers.first ?? SwitcherConfig()
            if let id, !settings.switchers.contains(where: { $0.id == id }) { return L("That switcher no longer exists.") }
            fromSettings = true
            c.host.engineCall { e, _ in e.openSwitcher(cfg.id, holding: holding, key: key); return [] }
            open(cfg, reverse: false)
        case .windows(let front):
            var cfg = SwitcherConfig(name: L("Window switcher"), kind: front ? .frontAppWindows : .windows, mods: [], key: .code(48))
            cfg.style = settings.switchers.first?.style ?? .icons
            openTransient(cfg)
        case .apps:
            openTransient(SwitcherConfig(name: L("App switcher"), kind: .apps, mods: [], key: .code(48)))
        case .launcher: Launcher.shared.show(c)
        case .hints: return showHints()
        }
        return nil
    }

    // MARK: Opening

    private func open(_ cfg: SwitcherConfig, reverse: Bool) {
        if cfg.kind != .apps, !System.accessibilityGranted {
            endEngineSession()
            Feedback.shared.hud(L("Grabwell Hotkeys needs Accessibility access to list windows."), model: c.model)
            return
        }
        let all = gather(cfg)
        let front = frontPID()
        let screens = sys.screens()
        let frontScreen = sys.frontWindow().flatMap { w in sys.frame(w).flatMap { screenIndex(CGPoint(x: $0.midX, y: $0.midY), screens) } }
        let list = SwitcherList.build(all, cfg, frontPID: front, frontScreen: frontScreen, pointerScreen: screenIndex(sys.pointer(), screens))
        guard !list.isEmpty else {
            endEngineSession()
            Feedback.shared.hud(cfg.kind == .apps ? L("No apps to switch to") : L("No windows available"), model: c.model)
            return
        }
        state.config = cfg
        state.all = list; state.list = list
        state.filtering = false; state.text = ""
        state.index = SwitcherList.startIndex(count: list.count, reverse: reverse)
        state.thumbs = [:]
        if System.selfTest {
            isShown = true
            System.record("switcher \(cfg.name): " + list.map { $0.label(.window) }.joined(separator: " | ") + " @\(state.current?.label(.window) ?? "")")
            return
        }
        // A quick press and release switches without anything flashing up (H-A9.77).
        showWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.showPanel() }
        showWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(max(0, cfg.showDelayMs)), execute: work)
        if cfg.style == .thumbnails || cfg.preview { loadThumbnails(list) }
    }

    private func step(_ n: Int) {
        guard !state.list.isEmpty else { return }
        state.index = ((state.index + n) % state.list.count + state.list.count) % state.list.count
        if System.selfTest { System.record("switcher at \(state.current?.label(.window) ?? "")") }
    }

    private func commit() {
        let e = state.current
        let cfg = state.config
        close()
        guard let e else { return }
        activate(e, cfg)
        showTipOnce()
    }

    func close() {
        showWork?.cancel(); showWork = nil
        springWork?.cancel(); springWork = nil
        isShown = false
        guard let p = panel, p.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ ctx in ctx.duration = 0.12; p.animator().alphaValue = 0 }, completionHandler: { p.orderOut(nil) })
    }

    private func endEngineSession() { c.host.engineCall { e, _ in e.closeSwitcher(); return [] } }

    // MARK: Gathering

    struct AppInfo { var pid: Int32; var name: String; var bundleID: String?; var hidden: Bool; var path: String? }

    /// The apps a switcher can list: regular apps, not us.
    func runningApps() -> [AppInfo] {
        if System.selfTest { return System.testSwitcherApps }
        return NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            .map { AppInfo(pid: $0.processIdentifier, name: $0.localizedName ?? "", bundleID: $0.bundleIdentifier, hidden: $0.isHidden, path: $0.bundleURL?.path) }
    }

    func frontPID() -> Int32? {
        if System.selfTest { return sys.frontWindow()?.pid }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier
    }

    /// Apps by most recent use: the system's activation order (our own switches show up there too).
    private func mru() -> [Int32] { System.selfTest ? appMRU : c.runner.history.mru }

    private func screenIndex(_ p: CGPoint, _ screens: [ScreenArea]) -> Int? { screens.firstIndex { $0.frame.contains(p) } }

    func gather(_ cfg: SwitcherConfig) -> [SwitcherEntry] {
        let apps = runningApps()
        let order = mru()
        let screens = sys.screens()
        let onScreen = cfg.kind == .apps ? [] : sys.windows(pid: nil)
        var out: [SwitcherEntry] = []
        refs = [:]
        for (ai, app) in apps.enumerated() {
            let appRecency = order.firstIndex(of: app.pid) ?? (100 + ai)
            if cfg.kind != .apps {
                for w in sys.windows(pid: app.pid) {
                    refs[w.id] = w
                    let pos = onScreen.firstIndex { $0.id == w.id }
                    var e = SwitcherEntry(window: w.id, pid: app.pid, app: app.name, bundleID: app.bundleID, title: w.title,
                                          recency: pos ?? (1000 + appRecency), created: Int(sys.windowNumber(w) ?? 0))
                    e.minimized = sys.isMinimized(w)
                    e.hidden = app.hidden
                    e.onScreen = pos != nil
                    e.screen = sys.frame(w).flatMap { screenIndex(CGPoint(x: $0.midX, y: $0.midY), screens) }
                    out.append(e)
                }
            }
            var a = SwitcherEntry(window: nil, pid: app.pid, app: app.name, bundleID: app.bundleID, title: "", recency: appRecency, created: 0)
            a.hidden = app.hidden
            out.append(a)
        }
        // Listed apps that aren't running, to open (H-A5.24).
        for (i, ref) in cfg.launchList.enumerated() where !apps.contains(where: { $0.bundleID == ref.bundleID }) {
            var e = SwitcherEntry(window: nil, pid: 0, app: ref.name, bundleID: ref.bundleID, title: "", recency: 10_000 + i, created: 0)
            e.running = false
            out.append(e)
        }
        return out
    }

    // MARK: Switching

    func activate(_ e: SwitcherEntry, _ cfg: SwitcherConfig) {
        if let id = e.window, let w = refs[id] {
            if e.hidden { unhide(e.pid) }
            if sys.isMinimized(w) { sys.setMinimized(w, false) }
            sys.raise(w)
            noteUsed(e.pid)
            if let f = sys.frame(w) { follow(CGPoint(x: f.midX, y: f.midY), cfg) }
            c.windowManager.noteFocus()
        } else if e.running {
            activateApp(e.pid, name: e.app)
        } else if let b = e.bundleID {
            System.openApp(AppRef(bundleID: b, name: e.app)) { [weak self] err in if let err, let self { self.c.model.add(.failed, err) } }
        }
    }

    /// The pointer follows the switch (H-A5.246).
    private func follow(_ p: CGPoint, _ cfg: SwitcherConfig) {
        switch cfg.cursorFollows {
        case .never: return
        case .always: System.warpPointer(p)
        case .otherScreen:
            let s = sys.screens()
            if screenIndex(sys.pointer(), s) != screenIndex(p, s) { System.warpPointer(p) }
        }
    }

    func activateApp(_ pid: Int32, name: String) {
        noteUsed(pid)
        if System.selfTest { return System.record("activate \(name)") }
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        app.unhide(); app.activate()
    }
    private func unhide(_ pid: Int32) {
        if System.selfTest { return System.record("unhide \(pid)") }
        NSRunningApplication(processIdentifier: pid)?.unhide()
    }
    private func noteUsed(_ pid: Int32) { appMRU.removeAll { $0 == pid }; appMRU.insert(pid, at: 0) }

    // MARK: Keys inside (H-A5.23, H-A9.78, H-A9.79)

    private func act(_ k: SwitcherKey) {
        guard let e = state.current else { return }
        let w = e.window.flatMap { refs[$0] }
        switch k {
        case .quit:
            guard e.running else { return }
            sys.quitApp(e.pid)
            remove { $0.pid == e.pid }
        case .hide:
            guard e.running else { return }
            sys.hideApp(e.pid)
            mark({ $0.pid == e.pid }) { $0.hidden = true }
        case .close:
            guard let w else { return NSSound.beep() }
            sys.press(w, .close)
            remove { $0.window == e.window }
        case .minimize:
            guard let w else { return NSSound.beep() }
            let on = !sys.isMinimized(w)
            sys.setMinimized(w, on)
            mark({ $0.window == e.window }) { $0.minimized = on }
        case .fullScreen:
            guard let w else { return NSSound.beep() }
            sys.toggleFullScreen(w)
        case .reveal:
            System.reveal(appURL(e))
        case .hideOthers:
            let cfg = state.config
            close()
            activate(e, cfg)
            for a in runningApps() where a.pid != e.pid && a.bundleID != "com.apple.finder" { sys.hideApp(a.pid) }
        case .launch:
            close(); endEngineSession()
            Launcher.shared.show(c)
        case .info:
            let windows = state.all.filter { $0.pid == e.pid && $0.window != nil }.count
            let url = appURL(e)
            let version = System.selfTest ? "" : (Bundle(url: url)?.infoDictionary?["CFBundleShortVersionString"] as? String).map { " \($0)" } ?? ""
            Feedback.shared.hud(String(format: L("%@%@: %d windows · %@"), e.app, version, windows, url.path), model: c.model)
        }
    }

    private func appURL(_ e: SwitcherEntry) -> URL {
        if !System.selfTest, let b = e.bundleID, let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: b) { return u }
        if !System.selfTest, let u = NSRunningApplication(processIdentifier: e.pid)?.bundleURL { return u }
        return URL(fileURLWithPath: "/Applications/\(e.app).app")
    }

    private func remove(_ where: (SwitcherEntry) -> Bool) {
        state.all.removeAll(where: `where`)
        state.list.removeAll(where: `where`)
        if state.list.isEmpty { close(); endEngineSession(); return }
        state.index = min(state.index, state.list.count - 1)
        if System.selfTest { System.record("switcher now: " + state.list.map { $0.label(.window) }.joined(separator: " | ")) }
    }
    private func mark(_ where: (SwitcherEntry) -> Bool, _ change: (inout SwitcherEntry) -> Void) {
        for i in state.all.indices where `where`(state.all[i]) { change(&state.all[i]) }
        for i in state.list.indices where `where`(state.list[i]) { change(&state.list[i]) }
    }

    // MARK: Mouse in the panel

    /// Hovering a tile selects it; clicking switches (H-A5.23).
    func hover(_ i: Int) { if state.list.indices.contains(i) { state.index = i } }
    func click(_ i: Int) {
        hover(i)
        endEngineSession()
        commit()
    }

    /// Files dropped on a tile open with that app (H-A5.245).
    func drop(_ urls: [URL], on i: Int) {
        guard state.list.indices.contains(i) else { return }
        let e = state.list[i]
        close(); endEngineSession()
        guard let b = e.bundleID else { return }
        System.open(urls, with: AppRef(bundleID: b, name: e.app), background: false) { [weak self] err in if let err, let self { self.c.model.add(.failed, err) } }
    }
    /// Dragging over a tile for 2 s switches to it, so the drag can carry on there (spring-loading).
    func dragHover(_ i: Int, _ on: Bool) {
        springWork?.cancel(); springWork = nil
        guard on, state.list.indices.contains(i) else { return }
        let fire = { [weak self] in
            guard let self else { return }
            self.hover(i); self.endEngineSession(); self.commit()
        }
        if System.selfTest { return fire() }
        let w = DispatchWorkItem(block: fire)
        springWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: w)
    }

    // MARK: Panel

    private func showPanel() {
        let cfg = state.config
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let screen else { return }
        let p = panel ?? {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
            p.level = .popUpMenu
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            p.hidesOnDeactivate = false
            return p
        }()
        panel = p
        switch cfg.appearance {
        case .system: p.appearance = nil
        case .light: p.appearance = NSAppearance(named: .aqua)
        case .dark: p.appearance = NSAppearance(named: .darkAqua)
        }
        let host = NSHostingView(rootView: SwitcherView(state: state, controller: self, screenWidth: screen.visibleFrame.width))
        p.contentView = host
        let fit = host.fittingSize
        let size = NSSize(width: min(fit.width, screen.visibleFrame.width * 0.92), height: min(fit.height, screen.visibleFrame.height * 0.8))
        p.setContentSize(size)
        p.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.midY - size.height / 2))
        p.alphaValue = 0
        p.orderFrontRegardless()
        isShown = true
        NSAnimationContext.runAnimationGroup { ctx in ctx.duration = 0.12; p.animator().alphaValue = 1 }
    }

    /// Window pictures through ScreenCaptureKit; without Screen Recording access the tiles keep their app icons.
    private func loadThumbnails(_ list: [SwitcherEntry]) {
        let wanted = list.compactMap { e -> (Int, UInt32)? in
            guard let id = e.window, let w = refs[id], let n = sys.windowNumber(w) else { return nil }
            return (id, n)
        }
        guard !wanted.isEmpty, CGPreflightScreenCaptureAccess() else { return }
        SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: true) { [weak self] content, _ in
            guard let content else { return }
            for (id, n) in wanted {
                guard let win = content.windows.first(where: { $0.windowID == n }) else { continue }
                let cfg = SCStreamConfiguration()
                let scale = 400 / max(win.frame.width, 1)
                cfg.width = Int(win.frame.width * scale); cfg.height = Int(win.frame.height * scale)
                SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: win), configuration: cfg) { img, _ in
                    guard let img else { return }
                    DispatchQueue.main.async { self?.state.thumbs[id] = NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height)) }
                }
            }
        }
    }

    /// The one-time tip about the keys inside a switcher (H-A9.88).
    private func showTipOnce() {
        guard fromSettings, !settings.tipShown else { return }
        Feedback.shared.hud(L("Tip: in the switcher, Q quits, H hides, W closes a window and / searches."), model: c.model, seconds: 4)
        c.model.change { $0.settings.switcher.tipShown = true }
    }

    // MARK: Letters (H-A1.75, H-A1.76)

    func letters() -> [Character: String] {
        let apps = runningApps().compactMap { a in a.bundleID.map { (bundleID: $0, name: a.name) } }
        return LetterAssigner.assign(running: apps, custom: settings.letters.custom)
    }

    private func letter(_ ch: Character) {
        let l = settings.letters
        guard let b = letters()[ch] else {
            return Feedback.shared.hud(String(format: L("No app has the letter %@"), String(ch).uppercased()), model: c.model)
        }
        if let app = runningApps().first(where: { $0.bundleID == b }) {
            // Already in front: hide it, as "Open an app" does.
            if app.pid == frontPID() { return sys.hideApp(app.pid) }
            activateApp(app.pid, name: app.name)
        } else if let ref = l.custom.first(where: { $0.app.bundleID == b })?.app {
            System.openApp(ref) { [weak self] err in if let err, let self { self.c.model.add(.failed, err) } }
        }
    }

    private func assignLetter(_ ch: Character) {
        guard let pid = frontPID(), let app = runningApps().first(where: { $0.pid == pid }), let b = app.bundleID else { return NSSound.beep() }
        let letter = String(ch)
        c.model.change { d in
            d.settings.switcher.letters.custom.removeAll { $0.letter == letter || $0.app.bundleID == b }
            d.settings.switcher.letters.custom.append(LetterApp(letter, AppRef(bundleID: b, name: app.name, path: app.path)))
        }
        Feedback.shared.hud(String(format: L("%@ is now %@%@"), app.name, settings.letters.trigger.label, letter.uppercased()), model: c.model)
    }

    // MARK: Window hints (H-A5.25)

    static let hintLetters = Array("asdfjklghqweruiopzxcvbnmty")

    func showHints() -> String? {
        guard System.accessibilityGranted else { return L("Grabwell Hotkeys needs Accessibility access to list windows.") }
        let wins = sys.windows(pid: nil).filter { sys.frame($0) != nil }
        guard !wins.isEmpty else { return L("No windows available") }
        hintMap = [:]
        for (i, w) in wins.prefix(Self.hintLetters.count).enumerated() { hintMap[Self.hintLetters[i]] = w }
        c.host.engineCall { e, _ in e.capturingKeys = true; return [] }
        hintsShown = true
        let pairs = Self.hintLetters.compactMap { l in hintMap[l].map { (l, $0) } }
        if System.selfTest {
            System.record("hints: " + pairs.map { "\($0.0) \($0.1.title)" }.joined(separator: ", "))
            return nil
        }
        let h = NSScreen.screens.first?.frame.height ?? 0
        for s in NSScreen.screens {
            let top = CGRect(x: s.frame.minX, y: h - s.frame.maxY, width: s.frame.width, height: s.frame.height)
            let badges = pairs.compactMap { l, w -> (String, CGPoint)? in
                guard let f = sys.frame(w), top.contains(CGPoint(x: f.midX, y: f.midY)) else { return nil }
                return (String(l).uppercased(), CGPoint(x: f.midX - top.minX, y: f.midY - top.minY))
            }
            guard !badges.isEmpty else { continue }
            let p = Overlay.panel()
            p.contentView = NSHostingView(rootView: BadgeLayer(badges: badges, big: true))
            p.setFrame(s.frame, display: true)
            p.orderFrontRegardless()
            hintPanels.append(p)
        }
        return nil
    }

    private func hintPicked(_ ch: Character?) {
        c.host.engineCall { e, _ in e.capturingKeys = false; return [] }
        hintPanels.forEach { $0.orderOut(nil) }; hintPanels = []
        hintsShown = false
        guard let ch, let w = hintMap[ch] else { if System.selfTest { System.record("hints closed") }; return }
        sys.raise(w)
        noteUsed(w.pid)
        c.windowManager.noteFocus()
    }

    // MARK: Dock badges (H-A9.22)

    /// Watches the modifier keys while Dock badges are on.
    func settingsChanged() {
        let want = settings.dockBadges && !System.selfTest
        if want, flagsMonitors.isEmpty {
            let h: (NSEvent) -> Void = { [weak self] e in self?.dockFlags(Mods(cgFlags: UInt64(e.cgEvent?.flags.rawValue ?? 0))) }
            if let m = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: h) { flagsMonitors.append(m) }
            if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { h($0); return $0 }) { flagsMonitors.append(m) }
        } else if !want, !flagsMonitors.isEmpty {
            flagsMonitors.forEach(NSEvent.removeMonitor); flagsMonitors = []
            hideDockBadges()
        }
    }

    func dockFlags(_ mods: Mods) {
        let s = settings
        dockWork?.cancel(); dockWork = nil
        guard s.dockBadges, Engine.exactly(mods.subtracting(.capsLock), s.dockBadgeMods) else { return hideDockBadges() }
        if System.selfTest { return showDockBadges() }
        let w = DispatchWorkItem { [weak self] in self?.showDockBadges() }
        dockWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(max(0, s.dockBadgeDelayMs)), execute: w)
    }

    private func showDockBadges() {
        let list = DockBadges.list(c.model.doc)
        guard !list.isEmpty else { return }
        dockBadgesShown = true
        if System.selfTest { return System.record("dock badges: " + list.map { "\($0.app) \($0.keys)" }.joined(separator: ", ")) }
        let icons = System.dockIcons()
        guard let screen = NSScreen.screens.first else { return }
        let h = screen.frame.height
        let badges = list.compactMap { b -> (String, CGPoint)? in
            guard let icon = icons.first(where: { $0.title == b.app }) else { return nil }
            return (b.keys, CGPoint(x: icon.frame.midX, y: icon.frame.minY + 6))
        }
        guard !badges.isEmpty else { return }
        let p = dockPanel ?? Overlay.panel()
        dockPanel = p
        p.contentView = NSHostingView(rootView: BadgeLayer(badges: badges, big: false))
        p.setFrame(NSRect(x: 0, y: 0, width: screen.frame.width, height: h), display: true)
        p.orderFrontRegardless()
    }

    func hideDockBadges() {
        guard dockBadgesShown else { return }
        dockBadgesShown = false
        if System.selfTest { return System.record("dock badges hidden") }
        dockPanel?.orderOut(nil)
    }
}

extension System {
    /// The self-test's running apps.
    static var testSwitcherApps: [SwitcherController.AppInfo] = []

    /// Dock icons with their titles and top-left frames, through Accessibility.
    static func dockIcons() -> [(title: String, frame: CGRect)] {
        guard !selfTest, let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return [] }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.3)
        func kids(_ e: AXUIElement) -> [AXUIElement] {
            var v: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &v) == .success ? (v as? [AXUIElement] ?? []) : []
        }
        var out: [(String, CGRect)] = []
        for list in kids(app) {
            for item in kids(list) {
                var t: CFTypeRef?, p: CFTypeRef?, s: CFTypeRef?
                guard AXUIElementCopyAttributeValue(item, kAXTitleAttribute as CFString, &t) == .success, let title = t as? String,
                      AXUIElementCopyAttributeValue(item, kAXPositionAttribute as CFString, &p) == .success, let p,
                      AXUIElementCopyAttributeValue(item, kAXSizeAttribute as CFString, &s) == .success, let s else { continue }
                var pt = CGPoint.zero, sz = CGSize.zero
                AXValueGetValue(p as! AXValue, .cgPoint, &pt); AXValueGetValue(s as! AXValue, .cgSize, &sz)
                out.append((title, CGRect(origin: pt, size: sz)))
            }
        }
        return out
    }
}

// MARK: - Views

struct SwitcherView: View {
    @Bindable var state: SwitcherViewState
    let controller: SwitcherController
    let screenWidth: Double

    var body: some View {
        let cfg = state.config
        let tile = cfg.size.tile(count: state.list.count, screenWidth: screenWidth)
        VStack(spacing: 10) {
            if cfg.preview, let e = state.current, let id = e.window, let img = state.thumbs[id] {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).frame(maxWidth: 520, maxHeight: 320).clipShape(RoundedRectangle(cornerRadius: 8))
            }
            if state.filtering {
                HStack {
                    Image(systemName: "magnifyingglass")
                    Text(state.text.isEmpty ? L("Type to find a window") : state.text).foregroundStyle(state.text.isEmpty ? .secondary : .primary)
                    Spacer()
                }.padding(.horizontal, 6)
            }
            if state.list.isEmpty {
                Text(L("Nothing matches")).foregroundStyle(.secondary).padding()
            } else if cfg.style == .titles {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(state.list.enumerated()), id: \.offset) { i, e in
                                row(e, i).id(i)
                            }
                        }
                    }
                    .frame(width: 460).frame(maxHeight: 520)
                    .onChange(of: state.index) { proxy.scrollTo(state.index) }
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(state.list.enumerated()), id: \.offset) { i, e in
                                tileView(e, i, tile).id(i)
                            }
                        }
                    }
                    .onChange(of: state.index) { proxy.scrollTo(state.index) }
                }
                if let e = state.current { Text(e.label(cfg.titleShows)).font(.headline).lineLimit(1) }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .fixedSize()
    }

    private func tileView(_ e: SwitcherEntry, _ i: Int, _ size: Double) -> some View {
        let thumb = e.window.flatMap { state.thumbs[$0] }
        return VStack(spacing: 4) {
            SwiftUI.Group {
                if state.config.style == .thumbnails, let thumb {
                    Image(nsImage: thumb).resizable().aspectRatio(contentMode: .fit)
                } else {
                    Image(nsImage: SwitcherIcons.icon(e)).resizable().aspectRatio(contentMode: .fit).padding(size * 0.12)
                }
            }
            .frame(width: size, height: state.config.style == .thumbnails ? size * 0.7 : size * 0.8)
            if state.config.style == .thumbnails { Text(e.label(.window)).font(.caption).lineLimit(1).frame(width: size) }
        }
        .padding(6)
        .background(i == state.index ? Color.accentColor.opacity(0.35) : .clear, in: RoundedRectangle(cornerRadius: 10))
        .opacity(e.minimized || e.hidden || !e.running ? 0.55 : 1)
        .contentShape(Rectangle())
        .onHover { if $0 { controller.hover(i) } }
        .onTapGesture { controller.click(i) }
        .onDrop(of: [.fileURL], isTargeted: Binding(get: { false }, set: { controller.dragHover(i, $0) })) { providers in
            SwitcherIcons.urls(providers) { controller.drop($0, on: i) }
            return true
        }
        .help(e.label(.both))
    }

    private func row(_ e: SwitcherEntry, _ i: Int) -> some View {
        HStack {
            Image(nsImage: SwitcherIcons.icon(e)).resizable().frame(width: 20, height: 20)
            Text(e.label(state.config.titleShows)).lineLimit(1)
            Spacer()
            if e.minimized { Image(systemName: "minus.square").foregroundStyle(.secondary) }
            if !e.running { Text(L("Not open")).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(i == state.index ? Color.accentColor.opacity(0.35) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onHover { if $0 { controller.hover(i) } }
        .onTapGesture { controller.click(i) }
        .onDrop(of: [.fileURL], isTargeted: Binding(get: { false }, set: { controller.dragHover(i, $0) })) { providers in
            SwitcherIcons.urls(providers) { controller.drop($0, on: i) }
            return true
        }
    }
}

enum SwitcherIcons {
    static func icon(_ e: SwitcherEntry) -> NSImage {
        if e.running, let i = NSRunningApplication(processIdentifier: e.pid)?.icon { return i }
        if let b = e.bundleID, let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: b) { return NSWorkspace.shared.icon(forFile: u.path) }
        return NSImage(systemSymbolName: "app", accessibilityDescription: nil) ?? NSImage()
    }
    static func urls(_ providers: [NSItemProvider], done: @escaping ([URL]) -> Void) {
        var out: [URL] = []
        let g = DispatchGroup()
        for p in providers {
            g.enter()
            _ = p.loadObject(ofClass: URL.self) { u, _ in if let u { DispatchQueue.main.async { out.append(u) } }; g.leave() }
        }
        g.notify(queue: .main) { if !out.isEmpty { done(out) } }
    }
}

/// Letters or shortcuts drawn at points in a full-screen overlay (window hints, Dock badges). Points are top-left based.
struct BadgeLayer: View {
    let badges: [(String, CGPoint)]
    let big: Bool
    var body: some View {
        GeometryReader { _ in
            ForEach(Array(badges.enumerated()), id: \.offset) { _, b in
                Text(b.0)
                    .font(big ? .system(size: 34, weight: .bold, design: .rounded) : .system(size: 12, weight: .semibold))
                    .padding(.horizontal, big ? 14 : 5).padding(.vertical, big ? 6 : 2)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: big ? 10 : 5))
                    .foregroundStyle(.white)
                    .position(x: b.1.x, y: b.1.y)
            }
        }
    }
}

// MARK: - Launcher (H-A5.24)

@Observable final class LauncherState {
    var query = ""
    var index = 0
    var apps: [LauncherApp] = []
}

struct LauncherApp: Hashable {
    var ref: AppRef
    var pid: Int32?
    var kind: Kind
    enum Kind: Int { case running, listed, installed }
}

/// Running, listed and installed apps in one pick list: Return switches to or opens the one chosen.
final class Launcher: NSObject, NSWindowDelegate {
    static let shared = Launcher()
    private var panel: KeyPanel?
    let state = LauncherState()
    private weak var controller: AppController?

    func show(_ c: AppController) {
        controller = c
        state.query = ""; state.index = 0
        state.apps = Self.apps(c)
        if System.selfTest { return System.record("launcher: " + state.apps.prefix(6).map(\.ref.name).joined(separator: " | ")) }
        let p = panel ?? {
            let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 360), styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                             backing: .buffered, defer: true)
            p.titleVisibility = .hidden; p.titlebarAppearsTransparent = true
            p.level = .modalPanel; p.isMovableByWindowBackground = true; p.delegate = self
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            return p
        }()
        panel = p
        p.contentViewController = NSHostingController(rootView: LauncherView(state: state, launcher: self))
        p.setContentSize(NSSize(width: 520, height: 360))
        p.center()
        p.makeKeyAndOrderFront(nil)
    }

    static func apps(_ c: AppController) -> [LauncherApp] {
        var out: [LauncherApp] = []
        let running = c.switcher.runningApps()
        let order = System.selfTest ? [] : c.runner.history.mru
        for a in running.sorted(by: { (order.firstIndex(of: $0.pid) ?? 999) < (order.firstIndex(of: $1.pid) ?? 999) }) {
            out.append(LauncherApp(ref: AppRef(bundleID: a.bundleID ?? "", name: a.name, path: a.path), pid: a.pid, kind: .running))
        }
        let s = c.model.doc.settings.switcher
        for r in s.switchers.flatMap(\.launchList) + s.letters.custom.map(\.app) where !out.contains(where: { $0.ref.bundleID == r.bundleID }) {
            out.append(LauncherApp(ref: r, pid: nil, kind: .listed))
        }
        if !System.selfTest {
            for r in RunByName.installedApps() where !out.contains(where: { $0.ref.bundleID == r.bundleID }) {
                out.append(LauncherApp(ref: r, pid: nil, kind: .installed))
            }
        }
        return out
    }

    static func filtered(_ apps: [LauncherApp], _ q: String) -> [LauncherApp] {
        let q = q.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return apps.filter { $0.kind != .installed } }
        let hits = apps.filter { $0.ref.name.lowercased().contains(q) }
        return hits.filter { $0.ref.name.lowercased().hasPrefix(q) } + hits.filter { !$0.ref.name.lowercased().hasPrefix(q) }
    }

    func pick(_ a: LauncherApp) {
        close()
        guard let c = controller else { return }
        if let pid = a.pid { c.switcher.activateApp(pid, name: a.ref.name) }
        else { System.openApp(a.ref) { err in if let err { c.model.add(.failed, err) } } }
    }
    /// For the self-test: type and press Return.
    func pick(query: String) {
        let hits = Self.filtered(state.apps, query)
        if let a = hits.first { pick(a) }
    }

    func close() { panel?.orderOut(nil) }
    func windowDidResignKey(_ notification: Notification) { close() }
}

struct LauncherView: View {
    @Bindable var state: LauncherState
    let launcher: Launcher
    @FocusState private var focused: Bool

    var body: some View {
        let hits = Launcher.filtered(state.apps, state.query)
        VStack(spacing: 0) {
            TextField(L("Switch to or open an app"), text: $state.query)
                .textFieldStyle(.plain).font(.title2).padding(14).focused($focused)
                .onSubmit { if hits.indices.contains(state.index) { launcher.pick(hits[state.index]) } }
                .onChange(of: state.query) { state.index = 0 }
                .onKeyPress(.downArrow) { state.index = min(state.index + 1, max(hits.count - 1, 0)); return .handled }
                .onKeyPress(.upArrow) { state.index = max(state.index - 1, 0); return .handled }
                .onKeyPress(.escape) { launcher.close(); return .handled }
            Divider()
            if hits.isEmpty {
                Text(L("Nothing matches")).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List(Array(hits.enumerated()), id: \.offset) { i, a in
                        HStack {
                            Image(nsImage: a.pid.flatMap { NSRunningApplication(processIdentifier: $0)?.icon }
                                  ?? a.ref.path.map { NSWorkspace.shared.icon(forFile: $0) } ?? NSImage()).resizable().frame(width: 20, height: 20)
                            Text(a.ref.name)
                            Spacer()
                            Text(a.kind == .running ? L("Running") : a.kind == .listed ? L("Listed") : "").font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                        .listRowBackground(i == state.index ? Color.accentColor.opacity(0.25) : Color.clear)
                        .contentShape(Rectangle())
                        .onTapGesture { launcher.pick(a) }
                        .id(i)
                    }
                    .onChange(of: state.index) { proxy.scrollTo(state.index) }
                }
            }
        }
        .onAppear { focused = true }
    }
}
