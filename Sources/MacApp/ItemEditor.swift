import AppKit
import HotkeyCore
import SwiftUI
import UniformTypeIdentifiers

/// The editor for one hotkey: name, triggers, actions, options, notes.
struct ItemEditor: View {
    @Bindable var model: AppModel
    let controller: AppController
    let id: UUID

    private var item: Item { model.item(id) ?? Item(name: "", group: UUID()) }
    private func edit(_ body: (inout Item) -> Void) { model.updateItem(id, body) }

    var body: some View {
        Form {
            // Locked: nothing can be changed until it's unlocked (H-A10.13).
            if item.options.locked {
                Section {
                    HStack {
                        Image(systemName: "lock.fill")
                        Text(L("This hotkey is locked, so it can't be changed or deleted."))
                        Spacer()
                        Button(L("Unlock")) { edit { $0.options.locked = false } }
                    }
                }
            }
            SwiftUI.Group {
            Section {
                TextField(L("Name"), text: Binding(get: { item.name }, set: { v in edit { $0.name = v } }))
                    .font(.title3)
                Toggle(L("On"), isOn: Binding(get: { item.enabled }, set: { v in edit { $0.enabled = v } }))
                Picker(L("Group"), selection: Binding(get: { item.group }, set: { v in edit { $0.group = v } })) {
                    ForEach(model.doc.groups) { g in Text(g.mode.isMode ? g.name + " " + L("(mode)") : g.name).tag(g.id) }
                }
                // A hotkey in a mode can work in other modes too (H-A1.43).
                if model.doc.group(item.group)?.mode.isMode == true, model.doc.modes.count > 1 {
                    LabeledContent(L("Also works in")) {
                        Menu(item.alsoIn.isEmpty ? L("No other modes") : item.alsoIn.compactMap { model.doc.group($0)?.name }.joined(separator: ", ")) {
                            ForEach(model.doc.modes.filter { $0.id != item.group }) { g in
                                Toggle(g.name, isOn: Binding(get: { item.alsoIn.contains(g.id) }, set: { v in
                                    edit { if v { $0.alsoIn.append(g.id) } else { $0.alsoIn.removeAll { $0 == g.id } } }
                                }))
                            }
                        }
                        .fixedSize()
                    }
                }
            }

            Section {
                ForEach(item.triggers) { t in
                    switch t.kind {
                    case .hotkey, .modifierOnly: TriggerRow(model: model, controller: controller, itemID: id, trigger: t)
                    default: AdvancedTriggerRow(model: model, controller: controller, itemID: id, trigger: t)
                    }
                }
                Menu(L("Add Trigger")) {
                    Button(L("Shortcut")) {
                        // Starts empty and off until a shortcut is recorded.
                        var t = Trigger(.hotkey(Combo(.code(0), [])), fire: .pressed); t.enabled = false
                        edit { $0.triggers.append(t) }
                    }
                    Button(L("Modifier on its own (⌘ tapped, ⇧⇧…)")) {
                        edit { $0.triggers.append(Trigger(.modifierOnly(ModifierTrigger(Mods.bits(.command, .right), .tap)))) }
                    }
                    Divider()
                    Button(L("Key Sequence (⌃A then S, leader keys)…")) {
                        edit { $0.triggers.append(Trigger(.sequence(KeySequence([])))) }
                    }
                    Button(L("Keys Pressed Together")) {
                        edit { $0.triggers.append(Trigger(.simultaneous(KeyChord([.code(38), .code(40)])))) }
                    }
                    Button(L("Hold a Key, Press Another (Space + J)")) {
                        edit { $0.triggers.append(Trigger(.withHeld(HeldCombo(held: [.code(KeyCodes.space)], key: Combo(code: 38))))) }
                    }
                    Button(L("Typed Text")) {
                        edit { $0.triggers.append(Trigger(.typed(TypedSequence("")))) }
                    }
                    Button(L("Abbreviation (Snippet)")) {
                        edit { $0.triggers.append(Trigger(.abbreviation(Abbreviation("")))) }
                    }
                    Button(L("Mouse Button, Wheel or Gesture")) {
                        edit { $0.triggers.append(Trigger(.mouse(MouseTrigger(2, .click)))) }
                    }
                    Button(L("Pointer at a Corner or Edge")) {
                        edit { $0.triggers.append(Trigger(.screenEdge(EdgeTrigger(.corner(.topLeft))))) }
                    }
                    Menu(L("Trackpad Gesture")) {
                        ForEach(TouchKind.categories, id: \.self) { cat in
                            Section(L(cat)) {
                                ForEach(TouchKind.allCases.filter { $0.category == cat }, id: \.self) { k in
                                    Button(L(k.label)) { edit { $0.triggers.append(Trigger(.touch(TouchTrigger(k.sample)))) } }
                                }
                            }
                        }
                        Section(L("Magic Mouse")) {
                            Button(L("Magic Mouse Swipe")) { edit { $0.triggers.append(Trigger(.touch(TouchTrigger(.swipe(2, .left), device: .magicMouse)))) } }
                            Button(L("Magic Mouse Tap")) { edit { $0.triggers.append(Trigger(.touch(TouchTrigger(.tap(2), device: .magicMouse)))) } }
                        }
                    }
                    Divider()
                    Button(L("When a Condition Changes")) {
                        edit { $0.triggers.append(Trigger(.condition(ConditionWatch()))) }
                    }
                    Button(L("When Something Happens")) {
                        edit { $0.triggers.append(Trigger(.event(.windowDragStarted))) }
                    }
                    Menu(L("When…")) {
                        ForEach(WhenKind.Category.allCases, id: \.self) { cat in
                            Section(L(cat.rawValue)) {
                                ForEach(WhenKind.allCases.filter { $0.category == cat }, id: \.self) { k in
                                    Button(L(k.label)) { edit { $0.triggers.append(Trigger(.when(WhenTrigger(k)))) } }
                                }
                            }
                        }
                    }
                }
                .fixedSize()
            } header: {
                Text(L("Triggers"))
            } footer: {
                Text(L("Click a shortcut field and press the keys. Esc cancels, ⌫ clears.")).font(.caption).foregroundStyle(.secondary)
            }

            ActionsSection(model: model, controller: controller, itemID: id)

            // Where and when it works (M5, H-A4.2, H-A4.36, H-A4.38).
            Section {
                AppScopeEditor(model: model, scope: item.scope) { s in edit { $0.scope = s } }
                if let g = model.doc.group(item.group), !g.scope.isAll {
                    Text(String(format: L("Its group “%@” works %@."), g.name, g.scope.label.lowercased()))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let c = item.condition {
                    ConditionEditor(model: model, controller: controller, condition: c) { n in edit { $0.condition = n } }
                    Button(L("Remove Conditions"), role: .destructive) { edit { $0.condition = nil } }.buttonStyle(.link).font(.caption)
                } else {
                    Button(L("Add Conditions…")) { edit { $0.condition = ConditionSet(.all, [.frontWindow(.title(TextMatch()))]) } }
                }
                Toggle(L("Only keys typed as they are (not keys made by a simple remap)"), isOn: Binding(get: { item.options.originalKeysOnly }, set: { v in edit { $0.options.originalKeysOnly = v } }))
                    .help(L("Needs Input Monitoring to tell a remapped key from the real one"))
            } header: {
                Text(L("Works in"))
            } footer: {
                Text(L("When the app or a condition doesn't match, the keys go to the app as usual. An app's own version of the same keys wins over the one for all apps."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section(L("Options")) {
                Toggle(L("Let the shortcut reach the app too"), isOn: Binding(get: { item.options.passThrough }, set: { v in edit { $0.options.passThrough = v } }))
                Picker(L("Show a notice when it runs"), selection: Binding(get: { item.options.showHUD.map { $0 ? 1 : 2 } ?? 0 },
                                                                         set: { v in edit { $0.options.showHUD = v == 0 ? nil : v == 1 } })) {
                    Text(model.doc.settings.hudForAll ? L("As in Settings (on)") : L("As in Settings (off)")).tag(0)
                    Text(L("Always")).tag(1)
                    Text(L("Never")).tag(2)
                }
                if item.options.showHUD ?? model.doc.settings.hudForAll {
                    TextField(L("Notice text"), text: Binding(get: { item.options.hudTitle }, set: { v in edit { $0.options.hudTitle = v } }),
                              prompt: Text(item.name))
                }
                Picker(L("If modifiers are still held"), selection: Binding(get: { item.options.heldModifiers }, set: { v in edit { $0.options.heldModifiers = v } })) {
                    Text(L("Wait until they're released")).tag(ItemOptions.HeldModifiers.waitForRelease)
                    Text(L("Release them first")).tag(ItemOptions.HeldModifiers.releaseFirst)
                    Text(L("Keep them")).tag(ItemOptions.HeldModifiers.keep)
                }
                Picker(L("If pressed again while running"), selection: Binding(get: { item.options.concurrency }, set: { v in edit { $0.options.concurrency = v } })) {
                    Text(L("Ignore the new press")).tag(ItemOptions.Concurrency.ignore)
                    Text(L("Run again afterwards")).tag(ItemOptions.Concurrency.queue)
                    Text(L("Run at the same time")).tag(ItemOptions.Concurrency.parallel)
                }
                Toggle(L("Each press runs the next action in turn"), isOn: Binding(get: { item.options.cycle }, set: { v in edit { $0.options.cycle = v } }))
                    .help(L("Cycle: the first press runs the first action, the next press the second, and so on. Two actions make an on/off pair."))
                Toggle(L("Also respond to keys sent by other apps"), isOn: Binding(get: { item.options.acceptSynthetic }, set: { v in edit { $0.options.acceptSynthetic = v } }))
                    .help(L("Off by default, so keys typed by other tools (or remote-control apps) don't set it off"))
            }

            // Macro options (M11: H-A1.51, H-A5.9, H-A5.193, H-A5.68).
            Section(L("Macro")) {
                Picker(L("Pass to the actions as {input}"), selection: Binding(get: { item.options.input }, set: { v in edit { $0.options.input = v } })) {
                    ForEach(ItemInput.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }
                if item.options.input == .text {
                    TextField(L("Text, with {var:Name} and tokens"), text: Binding(get: { item.options.inputText }, set: { v in edit { $0.options.inputText = v } }))
                }
                MsField(label: L("Pause between steps"), value: item.options.stepDelayMs, zeroMeans: L("none")) { v in edit { $0.options.stepDelayMs = v } }
                Toggle(L("Run all the steps at once"), isOn: Binding(get: { item.options.concurrentSteps }, set: { v in edit { $0.options.concurrentSteps = v } }))
                TextField(L("Parameter names when run as a subroutine (comma-separated)"), text: Binding(get: { item.options.parameters.joined(separator: ", ") }, set: { v in
                    edit { $0.options.parameters = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
                }), prompt: Text(L("e.g. Name, Count")))
            }

            // How it shows in the cheat sheet, palettes and Run by Name (H-A9.2, H-A9.33).
            Section(L("Cheat sheet and Run by Name")) {
                TextField(L("Label in the cheat sheet"), text: Binding(get: { item.options.cheatLabel }, set: { v in edit { $0.options.cheatLabel = v } }), prompt: Text(item.name))
                Toggle(L("Leave it out of the cheat sheet and palettes"), isOn: Binding(get: { item.options.hideFromCheatSheet }, set: { v in edit { $0.options.hideFromCheatSheet = v } }))
                TextField(L("Short name to type in Run by Name"), text: Binding(get: { item.options.alias }, set: { v in edit { $0.options.alias = v } }), prompt: Text(L("e.g. gh")))
                Toggle(L("Lock it against changes"), isOn: Binding(get: { item.options.locked }, set: { v in edit { $0.options.locked = v } }))
                Picker(L("Icon"), selection: Binding(get: { item.options.icon }, set: { v in edit { $0.options.icon = v } })) {
                    Text(L("None")).tag("")
                    ForEach(["star", "bolt", "keyboard", "terminal", "safari", "doc.text", "folder", "music.note", "paintbrush", "gearshape", "envelope", "camera"], id: \.self) {
                        Label($0, systemImage: $0).labelStyle(.iconOnly).tag($0)
                    }
                }
            }

            Section(L("Notes")) {
                TextField("", text: Binding(get: { item.notes }, set: { v in edit { $0.notes = v } }), axis: .vertical)
                    .lineLimit(2...8)
                    .labelsHidden()
            }

            Section {
                LabeledContent(L("Used"), value: item.useCount == 0 ? L("Never") :
                    String(format: L("%d times, last %@"), item.useCount, (item.lastUsed ?? Date()).formatted(.relative(presentation: .named))))
                LabeledContent(L("Changed"), value: item.modified.formatted(date: .abbreviated, time: .shortened))
                LabeledContent(L("Made"), value: item.created.formatted(date: .abbreviated, time: .shortened))
                // Usage (H-A9.30).
                if item.useCount > 0 { LabeledContent(L("Time saved"), value: UsageStats.duration(Double(item.useCount) * UsageStats.perRun(item))) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            // Running it from other places, and the menu-bar menu (M15, H-A11.55, H-A9.62, H-A10.9).
            Section(L("From elsewhere")) {
                Toggle(L("Show it in the menu-bar menu"), isOn: Binding(get: { item.options.inStatusMenu }, set: { v in edit { $0.options.inStatusMenu = v } }))
                LabeledContent(L("Each run saves")) {
                    HStack(spacing: 4) {
                        TextField("", value: Binding(get: { item.options.secondsSaved == 0 ? nil : item.options.secondsSaved },
                                                     set: { v in edit { $0.options.secondsSaved = max(0, min(v ?? 0, 3600)) } }),
                                  format: .number, prompt: Text(String(format: "%.0f", UsageStats.perRun({ var i = item; i.options.secondsSaved = 0; return i }()))))
                            .frame(width: 60).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
                        Text(L("s")).foregroundStyle(.secondary)
                    }
                }
                Button(L("Run from Elsewhere…")) { controller.windows.showRunElsewhere(item) }
            }
            }
            .disabled(item.options.locked)
        }
        .formStyle(.grouped)
        .onAppear { MenuShortcuts.shared.refresh() }
    }
}

// MARK: - Triggers

struct TriggerRow: View {
    let model: AppModel
    let controller: AppController
    let itemID: UUID
    let trigger: Trigger
    @State private var keepSides = false

    private func edit(_ body: @escaping (inout Trigger) -> Void) {
        model.updateItem(itemID) { it in if let i = it.triggers.firstIndex(where: { $0.id == trigger.id }) { body(&it.triggers[i]) } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                RecorderField(display: display, keepSides: keepSides, hyper: model.doc.settings.hyper, allowModifierOnly: true, host: controller.host) { r in
                    switch r {
                    case .combo(let c):
                        edit { t in
                            if case .modifierOnly = t.kind { t.fire = .pressed }  // keep the fire kind of a shortcut
                            t.kind = .hotkey(c); t.enabled = true
                        }
                    case .modifierOnly(let m):
                        edit { t in
                            if case .modifierOnly(let old) = t.kind { t.kind = .modifierOnly(ModifierTrigger(m.mods, old.kind, holdMs: old.holdMs)) }
                            else { t.kind = .modifierOnly(m); t.fire = .pressed }
                            t.enabled = true
                        }
                    case .cleared:
                        edit { $0.enabled = false; $0.kind = .hotkey(Combo(.code(0), [])) }
                    default: break
                    }
                }
                .frame(minWidth: 150, maxWidth: 220, minHeight: 24)
                if case .hotkey(let c) = trigger.kind {
                    KeyPickerMenu(combo: c) { nc in edit { $0.kind = .hotkey(nc); $0.enabled = true } }
                }
                firePicker
                Spacer()
                Toggle("", isOn: Binding(get: { trigger.enabled }, set: { v in edit { $0.enabled = v } })).labelsHidden()
                    .help(L("Trigger on or off"))
                Button { model.updateItem(itemID) { $0.triggers.removeAll { $0.id == trigger.id } } } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless).help(L("Remove this trigger"))
            }
            fireDetails
            // Side by side when they fit, one under another when the editor is narrow, so no label is cut off.
            ViewThatFits(in: .horizontal) {
                HStack { optionToggles }
                VStack(alignment: .leading, spacing: 4) { optionToggles }
            }
            ForEach(warnings, id: \.self) { w in
                Label(w.text, systemImage: w.error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(w.error ? .red : .orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // One click takes the shortcut away from the other hotkey (H-A1.54).
            if trigger.enabled {
                ForEach(Conflicts.own(trigger, in: model.doc, excluding: itemID).prefix(3)) { o in
                    Button(String(format: L("Take It from “%@”"), o.name)) { TriggerTools.unassign(trigger.kind, from: o.id, model: model) }
                        .buttonStyle(.link).font(.caption)
                }
            }
        }
        .onAppear { keepSides = sided }
    }

    private var display: String {
        switch trigger.kind {
        case .hotkey(let c): return trigger.enabled || c.key != .code(0) || !c.mods.isEmpty ? c.display : ""
        case .modifierOnly(let m): return m.mods.glyphs(sided: Combo(.code(0), m.mods).sided, hyper: true)
        default: return trigger.display
        }
    }

    private var sided: Bool {
        switch trigger.kind {
        case .hotkey(let c): return c.sided
        case .modifierOnly(let m): return Combo(.code(0), m.mods).sided
        default: return false
        }
    }

    private func setSided(_ on: Bool) {
        keepSides = on
        guard !on else { return }
        edit { t in
            switch t.kind {
            case .hotkey(var c): c.mods = c.mods.eitherSides; t.kind = .hotkey(c)
            case .modifierOnly(var m): m.mods = m.mods.eitherSides; t.kind = .modifierOnly(m)
            default: break
            }
        }
    }

    // MARK: Fire kind

    @ViewBuilder private var firePicker: some View {
        switch trigger.kind {
        case .hotkey:
            Picker("", selection: Binding(get: { FireKind(trigger.fire) }, set: { k in edit { $0.fire = k.fire(from: $0.fire) } })) {
                ForEach(FireKind.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .labelsHidden().fixedSize()
        case .modifierOnly(let m):
            Picker("", selection: Binding(get: { m.kind }, set: { k in edit { t in if case .modifierOnly(var mm) = t.kind { mm.kind = k; t.kind = .modifierOnly(mm) } } })) {
                Text(L("Tapped")).tag(ModifierTrigger.Kind.tap)
                Text(L("Tapped twice")).tag(ModifierTrigger.Kind.doubleTap)
                Text(L("Held")).tag(ModifierTrigger.Kind.hold)
                Text(L("Pressed")).tag(ModifierTrigger.Kind.pressed)
                Text(L("Released")).tag(ModifierTrigger.Kind.released)
            }
            .labelsHidden().fixedSize()
        default: EmptyView()
        }
    }

    @ViewBuilder private var optionToggles: some View {
        Toggle(L("Left and right keys differ"), isOn: Binding(get: { sided }, set: { v in setSided(v) }))
            .toggleStyle(.checkbox).font(.caption)
            .help(L("On: Right ⌘ and Left ⌘ count as different keys. Turn on, then record again."))
        if case .hotkey(let c) = trigger.kind, c.mods.kinds.count > 0 {
            Toggle(L("Extra modifiers allowed"), isOn: Binding(get: { c.loose }, set: { v in edit { t in if case .hotkey(var cc) = t.kind { cc.loose = v; t.kind = .hotkey(cc) } } }))
                .toggleStyle(.checkbox).font(.caption)
                .help(L("On: ⌘K also fires while ⇧ or ⌥ is held"))
        }
        // Follow the character, not the key position, when the layout changes (H-A1.15, H-A2.48).
        if case .hotkey(let c) = trigger.kind, let code = c.key.code, let ch = KeyLayout.character(code), ch.count == 1,
           ch.rangeOfCharacter(from: .letters.union(.decimalDigits).union(.punctuationCharacters).union(.symbols)) != nil {
            Toggle(String(format: L("Follow “%@” in other layouts"), c.character ?? ch), isOn: Binding(get: { c.character != nil }, set: { v in
                edit { t in if case .hotkey(var cc) = t.kind { cc.character = v ? ch : nil; t.kind = .hotkey(cc) } }
            }))
            .toggleStyle(.checkbox).font(.caption)
            .help(L("On: the hotkey follows the character when you switch keyboard layout (for example Z on a German keyboard). Off: it stays on the same physical key."))
        }
    }

    @ViewBuilder private var fireDetails: some View {
        switch (trigger.kind, trigger.fire) {
        case (.hotkey, .repeating(let d, let i)):
            HStack {
                MsField(label: L("Start after"), value: d, zeroMeans: L("system")) { v in edit { $0.fire = .repeating(delayMs: v, intervalMs: i) } }
                MsField(label: L("then every"), value: i, zeroMeans: L("system")) { v in edit { $0.fire = .repeating(delayMs: d, intervalMs: v) } }
            }
        case (.hotkey, .longPress(let ms, let onRelease)):
            HStack {
                MsField(label: L("Hold for"), value: ms, zeroMeans: String(format: L("%d ms"), model.doc.settings.longPressMs)) { v in edit { $0.fire = .longPress(ms: v, onRelease: onRelease) } }
                Toggle(L("Fire on release"), isOn: Binding(get: { onRelease }, set: { v in edit { $0.fire = .longPress(ms: ms, onRelease: v) } })).toggleStyle(.checkbox)
            }
        case (.hotkey, .tapped(let n, let only)):
            HStack {
                Stepper(String(format: L("%d taps"), n), value: Binding(get: { n }, set: { v in edit { $0.fire = .tapped(count: v, only: only) } }), in: 1...5).fixedSize()
                Toggle(L("Only if no more taps follow"), isOn: Binding(get: { only }, set: { v in edit { $0.fire = .tapped(count: n, only: v) } })).toggleStyle(.checkbox)
                    .help(L("Waits a moment after the last tap so a longer tap series can win; adds a short delay"))
                // Its own tap time, instead of the one in Settings (H-A1.26).
                MsField(label: L("Tap within"), value: trigger.tapMs, zeroMeans: L("Settings")) { v in edit { $0.tapMs = v } }
            }
        case (.modifierOnly(let m), _) where m.kind == .hold:
            MsField(label: L("Hold for"), value: m.holdMs, zeroMeans: String(format: L("%d ms"), model.doc.settings.modifierHoldMs)) { v in
                edit { t in if case .modifierOnly(var mm) = t.kind { mm.holdMs = v; t.kind = .modifierOnly(mm) } }
            }
        default: EmptyView()
        }
    }

    // MARK: Warnings (H-A1.5, H-A1.54, H-A9.52–H-A9.54)

    struct Warning: Hashable { let text: String; let error: Bool }

    private var warnings: [Warning] {
        guard trigger.enabled else { return [] }
        var out: [Warning] = []
        if case .hotkey(let c) = trigger.kind {
            if let v = Conflicts.validate(c) { out.append(Warning(text: L(v), error: true)) }
            else if let s = SystemShortcuts.clash(c) {
                out.append(Warning(text: String(format: L("macOS uses %@ for %@. Your hotkey wins while Grabwell Hotkeys runs, unless the system shortcut is turned off in Keyboard settings."), c.display, s.name), error: false))
            }
            let menus = MenuShortcuts.shared.clashes(c)
            if let first = menus.first, let app = MenuShortcuts.shared.appName {
                out.append(Warning(text: String(format: L("In %@ this is %@; your hotkey replaces it there."), app, first.title), error: false))
            }
        }
        let others = Conflicts.own(trigger, in: model.doc, excluding: itemID)
        if !others.isEmpty {
            let names = others.prefix(3).map { "“\($0.name)”" }.joined(separator: ", ")
            out.append(Warning(text: model.doc.settings.runAllDuplicates
                               ? String(format: L("Also used by %@; all of them run."), names)
                               : String(format: L("Also used by %@; you'll be asked which one to run."), names), error: false))
        }
        return out
    }
}


enum FireKind: CaseIterable, Hashable {
    case pressed, released, repeating, longPress, tapped, doubleTapped
    init(_ f: Fire) {
        switch f {
        case .pressed: self = .pressed
        case .released: self = .released
        case .repeating: self = .repeating
        case .longPress: self = .longPress
        case .tapped(let n, _): self = n == 2 ? .doubleTapped : .tapped
        }
    }
    var label: String {
        switch self {
        case .pressed: return L("When pressed")
        case .released: return L("When released")
        case .repeating: return L("Repeats while held")
        case .longPress: return L("Long press")
        case .tapped: return L("Tapped")
        case .doubleTapped: return L("Tapped twice")
        }
    }
    func fire(from old: Fire) -> Fire {
        switch self {
        case .pressed: return .pressed
        case .released: return .released
        case .repeating: if case .repeating = old { return old }; return .repeating(delayMs: 0, intervalMs: 0)
        case .longPress: if case .longPress = old { return old }; return .longPress(ms: 0, onRelease: false)
        case .tapped: if case .tapped(let n, let o) = old, n != 2 { return .tapped(count: n, only: o) }; return .tapped(count: 1, only: false)
        case .doubleTapped: return .tapped(count: 2, only: false)
        }
    }
}

/// A milliseconds field where 0 means a default named in the placeholder.
struct MsField: View {
    let label: String
    let value: Int
    let zeroMeans: String
    let set: (Int) -> Void
    var body: some View {
        HStack(spacing: 4) {
            Text(label).font(.caption)
            TextField("", value: Binding(get: { value == 0 ? nil : value }, set: { set(max(0, min($0 ?? 0, 60_000))) }), format: .number,
                      prompt: Text(zeroMeans))
                .frame(width: 70).textFieldStyle(.roundedBorder)
            Text(L("ms")).font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Recorder field

/// A shortcut field: click, press keys. While it listens, hotkeys don't fire, so existing shortcuts can be
/// recorded too (H-A1.1–H-A1.4).
struct RecorderField: NSViewRepresentable {
    let display: String
    let keepSides: Bool
    let hyper: HyperSettings
    let allowModifierOnly: Bool
    let host: EngineHost?
    let onResult: (RecorderLogic.Result) -> Void

    func makeNSView(context: Context) -> RecorderView {
        let v = RecorderView()
        v.onResult = onResult
        return v
    }

    func updateNSView(_ v: RecorderView, context: Context) {
        v.display = display
        v.logic.keepSides = keepSides
        v.logic.hyper = hyper
        v.logic.allowModifierOnly = allowModifierOnly
        v.host = host
        v.onResult = onResult
        v.needsDisplay = true
    }
}

final class RecorderView: NSView {
    var display = ""
    var logic = RecorderLogic()
    var onResult: ((RecorderLogic.Result) -> Void)?
    weak var host: EngineHost?
    private var listening = false { didSet { needsDisplay = true; host?.engine.recording = listening; if !listening { preview = [] } } }
    private var preview: Mods = []
    private var mediaMonitor: Any?
    private var clickPending = false
    var isListening: Bool { listening }

    override var acceptsFirstResponder: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 160, height: 24) }

    override func mouseDown(with event: NSEvent) {
        if listening { window?.makeFirstResponder(nil) }
        else { clickPending = true; window?.makeFirstResponder(self); clickPending = false }
    }
    override func becomeFirstResponder() -> Bool {
        // Only a click or Tab starts listening. A window that opens hands its first focus to the first view that
        // accepts it, which silently started a recorder, and the click meant to start it then stopped it.
        let e = NSApp.currentEvent
        let byTab = e?.type == .keyDown && e?.keyCode == 48
        guard clickPending || byTab else { return false }
        listening = true; logic.reset()
        // Media keys don't arrive as key presses: watch them separately while listening.
        mediaMonitor = NSEvent.addLocalMonitorForEvents(matching: .systemDefined) { [weak self] e in
            guard let self, e.subtype.rawValue == 8 else { return e }
            let code = (e.data1 & 0xFFFF_0000) >> 16, state = (e.data1 & 0xFF00) >> 8
            if state == 0xA, let m = MediaKey(rawValue: code) {
                self.finish(self.logic.keyDown(.media(m), flags: UInt64(e.modifierFlags.rawValue)))
                return nil
            }
            return e
        }
        return true
    }
    override func resignFirstResponder() -> Bool {
        listening = false
        if let m = mediaMonitor { NSEvent.removeMonitor(m); mediaMonitor = nil }
        return true
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, listening { listening = false }
        super.viewWillMove(toWindow: newWindow)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard listening, event.type == .keyDown else { return false }
        keyDown(with: event); return true
    }
    override func keyDown(with event: NSEvent) {
        guard listening else { return super.keyDown(with: event) }
        if event.isARepeat { return }
        finish(logic.keyDown(.code(event.keyCode), flags: UInt64(event.modifierFlags.rawValue)))
    }
    override func keyUp(with event: NSEvent) {
        guard listening else { return }
        if let r = logic.keyUp(.code(event.keyCode), flags: UInt64(event.modifierFlags.rawValue)) { finish(r) }
    }
    override func flagsChanged(with event: NSEvent) {
        guard listening else { return }
        finish(logic.flagsChanged(UInt64(event.modifierFlags.rawValue)))
    }

    private func finish(_ r: RecorderLogic.Result) {
        if case .preview(let m) = r { preview = m; needsDisplay = true; return }
        onResult?(r)
        window?.makeFirstResponder(nil)
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
        (listening ? NSColor.controlAccentColor.withAlphaComponent(0.12) : NSColor.controlBackgroundColor).setFill()
        path.fill()
        (listening ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        path.lineWidth = listening ? 2 : 1
        path.stroke()
        let text: String
        let color: NSColor
        if listening {
            text = preview.isEmpty ? L("Press keys…") : preview.glyphs()
            color = .secondaryLabelColor
        } else if display.isEmpty {
            text = L("Click to record"); color = .tertiaryLabelColor
        } else {
            text = display; color = .labelColor
        }
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: color]
        let s = NSAttributedString(string: text, attributes: attrs)
        let size = s.size()
        s.draw(at: NSPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2))
    }
}

enum TriggerTools {
    /// Turns off the other hotkey's triggers that use the same keys, and says so.
    static func unassign(_ kind: TriggerKind, from id: UUID, model: AppModel) {
        guard let other = model.item(id) else { return }
        guard !other.options.locked else { return model.add(.info, String(format: L("“%@” is locked, so it wasn't changed."), other.name)) }
        model.updateItem(id) { it in for i in it.triggers.indices where it.triggers[i].kind == kind { it.triggers[i].enabled = false } }
        model.add(.info, String(format: L("Turned off the same shortcut in “%@”."), other.name))
    }
}

