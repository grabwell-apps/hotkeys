import AppKit
import HotkeyCore
import SwiftUI

/// The Key Remapping window (M3): the remap list and editor, the on-screen keyboard, the function-key table,
/// keyboard settings, app menu shortcuts and what is in effect at system level.
struct RemapsView: View {
    let model: AppModel
    let controller: AppController
    @State private var tab = "remaps"

    var body: some View {
        VStack(spacing: 0) {
            RemapBanners(model: model)
            TabView(selection: $tab) {
                RemapList(model: model, controller: controller).tabItem { Text(L("Remaps")) }.tag("remaps")
                KeyboardTab(model: model, controller: controller).tabItem { Text(L("Keyboard")) }.tag("keyboard")
                FunctionKeysTab(model: model).tabItem { Text(L("Function Keys")) }.tag("fkeys")
                ScrollView { KeyboardSettingsTab(model: model, controller: controller) }.tabItem { Text(L("Settings")) }.tag("settings")
                MenuShortcutsTab(model: model, controller: controller).tabItem { Text(L("App Menu Shortcuts")) }.tag("menus")
                ScrollView { AdvancedKeysTab(model: model, controller: controller) }.tabItem { Text(L("Advanced Keys")) }.tag("advanced")
                TimingTab(model: model).tabItem { Text(L("Timing")) }.tag("timing")
                InEffectTab(model: model, controller: controller).tabItem { Text(L("In Effect")) }.tag("effect")
            }
            .padding(10)
            if model.pendingRemaps { PendingBar(model: model) }
        }
    }
}

// MARK: - Banners and bars

struct RemapBanners: View {
    let model: AppModel
    var body: some View {
        VStack(spacing: 4) {
            if !model.doc.settings.hotkeysEnabled {
                banner("pause.circle", L("Hotkeys are off, so remaps are paused too."), .secondary)
            }
            if !model.knownTools.isEmpty {
                banner("exclamationmark.triangle", String(format: L("Also running: %@. Their key changes can come before or after ours; if a remap seems not to work, check them first."),
                                                         model.knownTools.joined(separator: ", ")), .orange)
            }
            if !model.macModifierChanges.isEmpty {
                HStack {
                    banner("keyboard", L("Modifier keys were also changed in System Settings › Keyboard › Modifier Keys. Reset them there and set them here, so the two don't fight."), .orange)
                    Button(L("Open Keyboard Settings")) { System.open(.keyboard) }
                }
            }
            if model.effectiveRemaps.contains(where: { !$0.isSimple && $0.enabled }) && !model.accessibility && !System.selfTest {
                banner("lock", L("Advanced remaps need Accessibility permission (see the main window)."), .red)
            }
        }
        .padding(.horizontal, 12).padding(.top, 8)
    }
    private func banner(_ icon: String, _ text: String, _ color: Color) -> some View {
        Label(text, systemImage: icon).font(.callout).foregroundStyle(color).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Pending changes when "apply right away" is off (H-A11.14, H-A2.13).
struct PendingBar: View {
    let model: AppModel
    var body: some View {
        let applied = model.appliedRemaps ?? []
        let added = model.doc.remaps.filter { r in !applied.contains { $0.id == r.id } }
        let removed = applied.filter { r in !model.doc.remaps.contains { $0.id == r.id } }
        let changed = model.doc.remaps.filter { r in applied.contains { $0.id == r.id && $0 != r } }
        HStack {
            Image(systemName: "clock.arrow.circlepath")
            Text(String(format: L("Waiting to apply: %d added, %d changed, %d removed"), added.count, changed.count, removed.count))
                .help((added + changed).map(\.summary).joined(separator: "\n"))
            Spacer()
            Button(L("Discard")) { model.discardPendingRemaps() }
            Button(L("Apply")) { model.applyPendingRemaps() }.keyboardShortcut(.defaultAction)
        }
        .padding(10).background(.yellow.opacity(0.15))
    }
}

struct RemapBadge: View {
    let remap: Remap
    var body: some View {
        Text(remap.isSimple ? L("Simple") : L("Advanced"))
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(remap.isSimple ? Color.green.opacity(0.2) : Color.orange.opacity(0.2)))
            .help(remap.isSimple ? L("Simple remap: done by macOS itself, so it works everywhere, including password fields.")
                                 : (remap.advancedReason.map(L) ?? "") + " " + L("Paused in password fields (Secure Input)."))
    }
}

// MARK: - Remap list

struct RemapList: View {
    let model: AppModel
    let controller: AppController
    @State private var selection: UUID?
    @State private var draft: Remap?
    @State private var scope = "all"
    @State private var teach = false
    @State private var viewer = false

    private var keyboard: KeyboardInfo? { model.keyboards.first { $0.id == scope } }
    private var rows: [Remap] {
        model.doc.remaps.filter { r in
            if scope == "all" { return r.keyboard == nil }
            if scope == "other" { return r.keyboard != nil && !model.keyboards.contains { r.keyboard!.matches($0) } }
            guard let k = keyboard else { return false }
            return r.keyboard?.matches(k) == true
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    Picker(L("Keyboard"), selection: $scope) {
                        Text(L("All keyboards")).tag("all")
                        ForEach(model.keyboards) { k in Text(k.name).tag(k.id) }
                        if model.doc.remaps.contains(where: { r in r.keyboard != nil && !model.keyboards.contains { r.keyboard!.matches($0) } }) {
                            Text(L("Keyboards not connected")).tag("other")
                        }
                    }
                    if let k = keyboard {
                        let key = KeyboardMatch.device(k).key
                        Toggle(L("Add All Keyboards rows"), isOn: Binding(
                            get: { !model.doc.settings.remap.standaloneKeyboards.contains(key) },
                            set: { v in model.change { d in d.settings.remap.standaloneKeyboards.removeAll { $0 == key }; if !v { d.settings.remap.standaloneKeyboards.append(key) } } }))
                            .help(L("This keyboard's own rows come on top of the All Keyboards rows; switch off to use only its own rows."))
                    }
                }
                .padding(8)
                List(selection: $selection) {
                    ForEach(rows) { r in RemapRow(model: model, remap: r).tag(r.id) }
                    if rows.isEmpty {
                        Text(scope == "all" ? L("No remaps yet. Add one with +, or try Teach Mode.") : L("No remaps for this keyboard yet."))
                            .foregroundStyle(.secondary)
                    }
                    if !model.actionRemaps.isEmpty {
                        Section(L("Set by actions (until reset or quit)")) {
                            ForEach(model.actionRemaps) { r in RemapRow(model: model, remap: r) }
                            Button(L("Reset Remaps Made by Actions")) { model.resetActionRemaps() }
                        }
                    }
                }
                .onChange(of: selection) { _, v in if v != nil { draft = nil } }
                HStack {
                    Menu {
                        Button(L("Key → Key or Output")) { newDraft(Remap(.key(freeKey()), .key(.escape))) }
                        Button(L("Shortcut → Shortcut")) { newDraft(Remap(.shortcut(Combo(code: 8, [.control])), .shortcut(KeySend([Combo(code: 8, [.command])])))) }
                        Button(L("Disable a Shortcut")) { newDraft(Remap(.shortcut(Combo(code: 12, [.command])), .disabled)) }
                        Button(L("Teach Mode…")) { teach = true }
                        Divider()
                        Button(L("Caps Lock → Escape")) { addPreset([Remap.key(.capsLock, .escape)], "Caps Lock") }
                        Button(L("Caps Lock → Control")) { addPreset([Remap.key(.capsLock, .leftControl)], "Caps Lock") }
                        Button(L("Windows Habits (Home/End, Ctrl Shortcuts)")) { addPreset(RemapPresets.windowsHabits(), nil) }
                        Button(L("Swap ⌥ and ⌘ on This Keyboard")) { addPreset(RemapPresets.swapOptionCommand(keyboard: keyboard.map(KeyboardMatch.device)), nil) }
                            .disabled(keyboard == nil)
                        Button(L("Swap § and ` (ISO Keyboards)")) {
                            addPreset(RemapPresets.swap(.isoSection, .grave, keyboard: keyboard.map(KeyboardMatch.device), origin: "ISO swap"), nil)
                        }
                    } label: { Image(systemName: "plus") }
                    .menuStyle(.borderlessButton).fixedSize()
                    Button { delete() } label: { Image(systemName: "minus") }.buttonStyle(.borderless).disabled(selection == nil)
                    Spacer()
                    Button(L("Key Viewer…")) { viewer = true }
                    Button(L("Reset All…")) { RemapActions.resetAll(model: model, controller: controller) }
                }
                .padding(8)
            }
            .frame(minWidth: 330, idealWidth: 380)
            Divider()
            Group {
                if let d = draft {
                    RemapEditor(model: model, controller: controller, original: d, isNew: true) { id in draft = nil; selection = id }
                        .id(d.id)
                } else if let id = selection, let r = model.doc.remaps.first(where: { $0.id == id }) {
                    RemapEditor(model: model, controller: controller, original: r, isNew: false) { id in selection = id }
                        .id(r.id)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "keyboard").font(.largeTitle).foregroundStyle(.secondary)
                        Text(L("Choose a remap, or add one with +.")).foregroundStyle(.secondary)
                        Hint(L("Simple remaps (one key to another) are done by macOS itself and work everywhere. Advanced remaps (shortcuts, text, chosen apps) go through the keyboard listener."))
                            .frame(maxWidth: 320)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 380, maxWidth: .infinity)
        }
        .sheet(isPresented: $teach) { TeachModeView(model: model, controller: controller) }
        .sheet(isPresented: $viewer) { KeyViewer(controller: controller) }
    }

    private func newDraft(_ r: Remap) {
        var r = r
        r.keyboard = keyboard.map(KeyboardMatch.device)
        selection = nil
        draft = r
    }

    /// A source key that isn't remapped yet, so a new row starts valid.
    private func freeKey() -> HIDKey {
        let used = Set(model.doc.remaps.compactMap { r -> HIDKey? in if case .key(let k) = r.from { return k }; return nil })
        return [HIDKey.capsLock, HIDKey(code: 105)!, HIDKey(code: 107)!, HIDKey(code: 113)!].first { !used.contains($0) } ?? HIDKey(code: 80)!
    }

    private func addPreset(_ rs: [Remap], _ origin: String?) {
        var add = rs.map { r -> Remap in var r = r; if let origin { r.origin = origin }; return r }
        // Rows whose source is already remapped are left out, so a preset never doubles a row.
        add.removeAll { r in model.doc.remaps.contains { $0.from == r.from && $0.keyboard == r.keyboard && $0.apps.overlaps(r.apps) } }
        let bad = add.filter { !RemapRules.problems($0, among: model.doc.remaps + add, hyper: model.doc.settings.hyper).isEmpty }
        add.removeAll { r in bad.contains { $0.id == r.id } }
        guard !add.isEmpty else {
            System.ask(L("Nothing to add"), info: L("Those keys are already remapped (or can't be, for example Caps Lock while it is the Hyper key)."), buttons: [L("OK")])
            return
        }
        if model.commitRemaps(model.doc.remaps + add) {
            model.add(.info, String(format: L("Added %d remaps."), add.count))
            selection = add.first?.id
        }
    }

    private func delete() {
        guard let id = selection else { return }
        model.commitRemaps(model.doc.remaps.filter { $0.id != id })
        selection = nil
    }
}

struct RemapRow: View {
    let model: AppModel
    let remap: Remap
    var body: some View {
        let problems = RemapRules.problems(remap, among: model.doc.remaps, hyper: model.doc.settings.hyper)
        HStack {
            if model.doc.remaps.contains(where: { $0.id == remap.id }) {
                Toggle("", isOn: Binding(get: { remap.enabled }, set: { v in
                    var all = model.doc.remaps
                    if let i = all.firstIndex(where: { $0.id == remap.id }) { all[i].enabled = v; model.commitRemaps(all) }
                })).labelsHidden().toggleStyle(.checkbox)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(remap.summary).lineLimit(1)
                let extra = [remap.apps.isAll ? nil : remap.apps.label, remap.keyboard?.label, remap.origin, remap.note.isEmpty ? nil : remap.note].compactMap { $0 }
                if !extra.isEmpty { Text(extra.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer()
            if !problems.isEmpty && remap.enabled {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help(problems.joined(separator: "\n"))
            }
            RemapBadge(remap: remap)
        }
        .opacity(remap.enabled ? 1 : 0.5)
    }
}

enum RemapActions {
    /// Reset all remaps (H-A2.7): ours, and optionally what other tools left in the system mapping.
    static func resetAll(model: AppModel, controller: AppController) {
        let r = System.ask(L("Reset all remaps?"),
                           info: L("Removes every remap in this window and every remap made by actions. Other tools' system mappings can be cleared too."),
                           buttons: [L("Reset"), L("Reset and Clear Other Tools' Mappings"), L("Cancel")], style: .warning)
        guard r < 2 else { return }
        model.actionRemaps = []
        model.change { $0.remaps = [] }
        if r == 1 { controller.host.keys.clearOthers() }
        model.add(.info, L("All remaps were reset."))
    }
}

// MARK: - Editor

struct RemapEditor: View {
    let model: AppModel
    let controller: AppController
    let original: Remap
    let isNew: Bool
    let done: (UUID?) -> Void
    @State private var draft: Remap
    @State private var problems: [String] = []

    init(model: AppModel, controller: AppController, original: Remap, isNew: Bool, done: @escaping (UUID?) -> Void) {
        self.model = model; self.controller = controller; self.original = original; self.isNew = isNew; self.done = done
        _draft = State(initialValue: original)
    }

    var body: some View {
        Form {
            Section(L("From")) {
                Picker("", selection: Binding(get: { if case .key = draft.from { return 0 }; return 1 }, set: { v in
                    draft.from = v == 0 ? .key(.capsLock) : .shortcut(Combo(code: 8, [.control]))
                })) {
                    Text(L("A key")).tag(0)
                    Text(L("A shortcut")).tag(1)
                }
                .pickerStyle(.segmented).labelsHidden()
                switch draft.from {
                case .key(let k):
                    HIDKeyField(label: L("Key"), key: k, target: false, controller: controller) { draft.from = .key($0) }
                    if let c = k.keyCode { Hint(String(format: L("Key code %d · HID usage %@"), c, k.hex)) } else { Hint(String(format: L("HID usage %@ (no macOS key code)"), k.hex)) }
                case .shortcut(let c):
                    HStack {
                        Text(L("Shortcut"))
                        Spacer()
                        RecorderField(display: c.display, keepSides: false, hyper: model.doc.settings.hyper, allowModifierOnly: false, host: controller.host) { r in
                            if case .combo(var cc) = r { cc.loose = c.loose; draft.from = .shortcut(cc) }
                        }
                        .frame(width: 170, height: 24)
                    }
                    Toggle(L("Extra modifiers pass through (Home with ⇧ gives ⇧ + the output)"), isOn: Binding(get: { c.loose }, set: { v in var cc = c; cc.loose = v; draft.from = .shortcut(cc) }))
                }
            }
            Section(L("To")) {
                RemapTargetFields(target: draft.to, controller: controller) { draft.to = $0 }
            }
            Section(L("Output")) {
                Picker(L("While held"), selection: $draft.options.repeatMode) {
                    ForEach(RemapOptions.Repeat.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }
                Toggle(L("Send it without the modifiers held (⌃A → plain b)"), isOn: $draft.options.plainOutput)
                if case .key(let k) = draft.to, k.isModifier {
                    Toggle(L("Only send the modifier together with another key"), isOn: $draft.options.lazy)
                }
            }
            Section(L("Only when")) {
                LayerPicker(model: model, layer: draft.layer) { draft.layer = $0 }
                KeyIDListField(title: L("These keys are held"), keys: draft.condition?.held ?? []) { v in setCondition { $0.held = v } }
                KeyIDListField(title: L("These keys are not held"), keys: draft.condition?.notHeld ?? []) { v in setCondition { $0.notHeld = v } }
                Toggle(L("Right after another key"), isOn: Binding(get: { draft.condition?.after != nil }, set: { v in setCondition { $0.after = v ? .code(KeyCodes.space) : nil } }))
                if let a = draft.condition?.after {
                    KeyIDField(label: L("Key"), key: a) { k in setCondition { $0.after = k } }
                    MsField(label: L("within"), value: draft.condition?.withinMs ?? 300, zeroMeans: "300") { v in setCondition { $0.withinMs = v } }
                }
                if !model.doc.virtualKeys.isEmpty {
                    LabeledContent(L("While these virtual keys are down")) {
                        Menu((draft.condition?.virtualKeys ?? []).isEmpty ? L("none") : (draft.condition?.virtualKeys ?? []).joined(separator: ", ")) {
                            ForEach(model.doc.virtualKeys) { vk in
                                Toggle(vk.name, isOn: Binding(get: { draft.condition?.virtualKeys.contains(vk.name) == true }, set: { on in
                                    setCondition { c in if on { c.virtualKeys.append(vk.name) } else { c.virtualKeys.removeAll { $0 == vk.name } } }
                                }))
                            }
                        }
                        .fixedSize()
                    }
                }
            }
            Section(L("Where")) {
                Picker(L("Keyboards"), selection: Binding(get: { keyboardTag }, set: { setKeyboard($0) })) {
                    Text(L("All keyboards")).tag("all")
                    Text(L("Built-in keyboard only")).tag("builtin")
                    ForEach(model.keyboards) { k in Text(k.name).tag("dev:" + k.id) }
                    Text(L("Keyboards named…")).tag("pattern")
                    if keyboardTag.hasPrefix("dev:") && !model.keyboards.contains(where: { "dev:" + $0.id == keyboardTag }) {
                        Text(draft.keyboard?.name ?? "").tag(keyboardTag)
                    }
                }
                if keyboardTag == "pattern" {
                    TextField(L("Name (* and ? allowed)"), text: Binding(get: { draft.keyboard?.name ?? "*" }, set: { draft.keyboard?.name = $0 }))
                    Hint(String(format: L("Matches now: %@"), model.keyboards.filter { draft.keyboard?.matches($0) == true }.map(\.name).joined(separator: ", ").ifEmpty(L("none"))))
                }
                AppScopeFields(scope: draft.apps) { draft.apps = $0 }
            }
            Section {
                TextField(L("Note"), text: $draft.note)
                HStack {
                    RemapBadge(remap: draft)
                    Text(draft.advancedReason.map(L) ?? L("Done by macOS: works everywhere, including password fields."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(problems, id: \.self) { p in Label(L(p), systemImage: "xmark.octagon").foregroundStyle(.red) }
            }
            HStack {
                if !isNew {
                    Button(L("Delete"), role: .destructive) {
                        if model.commitRemaps(model.doc.remaps.filter { $0.id != original.id }) { done(nil) }
                    }
                }
                Spacer()
                if case .key(let a) = draft.from, case .key(let b) = draft.to, a != b, !b.isModifier || a.isModifier {
                    Button(L("Save as Swap")) { save(swap: true) }
                        .help(L("Adds the reverse direction too, so the two keys trade places."))
                }
                Button(isNew ? L("Cancel") : L("Revert")) { if isNew { done(nil) } else { draft = original; problems = [] } }
                Button(isNew ? L("Add") : L("Save")) { save(swap: false) }.keyboardShortcut(.defaultAction)
                    .disabled(!isNew && draft == original)
            }
        }
        .formStyle(.grouped)
    }

    private var keyboardTag: String {
        guard let k = draft.keyboard else { return "all" }
        if k.builtInOnly { return "builtin" }
        if k.vendorID != nil || k.productID != nil {
            return "dev:" + (model.keyboards.first { KeyboardMatch.device($0) == k }?.id ?? "\(k.vendorID ?? 0):\(k.productID ?? 0):\(k.name)")
        }
        return "pattern"
    }

    private func setKeyboard(_ tag: String) {
        switch tag {
        case "all": draft.keyboard = nil
        case "builtin": draft.keyboard = .builtIn
        case "pattern": draft.keyboard = KeyboardMatch(name: "*")
        default:
            if let k = model.keyboards.first(where: { "dev:" + $0.id == tag }) { draft.keyboard = .device(k) }
        }
    }

    private func setCondition(_ b: (inout RemapCondition) -> Void) {
        var c = draft.condition ?? RemapCondition()
        b(&c)
        draft.condition = c.isEmpty ? nil : c
    }

    private func save(swap: Bool) {
        var rows = model.doc.remaps.filter { $0.id != draft.id }
        var add = [draft]
        if swap, case .key(let a) = draft.from, case .key(let b) = draft.to {
            var back = Remap.key(b, a)
            back.keyboard = draft.keyboard
            back.origin = draft.origin
            rows.removeAll { $0.from == .key(b) && $0.keyboard == draft.keyboard }
            add.append(back)
        }
        problems = add.flatMap { RemapRules.problems($0, among: rows + add, hyper: model.doc.settings.hyper) }
        guard problems.isEmpty else { return }
        if let i = model.doc.remaps.firstIndex(where: { $0.id == draft.id }) {
            rows.insert(contentsOf: add, at: min(i, rows.count))
        } else {
            rows += add
        }
        if model.commitRemaps(rows) { done(draft.id) }
    }
}

extension String {
    func ifEmpty(_ s: String) -> String { isEmpty ? s : self }
}

/// All apps / only in / all except, with a list of apps (H-A2.43).
struct AppScopeFields: View {
    let scope: AppScope
    let set: (AppScope) -> Void
    var body: some View {
        Picker(L("Apps"), selection: Binding(get: { scope.mode }, set: { v in var s = scope; s.mode = v; set(s) })) {
            ForEach(AppScope.Mode.allCases, id: \.self) { Text(L($0.label)).tag($0) }
        }
        if scope.mode != .all {
            ForEach(scope.apps, id: \.bundleID) { a in
                HStack {
                    AppBadge(app: a)
                    Spacer()
                    Button { var s = scope; s.apps.removeAll { $0.bundleID == a.bundleID }; set(s) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                }
            }
            HStack {
                Spacer()
                RunningAppsMenu { a in var s = scope; if !s.apps.contains(a) { s.apps.append(a) }; set(s) }
                Button(L("Add App…")) { if let a = AppPicker.pick() { var s = scope; if !s.apps.contains(a) { s.apps.append(a) }; set(s) } }
            }
        }
    }
}

// MARK: - Picking and recording keys

/// A key field: shows the key, records it from the keyboard, or picks it from the catalogue (H-A2.11, H-A2.12).
struct HIDKeyField: View {
    let label: String
    let key: HIDKey
    let target: Bool
    var allowNone = false
    var controller: AppController? = MenuTarget.shared.controller
    let set: (HIDKey) -> Void
    @State private var picking = false

    var body: some View {
        HStack {
            Text(label)
            Spacer()
            Text(key == .noKey ? L("Nothing (disabled)") : key.name)
                .fontWeight(.medium)
                .help(key.hex)
            KeyCaptureButton(controller: controller) { set($0) }
            Button(L("Choose…")) { picking = true }
                .popover(isPresented: $picking, arrowEdge: .bottom) {
                    HIDKeyList(target: target, allowNone: allowNone) { k in set(k); picking = false }
                        .frame(width: 320, height: 420)
                }
        }
    }
}

/// Searchable key list by category, with a raw code box for unnamed keys (H-A2.12, H-A2.14).
struct HIDKeyList: View {
    let target: Bool
    var allowNone = false
    let pick: (HIDKey) -> Void
    @State private var search = ""
    @State private var raw = ""

    var body: some View {
        VStack(spacing: 6) {
            TextField(L("Search keys"), text: $search).textFieldStyle(.roundedBorder)
            List {
                if allowNone || target {
                    Button(L("Nothing (disabled)")) { pick(.noKey) }.buttonStyle(.plain)
                }
                let found = HIDKeys.search(search, target: target)
                ForEach(HIDKeys.Category.allCases, id: \.self) { cat in
                    let inCat = found.filter { $0.category == cat }
                    if !inCat.isEmpty {
                        Section(L(cat.label)) {
                            ForEach(inCat) { i in
                                Button {
                                    pick(i.key)
                                } label: {
                                    HStack {
                                        Text(i.name)
                                        Spacer()
                                        if i.hypothesis { Image(systemName: "questionmark.circle").foregroundStyle(.secondary).help(L("From Apple's key tables; not yet tried on a real Mac.")) }
                                        Text(i.glyph).foregroundStyle(.secondary)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            HStack {
                TextField(L("Raw code, e.g. 0x700000064"), text: $raw).textFieldStyle(.roundedBorder)
                Button(L("Use")) { if let k = HIDKeys.parse(raw) { pick(k) } }.disabled(HIDKeys.parse(raw) == nil)
            }
        }
        .padding(10)
    }
}

/// Press a physical key to fill a field. Keys arrive as macOS sees them: a key the system already remaps arrives
/// as its new key.
struct KeyCaptureButton: View {
    var controller: AppController?
    let got: (HIDKey) -> Void
    @State private var listening = false
    @State private var monitor: Any?

    var body: some View {
        Button(listening ? L("Press a key…") : L("Record")) { listening ? stop() : start() }
            .onDisappear { stop() }
    }

    private func start() {
        listening = true
        controller?.host.engine.recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .systemDefined]) { e in
            if let k = KeyCapture.key(from: e) { got(k); stop(); return nil }
            return e.type == .systemDefined ? e : nil
        }
    }

    private func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        if listening { controller?.host.engine.recording = false }
        listening = false
    }
}

enum KeyCapture {
    /// The key an event stands for: key presses, a modifier going down, or a media key.
    static func key(from e: NSEvent) -> HIDKey? {
        switch e.type {
        case .keyDown:
            return HIDKey(code: e.keyCode) ?? HIDKey(0x7_0000_0000 | 0xFFFF_0000 | UInt64(e.keyCode))
        case .flagsChanged:
            let c = e.keyCode
            if c == KeyCodes.capsLock { return .capsLock }
            guard let (_, bit) = KeyCodes.modifierKind[c] else { return nil }
            return Mods(cgFlags: UInt64(e.modifierFlags.rawValue)).contains(bit) ? HIDKey(code: c) : nil
        case .systemDefined:
            guard e.subtype.rawValue == 8 else { return nil }
            let code = (e.data1 & 0xFFFF_0000) >> 16, state = (e.data1 & 0xFF00) >> 8
            guard state == 0xA, let m = MediaKey(rawValue: code) else { return nil }
            return HIDKeys.all.first { $0.media == m }?.key
        default: return nil
        }
    }
}

// MARK: - Teach mode (H-A1.6)

struct TeachModeView: View {
    let model: AppModel
    let controller: AppController
    @Environment(\.dismiss) private var dismiss
    @State private var source: HIDKey?
    @State private var target: HIDKey?
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Teach Mode")).font(.title2.bold())
            Text(L("Press the key you want to change, then the key it should become. For an odd or partly broken key, pick it from the list instead."))
                .fixedSize(horizontal: false, vertical: true)
            GroupBox(L("1. The key to change")) { step(source, target: false) { pickSource($0) } }
            GroupBox(L("2. What it should become")) { step(target, target: true) { target = $0 } }.disabled(source == nil || disabledSource)
            if !message.isEmpty { Label(message, systemImage: "info.circle").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button(L("Cancel")) { dismiss() }
                Button(confirmTitle) { confirm() }.keyboardShortcut(.defaultAction).disabled(source == nil || target == nil || disabledSource)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private var disabledSource: Bool {
        guard let s = source else { return false }
        return model.doc.remaps.contains { $0.enabled && $0.from == .key(s) && $0.to == .disabled }
    }

    private var confirmTitle: String {
        guard let s = source, let t = target else { return L("Remap") }
        return String(format: L("Remap %@ to %@"), s.name, t == .noKey ? L("nothing") : t.name)
    }

    @ViewBuilder private func step(_ k: HIDKey?, target: Bool, set: @escaping (HIDKey) -> Void) -> some View {
        HIDKeyField(label: k.map { $0 == .noKey ? L("Nothing (disabled)") : "\($0.name) (\($0.keyCode.map(String.init) ?? $0.hex))" } ?? L("Not chosen yet"),
                    key: k ?? .noKey, target: target, allowNone: target, controller: controller, set: set)
    }

    private func pickSource(_ k: HIDKey) {
        source = k
        message = ""
        if disabledSource { message = L("This key is disabled by an earlier remap. Remove that remap first.") }
        else if model.doc.remaps.contains(where: { r in r.enabled && r.isSimple && r.to == .key(k) }) {
            message = String(format: L("%@ may already be the result of another remap: keys reach us after macOS remaps them."), k.name)
        }
    }

    private func confirm() {
        guard let s = source, let t = target else { return }
        let r = Remap(.key(s), t == .noKey ? .disabled : .key(t))
        let rows = model.doc.remaps.filter { !($0.from == .key(s) && $0.keyboard == nil && $0.apps.isAll) }
        let p = RemapRules.problems(r, among: rows + [r], hyper: model.doc.settings.hyper)
        guard p.isEmpty else { message = p.map(L).joined(separator: " "); return }
        if model.commitRemaps(rows + [r]) { dismiss() }
    }
}

// MARK: - Key viewer (H-A2.14)

struct KeyViewer: View {
    let controller: AppController
    @Environment(\.dismiss) private var dismiss
    @State private var seen: [String] = []
    @State private var monitor: Any?
    @State private var raw = false
    @State private var rawProblem = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Key Viewer")).font(.title2.bold())
            Text(L("Press keys to see their names and codes. Use the HID usage for keys without a name in the remap editor's raw code box."))
                .fixedSize(horizontal: false, vertical: true)
            Toggle(L("Also show raw keys straight from the keyboard (needs Input Monitoring)"), isOn: $raw)
                .onChange(of: raw) { _, v in
                    if v {
                        RawKeyWatcher.shared.onKey = { k in seen.insert(String(format: L("Raw: %@ · page 0x%X usage 0x%X"), k.name, k.page, k.low), at: 0) }
                        if !RawKeyWatcher.shared.start() { rawProblem = L("Allow Grabwell Hotkeys under Input Monitoring in System Settings, then try again."); raw = false }
                    } else { RawKeyWatcher.shared.stop() }
                }
            if !rawProblem.isEmpty { Text(rawProblem).foregroundStyle(.orange) }
            List(Array(seen.prefix(30).enumerated()), id: \.offset) { _, s in Text(s).font(.body.monospaced()) }
                .frame(minHeight: 220)
            HStack { Button(L("Clear")) { seen = [] }; Spacer(); Button(L("Done")) { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(20)
        .frame(width: 520, height: 420)
        .onAppear {
            controller.host.engine.recording = true
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .systemDefined]) { e in
                if let k = KeyCapture.key(from: e) {
                    seen.insert("\(k.name) · " + (k.keyCode.map { String(format: L("key code %d"), $0) } ?? L("no key code")) + " · HID \(k.hex)", at: 0)
                    return e.type == .keyDown && e.keyCode == KeyCodes.escape ? e : nil
                }
                return e
            }
        }
        .onDisappear {
            if let m = monitor { NSEvent.removeMonitor(m) }
            RawKeyWatcher.shared.stop()
            controller.host.engine.recording = false
        }
    }
}
