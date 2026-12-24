import AppKit
import SwiftUI
import HotkeyCore

/// M9: mouse triggers through the engine host, places and hot corners on the fake desktop, side buttons, hold to
/// scroll and autoscroll, every pointer action, scroll shaping, pointer speed, battery, the mouse keys group and the
/// views. Nothing on the Mac moves or clicks: the gateway records it.
extension SelfTest {
    static func runM9(_ c: AppController) {
        let model = c.model, host = c.host
        guard let fake = c.windowManager.sys as? FakeWindowSystem else { return check(false, "fake window system in use") }
        let mouse = c.mouse!
        let globalID = model.doc.groups.first { $0.isGlobal }!.id
        let before = model.doc.items.map(\.id), groupsBefore = model.doc.groups.map(\.id)
        let saved = model.doc.settings.mouse
        fake.reset()
        fake.pointerAt = CGPoint(x: 500, y: 400)
        let at = CGPoint(x: 500, y: 400)
        @discardableResult
        func item(_ name: String, _ kind: TriggerKind?, _ action: Action) -> UUID {
            let id = model.newItem(in: globalID)
            model.updateItem(id) { $0.name = name; $0.triggers = kind.map { [Trigger($0)] } ?? []; $0.actions = [ActionStep(action)] }
            return id
        }
        func ev(_ k: MouseEvent.Kind, _ b: Int = 0, _ p: CGPoint? = nil, mods: Mods = [], places: [MousePlace] = [], dt: TimeInterval = 0.05) -> MouseDecision {
            t += dt
            var e = MouseEvent(k, button: b, at: p ?? at, flags: mods.cgFlags, time: t)
            e.places = places
            return host.handleMouse(e)
        }
        func wheel(_ y: Double, mods: Mods = []) -> MouseDecision {
            t += 0.05
            var e = MouseEvent(.scroll, at: at, flags: mods.cgFlags, time: t); e.scrollY = y
            return host.handleMouse(e)
        }
        func act(_ a: PointerAction) { var it = Item(name: "M9", group: globalID); it.actions = [ActionStep(.pointer(a))]; c.runner.run(it) }
        func typed(_ s: String) -> Bool { System.recorded.contains("type \(s)") }
        func setM(_ body: (inout MouseSettings) -> Void) { model.change { body(&$0.settings.mouse) } }

        begin("M9 mouse triggers")
        check(!host.engine.mouseNeeds.any, "no mouse items or settings: mouse events aren't looked at")
        item("middle click", .mouse(MouseTrigger(2, .click)), .typeText("mid"))
        check(host.engine.mouseNeeds.buttons && model.tapNeeded, "a mouse item needs the listener (H-A6.1)")
        var d = ev(.down, 2)
        check(!d.pass, "the press is held back")
        d = ev(.up, 2)
        check(!d.pass && typed("mid"), "a middle click runs it (H-A6.3)")
        item("cmd right double", .mouse(MouseTrigger(1, .double, mods: .bits(.command, .either))), .typeText("dbl"))
        System.resetRecorded()
        _ = ev(.down, 1, mods: .leftCommand); _ = ev(.up, 1, mods: .leftCommand)
        check(!typed("dbl"), "one ⌘right-click: not yet")
        d = ev(.down, 1, mods: .leftCommand, dt: 0.1); _ = ev(.up, 1, mods: .leftCommand)
        check(typed("dbl") && !d.pass, "⌘ right double-click (H-A6.2)")
        item("back long", .mouse(MouseTrigger(3, .long)), .typeText("long"))
        System.resetRecorded()
        _ = ev(.down, 3)
        t += 0.6; host.fireTimers(now: t)
        check(typed("long"), "a long press of the back button (H-A6.3)")
        _ = ev(.up, 3)
        _ = ev(.down, 3); d = ev(.up, 3, dt: 0.1)
        check(d.replacement?.count == 2, "a quick press of a button with only a long-press item: the click goes through after all")
        item("drag up", .mouse(MouseTrigger(4, .drag(.up, continuous: false))), .typeText("up"))
        item("draw L", .mouse(MouseTrigger(4, .gesture("DR"))), .typeText("shape"))
        System.resetRecorded()
        _ = ev(.down, 4); _ = ev(.dragged, 4, CGPoint(x: 500, y: 360))
        check(typed("up"), "dragged up with the forward button (H-A6.4)")
        _ = ev(.up, 4)
        System.resetRecorded()
        _ = ev(.down, 4)
        for p in [CGPoint(x: 500, y: 440), CGPoint(x: 500, y: 480), CGPoint(x: 560, y: 482)] { _ = ev(.dragged, 4, p) }
        _ = ev(.up, 4)
        check(typed("shape"), "a drawn shape (H-A6.14)")
        item("chord", .mouse({ var m = MouseTrigger(0, .press); m.alsoHeld = 1; return m }()), .typeText("chord"))
        System.resetRecorded()
        _ = ev(.down, 1); d = ev(.down, 0)
        check(typed("chord") && !d.pass, "right held, left pressed (H-A6.5)")
        _ = ev(.up, 0); _ = ev(.up, 1)
        item("opt wheel", .mouse(MouseTrigger(nil, .wheel(.down), mods: .bits(.option, .either))), .typeText("wheel"))
        System.resetRecorded()
        d = wheel(-1, mods: .leftOption)
        check(typed("wheel") && !d.pass, "⌥ + wheel down (H-A6.16)")
        check(wheel(-1).pass, "the wheel alone scrolls as usual")
        item("close button", .mouse({ var m = MouseTrigger(1, .click); m.place = .windowButton(.close); return m }()), .typeText("red"))
        check(host.engine.mouseNeeds.lookupOnClick, "window-button items ask for look-ups under the pointer")
        System.resetRecorded()
        _ = ev(.down, 1, places: [.windowButton(.close)]); _ = ev(.up, 1)
        check(typed("red"), "a right-click on a window's red button (H-A4.91)")
        item("dock", .mouse({ var m = MouseTrigger(2, .click); m.place = .dockIcon("Safari"); return m }()), .typeText("dock"))
        System.resetRecorded()
        _ = ev(.down, 2, places: [.dockIcon("Safari")]); _ = ev(.up, 2)
        check(typed("dock") && !typed("mid"), "a middle click on Safari's Dock icon, not the plain middle-click item (H-A4.92)")
        item("pass", .mouse({ var m = MouseTrigger(5, .press); m.passThrough = true; return m }()), .typeText("pass"))
        System.resetRecorded()
        check(ev(.down, 5).pass && typed("pass"), "pass-through: runs and still clicks (H-A6.7)")
        _ = ev(.up, 5)
        host.engine.enabled = false
        System.resetRecorded()
        check(ev(.down, 2).pass, "hotkeys off: clicks pass")
        _ = ev(.up, 2)
        check(!typed("mid"), "and nothing runs")
        host.reload()

        begin("M9 hot corners and edges")
        check(host.engine.mouseScreens.frames.count == 2, "the screens are known (two on the fake desktop)")
        item("corner", .screenEdge(EdgeTrigger(.corner(.bottomRight))), .typeText("corner"))
        item("notch", .screenEdge(EdgeTrigger(.notch, delayMs: 300)), .typeText("notch"))
        System.testNotches = [CGRect(x: 620, y: 0, width: 200, height: 32)]
        c.mouseSettingsChanged()
        check(host.engine.mouseNeeds.moves && model.tapNeeded, "edge items need pointer moves")
        System.resetRecorded()
        _ = ev(.moved, 0, CGPoint(x: 3359, y: 1079))
        check(typed("corner"), "the pointer in the far bottom-right corner (H-A4.87)")
        _ = ev(.moved, 0, CGPoint(x: 700, y: 5))
        check(!typed("notch"), "the notch waits its delay")
        t += 0.4; host.fireTimers(now: t)
        check(typed("notch"), "then fires (H-A4.89)")
        System.testNotches = []

        begin("M9 buttons and scrolling settings")
        setM { $0.backForward = .both }
        System.resetRecorded()
        d = ev(.down, 6); _ = ev(.up, 6)
        check(d.pass, "buttons without items or settings pass")
        model.change { d in d.items.removeAll { !before.contains($0.id) } }
        d = ev(.down, 3)
        check(!d.pass && System.recorded.contains { $0.hasPrefix("post ↓⌘") }, "the back button sends ⌘[ in every app (H-A6.10)")
        _ = ev(.up, 3)
        setM { $0.backForward = .off; $0.swapButtons = true }
        check(ev(.down, 0).button == 1, "swapped buttons (H-A6.9)")
        _ = ev(.up, 0)
        setM { $0.swapButtons = false; $0.debounceMs = 50 }
        _ = ev(.down, 0); _ = ev(.up, 0)
        check(!ev(.down, 0, dt: 0.02).pass, "a bouncing click is ignored (H-A6.11)")
        _ = ev(.up, 0, dt: 0.01)
        setM { $0.debounceMs = 0; $0.holdToScrollButton = 3; $0.autoscrollButton = 2 }
        System.resetRecorded()
        _ = ev(.down, 3); d = ev(.dragged, 3, CGPoint(x: 500, y: 430))
        check(System.recorded.contains("scroll points -30 0") && d.warp == at, "moving with the button held scrolls; the pointer stays (H-A6.25)")
        _ = ev(.up, 3)
        System.resetRecorded()
        _ = ev(.down, 2); _ = ev(.up, 2)
        expect("autoscroll on 500,400", "a middle click starts autoscroll (H-A6.24)")
        check(mouse.autoscrollAnchor == at, "anchored where it was clicked")
        _ = ev(.down, 0); _ = ev(.up, 0)
        expect("autoscroll off", "any click ends it")
        setM { $0.holdToScrollButton = nil; $0.autoscrollButton = nil }
        setM { $0.reverseVertical = true }
        check(model.tapNeeded && host.engine.mouseNeeds.scroll, "reversing needs the wheel")
        check(mouse.shapeForTest(ScrollInput(lineY: 1, time: t)).lineY == -1, "the mouse wheel reversed (H-A6.17)")
        check(mouse.shapeForTest(ScrollInput(lineY: 1, pointY: 4, continuous: true, time: t)) == .pass, "the trackpad isn't")
        setM { $0.reverseVertical = false; $0.scrollMode = .smooth; $0.scrollAcceleration = false }
        System.resetRecorded()
        _ = mouse.shapeForTest(ScrollInput(lineY: -1, time: t + 1))
        expect("smooth scroll -60 0", "smooth scrolling (H-A6.19)")
        setM { $0.scrollModifiers = [ScrollModifier(.bits(.command, .either), .zoom)] }
        System.resetRecorded()
        _ = mouse.shapeForTest(ScrollInput(lineY: 1, mods: .leftCommand, time: t + 2))
        check(System.recorded.contains { $0.hasPrefix("post ↓⌘") }, "⌘ + wheel zooms (⌘=) (H-A6.20)")
        setM { $0 = MouseSettings() }

        begin("M9 pointer actions")
        System.resetRecorded()
        act(.click(button: 0, count: 2, mods: .leftShift, phase: .click))
        expect("click ⇧Left ×2 500,400", "a ⇧ double-click where the pointer is (H-A5.158)")
        act(.click(button: 1, count: 1, mods: [], phase: .down))
        expect("mouse ↓Right 500,400", "press down only (H-A5.161)")
        act(.move(.right, .fast, held: false))
        expect("pointer to 580,400", "a step to the right (H-A3.36)")
        let held = item("keys right", .mouse(MouseTrigger(7, .press)), .pointer(.move(.right, .normal, held: true)))
        System.resetRecorded()
        _ = ev(.down, 7)
        expect("pointer move right held", "mouse keys: moving while the trigger is held (H-A6.33)")
        _ = ev(.up, 7)
        expect("pointer stop", "and stopping when it's let go")
        _ = held
        act(.moveTo(PointerSpot(.windowCentre)))
        let w = fake.wins[0].frame
        expect("pointer to \(Int(w.midX)),\(Int(w.midY))", "to the front window's centre (H-A5.159)")
        act(.moveTo(PointerSpot(.screenBottomRight, x: 10, y: 10)))
        expect("pointer to 1430,890", "to 10 points in from the screen's bottom-right corner")
        System.resetRecorded()
        act(.moveTo(PointerSpot(.defaultButton)))
        check(model.log.contains { $0.text.contains("isn't on screen") }, "no default button: says so")
        System.testElementFrames[.defaultButton] = CGRect(x: 300, y: 300, width: 80, height: 24)
        act(.moveTo(PointerSpot(.defaultButton)))
        expect("pointer to 340,312", "to the default button")
        System.testButtonFrames[.close] = CGRect(x: 10, y: 30, width: 14, height: 14)
        System.resetRecorded()
        act(.snapTo(.close, clickAndReturn: true))
        check(System.recorded == ["pointer to 17,37", "click Left ×1 17,37", "pointer to 500,400"], "to the close button, click it and come back (H-A5.166)")
        System.resetRecorded()
        act(.save("a")); fake.pointerAt = CGPoint(x: 10, y: 10); act(.restore("a"))
        expect("pointer to 500,400", "remember the position and put it back (H-A5.160)")
        fake.pointerAt = at
        act(.restore("none"))
        check(model.log.contains { $0.text.contains("No pointer position") }, "nothing remembered: says so")
        System.resetRecorded()
        act(.clickLock(.toggle))
        check(mouse.clickLocked && System.recorded.contains("mouse ↓Left 500,400"), "click lock holds the left button (H-A5.158)")
        act(.move(.down, .slow, held: false))
        expect("pointer to 500,404 dragging", "moves drag while it's locked")
        act(.clickLock(.off))
        check(!mouse.clickLocked, "and lets go")
        System.resetRecorded()
        act(.scroll(.down, amount: 3, unit: .lines, smooth: false))
        expect("scroll lines -3 0", "scroll by lines (H-A5.162)")
        act(.scroll(.right, amount: 50, unit: .pixels, smooth: false))
        expect("scroll points 0 -50", "by points, sideways")
        act(.scroll(.up, amount: 2, unit: .lines, smooth: true))
        expect("smooth scroll 24 0", "smoothly (H-A5.163)")
        act(.scrollBlock(.on))
        check(mouse.shapeForTest(ScrollInput(lineY: 1, time: t)) == .swallow && model.tapNeeded, "scrolling blocked (H-A5.164)")
        act(.scrollBlock(.off))
        act(.axisLock(.vertical, .toggle))
        check(mouse.shapeForTest(ScrollInput(lineY: 1, lineX: 1, time: t)).lineX == 0, "vertical only")
        act(.axisLock(.vertical, .toggle))
        check(mouse.shaper.axisLock == nil, "toggled off again")
        System.resetRecorded()
        act(.highlight); expect("highlight 500,400", "show where the pointer is (H-A6.30)")
        act(.positionWindow); expect("position window", "the position window (H-A6.31)")
        act(.copyPosition)
        check(System.clipboardText == "500, 400", "copy the position (H-A5.159)")
        act(.autoscroll(.on)); expect("autoscroll on 500,400", "autoscroll from an action")
        act(.autoscroll(.toggle)); expect("autoscroll off", "and off")
        System.resetRecorded()
        act(.speed(1.5))
        check(model.doc.settings.mouse.pointerSpeed == 1.5 && System.recorded.contains("pointer acceleration 98304"), "pointer speed (H-A5.165)")
        act(.acceleration(.off))
        expect("pointer acceleration -65536", "acceleration off (H-A6.26)")
        act(.speed(nil)); act(.acceleration(.on))
        expect("pointer acceleration 45056", "back to the system's when both are cleared")
        System.testBatteries = [("Magic Mouse", 12)]
        System.resetRecorded()
        act(.battery)
        expect("hud Magic Mouse: 12%", "battery levels (H-A6.37)")
        mouse.checkBatteries()
        check(model.log.contains { $0.text.contains("Magic Mouse battery is low") }, "a warning at the level set")
        let logCount = model.log.count
        mouse.checkBatteries()
        check(model.log.count == logCount, "only once")
        act(.practiceGestures)
        expect("window gestures", "the practice window (H-A6.15)")

        begin("M9 mouse keys group and devices")
        let g = MouseKeysGroup.add(model)
        check(model.doc.items.filter { $0.group == g }.count == 9 && model.doc.groups.first { $0.id == g }?.mode.activation == .switched,
              "a ready-made mouse keys mode (H-A3.36)")
        System.testMouseDevices = [MouseDeviceInfo(name: "MX Master 3", vendor: 1133, product: 45091, transport: "Bluetooth", buttons: 7, trackpad: false)]
        System.testLastDevice = "MX Master 3"
        check(MouseDevices.shared.list().count == 1 && MouseDevices.shared.lastUsed == "MX Master 3", "devices and the one in use (H-A4.12, H-A6.34)")
        setM { $0.devices = [MouseDeviceRule(name: "MX Master")]; $0.devices[0].swapButtons = true }
        t += 0.05
        var e = MouseEvent(.down, button: 0, at: at, time: t); e.device = "Logitech MX Master 3"
        check(host.handleMouse(e).button == 1, "per-device settings: this mouse has its buttons swapped")
        t += 0.05
        e = MouseEvent(.up, button: 0, at: at, time: t); _ = host.handleMouse(e)

        begin("M9 views")
        let pointerActions: [PointerAction] = ActionCatalog.all.compactMap { if case .pointer(let p) = $0.blank { return p }; return nil }
            + [.save("x"), .restore("x"), .speed(nil), .click(button: 1, count: 1, mods: [], phase: .hold)]
        let views: [(String, AnyView)] = [
            ("Mouse settings", AnyView(MouseSettingsTab(model: model, controller: c))),
            ("Mouse trigger fields", AnyView(Form {
                MouseTriggerFields(model: model, trigger: MouseTrigger(0, .click)) { _ in }
                MouseTriggerFields(model: model, trigger: MouseTrigger(1, .drag(.left, continuous: true))) { _ in }
                MouseTriggerFields(model: model, trigger: MouseTrigger(1, .gesture("DR"))) { _ in }
                MouseTriggerFields(model: model, trigger: { var m = MouseTrigger(nil, .wheel(.up)); m.place = .dockIcon("Mail"); return m }()) { _ in }
                EdgeTriggerFields(trigger: EdgeTrigger(.corner(.topLeft), delayMs: 300)) { _ in }
            })),
            ("Pointer action fields", AnyView(Form {
                ForEach(Array(pointerActions.enumerated()), id: \.offset) { _, p in PointerActionFields(model: model, action: p) { _ in } }
            })),
            ("Gesture practice", AnyView(GesturePracticeView(model: model))),
            ("Pointer position", AnyView(PointerPositionView(state: PointerPositionState()))),
        ]
        for (name, view) in views {
            let h = NSHostingView(rootView: view.frame(width: 700, height: 600))
            h.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
            h.layoutSubtreeIfNeeded()
            check(h.fittingSize.width > 0, "\(name) lays out")
        }
        check(ActionCatalog.all.filter { $0.category == "Mouse and Pointer" }.count >= 18, "the mouse actions are in the catalogue")

        // Clean up for the later sections.
        mouse.restorePointer()
        System.testElementFrames = [:]; System.testButtonFrames = [:]; System.testBatteries = []
        System.testMouseDevices = []; System.testLastDevice = nil; System.testPlaces = []
        model.change { d in
            d.items.removeAll { !before.contains($0.id) }
            d.groups.removeAll { !groupsBefore.contains($0.id) }
            d.settings.mouse = saved
        }
        host.engine.mouseReset()
        mouse.shaper = ScrollShaper()
        fake.reset()
        model.selectedGroup = nil
    }
}
