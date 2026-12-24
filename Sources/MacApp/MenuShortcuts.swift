import AppKit
import ApplicationServices
import HotkeyCore
import Observation

/// A menu command with a shortcut, read from an app's menu bar.
struct MenuShortcut: Hashable {
    var path: [String]
    var combo: Combo
    var title: String { path.joined(separator: " ▸ ") }
}

/// Reads the menu shortcuts of the app the user was last in (read-only, through Accessibility), so the editor can
/// warn "in Safari this is File ▸ New Window" (H-A9.54); M6's cheat sheet uses the same reader.
@Observable
final class MenuShortcuts {
    static let shared = MenuShortcuts()
    private(set) var appName: String?
    private(set) var shortcuts: [MenuShortcut] = []
    @ObservationIgnored private var lastPID: pid_t?
    @ObservationIgnored private var readAt: Date?
    @ObservationIgnored private var observer: NSObjectProtocol?

    /// Remembers the last app in front that isn't us.
    func startWatching() {
        guard observer == nil, !System.selfTest else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            if self?.lastPID != app.processIdentifier { self?.lastPID = app.processIdentifier; self?.readAt = nil }
        }
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            lastPID = front.processIdentifier
        }
    }

    /// Reads (at most every 30 s) in the background.
    func refresh() {
        guard !System.selfTest, AXIsProcessTrusted(), let pid = lastPID else { return }
        if let r = readAt, Date().timeIntervalSince(r) < 30 { return }
        readAt = Date()
        let name = NSRunningApplication(processIdentifier: pid)?.localizedName
        DispatchQueue.global(qos: .utility).async {
            let list = MenuShortcuts.read(pid: pid)
            DispatchQueue.main.async { self.appName = name; self.shortcuts = list }
        }
    }

    func clashes(_ c: Combo) -> [MenuShortcut] {
        shortcuts.filter { $0.combo.key == c.key && $0.combo.mods.kinds == c.mods.subtracting([.fn]).kinds }
    }

    /// For the self-test.
    func setForTest(app: String, _ list: [MenuShortcut]) { appName = app; shortcuts = list }

    static func read(pid: pid_t, limit: Int = 3000) -> [MenuShortcut] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.0)
        guard let bar: AXUIElement = attr(app, kAXMenuBarAttribute) else { return [] }
        var out: [MenuShortcut] = []
        func walk(_ el: AXUIElement, _ path: [String], depth: Int) {
            guard depth < 5, out.count < limit else { return }
            let kids: [AXUIElement] = attr(el, kAXChildrenAttribute) ?? []
            for k in kids {
                let title: String = attr(k, kAXTitleAttribute) ?? ""
                let p = title.isEmpty ? path : path + [title]
                if let c = combo(k) { out.append(MenuShortcut(path: p, combo: c)) }
                walk(k, p, depth: depth + 1)
            }
        }
        walk(bar, [], depth: 0)
        return out
    }

    /// Every enabled menu command of an app (with or without a shortcut), for searching menus (H-A5.34).
    static func readPaths(pid: pid_t, limit: Int = 2000) -> [[String]] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.0)
        guard let bar: AXUIElement = attr(app, kAXMenuBarAttribute) else { return [] }
        var out: [[String]] = []
        func walk(_ el: AXUIElement, _ path: [String], depth: Int) {
            guard depth < 5, out.count < limit else { return }
            let kids: [AXUIElement] = attr(el, kAXChildrenAttribute) ?? []
            for k in kids {
                let title: String = attr(k, kAXTitleAttribute) ?? ""
                let p = title.isEmpty ? path : path + [title]
                let sub: [AXUIElement] = attr(k, kAXChildrenAttribute) ?? []
                if sub.isEmpty {
                    let enabled: Bool = attr(k, kAXEnabledAttribute) ?? true
                    if !title.isEmpty, p.count >= 2, p[0] != "Apple", enabled { out.append(p) }
                } else {
                    walk(k, p, depth: depth + 1)
                }
            }
        }
        walk(bar, [], depth: 0)
        return out
    }

    private static func attr<T>(_ el: AXUIElement, _ name: String) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success else { return nil }
        return v as? T
    }

    /// AX gives the shortcut as a character or key code plus a modifier mask where ⌘ is implied unless bit 3 is set.
    private static func combo(_ el: AXUIElement) -> Combo? {
        let ch: String? = attr(el, kAXMenuItemCmdCharAttribute)
        let vk: Int? = attr(el, kAXMenuItemCmdVirtualKeyAttribute)
        let mask: Int = attr(el, kAXMenuItemCmdModifiersAttribute) ?? 0
        var key: UInt16?
        if let vk, vk > 0 { key = UInt16(vk) }
        else if let ch, !ch.isEmpty { key = KeyCodes.code(named: ch.uppercased()) ?? KeyCodes.code(named: ch) }
        guard let key else { return nil }
        var kinds: Set<ModKind> = []
        if mask & 8 == 0 { kinds.insert(.command) }
        if mask & 1 != 0 { kinds.insert(.shift) }
        if mask & 2 != 0 { kinds.insert(.option) }
        if mask & 4 != 0 { kinds.insert(.control) }
        return Combo(code: key, kinds)
    }
}
