import AppKit
import HotkeyCore
import SwiftUI
import UniformTypeIdentifiers

/// The Actions section of the editor: the ordered list, the picker, favourites, drag-in and Try Now
/// (H-A5.1–H-A5.6).
struct ActionsSection: View {
    let model: AppModel
    let controller: AppController
    let itemID: UUID
    @State private var picking = false
    @State private var dropping = false

    private var item: Item { model.item(itemID) ?? Item(name: "", group: UUID()) }

    var body: some View {
        Section {
            ForEach(Array(item.actions.enumerated()), id: \.element.id) { i, step in
                ActionRow(model: model, controller: controller, itemID: itemID, index: i, step: step, count: item.actions.count)
            }
            HStack {
                Button(L("Add Action…")) { picking = true }
                    .popover(isPresented: $picking, arrowEdge: .bottom) {
                        ActionPicker(model: model) { a in
                            picking = false
                            model.updateItem(itemID) { $0.actions.append(ActionStep(a)) }
                        }
                    }
                if !model.doc.favourites.isEmpty {
                    Menu(L("Favourites")) {
                        ForEach(model.doc.favourites) { f in
                            Button(f.name) { model.updateItem(itemID) { $0.actions.append(ActionStep(f.action)) } }
                        }
                        Divider()
                        Menu(L("Remove")) {
                            ForEach(model.doc.favourites) { f in Button(f.name) { model.change { $0.favourites.removeAll { $0.id == f.id } } } }
                        }
                    }
                    .fixedSize()
                }
                Spacer()
                Button(L("Try Now")) { controller.tryNow(itemID) }
                    .disabled(item.actions.isEmpty)
                    .help(L("Runs the actions now, in the app you were using (⌘R)"))
            }
        } header: {
            Text(L("Actions"))
        } footer: {
            Text(dropping ? L("Drop to add: apps open, scripts run, other files open.")
                          : L("Actions run in order, top to bottom. If one fails, the rest are skipped and the log says why. Drop an app, file or script here to add it."))
                .font(.caption).foregroundStyle(dropping ? Color.accentColor : .secondary)
        }
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async { model.updateItem(itemID) { $0.actions.append(ActionStep(DropAction.action(for: url))) } }
                }
            }
            return true
        }
    }
}

/// What a dropped file becomes (H-A5.4).
enum DropAction {
    static func action(for url: URL) -> Action {
        let ext = url.pathExtension.lowercased()
        let path = (url.path as NSString).abbreviatingWithTildeInPath
        switch ext {
        case "app":
            let b = Bundle(url: url)
            return .openApp(AppRef(bundleID: b?.bundleIdentifier ?? "", name: url.deletingPathExtension().lastPathComponent, path: url.path), OpenAppOptions())
        case "sh", "zsh", "bash", "command", "py", "rb", "pl":
            return .runShell(ScriptRun(Tokens.quote(url.path, .shell)))
        case "scpt", "applescript", "scptd":
            return .runShell(ScriptRun("osascript " + Tokens.quote(url.path, .shell)))
        case "workflow":
            return .automator(path)
        default:
            return .openFile(path, with: nil)
        }
    }
}

// MARK: - Picker

struct ActionPicker: View {
    let model: AppModel
    let pick: (Action) -> Void
    @State private var query = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            TextField(L("Search actions"), text: $query)
                .textFieldStyle(.roundedBorder).focused($focused).padding(10)
                .onSubmit { if let first = ActionCatalog.search(query).first { pick(first.blank) } }
            Divider()
            List {
                if query.isEmpty && !model.doc.favourites.isEmpty {
                    Section(L("Favourites")) {
                        ForEach(model.doc.favourites) { f in row(f.name, "star.fill") { pick(f.action) } }
                    }
                }
                let hits = ActionCatalog.search(query)
                ForEach(ActionCatalog.categories, id: \.self) { cat in
                    let inCat = hits.filter { $0.category == cat }
                    if !inCat.isEmpty {
                        Section(L(cat)) {
                            ForEach(inCat) { e in row(L(e.name), e.icon) { pick(e.blank) } }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
        }
        .frame(width: 320, height: 420)
        // A popover ignores focus asked for on its first frame, so ask again a moment later (found on a real Mac).
        .onAppear { focused = true; DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { focused = true } }
    }

    private func row(_ name: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(name, systemImage: icon).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
            .buttonStyle(.plain)
    }
}

// MARK: - One action

struct ActionRow: View {
    let model: AppModel
    let controller: AppController
    let itemID: UUID
    let index: Int
    let step: ActionStep
    let count: Int
    @State private var editingNote = false

    private func set(_ a: Action) { model.updateItem(itemID) { if $0.actions.indices.contains(index) { $0.actions[index].action = a } } }
    private func change(_ body: @escaping (inout ActionStep) -> Void) { model.updateItem(itemID) { if $0.actions.indices.contains(index) { body(&$0.actions[index]) } } }

    var body: some View {
        let (title, icon) = ActionTitles.title(step.action)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(title, systemImage: icon).font(.headline).foregroundStyle(step.enabled ? .primary : .secondary)
                Spacer()
                Toggle("", isOn: Binding(get: { step.enabled }, set: { v in change { $0.enabled = v } }))
                    .labelsHidden().toggleStyle(.checkbox).help(L("Skip this step when off"))
                Button { model.updateItem(itemID) { $0.actions.swapAt(index, index - 1) } } label: { Image(systemName: "chevron.up") }
                    .disabled(index == 0).help(L("Move up"))
                Button { model.updateItem(itemID) { $0.actions.swapAt(index, index + 1) } } label: { Image(systemName: "chevron.down") }
                    .disabled(index == count - 1).help(L("Move down"))
                Menu {
                    Button(L("Try This Action")) {
                        guard let it = model.item(itemID) else { return }
                        if System.selfTest { controller.runner.tryAction(step.action, in: it); return }
                        NSApp.hide(nil)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { controller.runner.tryAction(step.action, in: it) }
                    }
                    Button(L("Duplicate")) { model.updateItem(itemID) { var c = $0.actions[index]; c.id = UUID(); $0.actions.insert(c, at: index + 1) } }
                    Button(L("Save as Favourite")) { saveFavourite() }
                    Button(step.note.isEmpty ? L("Add Note") : L("Edit Note")) { editingNote = true }
                    Divider()
                    Button(L("Remove"), role: .destructive) { model.updateItem(itemID) { $0.actions.remove(at: index) } }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize()
            }
            .buttonStyle(.borderless)
            if editingNote || !step.note.isEmpty {
                TextField(L("Note"), text: Binding(get: { step.note }, set: { v in change { $0.note = v } }))
                    .font(.caption).textFieldStyle(.plain).foregroundStyle(.secondary)
            }
            ActionFields(model: model, action: step.action, set: set)
        }
        .padding(.vertical, 2)
    }

    private func saveFavourite() {
        let name = ActionTitles.title(step.action).0 + ": " + step.action.summary
        model.change { $0.favourites.append(FavouriteAction(name: String(name.prefix(60)), action: step.action)) }
        model.add(.info, String(format: L("Saved “%@” as a favourite action."), step.action.summary))
    }
}

enum ActionTitles {
    /// The picker's name and icon for an action's kind.
    static func title(_ a: Action) -> (String, String) {
        let key: String
        switch a {
        case .openApp: key = "Open App"
        case .appCommand(_, let v): key = v == .cycleWindows ? "Next Window of an App" : "Hide, Show or Quit an App"
        case .switchApp: key = "Previous / Next App"
        case .openFile: key = "Open File or Folder"
        case .openFinderSelection: key = "Open Finder Selection"
        case .openURL: key = "Open Web Address"
        case .webSearch: key = "Search the Web"
        case .openSettingsPane: key = "Open a System Settings Pane"
        case .setDefaultBrowser: key = "Change the Default Browser"
        case .menuItem: key = "Choose a Menu Item"
        case .contextMenu: key = "Open the Context Menu"
        case .runService: key = "Run a Service"
        case .pressKeys: key = "Press Keys"
        case .modifierKeys: key = "Hold or Release Modifiers"
        case .typeText: key = "Type Text"
        case .pasteText: key = "Paste Text"
        case .macShortcut: key = "macOS Keyboard Shortcut"
        case .command: key = "Everyday Command"
        case .runShell: key = "Run Shell Command"
        case .appleScript: key = "Run AppleScript"
        case .javaScript: key = "Run JavaScript"
        case .runShortcut: key = "Run a Shortcut"
        case .automator: key = "Run Automator Workflow"
        case .system: key = "System Command"
        case .setVolume: key = "Set Volume"
        case .audioDevice: key = "Audio Device"
        case .music: key = "Control Music"
        case .inputSource: key = "Switch Input Source"
        case .keepAwake: key = "Keep the Mac Awake"
        case .wifi: key = "Wi-Fi On/Off"
        case .desktop: key = "Go to Desktop N"
        case .setRemap: key = "Remap a Key"
        case .resetActionRemaps: key = "Reset Remaps Made by Actions"
        case .lockKey: key = "Caps Lock / Num Lock"
        case .capsLight: key = "Caps Lock Light"
        case .functionKeys: key = "Standard Function Keys On/Off"
        case .mode: key = "Turn a Mode On/Off"
        case .repeatLast: key = "Repeat Last Key or Action"
        case .capsWord: key = "Caps Word"
        case .resetSequences: key = "Reset Key Sequences"
        case .keyMacro: key = "Key Macro with Timing"
        case .virtualKey: key = "Virtual Key"
        case .showHUD: key = "Show Notice"
        case .notify: key = "Show Notification"
        case .playSound: key = "Play Sound"
        case .speak: key = "Speak Text"
        case .delay: key = "Wait"
        case .hotkeysOnOff: key = "Hotkeys On/Off"
        case .setEnabled: key = "Turn a Hotkey or Group On/Off"
        case .runItem: key = "Run Another Hotkey"
        case .fireShortcut: key = "Run Whatever a Shortcut Does"
        case .reloadSettings: key = "Reload Settings"
        case .passThrough: return (L("Let the Key Through"), "arrow.right")
        case .cheatSheet: key = "Show the Cheat Sheet"
        case .runByName: key = "Run a Hotkey by Name"
        case .palette: key = "Show a Palette"
        case .palettes: key = "Show or Hide All Palettes"
        case .appShortcutsMenu: key = "Front App's Shortcuts as a Menu"
        case .keyViewer: key = "Key Viewer"
        case .presenter: key = "Presenter Mode"
        case .window(let c, _): key = WindowTitles.catalogName(c)
        case .insertSnippet(let s): key = s.destination == .clipboard ? "Set the Clipboard" : "Insert Snippet"
        case .clipboardChange: key = "Change the Clipboard or Selection"
        case .snippetTool(let t): key = t == .picker ? "Search Snippets" : t == .phraseMenu ? "Snippets Menu" : "New Snippet from Selection"
        case .pointer(let p): key = PointerTitles.catalogName(p)
        case .switcher(let a): key = SwitcherTitles.catalogName(a)
        case .macro(let m): key = MacroTitles.catalogName(m)
        case .keyClick(let k): key = k.label
        case .app(let a): key = AppCommandTitles.catalogName(a)
        }
        let e = ActionCatalog.all.first { $0.name == key }
        return (L(key), e?.icon ?? "bolt")
    }
}

// MARK: - Fields per action

struct ActionFields: View {
    let model: AppModel
    let action: Action
    let set: (Action) -> Void

    var body: some View {
        switch action {
        case .openApp(let app, let o):
            AppField(app: app) { set(.openApp($0, o)) }
            Picker(L("If it's already in front"), selection: Binding(get: { o.ifFront }, set: { v in var n = o; n.ifFront = v; set(.openApp(app, n)) })) {
                ForEach(OpenAppOptions.IfFront.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }
            DisclosureGroup(L("Launch options")) {
                Toggle(L("Open a new copy even if it's running"), isOn: Binding(get: { o.newInstance }, set: { v in var n = o; n.newInstance = v; set(.openApp(app, n)) }))
                Toggle(L("Open in the background (hidden)"), isOn: Binding(get: { o.hidden }, set: { v in var n = o; n.hidden = v; set(.openApp(app, n)) }))
                TextField(L("Arguments"), text: Binding(get: { o.arguments.joined(separator: " ") },
                                                         set: { v in var n = o; n.arguments = v.split(separator: " ").map(String.init); set(.openApp(app, n)) }))
            }
        case .appCommand(let target, let verb):
            Picker(L("Do"), selection: Binding(get: { verb }, set: { set(.appCommand(target, $0)) })) {
                ForEach(AppVerb.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }
            TargetField(target: target) { set(.appCommand($0, verb)) }
        case .switchApp(let s):
            Picker("", selection: Binding(get: { s }, set: { set(.switchApp($0)) })) {
                ForEach(AppSwitch.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }
            .labelsHidden()
        case .openFile(let p, let with):
            PathField(path: p, folders: true) { set(.openFile($0, with: with)) }
            OpenWithField(app: with) { set(.openFile(p, with: $0)) }
        case .openFinderSelection(let with):
            OpenWithField(app: with) { set(.openFinderSelection(with: $0)) }
        case .openURL(let u, let with, let bg):
            TokenTextField(label: L("Web address"), text: u, prompt: "https://example.com") { set(.openURL($0, with: with, background: bg)) }
            OpenWithField(app: with) { set(.openURL(u, with: $0, background: bg)) }
            Toggle(L("Open in the background"), isOn: Binding(get: { bg }, set: { set(.openURL(u, with: with, background: $0)) }))
        case .webSearch(let t):
            Picker(L("Search with"), selection: Binding(get: { WebSearches.engines.first { $0.template == t }?.name ?? "custom" },
                                                       set: { n in if let e = WebSearches.engines.first(where: { $0.name == n }) { set(.webSearch(e.template)) } else { set(.webSearch(t)) } })) {
                ForEach(WebSearches.engines, id: \.name) { Text($0.name).tag($0.name) }
                Text(L("Other…")).tag("custom")
            }
            TextField(L("Search address"), text: Binding(get: { t }, set: { set(.webSearch($0)) }))
                .font(.caption)
            Hint(L("Searches for the selected text, or the clipboard when nothing is selected. {query} marks where it goes."))
        case .openSettingsPane(let id):
            Picker(L("Pane"), selection: Binding(get: { id }, set: { set(.openSettingsPane($0)) })) {
                ForEach(SettingsPanes.all, id: \.id) { Text(L($0.name)).tag($0.id) }
            }
        case .setDefaultBrowser(let app):
            AppField(app: app) { set(.setDefaultBrowser($0)) }
            Hint(L("macOS asks you to confirm the change."))
        case .menuItem(let path, let app):
            TextField(L("Menu item"), text: Binding(get: { path.joined(separator: " > ") },
                                                    set: { set(.menuItem(path: MenuPath.parse($0), app: app)) }), prompt: Text("File > New Window"))
            OptionalAppField(label: L("In"), none: L("The front app"), app: app) { set(.menuItem(path: path, app: $0)) }
            Hint(L("Write the menu titles from left to right, separated by >. Works in any app that Accessibility can read."))
        case .contextMenu:
            Hint(L("Right-clicks where the pointer is, which opens that spot's context menu."))
        case .runService(let name):
            TextField(L("Service name"), text: Binding(get: { name }, set: { set(.runService($0)) }), prompt: Text("Make New Sticky Note"))
            Hint(L("Uses the selected text. The name is as shown in the app menu ▸ Services."))
        case .pressKeys(let k):
            KeySendFields(send: k) { set(.pressKeys($0)) }
        case .modifierKeys(let m, let p):
            Picker(L("Do"), selection: Binding(get: { p }, set: { set(.modifierKeys(m, $0)) })) {
                ForEach(ModifierPress.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }
            if p != .releaseAll {
                HStack {
                    ForEach([(ModKind.control, Mods.leftControl), (.option, .leftOption), (.shift, .leftShift), (.command, .leftCommand),
                             (.control, .rightControl), (.option, .rightOption), (.shift, .rightShift), (.command, .rightCommand)], id: \.1.rawValue) { kind, bit in
                        Toggle((bit.rawValue & Mods.rightControl.union(.rightOption).union(.rightShift).union(.rightCommand).rawValue != 0 ? "R" : "L") + kind.glyph,
                               isOn: Binding(get: { m.contains(bit) }, set: { on in var n = m; if on { n.insert(bit) } else { n.remove(bit) }; set(.modifierKeys(n, p)) }))
                            .toggleStyle(.button)
                    }
                }
            }
        case .typeText(let t):
            TokenTextField(label: L("Text to type"), text: t, prompt: "", lines: 1...6) { set(.typeText($0)) }
        case .pasteText(let t):
            TokenTextField(label: L("Text to paste"), text: t, prompt: "", lines: 1...6) { set(.pasteText($0)) }
            Hint(L("Pastes through the clipboard (fast, keeps formatting of long text) and puts your clipboard back afterwards."))
        case .macShortcut(let id):
            Picker(L("Shortcut"), selection: Binding(get: { id }, set: { set(.macShortcut($0)) })) {
                ForEach(MacShortcuts.all, id: \.id) { Text(L($0.name)).tag($0.id) }
            }
            MacShortcutStatus(id: id)
        case .desktop(let n):
            Stepper(String(format: L("Desktop %d"), n), value: Binding(get: { n }, set: { set(.desktop($0)) }), in: 1...9).fixedSize()
            MacShortcutStatus(id: 117 + max(1, min(n, 9)))
        case .command(let c):
            Picker(L("Command"), selection: Binding(get: { c }, set: { set(.command($0)) })) {
                ForEach(StandardCommand.allCases, id: \.self) { Text("\(L($0.label))  \($0.combo.display)").tag($0) }
            }
        case .runShell(let s):
            ScriptFields(run: s, prompt: "open -a Terminal ~", canBackground: true) { set(.runShell($0)) }
        case .appleScript(let s):
            ScriptFields(run: s, prompt: "display dialog \"Hello\"", canBackground: false) { set(.appleScript($0)) }
        case .javaScript(let s):
            ScriptFields(run: s, prompt: "Application('Music').playpause()", canBackground: true) { set(.javaScript($0)) }
        case .runShortcut(let name, let input):
            ShortcutNameField(name: name) { set(.runShortcut(name: $0, input: input)) }
            TokenTextField(label: L("Input (optional)"), text: input, prompt: "{selection}") { set(.runShortcut(name: name, input: $0)) }
        case .automator(let p):
            PathField(path: p, folders: false, types: [UTType(filenameExtension: "workflow") ?? .item]) { set(.automator($0)) }
        case .system(let c):
            Picker(L("Command"), selection: Binding(get: { c }, set: { set(.system($0)) })) {
                ForEach(SystemCommandGroups.categories, id: \.self) { cat in
                    Section(L(cat)) { ForEach(SystemCommand.allCases.filter { $0.category == cat }, id: \.self) { Text(L($0.label)).tag($0) } }
                }
            }
            SystemCommandHint(command: c)
        case .setVolume(let v):
            HStack {
                Slider(value: Binding(get: { Double(v) }, set: { set(.setVolume(Int($0))) }), in: 0...100, step: 5)
                Text("\(v)%").monospacedDigit().frame(width: 44, alignment: .trailing)
            }
        case .audioDevice(let ch):
            AudioFields(choice: ch) { set(.audioDevice($0)) }
        case .music(let m):
            Picker(L("Command"), selection: Binding(get: { m }, set: { set(.music($0)) })) {
                ForEach(MusicCommand.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }
        case .inputSource(let id):
            Picker(L("Switch to"), selection: Binding(get: { id }, set: { set(.inputSource($0)) })) {
                Text(L("The next one")).tag("")
                ForEach(System.inputSources(), id: \.id) { Text($0.name).tag($0.id) }
                if !id.isEmpty && !System.inputSources().contains(where: { $0.id == id }) { Text(id).tag(id) }
            }
        case .keepAwake(let minutes):
            HStack {
                Text(L("For"))
                TextField("", value: Binding(get: { minutes == 0 ? nil : minutes }, set: { set(.keepAwake(minutes: max(0, min($0 ?? 0, 24 * 60)))) }),
                          format: .number, prompt: Text(L("until turned off"))).frame(width: 110).textFieldStyle(.roundedBorder)
                Text(L("minutes"))
            }
            Hint(L("Running it again while it's on goes back to normal sleep."))
        case .wifi(let s):
            Picker("", selection: Binding(get: { s }, set: { set(.wifi($0)) })) { ForEach(Switch.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
        case .setRemap(let f, let t):
            HIDKeyField(label: L("Key"), key: f, target: false) { set(.setRemap(from: $0, to: t)) }
            HIDKeyField(label: L("Becomes"), key: t, target: true, allowNone: true) { set(.setRemap(from: f, to: $0)) }
            Hint(f == t ? L("The same key on both sides removes an earlier action's remap of it.")
                        : L("In effect until a Reset Remaps action runs or the app quits. Choosing the same key on both sides removes it."))
        case .resetActionRemaps:
            Hint(L("Removes every remap that Remap a Key actions made. Remaps in the Key Remapping window stay."))
        case .lockKey(let k, let ch):
            Picker(L("Key"), selection: Binding(get: { k }, set: { set(.lockKey($0, ch)) })) { ForEach(LockKey.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                .fixedSize()
            Picker("", selection: Binding(get: { ch }, set: { set(.lockKey(k, $0)) })) { ForEach(LockChange.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
        case .capsLight(let sw):
            Picker("", selection: Binding(get: { sw }, set: { set(.capsLight($0)) })) { ForEach(Switch.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
            Hint(L("Changes only the light, not Caps Lock itself. macOS may ask to allow Input Monitoring."))
        case .functionKeys(let sw):
            Picker("", selection: Binding(get: { sw }, set: { set(.functionKeys($0)) })) { ForEach(Switch.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
            Hint(L("On: F1, F2… are plain function keys and fn gives brightness, volume and the rest. Off: the other way round."))
        // Advanced keys (M4)
        case .mode(let id, let ch):
            Picker(L("Mode"), selection: Binding(get: { id }, set: { set(.mode($0, ch)) })) {
                ForEach(model.doc.modes) { Text($0.name).tag($0.id) }
                if model.doc.group(id)?.mode.isMode != true { Text(L("Choose a mode")).tag(id) }
            }
            Picker("", selection: Binding(get: { ch }, set: { set(.mode(id, $0)) })) { ForEach(ModeChange.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                .labelsHidden().fixedSize()
            if model.doc.modes.isEmpty { Hint(L("No modes yet: edit a group in the sidebar and set it up as a mode.")) }
            else if ch == .oneShot { Hint(L("The mode's hotkeys work for the next key press only, like a leader key.")) }
        case .repeatLast(let w):
            Picker("", selection: Binding(get: { w }, set: { set(.repeatLast($0)) })) { ForEach(RepeatWhat.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
        case .capsWord(let sw):
            Picker("", selection: Binding(get: { sw }, set: { set(.capsWord($0)) })) { ForEach(Switch.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
            Hint(L("The next word is typed in capitals; - becomes _. Ends with a space or other key, or after the time in Key Remapping › Timing."))
        case .resetSequences:
            Hint(L("Forgets a key sequence or typed text that is under way, so it starts again."))
        case .keyMacro(let m):
            KeyMacroFields(macro: m) { set(.keyMacro($0)) }
        case .virtualKey(let name, let ch):
            Picker(L("Virtual key"), selection: Binding(get: { name }, set: { set(.virtualKey($0, ch)) })) {
                ForEach(model.doc.virtualKeys) { Text($0.name).tag($0.name) }
                if !model.doc.virtualKeys.contains(where: { $0.name == name }) { Text(name.isEmpty ? L("Choose") : name).tag(name) }
            }
            Picker("", selection: Binding(get: { ch }, set: { set(.virtualKey(name, $0)) })) { ForEach(VirtualKeyChange.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
            if model.doc.virtualKeys.isEmpty { Hint(L("Add virtual keys in Key Remapping › Advanced Keys.")) }
        case .showHUD(let t, let style):
            TokenTextField(label: L("Text"), text: t, prompt: L("The hotkey's name")) { set(.showHUD(text: $0, style: style)) }
            Picker(L("Style"), selection: Binding(get: { style }, set: { set(.showHUD(text: t, style: $0)) })) {
                ForEach(HUDStyle.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }
        case .notify(let t, let x, let s, let sound):
            TokenTextField(label: L("Title"), text: t, prompt: L("The hotkey's name")) { set(.notify(title: $0, text: x, subtitle: s, sound: sound)) }
            TokenTextField(label: L("Subtitle"), text: s, prompt: "") { set(.notify(title: t, text: x, subtitle: $0, sound: sound)) }
            TokenTextField(label: L("Message"), text: x, prompt: "") { set(.notify(title: t, text: $0, subtitle: s, sound: sound)) }
            Toggle(L("With sound"), isOn: Binding(get: { sound }, set: { set(.notify(title: t, text: x, subtitle: s, sound: $0)) }))
        case .playSound(let snd):
            HStack {
                Picker(L("Sound"), selection: Binding(get: { snd }, set: { set(.playSound($0)) })) {
                    ForEach(System.systemSounds, id: \.self) { Text($0).tag($0) }
                    if snd.contains("/") { Text((snd as NSString).lastPathComponent).tag(snd) }
                }
                Button(L("File…")) {
                    let p = NSOpenPanel(); p.allowedContentTypes = [.audio]
                    if p.runModal() == .OK, let u = p.url { set(.playSound((u.path as NSString).abbreviatingWithTildeInPath)) }
                }
                Button { _ = System.playSound(snd) } label: { Image(systemName: "play.fill") }.help(L("Listen"))
            }
        case .speak(let t):
            TokenTextField(label: L("Text"), text: t, prompt: "{selection}") { set(.speak($0)) }
        case .delay(let ms):
            MsField(label: L("Wait"), value: ms, zeroMeans: "0") { set(.delay(ms: $0)) }
        case .hotkeysOnOff(let s, let seconds):
            Picker("", selection: Binding(get: { s }, set: { set(.hotkeysOnOff($0, seconds: seconds)) })) {
                Text(L("Switch on/off")).tag(Action.HotkeysSwitch.toggle)
                Text(L("Turn off")).tag(Action.HotkeysSwitch.pause)
                Text(L("Turn on")).tag(Action.HotkeysSwitch.resume)
            }
            .labelsHidden().fixedSize()
            if s == .pause {
                HStack {
                    Text(L("Back on after"))
                    TextField("", value: Binding(get: { seconds == 0 ? nil : seconds }, set: { set(.hotkeysOnOff(s, seconds: max(0, $0 ?? 0))) }),
                              format: .number, prompt: Text(L("never"))).frame(width: 70).textFieldStyle(.roundedBorder)
                    Text(L("seconds"))
                }
            }
        case .setEnabled(let target, let isGroup, let sw):
            Picker(L("Do"), selection: Binding(get: { sw }, set: { set(.setEnabled(target: target, group: isGroup, $0)) })) {
                ForEach(Switch.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }
            Picker(L("What"), selection: Binding(get: { (isGroup ? "g:" : "i:") + target.uuidString },
                                                set: { v in set(.setEnabled(target: UUID(uuidString: String(v.dropFirst(2))) ?? target, group: v.hasPrefix("g:"), sw)) })) {
                Section(L("Groups")) { ForEach(model.doc.groups) { Text($0.name).tag("g:" + $0.id.uuidString) } }
                Section(L("Hotkeys")) { ForEach(model.doc.items) { Text($0.name).tag("i:" + $0.id.uuidString) } }
                if (isGroup ? model.doc.group(target) == nil : model.item(target) == nil) { Text(L("Choose…")).tag((isGroup ? "g:" : "i:") + target.uuidString) }
            }
        case .runItem(let id):
            Picker(L("Hotkey"), selection: Binding(get: { id }, set: { set(.runItem($0)) })) {
                ForEach(model.doc.items) { Text($0.name).tag($0.id) }
                if model.item(id) == nil { Text(L("Choose…")).tag(id) }
            }
        case .fireShortcut(let c):
            RecorderField(display: c.isBlank ? "" : c.display, keepSides: false, hyper: model.doc.settings.hyper,
                          allowModifierOnly: false, host: nil) { r in if case .combo(let cc) = r { set(.fireShortcut(cc)) } }
                .frame(width: 180, height: 24)
            Hint(L("Runs the hotkey that uses this shortcut, as if you had pressed it."))
        case .reloadSettings:
            Hint(L("Reads the settings file again (for edits made in another editor)."))
        case .passThrough:
            Hint(L("Use the “Let the shortcut reach the app too” option instead."))
        // Discoverability (M6)
        case .cheatSheet(let sw):
            Picker("", selection: Binding(get: { sw }, set: { set(.cheatSheet($0)) })) { ForEach(Switch.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
            Hint(L("Shows the shortcuts of the front app, your hotkeys and the system's, in one overlay. Set its look in Settings ▸ Cheat Sheet."))
        case .runByName:
            Hint(L("Opens a search box: type part of a hotkey's name, then press Return to run it."))
        case .palette(let src):
            Picker(L("Show"), selection: Binding(get: { PaletteChoice(src) }, set: { set($0.source(model)) })) {
                ForEach(PaletteChoice.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }
            if case .group(let id) = src {
                Picker(L("Group"), selection: Binding(get: { id }, set: { set(.palette(.group($0))) })) {
                    ForEach(model.doc.groups) { Text($0.name).tag($0.id) }
                    if model.doc.group(id) == nil { Text(L("Choose…")).tag(id) }
                }
            }
            if case .items(let ids) = src {
                ItemChecklist(model: model, chosen: ids) { set(.palette(.items($0))) }
            }
            Hint(L("A small floating window with a button for each hotkey. Click one to run it."))
        case .palettes(let ch):
            Picker("", selection: Binding(get: { ch }, set: { set(.palettes($0)) })) { ForEach(PalettesChange.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                .labelsHidden().fixedSize()
        case .appShortcutsMenu:
            Hint(L("Pops up a menu at the pointer with every menu command of the front app that has a shortcut. Choose one to run it."))
        case .keyViewer(let sw):
            Picker("", selection: Binding(get: { sw }, set: { set(.keyViewer($0)) })) { ForEach(Switch.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
            Hint(L("A window that shows each key as macOS sees it: its name, code, modifiers and the keyboard it came from."))
        case .presenter(let sw):
            Picker("", selection: Binding(get: { sw }, set: { set(.presenter($0)) })) { ForEach(Switch.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
            Hint(L("Shows the shortcuts you press on screen and highlights clicks, for recordings and demos. Set it up in Settings ▸ Cheat Sheet."))
        case .window(let c, let t):
            WindowCommandFields(model: model, command: c, target: t) { nc, nt in set(.window(nc, nt)) }
        case .insertSnippet(let s):
            SnippetInsertFields(model: model, insert: s) { set(.insertSnippet($0)) }
        case .clipboardChange(let ch):
            ClipboardChangeFields(change: ch) { set(.clipboardChange($0)) }
        case .pointer(let p):
            PointerActionFields(model: model, action: p) { set(.pointer($0)) }
        case .switcher(let a):
            SwitcherActionFields(model: model, action: a) { set(.switcher($0)) }
        case .macro(let m):
            MacroActionFields(model: model, action: m) { set(.macro($0)) }
        case .keyClick(let k):
            Picker("", selection: Binding(get: { k }, set: { set(.keyClick($0)) })) { ForEach(KeyClickMode.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                .labelsHidden().fixedSize()
            switch k {
            case .hints: Hint(L("Letters on everything clickable in the front window; type them to click (⇧ right-click, ⌘ double-click, ⌥ move only)."))
            case .scroll: Hint(L("Scroll the front window with the keys set in Settings ▸ Keyboard Clicking; Tab moves to the next area."))
            case .search: Hint(L("Type part of a button, link or menu item's name and press Return."))
            }
        case .app(let a):
            AppCommandFields(model: model, command: a) { set(.app($0)) }
        case .snippetTool(let t):
            Picker("", selection: Binding(get: { t }, set: { set(.snippetTool($0)) })) { ForEach(SnippetTool.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                .labelsHidden().fixedSize()
            switch t {
            case .picker: Hint(L("A search box over your snippets; Return inserts the one chosen."))
            case .phraseMenu: Hint(L("A menu at the pointer with your snippets by group."))
            case .newFromSelection: Hint(L("Select text anywhere, press the hotkey and type an abbreviation: it's saved as a snippet."))
            }
        }
    }
}

// MARK: - Field helpers

struct Hint: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

enum MenuPath {
    static func parse(_ s: String) -> [String] {
        s.components(separatedBy: CharacterSet(charactersIn: ">▸")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

enum SystemCommandGroups {
    static var categories: [String] {
        var seen: [String] = []
        for c in SystemCommand.allCases where !seen.contains(c.category) { seen.append(c.category) }
        return seen
    }
}

/// A text field with a menu that inserts tokens like {selection}.
struct TokenTextField: View {
    let label: String
    let text: String
    let prompt: String
    var lines: ClosedRange<Int> = 1...3
    let set: (String) -> Void
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            TextField(label, text: Binding(get: { text }, set: set), prompt: Text(prompt), axis: .vertical).lineLimit(lines)
            Menu {
                ForEach(Tokens.allCases, id: \.self) { t in Button("{\(t.rawValue)}") { set(text + "{\(t.rawValue)}") } }
            } label: { Image(systemName: "curlybraces") }
                .menuStyle(.borderlessButton).fixedSize()
                .help(L("Insert a placeholder: the selection, the clipboard, today's date…"))
        }
    }
}

struct AppField: View {
    let app: AppRef
    let set: (AppRef) -> Void
    var body: some View {
        HStack {
            AppBadge(app: app)
            Spacer()
            RunningAppsMenu(set: set)
            Button(L("Choose…")) { if let r = AppPicker.pick() { set(r) } }
        }
    }
}

struct AppBadge: View {
    let app: AppRef
    var body: some View {
        HStack(spacing: 6) {
            if let url = app.bundleID.isEmpty ? nil : NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 20, height: 20)
            }
            Text(app.name.isEmpty ? L("No app chosen") : app.name).foregroundStyle(app.name.isEmpty ? .secondary : .primary)
        }
    }
}

struct RunningAppsMenu: View {
    let set: (AppRef) -> Void
    var body: some View {
        Menu(L("Running")) {
            ForEach(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
                        .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }, id: \.processIdentifier) { a in
                Button(a.localizedName ?? "?") { set(AppRef(bundleID: a.bundleIdentifier ?? "", name: a.localizedName ?? "", path: a.bundleURL?.path)) }
            }
        }
        .fixedSize()
    }
}

struct OpenWithField: View {
    let app: AppRef?
    let set: (AppRef?) -> Void
    var body: some View { OptionalAppField(label: L("Open with"), none: L("The default app"), app: app, set: set) }
}

struct OptionalAppField: View {
    let label: String
    let none: String
    let app: AppRef?
    let set: (AppRef?) -> Void
    var body: some View {
        HStack {
            Text(label)
            if let app { AppBadge(app: app) } else { Text(none).foregroundStyle(.secondary) }
            Spacer()
            Menu(L("Change")) {
                Button(none) { set(nil) }
                Divider()
                ForEach(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
                            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }, id: \.processIdentifier) { a in
                    Button(a.localizedName ?? "?") { set(AppRef(bundleID: a.bundleIdentifier ?? "", name: a.localizedName ?? "", path: a.bundleURL?.path)) }
                }
                Divider()
                Button(L("Other App…")) { if let r = AppPicker.pick() { set(r) } }
            }
            .fixedSize()
        }
    }
}

struct TargetField: View {
    let target: AppTarget
    let set: (AppTarget) -> Void
    var body: some View {
        Picker(L("App"), selection: Binding(get: { if case .app = target { return 2 }; return target == .front ? 0 : 1 },
                                           set: { v in set(v == 0 ? .front : v == 1 ? .underPointer : .app(AppRef(bundleID: "", name: ""))) })) {
            Text(L("The front app")).tag(0)
            Text(L("The app under the pointer")).tag(1)
            Text(L("A chosen app")).tag(2)
        }
        if case .app(let a) = target { AppField(app: a) { set(.app($0)) } }
    }
}

struct PathField: View {
    let path: String
    let folders: Bool
    var types: [UTType] = []
    let set: (String) -> Void
    var body: some View {
        HStack {
            TextField(L("Path"), text: Binding(get: { path }, set: set), prompt: Text("~/Documents"))
            Menu {
                ForEach([("~/", L("Home")), ("~/Desktop", L("Desktop")), ("~/Documents", L("Documents")), ("~/Downloads", L("Downloads")), ("/Applications", L("Applications"))], id: \.0) { p, n in
                    Button(n) { set(p) }
                }
            } label: { Image(systemName: "folder") }.menuStyle(.borderlessButton).fixedSize().help(L("Quick picks"))
            Button(L("Choose…")) {
                let panel = NSOpenPanel(); panel.canChooseDirectories = folders; panel.canChooseFiles = true
                if !types.isEmpty { panel.allowedContentTypes = types }
                if panel.runModal() == .OK, let url = panel.url { set((url.path as NSString).abbreviatingWithTildeInPath) }
            }
        }
    }
}

struct KeySendFields: View {
    let send: KeySend
    let set: (KeySend) -> Void
    private func with(_ body: (inout KeySend) -> Void) { var k = send; body(&k); set(k) }

    var body: some View {
        let keys = send.keys.isEmpty ? [Combo.blank] : send.keys
        ForEach(Array(keys.enumerated()), id: \.offset) { i, c in
            HStack {
                RecorderField(display: c.isBlank ? "" : c.display, keepSides: false, hyper: HyperSettings(), allowModifierOnly: false, host: nil) { r in
                    if case .combo(let cc) = r { with { k in if k.keys.isEmpty { k.keys = [cc] } else { k.keys[i] = cc } } }
                }
                .frame(minWidth: 140, maxWidth: 200, minHeight: 24)
                KeyPickerMenu(combo: c) { cc in with { k in if k.keys.isEmpty { k.keys = [cc] } else { k.keys[i] = cc } } }
                if keys.count > 1 {
                    Button { with { $0.keys.remove(at: i) } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
                Spacer()
            }
        }
        HStack {
            Button(L("Add a Key")) { with { $0.keys = keys + [Combo.blank] } }
            Spacer()
            Stepper(send.count == 1 ? L("once") : String(format: L("%d times"), send.count), value: Binding(get: { send.count }, set: { v in with { $0.count = v } }), in: 1...50)
                .fixedSize()
        }
        DisclosureGroup(L("Timing and target")) {
            Picker(L("Keys"), selection: Binding(get: { send.phase }, set: { v in with { $0.phase = v } })) {
                ForEach(KeySend.Phase.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }
            MsField(label: L("Pause between keys"), value: send.gapMs, zeroMeans: "0") { v in with { $0.gapMs = v } }
            MsField(label: L("Hold each key"), value: send.holdMs, zeroMeans: "0") { v in with { $0.holdMs = v } }
            OptionalAppField(label: L("Send to"), none: L("The front app"), app: send.toApp) { a in with { $0.toApp = a } }
            if send.toApp != nil { Hint(L("Keys go to that app even when it's in the background. Some apps only listen when in front.")) }
        }
    }
}

struct ScriptFields: View {
    let run: ScriptRun
    let prompt: String
    let canBackground: Bool
    let set: (ScriptRun) -> Void
    private func with(_ body: (inout ScriptRun) -> Void) { var r = run; body(&r); set(r) }
    var body: some View {
        TokenTextField(label: L("Script"), text: run.script, prompt: prompt, lines: 2...12) { v in with { $0.script = v } }
            .font(.system(.body, design: .monospaced))
        if canBackground {
            Toggle(L("Wait for it to finish before the next action"), isOn: Binding(get: { run.wait }, set: { v in with { $0.wait = v } }))
        }
        Picker(L("Result"), selection: Binding(get: { run.output }, set: { v in with { $0.output = v } })) {
            ForEach(ScriptRun.Output.allCases, id: \.self) { Text(L($0.label)).tag($0) }
        }
    }
}

/// Names of the user's shortcuts, read once from the `shortcuts` tool.
@Observable
final class ShortcutNames {
    static let shared = ShortcutNames()
    private(set) var names: [String] = []
    private var loaded = false
    func load() {
        guard !loaded, !System.selfTest else { return }
        loaded = true
        System.run("/usr/bin/shortcuts", ["list"]) { [weak self] status, out in
            if status == 0 { self?.names = out.split(separator: "\n").map(String.init).sorted() }
        }
    }
}

struct ShortcutNameField: View {
    let name: String
    let set: (String) -> Void
    var body: some View {
        HStack {
            TextField(L("Shortcut name"), text: Binding(get: { name }, set: set))
            Menu {
                ForEach(ShortcutNames.shared.names, id: \.self) { n in Button(n) { set(n) } }
                if ShortcutNames.shared.names.isEmpty { Text(L("No shortcuts found")) }
            } label: { Image(systemName: "list.bullet") }.menuStyle(.borderlessButton).fixedSize()
            Button(L("Open in Shortcuts")) {
                let q = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                if let u = URL(string: name.isEmpty ? "shortcuts://" : "shortcuts://open-shortcut?name=\(q)") { System.open(u) }
            }
        }
        .onAppear { ShortcutNames.shared.load() }
    }
}

struct AudioFields: View {
    let choice: AudioChoice
    let set: (AudioChoice) -> Void
    var body: some View {
        Picker(L("Do"), selection: Binding(get: { choice.kind }, set: { set(AudioChoice($0, choice.device)) })) {
            ForEach(AudioChoice.Kind.allCases, id: \.self) { Text(L($0.label)).tag($0) }
        }
        if choice.kind != .toggleMicMute {
            let devices = System.audioDevices().filter { choice.kind == .input ? $0.input : $0.output }
            Picker(L("Device"), selection: Binding(get: { choice.device }, set: { set(AudioChoice(choice.kind, $0)) })) {
                ForEach(devices, id: \.self) { Text($0.name).tag($0.name) }
                if !devices.contains(where: { $0.name == choice.device }) {
                    Text(choice.device.isEmpty ? L("Choose…") : String(format: L("%@ (not connected)"), choice.device)).tag(choice.device)
                }
            }
        }
    }
}

/// Shows the keys a macOS shortcut has right now, or why it won't work.
struct MacShortcutStatus: View {
    let id: Int
    var body: some View {
        let (combo, why) = MacShortcuts.keys(id, stored: System.symbolicHotkeys())
        if let combo {
            Hint(String(format: L("Presses %@ (your current keys for it in Keyboard Shortcuts)."), combo.display))
        } else if let why {
            HStack {
                Label(L(why), systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                Button(L("Open Keyboard Shortcuts…")) { System.open(.shortcuts) }.font(.caption)
            }
        }
    }
}

struct SystemCommandHint: View {
    let command: SystemCommand
    var body: some View {
        if let id = command.macShortcut {
            MacShortcutStatus(id: id)
        } else if command.confirms {
            Hint(L("Asks before doing it."))
        } else if command == .toggleDarkMode || command == .darkModeOn || command == .darkModeOff || command == .emptyTrash {
            Hint(L("macOS asks once to let Grabwell Hotkeys control it."))
        } else if command == .keyboardCleaner {
            Hint(L("Every key is ignored until you click Done."))
        }
    }
}

enum AppPicker {
    static func pick() -> AppRef? {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        guard panel.runModal() == .OK, let url = panel.url, let b = Bundle(url: url) else { return nil }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        return AppRef(bundleID: b.bundleIdentifier ?? "", name: name, path: url.path)
    }
}


/// Keys tapped with a delay after each; stop and repeat options (H-A5.51).
struct KeyMacroFields: View {
    let macro: KeyMacro
    let set: (KeyMacro) -> Void
    private func with(_ b: (inout KeyMacro) -> Void) { var m = macro; b(&m); set(m) }

    var body: some View {
        ForEach(Array(macro.steps.enumerated()), id: \.offset) { i, s in
            HStack {
                RecorderField(display: s.combo.display, keepSides: false, hyper: HyperSettings(), allowModifierOnly: false, host: MenuTarget.shared.controller?.host) { r in
                    if case .combo(let c) = r { with { if i < $0.steps.count { $0.steps[i].combo = c } } }
                }
                .frame(width: 130, height: 24)
                MsField(label: L("then wait"), value: s.delayMs, zeroMeans: "1") { v in with { if i < $0.steps.count { $0.steps[i].delayMs = v } } }
                Button { with { if i < $0.steps.count { $0.steps.remove(at: i) } } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
            }
        }
        Button(L("Add a Key")) { with { $0.steps.append(KeyMacro.Step(Combo(code: 0))) } }
        Toggle(L("Stop when the trigger is released"), isOn: Binding(get: { macro.cancelOnRelease }, set: { v in with { $0.cancelOnRelease = v } }))
        Toggle(L("Stop when another key is pressed"), isOn: Binding(get: { macro.cancelOnOtherKey }, set: { v in with { $0.cancelOnOtherKey = v } }))
        Toggle(L("Repeat while the trigger is held"), isOn: Binding(get: { macro.repeatWhileHeld }, set: { v in with { $0.repeatWhileHeld = v } }))
    }
}

/// The palette action's source choices.
enum PaletteChoice: String, CaseIterable, Hashable {
    case active, all, group, items
    init(_ s: PaletteSource) {
        switch s { case .activeHotkeys: self = .active; case .allHotkeys: self = .all; case .group: self = .group; case .items: self = .items }
    }
    var label: String {
        switch self {
        case .active: return "The hotkeys that work in the front app"
        case .all: return "All hotkeys"
        case .group: return "One group's hotkeys"
        case .items: return "Chosen hotkeys"
        }
    }
    func source(_ model: AppModel) -> Action {
        switch self {
        case .active: return .palette(.activeHotkeys)
        case .all: return .palette(.allHotkeys)
        case .group: return .palette(.group(model.doc.groups.first?.id ?? UUID()))
        case .items: return .palette(.items([]))
        }
    }
}

/// Ticks hotkeys on and off for a chosen list.
struct ItemChecklist: View {
    let model: AppModel
    let chosen: [UUID]
    let set: ([UUID]) -> Void
    var body: some View {
        DisclosureGroup(String(format: L("%d chosen"), chosen.count)) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(model.doc.items) { it in
                        Toggle(it.name.isEmpty ? L("Untitled") : it.name, isOn: Binding(get: { chosen.contains(it.id) }, set: { on in
                            var n = chosen.filter { $0 != it.id }; if on { n.append(it.id) }; set(n)
                        }))
                    }
                }
            }
            .frame(maxHeight: 160)
        }
    }
}


// MARK: - The app's own commands (M15, H-A5.219)

enum AppCommandTitles {
    static func catalogName(_ a: AppCommand) -> String {
        switch a {
        case .openMain: return "Open the Hotkey Editor"
        case .openSettings: return "Open Settings"
        case .showMenu: return "Show the Menu-Bar Menu"
        case .switchProfile: return "Switch Profile"
        case .nextProfile: return "Next Profile"
        case .exportBackup: return "Save a Full Backup"
        case .checkUpdates: return "Check for Updates"
        case .appearance, .toggleAppearance: return "Our Windows Light or Dark"
        case .help: return "Open Help"
        case .restart: return "Restart Grabwell Hotkeys"
        case .quit: return "Quit Grabwell Hotkeys"
        }
    }
}

struct AppCommandFields: View {
    let model: AppModel
    let command: AppCommand
    let set: (AppCommand) -> Void
    var body: some View {
        Picker("", selection: Binding(get: { kind(command) }, set: { set(sample($0)) })) {
            ForEach(AppCommand.samples.map(kind), id: \.self) { Text(L($0)).tag($0) }
        }
        .labelsHidden().fixedSize()
        switch command {
        case .openSettings(let t):
            Picker(L("Tab"), selection: Binding(get: { t }, set: { set(.openSettings($0)) })) {
                ForEach(SettingsTab.allCases, id: \.self) { Text(L($0.title)).tag($0.rawValue) }
            }
            .fixedSize()
        case .appearance(let a):
            Picker(L("Appearance"), selection: Binding(get: { a }, set: { set(.appearance($0)) })) {
                Text(L("Same as macOS")).tag(HotkeyCore.Settings.Appearance.system)
                Text(L("Light")).tag(HotkeyCore.Settings.Appearance.light)
                Text(L("Dark")).tag(HotkeyCore.Settings.Appearance.dark)
            }
            .fixedSize()
        case .switchProfile(let p):
            Picker(L("Profile"), selection: Binding(get: { p }, set: { set(.switchProfile($0)) })) {
                Text(L("Choose…")).tag("")
                ForEach([model.doc.settings.ship.state.profile] + model.store.otherProfiles(), id: \.self) { Text($0).tag($0) }
            }
            .fixedSize()
        case .restart: Hint(L("The app quits and opens again; hotkeys pause for a moment."))
        case .quit: Hint(L("Hotkeys stop until the app is opened again."))
        default: EmptyView()
        }
    }

    private func kind(_ a: AppCommand) -> String {
        if case .toggleAppearance = a { return "Switch light/dark" }
        if case .appearance = a { return "Set appearance" }
        return a.kindLabel
    }
    private func sample(_ k: String) -> AppCommand { AppCommand.samples.first { kind($0) == k } ?? .openMain }
}
