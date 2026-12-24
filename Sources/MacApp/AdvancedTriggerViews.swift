import AppKit
import HotkeyCore
import SwiftUI

/// Editor rows for the M4 triggers: key sequences, keys pressed together, hold-a-key combos and typed text.
struct AdvancedTriggerRow: View {
    let model: AppModel
    let controller: AppController
    let itemID: UUID
    let trigger: Trigger
    @State private var recording = false

    private func edit(_ body: @escaping (inout Trigger) -> Void) {
        model.updateItem(itemID) { it in if let i = it.triggers.firstIndex(where: { $0.id == trigger.id }) { body(&it.triggers[i]) } }
    }
    private func editKind(_ body: @escaping (inout TriggerKind) -> Void) { edit { body(&$0.kind) } }

    private var icon: String {
        switch trigger.kind {
        case .sequence: return "arrow.right.to.line"
        case .simultaneous: return "rectangle.2.swap"
        case .withHeld: return "hand.point.down"
        case .typed: return "character.cursor.ibeam"
        case .condition: return "checklist"
        case .event: return "bolt.horizontal"
        case .abbreviation: return "text.insert"
        case .mouse: return "computermouse"
        case .screenEdge: return "rectangle.inset.topright.filled"
        case .when: return "bolt.badge.clock"
        case .touch: return "hand.point.up.left"
        default: return "keyboard"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(L(trigger.kind.kindLabel), systemImage: icon).font(.callout.weight(.medium))
                Text(trigger.display).font(.callout.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Toggle("", isOn: Binding(get: { trigger.enabled }, set: { v in edit { $0.enabled = v } })).labelsHidden()
                    .help(L("Trigger on or off"))
                Button { model.updateItem(itemID) { $0.triggers.removeAll { $0.id == trigger.id } } } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless).help(L("Remove this trigger"))
            }
            fields
            ForEach(warnings, id: \.self) { w in
                Label(w, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(isPresented: $recording) {
            if case .sequence(let q) = trigger.kind {
                SequenceRecorderSheet(model: model, controller: controller, sequence: q) { nq in editKind { $0 = .sequence(nq) } }
            }
        }
        .onAppear {
            if case .sequence(let q) = trigger.kind, q.steps.isEmpty { recording = true }
        }
    }

    @ViewBuilder private var fields: some View {
        switch trigger.kind {
        case .sequence(let q):
            HStack {
                Button(q.steps.isEmpty ? L("Record Key Sequence…") : L("Edit Key Sequence…")) { recording = true }
                Picker("", selection: Binding(get: { q.input }, set: { v in editKind { if case .sequence(var x) = $0 { x.input = v; $0 = .sequence(x) } } })) {
                    ForEach(SequenceInput.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }
                .labelsHidden().fixedSize()
                .help(L("What happens to the keys typed while the sequence is under way"))
            }
            HStack {
                Toggle(L("Later keys in any order"), isOn: Binding(get: { q.anyOrder }, set: { v in editKind { if case .sequence(var x) = $0 { x.anyOrder = v; $0 = .sequence(x) } } }))
                    .toggleStyle(.checkbox).font(.caption)
                MsField(label: L("Next key within"), value: q.timeoutMs, zeroMeans: String(format: L("%d ms"), model.doc.settings.advanced.sequenceTimeoutMs)) { v in
                    editKind { if case .sequence(var x) = $0 { x.timeoutMs = v; $0 = .sequence(x) } }
                }
            }
            Hint(q.isLeader ? L("Starts with a plain key (a leader): if nothing matches, that key is typed as usual.")
                            : L("If the next key doesn't match, the first shortcut reaches the app as usual."))
        case .simultaneous(let c):
            ForEach(Array(c.keys.enumerated()), id: \.offset) { i, k in
                HStack {
                    KeyIDField(label: String(format: L("Key %d"), i + 1), key: k) { nk in
                        editKind { if case .simultaneous(var x) = $0, i < x.keys.count { x.keys[i] = nk; $0 = .simultaneous(x) } }
                    }
                    if c.keys.count > 2 {
                        Button { editKind { if case .simultaneous(var x) = $0, i < x.keys.count { x.keys.remove(at: i); $0 = .simultaneous(x) } } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
            }
            HStack {
                Button(L("Add Key")) {
                    editKind { if case .simultaneous(var x) = $0 { x.keys.append(.code(KeyCodes.allCodes.first { !x.keys.contains(.code($0)) } ?? 0)); $0 = .simultaneous(x) } }
                }
                Picker("", selection: Binding(get: { c.order }, set: { v in editKind { if case .simultaneous(var x) = $0 { x.order = v; $0 = .simultaneous(x) } } })) {
                    ForEach(ChordOrder.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }
                .labelsHidden().fixedSize()
                MsField(label: L("Within"), value: c.thresholdMs, zeroMeans: String(format: L("%d ms"), model.doc.settings.advanced.simultaneousMs)) { v in
                    editKind { if case .simultaneous(var x) = $0 { x.thresholdMs = v; $0 = .simultaneous(x) } }
                }
            }
            Toggle(L("Run when all the keys are released"), isOn: Binding(get: { c.onRelease }, set: { v in editKind { if case .simultaneous(var x) = $0 { x.onRelease = v; $0 = .simultaneous(x) } } }))
                .toggleStyle(.checkbox).font(.caption)
            Hint(L("Keys pressed on their own still type: they wait the few milliseconds it takes to tell."))
        case .withHeld(let h):
            ForEach(Array(h.held.enumerated()), id: \.offset) { i, k in
                HStack {
                    KeyIDField(label: i == 0 ? L("Hold") : L("and hold"), key: k) { nk in
                        editKind { if case .withHeld(var x) = $0, i < x.held.count { x.held[i] = nk; $0 = .withHeld(x) } }
                    }
                    if h.held.count > 1 {
                        Button { editKind { if case .withHeld(var x) = $0, i < x.held.count { x.held.remove(at: i); $0 = .withHeld(x) } } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
            }
            if h.held.count < 2 {
                Button(L("Add a Second Held Key")) { editKind { if case .withHeld(var x) = $0 { x.held.append(.code(KeyCodes.capsRuleCode)); $0 = .withHeld(x) } } }
            }
            HStack {
                Text(L("then press"))
                Spacer()
                RecorderField(display: h.key.display, keepSides: false, hyper: model.doc.settings.hyper, allowModifierOnly: false, host: controller.host) { r in
                    if case .combo(let c) = r { editKind { if case .withHeld(var x) = $0 { x.key = c; $0 = .withHeld(x) } } }
                }
                .frame(width: 150, height: 24)
            }
            Hint(L("Pressed on its own, a held key does its usual job when released. Works with ⌃ or ⌥ also held."))
        case .typed(let ty):
            TextField(L("Text"), text: Binding(get: { ty.text }, set: { v in editKind { if case .typed(var x) = $0 { x.text = v; $0 = .typed(x) } } }),
                      prompt: Text(L("for example fd or ;sig")))
            HStack {
                Toggle(L("Delete what was typed"), isOn: Binding(get: { ty.deleteTyped }, set: { v in editKind { if case .typed(var x) = $0 { x.deleteTyped = v; $0 = .typed(x) } } }))
                    .toggleStyle(.checkbox).font(.caption)
                Toggle(L("Press ⌘Z afterwards"), isOn: Binding(get: { ty.undo }, set: { v in editKind { if case .typed(var x) = $0 { x.undo = v; $0 = .typed(x) } } }))
                    .toggleStyle(.checkbox).font(.caption)
            }
            HStack {
                MsField(label: L("Longest pause between keys"), value: ty.maxGapMs, zeroMeans: String(format: L("%d ms"), model.doc.settings.advanced.sequenceTimeoutMs)) { v in
                    editKind { if case .typed(var x) = $0 { x.maxGapMs = v; $0 = .typed(x) } }
                }
                MsField(label: L("Pause before"), value: ty.pauseBeforeMs, zeroMeans: L("none")) { v in
                    editKind { if case .typed(var x) = $0 { x.pauseBeforeMs = v; $0 = .typed(x) } }
                }
            }
            Hint(L("The keys still reach the app as you type. A pause before the first key keeps it from firing inside a word."))
        case .condition(let w):
            ConditionWatchFields(model: model, controller: controller, watch: w) { nw in editKind { $0 = .condition(nw) } }
        case .abbreviation(let a):
            AbbreviationFields(model: model, abbr: a, groupID: model.item(itemID)?.group) { na in editKind { $0 = .abbreviation(na) } }
            Hint(L("Typing it anywhere runs this hotkey; with an Insert Snippet action, the abbreviation turns into the text."))
        case .mouse(let m):
            MouseTriggerFields(model: model, trigger: m) { nm in editKind { $0 = .mouse(nm) } }
        case .screenEdge(let z):
            EdgeTriggerFields(trigger: z) { nz in editKind { $0 = .screenEdge(nz) } }
        case .when(let w):
            WhenTriggerFields(trigger: w) { nw in editKind { $0 = .when(nw) } }
        case .touch(let g):
            TouchTriggerFields(trigger: g) { ng in editKind { $0 = .touch(ng) } }
        case .event(let e):
            Picker(L("When"), selection: Binding(get: { e }, set: { v in editKind { $0 = .event(v) } })) {
                ForEach(EventTrigger.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }
            if e == .windowDragStarted || e == .windowDragEnded { Hint(L("Any window dragged by its title bar. Needs Accessibility.")) }
        default:
            EmptyView()
        }
    }

    private var warnings: [String] {
        guard trigger.enabled else { return [] }
        var out: [String] = []
        switch trigger.kind {
        case .typed(let ty) where ty.text.count < 2: out.append(L("Use at least two characters, or it fires all the time."))
        case .sequence(let q) where q.steps.count < 2: out.append(L("Record at least two steps."))
        case .mouse(let m):
            if case .gesture(let g) = m.event, g.isEmpty { out.append(L("Draw at least one stroke.")) }
            if m.button == nil, !(m.event.isWheel) { out.append(L("Without a button only the wheel can set it off.")) }
        case .abbreviation:
            if let it = model.item(itemID) { out += SnippetCheck.problems(it, in: model.doc, settings: model.doc.settings.snippets).filter { !$0.contains("no text") }.map { L($0) } }
        default: break
        }
        let others = Conflicts.own(trigger, in: model.doc, excluding: itemID)
        if !others.isEmpty { out.append(String(format: L("Also used by %@."), others.prefix(3).map { "“\($0.name)”" }.joined(separator: ", "))) }
        return out
    }
}

/// A key picker for the engine's key ids (letters, Space, Caps Lock…), built on the remap key picker.
struct KeyIDField: View {
    let label: String
    let key: KeyID
    let set: (KeyID) -> Void
    var body: some View {
        let h: HIDKey = key.code == KeyCodes.capsRuleCode ? .capsLock : (key.code.flatMap { HIDKey(code: $0) } ?? .noKey)
        HIDKeyField(label: label, key: h, target: false) { nk in
            if nk == .capsLock { set(.code(KeyCodes.capsLock)) } else if let k = nk.keyID { set(k) }
        }
    }
}

/// "Record Key Sequence" (H-A1.38): click the field and press each step in turn; remove or clear steps; details.
struct SequenceRecorderSheet: View {
    let model: AppModel
    let controller: AppController
    @State var sequence: KeySequence
    let save: (KeySequence) -> Void
    @State private var selection: Int?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Record Key Sequence")).font(.headline)
            Text(L("Click the field and press the first key or shortcut, then click it again for each next step."))
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                RecorderField(display: L("Type here"), keepSides: false, hyper: model.doc.settings.hyper, allowModifierOnly: false, host: controller.host) { r in
                    if case .combo(let c) = r { sequence.steps.append(c) }
                }
                .frame(width: 200, height: 26)
                Button(L("Add “Any Key”")) { sequence.steps.append(Combo(.code(KeyCodes.anyKey))) }
                    .help(L("A step any key fills; the key pressed is passed to the actions"))
            }
            List(selection: $selection) {
                ForEach(Array(sequence.steps.enumerated()), id: \.offset) { i, s in
                    HStack {
                        Text("\(i + 1).").foregroundStyle(.secondary).monospacedDigit()
                        Text(s.key == .code(KeyCodes.anyKey) ? (s.mods.glyphs() + L("any key")) : s.display).font(.body.monospaced())
                    }
                    .tag(i)
                }
            }
            .frame(minHeight: 140)
            HStack {
                Button(L("Remove Selected")) { if let i = selection, i < sequence.steps.count { sequence.steps.remove(at: i); selection = nil } }
                    .disabled(selection == nil)
                Button(L("Clear Sequence")) { sequence.steps = []; selection = nil }
                    .disabled(sequence.steps.isEmpty)
                Spacer()
            }
            GroupBox(L("Details")) {
                VStack(alignment: .leading) {
                    Toggle(L("Keys after the first may come in any order"), isOn: $sequence.anyOrder)
                    Picker(L("Keys typed meanwhile"), selection: $sequence.input) {
                        ForEach(SequenceInput.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                    }
                    MsField(label: L("Each next key within"), value: sequence.timeoutMs, zeroMeans: String(format: L("%d ms"), model.doc.settings.advanced.sequenceTimeoutMs)) { sequence.timeoutMs = $0 }
                }
                .padding(4)
            }
            HStack {
                Spacer()
                Button(L("Cancel")) { dismiss() }
                Button(L("Done")) { save(sequence); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 440)
        .frame(minHeight: 420)
    }
}
