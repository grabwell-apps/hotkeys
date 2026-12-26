import XCTest
@testable import HotkeyCore

/// M8: abbreviations (when they expand, case, diacritics, regex, word start, endings, longest and ties, resets),
/// emoji shortcodes, chorded words, modifier taps, pausing, templates and fields, imports and checks.
final class SnippetTests: XCTestCase {
    var doc = Document.fresh()
    var engine = Engine()
    var t: TimeInterval = 100
    var held: [Decision] = []

    /// US layout: character → (key code, shift).
    static let us: [Character: (UInt16, Bool)] = {
        var m: [Character: (UInt16, Bool)] = [:]
        let letters: [(Character, UInt16)] = [("a", 0), ("b", 11), ("c", 8), ("d", 2), ("e", 14), ("f", 3), ("g", 5), ("h", 4), ("i", 34), ("j", 38),
                                              ("k", 40), ("l", 37), ("m", 46), ("n", 45), ("o", 31), ("p", 35), ("q", 12), ("r", 15), ("s", 1), ("t", 17),
                                              ("u", 32), ("v", 9), ("w", 13), ("x", 7), ("y", 16), ("z", 6)]
        for (c, k) in letters { m[c] = (k, false); m[Character(c.uppercased())] = (k, true) }
        let digits: [(Character, UInt16)] = [("1", 18), ("2", 19), ("3", 20), ("4", 21), ("5", 23), ("6", 22), ("7", 26), ("8", 28), ("9", 25), ("0", 29)]
        for (c, k) in digits { m[c] = (k, false) }
        m[" "] = (49, false); m["."] = (47, false); m[","] = (43, false); m[";"] = (41, false); m[":"] = (41, true); m["-"] = (27, false)
        m["\n"] = (36, false); m["\t"] = (48, false); m["!"] = (18, true); m["/"] = (44, false); m["é"] = (14, false); m["_"] = (27, true); m["#"] = (20, true)
        return m
    }()

    func reload() { engine.load(doc, timing: Timing()) }

    /// Types text; returns the snippet fires and remembers each key's decision.
    @discardableResult func type(_ s: String, gap: TimeInterval = 0.08) -> [SnippetFire] {
        var out: [SnippetFire] = []
        held = []
        for ch in s {
            guard let (code, shift) = Self.us[ch] else { XCTFail("no key for \(ch)"); continue }
            let m: Mods = shift ? .leftShift : []
            t += gap
            let d = engine.handle(KeyEvent(.down, .code(code), flags: m.cgFlags, time: t, chars: String(ch)))
            held.append(d)
            out += fires(d)
            t += 0.01
            let u = engine.handle(KeyEvent(.up, .code(code), flags: m.cgFlags, time: t, chars: String(ch)))
            out += fires(u)
        }
        return out
    }
    func key(_ code: UInt16, _ m: Mods = []) -> Decision {
        t += 0.05
        let d = engine.handle(KeyEvent(.down, .code(code), flags: m.cgFlags, time: t))
        t += 0.01
        _ = engine.handle(KeyEvent(.up, .code(code), flags: m.cgFlags, time: t))
        return d
    }
    func fires(_ d: Decision) -> [SnippetFire] { d.commands.compactMap { if case .snippet(let f) = $0 { return f }; return nil } }

    @discardableResult
    func snippet(_ abbr: String, _ text: String, _ edit: (inout Abbreviation) -> Void = { _ in }) -> UUID {
        var a = Abbreviation(abbr); edit(&a)
        var it = Item(name: text, group: doc.groups[0].id)
        it.triggers = [Trigger(.abbreviation(a))]
        it.actions = [ActionStep(.insertSnippet(SnippetInsert(text)))]
        doc.items.append(it)
        return it.id
    }
    func items(_ f: SnippetFire?) -> [UUID] { if case .items(let fs) = f?.kind { return fs.map(\.item) }; return [] }

    // MARK: Matching

    func testImmediateExpansionHoldsBackTheLastKey() {
        let id = snippet("btw", "by the way"); reload()
        XCTAssertTrue(engine.needsTap, "snippets need the listener")
        let f = type("so btw").last
        XCTAssertEqual(items(f), [id])
        XCTAssertEqual(f?.erase, 2, "b and t reached the app; w was held back")
        XCTAssertEqual(f?.swallowed, "w")
        XCTAssertFalse(held.last!.pass, "the key that completed it is held back (H-A7.1)")
        XCTAssertTrue(held[held.count - 2].pass)
    }

    func testLongPauseForgetsWhatWasTyped() {
        let id = snippet("btw", "by the way"); reload()
        type(" b"); t += 6
        XCTAssertTrue(type("tw").isEmpty, "after a pause over 5 s the earlier letters are forgotten (H-A12.36)")
        type(" b"); t += 2
        XCTAssertEqual(items(type("tw").last), [id], "a short pause keeps them")
    }

    func testAfterEndingAndKeepTheEnding() {
        snippet("addr", "1 Main St") { $0.options.expandWhen = .afterEnding }
        reload()
        XCTAssertTrue(type("addr").isEmpty, "waits for an ending character (H-A7.9)")
        let f = type(".").first
        XCTAssertEqual(f?.erase, 4)
        XCTAssertEqual(f?.after, ".", "the ending is typed again after (H-A7.10)")
        doc.items[0].triggers[0].kind = .abbreviation({ var a = Abbreviation("addr"); a.options.expandWhen = .afterSpace; a.options.keepEnding = false; return a }())
        reload()
        XCTAssertTrue(type("addr.").isEmpty, "only a space ends it")
        let g = type(" addr ").last
        XCTAssertEqual(g?.after, "", "the final space dropped when not kept")
    }

    func testWordStartAndAnywhere() {
        snippet("ty", "thank you"); reload()
        XCTAssertTrue(type("pretty").isEmpty, "inside a word: no (H-A7.11)")
        XCTAssertEqual(type(" ty").count, 1, "after a space: yes")
        doc.items[0].triggers[0].kind = .abbreviation({ var a = Abbreviation("ty"); a.options.wordStart = .anywhere; return a }())
        reload()
        XCTAssertEqual(type(" pretty").count, 1, "anywhere")
    }

    func testCaseModesAndDiacritics() {
        snippet("btw", "by the way"); reload()
        XCTAssertEqual(type(" BTW").last?.caseStyle, .upper, "typed in capitals: capitals (H-A7.12)")
        XCTAssertEqual(type(" Btw").last?.caseStyle, .capitalized)
        XCTAssertEqual(type(" btw").last?.caseStyle, .asIs)
        doc.items[0].triggers[0].kind = .abbreviation({ var a = Abbreviation("btw"); a.options.caseMode = .match; return a }())
        reload()
        XCTAssertTrue(type(" BTW").isEmpty, "case must match")
        doc.items = []
        snippet("cafe", "café au lait") { $0.options.ignoreDiacritics = true }
        reload()
        XCTAssertEqual(type(" café").count, 1, "é = e when diacritics are ignored (H-A7.13)")
    }

    func testRegexAbbreviations() {
        snippet("#(\\d+)", "issue {1}") { $0.regex = true; $0.options.expandWhen = .afterSpace; $0.options.wordStart = .anywhere }
        reload()
        let f = type(" #42 ").last
        XCTAssertEqual(f?.captures, ["42"], "the match is available to the snippet (H-A7.14)")
        XCTAssertEqual(f?.match, "#42")
        XCTAssertEqual(f?.erase, 3)
    }

    func testLongestWinsAndTiesAsk() {
        let short = snippet("ad", "short"), long = snippet("bad", "long")
        _ = short
        reload()
        XCTAssertEqual(items(type(" bad").last), [long], "the longest wins (H-A7.15)")
        let other = snippet("bad", "other"); reload()
        XCTAssertEqual(Set(items(type(" bad").last)), [long, other], "equal: both offered (H-A7.16)")
    }

    func testBufferResets() {
        snippet("btw", "by the way"); reload()
        type(" bt")
        _ = key(124)  // →
        XCTAssertTrue(type("w").isEmpty, "arrow keys forget what was typed (H-A7.20)")
        type(" bt"); _ = key(8, .leftCommand)
        XCTAssertTrue(type("w").isEmpty, "a ⌘ shortcut too")
        type(" bt"); _ = engine.mouseDown(time: t)
        XCTAssertTrue(type("w").isEmpty, "a click too")
        type(" btx"); _ = key(51)
        XCTAssertEqual(type("w").count, 1, "backspace takes back one character")
        type(" bt"); engine.snippetReset()
        XCTAssertTrue(type("w").isEmpty, "app switch")
    }

    func testResetAfterAndNotErasing() {
        snippet("11", "eleven") { $0.options.wordStart = .anywhere }
        reload()
        XCTAssertEqual(type(" 1111").count, 2, "forgotten after each expansion (H-A7.17)")
        doc.items[0].triggers[0].kind = .abbreviation({ var a = Abbreviation("11"); a.options.wordStart = .anywhere; a.options.resetAfter = false; return a }())
        reload()
        XCTAssertEqual(type(" 1111").count, 3, "kept: overlapping matches fire again")
        doc.items = []
        snippet(",d.", "x") { $0.options.erase = false; $0.options.wordStart = .anywhere }
        reload()
        let g = type(" ,d.").last
        XCTAssertEqual(g?.erase, 0, "not erased (H-A7.24)")
        XCTAssertEqual(g?.before, ".", "the held-back key is typed back first")
    }

    func testOursAndRepeatsAreIgnored() {
        snippet("btw", "by the way"); reload()
        type(" bt")
        t += 0.05
        _ = engine.handle(KeyEvent(.down, .code(13), time: t, origin: .ours, chars: "w"))
        XCTAssertTrue(fires(engine.handle(KeyEvent(.down, .code(13), time: t + 0.01, origin: .ours, chars: "w"))).isEmpty, "our own typing never sets one off (H-A7.22)")
    }

    func testPausedOnlyKeepActive() {
        snippet("btw", "by the way"); snippet("omw", "on my way") { $0.keepActiveWhenPaused = true }
        reload()
        engine.enabled = false
        XCTAssertTrue(type(" btw").isEmpty, "paused with hotkeys (H-A7.23)")
        XCTAssertEqual(type(" omw").count, 1, "unless kept active")
        engine.enabled = true
        doc.settings.snippets.enabled = false; reload()
        XCTAssertTrue(type(" omw").isEmpty, "snippets switched off")
        XCTAssertFalse(engine.needsTap)
    }

    func testScopesAndGroupDefaults() {
        let g = doc.groups[0].id
        doc.groups[0].snippetDefaults.expandWhen = .afterSpace
        snippet("sig", "Best wishes"); reload()
        XCTAssertTrue(type(" sig").isEmpty, "the group's default applies (H-A7.18)")
        XCTAssertEqual(type(" ").count, 1)
        doc.items[0].triggers[0].kind = .abbreviation({ var a = Abbreviation("sig"); a.options.expandWhen = .immediately; return a }())
        reload()
        XCTAssertEqual(type(" sig").count, 1, "the snippet's own beats the group's")
        _ = g
    }

    func testModifierTaps() {
        snippet("em⇧", "emphasis") { $0.options.wordStart = .anywhere }
        reload()
        type(" em")
        t += 0.05; _ = engine.handle(KeyEvent(.flags, .code(56), flags: Mods.leftShift.cgFlags, time: t))
        t += 0.05; let d = engine.handle(KeyEvent(.flags, .code(56), flags: 0, time: t))
        let f = fires(d).first
        XCTAssertNotNil(f, "a tap of ⇧ counts inside the abbreviation (H-A3.29)")
        XCTAssertEqual(f?.erase, 2, "only e and m reached the app")
        XCTAssertEqual(f?.before, "")
        doc.settings.snippets.modifierTaps = false; reload()
        type(" em")
        t += 0.05; _ = engine.handle(KeyEvent(.flags, .code(56), flags: Mods.leftShift.cgFlags, time: t))
        t += 0.05; XCTAssertTrue(fires(engine.handle(KeyEvent(.flags, .code(56), flags: 0, time: t))).isEmpty, "switched off")
    }

    func testEmojiShortcodes() {
        doc.settings.snippets.emoji.enabled = true; reload()
        let f = type(" :smile:").last
        XCTAssertEqual(f?.kind, .text("😄"), "(H-A7.35)")
        XCTAssertEqual(f?.erase, 6, "“:smile” reached the app; the closing colon was held back")
        XCTAssertTrue(type(" :nosuchname:").isEmpty)
        doc.settings.snippets.emoji.left = ";"; doc.settings.snippets.emoji.right = ";"; reload()
        XCTAssertEqual(type(" ;fire;").last?.kind, .text("🔥"), "own delimiters")
    }

    func testChordedWords() {
        doc.settings.snippets.chords.enabled = true
        doc.settings.snippets.chords.words = [ChordWord("th", "the"), ChordWord("ab", "about")]
        reload()
        // t and h down together, then both up.
        t += 1
        _ = engine.handle(KeyEvent(.down, .code(17), time: t, chars: "t"))
        _ = engine.handle(KeyEvent(.down, .code(4), time: t + 0.02, chars: "h"))
        _ = engine.handle(KeyEvent(.up, .code(17), time: t + 0.05, chars: "t"))
        let d = engine.handle(KeyEvent(.up, .code(4), time: t + 0.06, chars: "h"))
        XCTAssertEqual(fires(d).first?.kind, .text("the "), "letters pressed together type the word (H-A7.8)")
        XCTAssertEqual(fires(d).first?.erase, 2)
        // Rolled typing: h goes up before t comes down.
        t += 1
        _ = engine.handle(KeyEvent(.down, .code(17), time: t, chars: "t"))
        _ = engine.handle(KeyEvent(.up, .code(17), time: t + 0.03, chars: "t"))
        _ = engine.handle(KeyEvent(.down, .code(4), time: t + 0.04, chars: "h"))
        XCTAssertTrue(fires(engine.handle(KeyEvent(.up, .code(4), time: t + 0.06, chars: "h"))).isEmpty, "not held together: no chord")
        // Too slow.
        t += 1
        _ = engine.handle(KeyEvent(.down, .code(0), time: t, chars: "a"))
        _ = engine.handle(KeyEvent(.down, .code(11), time: t + 0.2, chars: "b"))
        _ = engine.handle(KeyEvent(.up, .code(0), time: t + 0.25, chars: "a"))
        XCTAssertTrue(fires(engine.handle(KeyEvent(.up, .code(11), time: t + 0.26, chars: "b"))).isEmpty, "past the deadline")
    }

    func testEndingsCanBeOwnAndSpaceTabReturn() {
        snippet("x1", "done") { $0.options.expandWhen = .afterEnding; $0.endings = "/" }
        reload()
        XCTAssertTrue(type(" x1.").isEmpty, "its own endings only (H-A7.10)")
        XCTAssertEqual(type(" x1/").count, 1)
        XCTAssertEqual(type(" x1\n").count, 1, "Return still ends it")
        doc.settings.snippets.spaceTabReturn = false; reload()
        XCTAssertTrue(type(" x1\n").isEmpty, "unless switched off")
    }

    // MARK: Templates

    func testPlaceholdersAndPieces() {
        var v = SnippetValues()
        v.clipboard = "CLIP"; v.selection = "SEL"; v.frontApp = "TextEdit"
        v.now = ISO8601DateFormatter().date(from: "2026-12-24T10:00:00Z")!
        v.locale = Locale(identifier: "en_US_POSIX")
        v.env = ["USER": "dev"]; v.vars = ["Name": "Ann"]
        v.captures = ["42"]; v.match = "#42"
        v.linked = { $0 == "sig" ? "Best, {var:Name}" : nil }
        let p = SnippetTemplate.render("Hi {clipboard}/{selection} {frontapp} {env:USER} {var:Name} #{1} {date+1d:yyyy-MM-dd} {U+2603} {snippet:sig}{cursor}!", v)
        XCTAssertEqual(p, [.text("Hi CLIP/SEL TextEdit dev Ann #42 2026-12-25 ☃ Best, Ann"), .cursor, .text("!")], "(H-A5.54, H-A5.55, H-A7.31)")
        XCTAssertEqual(SnippetTemplate.charactersAfterCursor(p), 1, "(H-A7.29)")
        let k = SnippetTemplate.render("a{key:cmd+shift+a}{wait:200}b{Return}{click}{focus:Notes}{launch:Safari}{unknown}", v)
        XCTAssertEqual(k, [.text("a"), .key(Combo(code: 0, [.command, .shift])), .wait(200), .text("b{Return}"), .click, .focus("Notes"), .launch("Safari"), .text("{unknown}")],
                       "inline commands; key names stay literal by default (H-A5.56, H-A7.26)")
        XCTAssertEqual(SnippetTemplate.render("b{Return}", v, literal: false), [.text("b"), .key(Combo(code: 36))], "key names pressed when asked")
        var up = v; up.caseStyle = .upper
        XCTAssertEqual(SnippetTemplate.render("by the way", up), [.text("BY THE WAY")])
        XCTAssertEqual(SnippetTemplate.render("line 1\n  line 2", v), [.text("line 1\n  line 2")], "line breaks and indentation kept (H-A7.28)")
        v.linked = { _ in "{snippet:loop}" }
        XCTAssertEqual(SnippetTemplate.plain("x{snippet:loop}", v), "x", "linked loops stop")
    }

    func testFillInFields() {
        let s = "Dear {field:Name=Sam},\n{choice:Tone=Thanks|Sorry} {multiline:Body}{check:PS=P.S. Call me} {field:Name}"
        let f = SnippetTemplate.fields(s)
        XCTAssertEqual(f.map(\.name), ["Name", "Tone", "Body", "PS"], "each name asked once (H-A7.32)")
        XCTAssertEqual(f[1].kind, .choice(["Thanks", "Sorry"]))
        var v = SnippetValues(); v.fields = SnippetTemplate.defaultAnswers(f)
        XCTAssertEqual(SnippetTemplate.plain(s, v), "Dear Sam,\nThanks P.S. Call me Sam")
        v.fields["PS"] = ""
        XCTAssertEqual(SnippetTemplate.plain(s, v), "Dear Sam,\nThanks  Sam", "an unticked box leaves its text out")
    }

    func testComboNames() {
        XCTAssertEqual(SnippetTemplate.combo("⌥←"), Combo(code: 123, [.option]))
        XCTAssertEqual(SnippetTemplate.combo("ctrl+tab"), Combo(code: 48, [.control]))
        XCTAssertEqual(SnippetTemplate.combo("return"), Combo(code: 36))
        XCTAssertNil(SnippetTemplate.combo("cmd+nosuchkey"))
    }

    func testClipboardTransforms() {
        XCTAssertEqual(ClipboardChange.transform("hello world. new one", .sentence), "Hello world. New one")
        XCTAssertEqual(ClipboardChange.transform("a  \n\n\n b ", .trim), "a\n\nb")
        XCTAssertEqual(ClipboardChange.transform("a\n b\n\nc", .oneLine), "a b c")
        XCTAssertEqual(ClipboardChange.transform("ab", .upper), "AB")
    }

    // MARK: Imports, display, checks

    func testImports() throws {
        let csv = SnippetImport.csv("# mine\nbtw;by the way\n\"a;b\";\"semi; colon\"\nomw,on my way,Commute\nbad")
        XCTAssertEqual(csv.map(\.abbreviation), ["btw", "a;b", "omw"], "(H-A7.42)")
        XCTAssertEqual(csv[1].text, "semi; colon")
        XCTAssertEqual(csv[2].name, "Commute")
        XCTAssertEqual(SnippetImport.csv("Abbreviation,Text\nsig,Best\n").map(\.abbreviation), ["sig"], "a header row is skipped")
        let js = try XCTUnwrap(SnippetImport.json(Data(#"[{"trigger":":hi","content":"Hello"},{"keyword":"x","text":"y","name":"Why"},{"nope":1}]"#.utf8)))
        XCTAssertEqual(js.map(\.abbreviation), [":hi", "x"])
        XCTAssertEqual(js[1].name, "Why")
        let yaml = """
        matches:
          - trigger: ":hello"
            replace: "Hello\\nthere"
          - trigger: :sig
            replace: |
              Best,
              Ann
          - trigger: ':x'
            replace: plain
        """
        let es = SnippetImport.espanso(yaml)
        XCTAssertEqual(es.map(\.abbreviation), [":hello", ":sig", ":x"], "Espanso match files (H-A10.25)")
        XCTAssertEqual(es[0].text, "Hello\nthere")
        XCTAssertEqual(es[1].text, "Best,\nAnn")
        let tr = SnippetImport.textReplacements([["replace": "omw", "with": "On my way!", "on": 1], ["shortcut": "brb", "phrase": "Be right back"]])
        XCTAssertEqual(tr.map(\.abbreviation), ["omw", "brb"], "macOS Text Replacements (H-A7.3)")
        let plist = try XCTUnwrap(SnippetImport.textReplacementsExport(tr))
        XCTAssertEqual(SnippetImport.textReplacementsPlist(plist), tr, "export for System Settings reads back")
    }

    func testReadableAndChecks() {
        var a = Abbreviation("a b\t\n")
        XCTAssertEqual(a.readable, "a◇b⇥↩", "(H-A7.38)")
        XCTAssertEqual(a.longForm, "a«Space»b«Tab»«Return»")
        a.regex = true; a.text = "x+"
        XCTAssertEqual(a.display, "/x+/")
        let id = snippet("btw", ""), _ = snippet("btw", "two")
        snippet(String(repeating: "x", count: 41), String(repeating: "y", count: 6000))
        let p1 = SnippetCheck.problems(doc.items.first { $0.id == id }!, in: doc, settings: SnippetSettings())
        XCTAssertTrue(p1.contains { $0.contains("no text") }, "(H-A7.39)")
        XCTAssertTrue(p1.contains { $0.contains("also used by") })
        let p2 = SnippetCheck.problems(doc.items.last!, in: doc, settings: SnippetSettings())
        XCTAssertTrue(p2.contains { $0.contains("longer than 40") })
        XCTAssertTrue(p2.contains { $0.contains("pasted") })
        var bad = Item(name: "r", group: doc.groups[0].id); bad.triggers = [Trigger(.abbreviation({ var b = Abbreviation("("); b.regex = true; return b }()))]
        XCTAssertTrue(SnippetCheck.problems(bad, in: doc, settings: SnippetSettings()).contains { $0.contains("regular expression") })
    }

    func testLibraryAndEmojiTable() {
        XCTAssertGreaterThan(EmojiShortcodes.table.count, 150)
        XCTAssertTrue(SnippetLibrary.sets.contains { $0.name == "Autocorrect (English)" && $0.snippets.count > 100 }, "(H-A7.44)")
        for s in SnippetLibrary.sets {
            XCTAssertEqual(Set(s.snippets.map(\.0)).count, s.snippets.count, "\(s.name): no repeated abbreviations")
        }
    }

    func testOldFilesLoadWithSnippetFields() throws {
        let d = Document.fresh()
        var json = try JSONSerialization.jsonObject(with: Store.encoder().encode(d)) as! [String: Any]
        var settings = json["settings"] as! [String: Any]
        settings.removeValue(forKey: "snippets")
        json["settings"] = settings
        var groups = json["groups"] as! [[String: Any]]
        groups[0].removeValue(forKey: "snippetDefaults")
        json["groups"] = groups
        let back = try Store.decode(JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(back.settings.snippets, SnippetSettings())
        XCTAssertEqual(back.groups[0].snippetDefaults, SnippetOptions())
        XCTAssertTrue(back.settings.snippets.chords.words.isEmpty, "the template's sample word isn't added")
        XCTAssertFalse(back.settings.snippets.emoji.excludedApps.isEmpty, "plain lists keep their defaults")
    }
}
