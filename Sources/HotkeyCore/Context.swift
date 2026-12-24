import Foundation
import CoreGraphics

// MARK: - Text tests (H-A4.33)

public enum TextTest: String, Codable, CaseIterable, Sendable {
    case `is`, isNot, contains, notContains, beginsWith, endsWith, matches, notMatches, isLike, isIn, isEmpty, isNotEmpty
    public var label: String {
        switch self {
        case .is: return "is"
        case .isNot: return "is not"
        case .contains: return "contains"
        case .notContains: return "doesn't contain"
        case .beginsWith: return "begins with"
        case .endsWith: return "ends with"
        case .matches: return "matches (regular expression)"
        case .notMatches: return "doesn't match (regular expression)"
        case .isLike: return "is like (* and ?)"
        case .isIn: return "is one of (commas)"
        case .isEmpty: return "is empty"
        case .isNotEmpty: return "is not empty"
        }
    }
    public var needsValue: Bool { self != .isEmpty && self != .isNotEmpty }
}

/// A text test with its value; letter case is ignored.
public struct TextMatch: Codable, Hashable, Sendable {
    public var test: TextTest = .contains
    public var value = ""
    public init(_ test: TextTest = .contains, _ value: String = "") { self.test = test; self.value = value }

    public func check(_ s: String?) -> Bool {
        let s = s ?? ""
        let a = s.lowercased(), v = value.lowercased()
        switch test {
        case .is: return a == v
        case .isNot: return a != v
        case .contains: return a.contains(v)
        case .notContains: return !a.contains(v)
        case .beginsWith: return a.hasPrefix(v)
        case .endsWith: return a.hasSuffix(v)
        case .matches: return TextMatch.regex(value, s)
        case .notMatches: return !TextMatch.regex(value, s)
        case .isLike: return NSPredicate(format: "SELF LIKE[c] %@", value).evaluate(with: s)
        case .isIn: return v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.contains(a)
        case .isEmpty: return s.isEmpty
        case .isNotEmpty: return !s.isEmpty
        }
    }
    static func regex(_ p: String, _ s: String) -> Bool {
        guard let r = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]) else { return false }
        return r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }
    public var isValid: Bool {
        guard test == .matches || test == .notMatches else { return true }
        return (try? NSRegularExpression(pattern: value)) != nil
    }
    public var label: String { test.needsValue ? "\(test.label) “\(value)”" : test.label }
}

// MARK: - Apps (H-A4.4, H-A4.6)

/// How an app in a list is recognised (H-A4.4).
public enum AppMatchBy: String, Codable, CaseIterable, Sendable {
    case bundleID, name, path, executable, parent, regex
    public var label: String {
        switch self {
        case .bundleID: return "Bundle ID"
        case .name: return "Name"
        case .path: return "Path"
        case .executable: return "Executable name"
        case .parent: return "App and its helpers"
        case .regex: return "Regular expression (bundle ID or path)"
        }
    }
}

/// A running app as the context reader sees it.
public struct RunningApp: Hashable, Sendable {
    public var bundleID: String?
    public var name: String
    public var path: String?
    public var executable: String?
    public var pid: Int32
    public init(bundleID: String?, name: String = "", path: String? = nil, executable: String? = nil, pid: Int32 = 0) {
        self.bundleID = bundleID; self.name = name; self.path = path; self.executable = executable; self.pid = pid
    }
}

extension AppRef {
    public var by: AppMatchBy { matchBy ?? .bundleID }
    public func matches(_ a: RunningApp) -> Bool {
        switch by {
        case .bundleID: return a.bundleID?.lowercased() == bundleID.lowercased()
        case .name: return a.name.lowercased() == (pattern ?? name).lowercased()
        case .path: return a.path != nil && a.path == (pattern ?? path)
        case .executable:
            let want = (pattern ?? name).lowercased()
            return a.executable.map { ($0 as NSString).lastPathComponent.lowercased() == want || $0.lowercased() == want } ?? false
        case .parent:
            guard let b = a.bundleID?.lowercased() else { return false }
            let me = bundleID.lowercased()
            if b == me || b.hasPrefix(me + ".") { return true }
            // Helpers live inside the app's bundle.
            if let mine = path, let theirs = a.path { return theirs.hasPrefix(mine + "/") }
            return false
        case .regex:
            let p = pattern ?? bundleID
            return TextMatch.regex(p, a.bundleID ?? "") || TextMatch.regex(p, a.path ?? "")
        }
    }
    public var matchLabel: String {
        switch by {
        case .bundleID: return name
        case .name: return "\(name) (by name)"
        case .path: return "\(path ?? name) (by path)"
        case .executable: return "\(pattern ?? name) (executable)"
        case .parent: return "\(name) and its helpers"
        case .regex: return "“\(pattern ?? bundleID)” (regular expression)"
        }
    }
}

/// A named list of apps ("Browsers"), usable in any app list or condition (H-A4.6).
public struct AppGroup: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var apps: [AppRef] = []
    public init(name: String, apps: [AppRef] = []) { self.name = name; self.apps = apps }
}

extension AppScope {
    /// The app groups expanded into plain apps.
    public func resolved(_ groups: [AppGroup]) -> AppScope {
        guard let ids = appGroups, !ids.isEmpty else { return self }
        var s = self
        for g in groups where ids.contains(g.id) { s.apps += g.apps.filter { !s.apps.contains($0) } }
        s.appGroups = nil
        return s
    }
    public func allows(_ app: RunningApp?) -> Bool {
        switch mode {
        case .all: return true
        case .only: return app.map { a in apps.contains { $0.matches(a) } } ?? false
        case .except: return !(app.map { a in apps.contains { $0.matches(a) } } ?? false)
        }
    }
    /// One app, chosen with "only in": shown as the app's own entry in the sidebar (H-A4.1).
    public var singleApp: AppRef? { mode == .only && apps.count == 1 && (appGroups ?? []).isEmpty ? apps[0] : nil }
    public var needsApps: Bool { mode != .all && apps.isEmpty && (appGroups ?? []).isEmpty }
}

// MARK: - Conditions (H-A4.14–H-A4.42)

public enum ConditionJoin: String, Codable, CaseIterable, Sendable {
    case all, any, none, notAll
    public var label: String {
        switch self {
        case .all: return "All of the following are true"
        case .any: return "Any of the following is true"
        case .none: return "None of the following is true"
        case .notAll: return "Not all of the following are true"
        }
    }
}

public enum RunningState: String, Codable, CaseIterable, Sendable {
    case running, runningNotFront, notRunning
    public var label: String { self == .running ? "is running" : self == .runningNotFront ? "is running but not in front" : "is not running" }
}

/// The front window (H-A4.14).
public enum WindowTest: Codable, Hashable, Sendable {
    case exists
    case none
    case title(TextMatch)
    case fullScreen(Bool)
    public var label: String {
        switch self {
        case .exists: return "exists"
        case .none: return "doesn't exist"
        case .title(let m): return "title \(m.label)"
        case .fullScreen(let b): return b ? "is full screen" : "is not full screen"
        }
    }
}

public enum ElementField: String, Codable, CaseIterable, Sendable {
    case role, subrole, title, description, identifier, value
    public var label: String { self == .description ? "Description" : rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

public enum KeyboardType: String, Codable, CaseIterable, Sendable {
    case ansi, iso, jis, unknown
    public var label: String { self == .unknown ? "Unknown" : rawValue.uppercased() }
}

public enum InputSourceField: String, Codable, CaseIterable, Sendable {
    case id, name, language
    public var label: String { self == .id ? "ID" : self == .name ? "Name" : "Language" }
}

/// Where the pointer is (H-A4.28).
public enum PointerTest: Codable, Hashable, Sendable {
    case overDock, overMenuBar, overNeither
    case overApp(AppRef)
    /// x and y as fractions of the pointer's screen, 0…1 (left/top = 0).
    case inArea(x0: Double, y0: Double, x1: Double, y1: Double)
    public var label: String {
        switch self {
        case .overDock: return "is over the Dock"
        case .overMenuBar: return "is over the menu bar"
        case .overNeither: return "is over neither the Dock nor the menu bar"
        case .overApp(let a): return "is over a window of \(a.name)"
        case .inArea(let x0, let y0, let x1, let y1):
            return String(format: "is in the area %.0f–%.0f%% across, %.0f–%.0f%% down", x0 * 100, x1 * 100, y0 * 100, y1 * 100)
        }
    }
}

/// Displays (H-A4.29).
public enum DisplayTest: Codable, Hashable, Sendable {
    case pointerOn(TextMatch)
    case windowOn(TextMatch)
    case connected(TextMatch)
    case count(atLeast: Int)
    public var label: String {
        switch self {
        case .pointerOn(let m): return "the pointer's display name \(m.label)"
        case .windowOn(let m): return "the front window's display name \(m.label)"
        case .connected(let m): return "a display whose name \(m.label) is connected"
        case .count(let n): return "at least \(n) displays are connected"
        }
    }
}

/// Days and hours (H-A4.42). Days: 1 = Sunday … 7 = Saturday. Minutes from midnight; end before start crosses midnight.
public struct TimeWindow: Codable, Hashable, Sendable {
    public var days: [Int] = [1, 2, 3, 4, 5, 6, 7]
    public var startMinute = 9 * 60
    public var endMinute = 17 * 60
    public init() {}
    public func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        let c = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        let m = (c.hour ?? 0) * 60 + (c.minute ?? 0), wd = c.weekday ?? 1
        if startMinute <= endMinute { return days.contains(wd) && m >= startMinute && m < endMinute }
        // Crosses midnight: the part after midnight belongs to the day before.
        if m >= startMinute { return days.contains(wd) }
        if m < endMinute { return days.contains(wd == 1 ? 7 : wd - 1) }
        return false
    }
    public var label: String {
        let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let d = days.count == 7 ? "every day" : days.sorted().map { names[max(0, min(6, $0 - 1))] }.joined(separator: ", ")
        func hm(_ m: Int) -> String { String(format: "%02d:%02d", m / 60, m % 60) }
        return "\(hm(startMinute))–\(hm(endMinute)), \(d)"
    }
}

/// System values usable like modes (H-A4.39).
public enum SystemValue: String, Codable, CaseIterable, Sendable {
    case standardFunctionKeys, darkMode, onBattery, externalDisplay, secureInput
    public var label: String {
        switch self {
        case .standardFunctionKeys: return "F1, F2… are standard function keys"
        case .darkMode: return "Dark Mode is on"
        case .onBattery: return "Running on battery"
        case .externalDisplay: return "An external display is connected"
        case .secureInput: return "Secure Input is on (a password field)"
        }
    }
}

/// A Mac, by a hash of its hardware UUID (so the settings file never holds the UUID itself) (H-A4.32).
public struct MacRef: Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

/// Which Macs a group is on (H-A4.32).
public struct MacScope: Codable, Hashable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Sendable {
        case all, only, except
        public var label: String { self == .all ? "On every Mac" : self == .only ? "Only on these Macs" : "On every Mac except" }
    }
    public var mode: Mode = .all
    public var macs: [MacRef] = []
    public init() {}
    public func allows(_ id: String) -> Bool {
        switch mode {
        case .all: return true
        case .only: return macs.contains { $0.id == id }
        case .except: return !macs.contains { $0.id == id }
        }
    }
}

public indirect enum ConditionItem: Codable, Hashable, Sendable {
    case group(ConditionSet)
    /// The front app is in (or not in) a list (H-A4.2).
    case frontApp(AppScope)
    /// Apps running, running in the background, or not running (H-A4.3).
    case running([AppRef], RunningState)
    case frontWindow(WindowTest)
    /// Some window of an app (or of any app) has a matching title (H-A4.15).
    case anyWindow(AppRef?, TextMatch)
    case focusedElement(ElementField, TextMatch)
    /// The key came from this keyboard (H-A1.19, H-A4.21).
    case keyboard(KeyboardMatch)
    /// A device whose name matches is connected (H-A4.22).
    case deviceConnected(TextMatch)
    case keyboardType(KeyboardType)
    case inputSource(InputSourceField, TextMatch)
    case lockKey(LockKey, Bool)
    case keysHeld([KeyID])
    case mouseButton(Int)
    /// This key was pressed within the time before (H-A4.25).
    case recentKey(KeyID, withinMs: Int)
    case mode(UUID, Bool)
    case system(SystemValue, Bool)
    case pointer(PointerTest)
    case display(DisplayTest)
    case thisMac([MacRef])
    case time(TimeWindow)
    /// Fingers rest on the trackpad (M12, H-A4.30).
    case fingers(FingerTest)

    public var kindLabel: String {
        switch self {
        case .group: return "Group of conditions"
        case .frontApp: return "Front app"
        case .running: return "Running apps"
        case .frontWindow: return "Front window"
        case .anyWindow: return "Any window"
        case .focusedElement: return "Focused element"
        case .keyboard: return "Keyboard used"
        case .deviceConnected: return "Device connected"
        case .keyboardType: return "Keyboard type"
        case .inputSource: return "Input source"
        case .lockKey: return "Lock key"
        case .keysHeld: return "Keys held"
        case .mouseButton: return "Mouse button down"
        case .recentKey: return "Key pressed just before"
        case .mode: return "Mode"
        case .system: return "System value"
        case .pointer: return "Pointer"
        case .display: return "Display"
        case .thisMac: return "This Mac"
        case .time: return "Days and hours"
        case .fingers: return "Fingers on the trackpad"
        }
    }

    /// One line in plain words ("view as text", H-A4.33).
    public func text(modeName: (UUID) -> String = { _ in "a mode" }) -> String {
        switch self {
        case .group(let s): return "(" + s.text(modeName: modeName) + ")"
        case .frontApp(let sc): return sc.isAll ? "any app is in front" : (sc.mode == .only ? "the front app is " : "the front app is not ") + sc.apps.map(\.matchLabel).joined(separator: " or ")
        case .running(let a, let st): return a.map(\.name).joined(separator: " or ") + " " + st.label
        case .frontWindow(let w): return "the front window " + w.label
        case .anyWindow(let a, let m): return "a window of \(a?.name ?? "any app") has a title that \(m.label)"
        case .focusedElement(let f, let m): return "the focused element's \(f.label.lowercased()) \(m.label)"
        case .keyboard(let k): return "the key comes from \(k.label)"
        case .deviceConnected(let m): return "a device whose name \(m.label) is connected"
        case .keyboardType(let t): return "the keyboard type is \(t.label)"
        case .inputSource(let f, let m): return "the input source \(f.label.lowercased()) \(m.label)"
        case .lockKey(let k, let on): return "\(k.label) is \(on ? "on" : "off")"
        case .keysHeld(let ks): return ks.map(\.glyph).joined(separator: "+") + " held"
        case .mouseButton(let b): return "mouse button \(b + 1) is down"
        case .recentKey(let k, let ms): return "\(k.glyph) was pressed in the last \(ms) ms"
        case .mode(let id, let on): return "“\(modeName(id))” is \(on ? "on" : "off")"
        case .system(let v, let on): return on ? v.label : "not: " + v.label
        case .pointer(let p): return "the pointer " + p.label
        case .display(let d): return d.label
        case .thisMac(let m): return "this Mac is " + m.map(\.name).joined(separator: " or ")
        case .time(let t): return "the time is " + t.label
        case .fingers(let f): return f.label
        }
    }

    /// Needs the key event (keyboard used, keys held, recent key): not checked by "condition became true" watches.
    public var perKeyPress: Bool {
        switch self {
        case .keyboard, .keysHeld, .recentKey: return true
        case .group(let s): return s.items.contains(where: \.perKeyPress)
        default: return false
        }
    }
}

/// Any / All / None / Not all of a list, nestable (H-A4.33).
public struct ConditionSet: Codable, Hashable, Sendable {
    public var join: ConditionJoin = .all
    public var items: [ConditionItem] = []
    public init(_ join: ConditionJoin = .all, _ items: [ConditionItem] = []) { self.join = join; self.items = items }
    public var isEmpty: Bool { items.isEmpty }
    public func text(modeName: (UUID) -> String = { _ in "a mode" }) -> String {
        guard !items.isEmpty else { return "always" }
        let parts = items.map { $0.text(modeName: modeName) }
        switch join {
        case .all: return parts.joined(separator: " and ")
        case .any: return parts.joined(separator: " or ")
        case .none: return "neither " + parts.joined(separator: " nor ")
        case .notAll: return "not all of: " + parts.joined(separator: ", ")
        }
    }
}

// MARK: - What conditions read

public struct WindowInfo: Sendable {
    public var title: String
    public var fullScreen = false
    public var app: RunningApp?
    /// Screen coordinates, top-left origin.
    public var frame: CGRect = .zero
    public var id: Int = 0
    public init(title: String, fullScreen: Bool = false, app: RunningApp? = nil, frame: CGRect = .zero, id: Int = 0) {
        self.title = title; self.fullScreen = fullScreen; self.app = app; self.frame = frame; self.id = id
    }
}

public struct PointerInfo: Hashable, Sendable {
    public var overDock = false
    public var overMenuBar = false
    public var app: RunningApp?
    /// Fractions of the pointer's screen, 0…1 from the top left.
    public var fx = 0.5, fy = 0.5
    public var display = ""
    public init(overDock: Bool = false, overMenuBar: Bool = false, app: RunningApp? = nil, fx: Double = 0.5, fy: Double = 0.5, display: String = "") {
        self.overDock = overDock; self.overMenuBar = overMenuBar; self.app = app; self.fx = fx; self.fy = fy; self.display = display
    }
}

/// A connected device (H-A4.21, H-A10.45).
public struct DeviceInfo: Hashable, Sendable, Identifiable {
    public enum Kind: String, Sendable { case keyboard, pointer, gamepad, other }
    public var name: String
    public var vendorID: Int
    public var productID: Int
    public var kind: Kind
    public var builtIn = false
    public var serial = ""
    public var location = 0
    public var transport = ""
    public init(name: String, vendorID: Int, productID: Int, kind: Kind, builtIn: Bool = false, serial: String = "", location: Int = 0, transport: String = "") {
        self.name = name; self.vendorID = vendorID; self.productID = productID; self.kind = kind; self.builtIn = builtIn
        self.serial = serial; self.location = location; self.transport = transport
    }
    public var id: String { "\(vendorID):\(productID):\(location):\(name)" }
    public var keyboard: KeyboardInfo { KeyboardInfo(name: name, vendorID: vendorID, productID: productID, builtIn: builtIn) }
}

/// Reads the Mac's state for conditions. The app answers with system calls; tests use a fake.
public protocol ContextReader: AnyObject {
    func frontApp() -> RunningApp?
    func runningApps() -> [RunningApp]
    func frontWindow() -> WindowInfo?
    func windows(of app: AppRef?) -> [WindowInfo]
    func focusedElement() -> [ElementField: String]
    func devices() -> [DeviceInfo]
    func keyboardType() -> KeyboardType
    func inputSource() -> [InputSourceField: String]
    func lockState(_ k: LockKey) -> Bool
    func mouseButtons() -> Set<Int>
    func pointer() -> PointerInfo
    func displays() -> [String]
    func macID() -> String
    func systemValue(_ v: SystemValue) -> Bool
    func now() -> Date
    /// The keyboard a key press came from, when known (needs Input Monitoring).
    func device(forKey code: UInt16, at time: TimeInterval) -> KeyboardInfo?
    /// The key code the keyboard really sent for a press (before simple remaps), when known.
    func physicalCode(forKey code: UInt16, at time: TimeInterval) -> UInt16?
}

/// What the engine adds for a key press.
public struct KeyPressContext: Sendable {
    public var key: UInt16?
    public var time: TimeInterval
    public var held: Set<UInt16>
    public var history: [(KeyID, TimeInterval)]
    public var modesOn: Set<UUID>
    public init(key: UInt16? = nil, time: TimeInterval = 0, held: Set<UInt16> = [], history: [(KeyID, TimeInterval)] = [], modesOn: Set<UUID> = []) {
        self.key = key; self.time = time; self.held = held; self.history = history; self.modesOn = modesOn
    }
}

/// Checks conditions against a reader, within a time budget: a check that runs out of time counts as false (H-A4.37).
public final class ConditionEvaluator {
    let reader: ContextReader
    let press: KeyPressContext?
    let deadline: Date
    let groups: [AppGroup]
    public private(set) var timedOut = false
    private var cache: [String: Any] = [:]

    public init(reader: ContextReader, press: KeyPressContext? = nil, timeoutMs: Int = 250, appGroups: [AppGroup] = []) {
        self.reader = reader; self.press = press; self.groups = appGroups
        deadline = Date().addingTimeInterval(Double(max(10, timeoutMs)) / 1000)
    }

    private func cached<T>(_ k: String, _ f: () -> T) -> T {
        if let v = cache[k] { return v as! T }
        let v = f(); cache[k] = v; return v
    }
    private var front: RunningApp? { cached("front") { reader.frontApp() } }

    public func check(_ s: ConditionSet) -> Bool {
        switch s.join {
        case .all: return s.items.allSatisfy(check)
        case .any: return s.items.isEmpty || s.items.contains(where: check)
        case .none: return !s.items.contains(where: check)
        case .notAll: return !s.items.allSatisfy(check)
        }
    }

    public func check(_ c: ConditionItem) -> Bool {
        if Date() > deadline { timedOut = true; return false }
        switch c {
        case .group(let s): return check(s)
        case .frontApp(let sc): return sc.resolved(groups).allows(front)
        case .running(let apps, let st):
            let running = cached("running") { reader.runningApps() }
            let hits = running.filter { r in apps.contains { $0.matches(r) } }
            switch st {
            case .running: return !hits.isEmpty
            case .notRunning: return hits.isEmpty
            case .runningNotFront: return hits.contains { $0.pid != front?.pid || front == nil }
            }
        case .frontWindow(let t):
            let w = cached("window") { reader.frontWindow() }
            switch t {
            case .exists: return w != nil
            case .none: return w == nil
            case .title(let m): return w != nil && m.check(w!.title)
            case .fullScreen(let b): return (w?.fullScreen ?? false) == b
            }
        case .anyWindow(let app, let m): return reader.windows(of: app).contains { m.check($0.title) }
        case .focusedElement(let f, let m): return m.check(cached("element") { reader.focusedElement() }[f])
        case .keyboard(let k):
            guard let p = press, let code = p.key else { return false }
            // Unknown device (no Input Monitoring): the rule still applies, so nothing silently stops working.
            guard let dev = reader.device(forKey: code, at: p.time) else { return true }
            return k.matches(dev)
        case .deviceConnected(let m): return cached("devices") { reader.devices() }.contains { m.check($0.name) }
        case .keyboardType(let t): return reader.keyboardType() == t
        case .inputSource(let f, let m): return m.check(cached("input") { reader.inputSource() }[f])
        case .lockKey(let k, let on): return reader.lockState(k) == on
        case .keysHeld(let ks):
            let held = press?.held ?? []
            return ks.allSatisfy { k in k.code.map(held.contains) ?? false }
        case .mouseButton(let b): return reader.mouseButtons().contains(b)
        case .recentKey(let k, let ms):
            guard let p = press else { return false }
            // The press itself is not "before".
            return p.history.dropLast(p.key == nil ? 0 : 1).contains { $0.0 == k && p.time - $0.1 <= Double(ms) / 1000 }
        case .mode(let id, let on): return (press?.modesOn.contains(id) ?? false) == on
        case .system(let v, let on): return reader.systemValue(v) == on
        case .pointer(let t):
            let p = cached("pointer") { reader.pointer() }
            switch t {
            case .overDock: return p.overDock
            case .overMenuBar: return p.overMenuBar
            case .overNeither: return !p.overDock && !p.overMenuBar
            case .overApp(let a): return p.app.map(a.matches) ?? false
            case .inArea(let x0, let y0, let x1, let y1): return p.fx >= x0 && p.fx <= x1 && p.fy >= y0 && p.fy <= y1
            }
        case .display(let t):
            switch t {
            case .pointerOn(let m): return m.check(cached("pointer") { reader.pointer() }.display)
            case .windowOn(let m):
                guard let w = cached("window", { reader.frontWindow() }) else { return false }
                return m.check(windowDisplay(w))
            case .connected(let m): return reader.displays().contains { m.check($0) }
            case .count(let n): return reader.displays().count >= n
            }
        case .thisMac(let macs): let me = reader.macID(); return macs.contains { $0.id == me }
        case .time(let tw): return tw.contains(reader.now())
        case .fingers(let f): return f.check((reader as? TouchStateReader)?.restingFingers() ?? RestingFingers())
        }
    }

    /// The reader puts the window's display in its title-less frame lookup; kept simple: the pointer's display when
    /// the window has no frame.
    private func windowDisplay(_ w: WindowInfo) -> String {
        if let d = (reader as? WindowDisplayReader)?.display(of: w) { return d }
        return cached("pointer") { reader.pointer() }.display
    }
}

/// Optional extra: which display a window is on.
public protocol WindowDisplayReader {
    func display(of w: WindowInfo) -> String?
}

/// "Condition became true / false" (H-A4.81).
public struct ConditionWatch: Codable, Hashable, Sendable {
    public enum Edge: String, Codable, CaseIterable, Sendable {
        case becomesTrue, becomesFalse, both
        public var label: String { self == .becomesTrue ? "becomes true" : self == .becomesFalse ? "becomes false" : "changes" }
    }
    /// A condition group (a group with conditions) or, when nil, the trigger's own condition.
    public var group: UUID?
    public var condition = ConditionSet()
    public var edge: Edge = .becomesTrue
    public init() {}
    public var display: String { "When " + (group == nil ? condition.text() : "the group's condition") + " " + edge.label }
}

/// What a chosen app does to our hotkeys while it is in front (H-A4.9).
public struct AppRule: Codable, Hashable, Identifiable, Sendable {
    public enum Globals: String, Codable, CaseIterable, Sendable {
        case normal, appOnly, allOff
        public var label: String {
            switch self {
            case .normal: return "On; this app's own hotkeys win"
            case .appOnly: return "Only this app's own hotkeys"
            case .allOff: return "Off: all keys go to the app"
            }
        }
    }
    public var id = UUID()
    public var app: AppRef
    public var globals: Globals = .allOff
    public init(app: AppRef, globals: Globals = .allOff) { self.app = app; self.globals = globals }
}

/// Which hotkey wins when an app's group and a condition group both have the keys (H-A4.35).
public enum ConflictPolicy: String, Codable, CaseIterable, Sendable {
    case menu, appWins, conditionWins
    public var label: String {
        switch self {
        case .menu: return "Show a menu to choose"
        case .appWins: return "The app's hotkey wins"
        case .conditionWins: return "The condition group's hotkey wins"
        }
    }
}

/// Context settings (M5).
public struct ContextSettings: Codable, Hashable, Sendable {
    public var conflictPolicy: ConflictPolicy = .menu
    /// A condition still being checked after this counts as false and the key passes (H-A4.37).
    public var conditionTimeoutMs = 250
    /// All hotkeys pause while exactly these modifiers are held, empty = off (H-A4.27).
    public var pauseWhileHolding = Mods()
    public var appRules: [AppRule] = []
    /// Apps left alone by Hide Others, Quit Others and similar actions (H-A11.47).
    public var excludedApps: [AppRef] = []
    public init() {}
}

extension ConditionSet {
    /// Whether any item (nested too) passes the test.
    public func contains(where test: (ConditionItem) -> Bool) -> Bool {
        items.contains { i in
            if test(i) { return true }
            if case .group(let s) = i { return s.contains(where: test) }
            return false
        }
    }
}

extension Document {
    /// Rules that need to know which keyboard a key came from (H-A1.19, H-A4.21, H-A4.38).
    public var needsKeyTracking: Bool {
        let kb: (ConditionItem) -> Bool = { if case .keyboard = $0 { return true }; return false }
        return items.contains { $0.enabled && ($0.options.originalKeysOnly || ($0.condition?.contains(where: kb) ?? false)) }
            || groups.contains { $0.enabled && ($0.condition?.contains(where: kb) ?? false) }
    }
}
