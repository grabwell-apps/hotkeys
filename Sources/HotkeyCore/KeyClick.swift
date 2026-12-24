import Foundation
import CoreGraphics

// MARK: - Keyboard clicking (M14)
//
// Hint labels over everything clickable, a scroll mode and a search-to-click palette. The app reads the elements
// through Accessibility and does the clicking; the choices below are plain logic.

/// What a chosen element gets (H-A5.173).
public enum ClickKind: String, Codable, CaseIterable, Sendable {
    case left, right, double, move
    public var label: String {
        switch self {
        case .left: return "Click"
        case .right: return "Right-click"
        case .double: return "Double-click"
        case .move: return "Move the pointer there"
        }
    }
    /// Held while typing the last letter: ⇧ right-click, ⌘ double-click, ⌥ move the pointer only.
    public static func from(_ mods: Mods) -> ClickKind {
        if mods.has(.shift) { return .right }
        if mods.has(.command) { return .double }
        if mods.has(.option) { return .move }
        return .left
    }
}

/// The kind of element, for filtering and hint colours.
public enum ClickRole: String, Codable, CaseIterable, Sendable {
    case button, link, field, menu, tab, check, cell, window, app, other
    public var label: String {
        switch self {
        case .button: return "Buttons"
        case .link: return "Links"
        case .field: return "Text fields"
        case .menu: return "Menus"
        case .tab: return "Tabs"
        case .check: return "Checkboxes"
        case .cell: return "Rows and cells"
        case .window: return "Windows"
        case .app: return "Apps"
        case .other: return "Other"
        }
    }
    /// The letter for "b:", "l:"… in the search box.
    public var letter: Character {
        switch self {
        case .button: return "b"
        case .link: return "l"
        case .field: return "f"
        case .menu: return "m"
        case .tab: return "t"
        case .check: return "c"
        case .cell: return "r"
        case .window: return "w"
        case .app: return "a"
        case .other: return "o"
        }
    }
    /// From an Accessibility role.
    public static func of(_ ax: String) -> ClickRole? {
        switch ax {
        case "AXButton", "AXPopUpButton", "AXMenuButton", "AXDisclosureTriangle", "AXIncrementor", "AXColorWell": return .button
        case "AXLink": return .link
        case "AXTextField", "AXTextArea", "AXComboBox", "AXSearchField", "AXSecureTextField": return .field
        case "AXMenuItem", "AXMenuBarItem", "AXMenuExtra": return .menu
        case "AXTab", "AXRadioButton": return .tab
        case "AXCheckBox", "AXSwitch", "AXToggle": return .check
        case "AXCell", "AXRow", "AXOutlineRow": return .cell
        case "AXSlider", "AXImage", "AXStaticText", "AXGroup": return .other
        default: return nil
        }
    }
}

public struct ClickTarget: Equatable, Identifiable, Sendable {
    public enum Place: String, Sendable { case window, menuBar, menuExtra, notification, menus, windows, apps }
    public var id: Int
    public var role: ClickRole
    public var title: String
    /// Screen coordinates, top-left origin.
    public var frame: CGRect
    public var place: Place = .window
    /// The window's default button (Return presses it).
    public var isDefault = false
    /// Menus: the path ("File ▸ Save") for the palette.
    public var path: String = ""
    public init(id: Int, role: ClickRole, title: String, frame: CGRect, place: Place = .window, isDefault: Bool = false, path: String = "") {
        self.id = id; self.role = role; self.title = title; self.frame = frame; self.place = place; self.isDefault = isDefault; self.path = path
    }
    public var centre: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
}

// MARK: Hint labels

public enum HintLabels {
    /// Labels for `n` targets: single letters while they last, then pairs, never one label the start of another.
    public static func make(_ n: Int, chars: String) -> [String] {
        var cs: [Character] = []
        for c in chars.lowercased() where c.isLetter || c.isNumber { if !cs.contains(c) { cs.append(c) } }
        let k = cs.count
        guard n > 0, k >= 2 else { return [] }
        if n <= k { return cs.prefix(n).map { String($0) } }
        let n2 = min(n, k * k)
        // s single letters and (k - s) prefixes for pairs: s + (k - s) * k >= n.
        let s = max(0, (k * k - n2) / (k - 1))
        var out = cs.prefix(s).map { String($0) }
        for p in cs.dropFirst(s) {
            for c in cs {
                guard out.count < n2 else { return out }
                out.append(String(p) + String(c))
            }
        }
        return out
    }
}

/// Keys while hints show.
public enum HintKey: Equatable, Sendable {
    case char(Character)
    case backspace, space, enter, escape, other
}

public enum HintResult: Equatable, Sendable {
    case pending
    case chose(ClickTarget, ClickKind)
    case cancel
    /// A key that matches nothing: ignored, with a beep.
    case nothing
}

/// One round of hint mode (H-A5.172, H-A5.173).
public struct HintSession: Sendable {
    public private(set) var targets: [ClickTarget]
    public private(set) var labels: [String]
    public private(set) var typed = ""
    /// Space turns overlapping hints, so ones underneath come to the top.
    public private(set) var rotation = 0

    public init(targets: [ClickTarget], chars: String) {
        let ls = HintLabels.make(targets.count, chars: chars)
        self.targets = Array(targets.prefix(ls.count))
        labels = ls
    }

    /// The hints still possible, in drawing order (the last on top).
    public var visible: [(target: ClickTarget, label: String)] {
        let v = zip(targets, labels).filter { $0.1.hasPrefix(typed) }.map { (target: $0.0, label: $0.1) }
        guard !v.isEmpty, rotation > 0 else { return v }
        let r = rotation % v.count
        return Array(v[r...] + v[..<r])
    }

    public mutating func key(_ k: HintKey, mods: Mods = []) -> HintResult {
        switch k {
        case .escape: return .cancel
        case .backspace:
            if typed.isEmpty { return .cancel }
            typed.removeLast(); return .pending
        case .space: rotation += 1; return .pending
        case .enter:
            if typed.isEmpty, let d = targets.first(where: \.isDefault) { return .chose(d, ClickKind.from(mods)) }
            guard let first = zip(targets, labels).first(where: { $0.1.hasPrefix(typed) }) else { return .nothing }
            return .chose(first.0, ClickKind.from(mods))
        case .other: return .nothing
        case .char(let c):
            let next = typed + String(c).lowercased()
            if let i = labels.firstIndex(of: next) { typed = next; return .chose(targets[i], ClickKind.from(mods)) }
            guard labels.contains(where: { $0.hasPrefix(next) }) else { return .nothing }
            typed = next
            return .pending
        }
    }
}

// MARK: Scroll mode (H-A5.175)

public struct ScrollKeys: Codable, Hashable, Sendable {
    public var left = "h"
    public var down = "j"
    public var up = "k"
    public var right = "l"
    public var halfDown = "d"
    public var halfUp = "u"
    /// Top; with ⇧ the bottom.
    public var top = "g"
    public init() {}
}

public enum ScrollModeResult: Equatable, Sendable {
    case scroll(dx: Double, dy: Double, at: CGPoint)
    case area(CGRect)
    case exit
    case nothing
}

public struct ScrollSession: Sendable {
    public private(set) var areas: [CGRect]
    public private(set) var index = 0
    public var keys: ScrollKeys
    /// Points per press.
    public var step: Double
    public var reverse: Bool

    public init(areas: [CGRect], keys: ScrollKeys = ScrollKeys(), step: Double = 60, reverse: Bool = false) {
        // Biggest first: usually the main content.
        self.areas = areas.sorted { $0.width * $0.height > $1.width * $1.height }
        self.keys = keys; self.step = step; self.reverse = reverse
    }
    public var current: CGRect? { areas.indices.contains(index) ? areas[index] : nil }

    /// Positive dy scrolls the content down (shows what's further down).
    public mutating func key(_ k: HintKey, shift: Bool = false) -> ScrollModeResult {
        guard let a = current else { return k == .escape ? .exit : .nothing }
        let at = CGPoint(x: a.midX, y: a.midY)
        let sign: Double = reverse ? -1 : 1
        func go(_ dx: Double, _ dy: Double) -> ScrollModeResult { .scroll(dx: dx * sign, dy: dy * sign, at: at) }
        switch k {
        case .escape, .enter: return .exit
        case .other, .backspace, .space: return .nothing
        case .char(let c):
            let s = String(c).lowercased()
            if c == "\t" { return nextArea(shift ? -1 : 1) }
            switch s {
            case keys.down: return go(0, step)
            case keys.up: return go(0, -step)
            case keys.left: return go(-step, 0)
            case keys.right: return go(step, 0)
            case keys.halfDown: return go(0, Double(a.height) / 2)
            case keys.halfUp: return go(0, -Double(a.height) / 2)
            case keys.top: return go(0, shift ? 100_000 : -100_000)
            default: return .nothing
            }
        }
    }

    public mutating func nextArea(_ by: Int) -> ScrollModeResult {
        guard !areas.isEmpty else { return .nothing }
        index = ((index + by) % areas.count + areas.count) % areas.count
        return .area(areas[index])
    }
}

// MARK: Search to click (H-A9.82–H-A9.84)

public enum ClickSearch {
    public static let defaultSynonyms: [String: [String]] = [
        "ok": ["done", "continue", "yes", "confirm"],
        "close": ["dismiss", "x", "cancel"],
        "settings": ["preferences", "options"],
        "delete": ["remove", "trash", "bin"],
        "back": ["previous"],
        "search": ["find"],
        "new": ["add", "create", "plus"],
        "save": ["keep", "store"],
    ]

    /// Splits "b: save" into a role filter and the words.
    public static func parse(_ q: String) -> (ClickRole?, String) {
        let t = q.trimmingCharacters(in: .whitespaces)
        if t.count >= 2, t[t.index(after: t.startIndex)] == ":",
           let r = ClickRole.allCases.first(where: { $0.letter == t.first?.lowercased().first }) {
            return (r, String(t.dropFirst(2)).trimmingCharacters(in: .whitespaces))
        }
        return (nil, t)
    }

    /// 0 = no match; higher is better: the whole title, its start, a word's start, inside it, letters in order.
    public static func score(_ q: String, _ title: String) -> Int {
        let q = q.lowercased(), t = title.lowercased()
        guard !q.isEmpty else { return 1 }
        if t == q { return 100 }
        if t.hasPrefix(q) { return 80 }
        if t.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(where: { $0.hasPrefix(q) }) { return 60 }
        if t.contains(q) { return 40 }
        var it = t.makeIterator()
        for c in q { var found = false; while let x = it.next() { if x == c { found = true; break } }; if !found { return 0 } }
        return 10
    }

    public static func rank(_ query: String, _ targets: [ClickTarget], synonyms: [String: [String]] = defaultSynonyms, role: ClickRole? = nil) -> [ClickTarget] {
        let (typedRole, q) = parse(query)
        let want = role ?? typedRole
        var alts = [q]
        let lq = q.lowercased()
        for (k, vs) in synonyms {
            if k == lq { alts += vs }
            if vs.contains(lq) { alts.append(k) }
        }
        let scored = targets.enumerated().compactMap { i, t -> (Int, Int, ClickTarget)? in
            guard want == nil || t.role == want else { return nil }
            let name = t.path.isEmpty ? t.title : t.path
            let best = alts.enumerated().map { j, a in max(score(a, t.title), score(a, name)) - (j == 0 ? 0 : 5) }.max() ?? 0
            return best > 0 ? (best, i, t) : nil
        }
        return scored.sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1 < $1.1 }.map(\.2)
    }
}

// MARK: Settings and actions

public enum KeyClickMode: String, Codable, CaseIterable, Sendable {
    case hints, scroll, search
    public var label: String {
        switch self {
        case .hints: return "Click with Hints"
        case .scroll: return "Scroll with the Keyboard"
        case .search: return "Search to Click"
        }
    }
}

public struct KeyClickSettings: Codable, Hashable, Sendable {
    /// Letters for hints, in the order they're given out (home row first).
    public var hintChars = "asdfghjklqwertyuiopzxcvbnm"
    public var textSize = 12.0
    public var includeMenuBar = true
    public var includeMenuExtras = true
    public var includeNotifications = true
    public var scrollKeys = ScrollKeys()
    public var scrollStep = 60.0
    public var reverseScroll = false
    /// Scroll mode moves the pointer to the area it scrolls; afterwards it goes back where it was.
    public var restorePointer = true
    /// The search palette lists the app's menus, its windows and running apps too.
    public var searchMenus = true
    public var searchWindows = true
    public var searchApps = true
    /// The search palette stays open after a click and reads the window again (H-A9.85).
    public var continuousSearch = false
    /// Extra words: "word: other, other" per line.
    public var synonyms = ""
    /// Ask Chrome and Electron apps to expose their elements (H-A11.66).
    public var enhanceElectron = true
    /// Hint letters by key position on a US keyboard, whatever the input source (H-A11.66).
    public var usKeyPositions = false
    public init() {}

    public var synonymMap: [String: [String]] {
        var m = ClickSearch.defaultSynonyms
        for line in synonyms.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let k = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
            let vs = parts[1].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
            if !k.isEmpty, !vs.isEmpty { m[k, default: []] += vs }
        }
        return m
    }
}

extension Engine {
    /// The modifier keys held now (keyboard clicking reads them for the kind of click).
    public var heldMods: Mods { prevMods.subtracting([.capsLock]) }
}
