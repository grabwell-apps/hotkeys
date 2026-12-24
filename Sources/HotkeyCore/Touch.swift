import Foundation
import CoreGraphics

// MARK: - Trackpad and Magic Mouse gestures (M12)
//
// The app reads finger positions from trackpads and the Magic Mouse and hands them over as frames; everything below
// is plain logic, so it can be tested with made-up frames. Positions are fractions of the surface, 0…1 from the top
// left, so "up" means towards the far edge of the trackpad, as on screen.

public enum TouchDeviceKind: String, Codable, CaseIterable, Sendable {
    case builtIn, magicTrackpad, magicMouse, other
    public var label: String {
        switch self {
        case .builtIn: return "Built-in trackpad"
        case .magicTrackpad: return "Magic Trackpad"
        case .magicMouse: return "Magic Mouse"
        case .other: return "Other trackpad"
        }
    }
    public var isTrackpad: Bool { self != .magicMouse }
}

/// Which surfaces a gesture works on (H-A6.40).
public enum TouchDeviceFilter: String, Codable, CaseIterable, Sendable {
    case allTrackpads, builtIn, magicTrackpad, otherTrackpad, magicMouse, any
    public var label: String {
        switch self {
        case .allTrackpads: return "All trackpads"
        case .builtIn: return "Built-in trackpad"
        case .magicTrackpad: return "Magic Trackpad"
        case .otherTrackpad: return "Other trackpads"
        case .magicMouse: return "Magic Mouse"
        case .any: return "Trackpads and Magic Mouse"
        }
    }
    public func allows(_ k: TouchDeviceKind) -> Bool {
        switch self {
        case .allTrackpads: return k.isTrackpad
        case .builtIn: return k == .builtIn
        case .magicTrackpad: return k == .magicTrackpad
        case .otherTrackpad: return k == .other
        case .magicMouse: return k == .magicMouse
        case .any: return true
        }
    }
}

public struct Touch: Equatable, Sendable {
    public var id: Int
    public var x: Double
    public var y: Double
    /// Contact size as the device reports it (used to tell palms from fingers).
    public var size: Double
    /// How hard the finger presses, as the device reports it (used for "one finger harder").
    public var pressure: Double
    public init(id: Int, x: Double, y: Double, size: Double = 8, pressure: Double = 1) {
        self.id = id; self.x = x; self.y = y; self.size = size; self.pressure = pressure
    }
    public var point: CGPoint { CGPoint(x: x, y: y) }
}

/// Every finger on one surface at one moment.
public struct TouchFrame: Equatable, Sendable {
    public var device: Int
    public var kind: TouchDeviceKind
    public var time: TimeInterval
    public var touches: [Touch]
    public init(device: Int = 0, kind: TouchDeviceKind = .builtIn, time: TimeInterval, touches: [Touch]) {
        self.device = device; self.kind = kind; self.time = time; self.touches = touches
    }
}

public enum TouchSpot: String, Codable, CaseIterable, Sendable {
    case topLeft, topMiddle, topRight, leftMiddle, rightMiddle, bottomLeft, bottomMiddle, bottomRight
    public var label: String {
        switch self {
        case .topLeft: return "top left"
        case .topMiddle: return "top middle"
        case .topRight: return "top right"
        case .leftMiddle: return "left side middle"
        case .rightMiddle: return "right side middle"
        case .bottomLeft: return "bottom left"
        case .bottomMiddle: return "bottom middle"
        case .bottomRight: return "bottom right"
        }
    }
    /// The spot a point is in; `band` is how far in from the edges counts.
    public static func at(_ p: CGPoint, band: Double) -> TouchSpot? {
        let l = p.x <= band, r = p.x >= 1 - band, t = p.y <= band, b = p.y >= 1 - band
        switch (l, r, t, b) {
        case (true, _, true, _): return .topLeft
        case (_, true, true, _): return .topRight
        case (true, _, _, true): return .bottomLeft
        case (_, true, _, true): return .bottomRight
        case (_, _, true, _): return .topMiddle
        case (_, _, _, true): return .bottomMiddle
        case (true, _, _, _): return .leftMiddle
        case (_, true, _, _): return .rightMiddle
        default: return nil
        }
    }
    public var corner: ScreenCorner? {
        switch self {
        case .topLeft: return .topLeft
        case .topRight: return .topRight
        case .bottomLeft: return .bottomLeft
        case .bottomRight: return .bottomRight
        default: return nil
        }
    }
    public var onRight: Bool { self == .topRight || self == .rightMiddle || self == .bottomRight }
}

public enum TouchEdge: String, Codable, CaseIterable, Sendable {
    case left, right, top, bottom
    public var label: String { rawValue }
    public static func at(_ p: CGPoint, band: Double) -> TouchEdge? {
        let dl = p.x, dr = 1 - p.x, dt = p.y, db = 1 - p.y
        let m = min(dl, dr, dt, db)
        guard m <= band else { return nil }
        return m == dl ? .left : m == dr ? .right : m == dt ? .top : .bottom
    }
    /// Moving away from this edge.
    public var inward: Direction4 { self == .left ? .right : self == .right ? .left : self == .top ? .down : .up }
    public var vertical: Bool { self == .left || self == .right }
    public func along(_ d: Direction4) -> Bool { vertical ? (d == .up || d == .down) : (d == .left || d == .right) }
}

public enum TouchSide: String, Codable, CaseIterable, Sendable {
    case left, middle, right
    public var label: String { rawValue }
}

/// What the fingers do (H-A6.41–H-A6.62).
public enum TouchGesture: Codable, Hashable, Sendable {
    /// Fingers 1–5; 11 = the whole hand (six or more).
    case tap(Int)
    case doubleTap(Int)
    case tapAt(TouchSpot)
    /// Fingers rest, another finger taps beside them.
    case tipTap(resting: Int, side: TouchSide)
    /// Two fingers on: one rests, the other swipes.
    case tipSwipe(Direction4)
    case swipe(Int, Direction4)
    /// Two fingers swipe in from an edge.
    case edgeSwipeIn(TouchEdge)
    /// One or two fingers swipe along an edge.
    case edgeSwipe(TouchEdge, fingers: Int, Direction4)
    case click(Int)
    case clickHarder(Int, TouchSide)
    case forceClick(Int)
    case forceClickHarder(Int, TouchSide)
    case cornerClick(ScreenCorner, force: Bool)
    /// Three fingers click and swipe.
    case clickSwipe(Direction4)
    /// 2 = two fingers; 3–5 = thumb and 2–4 fingers.
    case pinch(Int, inward: Bool)
    case rotate(clockwise: Bool)
    case circle(clockwise: Bool)
    /// One finger starts in a corner and draws a triangle back to it.
    case triangle(ScreenCorner)
    case touchStart(Int)
    case longTouch(Int)
    /// The last finger lifts after a touch with this many fingers; 0 = any number.
    case release(Int)
    /// Taps by finger count in turn, e.g. 2, 3, 2.
    case tapSequence([Int])
    /// A shape drawn with 3–5 fingers, as letters U D L R (like M9's drawn mouse gestures).
    case drawing(Int, String)
    // Continuous: fire again at every step while the fingers move (H-A6.48, H-A6.56).
    case edgeSlide(TouchEdge, fingers: Int, Direction4)
    case fluidSwipe(Int, Direction4)
    case fluidPinch(inward: Bool)
    case fluidRotate(clockwise: Bool)

    static func fingers(_ n: Int) -> String {
        n >= 6 ? "Whole-hand" : "\(n)-finger"
    }

    public var label: String {
        let f = TouchGesture.fingers
        switch self {
        case .tap(let n): return "\(f(n)) tap"
        case .doubleTap(let n): return "\(f(n)) double tap"
        case .tapAt(let s): return "1-finger tap \(s.label)"
        case .tipTap(let r, let s): return "TipTap \(s.label) (\(r) resting)"
        case .tipSwipe(let d): return "TipSwipe \(d.glyph)"
        case .swipe(let n, let d): return "\(f(n)) swipe \(d.glyph)"
        case .edgeSwipeIn(let e): return "2-finger swipe in from the \(e.label) edge"
        case .edgeSwipe(let e, let n, let d): return "\(f(n)) swipe \(d.glyph) on the \(e.label) edge"
        case .click(let n): return "\(f(n)) click"
        case .clickHarder(let n, let s): return "\(f(n)) click, \(s.label) finger harder"
        case .forceClick(let n): return "\(f(n)) force click"
        case .forceClickHarder(let n, let s): return "\(f(n)) force click, \(s.label) finger harder"
        case .cornerClick(let c, let force): return (force ? "Force click " : "Click ") + c.label.lowercased().replacingOccurrences(of: " corner", with: "") + " corner"
        case .clickSwipe(let d): return "3-finger click and swipe \(d.glyph)"
        case .pinch(let n, let inward): return (n <= 2 ? "Pinch" : "Thumb + \(n - 1) fingers") + (inward ? " in" : " out")
        case .rotate(let cw): return "Rotate " + (cw ? "right" : "left")
        case .circle(let cw): return "1-finger circle " + (cw ? "clockwise" : "anticlockwise")
        case .triangle(let c): return "Triangle from the " + c.label.lowercased()
        case .touchStart(let n): return "\(f(n)) touch"
        case .longTouch(let n): return "\(f(n)) long touch"
        case .release(let n): return n == 0 ? "All fingers lifted" : "Lifted after a \(f(n).lowercased()) touch"
        case .tapSequence(let s): return "Taps " + s.map(String.init).joined(separator: " · ")
        case .drawing(let n, let p): return "\(f(n)) drawing " + GestureRecognizer.arrows(p)
        case .edgeSlide(let e, let n, let d): return "\(f(n)) slide \(d.glyph) along the \(e.label) edge"
        case .fluidSwipe(let n, let d): return "\(f(n)) continuous swipe \(d.glyph)"
        case .fluidPinch(let inward): return "Continuous pinch " + (inward ? "in" : "out")
        case .fluidRotate(let cw): return "Continuous rotate " + (cw ? "right" : "left")
        }
    }

    public var isContinuous: Bool {
        switch self {
        case .edgeSlide, .fluidSwipe, .fluidPinch, .fluidRotate: return true
        default: return false
        }
    }
    /// A plain click the app can hold back (force clicks come after the click has gone through).
    public var isClick: Bool {
        switch self {
        case .click, .clickHarder: return true
        case .cornerClick(_, let force): return !force
        default: return false
        }
    }
    public var isForce: Bool {
        switch self {
        case .forceClick, .forceClickHarder: return true
        case .cornerClick(_, let force): return force
        default: return false
        }
    }
    /// The finger count for taps, so a single tap can wait for a double tap.
    public var tapFingers: Int? {
        switch self {
        case .tap(let n): return n
        case .tapAt: return 1
        default: return nil
        }
    }
    /// Whether a trigger's gesture matches what was recognised. Tap sequences match the end of the taps so far.
    public func matches(_ seen: TouchGesture) -> Bool {
        if case .tapSequence(let want) = self, case .tapSequence(let got) = seen {
            return want.count >= 2 && got.count >= want.count && Array(got.suffix(want.count)) == want
        }
        if case .drawing(let n, let p) = self, case .drawing(let m, let q) = seen {
            return n == m && GestureRecognizer.normalise(p) == q
        }
        return self == seen
    }
}

/// A gesture as a trigger (H-A6.40).
public struct TouchTrigger: Codable, Hashable, Sendable {
    public var gesture: TouchGesture
    public var device: TouchDeviceFilter = .allTrackpads
    /// Modifier keys held during the gesture.
    public var mods = Mods()
    /// A tap on the trackpad when it fires (Force Touch trackpads, H-A5.183).
    public var haptic = false
    /// Clicks: let the click through as well.
    public var passThrough = false
    public init(_ g: TouchGesture, device: TouchDeviceFilter = .allTrackpads) { gesture = g; self.device = device }
    public var display: String {
        (mods.isEmpty ? "" : mods.glyphs()) + gesture.label + (device == .allTrackpads ? "" : " (\(device.label))")
    }
}

/// How gestures are recognised (H-A4.31, H-A6.64, H-A6.65, H-A6.67).
public struct TrackpadSettings: Codable, Hashable, Sendable {
    public var enabled = true
    public var useBuiltIn = true
    public var useMagicTrackpad = true
    public var useMagicMouse = true
    /// Ignore the built-in trackpad while another trackpad is connected.
    public var ignoreBuiltInWithExternal = false
    /// Touches that start this close to an edge are ignored (fraction of the surface).
    public var ignoredBorder = 0.0
    public var ignorePalms = true
    /// Contacts larger than this are palms (the device's own unit; Live View shows sizes).
    public var palmSize = 20.0
    /// Ignore a touch that starts at the bottom edge while other fingers are on (a resting thumb).
    public var ignoreThumbs = false
    /// Contacts smaller than this are ignored.
    public var minTouchSize = 0.0
    /// A finger counts once it has touched this long.
    public var touchDelayMs = 0
    /// A lifted finger still counts for this long (smooths flickering contacts).
    public var releaseDelayMs = 0
    public var tapMaxMs = 250
    /// How far fingers may move in a tap.
    public var tapMaxMove = 0.04
    public var doubleTapMs = 350
    public var swipeDistance = 0.15
    /// A swipe must cover the distance within this time.
    public var swipeMaxMs = 700
    /// How far in from the sides edge swipes and slides start.
    public var edgeBand = 0.1
    /// How far in from the sides corner and side taps count.
    public var spotBand = 0.25
    public var longTouchMs = 600
    /// Spread grows or shrinks by this factor for a pinch.
    public var pinchRatio = 1.5
    public var rotateDegrees = 30.0
    /// Continuous gestures fire every this much movement.
    public var fluidStep = 0.05
    public var rotateStep = 10.0
    /// Fingers count as resting (for TipTaps) after this long without moving.
    public var restMs = 150
    /// "One finger harder": that finger presses this many times harder than the next.
    public var harderRatio = 1.3
    public var sequenceGapMs = 500
    public var drawSegment = 0.08
    /// Gestures pause for this long after a key is typed; 0 = off. Touching the middle of the trackpad ends the pause.
    public var typingGuardMs = 0
    public var relaunchAfterWake = true
    public var keepHistory = true
    // Magic Mouse (H-A6.67).
    public var magicMouseTapToClick = false
    public var magicMouseTwoFingerRightClick = false
    public var magicMouseRightSideRightClick = false
    public init() {}

    public func uses(_ k: TouchDeviceKind) -> Bool {
        switch k {
        case .builtIn: return useBuiltIn
        case .magicTrackpad, .other: return useMagicTrackpad
        case .magicMouse: return useMagicMouse
        }
    }
    public var magicMouseClicks: Bool { magicMouseTapToClick || magicMouseTwoFingerRightClick || magicMouseRightSideRightClick }
}

/// One recognised moment: the alternatives, most particular first. The first one with a live hotkey fires.
public struct TouchEvent: Equatable, Sendable {
    public var choices: [TouchGesture]
    public var device: TouchDeviceKind
    /// Continuous gestures: where along the movement (0–100 for edge slides, steps so far otherwise).
    public var value: Double?
    public var time: TimeInterval
    public init(_ choices: [TouchGesture], device: TouchDeviceKind, value: Double? = nil, time: TimeInterval) {
        self.choices = choices; self.device = device; self.value = value; self.time = time
    }
    public var label: String { choices.first?.label ?? "" }
}

/// Which finger counts wait until the fingers lift before swiping, because a drawing or shape could still follow.
public struct TouchWants: Equatable, Sendable {
    public var drawings: Set<Int> = []
    public var shapes = false
    public init() {}
    func defers(_ n: Int) -> Bool { drawings.contains(n) || (n == 1 && shapes) }
}

/// The fingers on the trackpad now, for "fingers on the trackpad" conditions (H-A4.30).
public struct RestingFingers: Equatable, Sendable {
    public var points: [CGPoint] = []
    public var palm = false
    public var device: TouchDeviceKind?
    public init(points: [CGPoint] = [], palm: Bool = false, device: TouchDeviceKind? = nil) {
        self.points = points; self.palm = palm; self.device = device
    }
    public var count: Int { points.count }
}

/// "Fingers rest on the trackpad" (H-A4.30): keys can mean something else while they do.
public struct FingerTest: Codable, Hashable, Sendable {
    public enum Region: String, Codable, CaseIterable, Sendable {
        case anywhere, leftHalf, rightHalf, topHalf, bottomHalf, topLeft, topRight, bottomLeft, bottomRight
        public var label: String {
            switch self {
            case .anywhere: return "anywhere"
            case .leftHalf: return "on the left half"
            case .rightHalf: return "on the right half"
            case .topHalf: return "on the top half"
            case .bottomHalf: return "on the bottom half"
            case .topLeft: return "on the top-left quarter"
            case .topRight: return "on the top-right quarter"
            case .bottomLeft: return "on the bottom-left quarter"
            case .bottomRight: return "on the bottom-right quarter"
            }
        }
        public func contains(_ p: CGPoint) -> Bool {
            switch self {
            case .anywhere: return true
            case .leftHalf: return p.x < 0.5
            case .rightHalf: return p.x >= 0.5
            case .topHalf: return p.y < 0.5
            case .bottomHalf: return p.y >= 0.5
            case .topLeft: return p.x < 0.5 && p.y < 0.5
            case .topRight: return p.x >= 0.5 && p.y < 0.5
            case .bottomLeft: return p.x < 0.5 && p.y >= 0.5
            case .bottomRight: return p.x >= 0.5 && p.y >= 0.5
            }
        }
    }
    public var count = 1
    /// false: at least `count`.
    public var exactly = false
    public var region: Region = .anywhere
    /// A palm rests on the trackpad (count and region are then not checked).
    public var palm = false
    public init(count: Int = 1, exactly: Bool = false, region: Region = .anywhere, palm: Bool = false) {
        self.count = count; self.exactly = exactly; self.region = region; self.palm = palm
    }
    public func check(_ r: RestingFingers) -> Bool {
        if palm { return r.palm }
        let n = r.points.filter(region.contains).count
        return exactly ? n == count : n >= count
    }
    public var label: String {
        if palm { return "a palm rests on the trackpad" }
        if exactly && count == 0 { return "no fingers are on the trackpad" }
        return (exactly ? "exactly " : "at least ") + "\(count) finger\(count == 1 ? "" : "s") \(count == 1 ? "rests" : "rest") on the trackpad " + region.label
    }
}

/// Optional extra for condition readers: the fingers on the trackpad now.
public protocol TouchStateReader {
    func restingFingers() -> RestingFingers
}

// MARK: - Recogniser

public struct TouchRecognizer: Sendable {
    public var settings: TrackpadSettings
    public var wants = TouchWants()
    public private(set) var resting = RestingFingers()

    struct Track: Sendable {
        var start: CGPoint
        var pos: CGPoint
        var began: TimeInterval
        var lastSeen: TimeInterval
        var size: Double
        var pressure: Double
        var lifted = false
        func moved(from p: CGPoint) -> Double { hypot(pos.x - p.x, pos.y - p.y) }
    }

    struct Session: Sendable {
        var device: TouchDeviceKind
        var began: TimeInterval
        var start: CGPoint
        var maxFingers = 0
        var count = 0
        var baseTime: TimeInterval
        var baseCentroid: CGPoint
        var baseSpread: Double
        var baseAngle: Double?
        var basePos: [Int: CGPoint]
        var maxMove = 0.0
        var swiped = false, pinched = false, rotated = false, shaped = false, tipSwiped = false
        var longFired = false, clicked = false, clickSwiped = false, tipTapped = false
        var clickAt: CGPoint?
        var draw: GestureRecognizer
        var segStart: CGPoint
        var lastHeading: Double?
        var totalTurn = 0.0
        var sharpTurns = 0
        var pathLength = 0.0
        var fluidAt: CGPoint
        var spreadAt: Double
        var angleAt: Double?
        var slideAt: CGPoint
        var fluidSteps = 0
        /// Fingers that touched while others rested: TipTap candidates, with the resting fingers' count and x range.
        var tipCands: [Int: (resting: Int, minX: Double, maxX: Double, began: TimeInterval, x: Double)] = [:]
        var last: CGPoint = .zero
    }

    var tracks: [Int: Track] = [:]
    var ignored: Set<Int> = []
    var palms: Set<Int> = []
    var session: Session?
    var lastTap: (n: Int, time: TimeInterval)?
    var taps: [(n: Int, time: TimeInterval)] = []
    var guardUntil: TimeInterval = 0
    public private(set) var button: (fingers: Int, time: TimeInterval, force: Bool)?
    public private(set) var lastFrameTime: TimeInterval = -10
    public private(set) var lastDevice: TouchDeviceKind = .builtIn

    public init(settings: TrackpadSettings = TrackpadSettings()) { self.settings = settings }

    /// Fingers that count right now.
    func active(at time: TimeInterval) -> [(id: Int, t: Track)] {
        tracks.filter { !ignored.contains($0.key) && time - $0.value.began >= Double(settings.touchDelayMs) / 1000 }
            .sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }
    public var fingersDown: Int { tracks.keys.filter { !ignored.contains($0) }.count }
    /// Fingers are on a surface now, so a click comes from it.
    public func touching(at time: TimeInterval) -> Bool { fingersDown > 0 && time - lastFrameTime < 0.25 }

    /// When the recogniser wants to be asked again without a new frame (long touches, release delays).
    public var nextDeadline: TimeInterval? {
        var ds: [TimeInterval] = []
        if let s = session, !s.longFired, s.count > 0, button == nil { ds.append(s.baseTime + Double(settings.longTouchMs) / 1000) }
        if settings.releaseDelayMs > 0 {
            for t in tracks.values where t.lifted { ds.append(t.lastSeen + Double(settings.releaseDelayMs) / 1000) }
        }
        return ds.min()
    }

    public mutating func keyTyped(at time: TimeInterval) {
        guard settings.typingGuardMs > 0 else { return }
        guardUntil = time + Double(settings.typingGuardMs) / 1000
    }

    public mutating func reset() {
        tracks = [:]; ignored = []; palms = []; session = nil; button = nil; resting = RestingFingers()
    }

    // MARK: Frames

    public mutating func feed(_ f: TouchFrame) -> [TouchEvent] {
        lastFrameTime = f.time
        lastDevice = f.kind
        let s = settings
        let seen = Set(f.touches.map(\.id))
        var newIDs: [Int] = []
        for t in f.touches {
            let p = t.point
            if var tr = tracks[t.id] {
                tr.pos = p; tr.lastSeen = f.time; tr.size = t.size; tr.pressure = t.pressure; tr.lifted = false
                tracks[t.id] = tr
            } else {
                tracks[t.id] = Track(start: p, pos: p, began: f.time, lastSeen: f.time, size: t.size, pressure: t.pressure)
                newIDs.append(t.id)
                let others = tracks.keys.contains { $0 != t.id && !ignored.contains($0) }
                let b = s.ignoredBorder
                if b > 0, p.x < b || p.x > 1 - b || p.y < b || p.y > 1 - b { ignored.insert(t.id) }
                if s.ignoreThumbs, others, p.y > 0.85 { ignored.insert(t.id) }
                if t.size < s.minTouchSize { ignored.insert(t.id) }
            }
            if s.ignorePalms, t.size > s.palmSize { ignored.insert(t.id); palms.insert(t.id) }
        }
        // Fingers that went away: gone at once, or after the release delay.
        let delay = Double(s.releaseDelayMs) / 1000
        for (id, var tr) in tracks where !seen.contains(id) {
            if delay > 0, f.time - tr.lastSeen < delay { tr.lifted = true; tracks[id] = tr } else { forget(id) }
        }
        return step(at: f.time, device: f.kind, newIDs: newIDs)
    }

    /// Time passing with no new frame (long touch, release delay).
    public mutating func tick(at time: TimeInterval) -> [TouchEvent] {
        let delay = Double(settings.releaseDelayMs) / 1000
        for (id, tr) in tracks where tr.lifted && time - tr.lastSeen >= delay { forget(id) }
        return step(at: time, device: session?.device ?? lastDevice, newIDs: [])
    }

    mutating func forget(_ id: Int) {
        tracks[id] = nil; ignored.remove(id); palms.remove(id)
    }

    static func centroid(_ ps: [CGPoint]) -> CGPoint {
        guard !ps.isEmpty else { return .zero }
        return CGPoint(x: ps.map(\.x).reduce(0, +) / CGFloat(ps.count), y: ps.map(\.y).reduce(0, +) / CGFloat(ps.count))
    }
    static func spread(_ ps: [CGPoint]) -> Double {
        let c = centroid(ps)
        guard ps.count >= 2 else { return 0 }
        return ps.map { hypot($0.x - c.x, $0.y - c.y) }.reduce(0, +) / Double(ps.count)
    }
    static func angle(_ ps: [CGPoint]) -> Double? {
        guard ps.count == 2 else { return nil }
        return atan2(ps[1].y - ps[0].y, ps[1].x - ps[0].x) * 180 / .pi
    }
    static func wrap(_ a: Double) -> Double {
        var a = a.truncatingRemainder(dividingBy: 360)
        if a > 180 { a -= 360 } else if a < -180 { a += 360 }
        return a
    }

    mutating func step(at time: TimeInterval, device: TouchDeviceKind, newIDs: [Int]) -> [TouchEvent] {
        let s = settings
        var out: [TouchEvent] = []
        func emit(_ g: [TouchGesture], value: Double? = nil) { out.append(TouchEvent(g, device: device, value: value, time: time)) }
        let act = active(at: time)
        let pts = act.map(\.t.pos)
        let n = act.count
        resting = RestingFingers(points: pts, palm: !palms.isEmpty, device: n > 0 || !palms.isEmpty ? device : nil)
        let guarded = time < guardUntil

        if session == nil {
            guard n > 0 else { return [] }
            let c = TouchRecognizer.centroid(pts)
            // Touching the middle of the trackpad ends the typing pause.
            if guarded, n == 1, abs(c.x - 0.5) < 0.15, abs(c.y - 0.5) < 0.15 { guardUntil = 0 }
            session = Session(device: device, began: time, start: c, baseTime: time, baseCentroid: c, baseSpread: 0, basePos: [:],
                              draw: GestureRecognizer(segment: s.drawSegment), segStart: c, fluidAt: c, spreadAt: 0, slideAt: c)
        }
        guard var ss = session else { return [] }
        defer { if session != nil { session = ss } }
        let quiet = time < guardUntil

        if n != ss.count {
            let prev = ss.count
            // TipTap: a finger that touched beside resting fingers lifted quickly without moving.
            if n < prev {
                for (id, cand) in ss.tipCands where !act.contains(where: { $0.id == id }) {
                    guard time - cand.began <= Double(s.tapMaxMs) / 1000 + 0.05 else { continue }
                    let x = cand.x
                    let side: TouchSide = x < cand.minX ? .left : x > cand.maxX ? .right : .middle
                    if !quiet { emit([.tipTap(resting: cand.resting, side: side)]) }
                    ss.tipTapped = true
                }
                ss.tipCands = [:]
            } else {
                let restingNow = act.filter { !newIDs.contains($0.id) }
                if !restingNow.isEmpty, restingNow.allSatisfy({ time - $0.t.began >= Double(s.restMs) / 1000 && $0.t.moved(from: $0.t.start) < s.tapMaxMove }) {
                    let xs = restingNow.map { Double($0.t.pos.x) }
                    for a in act where newIDs.contains(a.id) {
                        ss.tipCands[a.id] = (restingNow.count, xs.min() ?? 0.5, xs.max() ?? 0.5, a.t.began, Double(a.t.pos.x))
                    }
                }
                if n > 0, !quiet { emit([.touchStart(min(n, 11))]) }
            }
            ss.count = n
            ss.maxFingers = max(ss.maxFingers, n)
            if n > 0 {
                let c = TouchRecognizer.centroid(pts)
                ss.baseTime = time; ss.baseCentroid = c
                ss.baseSpread = TouchRecognizer.spread(pts); ss.baseAngle = TouchRecognizer.angle(pts)
                ss.basePos = Dictionary(uniqueKeysWithValues: act.map { ($0.id, $0.t.pos) })
                ss.fluidAt = c; ss.spreadAt = ss.baseSpread; ss.angleAt = ss.baseAngle; ss.slideAt = c
                ss.draw.begin(c); ss.segStart = c; ss.lastHeading = nil
                ss.longFired = false
            }
        }

        if n == 0 {
            out += finish(ss, at: time, device: device, quiet: quiet)
            session = nil
            return out
        }

        let c = TouchRecognizer.centroid(pts)
        let dx = c.x - ss.baseCentroid.x, dy = c.y - ss.baseCentroid.y
        let dist = hypot(dx, dy)
        for a in act { ss.maxMove = max(ss.maxMove, a.t.moved(from: a.t.start)) }
        ss.draw.add(c)
        ss.last = c
        // Turning, for circles and triangles.
        let seg = hypot(c.x - ss.segStart.x, c.y - ss.segStart.y)
        if seg >= 0.03 {
            let h = atan2(c.y - ss.segStart.y, c.x - ss.segStart.x) * 180 / .pi
            if let last = ss.lastHeading {
                let turn = TouchRecognizer.wrap(h - last)
                ss.totalTurn += turn
                if abs(turn) >= 50 { ss.sharpTurns += 1 }
            }
            ss.lastHeading = h; ss.pathLength += seg; ss.segStart = c
        }
        guard !quiet else { return out }
        let fast = time - ss.baseTime <= Double(s.swipeMaxMs) / 1000

        // Three fingers clicked and swiping (H-A6.53).
        if let b = button, b.fingers == 3, !ss.clickSwiped, let at = ss.clickAt {
            let cx = c.x - at.x, cy = c.y - at.y
            if hypot(cx, cy) >= s.swipeDistance { ss.clickSwiped = true; emit([.clickSwipe(Direction4.of(dx: cx, dy: cy))]) }
        }
        // TipSwipe: of two fingers, one rests and the other moves.
        if n == 2, !ss.tipSwiped, !ss.swiped, button == nil {
            let moves = act.map { ($0, $0.t.moved(from: ss.basePos[$0.id] ?? $0.t.start)) }
            if let mover = moves.first(where: { $0.1 >= s.swipeDistance * 0.7 }), let still = moves.first(where: { $0.0.id != mover.0.id }), still.1 < s.tapMaxMove {
                let from = ss.basePos[mover.0.id] ?? mover.0.t.start
                ss.tipSwiped = true; ss.swiped = true
                emit([.tipSwipe(Direction4.of(dx: mover.0.t.pos.x - from.x, dy: mover.0.t.pos.y - from.y))])
            }
        }
        // Pinch and rotate.
        if n >= 2, ss.baseSpread > 0.02 {
            let spread = TouchRecognizer.spread(pts)
            let ratio = spread / ss.baseSpread
            if !ss.pinched, !ss.swiped, ratio >= s.pinchRatio || ratio <= 1 / s.pinchRatio {
                ss.pinched = true; ss.swiped = true
                emit([.pinch(min(n, 5), inward: ratio < 1)])
            }
            var k = 0
            while abs(spread - ss.spreadAt) >= s.fluidStep / 2, k < 20 {
                let inward = spread < ss.spreadAt
                ss.spreadAt += inward ? -s.fluidStep / 2 : s.fluidStep / 2
                emit([.fluidPinch(inward: inward)]); k += 1
            }
        }
        if n == 2, let a0 = ss.baseAngle, let a = TouchRecognizer.angle(pts) {
            let turned = TouchRecognizer.wrap(a - a0)
            if !ss.rotated, !ss.swiped, abs(turned) >= s.rotateDegrees {
                ss.rotated = true; ss.swiped = true
                emit([.rotate(clockwise: turned > 0)])
            }
            if var at = ss.angleAt {
                var k = 0
                var d = TouchRecognizer.wrap(a - at)
                while abs(d) >= s.rotateStep, k < 20 {
                    at = TouchRecognizer.wrap(at + (d > 0 ? s.rotateStep : -s.rotateStep))
                    emit([.fluidRotate(clockwise: d > 0)]); k += 1
                    d = TouchRecognizer.wrap(a - at)
                }
                ss.angleAt = at
            }
        }
        // Swipes (and the edge kinds), once per touch.
        if !ss.swiped, button == nil, dist >= s.swipeDistance, fast, !wants.defers(n) {
            let spreadOK = ss.baseSpread < 0.02 || abs(TouchRecognizer.spread(pts) / ss.baseSpread - 1) < 0.35
            if spreadOK {
                ss.swiped = true
                emit(swipeChoices(n, Direction4.of(dx: dx, dy: dy), from: ss.baseCentroid))
            }
        }
        // Continuous swipes, two fingers or more.
        if n >= 2, !ss.pinched, !ss.rotated {
            var k = 0
            while k < 20 {
                let fx = c.x - ss.fluidAt.x, fy = c.y - ss.fluidAt.y
                guard max(abs(fx), abs(fy)) >= s.fluidStep else { break }
                let d = Direction4.of(dx: fx, dy: fy)
                switch d {
                case .left: ss.fluidAt.x -= s.fluidStep
                case .right: ss.fluidAt.x += s.fluidStep
                case .up: ss.fluidAt.y -= s.fluidStep
                case .down: ss.fluidAt.y += s.fluidStep
                }
                ss.fluidSteps += 1
                emit([.fluidSwipe(min(n, 5), d)], value: Double(ss.fluidSteps)); k += 1
            }
        }
        // Slides along an edge (H-A6.48): value = where along the edge, 0–100.
        if n <= 2, let e = TouchEdge.at(ss.baseCentroid, band: s.edgeBand) {
            var k = 0
            while k < 20 {
                let along = e.vertical ? c.y - ss.slideAt.y : c.x - ss.slideAt.x
                guard abs(along) >= s.fluidStep else { break }
                let d: Direction4 = e.vertical ? (along > 0 ? .down : .up) : (along > 0 ? .right : .left)
                if e.vertical { ss.slideAt.y += along > 0 ? s.fluidStep : -s.fluidStep } else { ss.slideAt.x += along > 0 ? s.fluidStep : -s.fluidStep }
                let v = e.vertical ? (1 - c.y) * 100 : c.x * 100
                emit([.edgeSlide(e, fingers: n, d)], value: (v * 10).rounded() / 10); k += 1
            }
        }
        // Circles, as they complete.
        if n == 1, !ss.shaped, abs(ss.totalTurn) >= 330, ss.sharpTurns <= 1, ss.pathLength >= 0.25 {
            ss.shaped = true; ss.swiped = true
            emit([.circle(clockwise: ss.totalTurn > 0)])
        }
        // Long touch: fingers still since the count last changed.
        if !ss.longFired, button == nil, time - ss.baseTime >= Double(s.longTouchMs) / 1000,
           act.allSatisfy({ $0.t.moved(from: ss.basePos[$0.id] ?? $0.t.start) < s.tapMaxMove }) {
            ss.longFired = true
            emit([.longTouch(min(n, 11))])
        }
        return out
    }

    func swipeChoices(_ n: Int, _ d: Direction4, from p: CGPoint) -> [TouchGesture] {
        var g: [TouchGesture] = []
        if let e = TouchEdge.at(p, band: settings.edgeBand) {
            if n == 2, d == e.inward { g.append(.edgeSwipeIn(e)) }
            if n <= 2, e.along(d) { g.append(.edgeSwipe(e, fingers: n, d)) }
        }
        return g + [.swipe(min(n, 5), d)]
    }

    /// The last finger lifted: taps, deferred swipes and drawings, shapes, release.
    mutating func finish(_ ss: Session, at time: TimeInterval, device: TouchDeviceKind, quiet: Bool) -> [TouchEvent] {
        let s = settings
        var out: [TouchEvent] = []
        func emit(_ g: [TouchGesture]) { out.append(TouchEvent(g, device: device, time: time)) }
        guard !quiet else { return [] }
        let n = ss.maxFingers
        let end = ss.draw.path
        // Swipes held back because a drawing or a shape could follow.
        if !ss.swiped, wants.defers(n) {
            let closed = hypot(ss.last.x - ss.start.x, ss.last.y - ss.start.y) < 0.12
            if n == 1, wants.shapes, closed, ss.pathLength >= 0.25 {
                if let corner = TouchSpot.at(ss.start, band: s.spotBand)?.corner, (2...3).contains(ss.sharpTurns), abs(ss.totalTurn) >= 200 {
                    emit([.triangle(corner)])
                } else if abs(ss.totalTurn) >= 300, ss.sharpTurns <= 1 {
                    emit([.circle(clockwise: ss.totalTurn > 0)])
                }
            } else if wants.drawings.contains(n), end.count >= 2 {
                emit([.drawing(n, end)])
            } else {
                let dx = ss.last.x - ss.baseCentroid.x, dy = ss.last.y - ss.baseCentroid.y
                if hypot(dx, dy) >= s.swipeDistance { emit(swipeChoices(n, Direction4.of(dx: dx, dy: dy), from: ss.baseCentroid)) }
            }
        }
        // Taps.
        if !ss.swiped, !ss.clicked, !ss.tipTapped, ss.maxMove < s.tapMaxMove, time - ss.began <= Double(s.tapMaxMs) / 1000, button == nil {
            let k = n >= 6 ? 11 : n
            var g: [TouchGesture] = []
            if let last = lastTap, last.n == k, time - last.time <= Double(s.doubleTapMs) / 1000 {
                g.append(.doubleTap(k)); lastTap = nil
            } else {
                lastTap = (k, time)
            }
            if k == 1, let spot = TouchSpot.at(ss.start, band: s.spotBand) { g.append(.tapAt(spot)) }
            g.append(.tap(k))
            emit(g)
            if let prev = taps.last, time - prev.time > Double(s.sequenceGapMs) / 1000 { taps = [] }
            taps.append((k, time))
            if taps.count > 8 { taps.removeFirst() }
            if taps.count >= 2 { emit([.tapSequence(taps.map(\.n))]) }
        }
        emit([.release(min(n, 11)), .release(0)])
        return out
    }

    // MARK: Clicks and force

    /// A button press while fingers are on a surface. Returns the click gestures, most particular first.
    public mutating func click(down: Bool, at time: TimeInterval) -> TouchEvent? {
        guard down else { button = nil; return nil }
        guard touching(at: time), !(time < guardUntil) else { return nil }
        let act = active(at: time)
        let n = max(1, act.count)
        button = (n, time, false)
        session?.clicked = true
        session?.clickAt = TouchRecognizer.centroid(act.map(\.t.pos))
        return TouchEvent(clickChoices(act, force: false), device: lastDevice, time: time)
    }

    /// The press deepened into a force click (stage 2).
    public mutating func pressure(stage: Int, at time: TimeInterval) -> TouchEvent? {
        guard stage >= 2, let b = button, !b.force else { return nil }
        button?.force = true
        return TouchEvent(clickChoices(active(at: time), force: true), device: lastDevice, time: time)
    }

    func clickChoices(_ act: [(id: Int, t: Track)], force: Bool) -> [TouchGesture] {
        let n = max(1, act.count)
        var g: [TouchGesture] = []
        if n == 1, let p = act.first?.t.pos, let corner = TouchSpot.at(p, band: settings.spotBand)?.corner {
            g.append(.cornerClick(corner, force: force))
        }
        if (2...3).contains(n) {
            let byX = act.sorted { $0.t.pos.x < $1.t.pos.x }
            let ps = byX.map { $0.t.pressure }
            if let top = ps.max(), let i = ps.firstIndex(of: top) {
                let next = ps.enumerated().filter { $0.offset != i }.map(\.element).max() ?? 0
                if next > 0, top >= next * settings.harderRatio {
                    let side: TouchSide = i == 0 ? .left : i == n - 1 ? .right : .middle
                    g.append(force ? .forceClickHarder(n, side) : .clickHarder(n, side))
                }
            }
        }
        g.append(force ? .forceClick(min(n, 5)) : .click(min(n, 5)))
        return g
    }
}

// MARK: - Editing gestures

/// The kinds of gesture, for menus and the trigger editor.
public enum TouchKind: String, CaseIterable, Sendable {
    case tap, doubleTap, tapAt, tipTap, tapSequence
    case swipe, edgeSwipeIn, edgeSwipe, tipSwipe
    case click, clickHarder, cornerClick, forceClick, forceClickHarder, clickSwipe
    case pinch, rotate
    case circle, triangle, drawing
    case touchStart, longTouch, release
    case edgeSlide, fluidSwipe, fluidPinch, fluidRotate

    public enum Param: Sendable { case fingers, direction, edge, spot, side, corner, flag, resting, sequence, path }

    public var label: String {
        switch self {
        case .tap: return "Tap"
        case .doubleTap: return "Double tap"
        case .tapAt: return "Tap at a corner or side"
        case .tipTap: return "TipTap (fingers rest, another taps)"
        case .tapSequence: return "Tap sequence"
        case .swipe: return "Swipe"
        case .edgeSwipeIn: return "Swipe in from an edge"
        case .edgeSwipe: return "Swipe along an edge"
        case .tipSwipe: return "TipSwipe (one rests, one swipes)"
        case .click: return "Click"
        case .clickHarder: return "Click, one finger harder"
        case .cornerClick: return "Click in a corner"
        case .forceClick: return "Force click"
        case .forceClickHarder: return "Force click, one finger harder"
        case .clickSwipe: return "3-finger click and swipe"
        case .pinch: return "Pinch or spread"
        case .rotate: return "Rotate"
        case .circle: return "Circle"
        case .triangle: return "Triangle from a corner"
        case .drawing: return "Finger drawing"
        case .touchStart: return "Touch"
        case .longTouch: return "Long touch"
        case .release: return "Fingers lifted"
        case .edgeSlide: return "Slide along an edge (continuous)"
        case .fluidSwipe: return "Swipe (continuous)"
        case .fluidPinch: return "Pinch (continuous)"
        case .fluidRotate: return "Rotate (continuous)"
        }
    }

    public var category: String {
        switch self {
        case .tap, .doubleTap, .tapAt, .tipTap, .tapSequence: return "Taps"
        case .swipe, .edgeSwipeIn, .edgeSwipe, .tipSwipe: return "Swipes"
        case .click, .clickHarder, .cornerClick, .forceClick, .forceClickHarder, .clickSwipe: return "Clicks"
        case .pinch, .rotate: return "Pinch and rotate"
        case .circle, .triangle, .drawing: return "Shapes and drawings"
        case .touchStart, .longTouch, .release: return "Touching"
        case .edgeSlide, .fluidSwipe, .fluidPinch, .fluidRotate: return "Continuous"
        }
    }
    public static let categories = ["Taps", "Swipes", "Clicks", "Pinch and rotate", "Shapes and drawings", "Touching", "Continuous"]

    public var params: [Param] {
        switch self {
        case .tap, .doubleTap, .click, .forceClick, .touchStart, .longTouch, .release: return [.fingers]
        case .tapAt: return [.spot]
        case .tipTap: return [.resting, .side]
        case .tapSequence: return [.sequence]
        case .swipe, .fluidSwipe: return [.fingers, .direction]
        case .edgeSwipeIn: return [.edge]
        case .edgeSwipe, .edgeSlide: return [.edge, .fingers, .direction]
        case .tipSwipe, .clickSwipe: return [.direction]
        case .clickHarder, .forceClickHarder: return [.fingers, .side]
        case .cornerClick: return [.corner, .flag]
        case .pinch: return [.fingers, .flag]
        case .rotate, .circle, .fluidRotate, .fluidPinch: return [.flag]
        case .triangle: return [.corner]
        case .drawing: return [.fingers, .path]
        }
    }
    public var fingerRange: ClosedRange<Int> {
        switch self {
        case .tap, .touchStart, .longTouch: return 1...6
        case .release: return 0...5
        case .doubleTap: return 1...4
        case .click, .forceClick: return 1...5
        case .clickHarder, .forceClickHarder: return 2...3
        case .pinch: return 2...5
        case .drawing: return 3...5
        case .edgeSwipe, .edgeSlide: return 1...2
        case .swipe: return 1...5
        case .fluidSwipe: return 2...5
        default: return 1...1
        }
    }
    /// What the on/off parameter means for this kind.
    public var flagLabels: (off: String, on: String)? {
        switch self {
        case .pinch, .fluidPinch: return ("Out (spread)", "In (pinch)")
        case .rotate, .circle, .fluidRotate: return ("Left / anticlockwise", "Right / clockwise")
        case .cornerClick: return ("Click", "Force click")
        default: return nil
        }
    }
}

/// A gesture's settings, in one place for the editor.
public struct TouchParams: Equatable, Sendable {
    public var fingers = 3
    public var direction: Direction4 = .up
    public var edge: TouchEdge = .left
    public var spot: TouchSpot = .topLeft
    public var side: TouchSide = .left
    public var corner: ScreenCorner = .topLeft
    public var flag = false
    public var resting = 1
    public var sequence: [Int] = [2, 3]
    public var path = "DR"
    public init() {}
}

extension TouchKind {
    public func make(_ p: TouchParams) -> TouchGesture {
        let n = min(max(p.fingers, fingerRange.lowerBound), fingerRange.upperBound)
        let taps = n >= 6 ? 11 : n
        switch self {
        case .tap: return .tap(taps)
        case .doubleTap: return .doubleTap(n)
        case .tapAt: return .tapAt(p.spot)
        case .tipTap: return .tipTap(resting: min(max(p.resting, 1), 3), side: p.side)
        case .tapSequence: return .tapSequence(p.sequence)
        case .swipe: return .swipe(n, p.direction)
        case .edgeSwipeIn: return .edgeSwipeIn(p.edge)
        case .edgeSwipe: return .edgeSwipe(p.edge, fingers: n, p.direction)
        case .tipSwipe: return .tipSwipe(p.direction)
        case .click: return .click(n)
        case .clickHarder: return .clickHarder(n, n == 2 && p.side == .middle ? .left : p.side)
        case .cornerClick: return .cornerClick(p.corner, force: p.flag)
        case .forceClick: return .forceClick(n)
        case .forceClickHarder: return .forceClickHarder(n, n == 2 && p.side == .middle ? .left : p.side)
        case .clickSwipe: return .clickSwipe(p.direction)
        case .pinch: return .pinch(n, inward: p.flag)
        case .rotate: return .rotate(clockwise: p.flag)
        case .circle: return .circle(clockwise: p.flag)
        case .triangle: return .triangle(p.corner)
        case .drawing: return .drawing(n, GestureRecognizer.normalise(p.path))
        case .touchStart: return .touchStart(taps)
        case .longTouch: return .longTouch(taps)
        case .release: return .release(n)
        case .edgeSlide: return .edgeSlide(p.edge, fingers: n, p.direction)
        case .fluidSwipe: return .fluidSwipe(n, p.direction)
        case .fluidPinch: return .fluidPinch(inward: p.flag)
        case .fluidRotate: return .fluidRotate(clockwise: p.flag)
        }
    }
    /// A sensible first gesture of this kind.
    public var sample: TouchGesture {
        var p = TouchParams()
        p.fingers = min(max(3, fingerRange.lowerBound), fingerRange.upperBound)
        if self == .edgeSwipe || self == .edgeSlide { p.edge = .right }
        if self == .cornerClick || self == .triangle { p.corner = .bottomRight }
        if self == .release { p.fingers = 0 }
        return make(p)
    }
}

extension TouchGesture {
    public var kind: TouchKind {
        switch self {
        case .tap: return .tap
        case .doubleTap: return .doubleTap
        case .tapAt: return .tapAt
        case .tipTap: return .tipTap
        case .tipSwipe: return .tipSwipe
        case .swipe: return .swipe
        case .edgeSwipeIn: return .edgeSwipeIn
        case .edgeSwipe: return .edgeSwipe
        case .click: return .click
        case .clickHarder: return .clickHarder
        case .forceClick: return .forceClick
        case .forceClickHarder: return .forceClickHarder
        case .cornerClick: return .cornerClick
        case .clickSwipe: return .clickSwipe
        case .pinch: return .pinch
        case .rotate: return .rotate
        case .circle: return .circle
        case .triangle: return .triangle
        case .touchStart: return .touchStart
        case .longTouch: return .longTouch
        case .release: return .release
        case .tapSequence: return .tapSequence
        case .drawing: return .drawing
        case .edgeSlide: return .edgeSlide
        case .fluidSwipe: return .fluidSwipe
        case .fluidPinch: return .fluidPinch
        case .fluidRotate: return .fluidRotate
        }
    }
    public var params: TouchParams {
        var p = TouchParams()
        switch self {
        case .tap(let n), .doubleTap(let n), .click(let n), .forceClick(let n), .touchStart(let n), .longTouch(let n), .release(let n):
            p.fingers = n >= 11 ? 6 : n
        case .tapAt(let s): p.spot = s
        case .tipTap(let r, let s): p.resting = r; p.side = s
        case .tipSwipe(let d), .clickSwipe(let d): p.direction = d
        case .swipe(let n, let d), .fluidSwipe(let n, let d): p.fingers = n; p.direction = d
        case .edgeSwipeIn(let e): p.edge = e
        case .edgeSwipe(let e, let n, let d), .edgeSlide(let e, let n, let d): p.edge = e; p.fingers = n; p.direction = d
        case .clickHarder(let n, let s), .forceClickHarder(let n, let s): p.fingers = n; p.side = s
        case .cornerClick(let c, let f): p.corner = c; p.flag = f
        case .pinch(let n, let i): p.fingers = n; p.flag = i
        case .rotate(let c), .circle(let c), .fluidRotate(let c): p.flag = c
        case .fluidPinch(let i): p.flag = i
        case .triangle(let c): p.corner = c
        case .tapSequence(let s): p.sequence = s
        case .drawing(let n, let path): p.fingers = n; p.path = path
        }
        return p
    }
}
