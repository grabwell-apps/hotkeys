import AppKit
import ApplicationServices
import HotkeyCore
import Observation
import SwiftUI

// MARK: - Where the elements come from

/// What keyboard clicking needs from the Mac. Real: Accessibility. Self-test: made-up elements.
protocol ClickSource: AnyObject {
    /// Everything clickable in the front window, plus the menu bar, menu extras and notifications as set.
    func targets(_ s: KeyClickSettings) -> [ClickTarget]
    func scrollAreas() -> [CGRect]
    /// The front app's menu items, every window, running apps (for the search palette).
    func menus() -> [ClickTarget]
    func windows() -> [ClickTarget]
    func apps() -> [ClickTarget]
    /// Opens a menu item, raises a window, switches to an app. Returns false when it couldn't.
    func activate(_ t: ClickTarget) -> Bool
    /// A text field has focus or a menu is open (the continuous palette closes then, H-A9.85).
    func typingOrMenu() -> Bool
}

/// Reads elements through Accessibility. Searches stop after 3,000 elements or 0.6 s, so a huge page can't hang it.
final class AXClickSource: ClickSource {
    private var elements: [Int: AXUIElement] = [:]
    private var winRefs: [Int: WinRef] = [:]
    private var pids: [Int: Int32] = [:]
    weak var controller: AppController?
    init(controller: AppController) { self.controller = controller }

    private func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }
    private func frame(_ e: AXUIElement) -> CGRect? {
        guard let p = attr(e, kAXPositionAttribute), let s = attr(e, kAXSizeAttribute) else { return nil }
        var pt = CGPoint.zero, sz = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &pt), AXValueGetValue(s as! AXValue, .cgSize, &sz) else { return nil }
        return CGRect(origin: pt, size: sz)
    }
    private func title(_ e: AXUIElement) -> String {
        for a in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXHelpAttribute, "AXPlaceholderValue"] {
            if let s = attr(e, a) as? String, !s.isEmpty { return s }
        }
        if let t = attr(e, "AXTitleUIElement"), let s = attr(t as! AXUIElement, kAXValueAttribute) as? String { return s }
        return ""
    }
    private func actions(_ e: AXUIElement) -> [String] {
        var names: CFArray?
        return AXUIElementCopyActionNames(e, &names) == .success ? (names as? [String] ?? []) : []
    }
    private var screensRect: CGRect {
        let h = NSScreen.screens.first?.frame.height ?? 0
        return NSScreen.screens.reduce(CGRect.null) { $0.union(CGRect(x: $1.frame.minX, y: h - $1.frame.maxY, width: $1.frame.width, height: $1.frame.height)) }
    }

    private func collect(_ root: AXUIElement, within clip: CGRect, place: ClickTarget.Place, into out: inout [ClickTarget], defaultButton: AXUIElement? = nil) {
        let deadline = Date().addingTimeInterval(0.6)
        var queue: [(AXUIElement, Int)] = [(root, 0)]
        var seen = 0
        while !queue.isEmpty, seen < 3000, Date() < deadline {
            let (e, depth) = queue.removeFirst()
            seen += 1
            let role = attr(e, kAXRoleAttribute) as? String ?? ""
            if let r = ClickRole.of(role), let f = frame(e), f.width > 2, f.height > 2, clip.intersects(f) {
                let acts = actions(e)
                let clickable = acts.contains(kAXPressAction) || acts.contains("AXShowMenu") || [.field, .link, .tab, .check, .menu].contains(r)
                    || (r == .cell && acts.contains(kAXPressAction))
                if clickable, r != .other || acts.contains(kAXPressAction) {
                    let id = elements.count + 1
                    elements[id] = e
                    out.append(ClickTarget(id: id, role: r, title: title(e), frame: f.intersection(clip), place: place,
                                           isDefault: defaultButton.map { CFEqual($0, e) } ?? false))
                }
            }
            if depth < 60, (attr(e, "AXHidden") as? Bool) != true {
                for c in attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] { queue.append((c, depth + 1)) }
            }
        }
    }

    func targets(_ s: KeyClickSettings) -> [ClickTarget] {
        elements = [:]
        guard let front = NSWorkspace.shared.frontmostApplication else { return [] }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        if s.enhanceElectron {
            // Chrome and Electron apps build their element tree only when asked (H-A11.66).
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            if ["com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser"].contains(front.bundleIdentifier ?? "") {
                AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            }
        }
        var out: [ClickTarget] = []
        let screens = screensRect
        if let w = attr(app, kAXFocusedWindowAttribute) {
            let win = w as! AXUIElement
            let clip = (frame(win) ?? screens).intersection(screens)
            let def = attr(win, "AXDefaultButton").map { $0 as! AXUIElement }
            collect(win, within: clip, place: .window, into: &out, defaultButton: def)
        }
        if s.includeMenuBar, let bar = attr(app, kAXMenuBarAttribute) {
            for item in attr(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                guard let f = frame(item) else { continue }
                let id = elements.count + 1; elements[id] = item
                out.append(ClickTarget(id: id, role: .menu, title: title(item), frame: f, place: .menuBar))
            }
        }
        if s.includeMenuExtras {
            for bid in ["com.apple.controlcenter", "com.apple.systemuiserver", front.bundleIdentifier ?? ""] {
                for ra in NSRunningApplication.runningApplications(withBundleIdentifier: bid) {
                    let a = AXUIElementCreateApplication(ra.processIdentifier)
                    if let extras = attr(a, "AXExtrasMenuBar") {
                        for item in attr(extras as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                            guard let f = frame(item) else { continue }
                            let id = elements.count + 1; elements[id] = item
                            out.append(ClickTarget(id: id, role: .menu, title: title(item), frame: f, place: .menuExtra))
                        }
                    }
                }
            }
        }
        if s.includeNotifications {
            for ra in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui") {
                let a = AXUIElementCreateApplication(ra.processIdentifier)
                for w in attr(a, kAXWindowsAttribute) as? [AXUIElement] ?? [] { collect(w, within: screens, place: .notification, into: &out) }
            }
        }
        return out
    }

    func scrollAreas() -> [CGRect] {
        guard let front = NSWorkspace.shared.frontmostApplication else { return [] }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        guard let w = attr(app, kAXFocusedWindowAttribute) else { return [] }
        var out: [CGRect] = []
        var queue: [(AXUIElement, Int)] = [(w as! AXUIElement, 0)]
        var seen = 0
        while !queue.isEmpty, seen < 2000 {
            let (e, d) = queue.removeFirst(); seen += 1
            if attr(e, kAXRoleAttribute) as? String == "AXScrollArea", let f = frame(e), f.width > 40, f.height > 40 { out.append(f) }
            if d < 40 { for c in attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] { queue.append((c, d + 1)) } }
        }
        return out
    }

    func menus() -> [ClickTarget] {
        guard let front = NSWorkspace.shared.frontmostApplication else { return [] }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        guard let bar = attr(app, kAXMenuBarAttribute) else { return [] }
        var out: [ClickTarget] = []
        func walk(_ e: AXUIElement, _ path: [String], _ depth: Int) {
            guard out.count < 800, depth < 4 else { return }
            for c in attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                let role = attr(c, kAXRoleAttribute) as? String ?? ""
                let t = attr(c, kAXTitleAttribute) as? String ?? ""
                if role == "AXMenuItem", !t.isEmpty, (attr(c, kAXEnabledAttribute) as? Bool) != false {
                    let id = 100_000 + out.count
                    elements[id] = c
                    out.append(ClickTarget(id: id, role: .menu, title: t, frame: .zero, place: .menus, path: (path + [t]).joined(separator: " ▸ ")))
                }
                let next = role == "AXMenuBarItem" || role == "AXMenuItem" ? path + (t.isEmpty ? [] : [t]) : path
                walk(c, next, depth + 1)
            }
        }
        walk(bar as! AXUIElement, [], 0)
        return out.filter { $0.path.contains("▸") }
    }

    func windows() -> [ClickTarget] {
        guard let sys = controller?.windowManager.sys else { return [] }
        winRefs = [:]
        return sys.windows(pid: nil).enumerated().map { i, w in
            let id = 200_000 + i
            winRefs[id] = w
            return ClickTarget(id: id, role: .window, title: w.app + (w.title.isEmpty ? "" : " — " + w.title), frame: sys.frame(w) ?? .zero, place: .windows)
        }
    }

    func apps() -> [ClickTarget] {
        pids = [:]
        return NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.enumerated().map { i, a in
            let id = 300_000 + i
            pids[id] = a.processIdentifier
            return ClickTarget(id: id, role: .app, title: a.localizedName ?? "", frame: .zero, place: .apps)
        }
    }

    func activate(_ t: ClickTarget) -> Bool {
        switch t.place {
        case .windows:
            guard let w = winRefs[t.id] else { return false }
            return controller?.windowManager.sys.raise(w) ?? false
        case .apps:
            guard let pid = pids[t.id], let a = NSRunningApplication(processIdentifier: pid) else { return false }
            return a.activate()
        default:
            guard let e = elements[t.id] else { return false }
            return AXUIElementPerformAction(e, kAXPressAction as CFString) == .success
        }
    }

    func typingOrMenu() -> Bool {
        let sys = AXUIElementCreateSystemWide()
        guard let f = attr(sys, kAXFocusedUIElementAttribute) else { return false }
        let role = attr(f as! AXUIElement, kAXRoleAttribute) as? String ?? ""
        return ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField", "AXMenu", "AXMenuItem"].contains(role)
    }
}

/// The self-test's elements: set by the test; activations are recorded.
final class FakeClickSource: ClickSource {
    var items: [ClickTarget] = []
    var areas: [CGRect] = []
    var menuItems: [ClickTarget] = []
    var windowItems: [ClickTarget] = []
    var appItems: [ClickTarget] = []
    var typing = false
    func targets(_ s: KeyClickSettings) -> [ClickTarget] {
        items.filter { t in
            switch t.place {
            case .menuBar: return s.includeMenuBar
            case .menuExtra: return s.includeMenuExtras
            case .notification: return s.includeNotifications
            default: return true
            }
        }
    }
    func scrollAreas() -> [CGRect] { areas }
    func menus() -> [ClickTarget] { menuItems }
    func windows() -> [ClickTarget] { windowItems }
    func apps() -> [ClickTarget] { appItems }
    func activate(_ t: ClickTarget) -> Bool { System.record("activate \(t.place.rawValue) “\(t.path.isEmpty ? t.title : t.path)”"); return true }
    func typingOrMenu() -> Bool { typing }
}

// MARK: - Controller

@Observable final class ClickSearchState {
    var query = ""
    var index = 0
    var role: ClickRole?
    var all: [ClickTarget] = []
    var hits: [ClickTarget] = []
}

/// Hint mode, scroll mode and the search palette (M14). While hints or scroll mode show, every key comes here
/// (the engine keeps them from the app) until a choice, Esc, or another mode.
final class KeyClickController: NSObject, NSWindowDelegate {
    enum Mode: Equatable { case off, hints, scroll }
    private unowned let c: AppController
    let source: ClickSource
    private(set) var mode: Mode = .off
    private(set) var hints: HintSession?
    private(set) var scroll: ScrollSession?
    private var panels: [NSPanel] = []
    private var pointerBefore: CGPoint?
    let search = ClickSearchState()
    private var searchPanel: KeyPanel?
    private var highlight: NSPanel?
    private(set) var searchOpen = false

    init(_ c: AppController) {
        self.c = c
        source = System.selfTest ? FakeClickSource() : AXClickSource(controller: c)
        super.init()
    }

    private var settings: KeyClickSettings { c.model.doc.settings.keyClick }
    var active: Bool { mode != .off }

    func run(_ m: KeyClickMode) -> String? {
        guard System.selfTest || System.accessibilityGranted else { return L("Grabwell Hotkeys needs Accessibility access to see what's on screen.") }
        end()
        switch m {
        case .hints: return startHints()
        case .scroll: return startScroll()
        case .search: openSearch(); return nil
        }
    }

    // MARK: Hints

    private func startHints() -> String? {
        let ts = source.targets(settings)
        guard !ts.isEmpty else { return L("Nothing clickable was found in the front window.") }
        hints = HintSession(targets: ts, chars: settings.hintChars)
        mode = .hints
        capture(true)
        drawHints()
        return nil
    }

    private func drawHints() {
        guard let h = hints else { return }
        let vis = h.visible
        if System.selfTest { return System.record("hint labels: " + vis.prefix(8).map { "\($0.label) \($0.target.title)" }.joined(separator: ", ")) }
        clearPanels()
        let screenH = NSScreen.screens.first?.frame.height ?? 0
        for s in NSScreen.screens {
            let top = CGRect(x: s.frame.minX, y: screenH - s.frame.maxY, width: s.frame.width, height: s.frame.height)
            let mine = vis.filter { top.contains(CGPoint(x: $0.target.frame.minX + 1, y: $0.target.frame.midY)) }
            guard !mine.isEmpty else { continue }
            let p = Overlay.panel()
            let labels = mine.map { HintLabel(text: $0.label, typed: h.typed.count, at: CGPoint(x: $0.target.frame.minX - top.minX, y: $0.target.frame.midY - top.minY)) }
            p.contentView = NSHostingView(rootView: HintLayer(labels: labels, size: settings.textSize))
            p.setFrame(s.frame, display: true)
            p.orderFrontRegardless()
            panels.append(p)
        }
    }

    // MARK: Scroll mode

    private func startScroll() -> String? {
        let areas = source.scrollAreas()
        guard !areas.isEmpty else { return L("Nothing in the front window scrolls.") }
        let s = settings
        scroll = ScrollSession(areas: areas, keys: s.scrollKeys, step: s.scrollStep, reverse: s.reverseScroll)
        mode = .scroll
        pointerBefore = s.restorePointer ? System.pointerLocation() : nil
        capture(true)
        if let a = scroll?.current { showArea(a) }
        return nil
    }

    private func showArea(_ a: CGRect) {
        System.warpPointer(CGPoint(x: a.midX, y: a.midY))
        if System.selfTest { return System.record("scroll area \(Int(a.minX)),\(Int(a.minY)) \(Int(a.width))×\(Int(a.height))") }
        clearPanels()
        let h = NSScreen.screens.first?.frame.height ?? 0
        let p = Overlay.panel()
        p.contentView = NSHostingView(rootView: AreaFrame())
        p.setFrame(NSRect(x: a.minX - 3, y: h - a.maxY - 3, width: a.width + 6, height: a.height + 6), display: true)
        p.orderFrontRegardless()
        panels.append(p)
    }

    // MARK: Keys

    /// A key while hints or scroll mode show.
    func key(_ code: UInt16, _ chars: String?) {
        let mods = c.host.engine.heldMods
        let k: HintKey
        switch code {
        case 53: k = .escape
        case 36, 76: k = .enter
        case 51: k = .backspace
        case 49: k = .space
        case 48: k = .char("\t")
        default:
            if settings.usKeyPositions, let l = LetterAssigner.letter(code: code) { k = .char(l) }
            else if let ch = chars?.lowercased().first, ch.isLetter || ch.isNumber { k = .char(ch) }
            else if let l = LetterAssigner.letter(code: code) { k = .char(l) }
            else { k = .other }
        }
        switch mode {
        case .off: return
        case .hints:
            guard var h = hints else { return end() }
            let r = h.key(k, mods: mods)
            hints = h
            switch r {
            case .pending: drawHints()
            case .nothing: System.beep()
            case .cancel: end()
            case .chose(let t, let kind):
                end()
                click(t, kind)
            }
        case .scroll:
            guard var s = scroll else { return end() }
            let r = s.key(k, shift: mods.has(.shift))
            scroll = s
            switch r {
            case .scroll(let dx, let dy, let at):
                System.warpPointer(at)
                // Positive dy shows what's further down: the wheel turns towards the user.
                System.postScroll(points: -dy, -dx)
            case .area(let a): showArea(a)
            case .exit: end()
            case .nothing: break
            }
        }
    }

    /// Clicks, right-clicks, double-clicks or moves the pointer to an element (H-A5.173, H-A5.248: the pointer stays).
    func click(_ t: ClickTarget, _ kind: ClickKind) {
        let at = t.centre
        switch kind {
        case .left:
            if t.place == .menus || t.place == .windows || t.place == .apps { if !source.activate(t) { System.beep() } } else { System.click(0, count: 1, mods: [], at: at) }
        case .right: System.click(1, count: 1, mods: [], at: at)
        case .double: System.click(0, count: 2, mods: [], at: at)
        case .move: System.movePointer(at, dragging: false)
        }
    }

    private func capture(_ on: Bool) {
        c.host.engineCall { e, _ in e.observeKeys(on, pass: false); return [] }
    }

    private func clearPanels() { panels.forEach { $0.orderOut(nil) }; panels = [] }

    /// Leaves hints or scroll mode.
    func end() {
        guard mode != .off else { return }
        if mode == .scroll, let p = pointerBefore { System.warpPointer(p) }
        pointerBefore = nil
        mode = .off; hints = nil; scroll = nil
        capture(false)
        clearPanels()
        if System.selfTest { System.record("key clicking off") }
    }

    // MARK: Search palette (H-A9.82–H-A9.85)

    func openSearch() {
        reloadSearch()
        search.query = ""; search.index = 0; search.role = nil
        filterSearch()
        searchOpen = true
        if System.selfTest { return System.record("search to click: \(search.all.count) items") }
        let p = searchPanel ?? {
            let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 400), styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                             backing: .buffered, defer: true)
            p.titleVisibility = .hidden; p.titlebarAppearsTransparent = true
            p.level = .modalPanel; p.isMovableByWindowBackground = true; p.delegate = self
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            return p
        }()
        searchPanel = p
        p.contentViewController = NSHostingController(rootView: ClickSearchView(state: search, controller: self))
        p.center()
        p.makeKeyAndOrderFront(nil)
    }

    func reloadSearch() {
        let s = settings
        var all = source.targets(s)
        if s.searchMenus { all += source.menus() }
        if s.searchWindows { all += source.windows() }
        if s.searchApps { all += source.apps() }
        search.all = all
    }

    func filterSearch() {
        search.hits = Array(ClickSearch.rank(search.query, search.all, synonyms: settings.synonymMap, role: search.role).prefix(60))
        search.index = min(search.index, max(0, search.hits.count - 1))
        showSelected()
    }

    /// The chosen result is outlined on screen.
    func showSelected() {
        guard search.hits.indices.contains(search.index) else { highlight?.orderOut(nil); return }
        let f = search.hits[search.index].frame
        guard f.width > 0, !System.selfTest else { highlight?.orderOut(nil); return }
        let h = NSScreen.screens.first?.frame.height ?? 0
        let p = highlight ?? Overlay.panel()
        highlight = p
        p.contentView = NSHostingView(rootView: AreaFrame())
        p.setFrame(NSRect(x: f.minX - 3, y: h - f.maxY - 3, width: f.width + 6, height: f.height + 6), display: true)
        p.orderFrontRegardless()
    }

    /// Acts on result `i` (Return, a click, or ⌘1–⌘0).
    func pickSearch(_ i: Int, kind: ClickKind = .left) {
        guard search.hits.indices.contains(i) else { return System.beep() }
        let t = search.hits[i]
        let keepOpen = settings.continuousSearch && t.place != .windows && t.place != .apps
        if !keepOpen { closeSearch() } else { highlight?.orderOut(nil) }
        click(t, kind)
        guard keepOpen else { return }
        // Continuous: read the window again after a short pause, unless typing or a menu took over.
        let again = { [weak self] in
            guard let self, self.searchOpen else { return }
            if self.source.typingOrMenu() { self.closeSearch(); return }
            self.reloadSearch(); self.filterSearch()
            if System.selfTest { System.record("search to click: read again") }
        }
        if System.selfTest { again() } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: again) }
    }

    func closeSearch() {
        searchOpen = false
        searchPanel?.orderOut(nil)
        highlight?.orderOut(nil)
        if System.selfTest { System.record("search to click closed") }
    }

    func windowDidResignKey(_ notification: Notification) {
        if !settings.continuousSearch { closeSearch() }
    }
}

extension System {
    static func beep() {
        if selfTest { return record("beep") }
        NSSound.beep()
    }
    static var testPointer = CGPoint(x: 10, y: 10)
    static func pointerLocation() -> CGPoint {
        if selfTest { return testPointer }
        return CGEvent(source: nil)?.location ?? .zero
    }
}
