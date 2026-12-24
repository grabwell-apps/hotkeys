import AppKit
import HotkeyCore
import SwiftUI

// MARK: - Trigger fields

/// Which button and what it does, with modifiers, place, chords and pass-through (H-A6.1–H-A6.7, H-A6.14, H-A6.16).
struct MouseTriggerFields: View {
    let model: AppModel
    let trigger: MouseTrigger
    let set: (MouseTrigger) -> Void

    private enum EventChoice: String, CaseIterable {
        case press, click, double, triple, long, releaseAfterLong, release, drag, wheel, gesture
        var label: String {
            switch self {
            case .press: return "Pressed"
            case .click: return "Clicked"
            case .double: return "Double-clicked"
            case .triple: return "Triple-clicked"
            case .long: return "Held (long press)"
            case .releaseAfterLong: return "Released after a long press"
            case .release: return "Released"
            case .drag: return "Dragged in a direction"
            case .wheel: return "Wheel turned"
            case .gesture: return "A shape drawn"
            }
        }
    }
    private var choice: EventChoice {
        switch trigger.event {
        case .press: return .press
        case .click: return .click
        case .double: return .double
        case .triple: return .triple
        case .long: return .long
        case .releaseAfterLong: return .releaseAfterLong
        case .release: return .release
        case .drag: return .drag
        case .wheel: return .wheel
        case .gesture: return .gesture
        }
    }
    private func with(_ body: (inout MouseTrigger) -> Void) { var t = trigger; body(&t); set(t) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker(L("Button"), selection: Binding(get: { trigger.button ?? -1 }, set: { v in with { $0.button = v < 0 ? nil : v } })) {
                    Text(L("None (wheel alone)")).tag(-1)
                    ForEach(MouseButtons.all, id: \.self) { Text(L(MouseButtons.name($0))).tag($0) }
                }
                .fixedSize()
                MouseRecorder { b, mods in with { $0.button = b; $0.mods = mods } }
            }
            Picker(L("When it's"), selection: Binding(get: { choice }, set: { c in with { t in
                switch c {
                case .press: t.event = .press
                case .click: t.event = .click
                case .double: t.event = .double
                case .triple: t.event = .triple
                case .long: t.event = .long
                case .releaseAfterLong: t.event = .releaseAfterLong
                case .release: t.event = .release
                case .drag: t.event = .drag(.up, continuous: false)
                case .wheel: t.event = .wheel(.up)
                case .gesture: t.event = .gesture("DR")
                }
            } })) { ForEach(EventChoice.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                .fixedSize()
            switch trigger.event {
            case .drag(let d, let rep):
                HStack {
                    DirectionPicker(dir: d) { nd in with { $0.event = .drag(nd, continuous: rep) } }
                    Toggle(L("Again every %d points").replacingOccurrences(of: "%d", with: "\(Int(model.doc.settings.mouse.dragStep))"),
                           isOn: Binding(get: { rep }, set: { v in with { $0.event = .drag(d, continuous: v) } })).toggleStyle(.checkbox)
                }
            case .wheel(let d):
                DirectionPicker(dir: d) { nd in with { $0.event = .wheel(nd) } }
                if trigger.button != nil { Hint(L("Hold the button and turn the wheel.")) }
            case .gesture(let g):
                HStack {
                    TextField(L("Shape"), text: Binding(get: { GestureRecognizer.arrows(g) }, set: { v in with { $0.event = .gesture(GestureRecognizer.normalise(v)) } }),
                              prompt: Text(L("for example ↓→ or DR")))
                        .frame(maxWidth: 160)
                    ForEach(Direction4.allCases, id: \.self) { d in
                        Button(d.glyph) { with { $0.event = .gesture(GestureRecognizer.normalise(g) + String(d.letter)) } }.buttonStyle(.bordered)
                    }
                    Button { with { $0.event = .gesture("") } } label: { Image(systemName: "delete.left") }.buttonStyle(.borderless)
                }
                Hint(L("Hold the button and draw: each straight stroke is one arrow. Try shapes in Practise Drawn Gestures."))
            default: EmptyView()
            }
            ModsToggles(label: L("Modifiers"), mods: trigger.mods) { m in with { $0.mods = m } }
            DisclosureGroup(L("More")) {
                VStack(alignment: .leading, spacing: 6) {
                    PlacePicker(label: L("Where"), place: trigger.place, allowAnywhere: true) { p in with { $0.place = p } }
                    Picker(L("With another button held"), selection: Binding(get: { trigger.alsoHeld ?? -1 }, set: { v in with { $0.alsoHeld = v < 0 ? nil : v } })) {
                        Text(L("No")).tag(-1)
                        ForEach(MouseButtons.all, id: \.self) { Text(L(MouseButtons.name($0))).tag($0) }
                    }.fixedSize()
                    HStack {
                        Toggle(L("With a key held"), isOn: Binding(get: { trigger.withKey != nil }, set: { v in with { $0.withKey = v ? .code(49) : nil } })).toggleStyle(.checkbox)
                        if let k = trigger.withKey { KeyIDField(label: "", key: k) { nk in with { $0.withKey = nk } } }
                    }
                    Toggle(L("Let the click through as well"), isOn: Binding(get: { trigger.passThrough }, set: { v in with { $0.passThrough = v } })).toggleStyle(.checkbox)
                    TextField(L("Only from the device named"), text: Binding(get: { trigger.device ?? "" }, set: { v in with { $0.device = v.isEmpty ? nil : v } }),
                              prompt: Text(L("any device")))
                }
                .padding(.top, 4)
            }
            if trigger.button == 0 && !trigger.passThrough && trigger.mods.isEmpty && trigger.place == .anywhere
                && [.press, .click, .release].contains(trigger.event) {
                Label(L("Every plain left click would be taken. Add a modifier, a place or “Let the click through”."), systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }
}

struct DirectionPicker: View {
    let dir: Direction4
    let set: (Direction4) -> Void
    var body: some View {
        Picker("", selection: Binding(get: { dir }, set: set)) { ForEach(Direction4.allCases, id: \.self) { Text($0.glyph + " " + L($0.label)).tag($0) } }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
    }
}

struct PlacePicker: View {
    let label: String
    let place: MousePlace
    let allowAnywhere: Bool
    let set: (MousePlace) -> Void

    private static func choices(_ anywhere: Bool) -> [MousePlace] {
        (anywhere ? [MousePlace.anywhere] : []) + ScreenCorner.allCases.map { .corner($0) } + Direction4.allCases.map { .edge($0) }
            + [.notch, .menuBar, .titleBar] + TitleButton.allCases.map { .windowButton($0) } + [.dockIcon(nil)]
    }
    var body: some View {
        HStack {
            Picker(label, selection: Binding(get: { if case .dockIcon = place { return MousePlace.dockIcon(nil) }; return place }, set: set)) {
                ForEach(Self.choices(allowAnywhere), id: \.self) { Text(L($0.label)).tag($0) }
            }.fixedSize()
            if case .dockIcon(let n) = place {
                TextField(L("App"), text: Binding(get: { n ?? "" }, set: { v in set(.dockIcon(v.isEmpty ? nil : v)) }), prompt: Text(L("any app"))).frame(maxWidth: 140)
            }
        }
        if place.needsLookup { Hint(L("Found with Accessibility under the pointer.")) }
    }
}

/// "Click to record": press a mouse button over the box (H-A6.6).
struct MouseRecorder: View {
    let set: (Int, Mods) -> Void
    @State private var armed = false
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(armed ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.1))
            Text(armed ? L("Click with any button…") : L("Click to record")).font(.caption)
            MouseCatcher(armed: $armed, got: set)
        }
        .frame(width: 150, height: 26)
        .help(L("Click here, then press the mouse button to use, with any modifiers"))
    }
}

struct MouseCatcher: NSViewRepresentable {
    @Binding var armed: Bool
    let got: (Int, Mods) -> Void
    final class V: NSView {
        var armed: Binding<Bool>?
        var got: ((Int, Mods) -> Void)?
        override func mouseDown(with e: NSEvent) { take(e) }
        override func rightMouseDown(with e: NSEvent) { take(e) }
        override func otherMouseDown(with e: NSEvent) { take(e) }
        override func menu(for event: NSEvent) -> NSMenu? { nil }
        private func take(_ e: NSEvent) {
            guard let armed else { return }
            if !armed.wrappedValue { armed.wrappedValue = true; return }
            got?(e.buttonNumber, Mods(cgFlags: UInt64(e.modifierFlags.rawValue)).subtracting([.capsLock, .fn]))
            armed.wrappedValue = false
        }
    }
    func makeNSView(context: Context) -> V { let v = V(); v.armed = $armed; v.got = got; return v }
    func updateNSView(_ v: V, context: Context) { v.armed = $armed; v.got = got }
}

/// Hot corners and edges, the notch, the menu bar, Dock icons (H-A4.87, H-A4.89, H-A4.92).
struct EdgeTriggerFields: View {
    let trigger: EdgeTrigger
    let set: (EdgeTrigger) -> Void
    private func with(_ body: (inout EdgeTrigger) -> Void) { var t = trigger; body(&t); set(t) }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PlacePicker(label: L("Place"), place: trigger.zone, allowAnywhere: false) { p in with { $0.zone = p } }
            Picker(L("When the pointer"), selection: Binding(get: { trigger.leaving }, set: { v in with { $0.leaving = v } })) {
                Text(L("moves there")).tag(false)
                Text(L("moves away")).tag(true)
            }.pickerStyle(.segmented).fixedSize()
            MsField(label: L("After staying"), value: trigger.delayMs, zeroMeans: L("at once")) { v in with { $0.delayMs = v } }
            ModsToggles(label: L("Modifiers"), mods: trigger.mods) { m in with { $0.mods = m } }
            Hint(L("With no modifiers set it fires whatever is held. A delay keeps it from firing when the pointer only passes by."))
        }
    }
}

// MARK: - Action fields

struct PointerActionFields: View {
    let model: AppModel
    let action: PointerAction
    let set: (PointerAction) -> Void

    var body: some View {
        switch action {
        case .move(let d, let s, let held):
            DirectionPicker(dir: d) { set(.move($0, s, held: held)) }
            Picker(L("Speed"), selection: Binding(get: { s }, set: { set(.move(d, $0, held: held)) })) {
                ForEach(PointerSpeed.allCases, id: \.self) { Text(L($0.rawValue.capitalized)).tag($0) }
            }.pickerStyle(.segmented).fixedSize()
            Toggle(L("Keep moving while the trigger is held, faster and faster"), isOn: Binding(get: { held }, set: { set(.move(d, s, held: $0)) })).toggleStyle(.checkbox)
            Hint(L("Mouse keys: give arrow-like keys these actions, or add the ready-made group in Settings ▸ Mouse."))
        case .moveTo(let spot):
            PointerSpotFields(spot: spot) { set(.moveTo($0)) }
        case .click(let b, let n, let m, let ph):
            Picker(L("Button"), selection: Binding(get: { b }, set: { set(.click(button: $0, count: n, mods: m, phase: ph)) })) {
                ForEach(MouseButtons.all.prefix(8), id: \.self) { Text(L(MouseButtons.name($0))).tag($0) }
            }.fixedSize()
            Picker(L("How"), selection: Binding(get: { ph }, set: { set(.click(button: b, count: n, mods: m, phase: $0)) })) {
                ForEach(ClickPhase.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }.fixedSize()
            if ph == .click {
                Picker(L("Clicks"), selection: Binding(get: { n }, set: { set(.click(button: b, count: $0, mods: m, phase: ph)) })) {
                    Text(L("Single")).tag(1); Text(L("Double")).tag(2); Text(L("Triple")).tag(3)
                }.pickerStyle(.segmented).fixedSize()
            }
            ModsToggles(label: L("Modifiers"), mods: m) { set(.click(button: b, count: n, mods: $0, phase: ph)) }
        case .clickLock(let s): SwitchPicker(value: s) { set(.clickLock($0)) }
            Hint(L("The left button stays down until switched off: drag without holding the button."))
        case .scroll(let d, let a, let u, let sm):
            DirectionPicker(dir: d) { set(.scroll($0, amount: a, unit: u, smooth: sm)) }
            HStack {
                TextField(L("Amount"), value: Binding(get: { a }, set: { set(.scroll(d, amount: max(0, $0), unit: u, smooth: sm)) }), format: .number).frame(width: 70)
                Picker("", selection: Binding(get: { u }, set: { set(.scroll(d, amount: a, unit: $0, smooth: sm)) })) {
                    ForEach(ScrollUnit.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }.labelsHidden().fixedSize()
                Toggle(L("Smoothly"), isOn: Binding(get: { sm }, set: { set(.scroll(d, amount: a, unit: u, smooth: $0)) })).toggleStyle(.checkbox)
            }
        case .save(let n), .restore(let n):
            TextField(L("Name (to keep several)"), text: Binding(get: { n }, set: { v in
                if case .save = action { set(.save(v)) } else { set(.restore(v)) }
            }), prompt: Text(L("optional")))
        case .highlight: Hint(L("A shrinking ring round the pointer, to find it on a big screen."))
        case .positionWindow: Hint(L("A small window with the pointer's coordinates; press again to close it."))
        case .copyPosition: Hint(L("Copies “x, y” from the top-left of the main screen."))
        case .autoscroll(let s): SwitchPicker(value: s) { set(.autoscroll($0)) }
            Hint(L("Move the pointer away from where it started to scroll; the farther, the faster. Any click stops it."))
        case .scrollBlock(let s): SwitchPicker(value: s) { set(.scrollBlock($0)) }
        case .axisLock(let a, let s):
            Picker("", selection: Binding(get: { a }, set: { set(.axisLock($0, s)) })) { ForEach(ScrollAxis.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
            SwitchPicker(value: s) { set(.axisLock(a, $0)) }
        case .speed(let v):
            Toggle(L("Back to the system's speed"), isOn: Binding(get: { v == nil }, set: { set(.speed($0 ? nil : 1)) })).toggleStyle(.checkbox)
            if let v {
                HStack { Slider(value: Binding(get: { v }, set: { set(.speed($0)) }), in: 0...3); Text(v.formatted(.number.precision(.fractionLength(1)))).monospacedDigit() }
            }
        case .acceleration(let s): SwitchPicker(value: s) { set(.acceleration($0)) }
            Hint(L("Off: the pointer moves the same distance however fast the mouse moves."))
        case .snapTo(let b, let back):
            Picker(L("To"), selection: Binding(get: { b }, set: { set(.snapTo($0, clickAndReturn: back)) })) {
                ForEach(SnapButton.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }.fixedSize()
            Toggle(L("Click it and come back"), isOn: Binding(get: { back }, set: { set(.snapTo(b, clickAndReturn: $0)) })).toggleStyle(.checkbox)
        case .battery: Hint(L("Shows the battery level of Bluetooth mice, trackpads and keyboards."))
        case .practiceGestures: Hint(L("Opens a window to draw shapes and see which one is recognised."))
        }
    }
}

struct SwitchPicker: View {
    let value: Switch
    let set: (Switch) -> Void
    var body: some View {
        Picker("", selection: Binding(get: { value }, set: set)) { ForEach(Switch.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
    }
}

struct PointerSpotFields: View {
    let spot: PointerSpot
    let set: (PointerSpot) -> Void
    private func with(_ body: (inout PointerSpot) -> Void) { var s = spot; body(&s); set(s) }
    var body: some View {
        Picker(L("From"), selection: Binding(get: { spot.anchor }, set: { v in with { $0.anchor = v } })) {
            ForEach(PointerAnchor.allCases, id: \.self) { Text(L($0.label)).tag($0) }
        }.fixedSize()
        HStack {
            TextField("x", value: Binding(get: { spot.x }, set: { v in with { $0.x = v } }), format: .number).frame(width: 60)
            TextField("y", value: Binding(get: { spot.y }, set: { v in with { $0.y = v } }), format: .number).frame(width: 60)
            Picker("", selection: Binding(get: { spot.percent }, set: { v in with { $0.percent = v } })) { Text(L("points")).tag(false); Text("%").tag(true) }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
        }
        Hint(L("Offsets go inwards from the corner. The screen is the one under the pointer."))
    }
}

// MARK: - Settings › Mouse

struct MouseSettingsTab: View {
    @Bindable var model: AppModel
    let controller: AppController
    @State private var devices: [MouseDeviceInfo] = []

    private func s<T>(_ kp: WritableKeyPath<MouseSettings, T>) -> Binding<T> {
        Binding(get: { model.doc.settings.mouse[keyPath: kp] }, set: { v in model.change { $0.settings.mouse[keyPath: kp] = v } })
    }
    private func optButton(_ kp: WritableKeyPath<MouseSettings, Int?>) -> Binding<Int> {
        Binding(get: { model.doc.settings.mouse[keyPath: kp] ?? -1 }, set: { v in model.change { $0.settings.mouse[keyPath: kp] = v < 0 ? nil : v } })
    }

    var body: some View {
        let m = model.doc.settings.mouse
        ScrollView {
            Form {
                Section(L("Buttons")) {
                    Toggle(L("Swap the left and right buttons"), isOn: s(\.swapButtons))
                    Picker(L("Side buttons go back and forward in every app"), selection: s(\.backForward)) {
                        ForEach(BackForward.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                    }
                    HStack {
                        MsField(label: L("Ignore bouncing clicks closer than"), value: m.debounceMs, zeroMeans: L("off")) { v in model.change { $0.settings.mouse.debounceMs = v } }
                        if m.debounceMs > 0 {
                            ForEach(0..<5) { b in
                                Toggle(L(MouseButtons.short(b)), isOn: Binding(get: { m.debounceButtons.contains(b) }, set: { on in
                                    model.change { d in if on { d.settings.mouse.debounceButtons.append(b) } else { d.settings.mouse.debounceButtons.removeAll { $0 == b } } }
                                })).toggleStyle(.checkbox)
                            }
                        }
                    }
                    Toggle(L("The Hyper key and held keys also change clicks, drags and scrolls"), isOn: s(\.hyperForMouse))
                    Picker(L("Moving the mouse scrolls while this button is held"), selection: optButton(\.holdToScrollButton)) {
                        Text(L("Off")).tag(-1); ForEach(2..<8) { Text(L(MouseButtons.name($0))).tag($0) }
                    }
                    Picker(L("Autoscroll with"), selection: optButton(\.autoscrollButton)) {
                        Text(L("Off")).tag(-1); ForEach(2..<8) { Text(L(MouseButtons.name($0))).tag($0) }
                    }
                    Hint(L("Autoscroll: click the button and move away to scroll, or hold it and drag. Any click ends it."))
                    DisclosureGroup(L("A button doesn't respond?")) {
                        Text(L("Mouse makers' apps (Logi Options+, Razer Synapse, SteerMouse) can take the extra buttons before they reach other apps. Set those buttons to their standard action, or quit that app, then record the button again. Buttons that only work with the maker's software can't be used here. Some mice send keys instead of buttons: those can be used as ordinary shortcuts."))
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Section(L("Timing")) {
                    MsField(label: L("A click is shorter than"), value: m.quickReleaseMs, zeroMeans: "") { v in model.change { $0.settings.mouse.quickReleaseMs = max(50, v) } }
                    MsField(label: L("A long press is held"), value: m.longPressMs, zeroMeans: "") { v in model.change { $0.settings.mouse.longPressMs = max(100, v) } }
                    MsField(label: L("Double-click gap"), value: m.doubleClickMs, zeroMeans: L("the system's")) { v in model.change { $0.settings.mouse.doubleClickMs = v } }
                    LabeledContent(L("A drag starts after")) { Stepper("\(Int(m.dragDistance)) pt", value: s(\.dragDistance), in: 2...60, step: 2) }
                    LabeledContent(L("Repeating drags fire every")) { Stepper("\(Int(m.dragStep)) pt", value: s(\.dragStep), in: 10...300, step: 10) }
                    LabeledContent(L("Drawn strokes are at least")) { Stepper("\(Int(m.gestureSegment)) pt", value: s(\.gestureSegment), in: 10...120, step: 5) }
                    Button(L("Practise Drawn Gestures…")) { controller.windows.showGesturePractice() }
                }
                Section(L("Scrolling with a mouse wheel")) {
                    Toggle(L("Reverse up and down (the trackpad keeps its own direction)"), isOn: s(\.reverseVertical))
                    Toggle(L("Reverse left and right"), isOn: s(\.reverseHorizontal))
                    Toggle(L("Swap the wheels"), isOn: s(\.swapWheels))
                    Toggle(L("Ignore sideways scrolling"), isOn: s(\.discardHorizontal))
                    Picker(L("Scrolling"), selection: s(\.scrollMode)) { ForEach(ScrollMode.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                    switch m.scrollMode {
                    case .lines: LabeledContent(L("Lines per notch")) { Stepper(m.linesPerNotch.formatted(), value: s(\.linesPerNotch), in: 1...20) }
                    case .pixels: LabeledContent(L("Points per notch")) { Stepper(m.pointsPerNotch.formatted(), value: s(\.pointsPerNotch), in: 5...400, step: 5) }
                    case .smooth:
                        LabeledContent(L("Distance per notch")) { Stepper("\(Int(m.smooth.step)) pt", value: s(\.smooth.step), in: 10...400, step: 10) }
                        LabeledContent(L("Glide time")) { Stepper("\(Int(m.smooth.durationMs)) ms", value: s(\.smooth.durationMs), in: 50...1000, step: 50) }
                        Toggle(L("Smooth up and down"), isOn: s(\.smooth.vertical))
                        Toggle(L("Smooth sideways"), isOn: s(\.smooth.horizontal))
                        Toggle(L("Act like a trackpad (experimental)"), isOn: s(\.smooth.trackpadPhases))
                    case .system: EmptyView()
                    }
                    if m.scrollMode != .system { Toggle(L("Fast turns scroll further"), isOn: s(\.scrollAcceleration)) }
                    Toggle(L("iPhone Mirroring scrolls like a trackpad"), isOn: s(\.mirroringSmooth))
                    ScrollModifiersEditor(model: model)
                    AppListField(label: L("Leave scrolling alone in"), apps: m.scrollExcludedApps) { v in model.change { $0.settings.mouse.scrollExcludedApps = v } }
                }
                Section(L("Pointer")) {
                    Toggle(L("Set the pointer speed here"), isOn: Binding(get: { m.pointerSpeed != nil }, set: { v in model.change { $0.settings.mouse.pointerSpeed = v ? 1 : nil } }))
                    if let v = m.pointerSpeed {
                        HStack { Slider(value: Binding(get: { v }, set: { nv in model.change { $0.settings.mouse.pointerSpeed = nv } }), in: 0...3); Text(v.formatted(.number.precision(.fractionLength(1)))).monospacedDigit() }
                    }
                    Toggle(L("Pointer acceleration"), isOn: s(\.pointerAcceleration))
                    Hint(L("Turning these off puts the system's setting back. They're put back when the app quits too."))
                    HStack {
                        Button(L("Pointer Position Window")) { PointerPositionWindow.shared.toggle(controller) }
                        Button(L("Add a Mouse Keys Group")) { MouseKeysGroup.add(model) }
                            .help(L("A mode with keys that move the pointer, click and scroll"))
                    }
                }
                Section(L("Devices")) {
                    if devices.isEmpty { Text(L("No pointing devices found.")).foregroundStyle(.secondary) }
                    ForEach(devices) { d in DeviceRow(model: model, device: d, last: MouseDevices.shared.lastUsed == d.name) }
                    HStack {
                        Button(L("Refresh")) { devices = MouseDevices.shared.list() }
                        Spacer()
                        Text(MouseDevices.shared.lastUsed.map { String(format: L("Last used: %@"), $0) } ?? "").font(.caption).foregroundStyle(.secondary)
                    }
                    Picker(L("Warn when a battery falls to"), selection: s(\.batteryWarnPercent)) {
                        Text(L("Off")).tag(0); ForEach([5, 10, 15, 20, 30], id: \.self) { Text("\($0)%").tag($0) }
                    }
                    Hint(L("Per-device settings need Input Monitoring, to tell which device moved. Vendor features (DPI, lighting, Logitech and Razer extras) aren't changed here."))
                }
            }
            .formStyle(.grouped)
        }
        .onAppear { devices = MouseDevices.shared.list() }
    }
}

struct DeviceRow: View {
    let model: AppModel
    let device: MouseDeviceInfo
    let last: Bool
    private var index: Int? { model.doc.settings.mouse.devices.firstIndex { $0.name == device.name } }
    private func rule(_ body: @escaping (inout MouseDeviceRule) -> Void) {
        model.change { d in
            if let i = d.settings.mouse.devices.firstIndex(where: { $0.name == device.name }) { body(&d.settings.mouse.devices[i]) }
            else { var r = MouseDeviceRule(name: device.name, vendor: device.vendor, product: device.product); body(&r); d.settings.mouse.devices.append(r) }
        }
    }
    var body: some View {
        let r = index.map { model.doc.settings.mouse.devices[$0] }
        DisclosureGroup {
            Toggle(L("Change this device's clicks and scrolls"), isOn: Binding(get: { r?.modify ?? true }, set: { v in rule { $0.modify = v } }))
            TriState(label: L("Reverse up and down"), value: r?.reverseVertical) { v in rule { $0.reverseVertical = v } }
            TriState(label: L("Reverse left and right"), value: r?.reverseHorizontal) { v in rule { $0.reverseHorizontal = v } }
            TriState(label: L("Swap the wheels"), value: r?.swapWheels) { v in rule { $0.swapWheels = v } }
            TriState(label: L("Swap the buttons"), value: r?.swapButtons) { v in rule { $0.swapButtons = v } }
            Picker(L("Scrolling"), selection: Binding(get: { r?.scrollMode }, set: { v in rule { $0.scrollMode = v } })) {
                Text(L("As set above")).tag(ScrollMode?.none)
                ForEach(ScrollMode.allCases, id: \.self) { Text(L($0.label)).tag(ScrollMode?.some($0)) }
            }
            if r != nil { Button(L("Use the general settings")) { model.change { $0.settings.mouse.devices.removeAll { $0.name == device.name } } } }
        } label: {
            HStack {
                Image(systemName: device.trackpad ? "rectangle.and.hand.point.up.left" : "computermouse")
                Text(device.name)
                if last { Text(L("in use")).font(.caption).padding(.horizontal, 5).background(Color.accentColor.opacity(0.2), in: Capsule()) }
                Spacer()
                Text(device.buttons > 0 ? String(format: L("%d buttons"), device.buttons) : "").font(.caption).foregroundStyle(.secondary)
                Text(device.transport).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct TriState: View {
    let label: String
    let value: Bool?
    let set: (Bool?) -> Void
    var body: some View {
        Picker(label, selection: Binding(get: { value }, set: set)) {
            Text(L("As set above")).tag(Bool?.none); Text(L("Yes")).tag(Bool?.some(true)); Text(L("No")).tag(Bool?.some(false))
        }
    }
}

struct ScrollModifiersEditor: View {
    let model: AppModel
    var body: some View {
        let list = model.doc.settings.mouse.scrollModifiers
        VStack(alignment: .leading, spacing: 6) {
            Text(L("While keys are held")).font(.callout)
            ForEach(list.indices, id: \.self) { i in
                HStack {
                    ModsToggles(label: L("Modifiers"), mods: list[i].mods) { m in model.change { $0.settings.mouse.scrollModifiers[i].mods = m } }
                    Picker("", selection: Binding(get: { list[i].effect }, set: { v in model.change { $0.settings.mouse.scrollModifiers[i].effect = v } })) {
                        ForEach(ScrollEffect.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                    }.labelsHidden().fixedSize()
                    if list[i].effect == .faster || list[i].effect == .slower {
                        Stepper("×\(list[i].factor.formatted())", value: Binding(get: { list[i].factor }, set: { v in model.change { $0.settings.mouse.scrollModifiers[i].factor = v } }), in: 1...10)
                    }
                    Button { model.change { _ = $0.settings.mouse.scrollModifiers.remove(at: i) } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
            }
            Button(L("Add")) { model.change { $0.settings.mouse.scrollModifiers.append(ScrollModifier(.bits(.option, .either), .faster)) } }
        }
    }
}

/// A list of apps by bundle ID, added from the running apps.
struct AppListField: View {
    let label: String
    let apps: [String]
    let set: ([String]) -> Void
    var body: some View {
        VStack(alignment: .leading) {
            Text(label).font(.callout)
            ForEach(apps, id: \.self) { a in
                HStack { Text(a).font(.caption.monospaced()); Spacer(); Button { set(apps.filter { $0 != a }) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless) }
            }
            Menu(L("Add an App")) {
                ForEach(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }, id: \.processIdentifier) { app in
                    Button(app.localizedName ?? app.bundleIdentifier!) { if let id = app.bundleIdentifier, !apps.contains(id) { set(apps + [id]) } }
                }
            }.fixedSize()
        }
    }
}

/// The ready-made mouse keys mode (H-A3.36, H-A6.32, H-A6.33).
enum MouseKeysGroup {
    @discardableResult
    static func add(_ model: AppModel) -> UUID {
        let g = model.newGroup()
        model.updateGroup(g) { gr in
            gr.name = L("Mouse Keys"); gr.icon = "computermouse"
            gr.mode.activation = .switched
        }
        // I J K L move (held, speeding up), U click, O right-click, H/; scroll, N hold the button.
        let keys: [(UInt16, String, Action)] = [
            (34, "Pointer up", .pointer(.move(.up, .normal, held: true))),
            (40, "Pointer down", .pointer(.move(.down, .normal, held: true))),
            (38, "Pointer left", .pointer(.move(.left, .normal, held: true))),
            (37, "Pointer right", .pointer(.move(.right, .normal, held: true))),
            (32, "Click", .pointer(.click(button: 0, count: 1, mods: [], phase: .click))),
            (31, "Right-click", .pointer(.click(button: 1, count: 1, mods: [], phase: .click))),
            (4, "Scroll up", .pointer(.scroll(.up, amount: 3, unit: .lines, smooth: true))),
            (41, "Scroll down", .pointer(.scroll(.down, amount: 3, unit: .lines, smooth: true))),
            (45, "Hold the button", .pointer(.click(button: 0, count: 1, mods: [], phase: .hold))),
        ]
        model.change { d in
            for (code, name, action) in keys {
                var it = Item(name: L(name), group: g)
                it.triggers = [Trigger.hotkey(Combo(code: code))]
                it.actions = [ActionStep(action)]
                d.items.append(it)
            }
        }
        return g
    }
}

// MARK: - Gesture practice (H-A6.15)

@Observable final class GesturePracticeState {
    var points: [CGPoint] = []
    var path = ""
    var segment = 30.0
}

struct GesturePracticeView: View {
    let model: AppModel
    @State private var state = GesturePracticeState()
    @State private var rec = GestureRecognizer()
    var body: some View {
        let matches = model.doc.items.filter { it in
            it.triggers.contains { t in if case .mouse(let m) = t.kind, case .gesture(let g) = m.event { return !state.path.isEmpty && GestureRecognizer.normalise(g) == state.path }; return false }
        }
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Draw with the mouse held down in the box.")).foregroundStyle(.secondary)
            Canvas { ctx, _ in
                var p = Path()
                if let f = state.points.first { p.move(to: f); for q in state.points.dropFirst() { p.addLine(to: q) } }
                ctx.stroke(p, with: .color(.accentColor), lineWidth: 3)
            }
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                if state.points.isEmpty { rec = GestureRecognizer(segment: model.doc.settings.mouse.gestureSegment); rec.begin(v.startLocation) }
                state.points.append(v.location); rec.add(v.location); state.path = rec.path
            }.onEnded { _ in state.points = [] })
            .frame(minHeight: 240)
            HStack {
                Text(state.path.isEmpty ? L("No shape yet") : GestureRecognizer.arrows(state.path)).font(.title2.monospaced())
                Spacer()
                Text(matches.isEmpty ? (state.path.isEmpty ? "" : L("No hotkey uses this shape")) : matches.map(\.name).joined(separator: ", "))
                    .foregroundStyle(matches.isEmpty ? Color.secondary : Color.accentColor)
            }
        }
        .padding(16)
        .frame(minWidth: 420, minHeight: 340)
    }
}

enum PointerTitles {
    /// The catalogue entry an action came from, for the editor's title.
    static func catalogName(_ p: PointerAction) -> String {
        switch p {
        case .move: return "Move the Pointer"
        case .moveTo: return "Move the Pointer to a Place"
        case .click: return "Click"
        case .clickLock: return "Click Lock"
        case .scroll: return "Scroll"
        case .save: return "Remember the Pointer Position"
        case .restore: return "Put the Pointer Back"
        case .highlight: return "Show Where the Pointer Is"
        case .positionWindow: return "Pointer Position Window"
        case .copyPosition: return "Copy the Pointer Position"
        case .autoscroll: return "Autoscroll"
        case .scrollBlock: return "Block Scrolling"
        case .axisLock: return "Scroll One Way Only"
        case .speed: return "Pointer Speed"
        case .acceleration: return "Pointer Acceleration"
        case .snapTo: return "Pointer to a Window Button"
        case .battery: return "Mouse and Trackpad Battery"
        case .practiceGestures: return "Practise Drawn Gestures"
        }
    }
}
