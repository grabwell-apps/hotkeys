import AppKit
import Combine
import HotkeyCore
import SwiftUI
import UniformTypeIdentifiers

/// Which Settings tab is showing, so menus, URLs and search can open a given one (H-A9.29).
@Observable
final class SettingsNav {
    static let shared = SettingsNav()
    var tab: SettingsTab = .general
    var query = ""
}

// MARK: - Settings ▸ App & Updates (M15)

struct AppSettingsTab: View {
    @Bindable var model: AppModel
    let controller: AppController
    @State private var newProfile = ""
    @State private var problem: String?
    private var ship: ShipController { controller.ship }
    private var s: ShipSettings { model.doc.settings.ship }
    private func set(_ body: @escaping (inout ShipSettings) -> Void) { model.change { body(&$0.settings.ship) } }
    private var policy: ManagedPolicy { ship.policy }

    var body: some View {
        Form {
            if !policy.isEmpty {
                Section(L("Set by your administrator")) {
                    ForEach(policy.lines, id: \.self) { Label(L($0), systemImage: "lock.fill") }
                }
            }
            profiles
            updates
            Section(L("App")) {
                Toggle(L("Always show in the Dock"), isOn: Binding(get: { s.showInDock }, set: { v in set { $0.showInDock = v } }))
                Toggle(L("Left click on the menu-bar icon opens the editor (menu on right click)"),
                       isOn: Binding(get: { s.leftClickOpensWindow }, set: { v in set { $0.leftClickOpensWindow = v } }))
                Picker(L("After a crash"), selection: Binding(get: { s.crashReports }, set: { v in set { $0.crashReports = v } })) {
                    ForEach(ShipSettings.CrashPref.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }
                LabeledContent(L("Language")) { Text(L("English (more languages later)")).foregroundStyle(.secondary) }
                if !Bundle.main.bundlePath.hasPrefix("/Applications/") {
                    LabeledContent(L("Location")) {
                        Button(L("Move to Applications…")) {
                            guard System.ask(L("Move Grabwell Hotkeys to Applications?"), info: L("A copy goes into Applications and opens from there. You can then delete this copy."),
                                             buttons: [L("Move and Reopen"), L("Cancel")]) == 0 else { return }
                            problem = System.moveToApplications()
                        }
                    }
                }
                LabeledContent(L("Keep held keys for at most")) {
                    Stepper(s.stuckClearSeconds == 0 ? L("no limit") : String(format: L("%d s idle"), s.stuckClearSeconds),
                            value: Binding(get: { s.stuckClearSeconds }, set: { v in set { $0.stuckClearSeconds = v } }), in: 0...600, step: 30)
                }
            }
            scripting
            backups
            sync
            Section(L("Usage")) {
                LabeledContent(L("Time saved")) { Text(UsageStats.duration(UsageStats.totalSeconds(model.doc))) }
                HStack {
                    Button(L("Usage Statistics…")) { controller.windows.showStats() }
                    Button(L("Changed Settings…")) { controller.windows.showChangedSettings() }
                }
            }
            Section(L("Privacy")) {
                Text(L(HelpGuide.privacy)).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            if let problem {
                Section { Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            }
        }
        .formStyle(.grouped)
        .onAppear { ship.refreshProfiles() }
    }

    // MARK: Profiles (H-A10.19)

    private var profiles: some View {
        Section {
            ForEach(ship.profiles, id: \.self) { p in
                HStack {
                    Image(systemName: p == ship.activeProfile ? "checkmark.circle.fill" : "circle").foregroundStyle(p == ship.activeProfile ? Color.accentColor : .secondary)
                    Text(p)
                    Spacer()
                    if p != ship.activeProfile {
                        Button(L("Switch")) { problem = ship.switchProfile(p) }
                    }
                    Menu {
                        Button(L("Rename…")) {
                            if let n = TextPrompt.ask(L("Rename profile"), value: p) { problem = ship.renameProfile(p, to: n) }
                        }
                        Button(L("Delete"), role: .destructive) {
                            guard System.ask(String(format: L("Delete profile “%@”?"), p), info: L("A copy is kept in Backups."), buttons: [L("Delete"), L("Cancel")]) == 0 else { return }
                            ship.deleteProfile(p)
                        }
                        .disabled(p == ship.activeProfile)
                    } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize()
                }
            }
            HStack {
                TextField(L("New profile name"), text: $newProfile).textFieldStyle(.roundedBorder)
                Button(L("Add Empty")) { problem = ship.addProfile(newProfile, copy: false); if problem == nil { newProfile = "" } }
                Button(L("Add Copy of This One")) { problem = ship.addProfile(newProfile, copy: true); if problem == nil { newProfile = "" } }
            }
        } header: { Text(L("Profiles")) } footer: {
            Text(L("Each profile is a complete set of hotkeys and settings; one is active at a time. Updates, sync and scripting settings stay the same in every profile."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Updates (H-A11.40)

    private var updates: some View {
        Section(L("Updates")) {
            Toggle(L("Check for updates automatically"), isOn: Binding(get: { s.autoUpdateCheck }, set: { v in set { $0.autoUpdateCheck = v } }))
                .disabled(policy.on("DisableUpdateChecks"))
            Picker(L("How often"), selection: Binding(get: { s.updateInterval }, set: { v in set { $0.updateInterval = v } })) {
                ForEach(ShipSettings.UpdateInterval.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }
            .disabled(!s.autoUpdateCheck)
            Toggle(L("Include test versions (beta)"), isOn: Binding(get: { s.betaUpdates }, set: { v in set { $0.betaUpdates = v } }))
            HStack {
                Button(ship.checking ? L("Checking…") : L("Check Now")) { ship.checkNow(manual: true) }.disabled(ship.checking || policy.on("DisableUpdateChecks"))
                if let r = ship.available { Button(String(format: L("Show Version %@"), r.version)) { controller.windows.showUpdate(r) } }
                Button(L("What's New…")) { controller.windows.showWhatsNew(since: "") }
            }
            if let t = ship.lastResult { Text(t).font(.caption).foregroundStyle(.secondary) }
            Text(String(format: L("This is version %@. Checking only asks the release page for the newest version number."), ShipController.appVersion))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Scripting (H-A11.50, H-A11.52, H-A11.53)

    private var scripting: some View {
        Section {
            Toggle(L("Allow AppleScript and the command line"), isOn: Binding(get: { s.allowScripting }, set: { v in set { $0.allowScripting = v } }))
                .disabled(policy.on("DisableScripting"))
            LabeledContent(L("Secret")) {
                HStack {
                    TextField(L("none"), text: Binding(get: { s.secret }, set: { v in set { $0.secret = v } })).textFieldStyle(.roundedBorder).frame(width: 220)
                    Button(L("Make One")) { set { $0.secret = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16)).lowercased() } }
                }
            }
            HStack {
                Button(L("Install Command-Line Tool")) { problem = ship.installTool() }
                Button(L("Command Line Help")) { controller.windows.showHelp(page: "scripting") }
            }
        } header: { Text(L("Scripting")) } footer: {
            Text(L("With a secret, URLs need &key=… and the command line needs --key …. The tool goes in ~/bin; add that folder to your PATH if Terminal doesn't find it."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Backups (H-A10.36, H-A10.37)

    private var backups: some View {
        Section(L("Backups")) {
            LabeledContent(L("Keep daily backups for")) {
                Stepper(String(format: L("%d days"), s.backupDays), value: Binding(get: { s.backupDays }, set: { v in set { $0.backupDays = v } }), in: 1...365)
            }
            LabeledContent(L("Folder")) {
                HStack {
                    Text(s.backupFolder.isEmpty ? L("Next to the settings file") : (s.backupFolder as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    Button(L("Choose…")) { if let u = FilePick.folder() { set { $0.backupFolder = u.path } } }
                    if !s.backupFolder.isEmpty { Button(L("Default")) { set { $0.backupFolder = "" } } }
                }
            }
            HStack {
                Button(L("Restore…")) { controller.windows.showRestore() }
                Button(L("Save Full Backup…")) {
                    if let u = FilePick.save(name: L("Grabwell Hotkeys backup") + ".json") { problem = ship.saveFullBackup(to: u) }
                }
                Button(L("Show Backups")) { System.reveal(model.store.backups) }
            }
        }
    }

    // MARK: Sync (H-A10.38) and the drop-in folder (H-A10.29)

    private var sync: some View {
        Section {
            if let u = ship.syncURL {
                LabeledContent(L("Syncing with")) { Text((u.path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle) }
                HStack {
                    Button(L("Reveal Sync File")) { System.reveal(u) }
                    Button(L("Sync Now")) { ship.syncNow() }
                    Button(L("Stop Syncing")) { ship.stopSync() }
                }
            } else {
                HStack {
                    Button(L("Start Syncing: New File…")) {
                        if let u = FilePick.save(name: "Grabwell Hotkeys sync.json") { problem = ship.startSync(u, createNew: true) }
                    }
                    Button(L("Use Existing File…")) {
                        if let u = FilePick.open() { problem = ship.startSync(u, createNew: false) }
                    }
                }
                .disabled(policy.on("DisableSync"))
            }
            Toggle(L("Import files dropped in the Drop In folder"), isOn: Binding(get: { s.dropInFolder }, set: { v in set { $0.dropInFolder = v } }))
            if s.dropInFolder {
                Button(L("Show Drop In Folder")) {
                    try? FileManager.default.createDirectory(at: ship.dropInFolder, withIntermediateDirectories: true)
                    System.reveal(ship.dropInFolder)
                }
            }
        } header: { Text(L("Sync and drop-in folder")) } footer: {
            Text(L("Put the sync file in iCloud Drive or Dropbox and choose the same file on your other Macs. Only hotkeys and groups sync; app settings stay per Mac. Files dropped in the Drop In folder arrive switched off."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Small file and text prompts used by the shell views.
enum FilePick {
    static func save(name: String) -> URL? {
        if System.selfTest { System.record("save panel \(name)"); return nil }
        let p = NSSavePanel()
        p.nameFieldStringValue = name
        return p.runModal() == .OK ? p.url : nil
    }
    static func open(types: [UTType] = [.json]) -> URL? {
        if System.selfTest { System.record("open panel"); return nil }
        let p = NSOpenPanel()
        p.allowedContentTypes = types
        p.allowsOtherFileTypes = true
        return p.runModal() == .OK ? p.url : nil
    }
    static func folder() -> URL? {
        if System.selfTest { System.record("folder panel"); return nil }
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        return p.runModal() == .OK ? p.url : nil
    }
}

enum TextPrompt {
    /// One text field in an alert; nil when cancelled.
    static func ask(_ title: String, value: String, info: String = "") -> String? {
        if System.selfTest { System.record("prompt \(title)"); return nil }
        let a = NSAlert()
        a.messageText = title
        a.informativeText = info
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        f.stringValue = value
        a.accessoryView = f
        a.addButton(withTitle: L("OK")); a.addButton(withTitle: L("Cancel"))
        a.window.initialFirstResponder = f
        return a.runModal() == .alertFirstButtonReturn ? f.stringValue : nil
    }

    /// Several labelled fields; nil when cancelled.
    static func form(_ title: String, fields: [String], info: String = "") -> [String]? {
        if System.selfTest { System.record("form \(title)"); return nil }
        let a = NSAlert()
        a.messageText = title
        a.informativeText = info
        let stack = NSStackView(frame: NSRect(x: 0, y: 0, width: 300, height: CGFloat(fields.count) * 30))
        stack.orientation = .vertical
        let boxes = fields.map { label -> NSTextField in
            let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24)); f.placeholderString = label; return f
        }
        boxes.forEach { stack.addArrangedSubview($0) }
        a.accessoryView = stack
        a.addButton(withTitle: L("OK")); a.addButton(withTitle: L("Cancel"))
        return a.runModal() == .alertFirstButtonReturn ? boxes.map(\.stringValue) : nil
    }
}

// MARK: - Update and What's New (H-A11.40, H-A11.41)

struct UpdateView: View {
    let release: AppRelease
    let ship: ShipController
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage ?? NSImage()).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading) {
                    Text(String(format: L("Grabwell Hotkeys %@ is available"), release.version)).font(.title3.bold())
                    Text(String(format: L("You have %@."), ShipController.appVersion)).foregroundStyle(.secondary)
                }
            }
            ScrollView { Text(release.notes.isEmpty ? L("No release notes.") : release.notes).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
                .frame(minHeight: 120).padding(8).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
            Text(L("Download opens the release page; replace the app in Applications with the new one. Your settings stay."))
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(L("Skip This Version")) { ship.skip(release) }
                Spacer()
                Button(L("Remind Me Later")) { ship.remindLater() }
                Button(L("Download")) { ship.download(release) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }
}

struct WhatsNewView: View {
    let since: String
    var body: some View {
        let notes = ReleaseNotes.since(since, current: ShipController.appVersion)
        let shown = notes.isEmpty ? Array(ReleaseNotes.all.prefix(1)) : notes
        VStack(alignment: .leading, spacing: 12) {
            Text(L("What's New in Grabwell Hotkeys")).font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(shown, id: \.version) { n in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(String(format: L("Version %@"), n.version)).font(.headline)
                            ForEach(n.lines, id: \.self) { Label(L($0), systemImage: "sparkle").labelStyle(.titleAndIcon) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(20)
    }
}

// MARK: - Crash (H-A11.63)

struct CrashView: View {
    @Bindable var model: AppModel
    let controller: AppController
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L("Grabwell Hotkeys quit unexpectedly last time"), systemImage: "exclamationmark.triangle.fill").font(.headline).foregroundStyle(.orange)
            Text(L("Sorry about that. Your settings are safe. You can look at what macOS recorded, or open a report page with your version filled in: nothing is sent unless you submit that page yourself."))
                .fixedSize(horizontal: false, vertical: true)
            Toggle(L("Don't ask after a crash again"), isOn: Binding(get: { model.doc.settings.ship.crashReports == .never },
                                                                      set: { v in model.change { $0.settings.ship.crashReports = v ? .never : .ask } }))
            HStack {
                Button(L("View")) {
                    if let r = controller.ship.crashReport { System.reveal(r) }
                    else { System.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")) }
                }
                Button(L("Send…")) { controller.ship.sendCrashReport(); controller.windows.close("crash") }
                    .disabled(controller.ship.feedbackURL.isEmpty)
                Spacer()
                Button(L("Ignore")) { controller.windows.close("crash") }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }
}

// MARK: - Restore (H-A10.36, H-A10.37)

struct RestoreView: View {
    let model: AppModel
    let controller: AppController
    @State private var list: [Store.BackupInfo] = []
    @State private var selected: URL?
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $selected) {
                let points = list.filter(\.isRevertPoint)
                if !points.isEmpty {
                    Section(L("Revert to")) { ForEach(points, id: \.url) { row($0) } }
                }
                Section(L("Backups")) { ForEach(list.filter { !$0.isRevertPoint }, id: \.url) { row($0) } }
            }
            .overlay { if list.isEmpty { Text(L("No backups yet")).foregroundStyle(.secondary) } }
            Divider()
            HStack {
                if let problem { Text(problem).foregroundStyle(.red).lineLimit(2) }
                Spacer()
                Button(L("Restore from File…")) { if let u = FilePick.open() { restore(u) } }
                Button(L("Show in Finder")) { System.reveal(selected ?? model.store.backups) }
                Button(L("Restore")) { if let u = selected { restore(u) } }.disabled(selected == nil).keyboardShortcut(.defaultAction)
            }
            .padding(10)
        }
        .onAppear { list = model.store.listBackups() }
    }

    private func row(_ b: Store.BackupInfo) -> some View {
        HStack {
            Image(systemName: b.isRevertPoint ? "arrow.uturn.backward.circle" : "externaldrive")
            VStack(alignment: .leading) {
                Text(label(b.reason))
                Text(b.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(ByteCountFormatter.string(fromByteCount: Int64(b.bytes), countStyle: .file)).font(.caption).foregroundStyle(.secondary)
        }
        .tag(b.url)
    }

    private func label(_ r: String) -> String {
        switch r {
        case "daily": return L("Daily backup")
        case "manual": return L("Backed up by hand")
        case "before update": return L("Before the last update")
        case "at launch": return L("When the app last opened")
        case "before revert": return L("Before the last restore")
        case "before sync": return L("Before the last sync")
        case "before load": return L("Before a file was loaded")
        case "before profile switch": return L("Before the last profile switch")
        case "full backup": return L("Full backup (all profiles)")
        default: return r.prefix(1).uppercased() + r.dropFirst()
        }
    }

    private func restore(_ u: URL) {
        guard System.ask(L("Restore this backup?"), info: L("Your current settings are kept as “Before the last restore”, so you can go back."),
                         buttons: [L("Restore"), L("Cancel")]) == 0 else { return }
        problem = controller.ship.restore(u)
        list = model.store.listBackups()
    }
}

// MARK: - Usage statistics (H-A10.9) and changed settings (H-A9.31, H-A11.45)

struct StatsView: View {
    let model: AppModel
    var body: some View {
        let rows = UsageStats.rows(model.doc)
        VStack(alignment: .leading, spacing: 8) {
            Text(String(format: L("Time saved in all: %@"), UsageStats.duration(UsageStats.totalSeconds(model.doc)))).font(.headline).padding([.top, .horizontal], 12)
            Table(rows) {
                TableColumn(L("Hotkey"), value: \.name)
                TableColumn(L("Uses")) { Text("\($0.uses)").monospacedDigit() }.width(60)
                TableColumn(L("Last used")) { r in Text(r.lastUsed?.formatted(date: .abbreviated, time: .shortened) ?? "—") }.width(150)
                TableColumn(L("Time saved")) { Text(UsageStats.duration($0.secondsSaved)) }.width(90)
            }
            .overlay { if rows.isEmpty { Text(L("No hotkey has been used yet")).foregroundStyle(.secondary) } }
            Text(L("Time saved is an estimate: about 5 typed characters a second for text, 2 seconds for anything else. Set your own figure in a hotkey's options."))
                .font(.caption).foregroundStyle(.secondary).padding([.bottom, .horizontal], 12)
        }
    }
}

extension UsageStats.Row: Identifiable {}

struct ChangedSettingsView: View {
    @Bindable var model: AppModel
    let controller: AppController
    var body: some View {
        let changes = SettingsDiff.changes(model.doc.settings)
        let tabs = SettingsTab.allCases.filter { t in changes.contains { $0.tab == t } }
        VStack(spacing: 0) {
            List {
                ForEach(tabs, id: \.self) { t in
                    Section {
                        ForEach(changes.filter { $0.tab == t }, id: \.path) { ch in
                            LabeledContent(ch.label) {
                                Text(ch.now).foregroundStyle(.primary) + Text("  (" + String(format: L("normally %@"), ch.standard) + ")").foregroundStyle(.secondary)
                            }
                        }
                    } header: {
                        HStack {
                            Text(L(t.title))
                            Spacer()
                            Button(L("Open")) { controller.windows.showSettings(tab: t) }.buttonStyle(.link)
                            Button(L("Reset This Section")) { reset(t) }.buttonStyle(.link)
                        }
                    }
                }
            }
            .overlay { if changes.isEmpty { Text(L("Every setting is as it comes")).foregroundStyle(.secondary) } }
        }
    }

    private func reset(_ t: SettingsTab) {
        guard System.ask(String(format: L("Reset %@ settings?"), L(t.title)), info: L("Your hotkeys stay; only this section's settings go back to how they came."),
                         buttons: [L("Reset"), L("Cancel")]) == 0 else { return }
        model.change { $0.settings = SettingsDiff.reset(t, in: $0.settings) }
    }
}

// MARK: - Help (H-A11.69, H-A1.63, H-A4.43, H-A11.68, H-A11.73, H-A11.27)

struct HelpView: View {
    let controller: AppController
    @State var page: String
    @State private var query = ""
    var body: some View {
        let pages = HelpGuide.search(query)
        NavigationSplitView {
            List(pages, id: \.id, selection: Binding(get: { page }, set: { page = $0 ?? page })) { p in Text(L(p.title)).tag(p.id) }
                .searchable(text: $query, placement: .sidebar, prompt: L("Search help"))
                .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            ScrollView {
                if let p = HelpGuide.pages.first(where: { $0.id == page }) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L(p.title)).font(.title2.bold())
                        ForEach(p.paragraphs, id: \.self) { Text(L($0)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
                        if p.id == "secure" {
                            Button(L("Run the Checks")) { controller.windows.showSettings(tab: .status) }
                        }
                        if p.id == "scripting" {
                            Text(CLIRequest.usage).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                                .padding(8).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
                }
            }
        }
    }
}

// MARK: - Troubleshooting (H-A9.55, H-A11.24), shown in Settings ▸ Status

struct TroubleshootingSection: View {
    @Bindable var model: AppModel
    let controller: AppController

    var facts: Troubleshooter.Facts {
        Troubleshooter.Facts(accessibility: model.accessibility, tapNeeded: model.tapNeeded, tapRunning: model.tapRunning,
                             hotkeysOn: model.doc.settings.hotkeysEnabled && !model.safeStart, launchAtLogin: model.doc.settings.launchAtLogin,
                             secureInputApp: model.secureInputOn ? (model.secureInputApp ?? L("another app")) : nil,
                             appPath: System.selfTest ? "/Applications/Grabwell Hotkeys.app" : Bundle.main.bundlePath,
                             lastKeyAge: model.lastKeySeen.map { Date().timeIntervalSince($0) }, otherTools: model.knownTools, loadProblem: model.loadProblem,
                             runningFor: Date().timeIntervalSince(ShipController.launchDate))
    }

    var body: some View {
        Section(L("Troubleshooting")) {
            ForEach(Troubleshooter.checks(facts), id: \.title) { ch in
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: ch.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(ch.ok ? .green : .orange)
                    VStack(alignment: .leading) {
                        Text(L(ch.title))
                        if !ch.detail.isEmpty { Text(L(ch.detail)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                    }
                    Spacer()
                    if !ch.ok { fixButton(ch.fix) }
                }
            }
            DisclosureGroup(L("Known problems")) {
                ForEach(Troubleshooter.problems, id: \.title) { p in
                    DisclosureGroup(L(p.title)) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(p.steps.enumerated()), id: \.offset) { i, s in Text("\(i + 1). " + L(s)).fixedSize(horizontal: false, vertical: true) }
                        }
                        .font(.callout)
                    }
                }
            }
            Button(L("Reset Permissions & Restart…")) { Self.resetPermissions(controller) }
        }
    }

    @ViewBuilder func fixButton(_ f: Troubleshooter.Fix) -> some View {
        switch f {
        case .openAccessibility: Button(L("Open Settings")) { System.requestAccessibility(); System.open(.accessibility) }
        case .resetPermissions: Button(L("Reset & Restart…")) { Self.resetPermissions(controller) }
        case .restartListener: Button(L("Restart")) { controller.host.stop(); _ = controller.host.start(); controller.host.reload() }
        case .turnOn: Button(L("Turn On")) { controller.setEnabled(true) }
        case .openLoginItems: Button(L("Login Items")) { System.open(.loginItems) }
        case .moveToApplications: Button(L("Move…")) { _ = System.moveToApplications() }
        case .showLog: Button(L("Show Log")) { controller.windows.showLog() }
        case .none: EmptyView()
        }
    }

    /// Clears what macOS remembers about the app's permissions and opens it again (H-A11.24).
    static func resetPermissions(_ c: AppController) {
        guard System.ask(L("Reset permissions and restart?"),
                         info: L("macOS forgets Grabwell Hotkeys' Accessibility permission, the app reopens, and you allow it again. This fixes hotkeys that stopped after an update."),
                         buttons: [L("Reset and Restart"), L("Cancel")]) == 0 else { return }
        System.resetPermissions(bundleID: Bundle.main.bundleIdentifier ?? "app.grabwell.hotkeys") { System.relaunch() }
    }
}

// MARK: - Safe import (H-A10.23, H-A10.50)

struct ImportPreviewView: View {
    let preview: ImportPreview
    let onImport: (Bool) -> Void
    let onCancel: () -> Void
    let forcedOff: Bool
    @State private var optionHeld = NSEvent.modifierFlags.contains(.option)
    private let timer = Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(String(format: L("Import “%@”?"), preview.title)).font(.title3.bold())
            if let i = preview.info {
                if !i.author.isEmpty { Text(String(format: L("By %@"), i.author)).foregroundStyle(.secondary) }
                if !i.description.isEmpty { Text(i.description).fixedSize(horizontal: false, vertical: true) }
                if let u = URL(string: i.link), !i.link.isEmpty { Link(i.link, destination: u).font(.caption) }
            }
            Text(String(format: L("%d hotkeys, %d groups · %@"), preview.items.count, preview.groups.count,
                        ByteCountFormatter.string(fromByteCount: Int64(preview.bytes), countStyle: .file))).font(.caption).foregroundStyle(.secondary)
            List(preview.items, id: \.self) { Text($0) }.frame(minHeight: 100)
            ForEach(preview.warnings, id: \.self) { w in
                Label(L(w), systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            Text(forcedOff ? L("Imported hotkeys arrive switched off (set by your administrator).")
                           : L("They arrive switched off so nothing takes over your keys; hold ⌥ to import them switched on."))
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(L("Cancel")) { onCancel() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(optionHeld && !forcedOff ? L("Import Switched On") : L("Import Switched Off")) { onImport(optionHeld && !forcedOff) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .onReceive(timer) { _ in optionHeld = NSEvent.modifierFlags.contains(.option) }
    }
}

// MARK: - Run from elsewhere (H-A11.55)

struct RunElsewhereView: View {
    let item: Item
    let model: AppModel
    var body: some View {
        let snippets = RunSnippets.make(item.name, appName: "Grabwell Hotkeys", secret: model.doc.settings.ship.secret)
        VStack(alignment: .leading, spacing: 10) {
            Text(String(format: L("Run “%@” from elsewhere"), item.name)).font(.title3.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(snippets, id: \.title) { s in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(L(s.title)).font(.headline)
                                Spacer()
                                Button(L("Copy")) { Self.copy(s.text) }
                            }
                            Text(s.text).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                                .padding(6).frame(maxWidth: .infinity, alignment: .leading)
                                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 5))
                        }
                    }
                }
            }
            HStack {
                Text(L("A trigger file runs the hotkey when opened (double-click it, or open it from another app).")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L("Save Trigger File…")) {
                    guard let u = FilePick.save(name: item.name + ".webloc") else { return }
                    try? RunSnippets.webloc(RunSnippets.url(item.name, secret: model.doc.settings.ship.secret)).write(to: u, options: .atomic)
                }
            }
        }
        .padding(20)
    }

    static func copy(_ s: String) {
        if System.selfTest { return System.record("copy \(s)") }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}
