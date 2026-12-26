import AppKit
import Combine
import HotkeyCore
import SwiftUI

/// Settings in tabs; each tab scrolls when the window is shorter than its content (layout rule).
struct SettingsView: View {
    @Bindable var model: AppModel
    let controller: AppController

    private func set(_ body: @escaping (inout HotkeyCore.Settings) -> Void) { model.change { body(&$0.settings) } }
    private var s: HotkeyCore.Settings { model.doc.settings }

    @Bindable private var nav = SettingsNav.shared

    var body: some View {
        VStack(spacing: 0) {
            // Search across every tab (M15, H-A9.29).
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(L("Search settings"), text: $nav.query).textFieldStyle(.plain)
                if !nav.query.isEmpty { Button { nav.query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.borderless).foregroundStyle(.secondary) }
                Button(L("Changed…")) { controller.windows.showChangedSettings() }.buttonStyle(.link)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .overlay(alignment: .top) {
                let found = SettingsIndex.search(nav.query)
                if !nav.query.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        if found.isEmpty { Text(L("No setting matches")).foregroundStyle(.secondary).padding(8) }
                        ForEach(found, id: \.label) { e in
                            Button { nav.tab = e.tab; nav.query = "" } label: {
                                HStack { Text(L(e.label)); Spacer(); Text(L(e.tab.title)).foregroundStyle(.secondary) }.contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).padding(.horizontal, 10).padding(.vertical, 5)
                        }
                    }
                    .frame(maxWidth: 420)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    .shadow(radius: 6)
                    .offset(y: 34)
                    .zIndex(1)
                }
            }
            .zIndex(1)
            tabs
        }
    }

    /// The pages in the sidebar, in order, with their icons. Key Remapping has its own window (see below).
    private static let pages: [(SettingsTab, String)] = [
        (.general, "gearshape"),
        (.timing, "timer"),
        (.hyper, "sparkle"),
        (.context, "app.connected.to.app.below.fill"),
        (.cheatSheet, "list.bullet.rectangle"),
        (.windows, "macwindow"),
        (.snippets, "text.insert"),
        (.mouse, "computermouse"),
        (.trackpad, "hand.point.up.left"),
        (.keyClick, "keyboard.badge.ellipsis"),
        (.switchers, "rectangle.stack"),
        (.automation, "gearshape.2"),
        (.safety, "shield"),
        (.app, "arrow.down.app"),
        (.status, "stethoscope")
    ]

    /// A sidebar, like System Settings: fifteen tab names didn't fit across the window and were cut off ("Gene…").
    private var tabs: some View {
        HStack(spacing: 0) {
            List(selection: Binding(get: { nav.tab }, set: { if let t = $0 { nav.tab = t } })) {
                ForEach(Self.pages, id: \.0) { page in
                    Label(L(page.0.title), systemImage: page.1).tag(page.0)
                }
            }
            .listStyle(.sidebar)
            .frame(width: 180)
            Divider()
            page(nav.tab)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: nav.tab) { _, t in if t == .keys { nav.tab = .general; controller.windows.showRemaps() } }
    }

    @ViewBuilder private func page(_ tab: SettingsTab) -> some View {
        switch tab {
        case .general: general
        case .timing: timing
        case .hyper: hyper
        case .context: ContextSettingsTab(model: model, controller: controller)
        case .cheatSheet: CheatSheetSettingsTab(model: model, controller: controller)
        case .windows: WindowsSettingsTab(model: model, controller: controller)
        case .snippets: SnippetsSettingsTab(model: model, controller: controller)
        case .mouse: MouseSettingsTab(model: model, controller: controller)
        case .trackpad: TrackpadSettingsTab(model: model, controller: controller)
        case .keyClick: KeyClickSettingsTab(model: model, controller: controller)
        case .switchers: SwitcherSettingsTab(model: model, controller: controller)
        case .automation: AutomationSettingsTab(model: model, controller: controller)
        case .safety: safety
        case .app: AppSettingsTab(model: model, controller: controller)
        case .status: status
        case .keys: general
        }
    }

    // MARK: General

    private var general: some View {
        Form {
            Section {
                LabeledContent(L("Turn hotkeys on/off")) {
                    ShortcutSetting(combo: s.toggleShortcut, host: controller.host, hyper: s.hyper) { c in set { $0.toggleShortcut = c } }
                }
                LabeledContent(L("Open this window")) {
                    ShortcutSetting(combo: s.openShortcut, host: controller.host, hyper: s.hyper) { c in set { $0.openShortcut = c } }
                }
            } footer: {
                Text(L("The on/off shortcut works even while hotkeys are off.")).font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle(L("Open at login"), isOn: Binding(get: { s.launchAtLogin }, set: { v in
                    if let err = System.setLaunchAtLogin(v) {
                        model.add(.failed, err)
                        // Fallback when macOS refuses: add it by hand (H-A11.39).
                        if System.ask(L("macOS didn't accept the login item"), info: String(format: L("You can add Grabwell Hotkeys yourself under Login Items in System Settings.\n\n%@"), err),
                                      buttons: [L("Open Login Items"), L("Cancel")]) == 0 { System.open(.loginItems) }
                    } else { set { $0.launchAtLogin = v } }
                }))
                Toggle(L("Show in the menu bar"), isOn: Binding(get: { s.showMenuBarIcon }, set: { v in set { $0.showMenuBarIcon = v } }))
                if !s.showMenuBarIcon {
                    Text(L("Open the app again from Finder or Spotlight to reach this window.")).font(.caption).foregroundStyle(.secondary)
                }
                Picker(L("Menu bar icon"), selection: Binding(get: { s.menuBarIcon }, set: { v in set { $0.menuBarIcon = v } })) {
                    Label(L("Star"), systemImage: "sparkle").tag(HotkeyCore.Settings.MenuBarIcon.star)
                    Label(L("Keyboard"), systemImage: "keyboard").tag(HotkeyCore.Settings.MenuBarIcon.keyboard)
                    Label(L("Command"), systemImage: "command").tag(HotkeyCore.Settings.MenuBarIcon.command)
                }
                .disabled(!s.showMenuBarIcon)
                Toggle(L("Ask before quitting"), isOn: Binding(get: { s.confirmQuit }, set: { v in set { $0.confirmQuit = v } }))
                Picker(L("Appearance"), selection: Binding(get: { s.appearance }, set: { v in set { $0.appearance = v } })) {
                    Text(L("Same as macOS")).tag(HotkeyCore.Settings.Appearance.system)
                    Text(L("Light")).tag(HotkeyCore.Settings.Appearance.light)
                    Text(L("Dark")).tag(HotkeyCore.Settings.Appearance.dark)
                }
            }
            Section {
                HStack {
                    Button(L("macOS Keyboard Shortcuts…")) { System.open(.shortcuts) }
                    Button(L("Keyboard Settings…")) { System.open(.keyboard) }
                }
            } footer: {
                Text(L("Turn off a macOS shortcut there if you'd rather use its keys for your own hotkey.")).font(.caption).foregroundStyle(.secondary)
            }
            Section(L("Notices")) {
                Toggle(L("Show a notice for every hotkey"), isOn: Binding(get: { s.hudForAll }, set: { v in set { $0.hudForAll = v } }))
                Picker(L("Where"), selection: Binding(get: { s.hudPosition }, set: { v in set { $0.hudPosition = v } })) {
                    ForEach(HotkeyCore.Settings.HUDPosition.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }
                LabeledContent(L("For")) {
                    Stepper(String(format: L("%.1f s"), s.hudSeconds), value: Binding(get: { s.hudSeconds }, set: { v in set { $0.hudSeconds = v } }), in: 0.5...5, step: 0.1)
                }
                Button(L("Show a Sample Notice")) { Feedback.shared.hud(L("Sample notice"), model: model) }
                Toggle(L("Notify me when an action fails"), isOn: Binding(get: { s.notifyOnFailure }, set: { v in set { $0.notifyOnFailure = v } }))
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Timing

    private var timing: some View {
        Form {
            Section {
                msRow(L("Quick tap: released within"), s.tapMaxMs, system: System.doubleClickInterval) { v in set { $0.tapMaxMs = v } }
                msRow(L("Next tap counts within"), s.multiTapGapMs, system: System.doubleClickInterval) { v in set { $0.multiTapGapMs = v } }
                msRow(L("Long press after"), s.longPressMs, system: nil) { v in set { $0.longPressMs = max(50, v) } }
                msRow(L("Modifier held after"), s.modifierHoldMs, system: nil) { v in set { $0.modifierHoldMs = max(50, v) } }
            } header: { Text(L("Taps and holds")) } footer: {
                Text(L("Empty fields follow your Mac's double-click speed.")).font(.caption).foregroundStyle(.secondary)
            }
            Section {
                msRow(L("Repeat starts after"), s.repeatDelayMs, system: System.keyRepeatDelay) { v in set { $0.repeatDelayMs = v } }
                msRow(L("Then repeats every"), s.repeatIntervalMs, system: System.keyRepeatInterval) { v in set { $0.repeatIntervalMs = v } }
                Button(L("Keyboard Settings…")) { System.open(.keyboard) }
            } header: { Text(L("Repeating hotkeys")) } footer: {
                Text(L("Empty fields follow Key repeat rate and Delay until repeat in Keyboard settings.")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func msRow(_ label: String, _ value: Int, system: TimeInterval?, _ set: @escaping (Int) -> Void) -> some View {
        LabeledContent(label) {
            HStack(spacing: 4) {
                TextField("", value: Binding(get: { value == 0 ? nil : value }, set: { set(max(0, min($0 ?? 0, 10_000))) }), format: .number,
                          prompt: Text(system.map { "\(Int($0 * 1000))" } ?? ""))
                    .frame(width: 80).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
                Text(L("ms")).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Hyper

    private var hyper: some View {
        Form {
            Section {
                Picker(L("Hyper key"), selection: Binding(get: { s.hyper.source }, set: { v in set { $0.hyper.source = v } })) {
                    ForEach(HyperSettings.Source.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }
                Toggle(L("Include ⇧ (⌃⌥⇧⌘, shown as ✦)"), isOn: Binding(get: { s.hyper.includeShift }, set: { v in set { $0.hyper.includeShift = v } }))
                    .disabled(s.hyper.source == .none)
                Picker(L("Pressed alone"), selection: Binding(get: { s.hyper.tap }, set: { v in set { $0.hyper.tap = v } })) {
                    ForEach(HyperSettings.Tap.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }
                .disabled(s.hyper.source == .none)
                LabeledContent(L("Counts as alone if released within")) {
                    HStack(spacing: 4) {
                        TextField("", value: Binding(get: { s.hyper.tapMs }, set: { v in set { $0.hyper.tapMs = max(50, min(v, 2000)) } }), format: .number)
                            .frame(width: 70).textFieldStyle(.roundedBorder)
                        Text(L("ms")).foregroundStyle(.secondary)
                    }
                }
                .disabled(s.hyper.source == .none)
                Toggle(L("Released alone after a long hold toggles Caps Lock"), isOn: Binding(get: { s.hyper.longHoldTogglesCapsLock }, set: { v in set { $0.hyper.longHoldTogglesCapsLock = v } }))
                    .disabled(s.hyper.source == .none)
                LabeledContent(L("Long hold lasts at least")) {
                    HStack(spacing: 4) {
                        TextField("", value: Binding(get: { s.hyper.longHoldMs }, set: { v in set { $0.hyper.longHoldMs = max(200, min(v, 5000)) } }), format: .number)
                            .frame(width: 70).textFieldStyle(.roundedBorder)
                        Text(L("ms")).foregroundStyle(.secondary)
                    }
                }
                .disabled(s.hyper.source == .none || !s.hyper.longHoldTogglesCapsLock)
                Picker(L("While Secure Input is on, act as"), selection: Binding(get: { s.hyper.secureInputFallback }, set: { v in set { $0.hyper.secureInputFallback = v } })) {
                    Text(L("Nothing (keep Hyper)")).tag(ModKind?.none)
                    ForEach([ModKind.control, .option, .shift, .command], id: \.self) { m in
                        Text("\(m.glyph) \(m.name)").tag(Optional(m))
                    }
                }
                .disabled(s.hyper.source == .none)
            } footer: {
                Text(L("The Hyper key presses ⌃⌥⇧⌘ at once: a set of shortcuts no app uses. Caps Lock and the F-keys are turned into Hyper at the system level while the app runs and go back to normal when you quit. Password fields turn on Secure Input, which stops the app seeing keys; a fallback modifier keeps the key useful there."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if s.hyper.source != .none && !model.keyboards.isEmpty {
                Section(L("Keyboards that keep the key as it is")) {
                    ForEach(model.keyboards) { k in
                        let m = KeyboardMatch.device(k)
                        Toggle(k.name, isOn: Binding(get: { s.hyper.skipKeyboards.contains(m) }, set: { v in set {
                            $0.hyper.skipKeyboards.removeAll { $0 == m }
                            if v { $0.hyper.skipKeyboards.append(m) }
                        } }))
                    }
                }
            }
            if s.hyper.source.viaF18 {
                Section {
                    LabeledContent(L("Caps Lock mapping"), value: model.hyperApplied ? L("Active") : L("Not active"))
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Safety

    private var safety: some View {
        Form {
            Section {
                Toggle(L("Emergency stop: ⌃ Space Esc turns all hotkeys off"), isOn: Binding(get: { s.emergencyStop }, set: { v in set { $0.emergencyStop = v } }))
                LabeledContent(L("Pause hotkeys if more than")) {
                    HStack(spacing: 4) {
                        TextField("", value: Binding(get: { s.runawayPerSecond }, set: { v in set { $0.runawayPerSecond = max(5, min(v, 500)) } }), format: .number)
                            .frame(width: 60).textFieldStyle(.roundedBorder)
                        Text(L("fire in one second")).foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text(L("Holding ⇧ while the app opens starts it with hotkeys off.")).font(.caption).foregroundStyle(.secondary)
            }
            Section(L("When several hotkeys share a shortcut")) {
                Picker("", selection: Binding(get: { s.runAllDuplicates }, set: { v in set { $0.runAllDuplicates = v } })) {
                    Text(L("Ask which one to run")).tag(false)
                    Text(L("Run all of them")).tag(true)
                }
                .pickerStyle(.radioGroup).labelsHidden()
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Status

    private var status: some View {
        Form {
            TroubleshootingSection(model: model, controller: controller)
            Section(L("Health")) {
                row(L("Accessibility permission"), ok: model.accessibility || System.selfTest, okText: L("Granted"), badText: L("Not granted")) {
                    Button(L("Open Settings…")) { System.requestAccessibility(); System.open(.accessibility) }
                }
                row(L("Keyboard listener"), ok: model.tapRunning || !model.tapNeeded, okText: model.tapRunning ? L("Running") : L("Off (nothing needs it)"), badText: L("Stopped")) {
                    Button(L("Restart")) { controller.host.stop(); controller.host.start(); controller.host.reload() }
                }
                LabeledContent(L("Restarted by macOS"), value: "\(model.tapRestarts)")
                row(L("Secure Input"), ok: !model.secureInputOn, okText: L("Off"), badText: String(format: L("On in %@"), model.secureInputApp ?? "?")) { EmptyView() }
                LabeledContent(L("Last key seen"), value: model.lastKeySeen?.formatted(date: .omitted, time: .standard) ?? "—")
                LabeledContent(L("Hotkeys"), value: String(format: L("%d, %d on"), model.doc.items.count, model.doc.items.filter(\.enabled).count))
            }
            Section(L("Settings file")) {
                LabeledContent(L("Folder"), value: (model.store.folder.path as NSString).abbreviatingWithTildeInPath)
                HStack {
                    Button(L("Show in Finder")) { System.reveal(model.store.file) }
                    Button(L("Back Up Now")) {
                        model.saveNow()
                        if let d = try? Data(contentsOf: model.store.file) { model.store.backup(d, reason: "manual"); model.add(.info, L("Backup saved.")) }
                    }
                    Button(L("Reload from File")) { model.reload() }
                }
                Button(L("Show Log")) { controller.windows.showLog() }
            }
        }
        .formStyle(.grouped)
    }

    private func row<B: View>(_ label: String, ok: Bool, okText: String, badText: String, @ViewBuilder fix: () -> B) -> some View {
        LabeledContent(label) {
            HStack {
                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(ok ? .green : .orange)
                Text(ok ? okText : badText)
                if !ok { fix() }
            }
        }
    }
}

/// A shortcut setting with a clear button.
struct ShortcutSetting: View {
    let combo: Combo?
    let host: EngineHost
    let hyper: HyperSettings
    let set: (Combo?) -> Void
    var body: some View {
        HStack {
            RecorderField(display: combo?.display ?? "", keepSides: false, hyper: hyper, allowModifierOnly: false, host: host) { r in
                switch r {
                case .combo(let c): if Conflicts.validate(c) == nil { set(c) } else { NSSound.beep() }
                case .cleared: set(nil)
                default: break
                }
            }
            .frame(width: 150, height: 24)
            if combo != nil { Button { set(nil) } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.borderless).foregroundStyle(.secondary) }
        }
    }
}

struct LogView: View {
    let model: AppModel
    @State private var filter: LogLine.Kind?
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("", selection: $filter) {
                    Text(L("Everything")).tag(LogLine.Kind?.none)
                    Text(L("Fired")).tag(LogLine.Kind?.some(.fired))
                    Text(L("Problems")).tag(LogLine.Kind?.some(.failed))
                    Text(L("Warnings")).tag(LogLine.Kind?.some(.warning))
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                Button(L("Show Log File")) { System.reveal(LogFile.shared.url(model.store.folder)) }
                Button(L("Export Log…")) {
                    // A copy to attach to a report (M15, H-A11.62).
                    guard let u = FilePick.save(name: "Grabwell Hotkeys log.txt") else { return }
                    try? FileManager.default.removeItem(at: u)
                    try? FileManager.default.copyItem(at: LogFile.shared.url(model.store.folder), to: u)
                }
                Button(L("Clear")) { model.clearLog() }
            }
            .padding(8)
            Divider()
            let lines = model.log.reversed().filter { filter == nil || $0.kind == filter }
            List(lines) { l in
                HStack(alignment: .firstTextBaseline) {
                    Text(l.time.formatted(date: .omitted, time: .standard)).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                    Image(systemName: icon(l.kind)).foregroundStyle(color(l.kind))
                    Text(l.text).textSelection(.enabled)
                }
            }
            .overlay { if lines.isEmpty { Text(L("Nothing yet")).foregroundStyle(.secondary) } }
        }
    }
    func icon(_ k: LogLine.Kind) -> String {
        switch k { case .fired: return "bolt.fill"; case .failed: return "xmark.octagon.fill"; case .info: return "info.circle"; case .warning: return "exclamationmark.triangle.fill" }
    }
    func color(_ k: LogLine.Kind) -> Color {
        switch k { case .fired: return .accentColor; case .failed: return .red; case .info: return .secondary; case .warning: return .orange }
    }
}

/// First run: why Accessibility is needed and a button that opens the right pane; closes by itself once granted
/// (H-A10.17–H-A10.19).
struct OnboardingView: View {
    let model: AppModel
    let controller: AppController
    @State private var granted = false
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage ?? NSImage()).resizable().frame(width: 72, height: 72)
            Text(L("Welcome to Grabwell Hotkeys")).font(.title2.bold())
            Text(L("To see your shortcuts and press keys for you, macOS asks you to allow Grabwell Hotkeys under Accessibility. Keys are only matched against your hotkeys on this Mac; nothing is recorded or sent anywhere."))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                Text(L("1. Click “Open Accessibility Settings”."))
                Text(L("2. Turn on Grabwell Hotkeys in the list (unlock with your password if asked)."))
                Text(L("3. Come back here: this window closes by itself."))
            }
            .font(.callout)
            if granted {
                Label(L("Permission granted. Hotkeys are running."), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Button(L("Open Accessibility Settings")) { System.requestAccessibility(); System.open(.accessibility) }
                    .controlSize(.large).keyboardShortcut(.defaultAction)
            }
            Text(L("Already on but not working? Remove Grabwell Hotkeys from the list with −, then add it again: macOS forgets the permission when an app is updated."))
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(width: 540)
        .onReceive(timer) { _ in
            guard !granted, System.accessibilityGranted else { return }
            granted = true
            model.accessibility = true
            controller.host.start(); controller.host.reload()
            controller.status?.refresh()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { controller.windows.close("onboarding") }
        }
    }
}

struct AboutView: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage ?? NSImage()).resizable().frame(width: 96, height: 96)
            Text("Grabwell Hotkeys").font(.title2.bold())
            Text(String(format: L("Version %@"), Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"))
                .foregroundStyle(.secondary)
            Text(L("Free hotkeys, key remapping and automation for your Mac. Everything stays on this Mac.")).multilineTextAlignment(.center)
            Text(Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String ?? "© 2026 Grabwell Utilities")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 340)
    }
}
