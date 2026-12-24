import AppKit
import HotkeyCore
import SwiftUI

// MARK: - Action fields (M10)

enum SwitcherTitles {
    static func catalogName(_ a: SwitcherAction) -> String {
        switch a {
        case .show: return "Show a Switcher from Settings"
        case .windows(let f): return f ? "Switch Between the Front App's Windows" : "Window Switcher"
        case .apps: return "App Switcher"
        case .launcher: return "Pick an App to Open"
        case .hints: return "Window Hints"
        }
    }
}

struct SwitcherActionFields: View {
    let model: AppModel
    let action: SwitcherAction
    let set: (SwitcherAction) -> Void

    var body: some View {
        switch action {
        case .show(let id):
            let list = model.doc.settings.switcher.switchers
            Picker(L("Switcher"), selection: Binding(get: { id }, set: { set(.show($0)) })) {
                Text(L("The first one")).tag(UUID?.none)
                ForEach(list) { s in Text(s.name).tag(UUID?.some(s.id)) }
            }.fixedSize()
            if list.isEmpty { Hint(L("Set up switchers in Settings ▸ Switchers; until then a window switcher with the usual settings opens.")) }
            Hint(L("If the hotkey's modifiers are still held, letting go of them switches; otherwise Return switches and Esc closes."))
        case .windows(let f):
            Toggle(L("Only the front app's windows"), isOn: Binding(get: { f }, set: { set(.windows(frontAppOnly: $0)) })).toggleStyle(.checkbox)
            Hint(L("Inside it: Tab or the arrows step, / searches, W closes, M minimises, F goes full screen, Q quits, H hides."))
        case .apps:
            Hint(L("Inside it: Tab or the arrows step, Q quits, H hides, R shows the app in Finder, D switches and hides the others, L opens the launcher, I tells about the app."))
        case .launcher:
            Hint(L("Running apps first, then the apps in your switcher lists and letters, then every installed app as you type."))
        case .hints:
            Hint(L("A letter appears over every window; press it to switch to that window, or Esc to close."))
        }
    }
}

// MARK: - Settings tab

struct SwitcherSettingsTab: View {
    @Bindable var model: AppModel
    let controller: AppController
    @State private var selection: UUID?

    private var s: SwitcherSettings { model.doc.settings.switcher }
    private func set(_ body: @escaping (inout SwitcherSettings) -> Void) { model.change { body(&$0.settings.switcher) } }
    private func b<T>(_ kp: WritableKeyPath<SwitcherSettings, T>) -> Binding<T> {
        Binding(get: { model.doc.settings.switcher[keyPath: kp] }, set: { v in model.change { $0.settings.switcher[keyPath: kp] = v } })
    }

    var body: some View {
        ScrollView {
            Form {
                Section {
                    ForEach(s.switchers) { sw in
                        DisclosureGroup(isExpanded: Binding(get: { selection == sw.id }, set: { selection = $0 ? sw.id : nil })) {
                            SwitcherConfigFields(model: model, controller: controller, id: sw.id)
                        } label: {
                            HStack {
                                Toggle("", isOn: Binding(get: { sw.enabled }, set: { v in update(sw.id) { $0.enabled = v } })).labelsHidden().toggleStyle(.checkbox)
                                Text(sw.name)
                                Text(sw.shortcut).foregroundStyle(.secondary).font(.callout.monospaced())
                                Spacer()
                                Button { set { $0.switchers.removeAll { $0.id == sw.id } } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                            }
                        }
                    }
                    Menu(L("Add a Switcher")) {
                        Button(L("Windows of all apps (⌥Tab)")) { add(SwitcherConfig(name: L("Window switcher"), kind: .windows, mods: .bits(.option, .either), key: .code(48))) }
                        Button(L("Windows of the front app (⌥`)")) { add(SwitcherConfig(name: L("Front app's windows"), kind: .frontAppWindows, mods: .bits(.option, .either), key: .code(50))) }
                        Button(L("Apps (⌃Tab)")) {
                            var c = SwitcherConfig(name: L("App switcher"), kind: .apps, mods: .bits(.control, .either), key: .code(48)); c.style = .icons
                            add(c)
                        }
                    }
                    let clash = s.switchers.filter(\.enabled).first { a in s.switchers.contains { $0.id != a.id && $0.enabled && $0.holdMods == a.holdMods && $0.key == a.key } }
                    if let clash { Label(String(format: L("Two switchers use %@: only the first one opens."), clash.shortcut), systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    if s.switchers.contains(where: { $0.enabled && $0.holdMods == .bits(.command, .either) && $0.key == .code(48) }) {
                        Hint(L("⌘Tab replaces the Mac's own app switcher while Grabwell Hotkeys runs."))
                    }
                } header: { Text(L("Switchers")) } footer: {
                    Text(L("Hold the modifier and press the key to open a switcher and step through it; let go to switch. Give different groups of windows their own shortcuts.")).font(.caption).foregroundStyle(.secondary)
                }

                Section(L("Switch apps by letter")) {
                    Toggle(L("Hold a key and press an app's letter to switch to it"), isOn: b(\.letters.enabled))
                    Picker(L("Key to hold"), selection: b(\.letters.trigger)) { ForEach(LetterTrigger.allCases, id: \.self) { Text($0.label).tag($0) } }
                    Text(String(format: L("Letters come from app names. Press %@ with %@ and a letter to give the front app that letter; an app with your own letter opens even when it isn't running."),
                                s.letters.trigger.label, s.letters.trigger == .rightOption ? L("Right ⇧") : L("Right ⌥")))
                        .font(.caption).foregroundStyle(.secondary)
                    let current = controller.switcher.letters()
                    ForEach(current.keys.sorted(), id: \.self) { l in
                        let b = current[l] ?? ""
                        let custom = s.letters.custom.contains { $0.app.bundleID == b }
                        HStack {
                            Text(String(l).uppercased()).font(.body.monospaced().bold()).frame(width: 24)
                            Text(s.letters.custom.first { $0.app.bundleID == b }?.app.name ?? controller.switcher.runningApps().first { $0.bundleID == b }?.name ?? b)
                            if custom { Text(L("your letter")).font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            if custom { Button { set { $0.letters.custom.removeAll { $0.app.bundleID == b } } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless) }
                        }
                    }
                }

                Section(L("Dock")) {
                    Toggle(L("Show my app shortcuts over Dock icons while a modifier is held"), isOn: b(\.dockBadges))
                    ModsToggles(label: L("Modifier to hold"), mods: s.dockBadgeMods) { m in set { $0.dockBadgeMods = m } }
                    MsField(label: L("After holding for"), value: s.dockBadgeDelayMs, zeroMeans: L("at once")) { v in set { $0.dockBadgeDelayMs = v } }
                }

                Section(L("Tips")) {
                    Toggle(L("Show a tip the first time a switcher is used"), isOn: Binding(get: { !s.tipShown }, set: { v in set { $0.tipShown = !v } }))
                }
            }
            .formStyle(.grouped)
        }
    }

    private func add(_ c: SwitcherConfig) { set { $0.switchers.append(c) }; selection = c.id }
    private func update(_ id: UUID, _ body: @escaping (inout SwitcherConfig) -> Void) {
        set { s in if let i = s.switchers.firstIndex(where: { $0.id == id }) { body(&s.switchers[i]) } }
    }
}

struct SwitcherConfigFields: View {
    @Bindable var model: AppModel
    let controller: AppController
    let id: UUID

    private var cfg: SwitcherConfig? { model.doc.settings.switcher.switchers.first { $0.id == id } }
    private func b<T>(_ kp: WritableKeyPath<SwitcherConfig, T>, _ fallback: T) -> Binding<T> {
        Binding(get: { cfg?[keyPath: kp] ?? fallback }, set: { v in
            model.change { d in if let i = d.settings.switcher.switchers.firstIndex(where: { $0.id == id }) { d.settings.switcher.switchers[i][keyPath: kp] = v } }
        })
    }

    var body: some View {
        if let c = cfg {
            TextField(L("Name"), text: b(\.name, ""))
            LabeledContent(L("Shortcut")) {
                RecorderField(display: c.shortcut, keepSides: false, hyper: model.doc.settings.hyper, allowModifierOnly: false, host: controller.host) { r in
                    if case .combo(let cb) = r { b(\.holdMods, c.holdMods).wrappedValue = cb.mods; b(\.key, c.key).wrappedValue = cb.key }
                }
                .frame(width: 150, height: 24)
            }
            if c.holdMods.subtracting([.capsLock, .fn]).isEmpty { Hint(L("Without a modifier there's nothing to let go of: Return switches.")) }
            Picker(L("Shows"), selection: b(\.kind, .windows)) { ForEach(SwitcherKind.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
            if c.kind != .frontAppWindows {
                Picker(L("Apps"), selection: b(\.filter.apps, .all)) { ForEach(SwitcherFilter.Apps.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
            }
            Picker(L("Screens"), selection: b(\.filter.screens, .all)) { ForEach(SwitcherFilter.Screens.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
            if c.kind != .apps {
                Toggle(L("Only windows on the current Space"), isOn: b(\.filter.currentSpaceOnly, false))
                Toggle(L("Minimised windows"), isOn: b(\.filter.showMinimized, true))
                Toggle(L("Apps with no windows"), isOn: b(\.filter.showWindowless, false))
            }
            Toggle(L("Hidden apps"), isOn: b(\.filter.showHiddenApps, true))
            AppListField(label: L("Never show these apps"), apps: c.filter.excluded) { b(\.filter.excluded, []).wrappedValue = $0 }
            Picker(L("Order"), selection: b(\.order, .recent)) { ForEach(SwitcherOrder.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
            if c.kind != .apps { Toggle(L("Keep each app's windows together"), isOn: b(\.groupByApp, false)) }
            Picker(L("Look"), selection: b(\.style, .icons)) { ForEach(SwitcherStyle.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
            if c.style == .thumbnails && !System.selfTest && !CGPreflightScreenCaptureAccess() {
                HStack {
                    Hint(L("Window pictures need Screen Recording access; until then tiles show app icons."))
                    Button(L("Allow…")) { _ = CGRequestScreenCaptureAccess() }
                }
            }
            if c.style != .titles {
                Picker(L("Size"), selection: b(\.size, .auto)) { ForEach(SwitcherSize.allCases, id: \.self) { Text(L($0.label)).tag($0) } }.pickerStyle(.segmented)
            }
            Picker(L("Title shows"), selection: b(\.titleShows, .both)) { ForEach(SwitcherTitle.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
            Picker(L("Appearance"), selection: b(\.appearance, .system)) {
                Text(L("System")).tag(HotkeyCore.Settings.Appearance.system)
                Text(L("Light")).tag(HotkeyCore.Settings.Appearance.light)
                Text(L("Dark")).tag(HotkeyCore.Settings.Appearance.dark)
            }
            if c.kind != .apps { Toggle(L("Large preview of the selected window"), isOn: b(\.preview, false)) }
            MsField(label: L("Wait before showing (quick presses switch without it)"), value: c.showDelayMs, zeroMeans: L("at once")) { b(\.showDelayMs, 150).wrappedValue = $0 }
            Toggle(L("Switch when the modifier is let go"), isOn: b(\.focusOnRelease, true))
            Picker(L("Pointer follows the switch"), selection: b(\.cursorFollows, .never)) { ForEach(CursorFollow.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
            AppListField(label: L("Also list these apps to open when they aren't running"), apps: c.launchList.map(\.bundleID)) { ids in
                b(\.launchList, []).wrappedValue = ids.map { id in
                    c.launchList.first { $0.bundleID == id } ?? AppRef(bundleID: id, name: NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.deletingPathExtension().lastPathComponent ?? id)
                }
            }
        }
    }
}
