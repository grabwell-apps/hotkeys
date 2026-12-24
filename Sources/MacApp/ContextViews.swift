import AppKit
import HotkeyCore
import SwiftUI

// MARK: - Picking an app by pointing (H-A4.5)

enum PointAtWindow {
    static var testApp: AppRef?
    private static var monitor: Any?

    /// Waits for the next click anywhere and reports the app whose window is under it.
    static func pick(_ done: @escaping (AppRef?) -> Void) {
        if System.selfTest { System.record("point at window"); return done(testApp) }
        if let m = MenuTarget.shared.controller?.model { Feedback.shared.hud(L("Click a window of the app to add (Esc cancels)"), model: m, seconds: 10) }
        monitor.map(NSEvent.removeMonitor)
        var keyMonitor: Any?
        func finish(_ a: AppRef?) {
            monitor.map(NSEvent.removeMonitor); monitor = nil
            keyMonitor.map(NSEvent.removeMonitor); keyMonitor = nil
            Feedback.shared.hideHUD()
            done(a)
        }
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { e in if e.keyCode == 53 { finish(nil) } }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { _ in
            guard let app = System.appUnderPointer(), app.bundleIdentifier != "com.apple.dock", app.bundleIdentifier != Bundle.main.bundleIdentifier,
                  let b = app.bundleIdentifier else {
                finish(nil)
                System.notify(title: L("No app there"), subtitle: "", body: L("Click a window of the app you want; the desktop, Dock and menu bar don't count."), sound: false)
                return
            }
            finish(AppRef(bundleID: b, name: app.localizedName ?? b, path: app.bundleURL?.path))
        }
    }
}

// MARK: - App lists with groups, matching and pointing (H-A4.2, H-A4.4–H-A4.6)

struct AppScopeEditor: View {
    let model: AppModel
    let scope: AppScope
    var title = L("Works in")
    let set: (AppScope) -> Void

    var body: some View {
        Picker(title, selection: Binding(get: { scope.mode }, set: { v in var s = scope; s.mode = v; set(s) })) {
            ForEach(AppScope.Mode.allCases, id: \.self) { Text(L($0.label)).tag($0) }
        }
        if scope.mode != .all {
            ForEach(Array(scope.apps.enumerated()), id: \.offset) { i, a in
                HStack {
                    AppBadge(app: a)
                    if a.by != .bundleID { Text(L(a.by.label)).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Menu {
                        Picker(L("Match by"), selection: Binding(get: { a.by }, set: { v in var s = scope; s.apps[i].matchBy = v == .bundleID ? nil : v; set(s) })) {
                            ForEach(AppMatchBy.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                        }
                    } label: { Image(systemName: "slider.horizontal.3") }
                        .menuStyle(.borderlessButton).fixedSize().help(L("How this app is recognised"))
                    if a.by == .regex || a.by == .executable || a.by == .name {
                        TextField("", text: Binding(get: { a.pattern ?? (a.by == .regex ? a.bundleID : a.name) },
                                                    set: { v in var s = scope; s.apps[i].pattern = v; set(s) }))
                            .frame(width: 160).textFieldStyle(.roundedBorder)
                    }
                    Button { var s = scope; s.apps.remove(at: i); set(s) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
            }
            ForEach(model.doc.appGroups.filter { (scope.appGroups ?? []).contains($0.id) }) { g in
                HStack {
                    Label(g.name, systemImage: "square.stack.3d.up").font(.callout)
                    Text(String(format: L("%d apps"), g.apps.count)).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button { var s = scope; s.appGroups?.removeAll { $0 == g.id }; set(s) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
            }
            if scope.needsApps {
                Label(L("Choose at least one app."), systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Spacer()
                RunningAppsMenu { a in add(a) }
                if !model.doc.appGroups.isEmpty {
                    Menu(L("App Group")) {
                        ForEach(model.doc.appGroups) { g in
                            Button(g.name) { var s = scope; if !(s.appGroups ?? []).contains(g.id) { s.appGroups = (s.appGroups ?? []) + [g.id] }; set(s) }
                        }
                    }.fixedSize()
                }
                Button(L("Point at a Window…")) { PointAtWindow.pick { a in if let a { add(a) } } }
                Button(L("Other…")) { if let a = AppPicker.pick() { add(a) } }
                Button(L("Other Executable…")) { if let a = AppPicker.pickExecutable() { add(a) } }
            }
        }
    }

    private func add(_ a: AppRef) { var s = scope; if !s.apps.contains(a) { s.apps.append(a) }; set(s) }
}

extension AppPicker {
    /// Any program, matched by its executable name (H-A4.4).
    static func pickExecutable() -> AppRef? {
        if System.selfTest { return nil }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true; panel.canChooseDirectories = false; panel.treatsFilePackagesAsDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        var a = AppRef(bundleID: "", name: url.lastPathComponent, path: url.path)
        a.matchBy = .executable
        a.pattern = url.lastPathComponent
        return a
    }
}

// MARK: - Conditions (H-A4.33)

/// Any / All / None / Not all of a list, with nested groups, a live "currently true" badge and the text form.
struct ConditionEditor: View {
    let model: AppModel
    let controller: AppController
    let condition: ConditionSet
    var depth = 0
    let set: (ConditionSet) -> Void
    @State private var showText = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker("", selection: Binding(get: { condition.join }, set: { v in var c = condition; c.join = v; set(c) })) {
                    ForEach(ConditionJoin.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }
                .labelsHidden().fixedSize()
                Spacer()
                if depth == 0 { LiveBadge(controller: controller, condition: condition) }
            }
            ForEach(Array(condition.items.enumerated()), id: \.offset) { i, item in
                HStack(alignment: .top) {
                    ConditionItemRow(model: model, controller: controller, item: item, depth: depth) { n in var c = condition; c.items[i] = n; set(c) }
                    Button { var c = condition; c.items.remove(at: i); set(c) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless).help(L("Remove this condition"))
                }
                .padding(.leading, CGFloat(depth) * 12)
            }
            HStack {
                AddConditionMenu(model: model, depth: depth) { n in var c = condition; c.items.append(n); set(c) }
                if depth == 0 {
                    Spacer()
                    Button(showText ? L("Hide Text") : L("View as Text")) { showText.toggle() }.buttonStyle(.link).font(.caption)
                }
            }
            if showText && depth == 0 {
                Text(condition.text { model.doc.group($0)?.name ?? L("a mode") })
                    .font(.caption.monospaced()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// "Currently true / false", checked once a second while shown (H-A4.33).
struct LiveBadge: View {
    let controller: AppController
    let condition: ConditionSet
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let on = controller.host.engine.checkNow(condition)
            Text(on ? L("Currently true") : L("Currently false"))
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background((on ? Color.green : Color.secondary).opacity(0.18), in: Capsule())
        }
    }
}

struct AddConditionMenu: View {
    let model: AppModel
    let depth: Int
    let add: (ConditionItem) -> Void
    var body: some View {
        Menu(L("Add Condition")) {
            Section(L("Apps and windows")) {
                Button(L("Front App")) { add(.frontApp(AppScope(.only))) }
                Button(L("Running Apps")) { add(.running([], .running)) }
                Button(L("Front Window")) { add(.frontWindow(.title(TextMatch()))) }
                Button(L("Any Window")) { add(.anyWindow(nil, TextMatch())) }
                Button(L("Focused Element")) { add(.focusedElement(.role, TextMatch(.is, "AXTextField"))) }
            }
            Section(L("Keyboard and devices")) {
                Button(L("Keyboard Used")) { add(.keyboard(.builtIn)) }
                Button(L("Device Connected")) { add(.deviceConnected(TextMatch())) }
                Button(L("Keyboard Type")) { add(.keyboardType(.ansi)) }
                Button(L("Input Source")) { add(.inputSource(.language, TextMatch(.is, "en"))) }
                Button(L("Lock Key")) { add(.lockKey(.capsLock, true)) }
                Button(L("Keys Held")) { add(.keysHeld([.code(KeyCodes.space)])) }
                Button(L("Mouse Button Down")) { add(.mouseButton(1)) }
                Button(L("Fingers on the Trackpad")) { add(.fingers(FingerTest())) }
                Button(L("Key Pressed Just Before")) { add(.recentKey(.code(KeyCodes.escape), withinMs: 500)) }
            }
            Section(L("State")) {
                if let m = model.doc.modes.first { Button(L("Mode")) { add(.mode(m.id, true)) } }
                Button(L("System Value")) { add(.system(.darkMode, true)) }
                Button(L("Pointer")) { add(.pointer(.overMenuBar)) }
                Button(L("Display")) { add(.display(.count(atLeast: 2))) }
                Button(L("This Mac")) { add(.thisMac([MacRef(id: System.macID, name: System.macName)])) }
                Button(L("Days and Hours")) { add(.time(TimeWindow())) }
            }
            if depth < 3 {
                Divider()
                Button(L("Group of Conditions")) { add(.group(ConditionSet(.any))) }
            }
        }
        .fixedSize()
    }
}

struct TextMatchFields: View {
    let match: TextMatch
    let set: (TextMatch) -> Void
    var body: some View {
        HStack {
            Picker("", selection: Binding(get: { match.test }, set: { v in var m = match; m.test = v; set(m) })) {
                ForEach(TextTest.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }.labelsHidden().fixedSize()
            if match.test.needsValue {
                TextField("", text: Binding(get: { match.value }, set: { v in var m = match; m.value = v; set(m) })).textFieldStyle(.roundedBorder)
            }
            if !match.isValid { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help(L("Not a valid regular expression")) }
        }
    }
}

struct ConditionItemRow: View {
    let model: AppModel
    let controller: AppController
    let item: ConditionItem
    let depth: Int
    let set: (ConditionItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L(item.kindLabel)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            fields
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var fields: some View {
        switch item {
        case .group(let s):
            ConditionEditor(model: model, controller: controller, condition: s, depth: depth + 1) { set(.group($0)) }
                .padding(6).background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
        case .frontApp(let sc):
            AppScopeEditor(model: model, scope: sc, title: L("The front app")) { set(.frontApp($0)) }
        case .running(let apps, let st):
            Picker("", selection: Binding(get: { st }, set: { set(.running(apps, $0)) })) {
                ForEach(RunningState.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }.labelsHidden().fixedSize()
            AppScopeEditor(model: model, scope: AppScope(.only, apps), title: L("Apps")) { set(.running($0.resolved(model.doc.appGroups).apps, st)) }
        case .frontWindow(let w):
            Picker("", selection: Binding(get: { WindowKind(w) }, set: { k in set(.frontWindow(k.make(w))) })) {
                ForEach(WindowKind.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }.labelsHidden().fixedSize()
            if case .title(let m) = w { TextMatchFields(match: m) { set(.frontWindow(.title($0))) } }
        case .anyWindow(let app, let m):
            HStack {
                Text(app.map { String(format: L("Windows of %@"), $0.name) } ?? L("Windows of any app")).font(.callout)
                RunningAppsMenu { a in set(.anyWindow(a, m)) }
                if app != nil { Button(L("Any App")) { set(.anyWindow(nil, m)) } }
            }
            TextMatchFields(match: m) { set(.anyWindow(app, $0)) }
        case .focusedElement(let f, let m):
            HStack {
                Picker("", selection: Binding(get: { f }, set: { set(.focusedElement($0, m)) })) {
                    ForEach(ElementField.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }.labelsHidden().fixedSize()
                TextMatchFields(match: m) { set(.focusedElement(f, $0)) }
            }
        case .keyboard(let k):
            Picker("", selection: Binding(get: { k }, set: { set(.keyboard($0)) })) {
                Text(L("Built-in keyboard")).tag(KeyboardMatch.builtIn)
                ForEach(model.keyboards) { kb in Text(kb.name).tag(KeyboardMatch.device(kb)) }
                if k != .builtIn && !model.keyboards.contains(where: k.matches) { Text(k.label).tag(k) }
            }.labelsHidden().fixedSize()
            Hint(L("Telling keyboards apart needs Input Monitoring (System Settings › Privacy & Security). Without it the hotkey works on every keyboard."))
        case .deviceConnected(let m):
            TextMatchFields(match: m) { set(.deviceConnected($0)) }
        case .keyboardType(let t):
            Picker("", selection: Binding(get: { t }, set: { set(.keyboardType($0)) })) {
                ForEach([KeyboardType.ansi, .iso, .jis], id: \.self) { Text($0.label).tag($0) }
            }.pickerStyle(.segmented).fixedSize()
        case .inputSource(let f, let m):
            HStack {
                Picker("", selection: Binding(get: { f }, set: { set(.inputSource($0, m)) })) {
                    ForEach(InputSourceField.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }.labelsHidden().fixedSize()
                TextMatchFields(match: m) { set(.inputSource(f, $0)) }
            }
        case .lockKey(let k, let on):
            HStack {
                Picker("", selection: Binding(get: { k }, set: { set(.lockKey($0, on)) })) {
                    ForEach(LockKey.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }.labelsHidden().fixedSize()
                Picker("", selection: Binding(get: { on }, set: { set(.lockKey(k, $0)) })) { Text(L("is on")).tag(true); Text(L("is off")).tag(false) }
                    .labelsHidden().fixedSize()
            }
        case .keysHeld(let ks):
            KeyIDListField(title: L("Keys"), keys: ks) { set(.keysHeld($0)) }
        case .mouseButton(let b):
            Stepper(String(format: L("Button %d"), b + 1), value: Binding(get: { b }, set: { set(.mouseButton(max(0, min($0, 15)))) }), in: 0...15)
        case .recentKey(let k, let ms):
            HStack {
                KeyIDField(label: L("Key"), key: k) { set(.recentKey($0, withinMs: ms)) }
                MsField(label: L("within"), value: ms, zeroMeans: "0") { set(.recentKey(k, withinMs: $0)) }
            }
        case .mode(let id, let on):
            HStack {
                Picker("", selection: Binding(get: { id }, set: { set(.mode($0, on)) })) {
                    ForEach(model.doc.modes) { Text($0.name).tag($0.id) }
                }.labelsHidden().fixedSize()
                Picker("", selection: Binding(get: { on }, set: { set(.mode(id, $0)) })) { Text(L("is on")).tag(true); Text(L("is off")).tag(false) }
                    .labelsHidden().fixedSize()
            }
        case .system(let v, let on):
            HStack {
                Picker("", selection: Binding(get: { v }, set: { set(.system($0, on)) })) {
                    ForEach(SystemValue.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }.labelsHidden().fixedSize()
                Picker("", selection: Binding(get: { on }, set: { set(.system(v, $0)) })) { Text(L("true")).tag(true); Text(L("false")).tag(false) }
                    .labelsHidden().fixedSize()
            }
        case .pointer(let p):
            Picker("", selection: Binding(get: { PointerKind(p) }, set: { k in set(.pointer(k.make(p))) })) {
                ForEach(PointerKind.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }.labelsHidden().fixedSize()
            if case .overApp(let a) = p { HStack { AppBadge(app: a); RunningAppsMenu { set(.pointer(.overApp($0))) } } }
            if case .inArea(let x0, let y0, let x1, let y1) = p {
                HStack {
                    PercentField(label: L("Across from"), value: x0) { set(.pointer(.inArea(x0: $0, y0: y0, x1: x1, y1: y1))) }
                    PercentField(label: L("to"), value: x1) { set(.pointer(.inArea(x0: x0, y0: y0, x1: $0, y1: y1))) }
                    PercentField(label: L("Down from"), value: y0) { set(.pointer(.inArea(x0: x0, y0: $0, x1: x1, y1: y1))) }
                    PercentField(label: L("to"), value: y1) { set(.pointer(.inArea(x0: x0, y0: y0, x1: x1, y1: $0))) }
                }
            }
        case .display(let d):
            Picker("", selection: Binding(get: { DisplayKind(d) }, set: { k in set(.display(k.make(d))) })) {
                ForEach(DisplayKind.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }.labelsHidden().fixedSize()
            switch d {
            case .pointerOn(let m): TextMatchFields(match: m) { set(.display(.pointerOn($0))) }
            case .windowOn(let m): TextMatchFields(match: m) { set(.display(.windowOn($0))) }
            case .connected(let m): TextMatchFields(match: m) { set(.display(.connected($0))) }
            case .count(let n): Stepper(String(format: L("At least %d"), n), value: Binding(get: { n }, set: { set(.display(.count(atLeast: max(1, $0)))) }), in: 1...8)
            }
        case .thisMac(let macs):
            Text(macs.map(\.name).joined(separator: ", ")).font(.callout)
            if !macs.contains(where: { $0.id == System.macID }) {
                Button(L("Add This Mac")) { set(.thisMac(macs + [MacRef(id: System.macID, name: System.macName)])) }
            }
        case .time(let tw):
            TimeWindowFields(window: tw) { set(.time($0)) }
        case .fingers(let f):
            FingerTestFields(test: f) { set(.fingers($0)) }
        }
    }
}

/// "Fingers rest on the trackpad" (M12, H-A4.30): how many, where, or a palm.
struct FingerTestFields: View {
    let test: FingerTest
    let set: (FingerTest) -> Void
    var body: some View {
        HStack {
            Picker("", selection: Binding(get: { test.palm }, set: { var t = test; t.palm = $0; set(t) })) {
                Text(L("Fingers")).tag(false); Text(L("A palm")).tag(true)
            }.labelsHidden().fixedSize()
            if !test.palm {
                Picker("", selection: Binding(get: { test.exactly }, set: { var t = test; t.exactly = $0; set(t) })) {
                    Text(L("at least")).tag(false); Text(L("exactly")).tag(true)
                }.labelsHidden().fixedSize()
                Stepper("\(test.count)", value: Binding(get: { test.count }, set: { var t = test; t.count = max(0, min($0, 10)); set(t) }), in: 0...10)
                    .fixedSize()
                Picker("", selection: Binding(get: { test.region }, set: { var t = test; t.region = $0; set(t) })) {
                    ForEach(FingerTest.Region.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }.labelsHidden().fixedSize()
            }
        }
        Text(L("Read from the trackpad while the keys are pressed, e.g. a thumb resting on the left half makes keys work as a layer."))
            .font(.caption).foregroundStyle(.secondary)
    }
}

private enum WindowKind: String, CaseIterable {
    case exists, none, title, fullScreen, notFullScreen
    init(_ w: WindowTest) {
        switch w { case .exists: self = .exists; case .none: self = .none; case .title: self = .title; case .fullScreen(let b): self = b ? .fullScreen : .notFullScreen }
    }
    var label: String {
        switch self {
        case .exists: return "exists"; case .none: return "doesn't exist"; case .title: return "title"
        case .fullScreen: return "is full screen"; case .notFullScreen: return "is not full screen"
        }
    }
    func make(_ old: WindowTest) -> WindowTest {
        switch self {
        case .exists: return .exists; case .none: return .none
        case .title: if case .title = old { return old }; return .title(TextMatch())
        case .fullScreen: return .fullScreen(true); case .notFullScreen: return .fullScreen(false)
        }
    }
}

private enum PointerKind: String, CaseIterable {
    case dock, menuBar, neither, app, area
    init(_ p: PointerTest) {
        switch p { case .overDock: self = .dock; case .overMenuBar: self = .menuBar; case .overNeither: self = .neither; case .overApp: self = .app; case .inArea: self = .area }
    }
    var label: String {
        switch self {
        case .dock: return "is over the Dock"; case .menuBar: return "is over the menu bar"; case .neither: return "is over neither"
        case .app: return "is over a window of an app"; case .area: return "is in an area of the screen"
        }
    }
    func make(_ old: PointerTest) -> PointerTest {
        switch self {
        case .dock: return .overDock; case .menuBar: return .overMenuBar; case .neither: return .overNeither
        case .app: if case .overApp = old { return old }; return .overApp(AppRef(bundleID: "com.apple.finder", name: "Finder"))
        case .area: if case .inArea = old { return old }; return .inArea(x0: 0, y0: 0, x1: 0.1, y1: 0.1)
        }
    }
}

private enum DisplayKind: String, CaseIterable {
    case pointerOn, windowOn, connected, count
    init(_ d: DisplayTest) {
        switch d { case .pointerOn: self = .pointerOn; case .windowOn: self = .windowOn; case .connected: self = .connected; case .count: self = .count }
    }
    var label: String {
        switch self {
        case .pointerOn: return "The pointer's display"; case .windowOn: return "The front window's display"
        case .connected: return "A display is connected"; case .count: return "Number of displays"
        }
    }
    func make(_ old: DisplayTest) -> DisplayTest {
        if DisplayKind(old) == self { return old }
        switch self {
        case .pointerOn: return .pointerOn(TextMatch()); case .windowOn: return .windowOn(TextMatch())
        case .connected: return .connected(TextMatch()); case .count: return .count(atLeast: 2)
        }
    }
}

struct PercentField: View {
    let label: String
    let value: Double
    let set: (Double) -> Void
    var body: some View {
        HStack(spacing: 2) {
            Text(label).font(.caption)
            TextField("", value: Binding(get: { Int((value * 100).rounded()) }, set: { set(Double(max(0, min($0, 100))) / 100) }), format: .number)
                .frame(width: 42).textFieldStyle(.roundedBorder)
            Text("%").font(.caption)
        }
    }
}

struct TimeWindowFields: View {
    let window: TimeWindow
    let set: (TimeWindow) -> Void
    private let names = ["S", "M", "T", "W", "T", "F", "S"]
    var body: some View {
        HStack {
            ForEach(1...7, id: \.self) { d in
                Toggle(names[d - 1], isOn: Binding(get: { window.days.contains(d) }, set: { on in
                    var w = window; w.days.removeAll { $0 == d }; if on { w.days.append(d); w.days.sort() }; set(w)
                })).toggleStyle(.button).controlSize(.small)
            }
        }
        HStack {
            DatePicker(L("From"), selection: Binding(get: { date(window.startMinute) }, set: { var w = window; w.startMinute = minutes($0); set(w) }),
                       displayedComponents: .hourAndMinute)
            DatePicker(L("to"), selection: Binding(get: { date(window.endMinute) }, set: { var w = window; w.endMinute = minutes($0); set(w) }),
                       displayedComponents: .hourAndMinute)
        }.fixedSize()
        Hint(L("An end before the start runs past midnight. A start or end missed while the Mac was asleep counts at wake."))
    }
    private func date(_ m: Int) -> Date { Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date() }
    private func minutes(_ d: Date) -> Int { let c = Calendar.current.dateComponents([.hour, .minute], from: d); return (c.hour ?? 0) * 60 + (c.minute ?? 0) }
}

// MARK: - Macs (H-A4.32)

struct MacScopeFields: View {
    let scope: MacScope
    let set: (MacScope) -> Void
    var body: some View {
        Picker(L("Macs"), selection: Binding(get: { scope.mode }, set: { v in
            var s = scope; s.mode = v
            if v != .all && s.macs.isEmpty { s.macs = [MacRef(id: System.macID, name: System.macName)] }
            set(s)
        })) {
            ForEach(MacScope.Mode.allCases, id: \.self) { Text(L($0.label)).tag($0) }
        }
        if scope.mode != .all {
            ForEach(scope.macs, id: \.id) { m in
                HStack {
                    Label(m.name + (m.id == System.macID ? " " + L("(this Mac)") : ""), systemImage: "desktopcomputer")
                    Spacer()
                    Button { var s = scope; s.macs.removeAll { $0.id == m.id }; set(s) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
            }
            if !scope.macs.contains(where: { $0.id == System.macID }) {
                Button(L("Add This Mac")) { var s = scope; s.macs.append(MacRef(id: System.macID, name: System.macName)); set(s) }
            }
            Hint(L("For settings shared between Macs. A new Mac starts with the group off when “Only on these Macs” is chosen."))
        }
    }
}

// MARK: - Condition trigger (H-A4.81)

struct ConditionWatchFields: View {
    let model: AppModel
    let controller: AppController
    let watch: ConditionWatch
    let set: (ConditionWatch) -> Void
    var body: some View {
        Picker(L("Run when"), selection: Binding(get: { watch.edge }, set: { v in var w = watch; w.edge = v; set(w) })) {
            ForEach(ConditionWatch.Edge.allCases, id: \.self) { Text(L("the condition") + " " + L($0.label)).tag($0) }
        }
        let groups = model.doc.groups.filter { $0.condition != nil }
        Picker(L("Condition"), selection: Binding(get: { watch.group }, set: { v in var w = watch; w.group = v; set(w) })) {
            Text(L("Its own (below)")).tag(UUID?.none)
            ForEach(groups) { g in Text(String(format: L("Group “%@”"), g.name)).tag(Optional(g.id)) }
        }
        if watch.group == nil {
            ConditionEditor(model: model, controller: controller, condition: watch.condition) { c in var w = watch; w.condition = c; set(w) }
            if watch.condition.contains(where: \.perKeyPress) {
                Hint(L("Keyboard used, keys held and keys pressed before only count when a key is pressed, so they are never true here."))
            }
        }
        Hint(L("Checked when the front app changes, after wake, when displays change, and once a second."))
    }
}

// MARK: - Settings ▸ Context

struct ContextSettingsTab: View {
    let model: AppModel
    let controller: AppController
    private var c: ContextSettings { model.doc.settings.context }
    private func set(_ b: @escaping (inout ContextSettings) -> Void) { model.change { b(&$0.settings.context) } }
    @State private var devices: [DeviceInfo] = []

    var body: some View {
        Form {
            Section {
                Picker(L("When an app's hotkey and a condition group's hotkey share keys"), selection: Binding(get: { c.conflictPolicy }, set: { v in set { $0.conflictPolicy = v } })) {
                    ForEach(ConflictPolicy.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }
                LabeledContent(L("A condition still being checked after")) {
                    HStack(spacing: 4) {
                        TextField("", value: Binding(get: { c.conditionTimeoutMs }, set: { v in set { $0.conditionTimeoutMs = max(10, min(v, 1000)) } }), format: .number)
                            .frame(width: 60).textFieldStyle(.roundedBorder)
                        Text(L("ms counts as false (Default: 250)")).foregroundStyle(.secondary)
                    }
                }
                LabeledContent(L("Pause all hotkeys while holding exactly")) {
                    HStack {
                        ForEach([ModKind.fn, .control, .option, .shift, .command], id: \.self) { k in
                            Toggle(k.glyph, isOn: Binding(get: { k == .fn ? c.pauseWhileHolding.contains(.fn) : c.pauseWhileHolding.has(k) }, set: { on in
                                set { s in
                                    let bits = k == .fn ? Mods.fn : Mods.bits(k, .either)
                                    if on { s.pauseWhileHolding.formUnion(bits) } else { s.pauseWhileHolding.subtract(bits) }
                                }
                            })).toggleStyle(.button).controlSize(.small)
                        }
                    }
                }
            } header: { Text(L("Hotkeys and conditions")) } footer: {
                Text(L("Among versions of the same keys the most specific wins: a mode's, then an app's or a condition group's, then the rest. Keys whose conditions fail go to the app as usual."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                ForEach(c.appRules) { r in
                    HStack {
                        AppBadge(app: r.app)
                        Spacer()
                        Picker("", selection: Binding(get: { r.globals }, set: { v in set { s in if let i = s.appRules.firstIndex(where: { $0.id == r.id }) { s.appRules[i].globals = v } } })) {
                            ForEach(AppRule.Globals.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                        }.labelsHidden().fixedSize()
                        Button { set { $0.appRules.removeAll { $0.id == r.id } } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                    }
                }
                HStack {
                    Spacer()
                    RunningAppsMenu { a in set { if !$0.appRules.contains(where: { $0.app == a }) { $0.appRules.append(AppRule(app: a)) } } }
                    Button(L("Other…")) { if let a = AppPicker.pick() { set { $0.appRules.append(AppRule(app: a)) } } }
                }
            } header: { Text(L("Apps that change how hotkeys work")) } footer: {
                Text(L("“Off” sends every key straight to the app (games, remote desktops); simple remaps pause too while it is in front. The menu bar menu has “Ignore” for the app in front."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                ForEach(model.doc.appGroups) { g in AppGroupRow(model: model, group: g) }
                Button(L("New App Group")) { model.change { $0.appGroups.append(AppGroup(name: L("Untitled Group"))) } }
            } header: { Text(L("App groups")) } footer: {
                Text(L("A named list of apps (Browsers, Editors) to use in any app list or condition.")).font(.caption).foregroundStyle(.secondary)
            }

            Section {
                ForEach(c.excludedApps, id: \.self) { a in
                    HStack { AppBadge(app: a); Spacer(); Button { set { $0.excludedApps.removeAll { $0 == a } } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless) }
                }
                HStack { Spacer(); RunningAppsMenu { a in set { if !$0.excludedApps.contains(a) { $0.excludedApps.append(a) } } } }
            } header: { Text(L("Left alone by Hide Others and Quit Others")) }

            Section {
                ForEach(devices) { d in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.name + (d.builtIn ? " " + L("(built in)") : ""))
                        Text(String(format: "%@ · vendor 0x%04X · product 0x%04X · location 0x%08X", L(d.kind.rawValue.capitalized), d.vendorID, d.productID, d.location)
                             + (d.serial.isEmpty ? "" : " · " + L("serial") + " " + d.serial) + (d.transport.isEmpty ? "" : " · " + d.transport))
                            .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                let stale = DeviceCleanup.stale(model.doc, connected: model.keyboards)
                Button(String(format: L("Remove Settings for Disconnected Keyboards (%d)"), stale)) {
                    model.change { DeviceCleanup.remove(&$0, connected: model.keyboards) }
                }
                .disabled(stale == 0)
            } header: { Text(L("Devices")) } footer: {
                Text(L("Location and serial tell identical devices apart. Removing settings deletes per-keyboard remaps and lists for keyboards that aren't connected."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { devices = System.hidDevices() }
    }
}

struct AppGroupRow: View {
    let model: AppModel
    let group: AppGroup
    private func set(_ b: @escaping (inout AppGroup) -> Void) { model.change { d in if let i = d.appGroups.firstIndex(where: { $0.id == group.id }) { b(&d.appGroups[i]) } } }
    var body: some View {
        DisclosureGroup {
            AppScopeEditor(model: model, scope: AppScope(.only, group.apps), title: L("Apps")) { s in set { $0.apps = s.apps } }
        } label: {
            HStack {
                TextField("", text: Binding(get: { group.name }, set: { v in set { $0.name = v } })).textFieldStyle(.roundedBorder).frame(maxWidth: 200)
                Text(String(format: L("%d apps"), group.apps.count)).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { model.change { $0.appGroups.removeAll { $0.id == group.id } } } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
            }
        }
    }
}

/// Settings that name keyboards no longer connected (H-A10.45).
enum DeviceCleanup {
    private static func isStale(_ k: KeyboardMatch, _ connected: [KeyboardInfo]) -> Bool {
        (k.vendorID != nil || k.productID != nil) && !connected.contains(where: k.matches)
    }
    static func stale(_ d: HotkeyCore.Document, connected: [KeyboardInfo]) -> Int {
        d.remaps.filter { $0.keyboard.map { isStale($0, connected) } ?? false }.count
            + d.settings.hyper.skipKeyboards.filter { isStale($0, connected) }.count
    }
    static func remove(_ d: inout HotkeyCore.Document, connected: [KeyboardInfo]) {
        d.remaps.removeAll { $0.keyboard.map { isStale($0, connected) } ?? false }
        d.settings.hyper.skipKeyboards.removeAll { isStale($0, connected) }
        let keys = Set(connected.map { KeyboardMatch.device($0).key })
        d.settings.remap.standaloneKeyboards.removeAll { !keys.contains($0) && $0.split(separator: ":").first != "-1" }
    }
}

// MARK: - Context Inspector (H-A4.18, H-A9.40, H-A9.42)

struct InspectorView: View {
    let controller: AppController
    @State private var follow = 0
    @State private var snapshot = InspectorSnapshot()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("", selection: $follow) { Text(L("Follow the front window")).tag(0); Text(L("Follow the pointer")).tag(1) }
                    .pickerStyle(.segmented).fixedSize()
                Spacer()
                Text(L("Hold ⌃ or ⇧ to pause")).font(.caption).foregroundStyle(.secondary)
            }
            TimelineView(.periodic(from: .now, by: 0.5)) { t in
                Form {
                    Section(L("Front app")) {
                        row(L("Name"), snapshot.front?.name)
                        row(L("Bundle ID"), snapshot.front?.bundleID)
                        row(L("Path"), snapshot.front?.path)
                        row(L("Process"), snapshot.front.map { String($0.pid) })
                    }
                    Section(follow == 0 ? L("Front window") : L("Under the pointer")) {
                        if follow == 0 {
                            row(L("Title"), snapshot.window?.title)
                            row(L("Full screen"), snapshot.window.map { $0.fullScreen ? L("yes") : L("no") })
                            row(L("Frame"), snapshot.window.map { w in String(format: "%.0f, %.0f, %.0f × %.0f", w.frame.minX, w.frame.minY, w.frame.width, w.frame.height) })
                        } else {
                            row(L("App"), snapshot.pointer.app?.name ?? (snapshot.pointer.overDock ? "Dock" : snapshot.pointer.overMenuBar ? L("Menu bar") : nil))
                            row(L("Position"), String(format: "%.0f%% across, %.0f%% down", snapshot.pointer.fx * 100, snapshot.pointer.fy * 100))
                        }
                        row(L("Display"), snapshot.pointer.display)
                    }
                    Section(L("Focused element")) {
                        ForEach(ElementField.allCases, id: \.self) { f in row(L(f.label), snapshot.element[f]) }
                    }
                    Section(L("Input")) {
                        row(L("Input source"), snapshot.input[.id])
                        row(L("Language"), snapshot.input[.language])
                        row(L("Keyboard type"), snapshot.keyboardType.label)
                        row(L("Displays"), snapshot.displays.joined(separator: ", "))
                    }
                    Section(L("Front app history")) {
                        ForEach(FrontAppHistory.shared.entries.prefix(15)) { e in
                            HStack {
                                Text(e.app.name).frame(width: 130, alignment: .leading)
                                Text(e.app.bundleID ?? "").font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                                Spacer()
                                Text(e.how + " · " + e.time.formatted(date: .omitted, time: .standard)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .formStyle(.grouped)
                .onChange(of: t.date) { _, _ in refresh() }
            }
        }
        .padding(12)
        .onAppear { refresh() }
    }

    private func refresh() {
        let held = System.heldModifiers
        if held.has(.control) || held.has(.shift) { return }   // paused while ⌃ or ⇧ is held
        snapshot = InspectorSnapshot.take(controller.host.reader)
    }

    private func row(_ label: String, _ value: String?) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
            Text(value ?? "—").textSelection(.enabled).lineLimit(2)
            Spacer()
            if let v = value, !v.isEmpty {
                Button { System.clipboardText = v } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless).help(L("Copy, to paste into a condition"))
            }
        }
    }
}

struct InspectorSnapshot {
    var front: RunningApp?
    var window: WindowInfo?
    var element: [ElementField: String] = [:]
    var pointer = PointerInfo()
    var input: [InputSourceField: String] = [:]
    var keyboardType = KeyboardType.unknown
    var displays: [String] = []
    static func take(_ r: ContextReader) -> InspectorSnapshot {
        InspectorSnapshot(front: r.frontApp(), window: r.frontWindow(), element: r.focusedElement(), pointer: r.pointer(), input: r.inputSource(),
                          keyboardType: r.keyboardType(), displays: r.displays())
    }
}
