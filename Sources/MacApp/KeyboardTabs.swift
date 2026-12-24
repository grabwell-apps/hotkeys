import AppKit
import HotkeyCore
import SwiftUI

// MARK: - On-screen keyboard (H-A2.13, H-A9.38)

/// A drawn keyboard in the layout macOS reports (ANSI or ISO). Each key shows what it types in the current
/// layout; remapped keys are highlighted with their new output; hovering tells both.
struct KeyboardTab: View {
    let model: AppModel
    let controller: AppController
    @State private var selected: HIDKey?
    @State private var choosing = false
    /// Which layer the picture shows: the base layer or a mode (H-A1.87).
    @State private var layer: UUID?

    private var rows: [Remap] { model.effectiveRemaps.filter { $0.enabled && $0.keyboard == nil && $0.layer == layer } }

    func output(_ k: HIDKey) -> RemapTarget? {
        rows.first { $0.from == .key(k) && $0.apps.isAll }?.to
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                if !model.doc.modes.isEmpty {
                    LayerPicker(model: model, label: "Show", layer: layer) { layer = $0 }.frame(width: 320)
                }
                KeyboardPicture(type: System.keyboardType, selected: selected, output: output) { selected = $0 }
                Hint(layer == nil ? L("Orange keys are remapped (all keyboards, all apps). Hover a key to see what it types now.")
                                  : L("Orange keys are what this layer changes; the other keys do what they do in the base layer."))
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(L("Key selected")).font(.headline)
                if let k = selected {
                    Text(k.name).font(.title3)
                    Text(k.keyCode.map { String(format: L("Key code %d · HID %@"), $0, k.hex) } ?? k.hex).font(.caption).foregroundStyle(.secondary)
                    Text(L("Currently mapped to")).font(.headline).padding(.top, 6)
                    Text(output(k)?.label ?? L("Itself (not remapped)"))
                    HStack {
                        Button(L("Remap…")) { choosing = true }
                            .popover(isPresented: $choosing) {
                                HIDKeyList(target: true, allowNone: true) { t in set(k, t == .noKey ? .disabled : .key(t)); choosing = false }
                                    .frame(width: 320, height: 420)
                            }
                        Button(L("Restore Default")) { restore(k) }.disabled(output(k) == nil)
                    }
                    if output(k) == .disabled {
                        Button(L("Enable")) { restore(k) }
                    } else {
                        Button(L("Disable")) { set(k, .disabled) }
                    }
                    if let r = rows.first(where: { $0.from == .key(k) }), r.origin == L("Set by an action") {
                        Hint(L("Set by an action; Reset Remaps Made by Actions removes it."))
                    }
                } else {
                    Text(L("Click a key on the keyboard.")).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .frame(width: 220)
        }
        .padding()
    }

    private func set(_ k: HIDKey, _ t: RemapTarget) {
        var all = model.doc.remaps.filter { !($0.from == .key(k) && $0.keyboard == nil && $0.apps.isAll && $0.layer == layer) }
        if t != .key(k) { var r = Remap(.key(k), t); r.layer = layer; all.append(r) }
        let p = RemapRules.problems(all.last!, among: all, hyper: model.doc.settings.hyper)
        if !p.isEmpty, t != .key(k) {
            System.ask(L("This remap can't be made"), info: p.map(L).joined(separator: "\n"), buttons: [L("OK")])
            return
        }
        model.commitRemaps(all)
    }

    private func restore(_ k: HIDKey) {
        model.commitRemaps(model.doc.remaps.filter { !($0.from == .key(k) && $0.keyboard == nil && $0.apps.isAll && $0.layer == layer) })
        if model.actionRemaps.contains(where: { $0.from == .key(k) }) { model.setActionRemap(from: k, to: k) }
    }
}

struct KeyboardPicture: View {
    let type: String
    let selected: HIDKey?
    let output: (HIDKey) -> RemapTarget?
    let select: (HIDKey) -> Void

    /// (key code, width in key units); code 0xFFFF = a gap.
    private var layout: [[(UInt16, CGFloat)]] {
        let iso = type == "ISO"
        var r1: [(UInt16, CGFloat)] = [(iso ? 10 : 50, 1)] + [18, 19, 20, 21, 23, 22, 26, 28, 25, 29, 27, 24].map { ($0, 1) } + [(51, 1.5)]
        var r2: [(UInt16, CGFloat)] = [(48, 1.5)] + [12, 13, 14, 15, 17, 16, 32, 34, 31, 35, 33, 30].map { ($0, 1) }
        var r3: [(UInt16, CGFloat)] = [(57, 1.75)] + [0, 1, 2, 3, 5, 4, 38, 40, 37, 41, 39].map { ($0, 1) }
        var r4: [(UInt16, CGFloat)] = [(56, iso ? 1.25 : 2.25)]
        if iso {
            r2.append((36, 1.5)); r3 += [(42, 1), (0xFFFF, 1.25)]; r4.append((50, 1))
        } else {
            r2.append((42, 1.5)); r3.append((36, 2.25))
        }
        r4 += [6, 7, 8, 9, 11, 45, 46, 43, 47, 44].map { ($0, 1) } + [(60, 2.75)]
        r1 = r1.map { $0 }
        let f: [(UInt16, CGFloat)] = [(53, 1.5)] + RemapPresets.fKeyCodes.map { ($0, 1) }
        let r5: [(UInt16, CGFloat)] = [(63, 1), (59, 1), (58, 1), (55, 1.25), (49, 5), (54, 1.25), (61, 1), (123, 1), (126, 0.5), (124, 1)]
        return [f, r1, r2, r3, r4, r5]
    }

    var body: some View {
        let unit: CGFloat = 38
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(layout.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 4) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, k in
                        if k.0 == 0xFFFF {
                            Color.clear.frame(width: unit * k.1, height: unit)
                        } else if k.0 == 126 {
                            // Up and down share one key's space.
                            VStack(spacing: 2) { key(126, w: unit, h: unit / 2 - 1); key(125, w: unit, h: unit / 2 - 1) }
                        } else {
                            key(k.0, w: unit * k.1 + 4 * (k.1 - 1), h: unit)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func key(_ code: UInt16, w: CGFloat, h: CGFloat) -> some View {
        let hk = HIDKey(code: code)
        let out = hk.flatMap(output)
        let isSel = hk != nil && hk == selected
        let label = KeyLayout.label(code)
        Button {
            if let hk { select(hk) }
        } label: {
            VStack(spacing: 0) {
                Text(label).font(.system(size: label.count > 2 ? 9 : 13)).lineLimit(1).minimumScaleFactor(0.5)
                if let out {
                    Text(out == .disabled ? "✕" : "→" + short(out)).font(.system(size: 8)).lineLimit(1).minimumScaleFactor(0.5)
                }
            }
            .frame(width: w, height: h)
            .background(RoundedRectangle(cornerRadius: 5).fill(out == nil ? Color.secondary.opacity(0.12) : out == .disabled ? Color.gray.opacity(0.35) : Color.orange.opacity(0.35)))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(isSel ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: isSel ? 2 : 0.5))
        }
        .buttonStyle(.plain)
        .help(hk.map { k in String(format: L("%@ · types “%@” · now: %@"), k.name, KeyLayout.character(code) ?? label, out?.label ?? L("itself")) } ?? "")
    }

    private func short(_ t: RemapTarget) -> String {
        switch t {
        case .key(let k): return k.keyCode.map(KeyLayout.label) ?? k.glyph
        case .shortcut(let s): return s.keys.first?.display ?? ""
        case .text: return "“…”"
        case .mouse(let b): return "🖱\(b + 1)"
        case .command: return "⚙︎"
        case .disabled: return "✕"
        case .keys(let ks, _): return ks.map(\.glyph).joined()
        }
    }
}

// MARK: - Function keys (H-A2.36)

struct FunctionKeysTab: View {
    let model: AppModel
    @State private var scope = "all"
    static let origin = "Function keys"

    /// Outputs offered; for one keyboard only those with a system-level key (simple remaps).
    static let choices: [SystemCommand] = [.brightnessDown, .brightnessUp, .missionControl, .launchpad, .spotlight, .keyboardLightDown, .keyboardLightUp,
                                           .previousTrack, .playPause, .nextTrack, .mute, .volumeDown, .volumeUp, .showDesktop, .appWindows,
                                           .notificationCenter, .lockScreen, .screenshotArea, .characterViewer]
    static func hidKey(_ c: SystemCommand) -> HIDKey? {
        switch c {
        case .brightnessDown: return .consumer(0x70)
        case .brightnessUp: return .consumer(0x6F)
        case .volumeUp: return .consumer(0xE9)
        case .volumeDown: return .consumer(0xEA)
        case .mute: return .consumer(0xE2)
        case .playPause: return .consumer(0xCD)
        case .nextTrack: return .consumer(0xB5)
        case .previousTrack: return .consumer(0xB6)
        case .keyboardLightUp: return HIDKey(0xFF_0000_0008)
        case .keyboardLightDown: return HIDKey(0xFF_0000_0009)
        case .missionControl: return HIDKey(0xFF01_0000_0010)
        case .launchpad: return HIDKey(0xFF01_0000_0004)
        case .spotlight: return HIDKey(0xFF01_0000_0001)
        default: return nil
        }
    }

    private var keyboard: KeyboardMatch? { model.keyboards.first { $0.id == scope }.map(KeyboardMatch.device) }

    private func current(_ i: Int) -> SystemCommand? {
        let src = HIDKey(code: RemapPresets.fKeyCodes[i])!
        guard let r = model.doc.remaps.first(where: { $0.from == .key(src) && $0.keyboard == keyboard && $0.apps.isAll }) else { return nil }
        switch r.to {
        case .command(let c): return c
        case .key(let k): return Self.choices.first { Self.hidKey($0) == k }
        default: return nil
        }
    }

    private func set(_ i: Int, _ c: SystemCommand?, in rows: inout [Remap]) {
        let src = HIDKey(code: RemapPresets.fKeyCodes[i])!
        rows.removeAll { $0.from == .key(src) && $0.keyboard == keyboard && $0.apps.isAll }
        guard let c else { return }
        var r: Remap
        if keyboard != nil {
            guard let k = Self.hidKey(c) else { return }
            r = Remap.key(src, k)
        } else {
            r = Remap(.key(src), .command(c))
        }
        r.keyboard = keyboard
        r.origin = Self.origin
        rows.append(r)
    }

    var body: some View {
        Form {
            Section {
                Picker(L("Keyboard"), selection: $scope) {
                    Text(L("All keyboards")).tag("all")
                    ForEach(model.keyboards) { k in Text(k.name).tag(k.id) }
                }
                Hint(System.functionKeysStandard
                     ? L("F-keys act as standard function keys now, so this table decides what they do. Hold fn for a plain F-key where it is changed here.")
                     : L("F-keys act as special keys now (Settings tab: Use F1, F2… as standard function keys). On Apple keyboards this table then applies to fn + F-key; on PC keyboards it applies to the F-keys."))
                if keyboard != nil {
                    Hint(L("For one keyboard, only outputs that macOS can produce at system level are offered (not yet tried on a real Mac)."))
                }
            }
            Section(L("Each key does")) {
                ForEach(0..<12, id: \.self) { i in
                    Picker("F\(i + 1)", selection: Binding(get: { current(i) }, set: { v in var rows = model.doc.remaps; set(i, v, in: &rows); model.commitRemaps(rows) })) {
                        Text(String(format: L("F%d (unchanged)"), i + 1)).tag(SystemCommand?.none)
                        ForEach(Self.choices.filter { keyboard == nil || Self.hidKey($0) != nil }, id: \.self) { c in Text(L(c.label)).tag(SystemCommand?.some(c)) }
                    }
                }
            }
            HStack {
                Button(L("Use the Mac's Top Row")) {
                    var rows = model.doc.remaps
                    for (i, c) in RemapPresets.macTopRow.enumerated() { set(i, c, in: &rows) }
                    model.commitRemaps(rows)
                }
                Button(L("Clear")) {
                    var rows = model.doc.remaps
                    for i in 0..<12 { set(i, nil, in: &rows) }
                    model.commitRemaps(rows)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Keyboard settings

struct KeyboardSettingsTab: View {
    let model: AppModel
    let controller: AppController
    @State private var fnStandard = System.functionKeysStandard
    @State private var repeatInitial = Double(System.keyRepeat.initial)
    @State private var repeatInterval = Double(System.keyRepeat.interval)
    @State private var teach = false
    @State private var viewer = false

    private func set(_ body: (inout RemapSettings) -> Void) { model.change { body(&$0.settings.remap) } }

    /// What Caps Lock does, as one choice (H-A2.26).
    enum CapsChoice: String, CaseIterable { case normal, escape, control, f18, nothing
        var label: String {
            switch self {
            case .normal: return "Caps Lock"
            case .escape: return "Escape"
            case .control: return "Control"
            case .f18: return "F18 (for hotkeys)"
            case .nothing: return "Nothing (disabled)"
            }
        }
        var target: RemapTarget? {
            switch self {
            case .normal: return nil
            case .escape: return .key(.escape)
            case .control: return .key(.leftControl)
            case .f18: return .key(HIDKey(code: KeyCodes.f18)!)
            case .nothing: return .disabled
            }
        }
    }

    private var capsRow: Remap? { model.doc.remaps.first { $0.from == .key(.capsLock) && $0.keyboard == nil && $0.apps.isAll } }
    private var capsChoice: CapsChoice? {
        guard let r = capsRow else { return .normal }
        return CapsChoice.allCases.first { $0.target == r.to }
    }

    var body: some View {
        let s = model.doc.settings.remap
        Form {
            Section(L("Caps Lock")) {
                if model.doc.settings.hyper.source == .capsLock {
                    Text(L("Caps Lock is the Hyper key (Settings › Hyper Key)."))
                } else {
                    Picker(L("Caps Lock acts as"), selection: Binding(get: { capsChoice }, set: { v in
                        guard let v else { return }
                        var rows = model.doc.remaps.filter { !($0.from == .key(.capsLock) && $0.keyboard == nil && $0.apps.isAll) }
                        if let t = v.target { var r = Remap(.key(.capsLock), t); r.origin = "Caps Lock"; rows.append(r) }
                        model.commitRemaps(rows)
                    })) {
                        ForEach(CapsChoice.allCases, id: \.self) { Text(L($0.label)).tag(CapsChoice?.some($0)) }
                        if capsChoice == nil { Text(capsRow?.to.label ?? "").tag(CapsChoice?.none) }
                    }
                    Toggle(L("Shift + Caps Lock still turns Caps Lock on and off"), isOn: Binding(get: { s.shiftCapsLock }, set: { v in set { $0.shiftCapsLock = v } }))
                        .disabled(capsRow == nil)
                }
                Toggle(L("Caps Lock switches on a quick tap (no short hold needed)"), isOn: Binding(get: { s.capsLockQuickTap }, set: { v in set { $0.capsLockQuickTap = v } }))
                Picker(L("Keep Caps Lock"), selection: Binding(get: { s.capsLockForce }, set: { v in set { $0.capsLockForce = v } })) {
                    ForEach(LockForce.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }
                Picker(L("Keep Num Lock"), selection: Binding(get: { s.numLockForce }, set: { v in set { $0.numLockForce = v } })) {
                    ForEach(LockForce.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }
                Toggle(L("Turn Caps Lock off while hotkeys send keys"), isOn: Binding(get: { s.capsLockOffWhileSending }, set: { v in set { $0.capsLockOffWhileSending = v } }))
            }
            Section(L("Function keys and 🌐")) {
                Toggle(L("Use F1, F2… as standard function keys"), isOn: Binding(get: { fnStandard }, set: { v in
                    if let err = System.setFunctionKeysStandard(v) { model.add(.failed, err) }
                    fnStandard = System.functionKeysStandard
                }))
                Hint(L("When on, fn + F-key gives brightness, volume and the rest; a hotkey action can switch this too."))
                LabeledContent(L("Pressing 🌐 in macOS")) {
                    let names = [L("Does nothing"), L("Changes input source"), L("Shows Emoji & Symbols"), L("Starts Dictation")]
                    Text(System.globeKeyUsage.map { $0 >= 0 && $0 < names.count ? names[$0] : "?" } ?? L("The macOS default"))
                }
                HStack {
                    Hint(L("To give fn / Globe another job, add a remap from “fn / Globe”; hotkeys can also use fn as a modifier."))
                    Spacer()
                    Button(L("Keyboard Settings…")) { System.open(.keyboard) }
                }
            }
            Section(L("Key repeat")) {
                LabeledContent(L("Delay until repeat")) {
                    Slider(value: $repeatInitial, in: 15...120, step: 5) { Text("") } minimumValueLabel: { Text(L("Short")) } maximumValueLabel: { Text(L("Long")) }
                        .onChange(of: repeatInitial) { _, _ in System.setKeyRepeat(initial: Int(repeatInitial), interval: Int(repeatInterval)) }
                }
                LabeledContent(L("Repeat speed")) {
                    Slider(value: Binding(get: { 122 - repeatInterval }, set: { repeatInterval = 122 - $0 }), in: 2...120, step: 1) { Text("") } minimumValueLabel: { Text(L("Slow")) } maximumValueLabel: { Text(L("Fast")) }
                        .onChange(of: repeatInterval) { _, _ in System.setKeyRepeat(initial: Int(repeatInitial), interval: Int(repeatInterval)) }
                }
                Hint(String(format: L("Now %d ms before repeating, then every %d ms. Apps pick up changes when they restart; some only after you log out."),
                            Int(repeatInitial) * 15, Int(repeatInterval) * 15))
            }
            Section(L("Remapping")) {
                Toggle(L("Apply remap changes right away"), isOn: Binding(get: { s.applyImmediately }, set: { model.setApplyImmediately($0) }))
                Hint(L("Off: changes wait in a list at the bottom of this window until you press Apply."))
                Toggle(L("Hotkeys see the original key (before advanced remaps)"), isOn: Binding(get: { s.hotkeysSeeOriginal }, set: { v in set { $0.hotkeysSeeOriginal = v } }))
                Hint(L("Simple remaps happen inside macOS, so hotkeys always see their new key."))
                Toggle(L("Keep simple remaps after quitting (until restart)"), isOn: Binding(get: { s.keepAfterQuit }, set: { v in set { $0.keepAfterQuit = v } }))
                HStack {
                    Button(L("Teach Mode…")) { teach = true }
                    Button(L("Key Viewer…")) { viewer = true }
                }
            }
            Section(L("Where remaps don't reach")) {
                Hint(L("Some games, virtual machines and remote-desktop apps read the keyboard directly and ignore remaps, or receive typed text in lowercase. Advanced remaps pause in password fields (Secure Input). macOS's login window uses its own keyboard settings."))
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $teach) { TeachModeView(model: model, controller: controller) }
        .sheet(isPresented: $viewer) { KeyViewer(controller: controller) }
    }
}

// MARK: - App menu shortcuts (H-A1.89)

struct MenuShortcutsTab: View {
    let model: AppModel
    let controller: AppController
    @State private var app: AppRef?
    @State private var others: [AppRef] = []
    @State private var entries: [(title: String, keys: String)] = []
    @State private var newTitle = ""
    @State private var newCombo: Combo?
    @State private var message = ""

    private var bundleID: String? { app?.bundleID }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker(L("App"), selection: Binding(get: { app?.bundleID ?? "*" }, set: { v in app = v == "*" ? nil : allApps.first { $0.bundleID == v }; reload() })) {
                    Text(L("All Applications")).tag("*")
                    ForEach(allApps, id: \.bundleID) { a in Text(a.name).tag(a.bundleID) }
                }
                Button(L("Other…")) { if let a = AppPicker.pick() { others.append(a); app = a; reload() } }
            }
            Table(entries.map { MenuRow(title: $0.title, keys: $0.keys) }) {
                TableColumn(L("Menu command")) { r in Text(MenuKeyEquivalents.typedTitle(r.title)) }
                TableColumn(L("Shortcut")) { r in
                    RecorderField(display: MenuKeyEquivalents.decode(r.keys)?.display ?? r.keys, keepSides: false, hyper: HyperSettings(), allowModifierOnly: false, host: controller.host) { res in
                        if case .combo(let c) = res, let k = MenuKeyEquivalents.encode(c) { setEntry(r.title, k) }
                    }
                    .frame(height: 22)
                }
                .width(min: 120, ideal: 160)
                TableColumn("") { r in
                    Button { setEntry(r.title, nil) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
                .width(30)
            }
            .frame(minHeight: 160)
            HStack {
                TextField(L("Menu command, e.g. Export… or Format->Font->Bold"), text: $newTitle).textFieldStyle(.roundedBorder)
                RecorderField(display: newCombo?.display ?? "", keepSides: false, hyper: HyperSettings(), allowModifierOnly: false, host: controller.host) { res in
                    if case .combo(let c) = res { newCombo = c }
                }
                .frame(width: 150, height: 24)
                Button(L("Add")) { add() }.disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty || newCombo == nil)
            }
            if !message.isEmpty { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            Hint(L("Type the command exactly as it appears in the menu (three periods for “…”, submenus with ->). The app sees the change after it restarts. Only existing menu commands can get keys, and some apps ignore these. Services: choose All Applications and type the service's name."))
        }
        .padding()
        .onAppear(perform: reload)
    }

    struct MenuRow: Identifiable { let title: String; let keys: String; var id: String { title } }

    private var allApps: [AppRef] {
        var out = System.appsWithMenuShortcuts().map { id -> AppRef in
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            return AppRef(bundleID: id, name: url.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? id, path: url?.path)
        }
        for o in others where !out.contains(where: { $0.bundleID == o.bundleID }) { out.append(o) }
        if let a = app, !out.contains(where: { $0.bundleID == a.bundleID }) { out.append(a) }
        return out
    }

    private func reload() {
        entries = System.menuEquivalents(bundleID).map { ($0.key, $0.value) }.sorted { $0.title < $1.title }
    }

    private func setEntry(_ title: String, _ keys: String?) {
        if let keys, let dup = entries.first(where: { $0.keys == keys && $0.title != title }) {
            message = String(format: L("That shortcut is already used for “%@”; two commands with one shortcut won't work."), MenuKeyEquivalents.typedTitle(dup.title))
            return
        }
        message = ""
        if !System.setMenuEquivalent(bundleID, title: title, keys: keys) { message = L("Couldn't save the shortcut for this app.") }
        reload()
    }

    private func add() {
        guard let c = newCombo else { return }
        guard let k = MenuKeyEquivalents.encode(c) else { message = L("Menus can't show that key; choose another."); return }
        if !c.mods.has(.command) && !c.mods.has(.control) && !c.mods.has(.option) { message = L("Menu shortcuts need ⌘, ⌃ or ⌥.") ; return }
        setEntry(MenuKeyEquivalents.storedTitle(newTitle), k)
        if message.isEmpty { newTitle = ""; newCombo = nil }
    }
}

// MARK: - In effect (H-A9.39, H-A11.16)

struct InEffectTab: View {
    let model: AppModel
    let controller: AppController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Key mappings macOS holds right now")).font(.headline)
            if model.systemMapping.isEmpty {
                Text(L("No key mappings are in effect at system level.")).foregroundStyle(.secondary)
            } else {
                List(model.systemMapping, id: \.self) { p in
                    HStack {
                        Text(p.description)
                        Spacer()
                        Text(model.oursMapping.contains(p) ? L("Grabwell Hotkeys") : L("Another tool or an earlier session"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 140)
            }
            let advanced = model.effectiveRemaps.filter { $0.enabled && !$0.isSimple }
            Text(String(format: L("Advanced remaps in effect through the keyboard listener: %d"), advanced.count)).font(.headline).padding(.top, 6)
            if !advanced.isEmpty {
                Text(advanced.prefix(8).map(\.summary).joined(separator: "\n") + (advanced.count > 8 ? "\n…" : "")).font(.callout).foregroundStyle(.secondary)
            }
            Text(model.tapRunning ? L("The keyboard listener is running.") : (model.tapNeeded ? L("The keyboard listener is not running.") : L("Nothing needs the keyboard listener, so it is off.")))
                .font(.callout)
            if !model.knownTools.isEmpty {
                Text(String(format: L("Other keyboard tools running: %@"), model.knownTools.joined(separator: ", "))).font(.callout).foregroundStyle(.orange)
            }
            Spacer()
            HStack {
                Button(L("Refresh")) { controller.host.keys.refreshInEffect(); model.knownTools = System.knownTools(); model.macModifierChanges = System.macModifierChanges() }
                Spacer()
                Button(L("Reset All Remaps…")) { RemapActions.resetAll(model: model, controller: controller) }
            }
        }
        .padding()
        .onAppear { controller.host.keys.refreshInEffect() }
    }
}
