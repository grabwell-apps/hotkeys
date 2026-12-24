import XCTest
import CoreGraphics
@testable import HotkeyCore

/// M9: mouse triggers (phases, double clicks, drags, gestures, chords, wheel), held-back clicks replayed, debounce,
/// swapped buttons, back/forward, hold to scroll and autoscroll, hot corners and edges, scroll shaping and smoothing.
final class MouseTests: XCTestCase {
    var doc = Document.fresh()
    var engine = Engine()
    var t: TimeInterval = 100
    let at = CGPoint(x: 500, y: 400)

    override func setUp() {
        engine.mouseScreens = MouseScreens(frames: [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: 1440, y: 0, width: 1920, height: 1080)],
                                           notches: [CGRect(x: 620, y: 0, width: 200, height: 32)])
        engine.systemDoubleClick = 0.4
    }
    func reload() { engine.load(doc, timing: Timing()) }

    @discardableResult
    func item(_ m: MouseTrigger) -> UUID {
        var it = Item(name: "m", group: doc.groups[0].id)
        it.triggers = [Trigger(.mouse(m))]
        it.actions = [ActionStep(.typeText("x"))]
        doc.items.append(it)
        return it.id
    }
    @discardableResult
    func edge(_ z: EdgeTrigger) -> UUID {
        var it = Item(name: "e", group: doc.groups[0].id)
        it.triggers = [Trigger(.screenEdge(z))]
        it.actions = [ActionStep(.typeText("x"))]
        doc.items.append(it)
        return it.id
    }
    func ev(_ k: MouseEvent.Kind, _ b: Int = 0, at p: CGPoint? = nil, dt: TimeInterval = 0.05, mods: Mods = []) -> MouseDecision {
        t += dt
        return engine.handleMouse(MouseEvent(k, button: b, at: p ?? at, flags: mods.cgFlags, time: t))
    }
    func scroll(_ y: Double, _ x: Double = 0, mods: Mods = []) -> MouseDecision {
        t += 0.05
        var e = MouseEvent(.scroll, at: at, flags: mods.cgFlags, time: t); e.scrollY = y; e.scrollX = x
        return engine.handleMouse(e)
    }
    func fired(_ d: MouseDecision) -> [UUID] { d.commands.compactMap { if case .fire(let f) = $0 { return f.item }; return nil } }
    func tick(_ dt: TimeInterval) -> [UUID] { t += dt; return engine.tick(t).compactMap { if case .fire(let f) = $0 { return f.item }; return nil } }

    func testClickFiresOnQuickReleaseAndSwallows() {
        let id = item(MouseTrigger(2, .click)); reload()
        XCTAssertTrue(engine.mouseNeeds.buttons)
        let down = ev(.down, 2)
        XCTAssertFalse(down.pass, "the press is held back (H-A6.7)")
        let up = ev(.up, 2)
        XCTAssertEqual(fired(up), [id], "a quick release is a click (H-A6.3)")
        XCTAssertFalse(up.pass); XCTAssertNil(up.replacement)
        XCTAssertTrue(ev(.down, 0).pass, "other buttons are left alone")
    }

    func testPassThroughAndPress() {
        let id = item({ var m = MouseTrigger(3, .press); m.passThrough = true; return m }()); reload()
        let d = ev(.down, 3)
        XCTAssertTrue(d.pass, "pass-through lets the click go too (H-A6.7)")
        XCTAssertEqual(fired(d), [id], "fires on press")
    }

    func testLongPressAndReplayWhenNothingMatches() {
        let long = item(MouseTrigger(1, .long)); reload()
        _ = ev(.down, 1)
        XCTAssertEqual(tick(0.6), [long], "held past the long-press time (H-A6.3)")
        XCTAssertFalse(ev(.up, 1).pass, "its release is swallowed")
        _ = ev(.down, 1)
        let up = ev(.up, 1, dt: 0.1)
        XCTAssertEqual(up.replacement?.map(\.kind), [.down, .up], "a quick click with only a long-press item: the click is replayed")
        XCTAssertEqual(up.replacement?.first?.button, 1)
    }

    func testReleaseAfterLong() {
        let id = item(MouseTrigger(1, .releaseAfterLong)); reload()
        _ = ev(.down, 1)
        XCTAssertTrue(tick(0.6).isEmpty)
        XCTAssertEqual(fired(ev(.up, 1)), [id])
    }

    func testDoubleAndTripleClicks() {
        let dbl = item(MouseTrigger(0, .double)); reload()
        XCTAssertTrue(ev(.down, 0).pass, "the first click of a double reaches the app")
        XCTAssertTrue(ev(.up, 0).pass)
        let second = ev(.down, 0, dt: 0.1)
        XCTAssertEqual(fired(second), [dbl], "the second fires it (H-A6.2)")
        XCTAssertFalse(second.pass)
        XCTAssertFalse(ev(.up, 0).pass)
        _ = ev(.down, 0, dt: 1); _ = ev(.up, 0)
        XCTAssertTrue(fired(ev(.down, 0, dt: 0.6)).isEmpty, "too slow: not a double")
    }

    func testClickWaitsForDouble() {
        let one = item(MouseTrigger(2, .click)), two = item(MouseTrigger(2, .double)); reload()
        _ = ev(.down, 2); XCTAssertTrue(fired(ev(.up, 2)).isEmpty, "the click waits to see if a second comes")
        XCTAssertEqual(tick(0.5), [one], "none came: the click")
        _ = ev(.down, 2); _ = ev(.up, 2)
        XCTAssertEqual(fired(ev(.down, 2, dt: 0.1)), [two], "a second click: the double, not the click")
        _ = ev(.up, 2)
        XCTAssertTrue(tick(0.5).isEmpty)
    }

    func testDragDirectionsOnceAndRepeating() {
        let right = item(MouseTrigger(1, .drag(.right, continuous: false)))
        let down = item(MouseTrigger(1, .drag(.down, continuous: true))); reload()
        _ = ev(.down, 1)
        XCTAssertTrue(fired(ev(.dragged, 1, at: CGPoint(x: 505, y: 400))).isEmpty, "under the drag distance")
        XCTAssertEqual(fired(ev(.dragged, 1, at: CGPoint(x: 530, y: 402))), [right], "dragged right (H-A6.4)")
        XCTAssertTrue(fired(ev(.dragged, 1, at: CGPoint(x: 560, y: 402))).isEmpty, "once per press")
        XCTAssertFalse(ev(.up, 1).pass, "the click doesn't happen after a drag")
        _ = ev(.down, 1)
        let d = ev(.dragged, 1, at: CGPoint(x: 500, y: 490))
        XCTAssertEqual(fired(d), [down, down], "continuous: once per 40 points")
    }

    func testDragWithoutDragItemsReleasesThePress() {
        item(MouseTrigger(0, .click, mods: .leftCommand)); reload()
        _ = ev(.down, 0, mods: .leftCommand)
        let d = ev(.dragged, 0, at: CGPoint(x: 540, y: 400), mods: .leftCommand)
        XCTAssertEqual(d.before.map(\.kind), [.down], "the held-back press goes out so the drag works")
        XCTAssertTrue(d.pass)
        XCTAssertTrue(ev(.up, 0, mods: .leftCommand).pass)
    }

    func testDrawnGestures() {
        let dr = item(MouseTrigger(1, .gesture("↓→"))); reload()
        _ = ev(.down, 1)
        for p in [CGPoint(x: 500, y: 440), CGPoint(x: 500, y: 480), CGPoint(x: 540, y: 482), CGPoint(x: 590, y: 484)] { _ = ev(.dragged, 1, at: p) }
        XCTAssertEqual(fired(ev(.up, 1)), [dr], "down then right (H-A6.14)")
        _ = ev(.down, 1); _ = ev(.dragged, 1, at: CGPoint(x: 500, y: 300))
        let up = ev(.up, 1)
        XCTAssertTrue(fired(up).isEmpty, "another shape: nothing")
        var g = GestureRecognizer(segment: 30); g.begin(.zero)
        for p in [CGPoint(x: 0, y: -40), CGPoint(x: -40, y: -40), CGPoint(x: -40, y: 0)] { g.add(p) }
        XCTAssertEqual(g.path, "ULD")
        XCTAssertEqual(GestureRecognizer.normalise("↑ ← ↓"), "ULD")
    }

    func testChordsAndHeldKey() {
        let chord = item({ var m = MouseTrigger(0, .press); m.alsoHeld = 1; return m }())
        let withKey = item({ var m = MouseTrigger(2, .press); m.withKey = .code(49); return m }())
        item(MouseTrigger(1, .click)); reload()
        _ = ev(.down, 1)
        XCTAssertEqual(fired(ev(.down, 0)), [chord], "right held, then left (H-A6.5)")
        _ = ev(.up, 0)
        let up = ev(.up, 1)
        XCTAssertTrue(fired(up).isEmpty && up.replacement == nil, "the held button doesn't click afterwards")
        XCTAssertTrue(fired(ev(.down, 2)).isEmpty, "the key isn't held")
        _ = ev(.up, 2)
        t += 0.01; _ = engine.handle(KeyEvent(.down, .code(49), time: t))
        XCTAssertEqual(fired(ev(.down, 2)), [withKey], "Space held + middle button")
    }

    func testChordBaseButtonIsHeldBackAndPlacesBeatAnywhere() {
        let chord = item({ var m = MouseTrigger(0, .press); m.alsoHeld = 1; return m }()); reload()
        XCTAssertFalse(ev(.down, 1).pass, "a button that starts chords is held back, even with no items of its own")
        XCTAssertEqual(fired(ev(.down, 0)), [chord])
        _ = ev(.up, 0)
        let up = ev(.up, 1)
        XCTAssertTrue(!up.pass && up.replacement == nil, "used in a chord: no right-click afterwards")
        _ = ev(.down, 1)
        XCTAssertEqual(ev(.up, 1).replacement?.count, 2, "pressed alone: its click goes through after all")
        doc.items = []
        let any = item(MouseTrigger(2, .click)), dock = item({ var m = MouseTrigger(2, .click); m.place = .dockIcon(nil); return m }()); reload()
        t += 0.05
        var e = MouseEvent(.down, button: 2, at: at, time: t); e.places = [.dockIcon("Mail")]
        _ = engine.handleMouse(e)
        XCTAssertEqual(fired(ev(.up, 2)), [dock], "on a Dock icon: the Dock item, not the anywhere one")
        _ = ev(.down, 2)
        XCTAssertEqual(fired(ev(.up, 2)), [any])
    }

    func testWheelTriggers() {
        let up = item(MouseTrigger(nil, .wheel(.up), mods: .leftOption))
        let held = item(MouseTrigger(1, .wheel(.down))); reload()
        XCTAssertTrue(engine.mouseNeeds.scroll)
        XCTAssertTrue(scroll(1).pass, "without ⌥: scrolls as usual")
        let d = scroll(1, mods: .leftOption)
        XCTAssertEqual(fired(d), [up], "⌥ + wheel up (H-A6.16)"); XCTAssertFalse(d.pass)
        _ = ev(.down, 1)
        XCTAssertEqual(fired(scroll(-1)), [held], "right button held + wheel down")
        let r = ev(.up, 1)
        XCTAssertTrue(r.replacement == nil && !r.pass, "no right-click after using it with the wheel")
    }

    func testPlaces() {
        let corner = item({ var m = MouseTrigger(0, .click); m.place = .corner(.topLeft); return m }())
        let notch = item({ var m = MouseTrigger(0, .click); m.place = .notch; return m }())
        let close = item({ var m = MouseTrigger(1, .click); m.place = .windowButton(.close); return m }()); reload()
        XCTAssertTrue(engine.mouseNeeds.lookupOnClick, "window-button items need look-ups")
        XCTAssertTrue(ev(.down, 0).pass, "in the middle of the screen: not a corner click")
        _ = ev(.up, 0)
        _ = ev(.down, 0, at: CGPoint(x: 1, y: 1))
        XCTAssertEqual(fired(ev(.up, 0, at: CGPoint(x: 1, y: 1))), [corner], "a click in a corner (H-A4.88)")
        _ = ev(.down, 0, at: CGPoint(x: 700, y: 10))
        XCTAssertEqual(fired(ev(.up, 0, at: CGPoint(x: 700, y: 10))), [notch], "a click on the notch (H-A4.89)")
        t += 0.05
        var e = MouseEvent(.down, button: 1, at: at, time: t); e.places = [.windowButton(.close)]
        XCTAssertFalse(engine.handleMouse(e).pass)
        XCTAssertEqual(fired(ev(.up, 1)), [close], "a right-click on the red button (H-A4.91)")
        XCTAssertTrue(MousePlace.dockIcon(nil).matches([.dockIcon("Safari")]) && MousePlace.dockIcon("safari").matches([.dockIcon("Safari")])
                      && !MousePlace.dockIcon("Mail").matches([.dockIcon("Safari")]), "Dock icons by name or any (H-A4.92)")
    }

    func testScreenPlaces() {
        let s = engine.mouseScreens
        XCTAssertEqual(Set(s.places(at: CGPoint(x: 0, y: 0)).map { "\($0)" }), Set([MousePlace.edge(.left), .edge(.up), .corner(.topLeft), .menuBar].map { "\($0)" }))
        XCTAssertFalse(s.places(at: CGPoint(x: 1439, y: 500)).contains(.edge(.right)), "the edge shared with the second screen isn't an edge")
        XCTAssertTrue(s.places(at: CGPoint(x: 1439, y: 899)).contains(.edge(.down)), "its bottom is")
        XCTAssertTrue(s.places(at: CGPoint(x: 3359, y: 1079)).contains(.corner(.bottomRight)), "the far corner of the second screen")
        XCTAssertTrue(s.places(at: CGPoint(x: 700, y: 5)).contains(.notch))
    }

    func testHotCornersWithDelayAndLeaving() {
        let enter = edge(EdgeTrigger(.corner(.topRight)))
        let dwell = edge(EdgeTrigger(.corner(.bottomLeft), delayMs: 500))
        let leave = edge(EdgeTrigger(.menuBar, leaving: true)); reload()
        XCTAssertTrue(engine.mouseNeeds.moves)
        XCTAssertEqual(fired(ev(.moved, at: CGPoint(x: 1439, y: 0))).filter { $0 != leave }, [], "the shared edge: not a corner")
        XCTAssertEqual(fired(ev(.moved, at: CGPoint(x: 3359, y: 0))), [enter], "the far top-right corner (H-A4.87)")
        XCTAssertEqual(fired(ev(.moved, at: CGPoint(x: 3000, y: 300))), [leave], "moving away from the menu bar")
        _ = ev(.moved, at: CGPoint(x: 0, y: 899))
        XCTAssertTrue(tick(0.2).isEmpty, "not yet")
        XCTAssertEqual(tick(0.4), [dwell], "after staying 500 ms")
        _ = ev(.moved, at: CGPoint(x: 400, y: 400)); _ = ev(.moved, at: CGPoint(x: 0, y: 899)); _ = ev(.moved, at: CGPoint(x: 400, y: 400))
        XCTAssertTrue(tick(1).isEmpty, "left before the delay: nothing")
    }

    func testDebounceSwapAndBackForward() {
        doc.settings.mouse.debounceMs = 60
        reload()
        _ = ev(.down, 0); _ = ev(.up, 0)
        let bounce = ev(.down, 0, dt: 0.02)
        XCTAssertFalse(bounce.pass, "a second press 20 ms after a release is a bounce (H-A6.11)")
        XCTAssertFalse(ev(.up, 0, dt: 0.01).pass, "and so is its release")
        XCTAssertTrue(ev(.down, 0, dt: 0.2).pass)
        _ = ev(.up, 0)
        doc.settings.mouse = MouseSettings(); doc.settings.mouse.swapButtons = true; reload()
        XCTAssertEqual(ev(.down, 0).button, 1, "swapped: left acts as right (H-A6.9)")
        XCTAssertEqual(ev(.up, 0).button, 1)
        doc.settings.mouse = MouseSettings(); doc.settings.mouse.backForward = .both; reload()
        let back = ev(.down, 3)
        XCTAssertFalse(back.pass)
        XCTAssertEqual(back.commands, [.post([Synth(.down, .code(33), .leftCommand), Synth(.up, .code(33), .leftCommand)])], "side button = ⌘[ (H-A6.10)")
        XCTAssertFalse(ev(.up, 3).pass)
        doc.settings.mouse.backForward = .back; reload()
        XCTAssertTrue(ev(.down, 4).pass, "forward left alone")
    }

    func testHoldToScrollAndAutoscroll() {
        doc.settings.mouse.holdToScrollButton = 3; doc.settings.mouse.autoscrollButton = 2; reload()
        XCTAssertFalse(ev(.down, 3).pass)
        let m = ev(.dragged, 3, at: CGPoint(x: 500, y: 420))
        XCTAssertEqual(m.commands, [.pointer(.scroll(dx: 0, dy: -20))], "moving scrolls (H-A6.25)")
        XCTAssertEqual(m.warp, at, "and the pointer stays put")
        XCTAssertNil(ev(.up, 3).replacement, "no click after scrolling")
        _ = ev(.down, 3)
        XCTAssertEqual(ev(.up, 3).replacement?.count, 2, "pressed without moving: an ordinary click")
        _ = ev(.down, 2)
        XCTAssertEqual(ev(.up, 2).commands, [.pointer(.autoscroll(at))], "middle click: autoscroll on (H-A6.24)")
        XCTAssertEqual(engine.autoscrollAnchor, at)
        let stop = ev(.down, 0)
        XCTAssertEqual(stop.commands, [.pointer(.autoscroll(nil))], "any click ends it"); XCTAssertFalse(stop.pass)
        XCTAssertFalse(ev(.up, 0).pass)
        _ = ev(.down, 2)
        XCTAssertEqual(ev(.dragged, 2, at: CGPoint(x: 500, y: 450)).commands, [.pointer(.autoscroll(at))], "hold and drag: autoscroll while held")
        XCTAssertEqual(ev(.up, 2).commands, [.pointer(.autoscroll(nil))])
    }

    func testPausedAndDisabledGroupsDoNothing() {
        item(MouseTrigger(2, .click)); reload()
        engine.enabled = false
        XCTAssertTrue(ev(.down, 2).pass)
        XCTAssertTrue(fired(ev(.up, 2)).isEmpty)
    }

    func testDisplays() {
        XCTAssertEqual(MouseTrigger(1, .double, mods: .leftCommand).display, "⌘Right ×2")
        XCTAssertEqual(MouseTrigger(nil, .wheel(.up)).display, "Wheel ↑")
        XCTAssertEqual(MouseTrigger(1, .gesture("DR")).display, "Right draw ↓→")
        XCTAssertTrue(EdgeTrigger(.corner(.topLeft), delayMs: 300).display.contains("300 ms"))
        XCTAssertEqual(PointerAction.click(button: 1, count: 2, mods: [], phase: .click).summary, "Double-click right")
        XCTAssertTrue(PointerAction.move(.left, .normal, held: true).wantsRelease)
    }

    // MARK: Scroll shaping

    func testScrollShaping() {
        var s = MouseSettings()
        var sh = ScrollShaper()
        XCTAssertEqual(sh.shape(ScrollInput(lineY: 1, time: 1), s), .pass, "nothing set: as macOS does it")
        s.reverseVertical = true
        XCTAssertEqual(sh.shape(ScrollInput(lineY: 1, time: 2), s).lineY, -1, "reversed for the mouse (H-A6.17)")
        XCTAssertEqual(sh.shape(ScrollInput(lineY: 1, pointY: 5, continuous: true, time: 3), s), .pass, "trackpads keep their direction")
        s.reverseVertical = false; s.scrollMode = .lines; s.linesPerNotch = 5; s.scrollAcceleration = false
        XCTAssertEqual(sh.shape(ScrollInput(lineY: -1, time: 4), s).lineY, -5, "lines per notch (H-A6.18)")
        s.scrollMode = .smooth
        let r = sh.shape(ScrollInput(lineY: 1, time: 5), s)
        XCTAssertEqual(r.smoothY, 60, "smooth: 60 points to animate (H-A6.19)")
        s.scrollModifiers = [ScrollModifier(.leftOption, .faster, factor: 4), ScrollModifier(.leftShift, .horizontal), ScrollModifier(.leftCommand, .zoom)]
        XCTAssertEqual(sh.shape(ScrollInput(lineY: 1, mods: .leftOption, time: 6), s).smoothY, 240, "⌥: faster (H-A6.20)")
        let side = sh.shape(ScrollInput(lineY: 1, mods: .leftShift, time: 7), s)
        XCTAssertEqual(side.smoothX, 60); XCTAssertEqual(side.smoothY, 0, "⇧: sideways")
        XCTAssertEqual(sh.shape(ScrollInput(lineY: -1, mods: .leftCommand, time: 8), s).kind, .zoom(-1), "⌘: zoom out")
        s.scrollModifiers = []; s.scrollAcceleration = true
        _ = sh.shape(ScrollInput(lineY: 1, time: 10), s)
        XCTAssertGreaterThan(sh.shape(ScrollInput(lineY: 1, time: 10.03), s).smoothY, 60, "fast turns go further")
        s.scrollExcludedApps = ["com.example.game"]
        XCTAssertEqual(sh.shape(ScrollInput(lineY: 1, app: "com.example.game", time: 11), s), .pass, "excluded apps are left alone")
        s = MouseSettings(); s.mirroringSmooth = true
        let m = sh.shape(ScrollInput(lineY: 1, app: ScrollShaper.mirroringApp, time: 12), s)
        XCTAssertTrue(m.smoothY > 0 && m.phases, "iPhone Mirroring: trackpad-style (H-A6.90)")
        s.devices = [MouseDeviceRule(name: "MX Master")]; s.devices[0].reverseVertical = true
        XCTAssertEqual(sh.shape(ScrollInput(lineY: 1, device: "Logitech MX Master 3", time: 13), s).lineY, -1, "per device (H-A6.34)")
        XCTAssertEqual(sh.shape(ScrollInput(lineY: 1, device: "Other", time: 14), s), .pass)
        sh.block = true
        XCTAssertEqual(sh.shape(ScrollInput(lineY: 1, time: 15), s), .swallow, "blocked (H-A5.164)")
        sh.block = false; sh.axisLock = .vertical
        let lock = sh.shape(ScrollInput(lineY: 1, lineX: 1, time: 16), s)
        XCTAssertEqual(lock.lineX, 0); XCTAssertEqual(lock.lineY, 1, "vertical only")
        s = MouseSettings(); s.swapWheels = true; sh.axisLock = nil
        XCTAssertEqual(sh.shape(ScrollInput(lineY: 1, time: 17), s).lineX, 1, "wheels swapped (H-A6.27)")
    }

    func testSmoothScrollerIsTimeBased() {
        var a = SmoothScroller(durationMs: 200), b = SmoothScroller(durationMs: 200)
        a.add(y: 100, x: 0); b.add(y: 100, x: 0)
        var sa = 0, sb = 0
        for _ in 0..<12 { sa += a.step(1.0 / 60).y }       // 200 ms at 60 Hz
        for _ in 0..<24 { sb += b.step(1.0 / 120).y }      // 200 ms at 120 Hz
        XCTAssertLessThan(abs(sa - sb), 3, "the same distance in the same time at any refresh rate (H-A6.22)")
        for _ in 0..<60 { sa += a.step(1.0 / 60).y }
        XCTAssertEqual(sa, 100, "all of it in the end"); XCTAssertTrue(a.idle)
        a.add(y: 50, x: 0); _ = a.step(0.01); a.add(y: -20, x: 0)
        XCTAssertEqual(a.remainingY, -20, "a turn the other way stops what's left")
    }

    func testMotionAndSpots() {
        XCTAssertEqual(PointerMotion.autoscroll(dx: 5, dy: -5).y, 0, "a dead zone round the anchor")
        XCTAssertLessThan(PointerMotion.autoscroll(dx: 0, dy: -100).y, 0, "above the anchor: scrolls up")
        XCTAssertEqual(PointerMotion.mouseKeys(.normal, heldFor: 3), 2000, "speeds up to 4×")
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800), win = CGRect(x: 100, y: 100, width: 400, height: 300)
        XCTAssertEqual(PointerSpot(.screenBottomRight, x: 10, y: 10).point(screen: screen, window: nil, element: nil), CGPoint(x: 990, y: 790))
        XCTAssertEqual(PointerSpot(.windowTopLeft, x: 50, y: 50, percent: true).point(screen: screen, window: win, element: nil), CGPoint(x: 300, y: 250))
        XCTAssertNil(PointerSpot(.defaultButton).point(screen: screen, window: win, element: nil), "no default button: nothing")
    }

    func testSettingsRoundTripAndOldFiles() throws {
        var d = Document.fresh()
        d.settings.mouse.scrollModifiers = [ScrollModifier(.leftOption, .zoom)]
        d.settings.mouse.devices = [MouseDeviceRule(name: "Mouse")]
        var it = Item(name: "g", group: d.groups[0].id)
        it.triggers = [Trigger(.mouse(MouseTrigger(1, .gesture("UD")))), Trigger(.screenEdge(EdgeTrigger(.dockIcon("Mail"))))]
        it.actions = [ActionStep(.pointer(.moveTo(PointerSpot(.windowCentre))))]
        d.items.append(it)
        let back = try JSONDecoder().decode(Document.self, from: JSONEncoder().encode(d))
        XCTAssertEqual(back, d)
    }
}
