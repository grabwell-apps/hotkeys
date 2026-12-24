import AppKit
import SwiftUI
import HotkeyCore

/// M7: window commands, drag snapping, snap areas and the layout strip, pointer modes, focus follows the pointer,
/// layouts, desktops and Stage Manager, on a fake desktop of two screens and three windows. Nothing on the Mac moves.
extension SelfTest {
    static func runM7(_ c: AppController) {
        let model = c.model
        guard let fake = c.windowManager.sys as? FakeWindowSystem else { return check(false, "fake window system in use") }
        let wm = c.windowManager!
        let globalID = model.doc.groups.first { $0.isGlobal }!.id
        let before = model.doc.items.map(\.id), groupsBefore = model.doc.groups.map(\.id)
        let ctrlOpt = Mods.bits(.control, .left).union(.bits(.option, .left))
        let ctrlOptShift = ctrlOpt.union(.bits(.shift, .left))
        @discardableResult
        func item(_ name: String, _ trigger: Trigger?, _ action: Action) -> UUID {
            let id = model.newItem(in: globalID)
            model.updateItem(id) { $0.name = name; $0.triggers = trigger.map { [$0] } ?? []; $0.actions = [ActionStep(action)] }
            return id
        }
        func frame(_ id: Int) -> CGRect { fake.wins.first { $0.ref.id == id }?.frame ?? .null }
        func move(_ id: Int, to r: CGRect) { if let k = fake.wins.firstIndex(where: { $0.ref.id == id }) { fake.wins[k].frame = r } }
        func setW(_ body: (inout WindowSettings) -> Void) { model.change { body(&$0.settings.windows) } }
        func run(_ cmd: WindowCommand, _ t: WindowTarget = .front) -> String? { wm.run(cmd, t) }
        let notes = 1, draft = 2, safari = 3
        fake.reset()

        begin("M7 placements")
        item("Left half", .hotkey(Combo(code: 123, [.control, .option])), .window(.place(.leftHalf), .front))
        item("Right half", .hotkey(Combo(code: 124, [.control, .option])), .window(.place(.rightHalf), .front))
        press(c.host, 123, ctrlOpt)
        expect("win Notes.txt 0,25 720×875", "⌃⌥← puts the front window on the left half of its screen's visible area (H-A5.71, H-A5.72)")
        press(c.host, 123, ctrlOpt)
        expect("win Notes.txt 0,25 960×875", "pressed again: two thirds (H-A5.73)")
        press(c.host, 123, ctrlOpt)
        expect("win Notes.txt 0,25 480×875", "and again: one third")
        setW { $0.cycleSizes = false }
        System.resetRecorded(); press(c.host, 124, ctrlOpt); press(c.host, 124, ctrlOpt)
        check(System.recorded.filter { $0.hasPrefix("win Notes.txt") } == ["win Notes.txt 720,25 720×875"] && frame(notes).width == 720,
              "with cycling off the same key keeps the same size (H-A5.73)")
        setW { $0.cycleSizes = true }
        System.resetRecorded()
        check(run(.restore) == nil, "restore runs")
        expect("win Notes.txt 0,25 480×875", "restore steps back through earlier frames; the press that changed nothing isn't a step (H-A5.75)")
        _ = run(.restore); _ = run(.restore); _ = run(.restore)
        check(frame(notes) == CGRect(x: 100, y: 100, width: 600, height: 400), "all the way back to where it started (H-A5.75)")
        check(run(.restore) != nil, "nothing left to restore: says so")
        setW { $0.gap = 10; $0.screenGap = 0 }
        System.resetRecorded(); _ = run(.place(.rightHalf))
        expect("win Notes.txt 725,25 715×875", "a gap between windows (H-A5.89)")
        setW { $0.gap = 0; $0.screenGap = 20 }
        System.resetRecorded(); _ = run(.place(.maximize))
        expect("win Notes.txt 20,45 1400×835", "a gap at the screen edges (H-A5.89)")
        setW { $0.screenGap = 0 }
        move(notes, to: CGRect(x: 100, y: 100, width: 600, height: 400))
        System.resetRecorded(); _ = run(.place(.center))
        expect("win Notes.txt 420,263 600×400", "centre keeps the size")
        _ = run(.place(.bottomRight), .titled(TextMatch(.contains, "Draft"), app: nil))
        check(frame(draft) == CGRect(x: 720, y: 462, width: 720, height: 438), "a window picked by its title (H-A5.71)")
        _ = run(.place(.topLeft), .index(2))
        check(frame(draft).origin == CGPoint(x: 0, y: 25), "the front app's second window")
        fake.pointerAt = CGPoint(x: 1700, y: 200)
        _ = run(.place(.maximize), .underPointer)
        check(frame(safari) == CGRect(x: 1440, y: 25, width: 1920, height: 1055), "the window under the pointer, on its own screen")

        begin("M7 displays, exact, grow, nudge")
        fake.reset(); fake.pointerAt = CGPoint(x: 700, y: 400)
        _ = run(.display(.next, .maximize))
        check(frame(notes) == CGRect(x: 1440, y: 25, width: 1920, height: 1055), "to the next display, filling it (H-A5.74)")
        _ = run(.display(.next, .center))
        check(CGRect(x: 0, y: 25, width: 1440, height: 875).contains(frame(notes)), "next again wraps round to the first")
        _ = run(.display(.previous, .keepRelative))
        check(frame(notes).minX >= 1440, "previous display")
        fake.areas = [fake.areas[0]]
        check(run(.display(.next, .center)) == L("There's only one display."), "one display: says so")
        fake.reset()
        var e = ExactFrame(); e.anchor = .topLeft; e.width = 50; e.sizeUnit = .percentOfScreen
        System.resetRecorded(); _ = run(.exact(e))
        expect("win Notes.txt 0,25 720×400", "exact place and size, in % of the screen (H-A5.78)")
        fake.reset(); fake.pointerAt = CGPoint(x: 2000, y: 500)
        var onPointer = ExactFrame(); onPointer.anchor = .topLeft; onPointer.screen = .pointer
        _ = run(.exact(onPointer))
        check(frame(notes).origin == CGPoint(x: 1440, y: 25), "an exact place on the pointer's screen (H-A5.78)")
        var rest = ExactFrame(); rest.anchor = .keep; rest.fillRest = true; rest.height = 200
        fake.reset(); _ = run(.exact(rest))
        check(frame(notes) == CGRect(x: 100, y: 100, width: 1340, height: 200), "a blank width fills the rest of the screen (H-A5.78)")
        fake.reset()
        System.resetRecorded(); _ = run(.grow(true))
        expect("win Notes.txt 70,70 660×460", "larger by the step on every side (H-A5.78)")
        _ = run(.grow(false))
        check(frame(notes) == CGRect(x: 100, y: 100, width: 600, height: 400), "smaller again")
        _ = run(.nudge(.right))
        check(frame(notes).minX == 130, "nudge by the step (H-A5.78)")
        setW { $0.step = 1000 }
        _ = run(.nudge(.left))
        check(frame(notes).minX == 0, "stops at the screen edge")
        setW { $0.step = 30 }

        begin("M7 fixed size and can't act")
        fake.reset()
        fake.wins[0].fixedSize = true
        _ = run(.place(.leftHalf))
        check(frame(notes).size == CGSize(width: 600, height: 400), "a fixed-size window keeps its size")
        check(abs(frame(notes).midX - 360) <= 1, "and is centred in the space instead (H-A5.72)")
        expect("hud This window has a fixed size", "says so")
        fake.wins = []
        System.resetRecorded()
        check(run(.place(.leftHalf)) == L("There's no window to act on."), "no window: an error for the log (H-A5.251)")
        expect("hud There's no window to act on.", "and a notice (H-A5.251)")
        check(run(.state(.minimize)) == L("There's no window to act on."), "state commands too, without failing")
        setW { $0.hudWhenCantAct = false }
        System.resetRecorded(); _ = run(.place(.leftHalf))
        check(!System.recorded.contains { $0.hasPrefix("hud") }, "the notice can be turned off")
        setW { $0.hudWhenCantAct = true }
        fake.reset()
        System.testAccessibility = false
        check(run(.place(.leftHalf)) == L("Window commands need Accessibility permission."), "needs Accessibility")
        System.testAccessibility = true

        begin("M7 window state")
        fake.reset()
        _ = run(.state(.minimize))
        expect("win minimise Notes.txt", "minimise (H-A5.76)")
        _ = run(.state(.unminimizeAll))
        expect("win unminimise Notes.txt", "bring back the app's minimised windows")
        _ = run(.state(.zoom)); expect("win zoom Notes.txt", "zoom")
        _ = run(.state(.fullScreen)); expect("win full screen on Notes.txt", "full screen")
        _ = run(.state(.hideApp)); expect("win hide app 101", "hide the app")
        _ = run(.state(.minimizeAllOfApp))
        check(fake.wins.filter { $0.ref.pid == 101 }.allSatisfy(\.minimized), "minimise all of the app's windows")
        fake.reset()
        _ = run(.state(.close), .titled(TextMatch(.contains, "Draft"), app: nil))
        expect("win close Draft.txt", "close")
        _ = run(.state(.closeOrQuit), .titled(TextMatch(.contains, "Start"), app: AppRef(bundleID: "com.apple.Safari", name: "Safari")))
        expect("win quit app 202", "close the last window: quits the app")
        fake.reset()
        _ = run(.state(.closeOrQuit))
        expect("win close Notes.txt", "with another window left: just closes")
        fake.reset()
        _ = run(.state(.gather))
        check(CGRect(x: 0, y: 0, width: 1440, height: 900).contains(frame(safari)), "gather brings windows onto the pointer's screen (H-A5.86)")
        check(frame(notes) == CGRect(x: 100, y: 100, width: 600, height: 400), "windows already there stay")
        fake.reset()
        _ = run(.state(.gatherMaximized))
        check(frame(safari) == CGRect(x: 0, y: 25, width: 1440, height: 875), "gather filling the screen")

        begin("M7 tile, focus, slots, desktops")
        fake.reset()
        System.resetRecorded(); _ = run(.tile)
        expect("win Notes.txt 0,25 720×875", "the app's windows side by side (H-A5.82)")
        expect("win Draft.txt 720,25 720×875", "both of them")
        check(frame(safari) == CGRect(x: 1600, y: 100, width: 900, height: 700), "other apps' windows stay")
        fake.reset()
        System.resetRecorded(); _ = run(.focus(.nextOfApp))
        expect("win raise Draft.txt", "next window of the app (H-A5.87)")
        _ = run(.focus(.direction(.right)))
        expect("win raise Start Page", "the window to the right (H-A5.87)")
        System.resetRecorded(); _ = run(.focus(.previousWindow))
        expect("win raise Draft.txt", "back to the window used before (H-A5.88)")
        check(run(.focus(.direction(.up))) != nil, "nothing above: says so")
        _ = run(.remember(1))
        expect("hud Window 1 remembered", "remember a window (H-A5.88)")
        _ = run(.state(.bringToFront), .titled(TextMatch(.contains, "Notes"), app: nil))
        System.resetRecorded(); _ = run(.returnTo(1))
        expect("win raise Draft.txt", "go back to it from anywhere")
        _ = run(.saveFrame(2))
        let saved = frame(draft)
        _ = run(.nudge(.down)); _ = run(.grow(true))
        _ = run(.restoreFrame(2))
        check(frame(draft) == saved, "a remembered place puts the window back (H-A5.81)")
        check(run(.restoreFrame(5)) != nil, "an empty slot says so")
        System.resetRecorded(); _ = run(.toSpace(.number(2)))
        expect("win to Desktop 2 Draft.txt", "to another desktop (H-A5.122)")
        _ = run(.toSpace(.right)); expect("win to the desktop to the right Draft.txt", "to the desktop on the right")
        check(run(.toSpace(.number(12))) == L("Desktops 1 to 9 only."), "desktops 1 to 9")
        System.resetRecorded(); _ = run(.keepOnTop(.toggle))
        expect("win pin Draft.txt", "keep a window on top: a floating copy (H-A5.81)")
        check(PinnedWindows.shared.isPinned(UInt32(draft)), "pinned")
        _ = run(.keepOnTop(.on))
        check(PinnedWindows.shared.count == 1, "pinning again doesn't add a second copy")
        _ = run(.keepOnTop(.toggle))
        check(!PinnedWindows.shared.isPinned(UInt32(draft)), "toggled off: unpinned")
        System.resetRecorded(); _ = run(.native(.fill))
        expect("menu Window > Fill", "macOS's own tiling commands through the Window menu (H-A4.15)")

        begin("M7 layouts")
        fake.reset()
        _ = run(.saveLayout("Work"))
        let layout = model.doc.windowLayouts.first { $0.name == "Work" }
        check(layout?.windows.count == 3, "save the layout of every window (H-A5.80)")
        expect("hud Layout “Work” saved (3 windows)", "says so")
        _ = run(.tile); move(safari, to: CGRect(x: 1500, y: 50, width: 400, height: 300))
        _ = run(.saveLayout("Work"))
        check(model.doc.windowLayouts.filter { $0.name == "Work" }.count == 1, "saving under the same name replaces it")
        fake.reset()
        if let id = layout?.id {
            check(wm.restoreLayout(id) == nil, "restore runs")
            check(frame(notes) == CGRect(x: 0, y: 25, width: 720, height: 875) && frame(safari) == CGRect(x: 1500, y: 50, width: 400, height: 300),
                  "restore puts each window back by app and title (H-A5.80)")
            fake.wins.removeAll { $0.ref.pid == 202 }
            System.resetRecorded(); _ = wm.restoreLayout(id)
            expect("open app com.apple.Safari", "an app that isn't running is opened (H-A5.80)")
        }
        check(wm.restoreLayout(UUID()) != nil, "a deleted layout says so")
        fake.reset()
        var ws = WindowLayout(name: "Writing")
        ws.windows = [WindowLayout.Entry(app: AppRef(bundleID: "com.apple.TextEdit", name: "TextEdit"), title: "Notes.txt", frame: CGRect(x: 0, y: 25, width: 700, height: 875))]
        ws.hideOthers = true; ws.launchApps = false
        model.change { $0.windowLayouts.append(ws) }
        System.resetRecorded(); _ = wm.restoreLayout(ws.id)
        expect("win hide app 202", "a workspace hides the apps that aren't in it (H-A5.80)")
        check(!System.recorded.contains("win hide app 101"), "and keeps its own")

        begin("M7 pointer")
        fake.reset()
        _ = run(.moveWithPointer(.on))
        expect("hud Move the pointer to move the window; click to stop", "move with the pointer, on (H-A5.79)")
        wm.pointerMoved(to: CGPoint(x: 300, y: 300), mods: [])
        wm.pointerMoved(to: CGPoint(x: 301, y: 301), mods: [])
        check(frame(notes).origin == CGPoint(x: 100, y: 100), "small moves under the threshold are ignored")
        wm.pointerMoved(to: CGPoint(x: 350, y: 320), mods: [])
        check(frame(notes) == CGRect(x: 150, y: 120, width: 600, height: 400), "moving the pointer moves the window (H-A5.79)")
        wm.pointerClicked()
        check(wm.pointerMode == nil, "a click stops it")
        wm.pointerMoved(to: CGPoint(x: 600, y: 600), mods: [])
        check(frame(notes).origin == CGPoint(x: 150, y: 120), "and the window stays")
        _ = run(.resizeWithPointer(.toggle))
        wm.pointerMoved(to: CGPoint(x: 300, y: 300), mods: []); wm.pointerMoved(to: CGPoint(x: 400, y: 350), mods: [])
        check(frame(notes).size == CGSize(width: 700, height: 450), "resize with the pointer (H-A5.79)")
        _ = run(.resizeWithPointer(.toggle))
        check(wm.pointerMode == nil, "toggled off")
        fake.reset()
        wm.pointerMoved(to: CGPoint(x: 300, y: 300), mods: ctrlOpt); wm.pointerMoved(to: CGPoint(x: 320, y: 300), mods: ctrlOpt)
        check(frame(notes).origin == CGPoint(x: 100, y: 100), "holding modifiers does nothing until turned on")
        setW { $0.pointerModsOn = true }
        wm.pointerMoved(to: CGPoint(x: 300, y: 300), mods: []); wm.pointerMoved(to: CGPoint(x: 300, y: 300), mods: ctrlOpt)
        wm.pointerMoved(to: CGPoint(x: 340, y: 300), mods: ctrlOpt)
        check(frame(notes).origin == CGPoint(x: 140, y: 100), "⌃⌥ and move: moves the window under the pointer (H-A5.79)")
        wm.pointerMoved(to: CGPoint(x: 340, y: 300), mods: [])
        wm.pointerMoved(to: CGPoint(x: 340, y: 300), mods: ctrlOptShift); wm.pointerMoved(to: CGPoint(x: 360, y: 330), mods: ctrlOptShift)
        check(frame(notes).size == CGSize(width: 620, height: 430), "⌃⌥⇧ and move: resizes it")
        wm.pointerMoved(to: CGPoint(x: 360, y: 330), mods: [])
        setW { $0.pointerModsOn = false }

        begin("M7 focus follows the pointer")
        fake.reset()
        _ = run(.focusFollowsMouse(.toggle))
        check(model.doc.settings.windows.focusFollowsMouse, "turned on by an action (H-A5.93)")
        expect("hud Focus follows the pointer: on", "says so")
        System.resetRecorded(); wm.hover(at: CGPoint(x: 900, y: 300))
        expect("win raise Draft.txt", "the window under the pointer comes to the front (H-A5.93)")
        System.resetRecorded(); wm.hover(at: CGPoint(x: 900, y: 310))
        check(!System.recorded.contains { $0.hasPrefix("win raise") }, "already in front: nothing")
        _ = run(.focusFollowsMouse(.off))
        System.resetRecorded(); wm.hover(at: CGPoint(x: 300, y: 300))
        check(!System.recorded.contains { $0.hasPrefix("win raise") }, "off: nothing")

        begin("M7 Stage Manager")
        fake.reset()
        System.resetRecorded(); _ = run(.stageManager(.on))
        expect("shell defaults write com.apple.WindowManager GloballyEnabled -bool true", "Stage Manager on (H-A5.123)")
        fake.stageManagerOn = true
        _ = run(.stageManager(.toggle))
        expect("GloballyEnabled -bool false", "toggled off when it's on")
        System.resetRecorded(); _ = run(.place(.leftHalf))
        expect("win Notes.txt 180,25 630×875", "placements leave room for Stage Manager's strip")
        setW { $0.respectStageManager = false }
        _ = run(.place(.maximize))
        check(frame(notes).minX == 0, "unless turned off")
        setW { $0.respectStageManager = true }

        begin("M7 dragging")
        fake.reset()
        item("Drag started", Trigger(.event(.windowDragStarted)), .typeText("drag started"))
        item("Drag ended", Trigger(.event(.windowDragEnded)), .typeText("drag ended"))
        // A drag with snapping off: only the events and lining up with other windows.
        System.resetRecorded()
        wm.mouseDown(at: CGPoint(x: 300, y: 110))
        move(notes, to: CGRect(x: 192, y: 160, width: 600, height: 400))
        wm.mouseDragged(to: CGPoint(x: 392, y: 170), mods: [])
        expect("drag started", "“a window drag starts” runs its item (H-A4.63)")
        wm.mouseUp(at: CGPoint(x: 392, y: 170))
        expect("drag ended", "“a window drag ends” too")
        check(frame(notes).minX == 200, "dropped 8 pt from another window: lines up with it (H-A5.92)")
        // Resizing isn't a window drag.
        System.resetRecorded()
        wm.mouseDown(at: CGPoint(x: 300, y: 300))
        move(notes, to: CGRect(x: 200, y: 160, width: 650, height: 420))
        wm.mouseDragged(to: CGPoint(x: 850, y: 580), mods: []); wm.mouseUp(at: CGPoint(x: 850, y: 580))
        check(!System.recorded.contains { $0.contains("drag started") }, "resizing by an edge isn't a window drag")
        fake.reset()
        setW { $0.snapByDragging = true }
        System.resetRecorded()
        wm.mouseDown(at: CGPoint(x: 300, y: 110))
        move(notes, to: CGRect(x: 0, y: 300, width: 600, height: 400))
        wm.mouseDragged(to: CGPoint(x: 1, y: 400), mods: [])
        expect("snap preview 0,25 720×875", "at the left edge: a preview of the left half (H-A5.90)")
        wm.mouseUp(at: CGPoint(x: 1, y: 400))
        check(frame(notes) == CGRect(x: 0, y: 25, width: 720, height: 875), "dropped there: snaps (H-A5.90)")
        wm.mouseDown(at: CGPoint(x: 360, y: 35))
        move(notes, to: CGRect(x: 200, y: 200, width: 720, height: 875))
        wm.mouseDragged(to: CGPoint(x: 560, y: 210), mods: [])
        check(frame(notes).size == CGSize(width: 600, height: 400), "dragged away from a snap: its size before comes back (H-A5.90)")
        wm.mouseUp(at: CGPoint(x: 560, y: 210))
        check(frame(notes).size == CGSize(width: 600, height: 400), "dropped in the middle: stays")
        System.resetRecorded()
        wm.mouseDown(at: CGPoint(x: 300, y: 210)); move(notes, to: CGRect(x: 300, y: 500, width: 600, height: 400))
        wm.mouseDragged(to: CGPoint(x: 1439, y: 880), mods: [])
        expect("snap preview 720,462 720×438", "a corner: a quarter")
        setW { $0.snapDelayMs = 60_000 }
        wm.mouseUp(at: CGPoint(x: 1439, y: 880))
        check(frame(notes).width == 600, "dropped before the wait is over: no snap (H-A5.90)")
        setW { $0.snapDelayMs = 0; $0.snapMenu = true }
        let tile = SnapMenu.tiles(fake.areas[0].frame)[3]
        System.resetRecorded()
        wm.mouseDown(at: CGPoint(x: 400, y: 510)); move(notes, to: CGRect(x: 400, y: 40, width: 600, height: 400))
        wm.mouseDragged(to: CGPoint(x: tile.1.midX, y: tile.1.midY), mods: [])
        expect("snap preview 0,25 480×875", "near the top: the layout strip; over its first-third tile (H-A4.90, H-A5.92)")
        wm.mouseUp(at: CGPoint(x: tile.1.midX, y: tile.1.midY))
        check(frame(notes) == CGRect(x: 0, y: 25, width: 480, height: 875), "dropped on the tile: takes that place")
        setW { $0.snapMenu = false; $0.snapByDragging = false
            $0.snapAreas = [SnapArea(name: "Top middle", zone: CGRect(x: 0.4, y: 0, width: 0.2, height: 0.1), target: CGRect(x: 0.2, y: 0, width: 0.6, height: 1))] }
        fake.reset()
        System.resetRecorded()
        wm.mouseDown(at: CGPoint(x: 300, y: 110)); move(notes, to: CGRect(x: 500, y: 30, width: 600, height: 400))
        wm.mouseDragged(to: CGPoint(x: 720, y: 50), mods: [])
        expect("snap preview 288,25 864×875", "a drawn snap area works even with edge snapping off (H-A5.91)")
        wm.mouseUp(at: CGPoint(x: 720, y: 50))
        check(frame(notes) == CGRect(x: 288, y: 25, width: 864, height: 875), "dropped there: takes the area's frame")
        let areaID = model.doc.settings.windows.snapAreas[0].id
        fake.reset()
        _ = run(.snapArea(areaID))
        check(frame(notes) == CGRect(x: 288, y: 25, width: 864, height: 875), "Window to a Snap Area action (H-A5.91)")
        check(run(.snapArea(UUID())) != nil, "a deleted area says so")
        let marker = item("Area hotkey", nil, .typeText("area dropped"))
        setW { $0.snapAreas[0].runItem = marker; $0.snapAreas[0].target = .zero }
        fake.reset(); System.resetRecorded()
        wm.mouseDown(at: CGPoint(x: 300, y: 110)); move(notes, to: CGRect(x: 500, y: 30, width: 600, height: 400))
        wm.mouseDragged(to: CGPoint(x: 720, y: 50), mods: [])
        check(!System.recorded.contains { $0.hasPrefix("snap preview") }, "an area that only runs a hotkey shows no frame")
        wm.mouseUp(at: CGPoint(x: 720, y: 50))
        expect("area dropped", "dropping a window there runs its hotkey (H-A5.91)")
        check(frame(notes) == CGRect(x: 500, y: 30, width: 600, height: 400), "and leaves the window where it was dropped")
        setW { $0.snapAreas = [] }

        begin("M7 macOS tiling")
        if MacTiling.edgeTilingOn != nil {
            System.resetRecorded()
            MacTiling.set(false) { _ in }
            expect("shell defaults write com.apple.WindowManager EnableTilingByEdgeDrag -bool false", "turn off macOS's own edge tiling (H-A5.90)")
        }

        begin("M7 Rectangle import and screens")
        let rect = Data("""
        {"shortcuts": {"leftHalf": {"keyCode": 123, "modifierFlags": 786432}, "maximize": {"keyCode": 36, "modifierFlags": 786432}}}
        """.utf8)
        let n = WindowImport.items(rect, model: model)
        check(n == 2, "Rectangle's shortcuts are read (H-A5.89)")
        let imported = model.doc.groups.first { $0.name == L("Windows (from Rectangle)") }
        check(imported != nil && model.doc.items(in: imported!.id).count == 2, "into a new group of hotkeys")
        check(model.doc.items(in: imported!.id).contains { $0.actions.first?.action == .window(.place(.maximize), .front) }, "with our window actions")
        check(WindowImport.items(Data("{}".utf8), model: model) == nil, "a file that isn't Rectangle's says so")
        check(WindowTitles.catalogName(.restoreLayout(UUID())) == "Save or Restore a Window Layout", "each command has its picker name")
        for name in ["Move and Resize a Window", "Window to Another Display", "Go to Another Window", "Stage Manager On/Off", "Focus Follows the Pointer", "Keep a Window on Top"] {
            check(ActionCatalog.all.contains { $0.name == name }, "“\(name)” in the action picker")
        }
        let views: [(String, AnyView)] = [
            ("Windows settings", AnyView(WindowsSettingsTab(model: model, controller: c))),
            ("Window action fields", AnyView(Form {
                WindowCommandFields(model: model, command: .place(.leftHalf), target: .front) { _, _ in }
                WindowCommandFields(model: model, command: .exact(ExactFrame()), target: .titled(TextMatch(.contains, "x"), app: nil)) { _, _ in }
                WindowCommandFields(model: model, command: .restoreLayout(UUID()), target: .front) { _, _ in }
                WindowCommandFields(model: model, command: .toSpace(.number(2)), target: .index(2)) { _, _ in }
                WindowCommandFields(model: model, command: .focus(.direction(.left)), target: .front) { _, _ in }
            })),
        ]
        for (name, view) in views {
            let h = NSHostingView(rootView: view.frame(width: 700, height: 600))
            h.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
            h.layoutSubtreeIfNeeded()
            check(h.fittingSize.width > 0, "\(name) lays out")
        }

        // Clean up for the later sections.
        PinnedWindows.shared.unpinAll()
        fake.reset()
        model.change { d in
            d.items.removeAll { !before.contains($0.id) }
            d.groups.removeAll { !groupsBefore.contains($0.id) }
            d.settings.windows = WindowSettings()
            d.windowLayouts = []
        }
        model.selectedGroup = nil
    }
}
