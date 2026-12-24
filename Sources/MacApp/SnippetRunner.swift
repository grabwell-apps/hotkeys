import AppKit
import HotkeyCore
import SwiftUI

/// What a snippet run knows about how it was set off: the typed match, regex captures, the case to follow and the
/// ending to type after the text.
struct SnippetRunContext {
    var match = ""
    var captures: [String] = []
    var caseStyle: CaseStyle = .asIs
    var after = ""
}

/// Carries out what the engine found (M8): erase what was typed, then run the snippet's item or type the text.
final class SnippetRunner {
    static let shared = SnippetRunner()

    func fire(_ f: SnippetFire, _ c: AppController) {
        switch f.kind {
        case .text(let t):
            erase(f.erase)
            System.type(t)
            c.model.add(.fired, String(format: L("Expanded to “%@”"), t))
        case .items(let fs):
            let items = fs.compactMap { c.model.item($0.item) }
            guard !items.isEmpty else { if !f.swallowed.isEmpty { System.type(f.swallowed) }; return }
            if items.count > 1 || f.ask {
                // Several texts on one abbreviation, or "ask first": a chooser; Esc keeps what was typed (H-A7.15, H-A7.16).
                Chooser.shared.show(items, title: items.count > 1 ? L("Which text?") : L("Insert this?"), run: { [weak self] it in self?.expand(it, f, c) },
                                    cancelled: { if !f.swallowed.isEmpty { System.type(f.swallowed) } })
            } else {
                expand(items[0], f, c)
            }
        }
    }

    func expand(_ it: Item, _ f: SnippetFire, _ c: AppController) {
        erase(f.erase)
        if !f.before.isEmpty { System.type(f.before) }
        let inserts = it.actions.contains { s in
            switch s.action { case .insertSnippet, .typeText, .pasteText: return true; default: return false }
        }
        // Action snippets: the ending goes back at once; text snippets type it after the text.
        if !inserts, !f.after.isEmpty { System.type(f.after) }
        c.runner.run(it, snippet: SnippetRunContext(match: f.match, captures: f.captures, caseStyle: f.caseStyle, after: inserts ? f.after : ""))
    }

    func erase(_ n: Int) {
        guard n > 0 else { return }
        System.post((0..<n).flatMap { _ in [Synth(.down, .code(KeyCodes.delete), []), Synth(.up, .code(KeyCodes.delete), [])] })
    }

    /// Whether a snippet may fire now: not in our own windows or password fields; emoji not in apps with their own.
    static func allowed(emoji: Bool, _ c: AppController) -> Bool {
        let front = System.selfTest ? c.model.testFrontApp : NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if let front, front == (Bundle.main.bundleIdentifier ?? "app.grabwell.hotkeys") { return false }
        if emoji, let front, c.model.doc.settings.snippets.emoji.excludedApps.contains(front) { return false }
        if System.focusedIsSecure() { return false }
        return true
    }
}

// MARK: - Inserting

enum SnippetInserter {
    /// Inserts one Insert Snippet action: fields first, then placeholders, then out by its method and destination.
    static func insert(_ s: SnippetInsert, item: Item, tokens v: [Tokens: String], context: SnippetRunContext?, c: AppController,
                       done: @escaping () -> Void, fail: @escaping (String) -> Void) {
        let fields = SnippetTemplate.fields(s.text)
        let go: ([String: String]) -> Void = { answers in
            var values = SnippetValues()
            values.clipboard = v[.clipboard] ?? System.clipboardText ?? ""
            values.selection = v[.selection] ?? ""
            values.frontApp = v[.frontapp] ?? System.frontApp?.localizedName ?? ""
            values.fields = answers
            values.match = context?.match ?? ""
            values.captures = context?.captures ?? []
            values.caseStyle = context?.caseStyle ?? .asIs
            values.linked = { key in linkedText(key, c.model.doc) }
            if System.selfTest { values.now = SelfTest.snippetNow; values.env = ["USER": "tester"]; values.locale = Locale(identifier: "en_US_POSIX") }
            let after = context?.after ?? ""
            out(s, values: values, after: after, c: c, done: done, fail: fail)
        }
        if fields.isEmpty { return go([:]) }
        FillInPanel.shared.ask(title: item.name, fields: fields) { answers in
            if let answers { go(answers) } else { done() }
        }
    }

    /// Another snippet's text, by abbreviation or name (H-A7.36).
    static func linkedText(_ key: String, _ doc: HotkeyCore.Document) -> String? {
        let hit = doc.items.first { it in it.triggers.contains { t in if case .abbreviation(let a) = t.kind { return a.text == key }; return false } }
            ?? doc.items.first { $0.name == key }
        return hit?.actions.lazy.compactMap { st -> String? in if case .insertSnippet(let s) = st.action { return s.text }; return nil }.first
    }

    static func out(_ s: SnippetInsert, values: SnippetValues, after: String, c: AppController, done: @escaping () -> Void, fail: @escaping (String) -> Void) {
        let pieces = SnippetTemplate.render(s.text, values, literal: s.literal)
        let plain = pieces.compactMap { if case .text(let t) = $0 { return t }; return nil }.joined()
        switch s.destination {
        case .clipboard:
            System.setClipboard(plain: plain, rtf: s.format == .rtf ? s.rtf : nil, html: s.format == .html ? plain : nil)
            return done()
        case .email(let to):
            let body = plain.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            let addr = to.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
            guard let url = URL(string: "mailto:\(addr)?body=\(body)") else { return fail(L("The email couldn't be made.")) }
            System.open([url], with: nil, background: false) { err in if let err { fail(err) } else { done() } }
            return
        case .file(let path):
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            if System.selfTest { System.record("append to \(url.lastPathComponent): \(plain)"); return done() }
            do {
                if s.format == .rtf, let rtf = s.rtf { try rtf.write(to: url) } else {
                    let line = plain + "\n"
                    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try h.close() }
                    else { try line.write(to: url, atomically: true, encoding: .utf8) }
                }
                return done()
            } catch { return fail(error.localizedDescription) }
        case .app(let a):
            System.openApp(a) { err in
                if let err { return fail(err) }
                let wait = System.selfTest ? 0 : 0.4
                DispatchQueue.main.asyncAfter(deadline: .now() + wait) { intoFront(s, pieces: pieces, plain: plain, after: after, c: c, done: done) }
            }
        case .frontApp:
            intoFront(s, pieces: pieces, plain: plain, after: after, c: c, done: done)
        }
    }

    /// Types or pastes into the app in front, then the ending, the cursor move and Return (H-A7.25–H-A7.29).
    static func intoFront(_ s: SnippetInsert, pieces: [SnippetPiece], plain: String, after: String, c: AppController, done: @escaping () -> Void) {
        let settings = c.model.doc.settings.snippets
        var method = s.method
        if method == .type, plain.count > settings.maxTypeLength { method = .paste }
        let finish = {
            if !after.isEmpty { System.type(after) }
            if let back = SnippetTemplate.charactersAfterCursor(pieces), back + after.count > 0 {
                let n = back + after.count
                System.post((0..<n).flatMap { _ in [Synth(.down, .code(123), []), Synth(.up, .code(123), [])] })
            }
            if s.returnAfter { System.post([Synth(.down, .code(KeyCodes.returnKey), []), Synth(.up, .code(KeyCodes.returnKey), [])]) }
            c.host.holdTyping(false)
            done()
        }
        if method == .pasteStyled, s.rtf != nil || s.format == .html {
            System.pasteRich(plain: plain, rtf: s.rtf, html: s.format == .html ? plain : nil)
            return finish()
        }
        let long = plain.count > 40 || pieces.contains { if case .wait = $0 { return true }; return false }
        if settings.holdTyping, long { c.host.holdTyping(true) }
        SnippetTyper.run(pieces[...], paste: method != .type, delayMs: s.keyDelayMs ?? settings.typeDelayMs, c: c, done: finish)
    }
}

/// Sends the pieces one after another: text typed or pasted, keys, waits, clicks, focus and launch (H-A5.56).
enum SnippetTyper {
    static func run(_ rest: ArraySlice<SnippetPiece>, paste: Bool, delayMs: Int, c: AppController, done: @escaping () -> Void) {
        guard let p = rest.first else { return done() }
        let next = { run(rest.dropFirst(), paste: paste, delayMs: delayMs, c: c, done: done) }
        func later(_ seconds: Double) { if System.selfTest { next() } else { DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: next) } }
        switch p {
        case .text(let t):
            if paste { System.paste(t); later(0.25) }
            else if delayMs > 0, t.count > 1 { System.typeSlowly(t, delayMs: delayMs, done: next) }
            else { System.type(t); next() }
        case .key(let k):
            System.post([Synth(.down, k.key, k.mods.concrete), Synth(.up, k.key, k.mods.concrete)])
            later(0.03)
        case .wait(let ms):
            if System.selfTest { System.record("wait \(ms)") }
            later(Double(ms) / 1000)
        case .cursor:
            next()
        case .click:
            System.mouse(0, down: true); System.mouse(0, down: false)
            later(0.05)
        case .focus(let title):
            _ = c.windowManager.run(.state(.bringToFront), .titled(TextMatch(.contains, title), app: nil))
            later(0.2)
        case .launch(let name):
            let ref = name.contains(".") && !name.contains(" ") ? AppRef(bundleID: name, name: name) : AppRef(bundleID: "", name: name, path: "/Applications/\(name).app")
            System.openApp(ref) { _ in later(0.5) }
        }
    }
}

// MARK: - Fill-in snippets (H-A7.32)

@Observable
final class FillInState {
    var fields: [SnippetField] = []
    var answers: [String: String] = [:]
    var title = ""
}

final class FillInPanel: NSObject, NSWindowDelegate {
    static let shared = FillInPanel()
    private var panel: KeyPanel?
    private var reply: (([String: String]?) -> Void)?
    let state = FillInState()

    func ask(title: String, fields: [SnippetField], reply: @escaping ([String: String]?) -> Void) {
        let defaults = SnippetTemplate.defaultAnswers(fields)
        if System.selfTest {
            System.record("fill-in " + fields.map(\.name).joined(separator: ", "))
            var a = defaults
            for (k, v) in SelfTest.fillInAnswers { a[k] = v }
            return reply(SelfTest.fillInCancel ? nil : a)
        }
        state.fields = fields; state.answers = defaults; state.title = title
        self.reply = reply
        let p = panel ?? {
            let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 300), styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
                             backing: .buffered, defer: true)
            p.titlebarAppearsTransparent = true
            p.level = .modalPanel; p.isMovableByWindowBackground = true; p.delegate = self
            return p
        }()
        panel = p
        p.title = title
        p.contentViewController = NSHostingController(rootView: FillInView(state: state, done: { [weak self] ok in self?.finish(ok) }))
        p.center()
        p.makeKeyAndOrderFront(nil)
    }

    private func finish(_ ok: Bool) {
        let r = reply; reply = nil
        panel?.orderOut(nil)
        // The app in front gets its keyboard back before the text goes in.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { r?(ok ? self.state.answers : nil) }
    }
    func windowWillClose(_ notification: Notification) { if reply != nil { finish(false) } }
}

struct FillInView: View {
    @Bindable var state: FillInState
    let done: (Bool) -> Void
    private func bind(_ name: String) -> Binding<String> { Binding(get: { state.answers[name] ?? "" }, set: { state.answers[name] = $0 }) }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(state.title).font(.headline)
            ScrollView {
                Form {
                    ForEach(state.fields, id: \.name) { f in
                        switch f.kind {
                        case .text: TextField(f.name, text: bind(f.name))
                        case .multiline:
                            VStack(alignment: .leading) { Text(f.name); TextEditor(text: bind(f.name)).frame(minHeight: 60).border(.quaternary) }
                        case .choice(let options):
                            Picker(f.name, selection: bind(f.name)) { ForEach(options, id: \.self) { Text($0).tag($0) } }
                        case .check(let text):
                            Toggle(f.name, isOn: Binding(get: { !(state.answers[f.name] ?? "").isEmpty }, set: { state.answers[f.name] = $0 ? text : "" }))
                        }
                    }
                }
            }
            .frame(minHeight: 80, maxHeight: 420)
            HStack {
                Spacer()
                Button(L("Cancel")) { done(false) }.keyboardShortcut(.cancelAction)
                Button(L("Insert")) { done(true) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(minWidth: 360, idealWidth: 420)
    }
}

// MARK: - Picker, menu, quick-add (H-A7.34, H-A9.73, H-A7.41)

enum SnippetTools {
    /// Items with an abbreviation or an Insert Snippet action.
    static func snippets(_ doc: HotkeyCore.Document) -> [Item] {
        doc.items.filter { it in
            it.enabled && (it.triggers.contains { if case .abbreviation = $0.kind { return true }; return false }
                           || it.actions.contains { if case .insertSnippet = $0.action { return true }; return false })
        }
    }
    static func abbreviation(_ it: Item) -> Abbreviation? {
        it.triggers.lazy.compactMap { t -> Abbreviation? in if case .abbreviation(let a) = t.kind { return a }; return nil }.first
    }
    static func text(_ it: Item) -> String {
        it.actions.lazy.compactMap { s -> String? in if case .insertSnippet(let x) = s.action { return x.text }; return nil }.first ?? ""
    }

    static func run(_ t: SnippetTool, _ c: AppController) -> String? {
        switch t {
        case .picker:
            SnippetPicker.shared.show(c)
        case .phraseMenu:
            let menu = phraseMenu(c)
            if System.selfTest { System.record("phrase menu " + menu.items.map(\.title).joined(separator: ", ")); return nil }
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        case .newFromSelection:
            System.copySelection { sel in
                guard let sel, !sel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    Feedback.shared.hud(L("Select some text first"), model: c.model); return
                }
                guard let abbr = System.askText(L("New snippet"), info: String(format: L("Abbreviation for “%@”:"), String(sel.prefix(60))), placeholder: L("e.g. ;sig")),
                      !abbr.isEmpty else { return }
                newSnippet(abbreviation: abbr, text: sel, c.model)
                Feedback.shared.hud(String(format: L("Snippet “%@” saved"), abbr), model: c.model)
            }
        }
        return nil
    }

    /// A pop-up menu of snippets by group (H-A9.73).
    static func phraseMenu(_ c: AppController) -> NSMenu {
        let menu = NSMenu()
        let all = snippets(c.model.doc)
        for g in c.model.doc.groups {
            let its = all.filter { $0.group == g.id }
            guard !its.isEmpty else { continue }
            let sub = NSMenu()
            for it in its {
                let title = it.name + (abbreviation(it).map { "  \($0.readable)" } ?? "")
                sub.addItem(MenuClosureItem(title: title) { insertFromList(it, c) })
            }
            let head = NSMenuItem(title: g.name, action: nil, keyEquivalent: "")
            head.submenu = sub
            menu.addItem(head)
        }
        if menu.items.isEmpty { menu.addItem(NSMenuItem(title: L("No snippets yet"), action: nil, keyEquivalent: "")) }
        return menu
    }

    /// Runs a snippet picked from a list (nothing to erase).
    static func insertFromList(_ it: Item, _ c: AppController) {
        c.runner.run(it, snippet: SnippetRunContext())
    }

    @discardableResult
    static func newSnippet(abbreviation: String, text: String, name: String? = nil, group: UUID? = nil, _ model: AppModel) -> UUID {
        let g = group ?? snippetsGroup(model)
        var it = Item(name: name ?? String(text.prefix(30)).replacingOccurrences(of: "\n", with: " "), group: g)
        it.triggers = [Trigger(.abbreviation(Abbreviation(abbreviation)))]
        it.actions = [ActionStep(.insertSnippet(SnippetInsert(text)))]
        model.change { $0.items.append(it) }
        return it.id
    }

    static func snippetsGroup(_ model: AppModel) -> UUID {
        if let g = model.doc.groups.first(where: { $0.name == L("Snippets") }) { return g.id }
        let id = model.newGroup()
        model.updateGroup(id) { $0.name = L("Snippets"); $0.icon = "text.insert" }
        return id
    }

    /// Adds imported snippets as a new group; returns how many.
    @discardableResult
    static func add(_ list: [ImportedSnippet], groupName: String, options: SnippetOptions = SnippetOptions(), _ model: AppModel) -> Int {
        guard !list.isEmpty else { return 0 }
        let id = model.newGroup()
        model.updateGroup(id) { $0.name = groupName; $0.icon = "text.insert"; $0.snippetDefaults = options }
        model.change { d in
            for s in list {
                var it = Item(name: s.name, group: id)
                it.triggers = [Trigger(.abbreviation(Abbreviation(s.abbreviation)))]
                it.actions = [ActionStep(.insertSnippet(SnippetInsert(s.text)))]
                d.items.append(it)
            }
        }
        return list.count
    }
}

@Observable
final class SnippetPickerState {
    var query = ""
    var index = 0
}

/// A searchable list of snippets to insert one without remembering its abbreviation (H-A7.34).
final class SnippetPicker: NSObject, NSWindowDelegate {
    static let shared = SnippetPicker()
    private var panel: KeyPanel?
    let state = SnippetPickerState()

    static func hits(_ q: String, _ doc: HotkeyCore.Document) -> [Item] {
        let all = SnippetTools.snippets(doc)
        let t = q.trimmingCharacters(in: .whitespaces).lowercased()
        guard !t.isEmpty else { return all }
        return all.filter { it in
            it.name.lowercased().contains(t) || (SnippetTools.abbreviation(it)?.text.lowercased().contains(t) ?? false) || SnippetTools.text(it).lowercased().contains(t)
        }.sorted { a, b in
            let ae = SnippetTools.abbreviation(a)?.text.lowercased() == t, be = SnippetTools.abbreviation(b)?.text.lowercased() == t
            return ae && !be
        }
    }

    func show(_ c: AppController) {
        state.query = ""; state.index = 0
        if System.selfTest { return System.record("snippet picker open") }
        let p = panel ?? {
            let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 340), styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                             backing: .buffered, defer: true)
            p.titleVisibility = .hidden; p.titlebarAppearsTransparent = true
            p.level = .modalPanel; p.isMovableByWindowBackground = true; p.delegate = self
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            return p
        }()
        panel = p
        p.contentViewController = NSHostingController(rootView: SnippetPickerView(state: state, model: c.model) { [weak self] it in
            self?.close()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { SnippetTools.insertFromList(it, c) }
        })
        p.setContentSize(NSSize(width: 520, height: 340))
        p.center()
        p.makeKeyAndOrderFront(nil)
    }
    func close() { panel?.orderOut(nil) }
    func windowDidResignKey(_ notification: Notification) { close() }
}

struct SnippetPickerView: View {
    @Bindable var state: SnippetPickerState
    let model: AppModel
    let pick: (Item) -> Void
    @FocusState private var focused: Bool
    var body: some View {
        let hits = SnippetPicker.hits(state.query, model.doc)
        VStack(spacing: 0) {
            TextField(L("Search snippets"), text: $state.query)
                .textFieldStyle(.plain).font(.title2).padding(14).focused($focused)
                .onSubmit { if hits.indices.contains(state.index) { pick(hits[state.index]) } }
                .onChange(of: state.query) { state.index = 0 }
            Divider()
            if hits.isEmpty {
                Text(L("Nothing matches")).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List(Array(hits.enumerated()), id: \.offset) { i, it in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(it.name)
                                Text(SnippetTools.text(it).replacingOccurrences(of: "\n", with: " ↩ ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            if let a = SnippetTools.abbreviation(it) { Text(a.display).font(.system(.body, design: .monospaced)).foregroundStyle(.secondary) }
                        }
                        .id(i)
                        .listRowBackground(i == state.index ? Color.accentColor.opacity(0.25) : .clear)
                        .contentShape(Rectangle())
                        .onTapGesture { pick(it) }
                    }
                    .onChange(of: state.index) { proxy.scrollTo(state.index) }
                }
            }
            Text(L("Return inserts · Esc closes")).font(.caption).foregroundStyle(.secondary).padding(6)
        }
        .onAppear { focused = true }
        .onKeyPress(.downArrow) { state.index = min(state.index + 1, max(hits.count - 1, 0)); return .handled }
        .onKeyPress(.upArrow) { state.index = max(state.index - 1, 0); return .handled }
        .onExitCommand { SnippetPicker.shared.close() }
    }
}

// MARK: - Clipboard changes (H-A5.148, H-A5.154)

enum ClipboardTools {
    static func apply(_ ch: ClipboardChange, done: @escaping (String?) -> Void) {
        switch ch.target {
        case .selection where ch.op.transformsText:
            System.copySelection { sel in
                guard let sel, !sel.isEmpty else { return done(L("Nothing is selected.")) }
                System.paste(ClipboardChange.transform(sel, ch.op))
                done(nil)
            }
            return
        case .selection where ch.op == .plain || ch.op == .removeFlavours:
            System.copySelection { sel in
                guard let sel, !sel.isEmpty else { return done(L("Nothing is selected.")) }
                System.paste(sel); done(nil)
            }
            return
        default: break
        }
        switch ch.op {
        case .upper, .lower, .title, .sentence, .trim, .oneLine:
            guard let t = System.clipboardText else { return done(L("The clipboard has no text.")) }
            System.setClipboard(plain: ClipboardChange.transform(t, ch.op), rtf: nil, html: nil)
        case .plain, .removeFlavours:
            guard let t = System.clipboardText else { return done(L("The clipboard has no text.")) }
            System.setClipboard(plain: t, rtf: nil, html: nil)
        case .pasteAsPlain:
            guard let t = System.clipboardText else { return done(L("The clipboard has no text.")) }
            System.paste(t)
        case .copyStyle:
            System.post([Synth(.down, .code(8), Mods.leftOption.union(.leftCommand)), Synth(.up, .code(8), Mods.leftOption.union(.leftCommand))])
        case .pasteStyle:
            System.post([Synth(.down, .code(9), Mods.leftOption.union(.leftCommand)), Synth(.up, .code(9), Mods.leftOption.union(.leftCommand))])
        }
        done(nil)
    }
}

// MARK: - System parts

extension System {
    static var testSecureField = false
    static var testText: String?

    /// The focused element is a password field (H-A7.21).
    static func focusedIsSecure() -> Bool {
        if selfTest { return testSecureField }
        guard accessibilityGranted else { return false }
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.1)
        var el: CFTypeRef?
        guard AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &el) == .success, let el else { return false }
        var sub: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el as! AXUIElement, kAXSubroleAttribute as CFString, &sub) == .success else { return false }
        return (sub as? String) == kAXSecureTextFieldSubrole as String
    }

    static func setClipboard(plain: String, rtf: Data?, html: String?) {
        if selfTest { clipboardText = plain; if rtf != nil || html != nil { record("clipboard styled") }; return }
        let pb = NSPasteboard.general
        pb.clearContents()
        if let rtf { pb.setData(rtf, forType: .rtf) }
        if let html { pb.setString(html, forType: .html) }
        pb.setString(plain, forType: .string)
    }

    /// Pastes styled text, then puts the clipboard back (H-A5.53).
    static func pasteRich(plain: String, rtf: Data?, html: String?) {
        if selfTest { return record("paste styled \(plain)") }
        let saved = saveClipboard()
        setClipboard(plain: plain, rtf: rtf, html: html)
        post([Synth(.down, .code(9), [.leftCommand]), Synth(.up, .code(9), [.leftCommand])])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { restoreClipboard(saved) }
    }

    /// Types one character at a time with a pause (H-A7.27).
    static func typeSlowly(_ text: String, delayMs: Int, done: @escaping () -> Void) {
        if selfTest { record("type slowly \(delayMs) \(text)"); return done() }
        var rest = text[...]
        func one() {
            guard let c = rest.first else { return done() }
            rest = rest.dropFirst()
            type(String(c))
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(delayMs) / 1000, execute: one)
        }
        one()
    }

    /// Asks for a line of text; nil when cancelled.
    static func askText(_ message: String, info: String, placeholder: String) -> String? {
        if selfTest { record("ask text \(message)"); return testText }
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = info
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = placeholder
        alert.accessoryView = field
        alert.addButton(withTitle: L("Save")); alert.addButton(withTitle: L("Cancel"))
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue.trimmingCharacters(in: .whitespaces) : nil
    }

    /// macOS's own Text Replacements list (H-A7.3).
    static func systemTextReplacements() -> [[String: Any]] {
        if selfTest { return testTextReplacements }
        return UserDefaults(suiteName: ".GlobalPreferences")?.array(forKey: "NSUserDictionaryReplacementItems") as? [[String: Any]]
            ?? UserDefaults.standard.array(forKey: "NSUserDictionaryReplacementItems") as? [[String: Any]] ?? []
    }
    static var testTextReplacements: [[String: Any]] = []
}
