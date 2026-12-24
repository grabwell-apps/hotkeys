import AppKit
import ApplicationServices
import HotkeyCore

/// A window as the app sees it. Frames are top-left based, as Accessibility reports them.
struct WinRef: Hashable {
    var id: Int
    var pid: Int32
    var app: String
    var bundleID: String?
    var title: String
}

struct ScreenArea: Equatable {
    var frame: CGRect
    var visible: CGRect
}

enum WindowButton { case close, zoom, minimize }

/// What window commands need from the Mac. Real: Accessibility. Self-test: a fake desktop.
protocol WindowSystem: AnyObject {
    func screens() -> [ScreenArea]
    func frontWindow() -> WinRef?
    /// All windows of an app (nil = every visible window on screen), front to back.
    func windows(pid: Int32?) -> [WinRef]
    func frame(_ w: WinRef) -> CGRect?
    @discardableResult func setFrame(_ w: WinRef, _ r: CGRect) -> Bool
    func isMinimized(_ w: WinRef) -> Bool
    @discardableResult func setMinimized(_ w: WinRef, _ on: Bool) -> Bool
    @discardableResult func press(_ w: WinRef, _ b: WindowButton) -> Bool
    @discardableResult func toggleFullScreen(_ w: WinRef) -> Bool
    @discardableResult func raise(_ w: WinRef) -> Bool
    func hideApp(_ pid: Int32)
    func quitApp(_ pid: Int32)
    func windowUnder(_ p: CGPoint) -> WinRef?
    func pointer() -> CGPoint
    var stageManagerOn: Bool { get }
    /// The window server's number for a window (for capturing it), matched by app and frame.
    func windowNumber(_ w: WinRef) -> UInt32?
}

// MARK: - Accessibility

final class AXWindowSystem: WindowSystem {
    private var elements: [Int: AXUIElement] = [:]

    private func attr<T>(_ el: AXUIElement, _ name: String) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success else { return nil }
        return v as? T
    }

    private func ref(_ el: AXUIElement, pid: Int32) -> WinRef {
        let id = Int(bitPattern: UInt(CFHash(el)))
        elements[id] = el
        let app = NSRunningApplication(processIdentifier: pid)
        return WinRef(id: id, pid: pid, app: app?.localizedName ?? "", bundleID: app?.bundleIdentifier, title: attr(el, kAXTitleAttribute) ?? "")
    }

    private func appElement(_ pid: Int32) -> AXUIElement {
        let a = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(a, 0.5)
        return a
    }

    func screens() -> [ScreenArea] {
        let h = NSScreen.screens.first?.frame.height ?? 0
        func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height) }
        return NSScreen.screens.map { ScreenArea(frame: flip($0.frame), visible: flip($0.visibleFrame)) }
    }

    func frontWindow() -> WinRef? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let a = appElement(app.processIdentifier)
        if let w: AXUIElement = attr(a, kAXFocusedWindowAttribute) { return ref(w, pid: app.processIdentifier) }
        if let ws: [AXUIElement] = attr(a, kAXWindowsAttribute), let w = ws.first { return ref(w, pid: app.processIdentifier) }
        return nil
    }

    func windows(pid: Int32?) -> [WinRef] {
        if let pid {
            let ws: [AXUIElement] = attr(appElement(pid), kAXWindowsAttribute) ?? []
            return ws.filter { (attr($0, kAXRoleAttribute) as String?) == kAXWindowRole as String }.map { ref($0, pid: pid) }
        }
        // Every on-screen window, front to back: the window list gives the order, Accessibility the windows.
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        var out: [WinRef] = []
        var byPID: [Int32: [WinRef]] = [:]
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0, let p = info[kCGWindowOwnerPID as String] as? Int32,
                  let b = info[kCGWindowBounds as String] as? [String: CGFloat], p != ProcessInfo.processInfo.processIdentifier else { continue }
            let bounds = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            let candidates = byPID[p] ?? windows(pid: p)
            byPID[p] = candidates
            if let w = candidates.first(where: { frame($0).map { WindowMath.close($0, bounds, tolerance: 2) } ?? false }), !out.contains(w) { out.append(w) }
        }
        return out
    }

    func windowNumber(_ w: WinRef) -> UInt32? {
        guard let f = frame(w), let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for info in list {
            guard (info[kCGWindowOwnerPID as String] as? Int32) == w.pid, let n = info[kCGWindowNumber as String] as? UInt32,
                  let b = info[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            if WindowMath.close(CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0), f, tolerance: 2) { return n }
        }
        return nil
    }

    func frame(_ w: WinRef) -> CGRect? {
        guard let el = elements[w.id], let pv: AXValue = attr(el, kAXPositionAttribute), let sv: AXValue = attr(el, kAXSizeAttribute) else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(pv, .cgPoint, &p); AXValueGetValue(sv, .cgSize, &s)
        return CGRect(origin: p, size: s)
    }

    func setFrame(_ w: WinRef, _ r: CGRect) -> Bool {
        guard let el = elements[w.id] else { return false }
        var p = r.origin, s = r.size
        // Size, move, size again: a window moved to a smaller screen first may refuse the size.
        let sv = AXValueCreate(.cgSize, &s)!, pv = AXValueCreate(.cgPoint, &p)!
        AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, sv)
        let ok = AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, pv) == .success
        AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, sv)
        return ok
    }

    func isMinimized(_ w: WinRef) -> Bool { elements[w.id].flatMap { attr($0, kAXMinimizedAttribute) } ?? false }

    func setMinimized(_ w: WinRef, _ on: Bool) -> Bool {
        guard let el = elements[w.id] else { return false }
        return AXUIElementSetAttributeValue(el, kAXMinimizedAttribute as CFString, on as CFBoolean) == .success
    }

    func press(_ w: WinRef, _ b: WindowButton) -> Bool {
        guard let el = elements[w.id] else { return false }
        let name: String
        switch b { case .close: name = kAXCloseButtonAttribute; case .zoom: name = kAXZoomButtonAttribute; case .minimize: name = kAXMinimizeButtonAttribute }
        guard let button: AXUIElement = attr(el, name) else { return false }
        return AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
    }

    func toggleFullScreen(_ w: WinRef) -> Bool {
        guard let el = elements[w.id] else { return false }
        let on: Bool = attr(el, "AXFullScreen") ?? false
        return AXUIElementSetAttributeValue(el, "AXFullScreen" as CFString, (!on) as CFBoolean) == .success
    }

    func raise(_ w: WinRef) -> Bool {
        guard let el = elements[w.id] else { return false }
        NSRunningApplication(processIdentifier: w.pid)?.activate()
        AXUIElementSetAttributeValue(el, kAXMainAttribute as CFString, kCFBooleanTrue)
        return AXUIElementPerformAction(el, kAXRaiseAction as CFString) == .success
    }

    func hideApp(_ pid: Int32) { NSRunningApplication(processIdentifier: pid)?.hide() }
    func quitApp(_ pid: Int32) { NSRunningApplication(processIdentifier: pid)?.terminate() }

    func windowUnder(_ p: CGPoint) -> WinRef? {
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.3)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(sys, Float(p.x), Float(p.y), &hit) == .success, var el = hit else { return nil }
        var pid: pid_t = 0
        AXUIElementGetPid(el, &pid)
        for _ in 0..<12 {
            if (attr(el, kAXRoleAttribute) as String?) == kAXWindowRole as String { return ref(el, pid: pid) }
            if let w: AXUIElement = attr(el, kAXWindowAttribute) { return ref(w, pid: pid) }
            guard let parent: AXUIElement = attr(el, kAXParentAttribute) else { break }
            el = parent
        }
        return nil
    }

    func pointer() -> CGPoint {
        let m = NSEvent.mouseLocation, h = NSScreen.screens.first?.frame.height ?? 0
        return CGPoint(x: m.x, y: h - m.y)
    }

    var stageManagerOn: Bool { UserDefaults(suiteName: "com.apple.WindowManager")?.bool(forKey: "GloballyEnabled") ?? false }
}

// MARK: - Self-test desktop

/// Two screens and a few windows; every change is recorded and kept, so tests can check frames.
final class FakeWindowSystem: WindowSystem {
    struct Win { var ref: WinRef; var frame: CGRect; var minimized = false; var fullScreen = false; var fixedSize = false }
    var wins: [Win] = []
    var pointerAt = CGPoint(x: 700, y: 400)
    var stageManagerOn = false
    var areas: [ScreenArea] = []

    init() { reset() }

    func reset() {
        wins = [
            Win(ref: WinRef(id: 1, pid: 101, app: "TextEdit", bundleID: "com.apple.TextEdit", title: "Notes.txt"), frame: CGRect(x: 100, y: 100, width: 600, height: 400)),
            Win(ref: WinRef(id: 2, pid: 101, app: "TextEdit", bundleID: "com.apple.TextEdit", title: "Draft.txt"), frame: CGRect(x: 800, y: 150, width: 500, height: 500)),
            Win(ref: WinRef(id: 3, pid: 202, app: "Safari", bundleID: "com.apple.Safari", title: "Start Page"), frame: CGRect(x: 1600, y: 100, width: 900, height: 700)),
        ]
        pointerAt = CGPoint(x: 700, y: 400)
        stageManagerOn = false
        areas = [ScreenArea(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visible: CGRect(x: 0, y: 25, width: 1440, height: 875)),
                 ScreenArea(frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080), visible: CGRect(x: 1440, y: 25, width: 1920, height: 1055))]
    }

    private func i(_ w: WinRef) -> Int? { wins.firstIndex { $0.ref.id == w.id } }
    func screens() -> [ScreenArea] { areas }
    func frontWindow() -> WinRef? { wins.first { !$0.minimized }?.ref }
    func windows(pid: Int32?) -> [WinRef] { wins.filter { pid == nil ? !$0.minimized : $0.ref.pid == pid }.map(\.ref) }
    func frame(_ w: WinRef) -> CGRect? { i(w).map { wins[$0].frame } }
    func setFrame(_ w: WinRef, _ r: CGRect) -> Bool {
        guard let k = i(w) else { return false }
        // A fixed-size window only moves.
        wins[k].frame = wins[k].fixedSize ? CGRect(origin: r.origin, size: wins[k].frame.size) : r
        System.record("win \(w.title) \(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))×\(Int(r.height))")
        return true
    }
    func isMinimized(_ w: WinRef) -> Bool { i(w).map { wins[$0].minimized } ?? false }
    func setMinimized(_ w: WinRef, _ on: Bool) -> Bool {
        guard let k = i(w) else { return false }
        wins[k].minimized = on; System.record("win \(on ? "minimise" : "unminimise") \(w.title)"); return true
    }
    func press(_ w: WinRef, _ b: WindowButton) -> Bool {
        guard let k = i(w) else { return false }
        switch b {
        case .close: wins.remove(at: k); System.record("win close \(w.title)")
        case .zoom: System.record("win zoom \(w.title)")
        case .minimize: wins[k].minimized = true; System.record("win minimise \(w.title)")
        }
        return true
    }
    func toggleFullScreen(_ w: WinRef) -> Bool {
        guard let k = i(w) else { return false }
        wins[k].fullScreen.toggle(); System.record("win full screen \(wins[k].fullScreen ? "on" : "off") \(w.title)"); return true
    }
    func raise(_ w: WinRef) -> Bool {
        guard let k = i(w) else { return false }
        let x = wins.remove(at: k); wins.insert(x, at: 0); System.record("win raise \(w.title)"); return true
    }
    func hideApp(_ pid: Int32) { System.record("win hide app \(pid)") }
    func quitApp(_ pid: Int32) { wins.removeAll { $0.ref.pid == pid }; System.record("win quit app \(pid)") }
    func windowUnder(_ p: CGPoint) -> WinRef? { wins.first { !$0.minimized && $0.frame.contains(p) }?.ref }
    func pointer() -> CGPoint { pointerAt }
    func windowNumber(_ w: WinRef) -> UInt32? { i(w).map { UInt32(wins[$0].ref.id) } }
}
