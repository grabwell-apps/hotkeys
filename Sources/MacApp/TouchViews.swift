import SwiftUI
import HotkeyCore

// MARK: - Gesture trigger (M12)

/// Edits a trackpad or Magic Mouse gesture trigger: the kind, its fingers, direction, edge or corner, the surface,
/// modifier keys, haptic feedback (H-A6.40–H-A6.62).
struct TouchTriggerFields: View {
    let trigger: TouchTrigger
    let set: (TouchTrigger) -> Void

    private var kind: TouchKind { trigger.gesture.kind }
    private var p: TouchParams { trigger.gesture.params }
    private func put(_ body: (inout TouchParams) -> Void) {
        var q = p; body(&q)
        var t = trigger; t.gesture = kind.make(q); set(t)
    }
    private func edit(_ body: (inout TouchTrigger) -> Void) { var t = trigger; body(&t); set(t) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker(L("Gesture"), selection: Binding(get: { kind }, set: { k in edit { $0.gesture = k.sample } })) {
                    ForEach(TouchKind.categories, id: \.self) { cat in
                        Section(L(cat)) {
                            ForEach(TouchKind.allCases.filter { $0.category == cat }, id: \.self) { Text(L($0.label)).tag($0) }
                        }
                    }
                }.fixedSize()
                Picker(L("On"), selection: Binding(get: { trigger.device }, set: { v in edit { $0.device = v } })) {
                    ForEach(TouchDeviceFilter.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }.fixedSize()
            }
            params
            HStack {
                ModsToggles(label: L("While holding"), mods: trigger.mods) { m in edit { $0.mods = m } }
            }
            HStack {
                Toggle(L("Haptic tap when it fires"), isOn: Binding(get: { trigger.haptic }, set: { v in edit { $0.haptic = v } }))
                if trigger.gesture.isClick {
                    Toggle(L("Let the click through"), isOn: Binding(get: { trigger.passThrough }, set: { v in edit { $0.passThrough = v } }))
                }
            }
            Hint(hint)
        }
    }

    @ViewBuilder private var params: some View {
        let ps = kind.params
        HStack {
            if ps.contains(.fingers) {
                let r = kind.fingerRange
                Stepper(fingerText, value: Binding(get: { min(max(p.fingers, r.lowerBound), r.upperBound) }, set: { v in put { $0.fingers = v } }), in: r)
                    .fixedSize()
            }
            if ps.contains(.resting) {
                Stepper(String(format: L("%d resting"), p.resting), value: Binding(get: { p.resting }, set: { v in put { $0.resting = v } }), in: 1...3).fixedSize()
            }
            if ps.contains(.direction) {
                Picker("", selection: Binding(get: { p.direction }, set: { v in put { $0.direction = v } })) {
                    ForEach(Direction4.allCases, id: \.self) { Text($0.glyph + " " + L($0.label)).tag($0) }
                }.labelsHidden().fixedSize()
            }
            if ps.contains(.edge) {
                Picker(L("Edge"), selection: Binding(get: { p.edge }, set: { v in put { $0.edge = v } })) {
                    ForEach(TouchEdge.allCases, id: \.self) { Text(L($0.label.capitalized)).tag($0) }
                }.fixedSize()
            }
            if ps.contains(.spot) {
                Picker(L("Where"), selection: Binding(get: { p.spot }, set: { v in put { $0.spot = v } })) {
                    ForEach(TouchSpot.allCases, id: \.self) { Text(L($0.label.capitalized)).tag($0) }
                }.fixedSize()
            }
            if ps.contains(.side) {
                Picker(L("Side"), selection: Binding(get: { p.side }, set: { v in put { $0.side = v } })) {
                    ForEach(TouchSide.allCases.filter { kind == .tipTap || p.fingers == 3 || $0 != .middle }, id: \.self) { Text(L($0.label.capitalized)).tag($0) }
                }.fixedSize()
            }
            if ps.contains(.corner) {
                Picker(L("Corner"), selection: Binding(get: { p.corner }, set: { v in put { $0.corner = v } })) {
                    ForEach(ScreenCorner.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }.fixedSize()
            }
            if ps.contains(.flag), let f = kind.flagLabels {
                Picker("", selection: Binding(get: { p.flag }, set: { v in put { $0.flag = v } })) {
                    Text(L(f.off)).tag(false); Text(L(f.on)).tag(true)
                }.labelsHidden().fixedSize()
            }
        }
        if ps.contains(.sequence) {
            HStack {
                Text(L("Fingers per tap"))
                TextField("2, 3, 2", text: Binding(get: { p.sequence.map(String.init).joined(separator: ", ") }, set: { v in
                    let seq = v.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }.map { min(max($0, 1), 5) }
                    if seq.count >= 2 { put { $0.sequence = Array(seq.prefix(8)) } }
                })).frame(width: 140).textFieldStyle(.roundedBorder)
            }
        }
        if ps.contains(.path) {
            HStack {
                Text(L("Shape"))
                TextField("↓→", text: Binding(get: { GestureRecognizer.arrows(p.path) }, set: { v in
                    let n = GestureRecognizer.normalise(v)
                    if !n.isEmpty { put { $0.path = n } }
                })).frame(width: 140).textFieldStyle(.roundedBorder)
                Text(L("Type arrows or U D L R")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var fingerText: String {
        let n = min(max(p.fingers, kind.fingerRange.lowerBound), kind.fingerRange.upperBound)
        if kind == .release && n == 0 { return L("Any number of fingers") }
        if n >= 6 { return L("Whole hand") }
        if kind == .pinch && n > 2 { return String(format: L("Thumb + %d fingers"), n - 1) }
        return n == 1 ? L("1 finger") : String(format: L("%d fingers"), n)
    }

    private var hint: String {
        if trigger.gesture.isContinuous {
            return L("Runs again at every step while the fingers move; {var:TriggerValue} holds the position (0–100 along an edge) or the step count.")
        }
        switch kind {
        case .click, .clickHarder, .cornerClick: return L("The click is held back and replaced by this hotkey unless it's let through.")
        case .forceClick, .forceClickHarder: return L("Force Touch trackpads only. The ordinary click still goes through first.")
        case .tap, .doubleTap, .tapAt: return L("A single tap waits briefly when a double tap with the same fingers is also set up.")
        default: return L("macOS's own gestures still work: turn off clashing ones in System Settings ▸ Trackpad.")
        }
    }
}

// MARK: - Settings tab

struct TrackpadSettingsTab: View {
    @Bindable var model: AppModel
    let controller: AppController

    private func b<T>(_ kp: WritableKeyPath<TrackpadSettings, T>) -> Binding<T> {
        Binding(get: { model.doc.settings.trackpad[keyPath: kp] }, set: { v in model.change { $0.settings.trackpad[keyPath: kp] = v } })
    }
    private func ms(_ label: String, _ kp: WritableKeyPath<TrackpadSettings, Int>, zero: String = "0") -> some View {
        MsField(label: label, value: model.doc.settings.trackpad[keyPath: kp], zeroMeans: zero) { v in model.change { $0.settings.trackpad[keyPath: kp] = v } }
    }
    private func fraction(_ label: String, _ kp: WritableKeyPath<TrackpadSettings, Double>, _ range: ClosedRange<Double>) -> some View {
        HStack {
            Text(label)
            Slider(value: b(kp), in: range)
            Text(String(format: "%.0f%%", model.doc.settings.trackpad[keyPath: kp] * 100)).monospacedDigit().frame(width: 44, alignment: .trailing)
        }
    }
    private var t: TrackpadController? { controller.trackpad }

    var body: some View {
        ScrollView {
            Form {
                Section {
                    Toggle(L("Trackpad and Magic Mouse gestures"), isOn: b(\.enabled))
                    statusLine
                    Toggle(L("Built-in trackpad"), isOn: b(\.useBuiltIn))
                    Toggle(L("Magic Trackpad and other trackpads"), isOn: b(\.useMagicTrackpad))
                    Toggle(L("Magic Mouse"), isOn: b(\.useMagicMouse))
                    Toggle(L("Ignore the built-in trackpad while another trackpad is connected"), isOn: b(\.ignoreBuiltInWithExternal))
                    Toggle(L("Start again after waking"), isOn: b(\.relaunchAfterWake))
                    Button(L("Open Live View…")) { controller.windows.showTrackpadLive() }
                } header: { Text(L("Gestures")) } footer: {
                    Hint(L("Gestures read the trackpad through a private part of macOS; a macOS update can stop them until the app is updated. macOS's own gestures keep working: turn off clashing ones in System Settings ▸ Trackpad."))
                }
                Section(L("Recognition")) {
                    HStack { ms(L("Tap at most"), \.tapMaxMs); ms(L("Double tap within"), \.doubleTapMs) }
                    HStack { ms(L("Long touch after"), \.longTouchMs); ms(L("Swipe within"), \.swipeMaxMs) }
                    HStack { ms(L("Fingers rest after"), \.restMs); ms(L("Tap sequence gap"), \.sequenceGapMs) }
                    fraction(L("Swipe distance"), \.swipeDistance, 0.05...0.4)
                    fraction(L("Tap movement allowed"), \.tapMaxMove, 0.01...0.1)
                    fraction(L("Edge area"), \.edgeBand, 0.03...0.25)
                    fraction(L("Corner and side tap area"), \.spotBand, 0.1...0.4)
                    fraction(L("Continuous step"), \.fluidStep, 0.02...0.2)
                    HStack {
                        Text(L("Pinch at"))
                        Slider(value: b(\.pinchRatio), in: 1.2...3)
                        Text(String(format: "×%.1f", model.doc.settings.trackpad.pinchRatio)).monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                    HStack {
                        Text(L("Rotate at"))
                        Slider(value: b(\.rotateDegrees), in: 10...90)
                        Text(String(format: "%.0f°", model.doc.settings.trackpad.rotateDegrees)).monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                    HStack {
                        Text(L("One finger harder at"))
                        Slider(value: b(\.harderRatio), in: 1.1...3)
                        Text(String(format: "×%.1f", model.doc.settings.trackpad.harderRatio)).monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
                Section(L("Fingers, palms and typing")) {
                    Toggle(L("Ignore palms"), isOn: b(\.ignorePalms))
                    HStack {
                        Text(L("Palm size"))
                        Slider(value: b(\.palmSize), in: 5...60)
                        Text(String(format: "%.0f", model.doc.settings.trackpad.palmSize)).monospacedDigit().frame(width: 44, alignment: .trailing)
                    }.disabled(!model.doc.settings.trackpad.ignorePalms)
                    Toggle(L("Ignore a resting thumb at the bottom edge"), isOn: b(\.ignoreThumbs))
                    fraction(L("Ignored border"), \.ignoredBorder, 0...0.2)
                    HStack {
                        Text(L("Smallest touch"))
                        Slider(value: b(\.minTouchSize), in: 0...20)
                        Text(String(format: "%.0f", model.doc.settings.trackpad.minTouchSize)).monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                    HStack { ms(L("A finger counts after"), \.touchDelayMs); ms(L("A lifted finger counts for"), \.releaseDelayMs) }
                    ms(L("Pause gestures after typing for"), \.typingGuardMs, zero: L("off"))
                    Hint(L("Live View shows each contact's size, to set the palm size. After typing, touching the middle of the trackpad ends the pause at once."))
                }
                Section(L("Magic Mouse")) {
                    Toggle(L("Tap to click"), isOn: b(\.magicMouseTapToClick))
                    Toggle(L("Two-finger tap: right click"), isOn: b(\.magicMouseTwoFingerRightClick))
                    Toggle(L("Tap on the right side: right click"), isOn: b(\.magicMouseRightSideRightClick))
                    Hint(L("Only when no hotkey uses the same tap."))
                }
                Section {
                    Toggle(L("Keep a history of recognised gestures"), isOn: b(\.keepHistory))
                    if let t, !t.history.isEmpty {
                        ForEach(t.history.suffix(12).reversed()) { line in
                            HStack {
                                Image(systemName: line.fired ? "bolt.fill" : "hand.point.up.left").foregroundStyle(line.fired ? Color.accentColor : .secondary)
                                Text(line.text)
                                Spacer()
                                Text(line.time, style: .time).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Button(L("Clear")) { t.clearHistory() }
                    }
                } header: { Text(L("History")) }
            }
            .formStyle(.grouped)
        }
    }

    @ViewBuilder private var statusLine: some View {
        if let t {
            if !t.available {
                Label(L("This macOS doesn't offer the trackpad readings gestures need."), systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            } else if t.running {
                Label(String(format: L("Reading: %@"), t.devices.map { L($0.label) }.joined(separator: ", ")), systemImage: "hand.point.up.left.fill")
                    .foregroundStyle(.secondary)
            } else {
                Label(L("Not reading: no gesture, finger condition or Magic Mouse tap is set up."), systemImage: "hand.point.up.left").foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Live View (H-A6.66)

/// The fingers on the trackpad as the app sees them, with their sizes, and the last gesture recognised.
struct TrackpadLiveView: View {
    let trackpad: TrackpadController
    let model: AppModel
    private var settings: TrackpadSettings { model.doc.settings.trackpad }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.12))
                    RoundedRectangle(cornerRadius: 12).strokeBorder(Color.secondary.opacity(0.4))
                    if settings.edgeBand > 0 {
                        Rectangle().strokeBorder(Color.secondary.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .frame(width: w * (1 - 2 * settings.edgeBand), height: h * (1 - 2 * settings.edgeBand))
                            .offset(x: w * settings.edgeBand, y: h * settings.edgeBand)
                    }
                    ForEach(trackpad.liveFrame?.touches ?? [], id: \.id) { t in
                        let palm = settings.ignorePalms && t.size > settings.palmSize
                        let d = max(18, min(80, t.size * 3))
                        Circle().fill(palm ? Color.orange.opacity(0.5) : Color.accentColor.opacity(0.6))
                            .frame(width: d, height: d)
                            .overlay(Text(String(format: "%.0f", t.size)).font(.caption2.monospacedDigit()).foregroundStyle(.white))
                            .position(x: t.x * w, y: t.y * h)
                    }
                }
            }
            .aspectRatio(1.6, contentMode: .fit)
            .frame(minWidth: 320, minHeight: 200)
            HStack {
                Text(trackpad.liveFrame.map { String(format: L("%d contacts · %@"), $0.touches.count, L($0.kind.label)) } ?? L("Touch the trackpad"))
                    .foregroundStyle(.secondary)
                Spacer()
                if !trackpad.liveSeen.isEmpty { Label(trackpad.liveSeen, systemImage: "hand.point.up.left.fill") }
            }
            .font(.callout)
            Hint(L("Numbers are contact sizes; orange contacts count as palms and are ignored."))
        }
        .padding(16)
        .onAppear { trackpad.liveOpen = true }
        .onDisappear { trackpad.liveOpen = false }
    }
}
