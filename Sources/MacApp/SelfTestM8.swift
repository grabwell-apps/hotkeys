import AppKit
import SwiftUI
import HotkeyCore

/// M8: text expansion typed through the engine host with real characters: when snippets expand, erasing, endings,
/// cursor, Return, ties and "ask first", fill-ins, dates, linked snippets, destinations and methods, holding typing,
/// where they're blocked, emoji and chords, URL commands, clipboard changes, the picker and menu, quick-add,
/// imports and ready sets, and the windows' layout. Nothing is typed into the Mac: the gateway records it all.
extension SelfTest {
    static let snippetNow = ISO8601DateFormatter().date(from: "2026-12-24T10:00:00Z")!
    static var fillInAnswers: [String: String] = [:]
    static var fillInCancel = false

    /// US layout: character → (key code, shift).
    static let usKeys: [Character: (UInt16, Bool)] = {
        var m: [Character: (UInt16, Bool)] = [:]
        let letters: [(Character, UInt16)] = [("a", 0), ("b", 11), ("c", 8), ("d", 2), ("e", 14), ("f", 3), ("g", 5), ("h", 4), ("i", 34), ("j", 38),
                                              ("k", 40), ("l", 37), ("m", 46), ("n", 45), ("o", 31), ("p", 35), ("q", 12), ("r", 15), ("s", 1), ("t", 17),
                                              ("u", 32), ("v", 9), ("w", 13), ("x", 7), ("y", 16), ("z", 6)]
        for (ch, k) in letters { m[ch] = (k, false); m[Character(ch.uppercased())] = (k, true) }
        let digits: [(Character, UInt16)] = [("1", 18), ("2", 19), ("3", 20), ("4", 21), ("5", 23), ("6", 22), ("7", 26), ("8", 28), ("9", 25), ("0", 29)]
        for (ch, k) in digits { m[ch] = (k, false) }
        m[" "] = (49, false); m["."] = (47, false); m[","] = (43, false); m[";"] = (41, false); m[":"] = (41, true); m["-"] = (27, false)
        m["\n"] = (36, false); m["#"] = (20, true); m["/"] = (44, false)
        return m
    }()

    /// Types text as hardware keys with their characters; returns the key-down decisions.
    @discardableResult
    static func typeKeys(_ host: EngineHost, _ s: String) -> [Decision] {
        var out: [Decision] = []
        for ch in s {
            guard let (code, shift) = usKeys[ch] else { check(false, "no key for \(ch)"); continue }
            let m: Mods = shift ? .leftShift : []
            t += 0.08
            out.append(host.handle(KeyEvent(.down, .code(code), flags: m.cgFlags, time: t, chars: String(ch))))
            t += 0.01
            _ = host.handle(KeyEvent(.up, .code(code), flags: m.cgFlags, time: t, chars: String(ch)))
        }
        return out
    }

    static func runM8(_ c: AppController) {
        let model = c.model, host = c.host
        let globalID = model.doc.groups.first { $0.isGlobal }!.id
        let before = model.doc.items.map(\.id), groupsBefore = model.doc.groups.map(\.id)
        let savedSettings = model.doc.settings.snippets
        model.testFrontApp = "com.apple.TextEdit"
        System.testSecureField = false
        let del = KeyID.code(KeyCodes.delete).glyph, left = KeyID.code(123).glyph, ret = KeyID.code(KeyCodes.returnKey).glyph
        func erased(_ n: Int) -> String { "post " + (0..<n).map { _ in "↓\(del) ↑\(del)" }.joined(separator: " ") }

        @discardableResult
        func snippet(_ abbr: String, _ text: String, name: String? = nil, _ edit: (inout Abbreviation) -> Void = { _ in },
                     insert: (inout SnippetInsert) -> Void = { _ in }) -> UUID {
            var a = Abbreviation(abbr); edit(&a)
            var s = SnippetInsert(text); insert(&s)
            let id = model.newItem(in: globalID)
            model.updateItem(id) { $0.name = name ?? text; $0.triggers = [Trigger(.abbreviation(a))]; $0.actions = [ActionStep(.insertSnippet(s))] }
            return id
        }
        func remove(_ ids: UUID...) { model.change { d in d.items.removeAll { ids.contains($0.id) } } }
        func index(_ s: String) -> Int? { System.recorded.firstIndex { $0.contains(s) } }
        func typed(_ s: String) -> Bool { System.recorded.contains("type \(s)") }
        func act(_ a: Action) { var it = Item(name: "M8", group: globalID); it.actions = [ActionStep(a)]; c.runner.run(it) }
        func setS(_ body: (inout SnippetSettings) -> Void) { model.change { body(&$0.settings.snippets) } }

        begin("M8 expanding")
        let btw = snippet("btw", "by the way")
        let d = typeKeys(host, " btw")
        check(d.last?.pass == false && d.dropLast().allSatisfy(\.pass), "the key that completes an abbreviation is held back, the others reach the app (H-A7.1)")
        expect(erased(2), "b and t are erased (H-A7.1)")
        check(typed("by the way") && (index(erased(2)) ?? 99) < (index("type by the way") ?? -1), "then the text is typed")
        check(model.log.contains { $0.text.contains("by the way") }, "the expansion is in the log")
        System.resetRecorded(); typeKeys(host, " BTW")
        check(typed("BY THE WAY"), "typed in capitals: the text follows (H-A7.12)")
        System.resetRecorded(); typeKeys(host, " Btw")
        check(typed("By the way"), "capitalised: the first letter follows")
        System.resetRecorded(); typeKeys(host, "abtw")
        check(!typed("by the way"), "not inside a word (H-A7.11)")

        let addr = snippet("addr", "1 Main St") { $0.options.expandWhen = .afterEnding }
        System.resetRecorded(); typeKeys(host, " addr")
        check(!typed("1 Main St"), "after an ending: waits (H-A7.9)")
        typeKeys(host, ".")
        expect(erased(4), "the four letters are erased")
        check(typed("1 Main St") && typed(".") && (index("type 1 Main St") ?? 99) < (index("type .") ?? -1),
              "the text, then the ending typed again (H-A7.10)")
        remove(addr)

        let regex = snippet("#(\\d+)", "issue {1}") { $0.regex = true; $0.options.expandWhen = .afterSpace; $0.options.wordStart = .anywhere }
        System.resetRecorded(); typeKeys(host, " #42 ")
        check(typed("issue 42") && typed(" "), "a pattern abbreviation passes what it caught to the text (H-A7.14)")
        remove(regex)

        begin("M8 cursor, Return, keys")
        let cur = snippet("xcur", "<b>{cursor}</b>")
        typeKeys(host, " xcur")
        check(typed("<b>") && typed("</b>"), "the text either side of the cursor")
        expect("post " + (0..<4).map { _ in "↓\(left) ↑\(left)" }.joined(separator: " "), "then ← back over the four characters after it (H-A7.29)")
        remove(cur)
        let enter = snippet("xret", "done", insert: { $0.returnAfter = true })
        System.resetRecorded(); typeKeys(host, " xret")
        check(typed("done"), "the text")
        expect("post ↓\(ret) ↑\(ret)", "and Return after (H-A7.28)")
        remove(enter)
        let keys = snippet("xkey", "a{key:tab}b{wait:200}c")
        System.resetRecorded(); typeKeys(host, " xkey")
        check(typed("a") && typed("b") && typed("c"), "text between keys and waits")
        expect("post ↓⇥ ↑⇥", "a key inside the text (H-A5.56)"); expect("wait 200", "a wait inside it")
        remove(keys)
        let slow = snippet("xslow", "slowly", insert: { $0.keyDelayMs = 30 })
        System.resetRecorded(); typeKeys(host, " xslow")
        expect("type slowly 30 slowly", "typed a key at a time with a pause (H-A7.27)")
        remove(slow)

        begin("M8 ties and asking")
        let tieA = snippet("xdup", "first"), tieB = snippet("xdup", "second")
        Chooser.testPick = 1
        typeKeys(host, " xdup")
        expect("choose ", "two texts on one abbreviation: a chooser (H-A7.16)")
        check(typed("second") && !typed("first"), "the picked one goes in")
        Chooser.testPick = -1
        System.resetRecorded(); typeKeys(host, " xdup")
        check(typed("p") && !typed("first") && !typed("second"), "Esc: the held-back key is typed back, nothing else (H-A7.16)")
        remove(tieA, tieB)
        let asking = snippet("xask", "asked") { $0.options.ask = true }
        Chooser.testPick = nil
        System.resetRecorded(); typeKeys(host, " xask")
        check(System.recorded.contains("choose asked") && !typed("asked"), "ask first: offered, not typed until picked (H-A7.15)")
        remove(asking)
        Chooser.testPick = nil

        begin("M8 fill-ins and placeholders")
        let fill = snippet("xfill", "Dear {field:Name=Sam}, {choice:Tone=thanks|sorry}")
        fillInAnswers = ["Name": "Ann"]
        typeKeys(host, " xfill")
        expect("fill-in Name, Tone", "the questions are asked in order (H-A7.32)")
        check(typed("Dear Ann, thanks"), "the answers and defaults go in")
        fillInCancel = true
        System.resetRecorded(); typeKeys(host, " xfill")
        check(!System.recorded.contains { $0.hasPrefix("type Dear") }, "cancelled: nothing is typed")
        fillInCancel = false; fillInAnswers = [:]
        remove(fill)
        let date = snippet("xdate", "{date:yyyy-MM-dd} {date+1d:yyyy-MM-dd} {env:USER}")
        System.resetRecorded(); typeKeys(host, " xdate")
        check(typed("2026-12-24 2026-12-25 tester"), "dates with offsets and environment values (H-A7.31)")
        remove(date)
        System.clipboardText = "copied"
        let clip = snippet("xclip", "[{clipboard}]")
        System.resetRecorded(); typeKeys(host, " xclip")
        check(typed("[copied]"), "the clipboard placeholder (H-A7.30)")
        remove(clip)
        let linked = snippet("xlink", "{snippet:btw}!")
        System.resetRecorded(); typeKeys(host, " xlink")
        check(typed("by the way!"), "another snippet's text, by its abbreviation (H-A7.36)")
        remove(linked)

        begin("M8 destinations and methods")
        let toClip = snippet("xtoc", "on the clipboard", insert: { $0.destination = .clipboard })
        typeKeys(host, " xtoc")
        check(System.clipboardText == "on the clipboard" && !typed("on the clipboard"), "to the clipboard instead of typing (H-A7.25)")
        remove(toClip)
        let toFile = snippet("xtof", "a line", insert: { $0.destination = .file("~/notes.txt") })
        System.resetRecorded(); typeKeys(host, " xtof")
        expect("append to notes.txt: a line", "appended to a file")
        remove(toFile)
        let toMail = snippet("xtom", "hello there", insert: { $0.destination = .email(to: "a@b.c") })
        System.resetRecorded(); typeKeys(host, " xtom")
        expect("open mailto:a@b.c?body=hello%20there", "into a new email")
        remove(toMail)
        let paste = snippet("xpaste", "pasted text", insert: { $0.method = .paste })
        System.resetRecorded(); typeKeys(host, " xpaste")
        expect("paste pasted text", "pasted instead of typed (H-A7.26)")
        remove(paste)
        let styled = snippet("xsty", "<b>bold</b>", insert: { $0.method = .pasteStyled; $0.format = .html })
        System.resetRecorded(); typeKeys(host, " xsty")
        expect("paste styled <b>bold</b>", "pasted with styles (H-A5.53)")
        remove(styled)
        let long = snippet("xlong", String(repeating: "long text ", count: 6))
        System.resetRecorded(); typeKeys(host, " xlong")
        check((index("hold typing on") ?? 99) < (index("type long text") ?? -1) && (index("type long text") ?? 99) < (index("hold typing off") ?? -1),
              "a long text holds the user's typing until it's in (H-A7.33)")
        setS { $0.maxTypeLength = 20 }
        System.resetRecorded(); typeKeys(host, " xlong")
        expect("paste long text", "longer than the typing limit: pasted")
        setS { $0.maxTypeLength = 5000 }
        remove(long)

        begin("M8 where snippets stay quiet")
        model.testFrontApp = "app.grabwell.hotkeys"
        var dd = typeKeys(host, " btw")
        check(!typed("by the way") && dd.allSatisfy(\.pass), "not in our own windows; the keys pass (H-A7.21)")
        model.testFrontApp = "com.apple.TextEdit"
        System.testSecureField = true
        System.resetRecorded(); dd = typeKeys(host, " btw")
        check(!typed("by the way") && dd.allSatisfy(\.pass), "not in password fields (H-A7.21)")
        System.testSecureField = false
        setS { $0.enabled = false }
        System.resetRecorded(); typeKeys(host, " btw")
        check(!typed("by the way"), "snippets switched off")
        setS { $0.enabled = true }
        let gid = model.newGroup()
        model.updateGroup(gid) { $0.name = "Mail only"; $0.scope = AppScope(.only, [AppRef(bundleID: "com.apple.mail", name: "Mail")]) }
        let scoped = model.newItem(in: gid)
        model.updateItem(scoped) { $0.name = "mail"; $0.triggers = [Trigger(.abbreviation(Abbreviation("xmail")))]; $0.actions = [ActionStep(.insertSnippet(SnippetInsert("in mail")))] }
        System.resetRecorded(); typeKeys(host, " xmail")
        check(!typed("in mail"), "a group for one app: not elsewhere (H-A7.19)")
        model.testFrontApp = "com.apple.mail"; host.reload()
        System.resetRecorded(); typeKeys(host, " xmail")
        check(typed("in mail"), "and in that app it expands")
        model.testFrontApp = "com.apple.TextEdit"; host.reload()

        begin("M8 emoji and chords")
        setS { $0.emoji.enabled = true }
        typeKeys(host, " :smile:")
        expect(erased(6), "the shortcode is erased (H-A7.7)")
        check(typed("😄"), "and the emoji typed")
        model.testFrontApp = "com.tinyspeck.slackmacgap"
        System.resetRecorded(); typeKeys(host, " :smile:")
        check(!typed("😄"), "not in apps with their own shortcodes")
        model.testFrontApp = "com.apple.TextEdit"
        setS { $0.emoji.enabled = false; $0.chords.enabled = true; $0.chords.words = [ChordWord("th", "the")] }
        System.resetRecorded()
        t += 1
        _ = host.handle(KeyEvent(.down, .code(17), time: t, chars: "t")); t += 0.01
        _ = host.handle(KeyEvent(.down, .code(4), time: t, chars: "h")); t += 0.03
        _ = host.handle(KeyEvent(.up, .code(17), time: t, chars: "t")); t += 0.01
        _ = host.handle(KeyEvent(.up, .code(4), time: t, chars: "h"))
        check(System.recorded.contains(erased(2)) && typed("the "), "letters pressed together become a word (H-A7.8)")
        System.resetRecorded(); typeKeys(host, "th")
        check(!typed("the "), "typed one after the other: just letters")
        setS { $0.chords = ChordSettings() }

        begin("M8 scripts by URL")
        let urlItem = model.newItem(in: globalID)
        model.updateItem(urlItem) { $0.name = "Say hi"; $0.actions = [ActionStep(.typeText("hi"))] }
        c.handleURL(URL(string: "grabwell-hotkeys://run?name=Say%20hi")!)
        check(typed("hi"), "run an item by name (H-A7.40)")
        c.handleURL(URL(string: "grabwell-hotkeys://toggle?name=Say%20hi")!)
        check(model.item(urlItem)?.enabled == false, "toggle it off")
        c.handleURL(URL(string: "grabwell-hotkeys://enable?abbreviation=btw")!)
        c.handleURL(URL(string: "grabwell-hotkeys://disable?abbreviation=btw")!)
        check(model.item(btw)?.enabled == false, "a snippet by its abbreviation")
        model.updateItem(btw) { $0.enabled = true }
        System.resetRecorded()
        c.handleURL(URL(string: "grabwell-hotkeys://run?name=Nobody")!)
        expect("hud No hotkey or snippet is called “Nobody”.", "an unknown name says so")
        c.handleURL(URL(string: "grabwell-hotkeys://explode?name=x")!)
        check(model.log.contains { $0.text.contains("Unknown command") }, "an unknown command is logged")
        check(URLCommand(URL(string: "other://run?name=x")!) == nil && URLCommand(URL(string: "grabwell-hotkeys://run")!) == nil,
              "other schemes and missing names are ignored")
        remove(urlItem)

        begin("M8 clipboard actions and tools")
        System.clipboardText = "  some Words  "
        act(.clipboardChange(ClipboardChange(.upper)))
        check(System.clipboardText == "  SOME WORDS  ", "the clipboard in capitals (H-A5.154)")
        act(.clipboardChange(ClipboardChange(.trim)))
        check(System.clipboardText == "SOME WORDS", "trimmed")
        System.testSelection = "make me title"
        System.resetRecorded()
        act(.clipboardChange(ClipboardChange(.title, .selection)))
        expect("paste Make Me Title", "the selection changed in place (H-A5.148)")
        System.resetRecorded()
        act(.clipboardChange(ClipboardChange(.pasteAsPlain)))
        expect("paste SOME WORDS", "paste as plain text")
        System.resetRecorded()
        act(.snippetTool(.picker))
        expect("snippet picker open", "the snippet search (H-A7.34)")
        check(SnippetPicker.hits("btw", model.doc).first?.id == btw, "the exact abbreviation comes first")
        check(SnippetPicker.hits("by the", model.doc).contains { $0.id == btw }, "found by its text too")
        act(.snippetTool(.phraseMenu))
        check(System.recorded.contains { $0.hasPrefix("phrase menu ") && $0.contains(model.doc.groups.first { $0.isGlobal }!.name) },
              "a pop-up menu of snippets by group (H-A9.73)")
        System.testSelection = "Kind regards,\nAnn"; System.testText = ";kr"
        act(.snippetTool(.newFromSelection))
        let kr = model.doc.items.first { SnippetTools.abbreviation($0)?.text == ";kr" }
        check(kr != nil && SnippetTools.text(kr!) == "Kind regards,\nAnn" && model.doc.groups.first { $0.id == kr!.group }?.name == L("Snippets"),
              "a new snippet from the selection, in the Snippets group (H-A7.41)")
        System.testSelection = nil; System.testText = nil
        System.resetRecorded()
        act(.snippetTool(.newFromSelection))
        expect("hud Select some text first", "nothing selected: says so")

        begin("M8 imports and ready sets")
        System.testTextReplacements = [["replace": "omw", "with": "On my way!"], ["shortcut": "ty", "phrase": "Thank you"]]
        SnippetFiles.importSystem(model)
        let tr = model.doc.groups.first { $0.name == L("Text Replacements") }
        check(tr != nil && model.doc.items.filter { $0.group == tr!.id }.count == 2, "macOS Text Replacements imported as a group (H-A7.3)")
        System.resetRecorded(); typeKeys(host, " omw")
        check(typed("On my way!"), "and they expand")
        System.testTextReplacements = []
        SnippetFiles.importSystem(model)
        check(model.log.contains { $0.text.contains("no Text Replacements") }, "none there: says so")
        check(SnippetFiles.parse(Data("abbr,text\nsig,Best wishes\n".utf8), ext: "csv") == [ImportedSnippet("sig", "Best wishes")],
              "a CSV file (H-A10.25)")
        check(SnippetFiles.parse(Data(#"[{"abbreviation":"x1","text":"one"}]"#.utf8), ext: "json").first?.text == "one", "a JSON file")
        check(SnippetFiles.parse(Data("matches:\n  - trigger: \":hi\"\n    replace: \"Hello\"\n".utf8), ext: "yml").first?.abbreviation == ":hi",
              "an espanso file (H-A7.42)")
        check(SnippetImport.exportable(model.doc).contains { $0.abbreviation == "btw" }, "plain snippets can go back to macOS")
        let symbols = SnippetLibrary.sets.first!
        SnippetTools.add(symbols.snippets.map { ImportedSnippet($0.0, $0.1) }, groupName: L(symbols.name), options: symbols.options, model)
        let sg = model.doc.groups.first { $0.name == L(symbols.name) }
        check(sg != nil && model.doc.items.filter { $0.group == sg!.id }.count == symbols.snippets.count && sg!.snippetDefaults == symbols.options,
              "a ready set comes in as a group with its options (H-A7.37)")
        check(SnippetLibrary.sets.count >= 6 && SnippetLibrary.sets.allSatisfy { !$0.snippets.isEmpty }, "every ready set has snippets")

        begin("M8 windows")
        c.windows.showSnippets()
        expect("window snippets", "the Snippets window opens")
        let views: [(String, AnyView)] = [
            ("Snippets window", AnyView(SnippetsView(model: model, controller: c))),
            ("Snippet editor", AnyView(SnippetEditor(model: model, controller: c, id: btw))),
            ("Snippets settings", AnyView(SnippetsSettingsTab(model: model, controller: c))),
            ("Snippet fields", AnyView(Form {
                AbbreviationFields(model: model, abbr: Abbreviation("btw"), groupID: globalID) { _ in }
                SnippetOptionsFields(options: SnippetOptions(), inherited: .standard) { _ in }
                SnippetInsertFields(model: model, insert: SnippetInsert("Hi {field:Name}")) { _ in }
                ClipboardChangeFields(change: ClipboardChange(.upper)) { _ in }
            })),
            ("Fill-in", AnyView(FillInView(state: { let s = FillInState(); s.fields = SnippetTemplate.fields("{field:A} {multiline:B} {choice:C=x|y} {check:D=yes}"); return s }(), done: { _ in }))),
            ("Snippet search", AnyView(SnippetPickerView(state: SnippetPickerState(), model: model) { _ in })),
        ]
        for (name, view) in views {
            let h = NSHostingView(rootView: view.frame(width: 700, height: 600))
            h.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
            h.layoutSubtreeIfNeeded()
            check(h.fittingSize.width > 0, "\(name) lays out")
        }

        // Clean up for the later sections.
        Chooser.testPick = nil; fillInAnswers = [:]; fillInCancel = false
        System.testSecureField = false; System.testText = nil; System.testSelection = nil; System.testTextReplacements = []
        model.change { d in
            d.items.removeAll { !before.contains($0.id) }
            d.groups.removeAll { !groupsBefore.contains($0.id) }
            d.settings.snippets = savedSettings
        }
        model.selectedGroup = nil
        host.engine.snippetReset()
    }
}
