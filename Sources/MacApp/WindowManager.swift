import AppKit
import HotkeyCore
import SwiftUI

/// Runs window commands and watches window drags, modifier-drags and the pointer for focus (M7). All window
/// reading and writing goes through `WindowSystem`.
final class WindowManager {
    let model: AppModel
    let sys: WindowSystem
    weak var controller: AppController?

    /// Frames before our changes, newest last, per window (H-A5.75).
    private var history: [Int: [CGRect]] = [:]
    /// Frames before a snap, so dragging away can restore the size (H-A5.90).
    private var preSnap: [Int: CGRect] = [:]
    private var savedFrames: [Int: (WinRef, CGRect)] = [:]
    private var remembered: [Int: WinRef] = [:]
    private var focusHistory: [WinRef] = []

    init(model: AppModel, system: WindowSystem) {
        self.model = model
        sys = system
    }

    private var s: WindowSettings { model.doc.settings.windows }

    // MARK: Screens

    func usable(_ a: ScreenArea) -> CGRect {
        WindowMath.usable(a.visible, stageManager: s.respectStageManager && sys.stageManagerOn, strip: s.stageStripWidth)
    }
    private func screen(for frame: CGRect) -> (Int, ScreenArea) {
        let all = sys.screens()
        let i = WindowMath.screenIndex(of: frame, screens: all.map(\.frame))
        return (i, all[i])
    }
    private func pointerScreen() -> ScreenArea {
        let p = sys.pointer()
        return sys.screens().first { $0.frame.contains(p) } ?? sys.screens()[0]
    }

    // MARK: Targets

    func resolve(_ t: WindowTarget) -> WinRef? {
        switch t {
        case .front: return sys.frontWindow()
        case .underPointer: return sys.windowUnder(sys.pointer())
        case .titled(let m, let app):
            let all = sys.windows(pid: nil)
            return all.first { w in m.check(w.title) && (app.map { a in a.bundleID == w.bundleID || a.name == w.app } ?? true) }
        case .index(let n):
            guard let f = sys.frontWindow() else { return nil }
            let ws = sys.windows(pid: f.pid)
            return ws.indices.contains(n - 1) ? ws[n - 1] : nil
        }
    }

    // MARK: Running commands

    /// Runs a command; returns an error to show, or nil (H-A5.251).
    func run(_ c: WindowCommand, _ t: WindowTarget) -> String? {
        guard System.accessibilityGranted else { return cant(L("Window commands need Accessibility permission.")) }
        let w = resolve(t)
        if c.needsWindow, w == nil { return cant(L("There's no window to act on.")) }
        switch c {
        case .place(var p):
            guard let w, let f = sys.frame(w) else { return cant(L("That window can't be read.")) }
            let (_, area) = screen(for: f)
            let u = usable(area)
            if s.cycleSizes { p = WindowMath.cycled(p, window: f, screen: u, gap: s.gap, screenGap: s.screenGap) }
            return apply(w, from: f, to: WindowMath.frame(p, window: f, screen: u, gap: s.gap, screenGap: s.screenGap))
        case .display(let d, let fit):
            guard let w, let f = sys.frame(w) else { return cant(L("That window can't be read.")) }
            let all = sys.screens()
            guard all.count > 1 else { return cant(L("There's only one display.")) }
            // Displays in order from left to right.
            let order = all.indices.sorted { all[$0].frame.minX < all[$1].frame.minX }
            let (i, area) = screen(for: f)
            let pos = order.firstIndex(of: i) ?? 0
            let to = all[order[(pos + (d == .next ? 1 : order.count - 1)) % order.count]]
            return apply(w, from: f, to: WindowMath.toScreen(f, from: usable(area), to: usable(to), fit: fit))
        case .restore:
            guard let w else { return cant(L("There's no window to act on.")) }
            guard var stack = history[w.id], let last = stack.popLast() else { return cant(L("This window hasn't been moved by a hotkey yet.")) }
            history[w.id] = stack
            sys.setFrame(w, last)
            return nil
        case .state(let st): return state(st, w)
        case .exact(let e):
            guard let w, let f = sys.frame(w) else { return cant(L("That window can't be read.")) }
            let area: ScreenArea = e.screen == .pointer ? pointerScreen() : e.screen == .main ? sys.screens()[0] : screen(for: f).1
            return apply(w, from: f, to: WindowMath.exact(e, window: f, screen: usable(area)))
        case .grow(let g):
            guard let w, let f = sys.frame(w) else { return cant(L("That window can't be read.")) }
            return apply(w, from: f, to: WindowMath.grow(f, by: g ? s.step : -s.step, screen: usable(screen(for: f).1)))
        case .nudge(let d):
            guard let w, let f = sys.frame(w) else { return cant(L("That window can't be read.")) }
            return apply(w, from: f, to: WindowMath.nudge(f, d, by: s.step, screen: usable(screen(for: f).1)))
        case .moveWithPointer(let sw): setPointerMode(.move, sw)
        case .resizeWithPointer(let sw): setPointerMode(.resize, sw)
        case .saveLayout(let name): saveLayout(name)
        case .restoreLayout(let id): return restoreLayout(id)
        case .saveFrame(let n):
            guard let w, let f = sys.frame(w) else { return cant(L("That window can't be read.")) }
            savedFrames[n] = (w, f)
            Feedback.shared.hud(String(format: L("Window place %d remembered"), n), model: model)
        case .restoreFrame(let n):
            guard let (saved, f) = savedFrames[n] else { return cant(String(format: L("Nothing remembered in slot %d yet."), n)) }
            let target = sys.frame(saved) != nil ? saved : w
            guard let target, let now = sys.frame(target) else { return cant(L("There's no window to act on.")) }
            return apply(target, from: now, to: f)
        case .tile:
            guard let front = sys.frontWindow() else { return cant(L("There's no window to act on.")) }
            let ws = sys.windows(pid: front.pid).filter { !sys.isMinimized($0) }
            guard let f = sys.frame(front) else { return cant(L("That window can't be read.")) }
            let frames = WindowMath.tile(ws.count, screen: usable(screen(for: f).1).insetBy(dx: s.screenGap, dy: s.screenGap), gap: s.gap)
            for (win, r) in zip(ws, frames) { if let old = sys.frame(win) { push(win, old) }; sys.setFrame(win, r) }
        case .native(let n):
            let app = System.selfTest ? nil : NSWorkspace.shared.frontmostApplication
            if let err = System.pressMenu(n.menuPath, in: app) { return cant(err + " " + L("macOS 15 or later has these in the Window menu.")) }
        case .focus(let m): return focus(m)
        case .remember(let n):
            remembered[n] = w
            Feedback.shared.hud(String(format: L("Window %d remembered"), n), model: model)
        case .returnTo(let n):
            guard let r = remembered[n], sys.frame(r) != nil else { return cant(String(format: L("The window in slot %d is gone."), n)) }
            noteFocus(); sys.raise(r)
        case .toSpace(let sp): return toSpace(w!, sp)
        case .focusFollowsMouse(let sw):
            let on = sw == .toggle ? !s.focusFollowsMouse : sw == .on
            model.change { $0.settings.windows.focusFollowsMouse = on }
            Feedback.shared.hud(on ? L("Focus follows the pointer: on") : L("Focus follows the pointer: off"), model: model)
        case .keepOnTop(let sw):
            guard let w, let f = sys.frame(w), let n = sys.windowNumber(w) else { return cant(L("That window can't be read.")) }
            let on = sw == .toggle ? !PinnedWindows.shared.isPinned(n) : sw == .on
            if on { PinnedWindows.shared.pin(w, number: n, frame: f, manager: self) } else { PinnedWindows.shared.unpin(n) }
        case .snapArea(let id):
            guard let a = s.snapAreas.first(where: { $0.id == id }) else { return cant(L("That snap area no longer exists.")) }
            guard let w, let f = sys.frame(w) else { return cant(L("That window can't be read.")) }
            if let item = a.runItem { controller?.runnerRun(item) }
            if a.target.width > 0, a.target.height > 0 { return apply(w, from: f, to: SnapZones.frame(a, screen: usable(screen(for: f).1))) }
        case .stageManager(let sw):
            let on = sw == .toggle ? !sys.stageManagerOn : sw == .on
            System.runShell("defaults write com.apple.WindowManager GloballyEnabled -bool \(on ? "true" : "false")") { code, out in
                if code != 0 { DispatchQueue.main.async { self.model.add(.failed, String(format: L("Stage Manager couldn't be switched: %@"), out)) } }
            }
        }
        return nil
    }

    /// Says why a command didn't act, as a notice if set (H-A5.251).
    private func cant(_ why: String) -> String {
        if s.hudWhenCantAct { Feedback.shared.hud(why, model: model) }
        return why
    }

    private func push(_ w: WinRef, _ f: CGRect) {
        var st = history[w.id] ?? []
        if st.last.map({ !WindowMath.close($0, f) }) ?? true { st.append(f) }
        history[w.id] = Array(st.suffix(10))
    }

    private func apply(_ w: WinRef, from f: CGRect, to r: CGRect) -> String? {
        // Already there: nothing to step back to later.
        if WindowMath.close(f, r, tolerance: 0.5) { return nil }
        push(w, f)
        guard sys.setFrame(w, r) else { return cant(L("This window can't be moved or resized.")) }
        // A window with a fixed size: centred in the space instead.
        if let now = sys.frame(w), abs(now.width - r.width) > 4 || abs(now.height - r.height) > 4 {
            let centred = CGRect(x: r.midX - now.width / 2, y: r.midY - now.height / 2, width: now.width, height: now.height).integral
            sys.setFrame(w, centred)
            if s.hudWhenCantAct { Feedback.shared.hud(L("This window has a fixed size"), model: model) }
        }
        return nil
    }

    private func state(_ st: WindowStateChange, _ target: WinRef?) -> String? {
        let forOneWindow: [WindowStateChange] = [.minimize, .zoom, .close, .closeOrQuit, .bringToFront, .fullScreen]
        if forOneWindow.contains(st), target == nil { return cant(L("There's no window to act on.")) }
        let w = target ?? WinRef(id: 0, pid: 0, app: "", bundleID: nil, title: "")
        switch st {
        case .minimize: sys.setMinimized(w, true)
        case .zoom: sys.press(w, .zoom)
        case .close: sys.press(w, .close)
        case .closeOrQuit:
            let others = sys.windows(pid: w.pid).filter { $0.id != w.id }
            if others.isEmpty { sys.quitApp(w.pid) } else { sys.press(w, .close) }
        case .bringToFront: noteFocus(); sys.raise(w)
        case .fullScreen: sys.toggleFullScreen(w)
        case .hideApp:
            guard let f = sys.frontWindow() else { return cant(L("There's no window to act on.")) }
            sys.hideApp(f.pid)
        case .unminimizeAll, .minimizeAllOfApp, .zoomAllOfApp:
            guard let f = sys.frontWindow() ?? sys.windows(pid: nil).first else { return cant(L("There's no window to act on.")) }
            for x in sys.windows(pid: f.pid) {
                switch st {
                case .unminimizeAll: if sys.isMinimized(x) { sys.setMinimized(x, false) }
                case .minimizeAllOfApp: sys.setMinimized(x, true)
                default: sys.press(x, .zoom)
                }
            }
        case .gather, .gatherMaximized:
            // Every window onto the pointer's screen (H-A5.86).
            let to = pointerScreen()
            for x in sys.windows(pid: nil) {
                guard let f = sys.frame(x) else { continue }
                let (_, from) = screen(for: f)
                if from == to && st == .gather { continue }
                push(x, f)
                sys.setFrame(x, WindowMath.toScreen(f, from: usable(from), to: usable(to), fit: st == .gather ? .center : .maximize))
            }
        }
        return nil
    }

    // MARK: Focus (H-A5.87, H-A5.88)

    func noteFocus() {
        if let f = sys.frontWindow() { focusHistory.removeAll { $0.id == f.id }; focusHistory.append(f); focusHistory = Array(focusHistory.suffix(20)) }
    }

    private func focus(_ m: FocusMove) -> String? {
        guard let front = sys.frontWindow() else { return cant(L("There's no window to act on.")) }
        let target: WinRef?
        switch m {
        case .nextOfApp, .previousOfApp:
            let ws = sys.windows(pid: front.pid).filter { !sys.isMinimized($0) }
            guard ws.count > 1 else { return cant(L("The app has only one window.")) }
            target = m == .nextOfApp ? ws[1] : ws.last
        case .nextVisible, .previousVisible:
            let ws = sys.windows(pid: nil)
            guard ws.count > 1 else { return cant(L("There's only one window on screen.")) }
            target = m == .nextVisible ? ws[1] : ws.last
        case .direction(let d):
            guard let f = sys.frame(front) else { return cant(L("That window can't be read.")) }
            let others = sys.windows(pid: nil).filter { $0.id != front.id }
            let frames = others.compactMap { o in sys.frame(o).map { (o, $0) } }
            target = WindowMath.neighbour(of: f, among: frames.map(\.1), d).map { frames[$0].0 }
            if target == nil { return cant(String(format: L("No window to the %@."), L(d.rawValue))) }
        case .previousWindow:
            target = focusHistory.last { $0.id != front.id && sys.frame($0) != nil }
            if target == nil { return cant(L("No window was used before this one.")) }
        }
        guard let target else { return nil }
        noteFocus()
        sys.raise(target)
        return nil
    }

    // MARK: Desktops (H-A5.122)

    /// Holds the window by its title bar while pressing the Desktop shortcut, so macOS carries it along. Needs the
    /// "Switch to Desktop N" shortcuts on in Keyboard settings for numbers.
    private func toSpace(_ w: WinRef, _ sp: Space) -> String? {
        guard let f = sys.frame(w) else { return cant(L("That window can't be read.")) }
        let grip = CGPoint(x: f.minX + 60, y: f.minY + 12)
        let key: Combo
        switch sp {
        case .left: key = Combo(code: 123, [.control])
        case .right: key = Combo(code: 124, [.control])
        case .number(let n):
            let codes: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
            guard (1...9).contains(n) else { return cant(L("Desktops 1 to 9 only.")) }
            key = Combo(code: codes[n - 1], [.control])
        }
        if System.selfTest { System.record("win to \(sp.label) \(w.title)"); return nil }
        let src = CGEventSource(stateID: .hidSystemState)
        CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: grip, mouseButton: .left)?.post(tap: .cghidEventTap)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            System.post([Synth(.down, key.key, key.mods.concrete), Synth(.up, key.key, key.mods.concrete)])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: grip, mouseButton: .left)?.post(tap: .cghidEventTap)
            }
        }
        return nil
    }

    // MARK: Layouts (H-A5.80)

    private func saveLayout(_ name: String) {
        var l = model.doc.windowLayouts.first { $0.name == name } ?? WindowLayout(name: name)
        l.windows = sys.windows(pid: nil).compactMap { w in
            sys.frame(w).map { WindowLayout.Entry(app: AppRef(bundleID: w.bundleID ?? "", name: w.app), title: w.title, frame: $0) }
        }
        let saved = l
        model.change { d in
            if let i = d.windowLayouts.firstIndex(where: { $0.id == saved.id }) { d.windowLayouts[i] = saved } else { d.windowLayouts.append(saved) }
        }
        Feedback.shared.hud(String(format: L("Layout “%@” saved (%d windows)"), name, saved.windows.count), model: model)
    }

    func restoreLayout(_ id: UUID) -> String? {
        guard let l = model.doc.windowLayouts.first(where: { $0.id == id }) else { return cant(L("That layout no longer exists.")) }
        let all = sys.windows(pid: nil)
        var used = Set<Int>()
        var missing: [AppRef] = []
        for e in l.windows {
            // The same title first, then any unused window of the app.
            let ofApp = all.filter { $0.bundleID == e.app.bundleID && !used.contains($0.id) }
            guard let w = ofApp.first(where: { $0.title == e.title }) ?? ofApp.first else {
                if !missing.contains(e.app) { missing.append(e.app) }
                continue
            }
            used.insert(w.id)
            if let f = sys.frame(w) { push(w, f) }
            sys.setFrame(w, e.frame)
        }
        if l.hideOthers {
            // A workspace: the other apps are hidden.
            let keep = Set(l.windows.map(\.app.bundleID))
            var hidden = Set<Int32>()
            for w in all where !keep.contains(w.bundleID ?? "") && !hidden.contains(w.pid) { hidden.insert(w.pid); sys.hideApp(w.pid) }
        }
        if l.launchApps, !missing.isEmpty {
            for a in missing { System.openApp(a) { _ in } }
            // Opened apps get their places once their windows are up.
            if !System.selfTest { DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in _ = self?.restoreLayoutOnce(l) } }
        }
        return nil
    }
    private func restoreLayoutOnce(_ l: WindowLayout) -> Bool {
        for e in l.windows {
            let ofApp = sys.windows(pid: nil).filter { $0.bundleID == e.app.bundleID }
            if let w = ofApp.first(where: { $0.title == e.title }) ?? ofApp.first { sys.setFrame(w, e.frame) }
        }
        return true
    }

    // MARK: Pointer modes (H-A5.79)

    enum PointerMode { case move, resize }
    private(set) var pointerMode: PointerMode?
    private var pointerGrab: (w: WinRef, start: CGPoint, frame: CGRect)?

    private func setPointerMode(_ m: PointerMode, _ sw: Switch) {
        let on = sw == .toggle ? pointerMode != m : sw == .on
        pointerMode = on ? m : nil
        pointerGrab = nil
        Feedback.shared.hud(on ? (m == .move ? L("Move the pointer to move the window; click to stop") : L("Move the pointer to resize the window; click to stop"))
                               : L("Pointer mode off"), model: model)
        reloadMonitors()
    }

    /// The pointer moved (with the modifiers held now): moves or resizes the window under it.
    func pointerMoved(to p: CGPoint, mods: Mods) {
        let modeByMods: PointerMode? = {
            guard s.pointerModsOn else { return nil }
            if !s.resizeMods.isEmpty, mods.kinds == s.resizeMods.kinds { return .resize }
            if !s.moveMods.isEmpty, mods.kinds == s.moveMods.kinds { return .move }
            return nil
        }()
        guard let mode = pointerMode ?? modeByMods else { pointerGrab = nil; return }
        if pointerGrab == nil {
            guard let w = sys.windowUnder(p) ?? (pointerMode != nil ? sys.frontWindow() : nil), let f = sys.frame(w) else { return }
            pointerGrab = (w, p, f); push(w, f)
            return
        }
        guard let g = pointerGrab else { return }
        let dx = p.x - g.start.x, dy = p.y - g.start.y
        guard hypot(dx, dy) >= CGFloat(s.pointerThreshold) else { return }
        let r = mode == .move ? g.frame.offsetBy(dx: dx, dy: dy)
                              : CGRect(origin: g.frame.origin, size: CGSize(width: max(120, g.frame.width + dx), height: max(80, g.frame.height + dy)))
        sys.setFrame(g.w, r)
    }

    func pointerClicked() { if pointerMode != nil { setPointerMode(pointerMode!, .off) } }

    // MARK: Focus follows the pointer (H-A5.93)

    private var hoverWork: DispatchWorkItem?
    func hover(at p: CGPoint) {
        guard s.focusFollowsMouse else { return }
        hoverWork?.cancel()
        let go = { [weak self] in
            guard let self, let w = self.sys.windowUnder(p), w.id != self.sys.frontWindow()?.id else { return }
            self.noteFocus(); self.sys.raise(w)
        }
        if System.selfTest { return go() }
        let work = DispatchWorkItem(block: go)
        hoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(s.focusDelayMs), execute: work)
    }

    // MARK: Dragging (H-A4.63, H-A4.90, H-A5.90–H-A5.92)

    private var drag: (w: WinRef, start: CGRect, moving: Bool, zone: HotkeyCore.WindowPlacement?, area: SnapArea?, since: Date)?
    private(set) var previewFrame: CGRect?

    func mouseDown(at p: CGPoint) {
        pointerClicked()
        guard let w = sys.windowUnder(p), let f = sys.frame(w) else { drag = nil; return }
        drag = (w, f, false, nil, nil, Date())
    }

    func mouseDragged(to p: CGPoint, mods: Mods) {
        guard var d = drag, let now = sys.frame(d.w) else { return }
        if !d.moving {
            // A window drag: it moved and kept its size (so it's the title bar, not a resize).
            guard abs(now.minX - d.start.minX) + abs(now.minY - d.start.minY) > 2, WindowMath.close(CGRect(origin: .zero, size: now.size), CGRect(origin: .zero, size: d.start.size)) else { return }
            d.moving = true
            controller?.fireEvent(.windowDragStarted)
            // Dragged away from a snap: back to its size before (H-A5.90).
            if s.restoreSizeWhenDraggedAway, let old = preSnap.removeValue(forKey: d.w.id) {
                let rel = (p.x - now.minX) / max(now.width, 1)
                sys.setFrame(d.w, CGRect(x: p.x - rel * old.width, y: now.minY, width: old.width, height: old.height).integral)
            }
        }
        guard s.snapByDragging || !s.snapAreas.isEmpty else { drag = d; return }
        let screen = sys.screens().first { $0.frame.contains(p) } ?? sys.screens()[0]
        let app = RunningApp(bundleID: d.w.bundleID, name: d.w.app)
        let area = SnapZones.area(at: p, screen: screen.frame, areas: s.snapAreas, held: mods, app: app)
        var zone: HotkeyCore.WindowPlacement? = nil
        if area == nil, s.snapByDragging {
            if s.snapMenu, SnapMenu.isNear(p, screen.frame) {
                zone = SnapMenu.placement(at: p, screen.frame)
                SnapPreview.shared.menu(screen.frame)
            } else {
                SnapPreview.shared.hideMenu()
                zone = SnapZones.placement(at: p, screen: screen.frame, margin: s.snapMargin)
            }
        }
        if zone != d.zone || area?.id != d.area?.id { d.since = Date() }
        d.zone = zone; d.area = area
        drag = d
        let u = usable(screen)
        let target = area.flatMap { $0.target.width > 0 && $0.target.height > 0 ? SnapZones.frame($0, screen: u) : nil } ?? zone.map { WindowMath.frame($0, window: now, screen: u, gap: s.gap, screenGap: s.screenGap) }
        previewFrame = target
        if s.snapPreview { SnapPreview.shared.show(target) }
    }

    func mouseUp(at p: CGPoint) {
        defer { drag = nil; previewFrame = nil; SnapPreview.shared.show(nil); SnapPreview.shared.hideMenu() }
        guard let d = drag, d.moving else { return }
        controller?.fireEvent(.windowDragEnded)
        guard let now = sys.frame(d.w) else { return }
        let waited = Date().timeIntervalSince(d.since) * 1000 >= Double(s.snapDelayMs)
        if waited, let a = d.area, let item = a.runItem {
            // An area that runs a hotkey; its frame too, unless it has none.
            controller?.runnerRun(item)
            if a.target.width > 0, a.target.height > 0, let target = previewFrame { preSnap[d.w.id] = d.start; push(d.w, d.start); sys.setFrame(d.w, target) }
        } else if waited, let target = previewFrame {
            preSnap[d.w.id] = d.start
            push(d.w, d.start)
            sys.setFrame(d.w, target)
        } else if s.snapToWindows {
            // Dropped near another window: line up with its edges (H-A5.92).
            let others = sys.windows(pid: nil).filter { $0.id != d.w.id }.compactMap { sys.frame($0) }
            let snapped = WindowMath.snapToWindows(now, others: others, distance: s.snapToWindowsDistance)
            if snapped != now { sys.setFrame(d.w, snapped) }
        }
    }

    // MARK: Monitors

    private var monitors: [Any] = []

    /// Listens to the mouse only while something needs it.
    func reloadMonitors() {
        monitors.forEach { NSEvent.removeMonitor($0) }; monitors = []
        guard !System.selfTest, System.accessibilityGranted else { return }
        let needsDrag = s.snapByDragging || !s.snapAreas.isEmpty || model.doc.items.contains { $0.enabled && $0.triggers.contains { if case .event = $0.kind { return true }; return false } }
        let needsMove = s.pointerModsOn || s.focusFollowsMouse || pointerMode != nil
        func flipped() -> CGPoint { sys.pointer() }
        if needsDrag {
            monitors.append(NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in self?.mouseDown(at: flipped()) } as Any)
            monitors.append(NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] e in
                self?.mouseDragged(to: flipped(), mods: Mods(cgFlags: UInt64(e.modifierFlags.rawValue))) } as Any)
            monitors.append(NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in self?.mouseUp(at: flipped()) } as Any)
        } else if pointerMode != nil {
            monitors.append(NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in self?.pointerClicked() } as Any)
        }
        if needsMove {
            monitors.append(NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] e in
                let p = flipped()
                self?.pointerMoved(to: p, mods: Mods(cgFlags: UInt64(e.modifierFlags.rawValue)))
                self?.hover(at: p)
            } as Any)
        }
    }
}

/// The translucent rectangle that shows where a dragged window will go, and the layout strip (H-A5.90, H-A4.90).
final class SnapPreview {
    static let shared = SnapPreview()
    private var panel: NSPanel?
    private var menuPanel: NSPanel?
    private var shown: CGRect?

    private func toAppKit(_ r: CGRect) -> CGRect {
        let h = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)
    }

    func show(_ r: CGRect?) {
        guard r != shown else { return }
        shown = r
        if System.selfTest { if let r { System.record("snap preview \(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))×\(Int(r.height))") }; return }
        guard let r else { panel?.orderOut(nil); return }
        let p = panel ?? overlay()
        panel = p
        p.contentView = NSHostingView(rootView: RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.2))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.accentColor, lineWidth: 2)))
        p.setFrame(toAppKit(r).insetBy(dx: 4, dy: 4), display: true)
        p.orderFrontRegardless()
    }

    func menu(_ screen: CGRect) {
        if System.selfTest { return }
        let tiles = SnapMenu.tiles(screen)
        guard let first = tiles.first, let last = tiles.last else { return }
        let box = first.1.union(last.1).insetBy(dx: -6, dy: -6)
        let p = menuPanel ?? overlay()
        menuPanel = p
        p.contentView = NSHostingView(rootView: HStack(spacing: SnapMenu.spacing) {
            ForEach(SnapMenu.placements, id: \.self) { pl in SnapTile(placement: pl) }
        }.padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)))
        p.setFrame(toAppKit(box), display: true)
        p.orderFrontRegardless()
    }
    func hideMenu() { menuPanel?.orderOut(nil) }

    private func overlay() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.level = .floating; p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        return p
    }
}

/// A small drawing of a placement, for the snap strip and pickers.
struct SnapTile: View {
    let placement: HotkeyCore.WindowPlacement
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 3).stroke(.secondary, lineWidth: 1)
                if let u = placement.unit {
                    RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(0.7))
                        .frame(width: g.size.width * u.width - 2, height: g.size.height * u.height - 2)
                        .offset(x: g.size.width * u.minX + 1, y: g.size.height * u.minY + 1)
                } else {
                    RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(0.7)).frame(width: g.size.width * 0.5, height: g.size.height * 0.6)
                        .offset(x: g.size.width * 0.25, y: g.size.height * 0.2)
                }
            }
        }
        .frame(width: SnapMenu.tileSize.width, height: SnapMenu.tileSize.height)
    }
}
