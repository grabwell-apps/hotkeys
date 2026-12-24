import AppKit
import SwiftUI
import HotkeyCore

/// M12: trackpad and Magic Mouse gestures through the trackpad controller and the engine host, with made-up finger
/// frames. Nothing reads the real trackpads in the self-test: starting and stopping are only recorded.
extension SelfTest {
    static func runM12(_ c: AppController) {
        let model = c.model, host = c.host
        let tp = c.trackpad!
        let globalID = model.doc.groups.first { $0.isGlobal }!.id
        let before = model.doc.items.map(\.id)
        let saved = model.doc.settings.trackpad
        typealias P = (Int, Double, Double)
        @discardableResult
        func item(_ name: String, _ g: TouchTrigger, _ action: Action, _ cond: ConditionSet? = nil) -> UUID {
            let id = model.newItem(in: globalID)
            model.updateItem(id) { $0.name = name; $0.triggers = [Trigger(.touch(g))]; $0.actions = [ActionStep(action)]; $0.condition = cond }
            return id
        }
        func frame(_ pts: [P], dt: TimeInterval = 0.02, kind: TouchDeviceKind = .builtIn, size: Double = 8) {
            t += dt
            tp.feed(TouchFrame(kind: kind, time: t, touches: pts.map { Touch(id: $0.0, x: $0.1, y: $0.2, size: size) }))
        }
        func move(_ from: [P], _ to: [P], steps: Int = 6) {
            for k in 0...steps {
                let f = Double(k) / Double(steps)
                frame(zip(from, to).map { a, b in (a.0, a.1 + (b.1 - a.1) * f, a.2 + (b.2 - a.2) * f) })
            }
        }
        func lift(kind: TouchDeviceKind = .builtIn) { frame([], kind: kind) }
        func typed(_ s: String) -> Bool { System.recorded.contains("type \(s)") }
        func setT(_ body: (inout TrackpadSettings) -> Void) { model.change { body(&$0.settings.trackpad) } }
        let three: [P] = [(1, 0.4, 0.6), (2, 0.5, 0.6), (3, 0.6, 0.6)]
        let threeUp: [P] = [(1, 0.4, 0.35), (2, 0.5, 0.35), (3, 0.6, 0.35)]

        begin("M12 reading the trackpads")
        check(!host.engine.touchNeeded && !tp.running, "no gestures: the trackpads aren't read")
        System.resetRecorded()
        var g = TouchTrigger(.swipe(3, .up)); g.haptic = true
        item("swipe up", g, .typeText("swipe"))
        check(tp.running, "a gesture starts reading the trackpads (H-A6.40)")
        expect("trackpads: reading", "reading is recorded, not started, in the self-test")
        move(three, threeUp); lift()
        check(typed("swipe"), "a 3-finger swipe up runs its hotkey (H-A6.46)")
        expect("haptic", "with a haptic tap (H-A5.183)")
        check(tp.history.last { $0.fired }?.text == "3-finger swipe ↑", "the history keeps it (H-A4.31)")
        System.resetRecorded()
        move(three, threeUp.map { ($0.0, $0.1, $0.2) }, steps: 1); lift()
        check(typed("swipe"), "again, as quick as the trackpad reports")

        begin("M12 taps, clicks and force")
        item("tap2", TouchTrigger(.tap(2)), .typeText("tap2"))
        item("dbl2", TouchTrigger(.doubleTap(2)), .typeText("dbl2"))
        System.resetRecorded()
        frame([(1, 0.4, 0.5), (2, 0.5, 0.5)]); lift()
        check(!typed("tap2"), "a single tap waits while a double tap is possible (H-A6.41, H-A6.42)")
        t += 0.4; host.fireTimers(now: t)
        check(typed("tap2"), "then runs")
        System.resetRecorded()
        frame([(1, 0.4, 0.5), (2, 0.5, 0.5)]); lift()
        t += 0.1
        frame([(1, 0.4, 0.5), (2, 0.5, 0.5)]); lift()
        t += 0.4; host.fireTimers(now: t)
        check(typed("dbl2") && !typed("tap2"), "a double tap runs only the double-tap hotkey")
        item("click3", TouchTrigger(.click(3)), .typeText("click3"))
        check(model.tapNeeded && host.engine.mouseNeeds.buttons, "click gestures need the click listener (H-A6.49)")
        System.resetRecorded()
        t += 1
        frame([(1, 0.4, 0.5), (2, 0.5, 0.5), (3, 0.6, 0.5)])
        var d = host.handleMouse(MouseEvent(.down, button: 0, at: CGPoint(x: 400, y: 300), time: t))
        check(!d.pass && typed("click3"), "a 3-finger click runs it instead of clicking")
        d = host.handleMouse(MouseEvent(.up, button: 0, at: CGPoint(x: 400, y: 300), time: t + 0.05))
        check(!d.pass, "and its release is held back too")
        lift()
        item("force2", TouchTrigger(.forceClick(2)), .typeText("force2"))
        check(host.engine.touchWantsForce, "a force click asks the listener for pressure events (H-A6.51)")
        System.resetRecorded()
        t += 1
        frame([(1, 0.4, 0.5), (2, 0.6, 0.5)])
        d = host.handleMouse(MouseEvent(.down, button: 0, at: CGPoint(x: 400, y: 300), time: t))
        check(d.pass, "the ordinary 2-finger click goes through first")
        host.touchPressure(2)
        check(typed("force2"), "then the force click runs its hotkey")
        _ = host.handleMouse(MouseEvent(.up, button: 0, at: CGPoint(x: 400, y: 300), time: t + 0.05))
        lift()
        System.resetRecorded()
        t += 1
        _ = host.handleMouse(MouseEvent(.down, button: 0, at: CGPoint(x: 400, y: 300), time: t))
        _ = host.handleMouse(MouseEvent(.up, button: 0, at: CGPoint(x: 400, y: 300), time: t + 0.05))
        check(!typed("click3"), "a click with no fingers on the trackpad is a plain click")

        begin("M12 continuous gestures and Magic Mouse")
        var slideItem = Item(name: "slide", group: globalID)
        slideItem.triggers = [Trigger(.touch(TouchTrigger(.edgeSlide(.right, fingers: 1, .up))))]
        slideItem.actions = [ActionStep(.macro(.setVariable(VariableChange("Slide", .set, "{var:TriggerValue}"))))]
        let sid = slideItem.id
        model.change { $0.items.append(slideItem) }
        t += 1
        move([(1, 0.96, 0.7)], [(1, 0.96, 0.45)], steps: 5); lift()
        let slide = Double(c.runner.lookup("Slide", nil) ?? "") ?? 0
        check(abs(slide - 55) < 6, "a slide along the right edge passes its position, \(slide) (H-A6.48, H-A6.56)")
        model.change { $0.items.removeAll { $0.id == sid } }
        setT { $0.magicMouseTapToClick = true }
        System.resetRecorded()
        t += 1
        frame([(1, 0.4, 0.5)], kind: .magicMouse); lift(kind: .magicMouse)
        expect("mouse 0 down", "Magic Mouse tap to click (H-A6.67)")
        System.resetRecorded()
        t += 1
        move(three, threeUp); lift()
        check(typed("swipe"), "trackpad gestures still work beside Magic Mouse taps")
        tp.testDevices = [.builtIn, .magicTrackpad]
        setT { $0.ignoreBuiltInWithExternal = true }
        System.resetRecorded()
        t += 1
        move(three, threeUp); lift()
        check(!typed("swipe"), "the built-in trackpad is ignored while a Magic Trackpad is connected")
        setT { $0.ignoreBuiltInWithExternal = false }
        tp.testDevices = [.builtIn]

        begin("M12 fingers on the trackpad and typing")
        System.resetRecorded()
        model.change { d in d.items.removeAll { !before.contains($0.id) }; d.settings.trackpad.magicMouseTapToClick = false }
        check(!tp.running, "with nothing left that needs them, reading stops")
        expect("trackpads: stopped", "stopping is recorded")
        let condItem = model.newItem(in: globalID)
        model.updateItem(condItem) {
            $0.name = "thumb layer"; $0.triggers = [Trigger(.hotkey(Combo(.code(38))))]; $0.actions = [ActionStep(.typeText("layer"))]
            $0.condition = ConditionSet(.all, [.fingers(FingerTest(count: 1, region: .leftHalf))])
        }
        check(model.doc.needsFingers && tp.running, "a finger condition reads the trackpads too (H-A4.30)")
        System.resetRecorded()
        press(host, 38)
        check(!typed("layer"), "no finger resting: the key is just J")
        t += 1
        frame([(1, 0.2, 0.7)])
        press(host, 38)
        check(typed("layer"), "a thumb resting on the left half: J runs the layer's hotkey")
        check(ConditionEvaluator(reader: host.reader).check(.fingers(FingerTest(count: 1, exactly: true))), "exactly one finger rests")
        lift()
        check(TrackpadController.resting.count == 0, "lifted: nothing rests")
        model.change { $0.items.removeAll { $0.id == condItem } }
        item("tap3", TouchTrigger(.tap(3)), .typeText("tap3"))
        setT { $0.typingGuardMs = 800 }
        System.resetRecorded()
        press(host, 0)
        frame(three); lift()
        check(!typed("tap3"), "gestures pause after typing (H-A6.65)")
        t += 1
        frame(three); lift()
        check(typed("tap3"), "and work again after the pause")
        setT { $0.typingGuardMs = 0 }

        begin("M12 history, Live View and the haptic action")
        var hit = Item(name: "haptic", group: globalID); hit.actions = [ActionStep(.system(.haptic))]
        System.resetRecorded()
        c.runner.run(hit)
        expect("haptic", "Haptic Tap on the Trackpad as an action (H-A5.183)")
        check(tp.history.contains { !$0.fired }, "gestures without a hotkey are in the history too")
        tp.clearHistory()
        check(tp.history.isEmpty, "the history clears")
        c.windows.showTrackpadLive()
        expect("window trackpadLive", "Live View opens (H-A6.66)")
        check(tp.liveOpen && tp.running, "and keeps the trackpads read")
        frame([(1, 0.3, 0.3), (2, 0.5, 0.8)], size: 30)
        check(tp.liveFrame?.touches.count == 2, "it shows the latest fingers")
        lift()
        tp.liveOpen = false

        begin("M12 views")
        let views: [(String, AnyView)] = [
            ("Gesture fields", AnyView(Form { ForEach(TouchKind.allCases, id: \.self) { k in TouchTriggerFields(trigger: TouchTrigger(k.sample)) { _ in } } })),
            ("Trackpad settings", AnyView(TrackpadSettingsTab(model: model, controller: c))),
            ("Live View", AnyView(TrackpadLiveView(trackpad: tp, model: model))),
            ("Finger condition", AnyView(Form { FingerTestFields(test: FingerTest()) { _ in }; FingerTestFields(test: FingerTest(palm: true)) { _ in } })),
        ]
        for (name, view) in views {
            let h = NSHostingView(rootView: view.frame(width: 700, height: 600))
            h.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
            h.layoutSubtreeIfNeeded()
            check(h.fittingSize.width > 0, "\(name) lays out")
        }
        check(TouchKind.allCases.allSatisfy { $0.sample.kind == $0 }, "every gesture kind can be added from the menu")

        model.change { d in
            d.items.removeAll { !before.contains($0.id) }
            d.settings.trackpad = saved
        }
        tp.liveOpen = false
        check(!tp.running, "cleaned up: the trackpads aren't read")
    }
}
