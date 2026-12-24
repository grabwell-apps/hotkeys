import CoreGraphics
import XCTest
@testable import HotkeyCore

/// M7: placements and their cycle, gaps, other displays, exact frames, nudge and grow, neighbours, tiling, drag
/// snapping (edges, drawn areas, the layout strip, other windows), Rectangle import, and old files.
final class WindowTests: XCTestCase {
    let screen = CGRect(x: 0, y: 25, width: 1440, height: 875)
    let win = CGRect(x: 100, y: 100, width: 600, height: 400)

    func testPlacementsFillTheirShareOfTheScreen() {
        XCTAssertEqual(WindowMath.frame(.maximize, window: win, screen: screen), screen)
        XCTAssertEqual(WindowMath.frame(.leftHalf, window: win, screen: screen), CGRect(x: 0, y: 25, width: 720, height: 875))
        XCTAssertEqual(WindowMath.frame(.rightHalf, window: win, screen: screen), CGRect(x: 720, y: 25, width: 720, height: 875))
        XCTAssertEqual(WindowMath.frame(.bottomRight, window: win, screen: screen).origin, CGPoint(x: 720, y: 462.5).applying(.identity).integralPoint)
        XCTAssertEqual(WindowMath.frame(.lastThird, window: win, screen: screen).minX, 960)
        XCTAssertEqual(WindowMath.frame(.center, window: win, screen: screen), CGRect(x: 420, y: 263, width: 600, height: 400))
        let tall = WindowMath.frame(.maximizeHeight, window: win, screen: screen)
        XCTAssertEqual(tall, CGRect(x: 100, y: 25, width: 600, height: 875), "full height keeps x and width")
        for p in WindowPlacement.allCases {
            let f = WindowMath.frame(p, window: win, screen: screen)
            XCTAssertTrue(screen.contains(f), "\(p) stays on screen")
            XCTAssertFalse(p.group.isEmpty)
        }
    }

    func testGapsOnInnerEdgesAndScreenEdges() {
        let l = WindowMath.frame(.leftHalf, window: win, screen: screen, gap: 10)
        let r = WindowMath.frame(.rightHalf, window: win, screen: screen, gap: 10)
        XCTAssertEqual(r.minX - l.maxX, 10, "the gap sits between them")
        XCTAssertEqual(l.minX, 0, "no inner gap on the screen edge")
        let e = WindowMath.frame(.maximize, window: win, screen: screen, screenGap: 8)
        XCTAssertEqual(e, screen.insetBy(dx: 8, dy: 8))
    }

    func testPressingAgainStepsThroughSizes() {
        let half = WindowMath.frame(.leftHalf, window: win, screen: screen)
        XCTAssertEqual(WindowMath.cycled(.leftHalf, window: win, screen: screen), .leftHalf, "not there yet: first size")
        XCTAssertEqual(WindowMath.cycled(.leftHalf, window: half, screen: screen), .firstTwoThirds)
        let twoThirds = WindowMath.frame(.firstTwoThirds, window: win, screen: screen)
        XCTAssertEqual(WindowMath.cycled(.leftHalf, window: twoThirds, screen: screen), .firstThird)
        let third = WindowMath.frame(.firstThird, window: win, screen: screen)
        XCTAssertEqual(WindowMath.cycled(.leftHalf, window: third, screen: screen), .leftHalf, "round again")
        XCTAssertEqual(WindowMath.cycled(.topLeft, window: win, screen: screen), .topLeft, "quarters don't cycle")
    }

    func testOtherDisplays() {
        let big = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        XCTAssertEqual(WindowMath.screenIndex(of: win, screens: [screen, big]), 0)
        XCTAssertEqual(WindowMath.screenIndex(of: CGRect(x: 1400, y: 100, width: 600, height: 400), screens: [screen, big]), 1, "mostly on the second")
        XCTAssertEqual(WindowMath.screenIndex(of: CGRect(x: 5000, y: 100, width: 10, height: 10), screens: [screen, big]), 1, "off screen: the nearest")
        XCTAssertEqual(WindowMath.toScreen(win, from: screen, to: big, fit: .maximize), big)
        let c = WindowMath.toScreen(win, from: screen, to: big, fit: .center)
        XCTAssertEqual(c.size, win.size); XCTAssertEqual(c.midX, big.midX, accuracy: 1)
        let k = WindowMath.toScreen(win, from: screen, to: big, fit: .keepRelative)
        XCTAssertTrue(big.contains(k))
        XCTAssertEqual(k.width, (600 * 1920 / 1440).rounded(), accuracy: 1, "scaled to the new screen")
    }

    func testExactPlaceAndSize() {
        var e = ExactFrame()
        e.anchor = .topRight; e.width = 800; e.height = 50; e.sizeUnit = .points
        XCTAssertEqual(WindowMath.exact(e, window: win, screen: screen), CGRect(x: 640, y: 25, width: 800, height: 50))
        e.anchor = .keep; e.width = 50; e.height = nil; e.sizeUnit = .percentOfScreen
        XCTAssertEqual(WindowMath.exact(e, window: win, screen: screen), CGRect(x: 100, y: 100, width: 720, height: 400))
        e.anchor = .bottomLeft; e.width = nil; e.offsetX = 10; e.offsetY = -10
        XCTAssertEqual(WindowMath.exact(e, window: win, screen: screen), CGRect(x: 10, y: 490, width: 600, height: 400))
        e.width = 5000; e.sizeUnit = .points
        XCTAssertEqual(WindowMath.exact(e, window: win, screen: screen).width, 1440, "never wider than the screen")
        XCTAssertFalse(e.label.isEmpty)
    }

    func testExactFillTheRest() {
        var e = ExactFrame()
        e.anchor = .keep; e.fillRest = true; e.height = 300
        XCTAssertEqual(WindowMath.exact(e, window: win, screen: screen), CGRect(x: 100, y: 100, width: 1340, height: 300), "blank width: to the right edge")
        e.anchor = .bottomRight; e.width = 400; e.height = nil
        XCTAssertEqual(WindowMath.exact(e, window: win, screen: screen), CGRect(x: 1040, y: 25, width: 400, height: 875), "from the bottom: up to the top")
        e.fillRest = false
        XCTAssertEqual(WindowMath.exact(e, window: win, screen: screen).height, 400, "off: the blank side keeps its size")
        e.fillRest = true; e.screen = .pointer
        XCTAssertTrue(e.label.contains("filling the rest") && e.label.contains("pointer"))
    }

    func testGrowShrinkAndNudge() {
        XCTAssertEqual(WindowMath.grow(win, by: 30, screen: screen), CGRect(x: 70, y: 70, width: 660, height: 460))
        XCTAssertEqual(WindowMath.grow(win, by: -30, screen: screen), CGRect(x: 130, y: 130, width: 540, height: 340))
        let tiny = CGRect(x: 100, y: 100, width: 130, height: 90)
        XCTAssertEqual(WindowMath.grow(tiny, by: -30, screen: screen), tiny, "stops before it gets too small")
        XCTAssertEqual(WindowMath.grow(CGRect(x: 0, y: 25, width: 600, height: 400), by: 30, screen: screen).minX, 0, "kept on screen")
        XCTAssertEqual(WindowMath.nudge(win, .right, by: 30, screen: screen).minX, 130)
        XCTAssertEqual(WindowMath.nudge(CGRect(x: 5, y: 100, width: 600, height: 400), .left, by: 30, screen: screen).minX, 0, "stops at the edge")
        XCTAssertEqual(WindowMath.nudge(win, .up, by: 100, screen: screen).minY, 25)
    }

    func testNeighbourInADirection() {
        let others = [CGRect(x: 800, y: 100, width: 400, height: 400), CGRect(x: 800, y: 600, width: 400, height: 200),
                      CGRect(x: 100, y: 600, width: 600, height: 200), CGRect(x: 1300, y: 120, width: 100, height: 100)]
        XCTAssertEqual(WindowMath.neighbour(of: win, among: others, .right), 0, "straight ahead beats further or diagonal")
        XCTAssertEqual(WindowMath.neighbour(of: win, among: others, .down), 2)
        XCTAssertNil(WindowMath.neighbour(of: win, among: others, .left))
        XCTAssertNil(WindowMath.neighbour(of: win, among: others, .up))
    }

    func testTileColumnsThenGrid() {
        XCTAssertEqual(WindowMath.tile(0, screen: screen), [])
        let two = WindowMath.tile(2, screen: screen)
        XCTAssertEqual(two.map(\.width), [720, 720]); XCTAssertEqual(two[1].minX, 720)
        let three = WindowMath.tile(3, screen: screen, gap: 10)
        XCTAssertEqual(three[1].minX - three[0].maxX, 10, accuracy: 1)
        let five = WindowMath.tile(5, screen: screen)
        XCTAssertEqual(five.count, 5)
        XCTAssertEqual(Set(five.map(\.minY)).count, 2, "3 + 2 in two rows")
        XCTAssertEqual(five[3].width, 720, "the last row shares its full width")
        for f in five { XCTAssertTrue(screen.insetBy(dx: -1, dy: -1).contains(f)) }
    }

    func testDragSnapZones() {
        XCTAssertEqual(SnapZones.placement(at: CGPoint(x: 1, y: 400), screen: screen), .leftHalf)
        XCTAssertEqual(SnapZones.placement(at: CGPoint(x: 1439, y: 400), screen: screen), .rightHalf)
        XCTAssertEqual(SnapZones.placement(at: CGPoint(x: 1, y: 40), screen: screen), .topLeft)
        XCTAssertEqual(SnapZones.placement(at: CGPoint(x: 1439, y: 890), screen: screen), .bottomRight)
        XCTAssertEqual(SnapZones.placement(at: CGPoint(x: 700, y: 26), screen: screen), .maximize)
        XCTAssertEqual(SnapZones.placement(at: CGPoint(x: 700, y: 899), screen: screen), .centerThird)
        XCTAssertEqual(SnapZones.placement(at: CGPoint(x: 300, y: 899), screen: screen), .firstThird)
        XCTAssertNil(SnapZones.placement(at: CGPoint(x: 700, y: 400), screen: screen))
    }

    func testDrawnSnapAreas() {
        var a = SnapArea(name: "Top middle", zone: CGRect(x: 0.4, y: 0, width: 0.2, height: 0.1), target: CGRect(x: 0.2, y: 0, width: 0.6, height: 1))
        let p = CGPoint(x: 720, y: 50)
        XCTAssertEqual(SnapZones.area(at: p, screen: screen, areas: [a], held: [], app: nil)?.name, "Top middle")
        XCTAssertNil(SnapZones.area(at: CGPoint(x: 100, y: 50), screen: screen, areas: [a], held: [], app: nil))
        XCTAssertEqual(SnapZones.frame(a, screen: screen), CGRect(x: 288, y: 25, width: 864, height: 875))
        a.mods = Mods.bits(.option, .either)
        XCTAssertNil(SnapZones.area(at: p, screen: screen, areas: [a], held: [], app: nil), "needs ⌥ held")
        XCTAssertNotNil(SnapZones.area(at: p, screen: screen, areas: [a], held: Mods.bits(.option, .left), app: nil), "either side")
        a.mods = []; a.scope = AppScope(.only, [AppRef(bundleID: "com.apple.Safari", name: "Safari")])
        XCTAssertNil(SnapZones.area(at: p, screen: screen, areas: [a], held: [], app: RunningApp(bundleID: "com.apple.TextEdit", name: "TextEdit")))
        XCTAssertNotNil(SnapZones.area(at: p, screen: screen, areas: [a], held: [], app: RunningApp(bundleID: "com.apple.Safari", name: "Safari")))
    }

    func testLayoutStrip() {
        let tiles = SnapMenu.tiles(screen)
        XCTAssertEqual(tiles.count, SnapMenu.placements.count)
        XCTAssertEqual((tiles.first!.1.minX + tiles.last!.1.maxX) / 2, screen.midX, accuracy: 1, "centred")
        XCTAssertTrue(SnapMenu.isNear(CGPoint(x: 700, y: 60), screen))
        XCTAssertFalse(SnapMenu.isNear(CGPoint(x: 700, y: 300), screen))
        let t = tiles[2]
        XCTAssertEqual(SnapMenu.placement(at: CGPoint(x: t.1.midX, y: t.1.midY), screen), t.0)
        XCTAssertNil(SnapMenu.placement(at: CGPoint(x: 5, y: 50), screen))
    }

    func testSnapToOtherWindows() {
        let other = CGRect(x: 800, y: 100, width: 400, height: 400)
        let near = CGRect(x: 192, y: 150, width: 600, height: 300)
        XCTAssertEqual(WindowMath.snapToWindows(near, others: [other], distance: 12).maxX, 800, "right edge meets its left edge")
        let far = CGRect(x: 150, y: 150, width: 600, height: 300)
        XCTAssertEqual(WindowMath.snapToWindows(far, others: [other], distance: 12), far, "too far: unchanged")
        let below = CGRect(x: 805, y: 508, width: 300, height: 200)
        let s = WindowMath.snapToWindows(below, others: [other], distance: 12)
        XCTAssertEqual(s.minY, 500); XCTAssertEqual(s.minX, 800, "left edges line up too")
    }

    func testStageManagerStrip() {
        XCTAssertEqual(WindowMath.usable(screen, stageManager: false, strip: 180), screen)
        XCTAssertEqual(WindowMath.usable(screen, stageManager: true, strip: 180), CGRect(x: 180, y: 25, width: 1260, height: 875))
    }

    func testRectangleImport() throws {
        let json = """
        {"shortcuts": {"leftHalf": {"keyCode": 123, "modifierFlags": 786432},
                       "nextDisplay": {"keyCode": 124, "modifierFlags": 1835008},
                       "somethingNew": {"keyCode": 1, "modifierFlags": 786432},
                       "maximize": {"keyCode": -1, "modifierFlags": 0}}, "other": 1}
        """
        let list = try XCTUnwrap(RectangleImport.shortcuts(Data(json.utf8)))
        XCTAssertEqual(list.map(\.0), ["leftHalf", "nextDisplay"], "unknown names and cleared shortcuts are skipped")
        XCTAssertEqual(list[0].1, .place(.leftHalf))
        XCTAssertEqual(list[0].2, Combo(code: 123, [.control, .option]))
        XCTAssertEqual(list[1].2, Combo(code: 124, [.control, .option, .command]))
        XCTAssertNil(RectangleImport.shortcuts(Data("[1,2]".utf8)))
    }

    func testWindowCommandsRoundTripAndSummaries() throws {
        var e = ExactFrame(); e.width = 50
        let all: [WindowCommand] = [.place(.leftHalf), .display(.next, .center), .restore, .state(.gather), .exact(e), .grow(false),
                                    .nudge(.up), .moveWithPointer(.toggle), .resizeWithPointer(.on), .saveLayout("Work"), .restoreLayout(UUID()),
                                    .saveFrame(2), .restoreFrame(2), .tile, .native(.leftAndRight), .focus(.direction(.up)), .remember(1),
                                    .returnTo(1), .toSpace(.number(3)), .focusFollowsMouse(.off), .stageManager(.toggle), .keepOnTop(.on)]
        for c in all {
            let back = try JSONDecoder().decode(WindowCommand.self, from: JSONEncoder().encode(c))
            XCTAssertEqual(back, c)
            XCTAssertFalse(c.summary.isEmpty)
        }
        XCTAssertTrue(WindowCommand.place(.center).needsWindow)
        XCTAssertFalse(WindowCommand.tile.needsWindow, "tile acts on the front app")
        XCTAssertEqual(NativeTile.fill.menuPath, ["Window", "Fill"])
        XCTAssertEqual(FocusMove.direction(.up).label, "Window above")
    }

    func testOldFilesLoadWithWindowFields() throws {
        let d = Document.fresh()
        var json = try JSONSerialization.jsonObject(with: Store.encoder().encode(d)) as! [String: Any]
        json.removeValue(forKey: "windowLayouts")
        var settings = json["settings"] as! [String: Any]
        settings.removeValue(forKey: "windows")
        json["settings"] = settings
        let back = try Store.decode(JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(back.settings.windows, WindowSettings())
        XCTAssertTrue(back.windowLayouts.isEmpty)
        XCTAssertFalse(back.settings.windows.snapByDragging, "drag snapping starts off (macOS 15 has its own)")
    }
}

private extension CGPoint {
    var integralPoint: CGPoint { CGPoint(x: x.rounded(.down), y: y.rounded(.down)) }
}
