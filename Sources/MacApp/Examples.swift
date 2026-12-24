import AppKit
import HotkeyCore
import SwiftUI

/// The example library: browse by category, insert on or switched off (H-A10.27).
struct ExamplesView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            List {
                ForEach(Examples.categories, id: \.self) { cat in
                    Section(L(cat)) {
                        ForEach(Examples.all.filter { $0.category == cat }) { e in
                            HStack(alignment: .top) {
                                Toggle("", isOn: Binding(get: { picked.contains(e.id) }, set: { on in if on { picked.insert(e.id) } else { picked.remove(e.id) } }))
                                    .labelsHidden().toggleStyle(.checkbox)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack { Text(L(e.name)); if let t = e.trigger { KeyCap(t.display) } }
                                    Text(L(e.about)).font(.caption).foregroundStyle(.secondary)
                                    if let t = e.trigger, !Conflicts.own(t, in: model.doc, excluding: nil).isEmpty {
                                        Text(L("Its shortcut is already used by one of your hotkeys.")).font(.caption).foregroundStyle(.orange)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Divider()
            HStack {
                Button(L("Select Starter Set")) { picked = Set(Examples.starters.map(\.id)) }
                Spacer()
                Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Insert Switched Off")) { insert(enabled: false) }.disabled(picked.isEmpty)
                Button(L("Insert")) { insert(enabled: true) }.disabled(picked.isEmpty).keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(minWidth: 520, idealWidth: 560, minHeight: 420, idealHeight: 560)
    }

    private func insert(enabled: Bool) {
        ExampleInserter.insert(Examples.all.filter { picked.contains($0.id) }, into: model, enabled: enabled)
        dismiss()
    }
}

enum ExampleInserter {
    /// Inserts into an "Examples" group; examples whose shortcut clashes arrive switched off.
    static func insert(_ list: [Examples.Example], into model: AppModel, enabled: Bool) {
        var gid = model.doc.groups.first { $0.name == L("Examples") }?.id
        if gid == nil {
            var g = Group(name: L("Examples")); g.icon = "star"
            model.change { $0.groups.append(g) }
            gid = g.id
        }
        var n = 0
        for e in list {
            var it = e.item(group: gid!, enabled: enabled)
            it.name = L(it.name); it.notes = L(it.notes)
            if let t = e.trigger, !Conflicts.own(t, in: model.doc, excluding: nil).isEmpty { it.enabled = false }
            model.change { $0.items.append(it) }
            n += 1
        }
        model.selectedGroup = gid
        model.add(.info, String(format: L("Inserted %d example hotkeys."), n))
    }
}

/// New hotkey in two steps: what it does, then its shortcut and name (H-A10.10).
struct NewHotkeyWizard: View {
    let model: AppModel
    let controller: AppController
    @Environment(\.dismiss) private var dismiss
    @State private var action: Action?
    @State private var combo: Combo?
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let action {
                Text(L("New Hotkey")).font(.title2.bold())
                Form {
                    LabeledContent(L("Does")) { Text(action.summary) }
                    ActionFields(model: model, action: action) { self.action = $0 }
                    LabeledContent(L("Shortcut")) {
                        RecorderField(display: combo?.display ?? "", keepSides: false, hyper: model.doc.settings.hyper, allowModifierOnly: false, host: controller.host) { r in
                            if case .combo(let c) = r { combo = c }
                        }
                        .frame(width: 180, height: 24)
                    }
                    if let c = combo, let w = Conflicts.validate(c) { Text(L(w)).font(.caption).foregroundStyle(.red) }
                    TextField(L("Name"), text: $name, prompt: Text(action.summary))
                }
                .formStyle(.grouped)
                HStack {
                    Button(L("Back")) { self.action = nil }
                    Spacer()
                    Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(L("Create")) { create() }.keyboardShortcut(.defaultAction).disabled(combo.map { Conflicts.validate($0) != nil } ?? false)
                }
            } else {
                Text(L("What should the hotkey do?")).font(.title2.bold())
                ActionPicker(model: model) { action = $0 }
                    .frame(maxWidth: .infinity)
                HStack { Spacer(); Button(L("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction) }
            }
        }
        .padding(16)
        .frame(width: 460, height: 560)
    }

    private func create() {
        guard let action else { return }
        let id = model.newItem()
        model.updateItem(id) { it in
            it.name = name.isEmpty ? action.summary : name
            it.actions = [ActionStep(action)]
            if let combo { it.triggers = [.hotkey(combo)] }
        }
        dismiss()
    }
}
