import Foundation
import CoreGraphics

// MARK: - Buttons, directions, places (M9)

public enum MouseButtons {
    /// 0 left, 1 right, 2 middle, 3 back, 4 forward, then "Button 6"… (H-A6.1).
    public static func name(_ b: Int) -> String {
        switch b {
        case 0: return "Left button"
        case 1: return "Right button"
        case 2: return "Middle button"
        case 3: return "Back button"
        case 4: return "Forward button"
        default: return "Button \(b + 1)"
        }
    }
    public static func short(_ b: Int) -> String {
        switch b {
        case 0: return "Left"
        case 1: return "Right"
        case 2: return "Middle"
        case 3: return "Back"
        case 4: return "Forward"
        default: return "B\(b + 1)"
        }
    }
    public static let all = Array(0..<16)
}

public enum Direction4: String, Codable, CaseIterable, Sendable {
    case up, down, left, right
    public var glyph: String { self == .up ? "↑" : self == .down ? "↓" : self == .left ? "←" : "→" }
    public var letter: Character { self == .up ? "U" : self == .down ? "D" : self == .left ? "L" : "R" }
    public var label: String { rawValue.capitalized }
    /// Screen coordinates: y grows downwards.
    public static func of(dx: Double, dy: Double) -> Direction4 {
        abs(dx) >= abs(dy) ? (dx >= 0 ? .right : .left) : (dy >= 0 ? .down : .up)
    }
}

public enum ScreenCorner: String, Codable, CaseIterable, Sendable {
    case topLeft, topRight, bottomLeft, bottomRight
    public var label: String {
        switch self {
        case .topLeft: return "Top-left corner"
        case .topRight: return "Top-right corner"
        case .bottomLeft: return "Bottom-left corner"
        case .bottomRight: return "Bottom-right corner"
        }
    }
}

public enum TitleButton: String, Codable, CaseIterable, Sendable {
    case close, minimize, zoom, fullScreen
    public var label: String {
        switch self {
        case .close: return "Close button (red)"
        case .minimize: return "Minimise button (yellow)"
        case .zoom: return "Zoom button (green)"
        case .fullScreen: return "Full-screen button"
        }
    }
}

/// Where a click happens or where the pointer is (H-A4.87–H-A4.92).
public enum MousePlace: Codable, Hashable, Sendable {
    case anywhere
    case corner(ScreenCorner)
    case edge(Direction4)
    case notch
    case menuBar
    case titleBar
    case windowButton(TitleButton)
    /// An app's Dock icon; nil = any.
    case dockIcon(String?)

    public var label: String {
        switch self {
        case .anywhere: return "Anywhere"
        case .corner(let c): return c.label
        case .edge(let d): return "\(d.label) edge of the screen"
        case .notch: return "The notch"
        case .menuBar: return "The menu bar"
        case .titleBar: return "A window's title bar"
        case .windowButton(let b): return b.label
        case .dockIcon(let n): return n.map { "\($0)'s Dock icon" } ?? "Any Dock icon"
        }
    }
    /// Found by Accessibility under the pointer (the app looks these up); the rest come from screen geometry.
    public var needsLookup: Bool {
        switch self { case .titleBar, .windowButton, .dockIcon: return true; default: return false }
    }
    public func matches(_ places: [MousePlace]) -> Bool {
        switch self {
        case .anywhere: return true
        case .dockIcon(nil): return places.contains { if case .dockIcon = $0 { return true }; return false }
        case .dockIcon(let n?): return places.contains { if case .dockIcon(let m?) = $0 { return m.caseInsensitiveCompare(n) == .orderedSame }; return false }
        default: return places.contains(self)
        }
    }
}

// MARK: - Triggers

/// What a button does to set an item off (H-A6.1–H-A6.5, H-A6.14, H-A6.16).
public enum MouseEventKind: Codable, Hashable, Sendable {
    case press
    /// Pressed and let go quickly without moving.
    case click
    case double
    case triple
    /// Held past the long-press time.
    case long
    case releaseAfterLong
    /// Any release.
    case release
    /// Held and moved in a direction: once, or once per distance step.
    case drag(Direction4, continuous: Bool)
    /// The wheel turned (with the button held, when a button is set).
    case wheel(Direction4)
    /// A shape drawn with the button held: directions as letters, e.g. "DR" (H-A6.14).
    case gesture(String)

    public var label: String {
        switch self {
        case .press: return "Pressed"
        case .click: return "Clicked"
        case .double: return "Double-clicked"
        case .triple: return "Triple-clicked"
        case .long: return "Held (long press)"
        case .releaseAfterLong: return "Released after a long press"
        case .release: return "Released"
        case .drag(let d, let c): return "Dragged \(d.rawValue)" + (c ? " (repeats)" : "")
        case .wheel(let d): return "Wheel \(d.rawValue)"
        case .gesture(let g): return "Draws \(GestureRecognizer.arrows(g))"
        }
    }
    var firesAtPress: Bool { switch self { case .press, .double, .triple: return true; default: return false } }
}

public struct MouseTrigger: Codable, Hashable, Sendable {
    /// nil: the wheel alone.
    public var button: Int?
    public var event: MouseEventKind
    public var mods = Mods()
    public var loose = false
    public var place: MousePlace = .anywhere
    /// Another button held first ("hold A, press B") (H-A6.5).
    public var alsoHeld: Int?
    /// A keyboard key held while the button is pressed (H-A6.5).
    public var withKey: KeyID?
    /// Let the original click through as well (H-A6.7).
    public var passThrough = false
    /// Only from a device whose name contains this (H-A6.34).
    public var device: String?
    public init(_ button: Int?, _ event: MouseEventKind = .click, mods: Mods = []) { self.button = button; self.event = event; self.mods = mods }

    public var display: String {
        var s = mods.isEmpty ? "" : mods.glyphs()
        if let a = alsoHeld { s += MouseButtons.short(a) + "+" }
        if let k = withKey { s += k.name + "+" }
        s += button.map(MouseButtons.short) ?? "Wheel"
        switch event {
        case .click: break
        case .press: s += " ↓"
        case .double: s += " ×2"
        case .triple: s += " ×3"
        case .long: s += " (hold)"
        case .releaseAfterLong: s += " (hold) ↑"
        case .release: s += " ↑"
        case .drag(let d, let c): s += " drag \(d.glyph)" + (c ? "…" : "")
        case .wheel(let d): s += (button == nil ? " " : " + wheel ") + d.glyph
        case .gesture(let g): s += " draw " + GestureRecognizer.arrows(g)
        }
        if place != .anywhere { s += " · " + place.label.lowercased() }
        return s
    }
}

/// The pointer moves into or away from a place: hot corners and edges, the notch, the menu bar, a Dock icon (H-A4.87,
/// H-A4.89, H-A4.92).
public struct EdgeTrigger: Codable, Hashable, Sendable {
    public var zone: MousePlace
    public var leaving = false
    /// Stay this long first (0 = at once).
    public var delayMs = 0
    /// Modifiers that must be held (empty = any).
    public var mods = Mods()
    public init(_ zone: MousePlace, leaving: Bool = false, delayMs: Int = 0) { self.zone = zone; self.leaving = leaving; self.delayMs = delayMs }
    public var display: String {
        (mods.isEmpty ? "" : mods.glyphs() + " ") + (leaving ? "Pointer leaves " : "Pointer at ") + zone.label.lowercased()
            + (delayMs > 0 ? " (\(delayMs) ms)" : "")
    }
}

// MARK: - Pointer actions (H-A3.36, H-A3.37, H-A5.158–H-A5.166, H-A6.24, H-A6.30–H-A6.33)

public enum PointerSpeed: String, Codable, CaseIterable, Sendable {
    case slow, normal, fast
    /// Points per press; for held moves, points per second at the start.
    public var step: Double { self == .slow ? 4 : self == .normal ? 20 : 80 }
    public var perSecond: Double { self == .slow ? 120 : self == .normal ? 500 : 1500 }
}

public enum PointerAnchor: String, Codable, CaseIterable, Sendable {
    case screenTopLeft, screenTopRight, screenBottomLeft, screenBottomRight, screenCentre
    case windowTopLeft, windowTopRight, windowBottomLeft, windowBottomRight, windowCentre
    case textCursor, focusedElement, defaultButton
    public var label: String {
        switch self {
        case .screenTopLeft: return "Screen top-left"
        case .screenTopRight: return "Screen top-right"
        case .screenBottomLeft: return "Screen bottom-left"
        case .screenBottomRight: return "Screen bottom-right"
        case .screenCentre: return "Screen centre"
        case .windowTopLeft: return "Window top-left"
        case .windowTopRight: return "Window top-right"
        case .windowBottomLeft: return "Window bottom-left"
        case .windowBottomRight: return "Window bottom-right"
        case .windowCentre: return "Window centre"
        case .textCursor: return "Text cursor"
        case .focusedElement: return "Focused control"
        case .defaultButton: return "Default button"
        }
    }
    public var usesWindow: Bool { rawValue.hasPrefix("window") }
    public var usesElement: Bool { self == .textCursor || self == .focusedElement || self == .defaultButton }
}

/// A point relative to a screen or window corner, or a control (H-A5.159).
public struct PointerSpot: Codable, Hashable, Sendable {
    public var anchor: PointerAnchor = .screenCentre
    public var x = 0.0
    public var y = 0.0
    /// x and y in % of the screen or window instead of points.
    public var percent = false
    public init(_ anchor: PointerAnchor = .screenCentre, x: Double = 0, y: Double = 0, percent: Bool = false) {
        self.anchor = anchor; self.x = x; self.y = y; self.percent = percent
    }

    /// The point (top-left coordinates), from the screen, window or control frame; nil when the anchor isn't there.
    public func point(screen: CGRect, window: CGRect?, element: CGRect?) -> CGPoint? {
        let box: CGRect
        if anchor.usesElement { guard let el = element else { return nil }; box = el }
        else if anchor.usesWindow { guard let w = window else { return nil }; box = w }
        else { box = screen }
        let ox = percent ? box.width * x / 100 : x, oy = percent ? box.height * y / 100 : y
        let base: CGPoint
        switch anchor {
        case .screenTopLeft, .windowTopLeft: base = CGPoint(x: box.minX, y: box.minY)
        case .screenTopRight, .windowTopRight: base = CGPoint(x: box.maxX, y: box.minY)
        case .screenBottomLeft, .windowBottomLeft: base = CGPoint(x: box.minX, y: box.maxY)
        case .screenBottomRight, .windowBottomRight: base = CGPoint(x: box.maxX, y: box.maxY)
        case .screenCentre, .windowCentre, .focusedElement, .defaultButton: base = CGPoint(x: box.midX, y: box.midY)
        case .textCursor: base = CGPoint(x: box.minX, y: box.midY)
        }
        // Offsets go inwards from right and bottom corners.
        let sx: Double = [.screenTopRight, .screenBottomRight, .windowTopRight, .windowBottomRight].contains(anchor) ? -1 : 1
        let sy: Double = [.screenBottomLeft, .screenBottomRight, .windowBottomLeft, .windowBottomRight].contains(anchor) ? -1 : 1
        return CGPoint(x: base.x + sx * ox, y: base.y + sy * oy)
    }
}

public enum ClickPhase: String, Codable, CaseIterable, Sendable {
    case click, down, up, hold
    public var label: String {
        switch self {
        case .click: return "Click"
        case .down: return "Press down only"
        case .up: return "Release only"
        case .hold: return "Hold while the trigger is held"
        }
    }
}

public enum ScrollUnit: String, Codable, CaseIterable, Sendable {
    case lines, pixels, pages
    public var label: String { rawValue.capitalized }
}

public enum ScrollAxis: String, Codable, CaseIterable, Sendable {
    case vertical, horizontal
    public var label: String { self == .vertical ? "Vertical only" : "Horizontal only" }
}

public enum SnapButton: String, Codable, CaseIterable, Sendable {
    case defaultButton, close, minimize, zoom, fullScreen
    public var label: String {
        switch self {
        case .defaultButton: return "the default button"
        case .close: return "the close button"
        case .minimize: return "the minimise button"
        case .zoom: return "the zoom button"
        case .fullScreen: return "the full-screen button"
        }
    }
}

public enum PointerAction: Codable, Hashable, Sendable {
    /// Move by a step, or keep moving while the trigger is held (mouse keys).
    case move(Direction4, PointerSpeed, held: Bool)
    case moveTo(PointerSpot)
    case click(button: Int, count: Int, mods: Mods, phase: ClickPhase)
    /// The left button stays down until switched off (click lock).
    case clickLock(Switch)
    case scroll(Direction4, amount: Double, unit: ScrollUnit, smooth: Bool)
    case save(String)
    case restore(String)
    /// Show where the pointer is (H-A6.30).
    case highlight
    /// The live position window (H-A6.31).
    case positionWindow
    /// Copy the pointer position (H-A5.159).
    case copyPosition
    case autoscroll(Switch)
    case scrollBlock(Switch)
    case axisLock(ScrollAxis, Switch)
    /// Pointer speed 0…3 (nil = back to the system's) (H-A5.165).
    case speed(Double?)
    case acceleration(Switch)
    /// Snap the pointer to a window button; optionally click it and come back (H-A5.166).
    case snapTo(SnapButton, clickAndReturn: Bool)
    case battery
    case practiceGestures

    public var summary: String {
        switch self {
        case .move(let d, let s, let h): return (h ? "Move the pointer \(d.rawValue) while held" : "Move the pointer \(d.rawValue)") + (s == .normal ? "" : " (\(s.rawValue))")
        case .moveTo(let p): return "Move the pointer to \(p.anchor.label.lowercased())" + (p.x != 0 || p.y != 0 ? " + \(Int(p.x)),\(Int(p.y))\(p.percent ? "%" : "")" : "")
        case .click(let b, let n, let m, let ph):
            let what = n == 2 ? "Double-click" : n == 3 ? "Triple-click" : ph == .click ? "Click" : ph.label
            return "\(m.isEmpty ? "" : m.glyphs())\(what) \(MouseButtons.short(b).lowercased())"
        case .clickLock(let s): return "Click lock: \(s.label.lowercased())"
        case .scroll(let d, let a, let u, let sm): return "Scroll \(d.rawValue) \(a.formatted()) \(u.rawValue)" + (sm ? " smoothly" : "")
        case .save(let n): return "Remember the pointer position" + (n.isEmpty ? "" : " “\(n)”")
        case .restore(let n): return "Put the pointer back" + (n.isEmpty ? "" : " to “\(n)”")
        case .highlight: return "Show where the pointer is"
        case .positionWindow: return "Show the pointer position window"
        case .copyPosition: return "Copy the pointer position"
        case .autoscroll(let s): return "Autoscroll: \(s.label.lowercased())"
        case .scrollBlock(let s): return "Block scrolling: \(s.label.lowercased())"
        case .axisLock(let a, let s): return "Scroll \(a.label.lowercased()): \(s.label.lowercased())"
        case .speed(let v): return v.map { "Pointer speed \($0.formatted())" } ?? "Pointer speed back to the system's"
        case .acceleration(let s): return "Pointer acceleration: \(s.label.lowercased())"
        case .snapTo(let b, let back): return "Pointer to \(b.label)" + (back ? ", click it and come back" : "")
        case .battery: return "Show mouse and trackpad battery"
        case .practiceGestures: return "Practise drawn gestures"
        }
    }
    public var wantsRelease: Bool {
        switch self {
        case .move(_, _, let h): return h
        case .click(_, _, _, let ph): return ph == .hold
        default: return false
        }
    }
}

// MARK: - Settings (H-A6.6–H-A6.27, H-A6.34, H-A6.37)

public enum BackForward: String, Codable, CaseIterable, Sendable {
    case off, both, back, forward
    public var label: String {
        switch self {
        case .off: return "Off"
        case .both: return "Back and forward"
        case .back: return "Back only"
        case .forward: return "Forward only"
        }
    }
}

public enum ScrollMode: String, Codable, CaseIterable, Sendable {
    case system, lines, pixels, smooth
    public var label: String {
        switch self {
        case .system: return "As macOS does it"
        case .lines: return "By lines"
        case .pixels: return "By points"
        case .smooth: return "Smooth, like a trackpad"
        }
    }
}

public enum ScrollEffect: String, Codable, CaseIterable, Sendable {
    case faster, slower, horizontal, zoom, block
    public var label: String {
        switch self {
        case .faster: return "Faster"
        case .slower: return "Slower"
        case .horizontal: return "Sideways"
        case .zoom: return "Zoom in and out"
        case .block: return "No scrolling"
        }
    }
}

public struct ScrollModifier: Codable, Hashable, Sendable {
    public var mods: Mods
    public var effect: ScrollEffect
    public var factor = 3.0
    public init(_ mods: Mods, _ effect: ScrollEffect, factor: Double = 3) { self.mods = mods; self.effect = effect; self.factor = factor }
}

public struct SmoothScrollSettings: Codable, Hashable, Sendable {
    /// Points per wheel notch.
    public var step = 60.0
    public var durationMs = 250.0
    public var vertical = true
    public var horizontal = true
    /// Wheel scrolls carry trackpad phases, so apps treat them like trackpad scrolls (H-A6.21, experimental).
    public var trackpadPhases = false
    public init() {}
}

/// Settings for one mouse or trackpad (H-A6.27, H-A6.34).
public struct MouseDeviceRule: Codable, Hashable, Sendable {
    public var name: String
    public var vendor = 0
    public var product = 0
    /// Change this device's events at all.
    public var modify = true
    public var reverseVertical: Bool?
    public var reverseHorizontal: Bool?
    public var swapWheels: Bool?
    public var scrollMode: ScrollMode?
    public var swapButtons: Bool?
    public init(name: String, vendor: Int = 0, product: Int = 0) { self.name = name; self.vendor = vendor; self.product = product }
    public func matches(_ device: String?) -> Bool { device.map { $0.localizedCaseInsensitiveContains(name) } ?? false }
}

public struct MouseSettings: Codable, Hashable, Sendable {
    public var swapButtons = false
    public var backForward: BackForward = .off
    public var debounceMs = 0
    public var debounceButtons: [Int] = [0]
    public var quickReleaseMs = 300
    public var longPressMs = 500
    public var dragDistance = 10.0
    public var dragStep = 40.0
    /// 0 = the system's double-click speed.
    public var doubleClickMs = 0
    public var gestureSegment = 30.0
    /// Modifiers our keys hold (Hyper, held remaps) also apply to clicks, drags and scrolls (H-A6.12).
    public var hyperForMouse = true
    // Scrolling
    public var reverseVertical = false
    public var reverseHorizontal = false
    public var swapWheels = false
    public var discardHorizontal = false
    public var scrollMode: ScrollMode = .system
    public var linesPerNotch = 3.0
    public var pointsPerNotch = 40.0
    public var smooth = SmoothScrollSettings()
    /// Fast turns of the wheel scroll further (not in "As macOS does it").
    public var scrollAcceleration = true
    public var scrollModifiers: [ScrollModifier] = []
    public var scrollExcludedApps: [String] = []
    public var holdToScrollButton: Int?
    public var holdToScrollSpeed = 1.0
    public var autoscrollButton: Int?
    /// iPhone Mirroring gets trackpad-style scrolling from the wheel (H-A6.90).
    public var mirroringSmooth = true
    // Pointer
    public var pointerSpeed: Double?
    public var pointerAcceleration = true
    // Devices
    public var devices: [MouseDeviceRule] = []
    public var batteryWarnPercent = 15
    public init() {}

    /// Whether wheel events need to be looked at and changed (iPhone Mirroring is asked for only while it's in front).
    public var changesScroll: Bool {
        reverseVertical || reverseHorizontal || swapWheels || discardHorizontal || scrollMode != .system || !scrollModifiers.isEmpty
            || devices.contains { $0.reverseVertical != nil || $0.reverseHorizontal != nil || $0.scrollMode != nil || $0.swapWheels != nil || !$0.modify }
    }
}

// MARK: - Scroll shaping (H-A6.17–H-A6.21, H-A5.164)

public struct ScrollInput: Equatable, Sendable {
    /// Line deltas, + = up / left (as the wheel reports them).
    public var lineY: Double
    public var lineX: Double
    /// Point deltas.
    public var pointY: Double
    public var pointX: Double
    /// A trackpad or Magic Mouse (continuous scrolling).
    public var continuous: Bool
    public var mods: Mods
    public var app: String?
    public var device: String?
    public var time: TimeInterval
    public init(lineY: Double, lineX: Double = 0, pointY: Double? = nil, pointX: Double? = nil, continuous: Bool = false, mods: Mods = [],
                app: String? = nil, device: String? = nil, time: TimeInterval) {
        self.lineY = lineY; self.lineX = lineX; self.pointY = pointY ?? lineY * 10; self.pointX = pointX ?? lineX * 10
        self.continuous = continuous; self.mods = mods; self.app = app; self.device = device; self.time = time
    }
}

public struct ScrollResult: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case pass, swallow, replace, zoom(Int) }
    public var kind: Kind
    public var lineY = 0.0, lineX = 0.0
    public var pointY = 0.0, pointX = 0.0
    /// Points to animate.
    public var smoothY = 0.0, smoothX = 0.0
    public var phases = false
    public static let pass = ScrollResult(kind: .pass)
    public static let swallow = ScrollResult(kind: .swallow)
}

/// Turns one wheel event into what to post; the app animates `smooth` with `SmoothScroller`.
public struct ScrollShaper: Sendable {
    public var block = false
    public var axisLock: ScrollAxis?
    var lastTime: TimeInterval = 0
    var lastSign = 0
    var streak = 0
    public init() {}

    public static let mirroringApp = "com.apple.ScreenContinuity"

    public mutating func shape(_ i: ScrollInput, _ s: MouseSettings) -> ScrollResult {
        if block { return .swallow }
        if i.continuous {
            // Trackpads keep their own scrolling; only the axis lock applies.
            guard let lock = axisLock else { return .pass }
            var r = ScrollResult(kind: .replace)
            r.pointY = lock == .vertical ? i.pointY : 0; r.pointX = lock == .horizontal ? i.pointX : 0
            r.lineY = lock == .vertical ? i.lineY : 0; r.lineX = lock == .horizontal ? i.lineX : 0
            return r
        }
        let rule = s.devices.first { $0.matches(i.device) }
        if rule?.modify == false { return axisLock == nil ? .pass : lockOnly(i) }
        if let app = i.app, s.scrollExcludedApps.contains(app) { return axisLock == nil ? .pass : lockOnly(i) }
        var y = i.lineY, x = i.lineX
        if y == 0 && x == 0 { y = i.pointY / 10; x = i.pointX / 10 }
        var changed = false
        if rule?.reverseVertical ?? s.reverseVertical { y = -y; changed = true }
        if rule?.reverseHorizontal ?? s.reverseHorizontal { x = -x; changed = true }
        if rule?.swapWheels ?? s.swapWheels { (x, y) = (y, x); changed = true }
        if s.discardHorizontal, x != 0 { x = 0; changed = true }
        var factor = 1.0
        let held = i.mods.subtracting([.capsLock, .fn])
        for m in s.scrollModifiers where !m.mods.isEmpty && Combo.modsMatch(want: m.mods, held: held, loose: false, key: nil) {
            switch m.effect {
            case .faster: factor *= max(m.factor, 1)
            case .slower: factor /= max(m.factor, 1)
            case .horizontal: (x, y) = (y, x)
            case .zoom: return ScrollResult(kind: .zoom(y > 0 ? 1 : y < 0 ? -1 : 0))
            case .block: return .swallow
            }
            changed = true
        }
        if let lock = axisLock { if lock == .vertical { x = 0 } else { y = 0 }; changed = true }
        if y == 0 && x == 0 { return .swallow }
        var mode = rule?.scrollMode ?? s.scrollMode
        var phases = s.smooth.trackpadPhases
        if s.mirroringSmooth, i.app == Self.mirroringApp { mode = .smooth; phases = true }
        // Fast turns: each quick notch in the same direction goes further.
        let sign = y > 0 || (y == 0 && x > 0) ? 1 : -1
        if mode != .system, s.scrollAcceleration, sign == lastSign, i.time - lastTime < 0.08 { streak = min(streak + 1, 10) } else { streak = 0 }
        lastSign = sign; lastTime = i.time
        let acc = mode == .system ? 1 : 1 + Double(streak) * 0.3
        var r = ScrollResult(kind: .replace)
        switch mode {
        case .system:
            guard changed || factor != 1 else { return .pass }
            r.lineY = y * factor; r.lineX = x * factor
            r.pointY = i.pointY == 0 ? y * 10 * factor : abs(i.pointY) * (y == 0 ? 0 : y > 0 ? 1 : -1) * factor * abs(y) / max(abs(i.lineY), abs(i.lineX), 1)
            r.pointX = x * 10 * factor
        case .lines:
            r.lineY = y * s.linesPerNotch * factor * acc; r.lineX = x * s.linesPerNotch * factor * acc
            r.pointY = r.lineY * 10; r.pointX = r.lineX * 10
        case .pixels:
            r.pointY = y * s.pointsPerNotch * factor * acc; r.pointX = x * s.pointsPerNotch * factor * acc
        case .smooth:
            let dy = y * s.smooth.step * factor * acc, dx = x * s.smooth.step * factor * acc
            if s.smooth.vertical { r.smoothY = dy } else { r.pointY = dy }
            if s.smooth.horizontal { r.smoothX = dx } else { r.pointX = dx }
            r.phases = phases
        }
        return r
    }

    func lockOnly(_ i: ScrollInput) -> ScrollResult {
        var r = ScrollResult(kind: .replace)
        if axisLock == .vertical { r.lineY = i.lineY; r.pointY = i.pointY } else { r.lineX = i.lineX; r.pointX = i.pointX }
        return r
    }
}

/// Spreads scroll distance over time, independent of the screen's refresh rate (H-A6.19, H-A6.22).
public struct SmoothScroller: Equatable, Sendable {
    public var remainingY = 0.0, remainingX = 0.0
    var carryY = 0.0, carryX = 0.0
    public var durationMs: Double
    public init(durationMs: Double = 250) { self.durationMs = durationMs }

    public mutating func add(y: Double, x: Double) {
        // A turn the other way stops what's left.
        if y != 0, (y > 0) != (remainingY > 0) { remainingY = 0 }
        if x != 0, (x > 0) != (remainingX > 0) { remainingX = 0 }
        remainingY += y; remainingX += x
    }
    public var idle: Bool { abs(remainingY) < 0.5 && abs(remainingX) < 0.5 }

    /// Whole points to scroll for a frame `dt` seconds long.
    public mutating func step(_ dt: Double) -> (y: Int, x: Int) {
        let tau = max(durationMs, 16) / 1000 / 4
        let f = 1 - exp(-dt / tau)
        func one(_ rem: inout Double, _ carry: inout Double) -> Int {
            var move = rem * f
            if abs(rem) < 1 { move = rem }
            rem -= move
            carry += move
            let whole = carry.rounded(.towardZero)
            carry -= whole
            return Int(whole)
        }
        let y = one(&remainingY, &carryY), x = one(&remainingX, &carryX)
        if idle { remainingY = 0; remainingX = 0 }
        return (y, x)
    }
}

public enum PointerMotion {
    /// Autoscroll speed in points per second for the pointer's offset from the anchor; a small dead zone (H-A6.24).
    public static func autoscroll(dx: Double, dy: Double) -> (x: Double, y: Double) {
        func one(_ d: Double) -> Double {
            let dead = 12.0
            guard abs(d) > dead else { return 0 }
            return min((abs(d) - dead) * 8, 6000) * (d > 0 ? 1 : -1)
        }
        return (one(dx), one(dy))
    }
    /// Mouse-keys speed after holding for `t` seconds: speeds up over 1.5 s to 4× (H-A6.33).
    public static func mouseKeys(_ speed: PointerSpeed, heldFor t: Double) -> Double {
        speed.perSecond * (1 + 3 * min(max(t, 0), 1.5) / 1.5)
    }
}

// MARK: - Drawn gestures (H-A6.14, H-A6.15)

public struct GestureRecognizer: Equatable, Sendable {
    public var segment: Double
    var start: CGPoint?
    public private(set) var path = ""
    public init(segment: Double = 30) { self.segment = segment }
    public mutating func begin(_ p: CGPoint) { start = p; path = "" }
    public mutating func add(_ p: CGPoint) {
        guard let s = start else { start = p; return }
        let dx = p.x - s.x, dy = p.y - s.y
        guard max(abs(dx), abs(dy)) >= segment else { return }
        let d = Direction4.of(dx: dx, dy: dy)
        if path.last != d.letter, path.count < 12 { path.append(d.letter) }
        start = p
    }
    /// "DR" → "↓→".
    public static func arrows(_ s: String) -> String {
        String(s.uppercased().map { c -> Character in
            switch c { case "U": return "↑"; case "D": return "↓"; case "L": return "←"; case "R": return "→"; default: return c }
        })
    }
    /// "↓→", "d r" or "DR" → "DR".
    public static func normalise(_ s: String) -> String {
        String(s.uppercased().compactMap { c -> Character? in
            switch c { case "U", "↑": return "U"; case "D", "↓": return "D"; case "L", "←": return "L"; case "R", "→": return "R"; default: return nil }
        })
    }
}

// MARK: - Screens (hot corners and edges)

public struct MouseScreens: Equatable, Sendable {
    /// Screen frames, top-left coordinates.
    public var frames: [CGRect] = []
    public var notches: [CGRect] = []
    public var menuBarHeight: CGFloat = 25
    /// How close to an edge counts as "at" it.
    public var edgeSize: CGFloat = 3
    public init(frames: [CGRect] = [], notches: [CGRect] = []) { self.frames = frames; self.notches = notches }

    /// The corners, edges, notch and menu bar the point is at. An edge shared with another screen isn't an edge.
    public func places(at p: CGPoint) -> [MousePlace] {
        guard let f = frames.first(where: { $0.insetBy(dx: -0.5, dy: -0.5).contains(p) }) else { return [] }
        func open(_ q: CGPoint) -> Bool { !frames.contains { $0 != f && $0.contains(q) } }
        let e = edgeSize
        let oL = open(CGPoint(x: f.minX - 2, y: p.y)), oR = open(CGPoint(x: f.maxX + 1, y: p.y))
        let oT = open(CGPoint(x: p.x, y: f.minY - 2)), oB = open(CGPoint(x: p.x, y: f.maxY + 1))
        let left = p.x - f.minX < e && oL
        let right = f.maxX - p.x <= e && oR
        let top = p.y - f.minY < e && oT
        let bottom = f.maxY - p.y <= e && oB
        var out: [MousePlace] = []
        if left { out.append(.edge(.left)) }
        if right { out.append(.edge(.right)) }
        if top { out.append(.edge(.up)) }
        if bottom { out.append(.edge(.down)) }
        // Corners: within a little more, since corners are hard to hit exactly; both sides must be open, so a corner
        // the pointer passes through to another screen isn't one.
        let c = e * 3
        let nl = p.x - f.minX < c, nr = f.maxX - p.x <= c, nt = p.y - f.minY < c, nb = f.maxY - p.y <= c
        if nl && nt && oL && oT && (left || top) { out.append(.corner(.topLeft)) }
        if nr && nt && oR && oT && (right || top) { out.append(.corner(.topRight)) }
        if nl && nb && oL && oB && (left || bottom) { out.append(.corner(.bottomLeft)) }
        if nr && nb && oR && oB && (right || bottom) { out.append(.corner(.bottomRight)) }
        if notches.contains(where: { $0.insetBy(dx: -1, dy: -1).contains(p) }) { out.append(.notch) }
        if p.y - f.minY < menuBarHeight { out.append(.menuBar) }
        return out
    }
}

// MARK: - Engine part

public struct MouseEvent: Equatable, Sendable {
    public enum Kind: Sendable { case down, up, moved, dragged, scroll }
    public var kind: Kind
    public var button: Int
    /// Top-left coordinates.
    public var location: CGPoint
    public var flags: UInt64
    public var time: TimeInterval
    public var origin: KeyEvent.Origin
    /// Wheel lines, + = up / left.
    public var scrollY = 0.0, scrollX = 0.0
    public var continuous = false
    /// What the app found under the pointer by Accessibility (window buttons, title bar, Dock icon).
    public var places: [MousePlace] = []
    public var device: String?
    public init(_ kind: Kind, button: Int = 0, at location: CGPoint = .zero, flags: UInt64 = 0, time: TimeInterval, origin: KeyEvent.Origin = .hardware) {
        self.kind = kind; self.button = button; self.location = location; self.flags = flags; self.time = time; self.origin = origin
    }
    public var mods: Mods { Mods(cgFlags: flags) }
}

public struct MouseSynth: Equatable, Sendable {
    public enum Kind: Sendable { case down, up }
    public var kind: Kind
    public var button: Int
    public var location: CGPoint
    public var mods: Mods
    public init(_ kind: Kind, _ button: Int, at location: CGPoint, mods: Mods = []) { self.kind = kind; self.button = button; self.location = location; self.mods = mods }
}

public struct MouseDecision: Equatable, Sendable {
    public var pass = true
    /// Pass the event as this button instead (swapped buttons).
    public var button: Int?
    /// Post these instead of the event (the event is swallowed).
    public var replacement: [MouseSynth]?
    /// Post these first, then pass the event (a held-back press released when a drag begins).
    public var before: [MouseSynth] = []
    public var commands: [EngineCommand] = []
    /// Keep the pointer here (hold to scroll).
    public var warp: CGPoint?
    public init() {}
}

/// Things the engine asks of the pointer (M9).
public enum PointerCommand: Equatable, Sendable {
    /// Start autoscroll anchored here, or stop it (nil).
    case autoscroll(CGPoint?)
    /// Scroll by points (hold to scroll).
    case scroll(dx: Double, dy: Double)
}

public struct MouseNeeds: Equatable, Sendable {
    public var buttons = false
    public var moves = false
    public var scroll = false
    /// Accessibility look-ups under the pointer for clicks (and moves, for Dock hovering).
    public var lookupOnClick = false
    public var lookupOnMove = false
    public var any: Bool { buttons || moves || scroll }
}

struct MouseDef { var entry: Engine.Entry; var trigger: MouseTrigger }
struct EdgeDef { var entry: Engine.Entry; var trigger: EdgeTrigger }

struct MouseConfig {
    var defs: [MouseDef] = []
    var edges: [EdgeDef] = []
    var settings = MouseSettings()
    var needs = MouseNeeds()
}

enum MousePending: Equatable {
    case long(Int)
    case clickOnly(Int, count: Int)
    case edge(UUID, leaving: Bool)
}

struct MouseDown {
    enum Mode { case normal, holdScroll, autoscroll }
    var button: Int
    var time: TimeInterval
    var at: CGPoint
    var last: CGPoint
    var mods: Mods
    var cands: [MouseDef]
    var swallowed: Bool
    var mode = Mode.normal
    var count = 1
    var replayed = false
    var dragged = false
    var dragFired = false
    var firedDirs: Set<Direction4> = []
    var stepAt: CGPoint
    var longReached = false
    var longFired = false
    var pressFired = false
    var wheelUsed = false
    var chordUsed = false
    var gesture: GestureRecognizer
    var fired: [MouseDef] = []
}

struct MouseState {
    var downs: [Int: MouseDown] = [:]
    var lastUp: [Int: TimeInterval] = [:]
    var debounced: Set<Int> = []
    var swallowUp: Set<Int> = []
    var swapped: [Int: Int] = [:]
    var run: (button: Int, mods: Mods, count: Int, time: TimeInterval, at: CGPoint)?
    var waitingClick: (button: Int, count: Int, defs: [MouseDef])?
    var zones: [MousePlace] = []
    var autoscroll: CGPoint?
}

extension Engine {
    func loadMouse(_ doc: Document, groupsOn: Set<UUID>, modeGroups: Set<UUID>) {
        var c = MouseConfig()
        c.settings = doc.settings.mouse
        for item in doc.items where item.enabled && groupsOn.contains(item.group) {
            let modes = modeGroups.contains(item.group) ? [item.group] + item.alsoIn.filter { modeGroups.contains($0) } : []
            for t in item.triggers where t.enabled {
                let e = Entry(item: item.id, trigger: t, options: item.options, modes: modes, wantsRelease: item.wantsRelease)
                switch t.kind {
                case .mouse(var m):
                    if case .gesture(let g) = m.event { m.event = .gesture(GestureRecognizer.normalise(g)) }
                    c.defs.append(MouseDef(entry: e, trigger: m))
                case .screenEdge(let z): c.edges.append(EdgeDef(entry: e, trigger: z))
                default: break
                }
            }
        }
        let s = c.settings
        c.needs.buttons = c.defs.contains { $0.trigger.button != nil } || s.swapButtons || s.backForward != .off || s.debounceMs > 0
            || s.holdToScrollButton != nil || s.autoscrollButton != nil
        c.needs.moves = !c.edges.isEmpty
        c.needs.scroll = c.defs.contains { if case .wheel = $0.trigger.event { return true }; return false } || s.changesScroll
        c.needs.lookupOnClick = c.defs.contains { $0.trigger.place.needsLookup }
        c.needs.lookupOnMove = c.edges.contains { $0.trigger.zone.needsLookup }
        mouseCfg = c
    }

    public var mouseNeeds: MouseNeeds {
        var n = mouseCfg.needs
        if touchCfg.wantsClicks { n.buttons = true }
        return n
    }
    public var mouseSettings: MouseSettings { mouseCfg.settings }
    /// Whether autoscroll is on (the app shows its anchor).
    public var autoscrollAnchor: CGPoint? { mouse.autoscroll }

    var doubleClickSeconds: Double {
        mouseCfg.settings.doubleClickMs > 0 ? Double(mouseCfg.settings.doubleClickMs) / 1000 : systemDoubleClick
    }

    /// Clicks, drags, scrolls and moves (M9). The app looks up places under the pointer when `mouseNeeds` asks.
    public func handleMouse(_ e: MouseEvent) -> MouseDecision {
        var d = MouseDecision()
        guard e.origin != .ours else { return d }
        beginContext(nil)
        defer { endContext() }
        switch e.kind {
        case .down: mouseButtonDown(e, &d)
        case .up: mouseButtonUp(e, &d)
        case .moved, .dragged:
            mouseEdges(e, &d)
            if e.kind == .dragged { mouseDragged(e, &d) }
        case .scroll: mouseScroll(e, &d)
        }
        return d
    }

    func mouseMods(_ e: MouseEvent) -> Mods {
        var m = e.mods.subtracting([.capsLock, .fn])
        if mouseCfg.settings.hyperForMouse { m.formUnion(adv.holdMods.union(adv.outMods).union(adv.oneShotHeldMods).union(extraMods)) }
        return m
    }

    /// The modifiers our own keys hold, to add to drags and scrolls too (H-A6.12).
    public var mouseExtraMods: Mods {
        mouseCfg.settings.hyperForMouse ? adv.holdMods.union(adv.outMods).union(adv.oneShotHeldMods).union(extraMods) : []
    }

    func mouseButtonDown(_ e: MouseEvent, _ d: inout MouseDecision) {
        let s = mouseCfg.settings
        let b0 = e.button
        if s.debounceMs > 0, s.debounceButtons.contains(b0), let up = mouse.lastUp[b0], (e.time - up) * 1000 < Double(s.debounceMs) {
            mouse.debounced.insert(b0); d.pass = false
            d.commands.append(.log("A bouncing click of the \(MouseButtons.name(b0).lowercased()) was ignored"))
            return
        }
        // Autoscroll on: any click ends it.
        if mouse.autoscroll != nil {
            mouse.autoscroll = nil
            d.commands.append(.pointer(.autoscroll(nil)))
            d.pass = false; mouse.swallowUp.insert(b0)
            return
        }
        for k in mouse.downs.keys { mouse.downs[k]?.chordUsed = true }
        // Clicks with fingers on a trackpad: N-finger, corner and "one finger harder" clicks (M12).
        if !touchCfg.defs.isEmpty, touchClickDown(e, &d) { return }
        guard enabled, !recording, !frontIgnored else { return }
        var b = b0
        let rule = s.devices.first { $0.matches(e.device) }
        if rule?.modify != false, rule?.swapButtons ?? s.swapButtons, b < 2 { b = 1 - b; mouse.swapped[b0] = b; d.button = b }
        let mods = mouseMods(e)
        let places = e.places + mouseScreens.places(at: e.location)
        let hasDefs = mouseCfg.defs.contains { $0.trigger.button == b }
        // Side buttons as Back and Forward in every app (H-A6.10).
        if !hasDefs, rule?.modify != false, (b == 3 && [.both, .back].contains(s.backForward)) || (b == 4 && [.both, .forward].contains(s.backForward)) {
            let code: UInt16 = b == 3 ? 33 : 30   // [ and ]
            d.commands.append(.post([Synth(.down, .code(code), .leftCommand), Synth(.up, .code(code), .leftCommand)]))
            d.pass = false; mouse.swallowUp.insert(b0)
            return
        }
        let mode: MouseDown.Mode? = b == s.holdToScrollButton ? .holdScroll : b == s.autoscrollButton ? .autoscroll : nil
        var count = 1
        if let r = mouse.run, r.button == b, r.mods == mods, e.time - r.time <= doubleClickSeconds,
           hypot(r.at.x - e.location.x, r.at.y - e.location.y) < 8 { count = r.count + 1 }
        mouse.run = (b, mods, count, e.time, e.location)
        if let w = mouse.waitingClick, w.button == b, count > w.count { mouse.waitingClick = nil }
        var cands: [MouseDef] = mode != nil ? [] : mouseCfg.defs.filter { def in
            let t = def.trigger
            guard t.button == b, Combo.modsMatch(want: t.mods, held: mods, loose: t.loose, key: nil), t.place.matches(places) else { return false }
            if let dev = t.device, !(e.device?.localizedCaseInsensitiveContains(dev) ?? false) { return false }
            if let a = t.alsoHeld, !mouse.downs.values.contains(where: { $0.button == a }) { return false }
            if let k = t.withKey, let code = k.code, !physical.contains(code) { return false }
            switch t.event {
            case .double: guard count == 2 else { return false }
            case .triple: guard count == 3 else { return false }
            default: break
            }
            return entryLive(def.entry)
        }
        if let m = mode {
            mouse.downs[b0] = MouseDown(button: b, time: e.time, at: e.location, last: e.location, mods: mods, cands: [], swallowed: true, mode: m,
                                        stepAt: e.location, gesture: GestureRecognizer(segment: s.gestureSegment))
            d.pass = false
            return
        }
        // A click on a particular place beats one that works anywhere (H-A4.88–H-A4.92).
        if cands.contains(where: { $0.trigger.place != .anywhere }) { cands = cands.filter { $0.trigger.place != .anywhere } }
        if cands.isEmpty {
            // A button that starts chords is held back until it's clear whether one follows (H-A6.5).
            guard mode == nil, mouseCfg.defs.contains(where: { $0.trigger.alsoHeld == b && entryLive($0.entry) }) else { return }
            mouse.downs[b0] = MouseDown(button: b, time: e.time, at: e.location, last: e.location, mods: mods, cands: [], swallowed: true,
                                        count: count, stepAt: e.location, gesture: GestureRecognizer(segment: s.gestureSegment))
            d.pass = false
            return
        }
        // The held button of a chord doesn't click when it's let go.
        for def in cands { if let a = def.trigger.alsoHeld { for (k, dn) in mouse.downs where dn.button == a { mouse.downs[k]?.chordUsed = true } } }
        var dn = MouseDown(button: b, time: e.time, at: e.location, last: e.location, mods: mods, cands: cands,
                           swallowed: cands.contains { !$0.trigger.passThrough }, count: count, stepAt: e.location,
                           gesture: GestureRecognizer(segment: s.gestureSegment))
        dn.gesture.begin(e.location)
        let now = cands.filter { $0.trigger.event.firesAtPress }
        if !now.isEmpty {
            d.commands += fire(now.map(\.entry), key: .mouse(b), time: e.time)
            dn.pressFired = true; dn.fired += now
        }
        if cands.contains(where: { $0.trigger.event == .long || $0.trigger.event == .releaseAfterLong }) {
            pending.append((e.time + Double(s.longPressMs) / 1000, .mouse(.long(b0))))
        }
        mouse.downs[b0] = dn
        if dn.swallowed { d.pass = false }
    }

    func mouseButtonUp(_ e: MouseEvent, _ d: inout MouseDecision) {
        let b0 = e.button
        if b0 <= 1 { touchClickUp() }
        mouse.lastUp[b0] = e.time
        if mouse.debounced.remove(b0) != nil { d.pass = false; return }
        if mouse.swallowUp.remove(b0) != nil { d.pass = false; return }
        if let sw = mouse.swapped.removeValue(forKey: b0) { d.button = sw }
        guard var dn = mouse.downs.removeValue(forKey: b0) else { return }
        pending.removeAll { $0.what.mouse == .long(b0) }
        let b = dn.button
        let replay = [MouseSynth(.down, b, at: dn.at, mods: dn.mods), MouseSynth(.up, b, at: e.location, mods: dn.mods)]
        switch dn.mode {
        case .holdScroll:
            d.pass = false
            if !dn.dragged { d.replacement = replay }
            return
        case .autoscroll:
            d.pass = false
            if dn.dragged { mouse.autoscroll = nil; d.commands.append(.pointer(.autoscroll(nil))) }
            else { mouse.autoscroll = dn.at; d.commands.append(.pointer(.autoscroll(dn.at))) }
            return
        case .normal: break
        }
        if dn.replayed { return }
        var fired: [MouseDef] = []
        var waiting = false
        let gestures = dn.cands.filter { if case .gesture = $0.trigger.event { return true }; return false }
        if !gestures.isEmpty, !dn.gesture.path.isEmpty {
            fired = gestures.filter { $0.trigger.event == .gesture(dn.gesture.path) }
        }
        if fired.isEmpty, dn.longReached { fired = dn.cands.filter { $0.trigger.event == .releaseAfterLong } }
        let quick = (e.time - dn.time) * 1000 <= Double(mouseCfg.settings.quickReleaseMs)
        if fired.isEmpty, !dn.dragged, !dn.longReached, !dn.wheelUsed, !dn.chordUsed, quick {
            let clicks = dn.cands.filter { $0.trigger.event == .click }
            if !clicks.isEmpty {
                // A double-click item on the same button waits to see whether a second click comes (H-A6.2).
                let doubles = mouseCfg.defs.contains { def in
                    def.trigger.button == b && (def.trigger.event == .double || def.trigger.event == .triple)
                        && Combo.modsMatch(want: def.trigger.mods, held: dn.mods, loose: def.trigger.loose, key: nil)
                }
                if doubles, dn.count == 1 {
                    mouse.waitingClick = (b, dn.count, clicks)
                    pending.append((e.time + doubleClickSeconds, .mouse(.clickOnly(b, count: dn.count))))
                    waiting = true
                } else { fired = clicks }
            }
        }
        fired += dn.cands.filter { $0.trigger.event == .release }
        if !fired.isEmpty { d.commands += fire(fired.map(\.entry), key: .mouse(b), time: e.time) }
        for def in dn.fired + fired where def.entry.wantsRelease {
            d.commands.append(.released(Firing(item: def.entry.item, trigger: def.entry.trigger.id, key: .mouse(b))))
        }
        let anything = dn.pressFired || dn.longFired || dn.dragFired || dn.wheelUsed || waiting || !fired.isEmpty
        if dn.swallowed {
            d.pass = false
            if !anything && !dn.chordUsed { d.replacement = replay }
        }
        dn.fired += fired
    }

    func mouseDragged(_ e: MouseEvent, _ d: inout MouseDecision) {
        let b0 = e.button
        guard var dn = mouse.downs[b0], !dn.replayed else { return }
        defer { mouse.downs[b0] = dn }
        let s = mouseCfg.settings
        let dx = e.location.x - dn.at.x, dy = e.location.y - dn.at.y
        switch dn.mode {
        case .holdScroll:
            // Moving the mouse scrolls, and the pointer stays put (H-A6.25).
            let mx = e.location.x - dn.at.x, my = e.location.y - dn.at.y
            if mx != 0 || my != 0 {
                dn.dragged = true
                d.commands.append(.pointer(.scroll(dx: -mx * s.holdToScrollSpeed, dy: -my * s.holdToScrollSpeed)))
            }
            d.warp = dn.at; d.pass = false
            return
        case .autoscroll:
            if !dn.dragged, hypot(dx, dy) >= s.dragDistance {
                dn.dragged = true; mouse.autoscroll = dn.at
                d.commands.append(.pointer(.autoscroll(dn.at)))
            }
            d.pass = false
            return
        case .normal: break
        }
        dn.gesture.add(e.location)
        dn.last = e.location
        if !dn.dragged, hypot(dx, dy) >= s.dragDistance {
            dn.dragged = true
            pending.removeAll { $0.what.mouse == .long(b0) }
        }
        guard dn.dragged else { if dn.swallowed { d.pass = false }; return }
        let dir = Direction4.of(dx: dx, dy: dy)
        let once = dn.cands.filter { $0.trigger.event == .drag(dir, continuous: false) }
        if !once.isEmpty, !dn.firedDirs.contains(dir) {
            dn.firedDirs.insert(dir); dn.dragFired = true
            d.commands += fire(once.map(\.entry), key: .mouse(dn.button), time: e.time)
            dn.fired += once
        }
        for c in Direction4.allCases {
            let reps = dn.cands.filter { $0.trigger.event == .drag(c, continuous: true) }
            guard !reps.isEmpty else { continue }
            var along: Double {
                switch c {
                case .up: return dn.stepAt.y - e.location.y
                case .down: return e.location.y - dn.stepAt.y
                case .left: return dn.stepAt.x - e.location.x
                case .right: return e.location.x - dn.stepAt.x
                }
            }
            var n = 0
            while along >= s.dragStep, n < 20 {
                switch c {
                case .up: dn.stepAt.y -= s.dragStep
                case .down: dn.stepAt.y += s.dragStep
                case .left: dn.stepAt.x -= s.dragStep
                case .right: dn.stepAt.x += s.dragStep
                }
                d.commands += fire(reps.map(\.entry), key: .mouse(dn.button), time: e.time, countsForRunaway: false)
                dn.dragFired = true; n += 1
            }
        }
        let wantsMoves = dn.cands.contains { def in
            switch def.trigger.event { case .drag, .gesture: return true; default: return false }
        }
        if dn.swallowed, !wantsMoves, !dn.pressFired, !dn.longFired {
            // Nothing here wants a drag: the held-back press goes out and the drag works as usual.
            d.before = [MouseSynth(.down, dn.button, at: dn.at, mods: dn.mods)]
            dn.replayed = true; dn.swallowed = false
            return
        }
        if dn.swallowed { d.pass = false }
    }

    func mouseScroll(_ e: MouseEvent, _ d: inout MouseDecision) {
        guard enabled, !recording, !frontIgnored, e.scrollY != 0 || e.scrollX != 0 else { return }
        let dir: Direction4 = abs(e.scrollY) >= abs(e.scrollX) ? (e.scrollY > 0 ? .up : .down) : (e.scrollX > 0 ? .left : .right)
        for (k, dn) in mouse.downs where dn.mode == .normal {
            let hits = dn.cands.filter { $0.trigger.event == .wheel(dir) }
            guard !hits.isEmpty else { continue }
            mouse.downs[k]?.wheelUsed = true
            d.commands += fire(hits.map(\.entry), key: .mouse(dn.button), time: e.time, countsForRunaway: false)
            d.pass = false
            return
        }
        let mods = mouseMods(e)
        let hits = mouseCfg.defs.filter { def in
            let t = def.trigger
            guard t.button == nil, t.event == .wheel(dir), Combo.modsMatch(want: t.mods, held: mods, loose: t.loose, key: nil) else { return false }
            if let dev = t.device, !(e.device?.localizedCaseInsensitiveContains(dev) ?? false) { return false }
            if let k = t.withKey, let code = k.code, !physical.contains(code) { return false }
            return t.place.matches(e.places + mouseScreens.places(at: e.location)) && entryLive(def.entry)
        }
        guard !hits.isEmpty else { return }
        d.commands += fire(hits.map(\.entry), key: nil, time: e.time, countsForRunaway: false)
        if hits.contains(where: { !$0.trigger.passThrough }) { d.pass = false }
    }

    func mouseEdges(_ e: MouseEvent, _ d: inout MouseDecision) {
        guard !mouseCfg.edges.isEmpty, enabled else { return }
        let now = e.places + mouseScreens.places(at: e.location)
        let before = mouse.zones
        mouse.zones = now
        let mods = mouseMods(e)
        var firing: [Entry] = []
        for def in mouseCfg.edges {
            let t = def.trigger
            let wasIn = t.zone.matches(before), isIn = t.zone.matches(now)
            guard wasIn != isIn else { continue }
            let id = def.trigger.zoneID(def.entry)
            pending.removeAll { $0.what.mouse == .edge(id, leaving: !t.leaving) || $0.what.mouse == .edge(id, leaving: t.leaving) }
            guard isIn != t.leaving else { continue }
            if !t.mods.isEmpty, !Combo.modsMatch(want: t.mods, held: mods, loose: false, key: nil) { continue }
            guard entryLive(def.entry) else { continue }
            if t.delayMs > 0 { pending.append((e.time + Double(t.delayMs) / 1000, .mouse(.edge(id, leaving: t.leaving)))) }
            else { firing.append(def.entry) }
        }
        if !firing.isEmpty { d.commands += fire(firing, key: nil, time: e.time) }
    }

    func tickMouse(_ p: MousePending, at time: TimeInterval) -> [EngineCommand] {
        switch p {
        case .long(let b0):
            guard var dn = mouse.downs[b0], !dn.dragged else { return [] }
            dn.longReached = true
            let longs = dn.cands.filter { $0.trigger.event == .long }
            var out: [EngineCommand] = []
            if !longs.isEmpty { dn.longFired = true; dn.fired += longs; out = fire(longs.map(\.entry), key: .mouse(dn.button), time: time) }
            mouse.downs[b0] = dn
            return out
        case .clickOnly(let b, let count):
            guard let w = mouse.waitingClick, w.button == b, w.count == count else { return [] }
            mouse.waitingClick = nil
            return fire(w.defs.map(\.entry), key: .mouse(b), time: time)
        case .edge(let id, let leaving):
            guard let def = mouseCfg.edges.first(where: { $0.trigger.zoneID($0.entry) == id }) else { return [] }
            guard def.trigger.zone.matches(mouse.zones) != leaving, entryLive(def.entry) else { return [] }
            return fire([def.entry], key: nil, time: time)
        }
    }

    /// Forget held buttons (the tap was restarted, or the app lost track).
    public func mouseReset() {
        mouse.downs = [:]; mouse.swallowUp = []; mouse.debounced = []; mouse.swapped = [:]; mouse.waitingClick = nil
        pending.removeAll { $0.what.mouse != nil }
    }
}

extension EdgeTrigger {
    func zoneID(_ e: Engine.Entry) -> UUID { e.trigger.id }
}

extension Engine.Pending {
    var mouse: MousePending? { if case .mouse(let m) = self { return m }; return nil }
}

extension Engine {
    /// Something could hold modifiers for clicks and scrolls (a Hyper key or tap-hold rules).
    public var hasHeldModifiers: Bool { hyperCode != nil || !cfg.rules.isEmpty }
}

extension MouseEventKind {
    public var isWheel: Bool { if case .wheel = self { return true }; return false }
}
