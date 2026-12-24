import XCTest
import CoreGraphics
@testable import HotkeyCore

/// M12: trackpad and Magic Mouse gestures from made-up finger frames: taps, swipes, edges, pinch, rotate, shapes,
/// TipTaps, long touches, clicks and force clicks, palms and the typing pause; then the engine firing hotkeys.
final class TouchTests: XCTestCase {
    var rec = TouchRecognizer()
    var t: TimeInterval = 100

    typealias P = (Int, Double, Double)

    @discardableResult
    func frame(_ pts: [P], dt: TimeInterval = 0.02, size: Double = 8, pressure: [Double]? = nil, kind: TouchDeviceKind = .builtIn) -> [TouchEvent] {
        t += dt
        let touches = pts.enumerated().map { i, p in Touch(id: p.0, x: p.1, y: p.2, size: size, pressure: pressure?[i] ?? 1) }
        return rec.feed(TouchFrame(kind: kind, time: t, touches: touches))
    }
    /// Moves fingers from one set of points to another in steps; returns every event on the way.
    func move(_ from: [P], _ to: [P], steps: Int = 6, dt: TimeInterval = 0.02) -> [TouchEvent] {
        var out: [TouchEvent] = []
        for k in 0...steps {
            let f = Double(k) / Double(steps)
            out += frame(zip(from, to).map { a, b in (a.0, a.1 + (b.1 - a.1) * f, a.2 + (b.2 - a.2) * f) }, dt: dt)
        }
        return out
    }
    func lift(dt: TimeInterval = 0.02) -> [TouchEvent] { frame([], dt: dt) }
    func firsts(_ es: [TouchEvent]) -> [TouchGesture] { es.compactMap(\.choices.first) }

    func testTapsByFingerCount() {
        var es = frame([(1, 0.4, 0.5), (2, 0.5, 0.5)])
        XCTAssertEqual(firsts(es), [.touchStart(2)])
        frame([(1, 0.4, 0.5), (2, 0.5, 0.5)])
        es = lift()
        XCTAssertEqual(es.map(\.choices), [[.tap(2)], [.release(2), .release(0)]])
        // Second tap soon after: a double tap first, a plain tap as the fall-back.
        t += 0.1
        frame([(1, 0.4, 0.5), (2, 0.5, 0.5)]); es = lift()
        XCTAssertEqual(es[0].choices, [.doubleTap(2), .tap(2)])
        XCTAssertTrue(es.contains { $0.choices == [.tapSequence([2, 2])] })
        // Six fingers count as the whole hand.
        t += 2
        frame((1...6).map { ($0, 0.1 * Double($0), 0.5) }); es = lift()
        XCTAssertEqual(es[0].choices.last, .tap(11))
    }

    func testTapAtASpotAndTapSequence() {
        frame([(1, 0.1, 0.1)]); let es = lift()
        XCTAssertEqual(es[0].choices, [.tapAt(.topLeft), .tap(1)])
        t += 0.2
        frame([(1, 0.4, 0.5), (2, 0.5, 0.5), (3, 0.6, 0.5)])
        let es2 = lift()
        XCTAssertTrue(es2.contains { $0.choices == [.tapSequence([1, 3])] })
        XCTAssertTrue(TouchGesture.tapSequence([1, 3]).matches(.tapSequence([2, 1, 3])))
        XCTAssertFalse(TouchGesture.tapSequence([3]).matches(.tapSequence([3])), "a sequence needs two taps")
        // Moving too far is not a tap.
        t += 1
        _ = move([(1, 0.5, 0.5)], [(1, 0.5, 0.56)], steps: 3)
        XCTAssertFalse(lift().contains { $0.choices.contains(.tap(1)) })
    }

    func testSwipesAndEdges() {
        var es = move([(1, 0.4, 0.6), (2, 0.5, 0.6), (3, 0.6, 0.6)], [(1, 0.4, 0.35), (2, 0.5, 0.35), (3, 0.6, 0.35)])
        XCTAssertEqual(es.filter { if case .swipe = $0.choices.last! { return true }; return false }.map(\.choices), [[.swipe(3, .up)]])
        XCTAssertTrue(es.contains { $0.choices == [.fluidSwipe(3, .up)] }, "continuous steps while moving")
        _ = lift()
        // Two fingers in from the left edge.
        t += 1
        es = move([(1, 0.04, 0.4), (2, 0.05, 0.6)], [(1, 0.3, 0.4), (2, 0.31, 0.6)])
        XCTAssertTrue(es.contains { $0.choices == [.edgeSwipeIn(.left), .swipe(2, .right)] })
        _ = lift()
        // One finger along the right edge: a swipe on the edge, and slides with the position.
        t += 1
        es = move([(1, 0.96, 0.7)], [(1, 0.96, 0.45)], steps: 5)
        XCTAssertTrue(es.contains { $0.choices == [.edgeSwipe(.right, fingers: 1, .up), .swipe(1, .up)] })
        let slides = es.filter { $0.choices == [.edgeSlide(.right, fingers: 1, .up)] }
        XCTAssertGreaterThanOrEqual(slides.count, 4)
        XCTAssertEqual(slides.last?.value ?? 0, 55, accuracy: 1)
        _ = lift()
    }

    func testPinchAndRotate() {
        var es = move([(1, 0.45, 0.5), (2, 0.55, 0.5)], [(1, 0.3, 0.5), (2, 0.7, 0.5)])
        XCTAssertTrue(es.contains { $0.choices == [.pinch(2, inward: false)] })
        XCTAssertTrue(es.contains { $0.choices == [.fluidPinch(inward: false)] })
        XCTAssertFalse(es.contains { if case .swipe = $0.choices.last! { return true }; return false })
        _ = lift()
        t += 1
        // Two fingers turning 60° about the middle, same distance apart.
        let r = 0.15
        var pts: [[P]] = []
        for k in 0...6 {
            let a = Double(k) * 10 * .pi / 180
            pts.append([(1, 0.5 - r * cos(a), 0.5 - r * sin(a)), (2, 0.5 + r * cos(a), 0.5 + r * sin(a))])
        }
        es = pts.flatMap { frame($0) }
        XCTAssertTrue(es.contains { $0.choices == [.rotate(clockwise: true)] })
        XCTAssertGreaterThanOrEqual(es.filter { $0.choices == [.fluidRotate(clockwise: true)] }.count, 5)
        _ = lift()
    }

    func testCircleTriangleAndDrawing() {
        var es: [TouchEvent] = []
        for k in 0...26 {
            let a = Double(k) / 24 * 2 * .pi
            es += frame([(1, 0.5 + 0.2 * cos(a), 0.5 + 0.2 * sin(a))])
        }
        XCTAssertTrue(es.contains { $0.choices == [.circle(clockwise: true)] })
        _ = lift()
        // With a triangle wanted, one finger from the top-left corner draws a triangle and comes back.
        rec.wants.shapes = true
        t += 1
        es = move([(1, 0.1, 0.1)], [(1, 0.6, 0.1)], steps: 8) + move([(1, 0.6, 0.1)], [(1, 0.35, 0.6)], steps: 8)
            + move([(1, 0.35, 0.6)], [(1, 0.12, 0.13)], steps: 8)
        XCTAssertFalse(es.contains { if case .swipe = $0.choices.last! { return true }; return false }, "swipes wait while a shape could follow")
        es = lift()
        XCTAssertTrue(es.contains { $0.choices == [.triangle(.topLeft)] }, "\(es.map(\.label))")
        // Drawings with three fingers: down, then right.
        rec.wants = TouchWants(); rec.wants.drawings = [3]
        t += 1
        let a: [P] = [(1, 0.3, 0.2), (2, 0.4, 0.2), (3, 0.5, 0.2)]
        let b: [P] = [(1, 0.3, 0.6), (2, 0.4, 0.6), (3, 0.5, 0.6)]
        let c: [P] = [(1, 0.6, 0.6), (2, 0.7, 0.6), (3, 0.8, 0.6)]
        es = move(a, b) + move(b, c)
        XCTAssertFalse(es.contains { if case .swipe = $0.choices.last! { return true }; return false })
        es = lift()
        XCTAssertTrue(es.contains { $0.choices == [.drawing(3, "DR")] })
        XCTAssertTrue(TouchGesture.drawing(3, "↓→").matches(.drawing(3, "DR")))
    }

    func testTipTapTipSwipeAndLongTouch() {
        // One finger rests; another taps to its right.
        frame([(1, 0.5, 0.5)]); frame([(1, 0.5, 0.5)], dt: 0.1); frame([(1, 0.5, 0.5)], dt: 0.1)
        frame([(1, 0.5, 0.5), (2, 0.7, 0.5)]); frame([(1, 0.5, 0.5), (2, 0.7, 0.5)], dt: 0.05)
        var es = frame([(1, 0.5, 0.5)])
        XCTAssertEqual(firsts(es), [.tipTap(resting: 1, side: .right)])
        es = lift()
        XCTAssertFalse(es.contains { $0.choices.contains(.tap(2)) })
        // Two fingers: one still, the other swipes down.
        t += 1
        es = move([(1, 0.4, 0.4), (2, 0.6, 0.4)], [(1, 0.4, 0.4), (2, 0.6, 0.6)])
        XCTAssertTrue(es.contains { $0.choices == [.tipSwipe(.down)] })
        XCTAssertFalse(es.contains { if case .swipe = $0.choices.last! { return true }; return false })
        _ = lift()
        // Two fingers held still: a long touch, found by time passing alone.
        t += 1
        frame([(1, 0.4, 0.5), (2, 0.5, 0.5)])
        XCTAssertEqual(rec.nextDeadline ?? 0, t + 0.6, accuracy: 0.001)
        es = rec.tick(at: t + 0.61)
        XCTAssertEqual(firsts(es), [.longTouch(2)])
        _ = lift()
    }

    func testPalmsBordersAndTypingPause() {
        var es = frame([(1, 0.5, 0.8)], size: 30)
        XCTAssertTrue(es.isEmpty)
        XCTAssertTrue(rec.resting.palm)
        XCTAssertTrue(FingerTest(palm: true).check(rec.resting))
        _ = lift()
        rec.settings.ignoredBorder = 0.05
        es = frame([(1, 0.02, 0.5)])
        XCTAssertTrue(es.isEmpty, "a touch starting in the ignored border")
        _ = lift()
        rec.settings.typingGuardMs = 500
        rec.keyTyped(at: t)
        frame([(1, 0.2, 0.2), (2, 0.3, 0.2)]); es = lift()
        XCTAssertTrue(es.isEmpty, "gestures pause after typing")
        // Touching the middle ends the pause.
        frame([(1, 0.5, 0.5)]); es = lift()
        XCTAssertTrue(es.contains { $0.choices.contains(.tap(1)) })
    }

    func testClicksForceAndClickSwipe() {
        XCTAssertNil(rec.click(down: true, at: t), "no fingers: a plain mouse click")
        _ = rec.click(down: false, at: t)
        frame([(1, 0.4, 0.5), (2, 0.5, 0.5), (3, 0.6, 0.5)])
        XCTAssertEqual(rec.click(down: true, at: t)?.choices, [.click(3)])
        XCTAssertEqual(rec.pressure(stage: 2, at: t)?.choices, [.forceClick(3)])
        XCTAssertNil(rec.pressure(stage: 2, at: t), "one force click per press")
        // Three fingers clicked and swiping left.
        let es = move([(1, 0.4, 0.5), (2, 0.5, 0.5), (3, 0.6, 0.5)], [(1, 0.2, 0.5), (2, 0.3, 0.5), (3, 0.4, 0.5)])
        XCTAssertTrue(es.contains { $0.choices == [.clickSwipe(.left)] })
        _ = rec.click(down: false, at: t)
        XCTAssertFalse(lift().contains { $0.choices.contains(.tap(3)) })
        // Two fingers, the right one harder.
        t += 1
        frame([(1, 0.4, 0.5), (2, 0.6, 0.5)], pressure: [1, 2])
        XCTAssertEqual(rec.click(down: true, at: t)?.choices, [.clickHarder(2, .right), .click(2)])
        _ = rec.click(down: false, at: t); _ = lift()
        // One finger in the bottom-right corner.
        t += 1
        frame([(1, 0.9, 0.9)])
        XCTAssertEqual(rec.click(down: true, at: t)?.choices, [.cornerClick(.bottomRight, force: false), .click(1)])
        _ = rec.click(down: false, at: t); _ = lift()
    }

    func testFingerConditionAndCoding() throws {
        let r = RestingFingers(points: [CGPoint(x: 0.2, y: 0.8), CGPoint(x: 0.7, y: 0.3)])
        XCTAssertTrue(FingerTest(count: 1, region: .leftHalf).check(r))
        XCTAssertTrue(FingerTest(count: 2, exactly: true).check(r))
        XCTAssertFalse(FingerTest(count: 1, region: .topLeft).check(r))
        XCTAssertTrue(FingerTest(count: 0, exactly: true).check(RestingFingers()))
        var tr = TouchTrigger(.edgeSlide(.right, fingers: 1, .up), device: .magicTrackpad)
        tr.mods = Mods.bits(.command, .either); tr.haptic = true
        let back = try JSONDecoder().decode(Trigger.self, from: JSONEncoder().encode(Trigger(.touch(tr))))
        XCTAssertEqual(back.kind, .touch(tr))
        XCTAssertEqual(tr.display, "⌘1-finger slide ↑ along the right edge (Magic Trackpad)")
    }

    // MARK: Engine

    var doc = Document.fresh()
    var engine = Engine()

    @discardableResult
    func item(_ g: TouchGesture, device: TouchDeviceFilter = .allTrackpads, haptic: Bool = false, pass: Bool = false) -> UUID {
        var it = Item(name: g.label, group: doc.groups[0].id)
        var tr = TouchTrigger(g, device: device); tr.haptic = haptic; tr.passThrough = pass
        it.triggers = [Trigger(.touch(tr))]
        it.actions = [ActionStep(.typeText("x"))]
        doc.items.append(it)
        return it.id
    }
    func reload() { engine.load(doc, timing: Timing()) }
    func eframe(_ pts: [P], dt: TimeInterval = 0.02, kind: TouchDeviceKind = .builtIn) -> TouchResult {
        t += dt
        return engine.handleTouch(TouchFrame(kind: kind, time: t, touches: pts.map { Touch(id: $0.0, x: $0.1, y: $0.2) }))
    }
    func fired(_ cs: [EngineCommand]) -> [UUID] { cs.compactMap { if case .fire(let f) = $0 { return f.item }; return nil } }

    func testEngineFiresGesturesWithHapticAndValues() {
        let up = item(.swipe(3, .up), haptic: true)
        let slide = item(.edgeSlide(.right, fingers: 1, .up))
        reload()
        XCTAssertTrue(engine.touchNeeded)
        var cs: [EngineCommand] = []
        for k in 0...6 { cs += eframe([(1, 0.4, 0.6 - 0.04 * Double(k)), (2, 0.5, 0.6 - 0.04 * Double(k)), (3, 0.6, 0.6 - 0.04 * Double(k))]).commands }
        XCTAssertEqual(fired(cs), [up])
        XCTAssertTrue(cs.contains(.haptic))
        cs = eframe([]).commands
        t += 1
        cs = []
        for k in 0...5 { cs += eframe([(1, 0.96, 0.7 - 0.05 * Double(k))]).commands }
        XCTAssertEqual(Set(fired(cs)), [slide])
        let values = cs.compactMap { if case .fire(let f) = $0 { return f.value }; return nil }
        XCTAssertGreaterThanOrEqual(values.count, 4, "one per step along the edge")
        _ = eframe([])
        // Magic Mouse frames don't reach trackpad gestures.
        t += 1
        cs = []
        for k in 0...6 { cs += eframe([(1, 0.4, 0.6 - 0.04 * Double(k)), (2, 0.5, 0.6 - 0.04 * Double(k)), (3, 0.6, 0.6 - 0.04 * Double(k))], kind: .magicMouse).commands }
        XCTAssertTrue(fired(cs).isEmpty)
    }

    func testSingleTapWaitsForDoubleTap() {
        let one = item(.tap(2)), two = item(.doubleTap(2))
        reload()
        _ = eframe([(1, 0.4, 0.5), (2, 0.5, 0.5)])
        var cs = eframe([]).commands
        XCTAssertTrue(fired(cs).isEmpty, "the single tap waits")
        XCTAssertEqual(engine.nextDeadline ?? 0, t + 0.35, accuracy: 0.001)
        cs = engine.tick(t + 0.36)
        XCTAssertEqual(fired(cs), [one])
        t += 1
        _ = eframe([(1, 0.4, 0.5), (2, 0.5, 0.5)]); _ = eframe([])
        t += 0.1
        _ = eframe([(1, 0.4, 0.5), (2, 0.5, 0.5)]); cs = eframe([]).commands
        XCTAssertEqual(fired(cs), [two])
        XCTAssertTrue(fired(engine.tick(t + 1)).isEmpty, "no single tap after a double")
    }

    func testClickGesturesTakeTheClick() {
        let three = item(.click(3))
        reload()
        XCTAssertTrue(engine.mouseNeeds.buttons)
        XCTAssertTrue(engine.needsTap)
        _ = eframe([(1, 0.4, 0.5), (2, 0.5, 0.5), (3, 0.6, 0.5)])
        var d = engine.handleMouse(MouseEvent(.down, button: 0, at: CGPoint(x: 10, y: 10), time: t))
        XCTAssertEqual(fired(d.commands), [three])
        XCTAssertFalse(d.pass)
        d = engine.handleMouse(MouseEvent(.up, button: 0, at: CGPoint(x: 10, y: 10), time: t + 0.05))
        XCTAssertFalse(d.pass, "its release goes too")
        _ = eframe([])
        // A click with no fingers on the trackpad is a plain click.
        t += 1
        d = engine.handleMouse(MouseEvent(.down, button: 0, at: CGPoint(x: 10, y: 10), time: t))
        XCTAssertTrue(d.pass)
        XCTAssertTrue(fired(d.commands).isEmpty)
    }

    func testMagicMouseTapsAsClicks() {
        doc.settings.trackpad.magicMouseTapToClick = true
        doc.settings.trackpad.magicMouseTwoFingerRightClick = true
        reload()
        XCTAssertTrue(engine.touchNeeded)
        _ = eframe([(1, 0.5, 0.5)], kind: .magicMouse)
        var cs = eframe([], kind: .magicMouse).commands
        XCTAssertEqual(cs, [.mouse(button: 0, down: true), .mouse(button: 0, down: false)])
        t += 1
        _ = eframe([(1, 0.4, 0.5), (2, 0.6, 0.5)], kind: .magicMouse)
        cs = eframe([], kind: .magicMouse).commands
        XCTAssertEqual(cs, [.mouse(button: 1, down: true), .mouse(button: 1, down: false)])
        doc.settings.trackpad.useMagicMouse = false
        reload()
        _ = eframe([(1, 0.5, 0.5)], kind: .magicMouse)
        XCTAssertTrue(eframe([], kind: .magicMouse).commands.isEmpty, "a surface that's switched off")
    }
}

final class TouchEditingTests: XCTestCase {
    func testEveryKindRoundTrips() {
        for k in TouchKind.allCases {
            let g = k.sample
            XCTAssertEqual(g.kind, k, "\(k)")
            XCTAssertEqual(k.make(g.params), g, "\(k)")
            XCTAssertTrue(TouchKind.categories.contains(k.category))
            XCTAssertFalse(g.label.isEmpty)
        }
        var p = TouchParams(); p.fingers = 9
        XCTAssertEqual(TouchKind.tap.make(p), .tap(11), "six or more fingers is the whole hand")
        XCTAssertEqual(TouchKind.clickHarder.make({ var q = TouchParams(); q.fingers = 2; q.side = .middle; return q }()), .clickHarder(2, .left))
    }
}
