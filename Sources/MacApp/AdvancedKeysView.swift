import AppKit
import HotkeyCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shared pieces

/// What a key becomes: another key, several keys, nothing, a shortcut, text, a mouse button or a Mac function.
struct RemapTargetFields: View {
    let target: RemapTarget
    var controller: AppController? = MenuTarget.shared.controller
    var allowKeys = true
    let set: (RemapTarget) -> Void

    enum Kind: String, CaseIterable { case key, keys, disabled, shortcut, text, mouse, command
        var label: String {
            switch self {
            case .key: return "Another key"
            case .keys: return "Several keys at once"
            case .disabled: return "Nothing (disabled)"
            case .shortcut: return "A shortcut"
            case .text: return "Text"
            case .mouse: return "A mouse button"
            case .command: return "A Mac function"
            }
        }
    }

    static func kind(_ t: RemapTarget) -> Kind {
        switch t {
        case .key: return .key
        case .keys: return .keys
        case .disabled: return .disabled
        case .shortcut: return .shortcut
        case .text: return .text
        case .mouse: return .mouse
        case .command: return .command
        }
    }

    static func blank(_ k: Kind) -> RemapTarget {
        switch k {
        case .key: return .key(.escape)
        case .keys: return .keys([.leftShift, HIDKey(code: 0)!], reverseRelease: true)
        case .disabled: return .disabled
        case .shortcut: return .shortcut(KeySend([Combo(code: 8, [.command])]))
        case .text: return .text("")
        case .mouse: return .mouse(0)
        case .command: return .command(.missionControl)
        }
    }

    var body: some View {
        Picker(L("Becomes"), selection: Binding(get: { RemapTargetFields.kind(target) }, set: { set(RemapTargetFields.blank($0)) })) {
            ForEach(Kind.allCases.filter { allowKeys || $0 != .keys }, id: \.self) { Text(L($0.label)).tag($0) }
        }
        switch target {
        case .key(let k):
            HIDKeyField(label: L("Key"), key: k, target: true, controller: controller) { set(.key($0)) }
            if k.isModifier { Hint(L("The key acts as that modifier, held exactly as long as the key.")) }
        case .keys(let ks, let rev):
            ForEach(Array(ks.enumerated()), id: \.offset) { i, k in
                HStack {
                    HIDKeyField(label: String(format: L("Key %d"), i + 1), key: k, target: true, controller: controller) { nk in
                        var x = ks; x[i] = nk; set(.keys(x, reverseRelease: rev))
                    }
                    if ks.count > 1 {
                        Button { var x = ks; x.remove(at: i); set(.keys(x, reverseRelease: rev)) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                    }
                }
            }
            HStack {
                Button(L("Add Key")) { set(.keys(ks + [.escape], reverseRelease: rev)) }
                Toggle(L("Release in reverse order"), isOn: Binding(get: { rev }, set: { set(.keys(ks, reverseRelease: $0)) }))
            }
            Hint(L("All the keys go down together and stay down while the key is held."))
        case .disabled:
            Hint(L("The key does nothing. Pick “Another key” to give it a new job."))
        case .shortcut(let ks):
            KeySendFields(send: ks) { set(.shortcut($0)) }
            Hint(ks.heldStyle ? L("Held while the key is held, and repeats like a key.") : L("With these options it is sent once per press."))
        case .text(let t):
            TextEditor(text: Binding(get: { t }, set: { set(.text($0)) })).font(.body.monospaced()).frame(minHeight: 60)
            Hint(L("Any text, several lines and emoji included. Typed as keyboard input, whatever the layout."))
        case .mouse(let b):
            Picker(L("Button"), selection: Binding(get: { b }, set: { set(.mouse($0)) })) {
                ForEach(0..<5, id: \.self) { Text(KeyID.mouse($0).name).tag($0) }
            }
            Hint(L("The button stays down while the key is held; key repeat doesn't click again."))
        case .command(let c):
            Picker(L("Function"), selection: Binding(get: { c }, set: { set(.command($0)) })) {
                ForEach(SystemCommandGroups.categories, id: \.self) { cat in
                    Section(L(cat)) { ForEach(SystemCommand.allCases.filter { $0.category == cat }, id: \.self) { Text(L($0.label)).tag($0) } }
                }
            }
        }
    }
}

/// Base layer or one of the modes (H-A3.14).
struct LayerPicker: View {
    let model: AppModel
    var label = "Layer"
    let layer: UUID?
    let set: (UUID?) -> Void
    var body: some View {
        Picker(L(label), selection: Binding(get: { layer }, set: { set($0) })) {
            Text(L("Always (base layer)")).tag(UUID?.none)
            ForEach(model.doc.modes) { g in Text(String(format: L("Only in mode “%@”"), g.name)).tag(UUID?.some(g.id)) }
            if let l = layer, model.doc.group(l)?.mode.isMode != true { Text(L("A missing mode")).tag(UUID?.some(l)) }
        }
    }
}

// MARK: - Advanced Keys tab (H-A10.44)

struct AdvancedKeysTab: View {
    let model: AppModel
    let controller: AppController
    @State private var selection: UUID?
    @State private var editing: KeyRule?
    @State private var isNew = false
    @State private var json: JSONTarget?
    @State private var testing = false

    struct JSONTarget: Identifiable { let id = UUID(); let rules: [KeyRule]; let replacing: Set<UUID> }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.setupProblems.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(model.setupProblems.prefix(4), id: \.self) { p in
                        Label(p, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                    }
                    if model.setupProblems.count > 4 { Text(String(format: L("…and %d more (Test and Check)"), model.setupProblems.count - 4)).font(.caption) }
                }
            }
            HStack {
                Text(L("Key rules")).font(.headline)
                Spacer()
                Button(L("Test and Check…")) { testing = true }
                Menu {
                    Section(L("Presets")) {
                        ForEach(AdvancedPresets.HomeRowOrder.allCases, id: \.self) { o in
                            Button(String(format: L("Home-row mods: %@"), o.label)) { addRules(AdvancedPresets.homeRowMods(o)) }
                        }
                        Button(L("Caps Lock: tap Escape, hold Control")) { addRules([AdvancedPresets.capsTapHold(hyper: false)]) }
                        Button(L("Caps Lock: tap Escape, hold Hyper")) { addRules([AdvancedPresets.capsTapHold(hyper: true)]) }
                        Button(L("SpaceFN: hold Space for arrows on the right hand")) { addLayerPreset("SpaceFN") { AdvancedPresets.spaceFN(layer: $0) } }
                        Button(L("Vim arrows: hold Caps Lock for H J K L arrows")) { addLayerPreset("Vim arrows") { AdvancedPresets.viArrows(layer: $0) } }
                    }
                    Section(L("New rule")) {
                        Button(L("Tap / Hold")) { new(KeyRule(.code(KeyCodes.space), .tapHold(TapHold(tap: .key(HIDKey(code: KeyCodes.space)!), hold: .modifiers([.leftShift]))))) }
                        Button(L("Tap Dance")) { new(KeyRule(.code(3), .tapDance(TapDance([.key(HIDKey(code: 3)!), .key(.escape)])))) }
                        Button(L("One-Shot Modifier")) { new(KeyRule(.code(KeyCodes.leftShift), .oneShot(OneShot(.modifiers([.leftShift]))))) }
                        Button(L("Keys Together")) { new(KeyRule(.code(38), .simultaneous(SimultaneousRule(KeyChord([.code(38), .code(40)]), .key(.escape))))) }
                        Button(L("Caps Word Key")) { new(KeyRule(.code(KeyCodes.capsLock), .capsWord)) }
                        Button(L("Your Own Rule (JSON)…")) {
                            json = JSONTarget(rules: [KeyRule(.code(KeyCodes.capsLock), .tapHold(TapHold(tap: .key(.escape), hold: .modifiers([.leftControl]))))], replacing: [])
                        }
                    }
                } label: { Label(L("Add"), systemImage: "plus") }
                .fixedSize()
            }
            List(selection: $selection) {
                ForEach(model.doc.keyRules) { r in
                    HStack {
                        Toggle("", isOn: Binding(get: { r.enabled }, set: { v in model.change { d in if let i = d.keyRules.firstIndex(where: { $0.id == r.id }) { d.keyRules[i].enabled = v } } }))
                            .labelsHidden()
                        VStack(alignment: .leading) {
                            Text(r.name.isEmpty ? r.summary : r.name)
                            Text([L(r.kind.label), r.name.isEmpty ? nil : r.summary, r.layer.flatMap { model.doc.group($0)?.name }.map { String(format: L("in “%@”"), $0) },
                                  r.apps.isAll ? nil : r.apps.label, r.origin].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tag(r.id)
                    .contextMenu {
                        Button(L("Edit…")) { edit(r) }
                        Button(L("Edit as JSON…")) { json = JSONTarget(rules: [r], replacing: [r.id]) }
                        Button(L("Duplicate")) { duplicate(r) }
                        Button(L("Delete"), role: .destructive) { model.change { $0.keyRules.removeAll { $0.id == r.id } } }
                    }
                }
                .onMove { from, to in model.change { $0.keyRules.move(fromOffsets: from, toOffset: to) } }
            }
            .frame(minHeight: 160)
            .onDeleteCommand { if let s = selection { model.change { $0.keyRules.removeAll { $0.id == s } } } }
            HStack {
                Button(L("Edit…")) { if let r = selectedRule { edit(r) } }.disabled(selectedRule == nil)
                Button(L("Duplicate")) { if let r = selectedRule { duplicate(r) } }.disabled(selectedRule == nil)
                Button(L("Delete")) { if let s = selection { model.change { $0.keyRules.removeAll { $0.id == s } } } }.disabled(selectedRule == nil)
                Button(L("Edit All as JSON…")) { json = JSONTarget(rules: model.doc.keyRules, replacing: Set(model.doc.keyRules.map(\.id))) }
                Spacer()
                Button(L("Enable All")) { model.change { d in for i in d.keyRules.indices { d.keyRules[i].enabled = true } } }
                    .disabled(model.doc.keyRules.allSatisfy(\.enabled))
            }
            Divider()
            OverridesList(model: model, controller: controller)
            Divider()
            VirtualKeysList(model: model)
        }
        .padding(8)
        .sheet(item: $editing) { r in
            KeyRuleEditor(model: model, controller: controller, original: r, isNew: isNew) { editing = nil }
                .frame(minWidth: 520, minHeight: 460)
        }
        .sheet(item: $json) { j in RuleJSONSheet(model: model, target: j) }
        .sheet(isPresented: $testing) { TestSheet(model: model) }
    }

    private var selectedRule: KeyRule? { model.doc.keyRules.first { $0.id == selection } }
    private func edit(_ r: KeyRule) { isNew = false; editing = r }
    private func new(_ r: KeyRule) { isNew = true; editing = r }
    private func duplicate(_ r: KeyRule) {
        var c = r; c.id = UUID(); c.name = r.name.isEmpty ? "" : r.name + " " + L("copy")
        model.change { d in d.keyRules.insert(c, at: (d.keyRules.firstIndex { $0.id == r.id } ?? d.keyRules.count - 1) + 1) }
    }
    private func addRules(_ rs: [KeyRule]) { model.change { $0.keyRules += rs } }
    /// Presets that need a layer: a mode group is made for them.
    private func addLayerPreset(_ name: String, _ make: (UUID) -> (KeyRule, [Remap])) {
        var g = HotkeyCore.Group(name: name)
        g.mode.activation = .switched
        g.mode.showHUD = false
        g.mode.indicator = false
        g.mode.exitKey = nil
        g.icon = "square.3.layers.3d"
        let (rule, remaps) = make(g.id)
        model.change { d in d.groups.append(g); d.keyRules.append(rule); d.remaps += remaps }
    }
}

// MARK: - Rule editor

struct KeyRuleEditor: View {
    let model: AppModel
    let controller: AppController
    let original: KeyRule
    let isNew: Bool
    let done: () -> Void
    @State private var draft: KeyRule

    init(model: AppModel, controller: AppController, original: KeyRule, isNew: Bool, done: @escaping () -> Void) {
        self.model = model; self.controller = controller; self.original = original; self.isNew = isNew; self.done = done
        _draft = State(initialValue: original)
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField(L("Name"), text: $draft.name, prompt: Text(draft.summary))
                    LabeledContent(L("Kind"), value: L(draft.kind.label))
                    if case .simultaneous = draft.kind {} else {
                        KeyIDField(label: L("Key"), key: draft.key) { draft.key = $0 }
                        if draft.key == .code(KeyCodes.capsLock) {
                            Hint(L("Caps Lock can't be held as itself, so the app turns it into F19 at system level while this rule is on."))
                        }
                    }
                }
                kindFields
                Section(L("Where")) {
                    LayerPicker(model: model, layer: draft.layer) { draft.layer = $0 }
                    AppScopeFields(scope: draft.apps) { draft.apps = $0 }
                    Hint(L("Keys typed by other apps are never treated as tap/hold; recording a shortcut and Secure Input keep keys plain."))
                }
                Section { TextField(L("Note"), text: $draft.note) }
            }
            .formStyle(.grouped)
            HStack {
                if !isNew { Button(L("Delete"), role: .destructive) { model.change { $0.keyRules.removeAll { $0.id == original.id } }; done() } }
                Spacer()
                Button(L("Cancel")) { done() }
                Button(isNew ? L("Add") : L("Save")) {
                    model.change { d in
                        if let i = d.keyRules.firstIndex(where: { $0.id == draft.id }) { d.keyRules[i] = draft } else { d.keyRules.append(draft) }
                    }
                    done()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
    }

    @ViewBuilder private var kindFields: some View {
        switch draft.kind {
        case .tapHold(let th):
            Section(L("Tapped")) {
                RemapTargetFields(target: th.tap, controller: controller) { t in setTH { $0.tap = t } }
            }
            Section(L("Held")) {
                HoldOutputFields(model: model, output: th.hold) { o in setTH { $0.hold = o } }
                Picker(L("Decides"), selection: Binding(get: { th.decision }, set: { v in setTH { $0.decision = v } })) {
                    Text(model.doc.settings.advanced.permissiveHold ? L("As in Timing (hold when another key is tapped)") : L("As in Timing (hold on another key)")).tag(TapHoldDecision?.none)
                    ForEach(TapHoldDecision.allCases, id: \.self) { Text(L($0.label)).tag(TapHoldDecision?.some($0)) }
                }
                MsField(label: L("Hold after"), value: th.holdMs, zeroMeans: String(format: L("%d ms"), model.doc.settings.advanced.holdMs)) { v in setTH { $0.holdMs = v } }
                Toggle(L("Only send the modifier with another key (lazy)"), isOn: Binding(get: { th.lazy }, set: { v in setTH { $0.lazy = v } }))
            }
            Section(L("More")) {
                OptionalTargetFields(title: L("When another key is pressed while held"), target: th.otherKey) { t in setTH { $0.otherKey = t } }
                OptionalTargetFields(title: L("When held long and released alone"), target: th.holdAlone) { t in setTH { $0.holdAlone = t } }
                Toggle(L("Held long and released alone toggles the real Caps Lock"), isOn: Binding(get: { th.capsLockOnLongHold }, set: { v in setTH { $0.capsLockOnLongHold = v } }))
                MsField(label: L("No tap when released after"), value: max(th.tapTimeoutMs, 0), zeroMeans: th.tapTimeoutMs < 0 ? L("no limit") : String(format: L("%d ms"), model.doc.settings.advanced.tapTimeoutMs)) { v in setTH { $0.tapTimeoutMs = v } }
                Toggle(L("No tap-time limit"), isOn: Binding(get: { th.tapTimeoutMs < 0 }, set: { v in setTH { $0.tapTimeoutMs = v ? -1 : 0 } })).toggleStyle(.checkbox)
                MsField(label: L("Tapped and held again within this repeats the tap key"), value: th.repressMs, zeroMeans: L("off")) { v in setTH { $0.repressMs = v } }
                MsField(label: L("Plain key while typing, within"), value: max(th.idleMs, 0), zeroMeans: th.idleMs < 0 ? String(format: L("%d ms (Timing)"), model.doc.settings.advanced.typingIdleMs) : L("off")) { v in setTH { $0.idleMs = v } }
                Toggle(L("Use the Timing value for typing"), isOn: Binding(get: { th.idleMs < 0 }, set: { v in setTH { $0.idleMs = v ? -1 : 0 } })).toggleStyle(.checkbox)
                Stepper(th.rollGroup == 0 ? L("Roll group: none") : String(format: L("Roll group: %d"), th.rollGroup),
                        value: Binding(get: { th.rollGroup }, set: { v in setTH { $0.rollGroup = v } }), in: 0...9)
                    .help(L("Keys of the same roll group stay plain while another of the group is held, for fast rolls"))
                KeyIDListField(title: L("Keys that always make it a tap"), keys: th.tapKeys) { v in setTH { $0.tapKeys = v } }
            }
        case .tapDance(let td):
            Section(L("Taps")) {
                ForEach(Array(td.steps.enumerated()), id: \.offset) { i, step in
                    GroupBox(String(format: L("%d × tapped"), i + 1)) {
                        RemapTargetFields(target: step, controller: controller) { t in setTD { if i < $0.steps.count { $0.steps[i] = t } } }
                        if td.steps.count > 1 { Button(L("Remove")) { setTD { if i < $0.steps.count { $0.steps.remove(at: i) } } } }
                    }
                }
                Button(L("Add a Tap")) { setTD { $0.steps.append(.key(.escape)) } }
                MsField(label: L("Wait for the next tap"), value: td.timeoutMs, zeroMeans: L("double-click time")) { v in setTD { $0.timeoutMs = v } }
                Toggle(L("Send each step as the taps arrive"), isOn: Binding(get: { td.eager }, set: { v in setTD { $0.eager = v } }))
            }
        case .oneShot(let o):
            Section(L("For the next key only")) {
                HoldOutputFields(model: model, output: o.output, allowTarget: false) { v in setOS { $0.output = v } }
                MsField(label: L("Forget it after"), value: o.timeoutMs, zeroMeans: String(format: L("%d ms"), model.doc.settings.advanced.oneShotTimeoutMs)) { v in setOS { $0.timeoutMs = v } }
                Toggle(L("Holding the key doesn't act as the modifier"), isOn: Binding(get: { o.holdingDisabled }, set: { v in setOS { $0.holdingDisabled = v } }))
                Hint(L("Tap it and the next key gets it. Tap it again to cancel; a click cancels it too."))
            }
        case .simultaneous(let s):
            Section(L("Keys pressed together")) {
                KeyIDListField(title: L("Keys"), keys: s.chord.keys) { v in setSM { $0.chord.keys = v } }
                Picker(L("Order"), selection: Binding(get: { s.chord.order }, set: { v in setSM { $0.chord.order = v } })) {
                    ForEach(ChordOrder.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }
                MsField(label: L("Within"), value: s.chord.thresholdMs, zeroMeans: String(format: L("%d ms"), model.doc.settings.advanced.simultaneousMs)) { v in setSM { $0.chord.thresholdMs = v } }
                Toggle(L("Only when all the keys are released"), isOn: Binding(get: { s.chord.onRelease }, set: { v in setSM { $0.chord.onRelease = v } }))
            }
            Section(L("Give")) {
                RemapTargetFields(target: s.output, controller: controller) { t in setSM { $0.output = t } }
            }
        case .capsWord:
            Section {
                Hint(L("The key turns caps word on and off: the next word is typed in capitals (- becomes _) until a space or other key, or the timeout in Timing."))
            }
        }
    }

    private func setTH(_ b: (inout TapHold) -> Void) { if case .tapHold(var x) = draft.kind { b(&x); draft.kind = .tapHold(x) } }
    private func setTD(_ b: (inout TapDance) -> Void) { if case .tapDance(var x) = draft.kind { b(&x); draft.kind = .tapDance(x) } }
    private func setOS(_ b: (inout OneShot) -> Void) { if case .oneShot(var x) = draft.kind { b(&x); draft.kind = .oneShot(x) } }
    private func setSM(_ b: (inout SimultaneousRule) -> Void) { if case .simultaneous(var x) = draft.kind { b(&x); draft.kind = .simultaneous(x) } }
}

/// Modifiers, Hyper, a layer, or (for holds) any output.
struct HoldOutputFields: View {
    let model: AppModel
    let output: HoldOutput
    var allowTarget = true
    let set: (HoldOutput) -> Void

    private var kind: Int {
        switch output { case .modifiers: return 0; case .hyper: return 1; case .layer: return 2; case .target: return 3 }
    }

    var body: some View {
        Picker(L("Acts as"), selection: Binding(get: { kind }, set: { v in
            switch v {
            case 0: set(.modifiers([.leftShift]))
            case 1: set(.hyper)
            case 2: set(.layer(model.doc.modes.first?.id ?? UUID()))
            default: set(.target(.key(.escape)))
            }
        })) {
            Text(L("Modifiers")).tag(0)
            Text(L("Hyper (⌃⌥⇧⌘)")).tag(1)
            Text(L("A layer (mode)")).tag(2)
            if allowTarget { Text(L("Another output")).tag(3) }
        }
        switch output {
        case .modifiers(let m):
            HStack {
                ForEach([ModKind.control, .option, .shift, .command, .fn], id: \.self) { k in
                    Toggle(k.glyph, isOn: Binding(get: { m.has(k) }, set: { v in
                        var n = m
                        if v { n.formUnion(k == .fn ? .fn : Mods.bits(k, .left)) } else { n.subtract(k == .fn ? .fn : Mods.bits(k, .either)) }
                        set(.modifiers(n))
                    }))
                    .toggleStyle(.button)
                }
                Spacer()
            }
        case .hyper:
            Hint(model.doc.settings.hyper.includeShift ? L("⌃⌥⇧⌘ held together.") : L("⌃⌥⌘ held together (Shift is off in Settings)."))
        case .layer(let id):
            LayerPicker(model: model, label: "Layer", layer: id) { set(.layer($0 ?? id)) }
            if model.doc.modes.isEmpty { Hint(L("Make a mode first: in the main window, edit a group and set it up as a mode.")) }
        case .target(let t):
            RemapTargetFields(target: t) { set(.target($0)) }
        }
    }
}

struct OptionalTargetFields: View {
    let title: String
    let target: RemapTarget?
    let set: (RemapTarget?) -> Void
    var body: some View {
        Toggle(title, isOn: Binding(get: { target != nil }, set: { set($0 ? .key(.escape) : nil) }))
        if let t = target { RemapTargetFields(target: t) { set($0) }.padding(.leading, 16) }
    }
}

struct KeyIDListField: View {
    let title: String
    let keys: [KeyID]
    let set: ([KeyID]) -> Void
    var body: some View {
        LabeledContent(title) {
            Text(keys.isEmpty ? L("none") : keys.map(\.glyph).joined(separator: " ")).foregroundStyle(.secondary)
        }
        ForEach(Array(keys.enumerated()), id: \.offset) { i, k in
            HStack {
                KeyIDField(label: String(format: L("Key %d"), i + 1), key: k) { nk in var x = keys; x[i] = nk; set(x) }
                Button { var x = keys; x.remove(at: i); set(x) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
            }
        }
        Button(L("Add Key")) { set(keys + [.code(KeyCodes.allCodes.first { !keys.contains(.code($0)) } ?? 0)]) }
    }
}

/// Your own rule as JSON (H-A10.44): edited as text, checked on Save.
struct RuleJSONSheet: View {
    let model: AppModel
    let target: AdvancedKeysTab.JSONTarget
    @State private var text = ""
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Rules as JSON")).font(.headline)
            Text(L("Edit, then save. A list of rules in the same form as the settings file.")).font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $text).font(.system(.body, design: .monospaced)).frame(minHeight: 300)
            if let p = problem { Label(p, systemImage: "xmark.octagon").foregroundStyle(.red).font(.caption) }
            HStack {
                Spacer()
                Button(L("Cancel")) { dismiss() }
                Button(L("Save")) { save() }.keyboardShortcut("s", modifiers: .command)
            }
        }
        .padding(16)
        .frame(width: 560, height: 480)
        .onAppear {
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            text = (try? enc.encode(target.rules)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        }
    }

    private func save() {
        do {
            let rules = try JSONDecoder().decode([KeyRule].self, from: Data(text.utf8))
            model.change { d in
                if let first = d.keyRules.firstIndex(where: { target.replacing.contains($0.id) }) {
                    d.keyRules.removeAll { target.replacing.contains($0.id) }
                    d.keyRules.insert(contentsOf: rules, at: min(first, d.keyRules.count))
                } else {
                    d.keyRules += rules
                }
            }
            dismiss()
        } catch let DecodingError.dataCorrupted(c) { problem = Store.describe(c) }
        catch let DecodingError.keyNotFound(k, c) { problem = String(format: L("Missing “%@” %@"), k.stringValue, Store.describe(c)) }
        catch let DecodingError.typeMismatch(_, c) { problem = Store.describe(c) }
        catch let DecodingError.valueNotFound(_, c) { problem = Store.describe(c) }
        catch { problem = error.localizedDescription }
    }
}

// MARK: - Output overrides and virtual keys

struct OverridesList: View {
    let model: AppModel
    let controller: AppController
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(L("Output overrides")).font(.headline)
                Text(L("whenever one shortcut would be sent, send another")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { model.change { $0.overrides.append(OutputOverride(from: Combo(code: 51, [.shift]), to: Combo(code: 117))) } } label: { Image(systemName: "plus") }
                    .help(L("Add an override"))
            }
            ForEach(model.doc.overrides) { o in
                HStack {
                    Toggle("", isOn: bind(o, \.enabled)).labelsHidden()
                    RecorderField(display: o.from.display, keepSides: false, hyper: model.doc.settings.hyper, allowModifierOnly: false, host: controller.host) { r in
                        if case .combo(let c) = r { update(o) { $0.from = c } }
                    }
                    .frame(width: 130, height: 22)
                    Image(systemName: "arrow.right")
                    RecorderField(display: o.to.display, keepSides: false, hyper: model.doc.settings.hyper, allowModifierOnly: false, host: controller.host) { r in
                        if case .combo(let c) = r { update(o) { $0.to = c } }
                    }
                    .frame(width: 130, height: 22)
                    Text(o.apps.label).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button { model.change { $0.overrides.removeAll { $0.id == o.id } } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
            }
        }
    }
    private func update(_ o: OutputOverride, _ b: @escaping (inout OutputOverride) -> Void) {
        model.change { d in if let i = d.overrides.firstIndex(where: { $0.id == o.id }) { b(&d.overrides[i]) } }
    }
    private func bind(_ o: OutputOverride, _ k: WritableKeyPath<OutputOverride, Bool>) -> Binding<Bool> {
        Binding(get: { o[keyPath: k] }, set: { v in update(o) { $0[keyPath: k] = v } })
    }
}

struct VirtualKeysList: View {
    let model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(L("Virtual keys")).font(.headline)
                Text(L("keys only this app has, pressed by actions")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { model.change { $0.virtualKeys.append(VirtualKey(name: String(format: L("Virtual %d"), $0.virtualKeys.count + 1))) } } label: { Image(systemName: "plus") }
                    .help(L("Add a virtual key"))
            }
            ForEach(model.doc.virtualKeys) { v in
                HStack {
                    Circle().fill(model.engineState.virtualKeys.contains(v.name) ? Color.green : Color.secondary.opacity(0.3)).frame(width: 8, height: 8)
                    TextField(L("Name"), text: Binding(get: { v.name }, set: { n in update(v) { $0.name = n } })).frame(width: 160)
                    LayerPicker(model: model, label: "Holds mode", layer: v.mode) { m in update(v) { $0.mode = m } }.frame(width: 260)
                    Spacer()
                    Button { model.change { $0.virtualKeys.removeAll { $0.id == v.id } } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
            }
        }
    }
    private func update(_ v: VirtualKey, _ b: @escaping (inout VirtualKey) -> Void) {
        model.change { d in if let i = d.virtualKeys.firstIndex(where: { $0.id == v.id }) { b(&d.virtualKeys[i]) } }
    }
}

// MARK: - Timing defaults (H-A3.32) and accessibility habits (H-A3.22, H-A3.34, H-A3.35)

struct TimingTab: View {
    let model: AppModel
    private var a: AdvancedKeySettings { model.doc.settings.advanced }
    private func set(_ b: @escaping (inout AdvancedKeySettings) -> Void) { model.change { b(&$0.settings.advanced) } }
    private let defaults = AdvancedKeySettings()

    var body: some View {
        Form {
            Section(L("Tap and hold")) {
                row(L("Hold after"), a.holdMs, defaults.holdMs) { v in set { $0.holdMs = v } }
                Toggle(L("Hold right away when another key is tapped while held"), isOn: Binding(get: { a.permissiveHold }, set: { v in set { $0.permissiveHold = v } }))
                    .help(L("On: rolling D then U still types “du”; holding D and tapping U gives ⌃U. Off: any other key makes it a hold at once."))
                row(L("No tap when released alone after"), a.tapTimeoutMs, defaults.tapTimeoutMs, zero: L("no limit")) { v in set { $0.tapTimeoutMs = v } }
                row(L("Plain key while typing, within"), a.typingIdleMs, defaults.typingIdleMs, zero: L("off")) { v in set { $0.typingIdleMs = v } }
                row(L("One-shot keys are forgotten after"), a.oneShotTimeoutMs, defaults.oneShotTimeoutMs, zero: L("never")) { v in set { $0.oneShotTimeoutMs = v } }
                Toggle(L("Write each tap/hold decision to the log"), isOn: Binding(get: { a.logDecisions }, set: { v in set { $0.logDecisions = v } }))
                    .help(L("To tune the timings: Window › Log shows why each key was a tap or a hold."))
            }
            Section(L("Keys together and sequences")) {
                row(L("Keys count as together within"), a.simultaneousMs, defaults.simultaneousMs) { v in set { $0.simultaneousMs = v } }
                row(L("Next key of a sequence within"), a.sequenceTimeoutMs, defaults.sequenceTimeoutMs, zero: L("no limit")) { v in set { $0.sequenceTimeoutMs = v } }
                Toggle(L("Show the possible next keys while a sequence is under way"), isOn: Binding(get: { a.sequenceHints }, set: { v in set { $0.sequenceHints = v } }))
            }
            Section(L("Caps word")) {
                row(L("Ends by itself after"), a.capsWordTimeoutMs, defaults.capsWordTimeoutMs, zero: L("never")) { v in set { $0.capsWordTimeoutMs = v } }
                CodeListField(title: L("Also shifted"), codes: a.capsWordShifted) { v in set { $0.capsWordShifted = v } }
                CodeListField(title: L("Don't end it"), codes: a.capsWordContinue) { v in set { $0.capsWordContinue = v } }
            }
            Section(L("State window")) {
                Toggle(L("Show modes, one-shot modifiers and caps word in a corner while on"), isOn: Binding(get: { a.statePanel }, set: { v in set { $0.statePanel = v } }))
                Picker(L("Corner"), selection: Binding(get: { a.statePanelPosition }, set: { v in set { $0.statePanelPosition = v } })) {
                    ForEach(HotkeyCore.Settings.HUDPosition.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }
                Stepper(String(format: L("Text size %d"), a.statePanelFontSize), value: Binding(get: { a.statePanelFontSize }, set: { v in set { $0.statePanelFontSize = v } }), in: 9...28)
                Toggle(L("Mode notices appear next to the pointer"), isOn: Binding(get: { a.modeHUDAtPointer }, set: { v in set { $0.modeHUDAtPointer = v } }))
            }
            Section(L("Typing help")) {
                row(L("Ignore a second press of the same key within"), a.chatterMs, defaults.chatterMs, zero: L("off")) { v in set { $0.chatterMs = v } }
                Hint(L("For keyboards that type double letters (key chatter). Start with 40 ms."))
                ForEach(Array(a.chatterKeys.enumerated()), id: \.offset) { i, k in
                    HStack {
                        KeyIDField(label: L("Different time for"), key: .code(k.key)) { nk in set { if let c = nk.code, i < $0.chatterKeys.count { $0.chatterKeys[i].key = c } } }
                        MsField(label: "", value: k.ms, zeroMeans: "0") { v in set { if i < $0.chatterKeys.count { $0.chatterKeys[i].ms = v } } }
                        Button { set { if i < $0.chatterKeys.count { $0.chatterKeys.remove(at: i) } } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                    }
                }
                Button(L("Add a Key with Its Own Time")) { set { $0.chatterKeys.append(KeyTime(0, 60)) } }
                row(L("Keys count only once held for (Slow Keys)"), a.slowKeysMs, defaults.slowKeysMs, zero: L("off")) { v in set { $0.slowKeysMs = v } }
                Toggle(L("Click when a key is accepted"), isOn: Binding(get: { a.slowKeysSound }, set: { v in set { $0.slowKeysSound = v } }))
                row(L("Modifiers pressed one after another still count within"), a.sequentialModifiersMs, defaults.sequentialModifiersMs, zero: L("off")) { v in set { $0.sequentialModifiersMs = v } }
                Hint(L("For people who use macOS Sticky Keys: ⌃ then ⇧ then K still runs a ⌃⇧K hotkey."))
                Button(L("Open macOS Sticky Keys and Slow Keys Settings…")) { System.open(.accessibilityKeyboard) }
            }
        }
        .formStyle(.grouped)
    }

    private func row(_ label: String, _ v: Int, _ d: Int, zero: String? = nil, _ set: @escaping (Int) -> Void) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField("", value: Binding(get: { v }, set: { set(max(0, min($0, 60_000))) }), format: .number).frame(width: 70).textFieldStyle(.roundedBorder)
            Text(L("ms")).foregroundStyle(.secondary)
            Text(d == 0 ? String(format: L("(Default: %@)"), zero ?? "0") : String(format: L("(Default: %d)"), d)).font(.caption).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
        }
    }
}

struct CodeListField: View {
    let title: String
    let codes: [UInt16]
    let set: ([UInt16]) -> Void
    var body: some View {
        LabeledContent(title) {
            HStack {
                Text(codes.map { KeyCodes.glyph($0) }.joined(separator: " ")).foregroundStyle(.secondary).lineLimit(2)
                Menu(L("Edit")) {
                    ForEach(KeyCodes.allCodes.filter { KeyCodes.isTypingKey(.code($0)) || $0 == KeyCodes.delete || $0 == 117 }, id: \.self) { c in
                        Toggle(KeyCodes.name(c), isOn: Binding(get: { codes.contains(c) }, set: { v in set(v ? codes + [c] : codes.filter { $0 != c }) }))
                    }
                }
                .fixedSize()
            }
        }
    }
}

// MARK: - Test and Check (H-A9.47)

struct TestSheet: View {
    let model: AppModel
    @State private var input = "0 caps down\n+60 j down\n+40 j up\n+30 caps up"
    @State private var lines: [String] = []
    @State private var errors: [String] = []
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Test and Check")).font(.headline)
            GroupBox(L("Setup check")) {
                VStack(alignment: .leading, spacing: 3) {
                    if model.setupProblems.isEmpty {
                        Label(L("No problems found."), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                    ForEach(model.setupProblems, id: \.self) { p in Label(p, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(4)
            }
            GroupBox(L("Try key presses without pressing them")) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("One line per press: time in ms (+ = after the previous line), the key, down or up. Shows what the app would send or run."))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .top) {
                        TextEditor(text: $input).font(.system(.body, design: .monospaced)).frame(width: 200, height: 200)
                        ScrollView {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(errors, id: \.self) { Text($0).foregroundStyle(.red).font(.caption) }
                                ForEach(Array(lines.enumerated()), id: \.offset) { _, l in Text(l).font(.system(.caption, design: .monospaced)).textSelection(.enabled) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: 200)
                    }
                    Button(L("Run")) { run() }.keyboardShortcut(.return, modifiers: .command)
                }
                .padding(4)
            }
            HStack { Spacer(); Button(L("Done")) { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(16)
        .frame(width: 640)
        .onAppear { run() }
    }

    private func run() {
        let (steps, errs) = KeySimulator.parse(input)
        errors = errs
        let s = model.doc.settings
        let timing = Timing.from(s, doubleClick: System.doubleClickInterval, keyRepeatDelay: System.keyRepeatDelay, keyRepeatInterval: System.keyRepeatInterval)
        lines = KeySimulator.run(model.doc, timing: timing, steps: steps, characterKey: { KeyLayout.code(for: $0) })
    }
}
