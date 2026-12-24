import AppKit
import HotkeyCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Trigger fields

/// The abbreviation trigger's fields (H-A7.2, H-A7.9–H-A7.14, H-A7.23, H-A7.24).
struct AbbreviationFields: View {
    let model: AppModel
    let abbr: Abbreviation
    let groupID: UUID?
    let set: (Abbreviation) -> Void
    private func b<T>(_ k: WritableKeyPath<Abbreviation, T>) -> Binding<T> { Binding(get: { abbr[keyPath: k] }, set: { v in var a = abbr; a[keyPath: k] = v; set(a) }) }

    var body: some View {
        HStack {
            TextField(L("Abbreviation"), text: b(\.text), prompt: Text(abbr.regex ? L("a pattern, e.g. #(\\d+)") : L("for example ;sig or btw")))
                .font(.body.monospaced())
            Toggle(L("Pattern"), isOn: b(\.regex)).toggleStyle(.checkbox).help(L("A regular expression matched against the end of what was just typed; {match} and {1}… hold what it found."))
        }
        if !abbr.text.isEmpty, abbr.readable != abbr.text { Text(abbr.longForm).font(.caption).foregroundStyle(.secondary) }
        let inherited = (groupID.flatMap { model.doc.group($0)?.snippetDefaults } ?? SnippetOptions()).over(model.doc.settings.snippets.defaults)
        SnippetOptionsFields(options: abbr.options, inherited: inherited) { o in var a = abbr; a.options = o; set(a) }
        HStack {
            Toggle(L("Own ending characters"), isOn: Binding(get: { abbr.endings != nil }, set: { on in var a = abbr; a.endings = on ? model.doc.settings.snippets.endings : nil; set(a) }))
                .toggleStyle(.checkbox).font(.caption)
            if abbr.endings != nil {
                TextField("", text: Binding(get: { abbr.endings ?? "" }, set: { v in var a = abbr; a.endings = v; set(a) })).font(.caption.monospaced())
            }
        }
        Toggle(L("Keep working while hotkeys are paused"), isOn: b(\.keepActiveWhenPaused)).toggleStyle(.checkbox).font(.caption)
    }
}

/// Options with "Default (…)" as the first choice, so a blank one follows the group and the app (H-A7.18).
struct SnippetOptionsFields: View {
    let options: SnippetOptions
    let inherited: SnippetOptions
    let set: (SnippetOptions) -> Void

    private func pick<T: Hashable>(_ label: String, _ k: WritableKeyPath<SnippetOptions, T?>, _ all: [T], _ name: @escaping (T) -> String) -> some View {
        Picker(L(label), selection: Binding(get: { options[keyPath: k] }, set: { v in var o = options; o[keyPath: k] = v; set(o) })) {
            Text(String(format: L("Default (%@)"), inherited[keyPath: k].map { L(name($0)) } ?? "")).tag(T?.none)
            ForEach(all, id: \.self) { Text(L(name($0))).tag(T?.some($0)) }
        }
    }
    private func yesNo(_ label: String, _ k: WritableKeyPath<SnippetOptions, Bool?>) -> some View {
        pick(label, k, [true, false]) { $0 ? "Yes" : "No" }
    }

    var body: some View {
        pick("Expands", \.expandWhen, ExpandWhen.allCases) { $0.label }
        if (options.expandWhen ?? inherited.expandWhen) != .immediately { yesNo("Keep the ending character", \.keepEnding) }
        pick("Where", \.wordStart, WordStart.allCases) { $0.label }
        pick("Case", \.caseMode, CaseMode.allCases) { $0.label }
        yesNo("Ignore accents (é = e)", \.ignoreDiacritics)
        yesNo("Delete the abbreviation", \.erase)
        yesNo("Forget the typing afterwards", \.resetAfter)
        yesNo("Ask before expanding", \.ask)
    }
}

// MARK: - Action fields

/// The Insert Snippet action (H-A5.52–H-A5.56, H-A7.25–H-A7.32).
struct SnippetInsertFields: View {
    let model: AppModel
    let insert: SnippetInsert
    let set: (SnippetInsert) -> Void
    @State private var styled = false
    private func b<T>(_ k: WritableKeyPath<SnippetInsert, T>) -> Binding<T> { Binding(get: { insert[keyPath: k] }, set: { v in var s = insert; s[keyPath: k] = v; set(s) }) }

    static let placeholders: [(String, String)] = [
        ("Clipboard", "{clipboard}"), ("Selected text", "{selection}"), ("Date", "{date}"), ("Date (2026-12-24)", "{date:yyyy-MM-dd}"),
        ("Tomorrow", "{date+1d:yyyy-MM-dd}"), ("Weekday", "{date:EEEE}"), ("Time", "{time}"), ("Date and time", "{datetime}"),
        ("Front app's name", "{frontapp}"), ("Cursor here afterwards", "{cursor}"), ("Ask: text field", "{field:Name=}"),
        ("Ask: several lines", "{multiline:Notes}"), ("Ask: choose one", "{choice:Option=First|Second}"), ("Ask: tick box", "{check:Add=text if ticked}"),
        ("Another snippet", "{snippet:abbreviation}"), ("Environment variable", "{env:USER}"), ("Unicode character", "{U+2603}"),
        ("Pattern match", "{match}"), ("Press a key", "{key:cmd+a}"), ("Wait", "{wait:300}"), ("Click", "{click}"),
        ("Go to a window", "{focus:Title}"), ("Open an app", "{launch:Safari}"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Toggle(L("Styled text"), isOn: Binding(get: { styled || insert.rtf != nil }, set: { on in
                    styled = on
                    if !on { var s = insert; s.rtf = nil; if s.method == .pasteStyled { s.method = .paste }; set(s) }
                })).toggleStyle(.checkbox).font(.caption)
                Spacer()
                Menu(L("Insert Placeholder")) {
                    ForEach(Self.placeholders, id: \.1) { p in Button(L(p.0)) { var s = insert; s.text += p.1; set(s) } }
                }
                .fixedSize()
            }
            if styled || insert.rtf != nil {
                RichTextEditor(rtf: insert.rtf, plain: insert.text) { rtf, plain in
                    var s = insert; s.rtf = rtf; s.text = plain; if s.method == .type { s.method = .pasteStyled }; set(s)
                }
                .frame(minHeight: 90, maxHeight: 220)
                .border(.quaternary)
            } else {
                TextEditor(text: b(\.text)).font(.body.monospaced()).frame(minHeight: 70, maxHeight: 220).border(.quaternary)
            }
        }
        Picker(L("Put it in"), selection: Binding(get: { DestKind(insert.destination) }, set: { k in
            var s = insert
            switch k {
            case .front: s.destination = .frontApp
            case .app: s.destination = .app(AppRef(bundleID: "", name: ""))
            case .clipboard: s.destination = .clipboard
            case .email: s.destination = .email(to: "")
            case .file: s.destination = .file("~/Desktop/Notes.txt")
            }
            set(s)
        })) {
            Text(L("The app in front")).tag(DestKind.front)
            Text(L("A chosen app")).tag(DestKind.app)
            Text(L("The clipboard")).tag(DestKind.clipboard)
            Text(L("A new email")).tag(DestKind.email)
            Text(L("The end of a file")).tag(DestKind.file)
        }
        switch insert.destination {
        case .app(let a):
            OptionalAppField(label: L("App"), none: L("Choose…"), app: a.bundleID.isEmpty ? nil : a) { v in var s = insert; s.destination = .app(v ?? AppRef(bundleID: "", name: "")); set(s) }
        case .email(let to):
            TextField(L("To"), text: Binding(get: { to }, set: { v in var s = insert; s.destination = .email(to: v); set(s) }), prompt: Text(L("optional")))
        case .file(let p):
            TextField(L("File"), text: Binding(get: { p }, set: { v in var s = insert; s.destination = .file(v); set(s) }))
        default: EmptyView()
        }
        if insert.destination == .frontApp || { if case .app = insert.destination { return true }; return false }() {
            Picker(L("How"), selection: b(\.method)) {
                ForEach(SnippetInsert.Method.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }
            if insert.method == .type {
                HStack {
                    Toggle(L("Press key names such as {Return} and {Tab}"), isOn: Binding(get: { !insert.literal }, set: { v in var s = insert; s.literal = !v; set(s) }))
                        .toggleStyle(.checkbox).font(.caption)
                    Spacer()
                    MsField(label: L("Between keys"), value: insert.keyDelayMs ?? model.doc.settings.snippets.typeDelayMs, zeroMeans: L("none")) { v in var s = insert; s.keyDelayMs = v; set(s) }
                }
            }
            Toggle(L("Press Return afterwards"), isOn: b(\.returnAfter)).toggleStyle(.checkbox).font(.caption)
        } else if insert.destination != .frontApp {
            Picker(L("Format"), selection: b(\.format)) { ForEach(SnippetInsert.Format.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
        }
        let fields = SnippetTemplate.fields(insert.text)
        if !fields.isEmpty { Hint(String(format: L("Asks for %@ before inserting."), fields.map(\.name).joined(separator: ", "))) }
    }

    enum DestKind: Hashable {
        case front, app, clipboard, email, file
        init(_ d: SnippetInsert.Destination) {
            switch d {
            case .frontApp: self = .front
            case .app: self = .app
            case .clipboard: self = .clipboard
            case .email: self = .email
            case .file: self = .file
            }
        }
    }
}

/// A styled text editor that keeps RTF and the plain text (H-A5.53, H-A7.2).
struct RichTextEditor: NSViewRepresentable {
    let rtf: Data?
    let plain: String
    let changed: (Data?, String) -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let tv = scroll.documentView as! NSTextView
        tv.isRichText = true
        tv.allowsUndo = true
        tv.usesFontPanel = true
        tv.delegate = context.coordinator
        load(tv)
        return scroll
    }
    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.parent = self
    }
    private func load(_ tv: NSTextView) {
        if let rtf, let s = NSAttributedString(rtf: rtf, documentAttributes: nil) { tv.textStorage?.setAttributedString(s) } else { tv.string = plain }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: RichTextEditor
        init(_ p: RichTextEditor) { parent = p }
        func textDidChange(_ n: Notification) {
            guard let tv = n.object as? NSTextView, let ts = tv.textStorage else { return }
            let data = ts.rtf(from: NSRange(location: 0, length: ts.length), documentAttributes: [:])
            parent.changed(data, tv.string)
        }
    }
}

struct ClipboardChangeFields: View {
    let change: ClipboardChange
    let set: (ClipboardChange) -> Void
    var body: some View {
        Picker(L("Change"), selection: Binding(get: { change.op }, set: { v in var c = change; c.op = v; set(c) })) {
            ForEach(ClipboardChange.Op.allCases, id: \.self) { Text(L($0.label)).tag($0) }
        }
        if change.op.transformsText || change.op == .plain {
            Picker(L("Of"), selection: Binding(get: { change.target }, set: { v in var c = change; c.target = v; set(c) })) {
                ForEach(ClipboardChange.Target.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }
            if change.target == .selection { Hint(L("Copies the selection, changes it and pastes it back.")) }
        }
    }
}

// MARK: - The Snippets window

@Observable
final class SnippetsWindowState {
    var query = ""
    var selected: UUID?
}

struct SnippetsView: View {
    @Bindable var model: AppModel
    let controller: AppController
    @State private var state = SnippetsWindowState()

    private var list: [Item] {
        let all = SnippetTools.snippets(model.doc) + model.doc.items.filter { !$0.enabled && SnippetTools.abbreviation($0) != nil }
        let q = state.query.lowercased()
        let hits = q.isEmpty ? all : all.filter { it in
            it.name.lowercased().contains(q) || (SnippetTools.abbreviation(it).map { $0.text.lowercased().contains(q) || $0.readable.lowercased().contains(q) } ?? false)
                || SnippetTools.text(it).lowercased().contains(q)
        }
        return hits.sorted { ($0.group.uuidString, $0.name) < ($1.group.uuidString, $1.name) }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $state.selected) {
                ForEach(model.doc.groups) { g in
                    let its = list.filter { $0.group == g.id }
                    if !its.isEmpty {
                        Section(g.name) {
                            ForEach(its) { it in
                                HStack {
                                    Text(it.name).lineLimit(1).foregroundStyle(it.enabled ? .primary : .secondary)
                                    Spacer()
                                    if let a = SnippetTools.abbreviation(it) { Text(a.display).font(.callout.monospaced()).foregroundStyle(.secondary).lineLimit(1) }
                                }
                                .tag(it.id)
                            }
                        }
                    }
                }
            }
            .searchable(text: $state.query, placement: .sidebar, prompt: L("Name, abbreviation or text"))
            .navigationSplitViewColumnWidth(min: 240, ideal: 280)
            .toolbar {
                ToolbarItem {
                    Button { state.selected = SnippetTools.newSnippet(abbreviation: "", text: "", name: L("New Snippet"), model) } label: { Image(systemName: "plus") }
                        .help(L("New Snippet"))
                }
                ToolbarItem {
                    Menu {
                        Section(L("Add a ready set")) {
                            ForEach(SnippetLibrary.sets) { set in
                                Button("\(L(set.name)) (\(set.snippets.count))") {
                                    SnippetTools.add(set.snippets.map { ImportedSnippet($0.0, $0.1) }, groupName: L(set.name), options: set.options, model)
                                }
                            }
                        }
                        Section(L("Import")) {
                            Button(L("macOS Text Replacements")) { SnippetFiles.importSystem(model) }
                            Button(L("A File (CSV, JSON, Espanso, .plist)…")) { SnippetFiles.importFile(model) }
                        }
                        Section(L("Export")) {
                            Button(L("For System Settings Text Replacements…")) { SnippetFiles.exportForSystem(model) }
                        }
                    } label: { Image(systemName: "square.and.arrow.down.on.square") }
                    .help(L("Ready sets, import and export"))
                }
            }
        } detail: {
            if let id = state.selected, model.item(id) != nil {
                SnippetEditor(model: model, controller: controller, id: id)
            } else {
                ContentUnavailableView(L("No Snippet Selected"), systemImage: "text.insert",
                                       description: Text(L("Type an abbreviation anywhere and it turns into its text. Add one with +, or a ready set from the menu.")))
            }
        }
    }
}

/// A snippet's own editor: name, abbreviation, text and options in one place.
struct SnippetEditor: View {
    @Bindable var model: AppModel
    let controller: AppController
    let id: UUID

    var body: some View {
        if let it = model.item(id) {
            Form {
                Section {
                    TextField(L("Name"), text: Binding(get: { it.name }, set: { v in model.updateItem(id) { $0.name = v } }))
                    TextField(L("Description"), text: Binding(get: { it.notes }, set: { v in model.updateItem(id) { $0.notes = v } }), axis: .vertical)
                        .lineLimit(1...3)
                    Toggle(L("On"), isOn: Binding(get: { it.enabled }, set: { v in model.updateItem(id) { $0.enabled = v } }))
                    Picker(L("Group"), selection: Binding(get: { it.group }, set: { v in model.updateItem(id) { $0.group = v } })) {
                        ForEach(model.doc.groups) { Text($0.name).tag($0.id) }
                    }
                }
                Section(L("Abbreviation")) {
                    if let ti = it.triggers.firstIndex(where: { if case .abbreviation = $0.kind { return true }; return false }),
                       case .abbreviation(let a) = it.triggers[ti].kind {
                        AbbreviationFields(model: model, abbr: a, groupID: it.group) { na in model.updateItem(id) { $0.triggers[ti].kind = .abbreviation(na) } }
                    } else {
                        Button(L("Add an Abbreviation")) { model.updateItem(id) { $0.triggers.append(Trigger(.abbreviation(Abbreviation("")))) } }
                    }
                }
                Section(L("Text")) {
                    if let ai = it.actions.firstIndex(where: { if case .insertSnippet = $0.action { return true }; return false }),
                       case .insertSnippet(let s) = it.actions[ai].action {
                        SnippetInsertFields(model: model, insert: s) { ns in model.updateItem(id) { $0.actions[ai].action = .insertSnippet(ns) } }
                    } else {
                        Text(L("This snippet runs actions instead of typing text.")).foregroundStyle(.secondary)
                    }
                    if it.actions.count > 1 || !it.actions.contains(where: { if case .insertSnippet = $0.action { return true }; return false }) {
                        Hint(String(format: L("Also runs %d other actions: edit them in the main window."), it.actions.filter { if case .insertSnippet = $0.action { return false }; return true }.count))
                    }
                }
                let problems = SnippetCheck.problems(it, in: model.doc, settings: model.doc.settings.snippets)
                if !problems.isEmpty {
                    Section { ForEach(problems, id: \.self) { Label(L($0), systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } }
                }
                Section {
                    HStack {
                        Button(L("Try It")) { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { SnippetTools.insertFromList(it, controller) } }
                            .help(L("Inserts it into the app you switch to within 2 seconds"))
                        Button(L("Edit Actions in the Main Window")) { model.selectedItem = id; controller.windows.showMain() }
                        Spacer()
                        Button(L("Delete"), role: .destructive) { model.delete(Set([id])) }
                    }
                }
            }
            .formStyle(.grouped)
        }
    }
}

enum SnippetFiles {
    static func importSystem(_ model: AppModel) {
        let list = SnippetImport.textReplacements(System.systemTextReplacements())
        if list.isEmpty { model.add(.info, L("macOS has no Text Replacements to import (or they couldn't be read).")); return }
        let n = SnippetTools.add(list, groupName: L("Text Replacements"), model)
        model.add(.info, String(format: L("Imported %d Text Replacements."), n))
    }

    static func importFile(_ model: AppModel) {
        guard !System.selfTest else { return }
        let p = NSOpenPanel()
        p.allowedContentTypes = [.commaSeparatedText, .tabSeparatedText, .plainText, .json, .propertyList, UTType(filenameExtension: "yml") ?? .plainText,
                                 UTType(filenameExtension: "yaml") ?? .plainText]
        p.allowsOtherFileTypes = true
        guard p.runModal() == .OK, let url = p.url, let data = try? Data(contentsOf: url) else { return }
        let list = parse(data, ext: url.pathExtension.lowercased())
        if list.isEmpty { model.add(.failed, L("No snippets were found in that file.")); return }
        let n = SnippetTools.add(list, groupName: url.deletingPathExtension().lastPathComponent, model)
        model.add(.info, String(format: L("Imported %d snippets."), n))
    }

    /// By the file's kind (H-A7.42, H-A10.25).
    static func parse(_ data: Data, ext: String) -> [ImportedSnippet] {
        switch ext {
        case "json": return SnippetImport.json(data) ?? []
        case "plist": return SnippetImport.textReplacementsPlist(data) ?? []
        case "yml", "yaml": return SnippetImport.espanso(String(decoding: data, as: UTF8.self))
        default:
            if let j = SnippetImport.json(data), !j.isEmpty { return j }
            if let p = SnippetImport.textReplacementsPlist(data), !p.isEmpty { return p }
            let text = String(decoding: data, as: UTF8.self)
            return text.contains("trigger:") ? SnippetImport.espanso(text) : SnippetImport.csv(text)
        }
    }

    static func exportForSystem(_ model: AppModel) {
        let list = SnippetImport.exportable(model.doc)
        guard !System.selfTest, let data = SnippetImport.textReplacementsExport(list) else { return }
        let p = NSSavePanel()
        p.nameFieldStringValue = "Text Replacements.plist"
        p.message = L("Drag the saved file into System Settings › Keyboard › Text Replacements.")
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try data.write(to: url); model.add(.info, String(format: L("Exported %d snippets."), list.count)) } catch { model.add(.failed, error.localizedDescription) }
    }
}

// MARK: - Settings › Snippets

struct SnippetsSettingsTab: View {
    @Bindable var model: AppModel
    let controller: AppController
    private var s: SnippetSettings { model.doc.settings.snippets }
    private func bind<T>(_ k: WritableKeyPath<SnippetSettings, T>) -> Binding<T> {
        Binding(get: { model.doc.settings.snippets[keyPath: k] }, set: { v in model.change { $0.settings.snippets[keyPath: k] = v } })
    }

    var body: some View {
        Form {
            Section {
                Toggle(L("Expand snippets"), isOn: bind(\.enabled))
                Button(L("Open Snippets…")) { controller.windows.showSnippets() }
            }
            Section(L("Defaults for every snippet")) {
                SnippetOptionsFields(options: s.defaults, inherited: SnippetOptions.standard) { o in model.change { $0.settings.snippets.defaults = o } }
                TextField(L("Ending characters"), text: bind(\.endings)).font(.body.monospaced())
                Toggle(L("Space, Tab and Return end abbreviations too"), isOn: bind(\.spaceTabReturn))
            }
            Section(L("Forget what was typed")) {
                Toggle(L("On a mouse click"), isOn: bind(\.resetOnClick))
                Toggle(L("On ⇧Space"), isOn: bind(\.resetOnShiftSpace))
                Text(L("Arrow keys, Page Up/Down, Home/End, Esc, ⌘ and ⌃ shortcuts and switching apps always do."))
                    .font(.caption).foregroundStyle(.secondary)
                Toggle(L("Modifier taps count inside abbreviations (em⇧)"), isOn: bind(\.modifierTaps))
            }
            Section(L("Typing")) {
                Stepper(String(format: L("Pause between typed keys: %d ms"), s.typeDelayMs), value: bind(\.typeDelayMs), in: 0...200, step: 5)
                Toggle(L("Hold back what I type while a long text goes in"), isOn: bind(\.holdTyping))
                Stepper(String(format: L("Paste instead of typing above %d characters"), s.maxTypeLength), value: bind(\.maxTypeLength), in: 200...20000, step: 200)
                Text(L("Never in password fields or under Secure Input, and never in Grabwell Hotkeys's own windows."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle(L("Emoji shortcodes such as :smile:"), isOn: bind(\.emoji.enabled))
                if s.emoji.enabled {
                    HStack {
                        TextField(L("Starts with"), text: bind(\.emoji.left)).frame(width: 120)
                        TextField(L("Ends with"), text: bind(\.emoji.right)).frame(width: 120)
                    }
                    TextField(L("Not in (bundle IDs, comma-separated)"), text: Binding(get: { s.emoji.excludedApps.joined(separator: ", ") }, set: { v in
                        model.change { $0.settings.snippets.emoji.excludedApps = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
                    })).font(.caption)
                }
            } header: { Text(L("Emoji")) } footer: {
                Text(String(format: L("%d shortcodes, e.g. :heart: :thumbsup: :tada:."), EmojiShortcodes.table.count)).font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle(L("Letters pressed together type a word"), isOn: bind(\.chords.enabled))
                if s.chords.enabled {
                    Stepper(String(format: L("All keys within %d ms"), s.chords.deadlineMs), value: bind(\.chords.deadlineMs), in: 10...200, step: 5)
                    Stepper(String(format: L("Only after %d ms without typing"), s.chords.idleMs), value: bind(\.chords.idleMs), in: 0...2000, step: 50)
                    Toggle(L("Add a space after the word"), isOn: bind(\.chords.addSpace))
                    ForEach(Array(s.chords.words.enumerated()), id: \.offset) { i, w in
                        HStack {
                            TextField(L("Letters"), text: Binding(get: { w.letters }, set: { v in model.change { $0.settings.snippets.chords.words[i].letters = v } })).frame(width: 90)
                            Text("→")
                            TextField(L("Word"), text: Binding(get: { w.word }, set: { v in model.change { $0.settings.snippets.chords.words[i].word = v } }))
                            Button { model.change { $0.settings.snippets.chords.words.remove(at: i) } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                        }
                    }
                    Button(L("Add a Word")) { model.change { $0.settings.snippets.chords.words.append(ChordWord("", "")) } }
                }
            } header: { Text(L("Chorded words")) } footer: {
                Text(L("For example T and H pressed at the same moment type “the”. The letters' order doesn't matter."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
