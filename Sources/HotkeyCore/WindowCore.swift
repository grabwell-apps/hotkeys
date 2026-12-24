import CoreGraphics
import Foundation

// MARK: - Window management (M7)
//
// All frames here are in screen points with the origin at the top left of the main display (the way Accessibility
// reports window positions). The app converts NSScreen frames to this before calling in.

/// Where a window goes (H-A5.71–H-A5.73, H-A5.83).
public enum WindowPlacement: String, Codable, CaseIterable, Sendable {
    case maximize, almostMaximize, maximizeHeight, center
    case leftHalf, rightHalf, topHalf, bottomHalf, centerHalf
    case firstThird, centerThird, lastThird, firstTwoThirds, centerTwoThirds, lastTwoThirds
    case topLeft, topRight, bottomLeft, bottomRight
    case firstFourth, secondFourth, thirdFourth, lastFourth, firstThreeFourths, lastThreeFourths
    case topLeftSixth, topCenterSixth, topRightSixth, bottomLeftSixth, bottomCenterSixth, bottomRightSixth
    case topLeftThird, topRightThird, bottomLeftThird, bottomRightThird

    public var label: String {
        switch self {
        case .maximize: return "Fill the screen"
        case .almostMaximize: return "Almost fill the screen"
        case .maximizeHeight: return "Full height"
        case .center: return "Centre"
        case .leftHalf: return "Left half"
        case .rightHalf: return "Right half"
        case .topHalf: return "Top half"
        case .bottomHalf: return "Bottom half"
        case .centerHalf: return "Centre half"
        case .firstThird: return "First third"
        case .centerThird: return "Centre third"
        case .lastThird: return "Last third"
        case .firstTwoThirds: return "First two thirds"
        case .centerTwoThirds: return "Centre two thirds"
        case .lastTwoThirds: return "Last two thirds"
        case .topLeft: return "Top left quarter"
        case .topRight: return "Top right quarter"
        case .bottomLeft: return "Bottom left quarter"
        case .bottomRight: return "Bottom right quarter"
        case .firstFourth: return "First fourth"
        case .secondFourth: return "Second fourth"
        case .thirdFourth: return "Third fourth"
        case .lastFourth: return "Last fourth"
        case .firstThreeFourths: return "First three fourths"
        case .lastThreeFourths: return "Last three fourths"
        case .topLeftSixth: return "Top left sixth"
        case .topCenterSixth: return "Top centre sixth"
        case .topRightSixth: return "Top right sixth"
        case .bottomLeftSixth: return "Bottom left sixth"
        case .bottomCenterSixth: return "Bottom centre sixth"
        case .bottomRightSixth: return "Bottom right sixth"
        case .topLeftThird: return "Top left (two thirds wide)"
        case .topRightThird: return "Top right (two thirds wide)"
        case .bottomLeftThird: return "Bottom left (two thirds wide)"
        case .bottomRightThird: return "Bottom right (two thirds wide)"
        }
    }

    /// The part of the screen as fractions (x, y, width, height); nil = depends on the window (centre).
    public var unit: CGRect? {
        let t: CGFloat = 1.0 / 3, q: CGFloat = 0.25
        switch self {
        case .maximize: return CGRect(x: 0, y: 0, width: 1, height: 1)
        case .almostMaximize: return CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
        case .maximizeHeight, .center: return nil
        case .leftHalf: return CGRect(x: 0, y: 0, width: 0.5, height: 1)
        case .rightHalf: return CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        case .topHalf: return CGRect(x: 0, y: 0, width: 1, height: 0.5)
        case .bottomHalf: return CGRect(x: 0, y: 0.5, width: 1, height: 0.5)
        case .centerHalf: return CGRect(x: 0.25, y: 0, width: 0.5, height: 1)
        case .firstThird: return CGRect(x: 0, y: 0, width: t, height: 1)
        case .centerThird: return CGRect(x: t, y: 0, width: t, height: 1)
        case .lastThird: return CGRect(x: 2 * t, y: 0, width: t, height: 1)
        case .firstTwoThirds: return CGRect(x: 0, y: 0, width: 2 * t, height: 1)
        case .centerTwoThirds: return CGRect(x: t / 2, y: 0, width: 2 * t, height: 1)
        case .lastTwoThirds: return CGRect(x: t, y: 0, width: 2 * t, height: 1)
        case .topLeft: return CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        case .topRight: return CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        case .bottomLeft: return CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        case .bottomRight: return CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        case .firstFourth: return CGRect(x: 0, y: 0, width: q, height: 1)
        case .secondFourth: return CGRect(x: q, y: 0, width: q, height: 1)
        case .thirdFourth: return CGRect(x: 2 * q, y: 0, width: q, height: 1)
        case .lastFourth: return CGRect(x: 3 * q, y: 0, width: q, height: 1)
        case .firstThreeFourths: return CGRect(x: 0, y: 0, width: 3 * q, height: 1)
        case .lastThreeFourths: return CGRect(x: q, y: 0, width: 3 * q, height: 1)
        case .topLeftSixth: return CGRect(x: 0, y: 0, width: t, height: 0.5)
        case .topCenterSixth: return CGRect(x: t, y: 0, width: t, height: 0.5)
        case .topRightSixth: return CGRect(x: 2 * t, y: 0, width: t, height: 0.5)
        case .bottomLeftSixth: return CGRect(x: 0, y: 0.5, width: t, height: 0.5)
        case .bottomCenterSixth: return CGRect(x: t, y: 0.5, width: t, height: 0.5)
        case .bottomRightSixth: return CGRect(x: 2 * t, y: 0.5, width: t, height: 0.5)
        case .topLeftThird: return CGRect(x: 0, y: 0, width: 2 * t, height: 0.5)
        case .topRightThird: return CGRect(x: t, y: 0, width: 2 * t, height: 0.5)
        case .bottomLeftThird: return CGRect(x: 0, y: 0.5, width: 2 * t, height: 0.5)
        case .bottomRightThird: return CGRect(x: t, y: 0.5, width: 2 * t, height: 0.5)
        }
    }

    /// Pressing the same command again steps through sizes: ½ → ⅔ → ⅓ (H-A5.89 "cycle sizes").
    public var cycle: [WindowPlacement] {
        switch self {
        case .leftHalf: return [.leftHalf, .firstTwoThirds, .firstThird]
        case .rightHalf: return [.rightHalf, .lastTwoThirds, .lastThird]
        case .topHalf: return [.topHalf, .topLeftThird, .topLeftSixth]
        case .bottomHalf: return [.bottomHalf, .bottomLeftThird, .bottomLeftSixth]
        case .centerHalf: return [.centerHalf, .centerTwoThirds, .centerThird]
        default: return [self]
        }
    }

    public var group: String {
        switch self {
        case .maximize, .almostMaximize, .maximizeHeight, .center: return "Whole screen"
        case .leftHalf, .rightHalf, .topHalf, .bottomHalf, .centerHalf: return "Halves"
        case .firstThird, .centerThird, .lastThird, .firstTwoThirds, .centerTwoThirds, .lastTwoThirds: return "Thirds"
        case .topLeft, .topRight, .bottomLeft, .bottomRight: return "Quarters"
        case .firstFourth, .secondFourth, .thirdFourth, .lastFourth, .firstThreeFourths, .lastThreeFourths: return "Fourths"
        default: return "Sixths"
        }
    }
}

public enum Direction: String, Codable, CaseIterable, Sendable {
    case left, right, up, down
    public var label: String { rawValue.capitalized }
    public var glyph: String { self == .left ? "←" : self == .right ? "→" : self == .up ? "↑" : "↓" }
}

/// Which window a command acts on (H-A5.76, H-A4.15).
public enum WindowTarget: Codable, Hashable, Sendable {
    case front
    case underPointer
    /// A window of an app (or any app) whose title passes the test.
    case titled(TextMatch, app: AppRef?)
    /// The front app's n-th window (1 = front).
    case index(Int)
    public var label: String {
        switch self {
        case .front: return "the front window"
        case .underPointer: return "the window under the pointer"
        case .titled(let m, let a): return "the \(a?.name ?? "") window whose title \(m.label)".replacingOccurrences(of: "the  window", with: "the window")
        case .index(let n): return "window \(n) of the front app"
        }
    }
}

/// Exact moves and sizes (H-A5.78).
public struct ExactFrame: Codable, Hashable, Sendable {
    public enum Anchor: String, Codable, CaseIterable, Sendable {
        case topLeft, top, topRight, left, center, right, bottomLeft, bottom, bottomRight, keep
        public var label: String {
            switch self {
            case .keep: return "Where it is"
            case .center: return "Centre"
            default: return rawValue.replacingOccurrences(of: "([A-Z])", with: " $1", options: .regularExpression).capitalized
            }
        }
    }
    public enum Unit: String, Codable, CaseIterable, Sendable {
        case points, percentOfScreen, percentOfWindow
        public var label: String { self == .points ? "pt" : self == .percentOfScreen ? "% of screen" : "% of window" }
    }
    public var anchor: Anchor = .center
    public var offsetX: Double = 0
    public var offsetY: Double = 0
    public var offsetUnit: Unit = .points
    /// nil = keep the current width/height.
    public var width: Double?
    public var height: Double?
    public var sizeUnit: Unit = .points
    /// A side left blank fills from the window's new place to the screen edge it faces ("fill the rest").
    public var fillRest = false
    public var screen: ScreenChoice = .window
    public init() {}

    public var label: String {
        var parts: [String] = []
        if let w = width, let h = height { parts.append("\(Int(w))×\(Int(h)) \(sizeUnit.label)") }
        else if let w = width { parts.append("width \(Int(w)) \(sizeUnit.label)") }
        else if let h = height { parts.append("height \(Int(h)) \(sizeUnit.label)") }
        if anchor != .keep { parts.append(anchor.label.lowercased()) }
        if offsetX != 0 || offsetY != 0 { parts.append("offset \(Int(offsetX)), \(Int(offsetY)) \(offsetUnit.label)") }
        if fillRest, width == nil || height == nil { parts.append("filling the rest") }
        if screen != .window { parts.append(screen.label.lowercased()) }
        return parts.isEmpty ? "as it is" : parts.joined(separator: ", ")
    }
}

/// Which screen an exact frame is measured on (H-A5.78).
public enum ScreenChoice: String, Codable, CaseIterable, Sendable {
    case window, pointer, main
    public var label: String { self == .window ? "The window's screen" : self == .pointer ? "The pointer's screen" : "The main screen" }
}

public enum WindowStateChange: String, Codable, CaseIterable, Sendable {
    case minimize, unminimizeAll, zoom, close, closeOrQuit, hideApp, bringToFront, fullScreen, minimizeAllOfApp, zoomAllOfApp, gather, gatherMaximized
    public var label: String {
        switch self {
        case .minimize: return "Minimise"
        case .unminimizeAll: return "Bring back the app's minimised windows"
        case .zoom: return "Zoom (the green button)"
        case .close: return "Close"
        case .closeOrQuit: return "Close; quit the app if it was the last window"
        case .hideApp: return "Hide the app"
        case .bringToFront: return "Bring to the front"
        case .fullScreen: return "Full screen on/off"
        case .minimizeAllOfApp: return "Minimise all of the app's windows"
        case .zoomAllOfApp: return "Zoom all of the app's windows"
        case .gather: return "Gather all windows onto the pointer's screen"
        case .gatherMaximized: return "Gather all windows, filling the screen"
        }
    }
}

public enum DisplayMove: String, Codable, CaseIterable, Sendable {
    case next, previous
    public var label: String { self == .next ? "Next display" : "Previous display" }
}

public enum DisplayFit: String, Codable, CaseIterable, Sendable {
    case keepRelative, center, maximize
    public var label: String { self == .keepRelative ? "Same place and size" : self == .center ? "Centred" : "Filling it" }
}

public enum FocusMove: Codable, Hashable, Sendable {
    case nextOfApp, previousOfApp, nextVisible, previousVisible, direction(Direction), previousWindow
    public var label: String {
        switch self {
        case .nextOfApp: return "Next window of the app"
        case .previousOfApp: return "Previous window of the app"
        case .nextVisible: return "Next window on screen"
        case .previousVisible: return "Previous window on screen"
        case .direction(let d): return "Window to the \(d.rawValue)".replacingOccurrences(of: "to the up", with: "above").replacingOccurrences(of: "to the down", with: "below")
        case .previousWindow: return "The window used before"
        }
    }
}

/// Native macOS tiling commands from the Window menu (macOS 15+, H-A5.83).
public enum NativeTile: String, Codable, CaseIterable, Sendable {
    case left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight, fill, center, leftAndRight, rightAndLeft, returnToPrevious, fullScreenTileLeft, fullScreenTileRight
    public var label: String {
        switch self {
        case .leftAndRight: return "Left & right"
        case .rightAndLeft: return "Right & left"
        case .returnToPrevious: return "Return to previous size"
        case .fullScreenTileLeft: return "Full-screen tile left (Split View)"
        case .fullScreenTileRight: return "Full-screen tile right (Split View)"
        default: return rawValue.replacingOccurrences(of: "([A-Z])", with: " $1", options: .regularExpression).capitalized
        }
    }
    /// The Window menu path.
    public var menuPath: [String] {
        switch self {
        case .left: return ["Window", "Move & Resize", "Left"]
        case .right: return ["Window", "Move & Resize", "Right"]
        case .top: return ["Window", "Move & Resize", "Top"]
        case .bottom: return ["Window", "Move & Resize", "Bottom"]
        case .topLeft: return ["Window", "Move & Resize", "Top Left"]
        case .topRight: return ["Window", "Move & Resize", "Top Right"]
        case .bottomLeft: return ["Window", "Move & Resize", "Bottom Left"]
        case .bottomRight: return ["Window", "Move & Resize", "Bottom Right"]
        case .leftAndRight: return ["Window", "Move & Resize", "Left & Right"]
        case .rightAndLeft: return ["Window", "Move & Resize", "Right & Left"]
        case .returnToPrevious: return ["Window", "Move & Resize", "Return to Previous Size"]
        case .fill: return ["Window", "Fill"]
        case .center: return ["Window", "Center"]
        case .fullScreenTileLeft: return ["Window", "Full Screen Tile", "Left of Screen"]
        case .fullScreenTileRight: return ["Window", "Full Screen Tile", "Right of Screen"]
        }
    }
}

public enum Space: Codable, Hashable, Sendable {
    case left, right, number(Int)
    public var label: String {
        switch self {
        case .left: return "the desktop to the left"
        case .right: return "the desktop to the right"
        case .number(let n): return "Desktop \(n)"
        }
    }
}

/// Everything a window action can do (H-A5.71–H-A5.93, H-A5.122, H-A5.123).
public enum WindowCommand: Codable, Hashable, Sendable {
    case place(WindowPlacement)
    case display(DisplayMove, DisplayFit)
    case restore
    case state(WindowStateChange)
    case exact(ExactFrame)
    case grow(Bool)
    case nudge(Direction)
    case moveWithPointer(Switch)
    case resizeWithPointer(Switch)
    case saveLayout(String)
    case restoreLayout(UUID)
    case saveFrame(Int)
    case restoreFrame(Int)
    case tile
    case native(NativeTile)
    case focus(FocusMove)
    case remember(Int)
    case returnTo(Int)
    case toSpace(Space)
    case focusFollowsMouse(Switch)
    case stageManager(Switch)
    /// Keep a window on top: a floating live copy of it (H-A5.81).
    case keepOnTop(Switch)
    /// Move the window to a drawn snap area's frame (H-A5.91).
    case snapArea(UUID)

    public var summary: String {
        switch self {
        case .place(let p): return "Window: \(p.label.lowercased())"
        case .display(let d, let f): return "Window to the \(d.label.lowercased()), \(f.label.lowercased())"
        case .restore: return "Window back to its size before"
        case .state(let s): return "Window: \(s.label.lowercased())"
        case .exact(let e): return "Window: \(e.label)"
        case .grow(let g): return g ? "Window larger" : "Window smaller"
        case .nudge(let d): return "Move the window \(d.rawValue)"
        case .moveWithPointer(let s): return "Move windows with the pointer: \(s.label.lowercased())"
        case .resizeWithPointer(let s): return "Resize windows with the pointer: \(s.label.lowercased())"
        case .saveLayout(let n): return "Save the window layout “\(n)”"
        case .restoreLayout: return "Restore a window layout"
        case .saveFrame(let n): return "Remember the window's place (slot \(n))"
        case .restoreFrame(let n): return "Put the window back (slot \(n))"
        case .tile: return "Arrange the app's windows side by side"
        case .native(let t): return "macOS tiling: \(t.label.lowercased())"
        case .focus(let f): return "Go to: \(f.label.lowercased())"
        case .remember(let n): return "Remember this window (slot \(n))"
        case .returnTo(let n): return "Go back to the remembered window (slot \(n))"
        case .toSpace(let s): return "Move the window to \(s.label)"
        case .focusFollowsMouse(let s): return "Focus follows the pointer: \(s.label.lowercased())"
        case .stageManager(let s): return "Stage Manager: \(s.label.lowercased())"
        case .keepOnTop(let s): return "Keep the window on top: \(s.label.lowercased())"
        case .snapArea: return "Window to a snap area"
        }
    }

    /// Commands that change one window and so need one to act on.
    public var needsWindow: Bool {
        switch self {
        case .place, .display, .restore, .exact, .grow, .nudge, .saveFrame, .restoreFrame, .remember, .toSpace, .keepOnTop, .snapArea: return true
        case .state(let s): return ![.unminimizeAll, .hideApp, .gather, .gatherMaximized, .minimizeAllOfApp, .zoomAllOfApp].contains(s)
        default: return false
        }
    }
}

/// Window settings (H-A5.89, H-A5.90, H-A5.79, H-A5.93).
public struct WindowSettings: Codable, Hashable, Sendable {
    public var gap: Double = 0
    public var screenGap: Double = 0
    public var cycleSizes = true
    public var step: Double = 30
    /// Leave room on the left for Stage Manager's strip when it's on.
    public var respectStageManager = true
    public var stageStripWidth: Double = 180
    // Dragging
    public var snapByDragging = false
    public var snapMargin: Double = 5
    public var snapDelayMs = 0
    public var snapPreview = true
    public var restoreSizeWhenDraggedAway = true
    public var snapMenu = false
    public var snapToWindows = true
    public var snapToWindowsDistance: Double = 12
    public var snapAreas: [SnapArea] = []
    // Pointer
    public var moveMods: Mods = Mods.bits(.control, .either).union(.bits(.option, .either))
    public var resizeMods: Mods = Mods.bits(.control, .either).union(.bits(.option, .either)).union(.bits(.shift, .either))
    public var pointerModsOn = false
    public var pointerThreshold: Double = 3
    public var focusFollowsMouse = false
    public var focusDelayMs = 150
    public var hudWhenCantAct = true
    public init() {}
}

/// A user-drawn drop zone: dropping a window there gives it a frame (H-A5.91).
public struct SnapArea: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    /// Where the pointer must be, as fractions of the screen.
    public var zone: CGRect
    /// Where the window goes, as fractions of the screen.
    public var target: CGRect
    /// Only while these are held (empty = always).
    public var mods = Mods()
    public var scope = AppScope()
    /// A hotkey to run when a window is dropped here (an empty target frame = only run it).
    public var runItem: UUID?
    public init(name: String, zone: CGRect, target: CGRect) { self.name = name; self.zone = zone; self.target = target }
}

/// A saved arrangement of windows (H-A5.80).
public struct WindowLayout: Codable, Hashable, Identifiable, Sendable {
    public struct Entry: Codable, Hashable, Sendable {
        public var app: AppRef
        public var title: String
        public var frame: CGRect
        public init(app: AppRef, title: String, frame: CGRect) { self.app = app; self.title = title; self.frame = frame }
    }
    public var id = UUID()
    public var name: String
    public var windows: [Entry] = []
    /// Opens apps that aren't running.
    public var launchApps = true
    /// A workspace: apps not in the layout are hidden when it's restored.
    public var hideOthers = false
    public init(name: String) { self.name = name }
}

// MARK: - Geometry

public enum WindowMath {
    /// The frame for a placement, inside the screen's visible area with gaps (H-A5.72, H-A5.89).
    public static func frame(_ p: WindowPlacement, window: CGRect, screen: CGRect, gap: Double = 0, screenGap: Double = 0) -> CGRect {
        let area = screen.insetBy(dx: screenGap, dy: screenGap)
        switch p {
        case .center:
            let w = min(window.width, area.width), h = min(window.height, area.height)
            return CGRect(x: (area.midX - w / 2).rounded(), y: (area.midY - h / 2).rounded(), width: w, height: h)
        case .maximizeHeight:
            return CGRect(x: window.minX, y: area.minY, width: min(window.width, area.width), height: area.height)
        default:
            let u = p.unit!
            var r = CGRect(x: area.minX + u.minX * area.width, y: area.minY + u.minY * area.height, width: u.width * area.width, height: u.height * area.height)
            // Half the gap on inner edges, none on the screen edges (screenGap covers those).
            let g = gap / 2
            if u.minX > 0.001 { r.origin.x += g; r.size.width -= g }
            if u.maxX < 0.999 { r.size.width -= g }
            if u.minY > 0.001 { r.origin.y += g; r.size.height -= g }
            if u.maxY < 0.999 { r.size.height -= g }
            return r.integral
        }
    }

    /// The next size when the same command is pressed again and the window is already at the current one.
    public static func cycled(_ p: WindowPlacement, window: CGRect, screen: CGRect, gap: Double = 0, screenGap: Double = 0) -> WindowPlacement {
        let steps = p.cycle
        guard steps.count > 1 else { return p }
        for (i, s) in steps.enumerated() where close(frame(s, window: window, screen: screen, gap: gap, screenGap: screenGap), window) {
            return steps[(i + 1) % steps.count]
        }
        return p
    }

    public static func close(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 3) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }

    /// The screen a window is mostly on (by overlap; the nearest if none).
    public static func screenIndex(of window: CGRect, screens: [CGRect]) -> Int {
        guard !screens.isEmpty else { return 0 }
        let areas = screens.map { $0.intersection(window).isNull ? 0 : $0.intersection(window).width * $0.intersection(window).height }
        if let best = areas.indices.max(by: { areas[$0] < areas[$1] }), areas[best] > 0 { return best }
        return screens.indices.min { dist(screens[$0], window) < dist(screens[$1], window) }!
    }
    static func dist(_ a: CGRect, _ b: CGRect) -> CGFloat { hypot(a.midX - b.midX, a.midY - b.midY) }

    /// Moves a window to another screen, keeping its relative place, centred or filling it (H-A5.74).
    public static func toScreen(_ window: CGRect, from: CGRect, to: CGRect, fit: DisplayFit) -> CGRect {
        switch fit {
        case .maximize: return to
        case .center:
            let w = min(window.width, to.width), h = min(window.height, to.height)
            return CGRect(x: (to.midX - w / 2).rounded(), y: (to.midY - h / 2).rounded(), width: w, height: h)
        case .keepRelative:
            let w = min(window.width * to.width / max(from.width, 1), to.width), h = min(window.height * to.height / max(from.height, 1), to.height)
            let x = to.minX + (window.minX - from.minX) / max(from.width, 1) * to.width
            let y = to.minY + (window.minY - from.minY) / max(from.height, 1) * to.height
            return CGRect(x: min(max(x, to.minX), to.maxX - w), y: min(max(y, to.minY), to.maxY - h), width: w, height: h).integral
        }
    }

    /// Exact move and size (H-A5.78).
    public static func exact(_ e: ExactFrame, window: CGRect, screen: CGRect) -> CGRect {
        func size(_ v: Double?, _ current: CGFloat, _ screenSide: CGFloat) -> CGFloat {
            guard let v else { return current }
            switch e.sizeUnit {
            case .points: return CGFloat(v)
            case .percentOfScreen: return screenSide * CGFloat(v) / 100
            case .percentOfWindow: return current * CGFloat(v) / 100
            }
        }
        let w = min(size(e.width, window.width, screen.width), screen.width), h = min(size(e.height, window.height, screen.height), screen.height)
        var x: CGFloat, y: CGFloat
        switch e.anchor {
        case .keep: x = window.minX; y = window.minY
        case .topLeft: x = screen.minX; y = screen.minY
        case .top: x = screen.midX - w / 2; y = screen.minY
        case .topRight: x = screen.maxX - w; y = screen.minY
        case .left: x = screen.minX; y = screen.midY - h / 2
        case .center: x = screen.midX - w / 2; y = screen.midY - h / 2
        case .right: x = screen.maxX - w; y = screen.midY - h / 2
        case .bottomLeft: x = screen.minX; y = screen.maxY - h
        case .bottom: x = screen.midX - w / 2; y = screen.maxY - h
        case .bottomRight: x = screen.maxX - w; y = screen.maxY - h
        }
        func off(_ v: Double, _ screenSide: CGFloat, _ winSide: CGFloat) -> CGFloat {
            switch e.offsetUnit {
            case .points: return CGFloat(v)
            case .percentOfScreen: return screenSide * CGFloat(v) / 100
            case .percentOfWindow: return winSide * CGFloat(v) / 100
            }
        }
        x += off(e.offsetX, screen.width, w); y += off(e.offsetY, screen.height, h)
        var fw = w, fh = h
        if e.fillRest {
            // Blank sides reach the far screen edge (the right or bottom one, or the left or top for right/bottom anchors).
            let fromRight = [.topRight, .right, .bottomRight].contains(e.anchor), fromBottom = [.bottomLeft, .bottom, .bottomRight].contains(e.anchor)
            if e.width == nil { if fromRight { fw = x + w - screen.minX; x = screen.minX } else { fw = screen.maxX - x } }
            if e.height == nil { if fromBottom { fh = y + h - screen.minY; y = screen.minY } else { fh = screen.maxY - y } }
        }
        return CGRect(x: x, y: y, width: fw, height: fh).integral
    }

    /// Larger or smaller by a step on every side, kept on screen (H-A5.78).
    public static func grow(_ window: CGRect, by step: Double, screen: CGRect) -> CGRect {
        let r = window.insetBy(dx: -CGFloat(step), dy: -CGFloat(step))
        guard r.width >= 120, r.height >= 80 else { return window }
        return r.intersection(screen).isNull ? window : r.intersection(screen).integral
    }

    public static func nudge(_ window: CGRect, _ d: Direction, by step: Double, screen: CGRect) -> CGRect {
        var r = window
        switch d {
        case .left: r.origin.x = max(screen.minX, r.minX - CGFloat(step))
        case .right: r.origin.x = min(screen.maxX - r.width, r.minX + CGFloat(step))
        case .up: r.origin.y = max(screen.minY, r.minY - CGFloat(step))
        case .down: r.origin.y = min(screen.maxY - r.height, r.minY + CGFloat(step))
        }
        return r
    }

    /// The nearest window in a direction, by its centre (H-A5.87).
    public static func neighbour(of window: CGRect, among others: [CGRect], _ d: Direction) -> Int? {
        let c = CGPoint(x: window.midX, y: window.midY)
        var best: (Int, CGFloat)?
        for (i, o) in others.enumerated() {
            let dx = o.midX - c.x, dy = o.midY - c.y
            let inDirection: Bool
            switch d {
            case .left: inDirection = dx < -1 && abs(dy) <= abs(dx) * 2
            case .right: inDirection = dx > 1 && abs(dy) <= abs(dx) * 2
            case .up: inDirection = dy < -1 && abs(dx) <= abs(dy) * 2
            case .down: inDirection = dy > 1 && abs(dx) <= abs(dy) * 2
            }
            guard inDirection else { continue }
            // Straight ahead counts more than off to the side.
            let along = d == .left || d == .right ? abs(dx) : abs(dy), across = d == .left || d == .right ? abs(dy) : abs(dx)
            let score = along + across * 2
            if best == nil || score < best!.1 { best = (i, score) }
        }
        return best?.0
    }

    /// Frames for n windows side by side: columns up to 3, then a grid (H-A5.82).
    public static func tile(_ n: Int, screen: CGRect, gap: Double = 0) -> [CGRect] {
        guard n > 0 else { return [] }
        let cols = n <= 3 ? n : Int(ceil(sqrt(Double(n))))
        let rows = Int(ceil(Double(n) / Double(cols)))
        let g = CGFloat(gap)
        let w = (screen.width - g * CGFloat(cols - 1)) / CGFloat(cols), h = (screen.height - g * CGFloat(rows - 1)) / CGFloat(rows)
        return (0..<n).map { i in
            let r = i / cols, c = i % cols
            // The last row's windows share its full width.
            let inRow = r == rows - 1 ? n - r * cols : cols
            let rw = (screen.width - g * CGFloat(inRow - 1)) / CGFloat(inRow)
            let cw = r == rows - 1 ? rw : w
            return CGRect(x: screen.minX + CGFloat(c) * (cw + g), y: screen.minY + CGFloat(r) * (h + g), width: cw, height: h).integral
        }
    }

    /// Edges within `distance` of another window's edges line up with them (H-A5.92).
    public static func snapToWindows(_ frame: CGRect, others: [CGRect], distance: Double) -> CGRect {
        var r = frame
        let d = CGFloat(distance)
        var bestX: CGFloat?, bestY: CGFloat?
        for o in others {
            // Touching within the distance counts, so a window dropped under another also lines up with its sides.
            let overlapV = r.maxY > o.minY - d && r.minY < o.maxY + d, overlapH = r.maxX > o.minX - d && r.minX < o.maxX + d
            if overlapV {
                for (mine, theirs) in [(r.minX, o.maxX), (r.maxX, o.minX), (r.minX, o.minX), (r.maxX, o.maxX)] where abs(mine - theirs) <= d {
                    if bestX == nil || abs(theirs - mine) < abs(bestX!) { bestX = theirs - mine }
                }
            }
            if overlapH {
                for (mine, theirs) in [(r.minY, o.maxY), (r.maxY, o.minY), (r.minY, o.minY), (r.maxY, o.maxY)] where abs(mine - theirs) <= d {
                    if bestY == nil || abs(theirs - mine) < abs(bestY!) { bestY = theirs - mine }
                }
            }
        }
        if let x = bestX { r.origin.x += x }
        if let y = bestY { r.origin.y += y }
        return r
    }

    /// Room for Stage Manager's strip on the left when it's on.
    public static func usable(_ visible: CGRect, stageManager: Bool, strip: Double) -> CGRect {
        guard stageManager else { return visible }
        var r = visible
        r.origin.x += CGFloat(strip); r.size.width -= CGFloat(strip)
        return r
    }
}

/// Where a dragged window snaps, from the pointer's place on its screen (H-A5.90, H-A4.90).
public enum SnapZones {
    public static func placement(at p: CGPoint, screen s: CGRect, margin: Double = 5) -> WindowPlacement? {
        let m = CGFloat(margin), corner: CGFloat = 60
        let left = p.x <= s.minX + m, right = p.x >= s.maxX - m - 1, top = p.y <= s.minY + m, bottom = p.y >= s.maxY - m - 1
        let nearTop = p.y <= s.minY + corner, nearBottom = p.y >= s.maxY - corner, nearLeft = p.x <= s.minX + corner, nearRight = p.x >= s.maxX - corner
        if left { return nearTop ? .topLeft : nearBottom ? .bottomLeft : .leftHalf }
        if right { return nearTop ? .topRight : nearBottom ? .bottomRight : .rightHalf }
        if top { return nearLeft ? .topLeft : nearRight ? .topRight : .maximize }
        if bottom {
            // Along the bottom edge: thirds.
            let x = (p.x - s.minX) / s.width
            return nearLeft ? .bottomLeft : nearRight ? .bottomRight : x < 1.0 / 3 ? .firstThird : x < 2.0 / 3 ? .centerThird : .lastThird
        }
        return nil
    }

    /// A user-drawn area under the pointer, checked before the edges (H-A5.91).
    public static func area(at p: CGPoint, screen s: CGRect, areas: [SnapArea], held: Mods, app: RunningApp?) -> SnapArea? {
        let u = CGPoint(x: (p.x - s.minX) / s.width, y: (p.y - s.minY) / s.height)
        return areas.first { a in
            a.zone.contains(u) && a.scope.allows(app) && (a.mods.isEmpty || held.kinds == a.mods.kinds)
        }
    }

    public static func frame(_ a: SnapArea, screen s: CGRect) -> CGRect {
        CGRect(x: s.minX + a.target.minX * s.width, y: s.minY + a.target.minY * s.height, width: a.target.width * s.width, height: a.target.height * s.height).integral
    }
}

/// The layout strip shown at the top of the screen while dragging, when snap menus are on (H-A4.90, H-A5.92).
public enum SnapMenu {
    public static let placements: [WindowPlacement] = [.leftHalf, .rightHalf, .maximize, .firstThird, .centerThird, .lastThird,
                                                       .firstTwoThirds, .lastTwoThirds, .topLeft, .topRight, .bottomLeft, .bottomRight]
    public static let tileSize = CGSize(width: 44, height: 30)
    public static let spacing: CGFloat = 6

    /// The strip's tiles on a screen, centred near the top.
    public static func tiles(_ s: CGRect) -> [(WindowPlacement, CGRect)] {
        let total = CGFloat(placements.count) * tileSize.width + CGFloat(placements.count - 1) * spacing
        let x0 = s.midX - total / 2, y = s.minY + 12
        return placements.enumerated().map { i, p in (p, CGRect(x: x0 + CGFloat(i) * (tileSize.width + spacing), y: y, width: tileSize.width, height: tileSize.height)) }
    }
    /// The strip shows while the pointer is in the top band of the screen.
    public static func isNear(_ p: CGPoint, _ s: CGRect) -> Bool { p.y <= s.minY + 70 && p.y > s.minY + 6 }
    public static func placement(at p: CGPoint, _ s: CGRect) -> WindowPlacement? {
        tiles(s).first { $0.1.insetBy(dx: -3, dy: -6).contains(p) }?.0
    }
}

/// Reads Rectangle's exported settings: its shortcuts become hotkeys with our window actions (H-A5.89 "presets
/// imported from other window managers"). The file is a JSON object with a "shortcuts" map of action name →
/// key code and modifier flags (format seen in exported files; treat as a hypothesis until tried on real exports).
public enum RectangleImport {
    static let names: [String: WindowCommand] = [
        "leftHalf": .place(.leftHalf), "rightHalf": .place(.rightHalf), "topHalf": .place(.topHalf), "bottomHalf": .place(.bottomHalf),
        "centerHalf": .place(.centerHalf), "maximize": .place(.maximize), "almostMaximize": .place(.almostMaximize),
        "maximizeHeight": .place(.maximizeHeight), "center": .place(.center), "restore": .restore,
        "topLeft": .place(.topLeft), "topRight": .place(.topRight), "bottomLeft": .place(.bottomLeft), "bottomRight": .place(.bottomRight),
        "firstThird": .place(.firstThird), "centerThird": .place(.centerThird), "lastThird": .place(.lastThird),
        "firstTwoThirds": .place(.firstTwoThirds), "lastTwoThirds": .place(.lastTwoThirds), "centerTwoThirds": .place(.centerTwoThirds),
        "firstFourth": .place(.firstFourth), "secondFourth": .place(.secondFourth), "thirdFourth": .place(.thirdFourth), "lastFourth": .place(.lastFourth),
        "firstThreeFourths": .place(.firstThreeFourths), "lastThreeFourths": .place(.lastThreeFourths),
        "topLeftSixth": .place(.topLeftSixth), "topCenterSixth": .place(.topCenterSixth), "topRightSixth": .place(.topRightSixth),
        "bottomLeftSixth": .place(.bottomLeftSixth), "bottomCenterSixth": .place(.bottomCenterSixth), "bottomRightSixth": .place(.bottomRightSixth),
        "nextDisplay": .display(.next, .keepRelative), "previousDisplay": .display(.previous, .keepRelative),
        "larger": .grow(true), "smaller": .grow(false),
        "moveLeft": .nudge(.left), "moveRight": .nudge(.right), "moveUp": .nudge(.up), "moveDown": .nudge(.down),
    ]

    /// (action name, command, shortcut) for each shortcut the file sets that we know.
    public static func shortcuts(_ data: Data) -> [(String, WindowCommand, Combo)]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sc = root["shortcuts"] as? [String: Any] else { return nil }
        var out: [(String, WindowCommand, Combo)] = []
        for (name, v) in sc.sorted(by: { $0.key < $1.key }) {
            guard let cmd = names[name], let d = v as? [String: Any], let code = d["keyCode"] as? Int, let flags = d["modifierFlags"] as? Int, code >= 0 else { continue }
            var kinds = Set<ModKind>()
            // NSEvent modifier flag bits: shift 1<<17, control 1<<18, option 1<<19, command 1<<20.
            if flags & (1 << 17) != 0 { kinds.insert(.shift) }
            if flags & (1 << 18) != 0 { kinds.insert(.control) }
            if flags & (1 << 19) != 0 { kinds.insert(.option) }
            if flags & (1 << 20) != 0 { kinds.insert(.command) }
            out.append((name, cmd, Combo(code: UInt16(code), kinds)))
        }
        return out
    }
}
