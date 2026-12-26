import Foundation

// M8 text expansion: snippets are items with an abbreviation trigger. What the abbreviation inserts is an Insert
// Snippet action; any other actions make it an action snippet (H-A7.4). The engine matches the characters typed.

// MARK: - Options

public enum ExpandWhen: String, Codable, CaseIterable, Sendable {
    case immediately, afterEnding, afterSpace
    public var label: String {
        switch self {
        case .immediately: return "As soon as it's typed"
        case .afterEnding: return "After an ending character"
        case .afterSpace: return "After a space"
        }
    }
}

public enum WordStart: String, Codable, CaseIterable, Sendable {
    case wordStart, anywhere
    public var label: String { self == .wordStart ? "At the start of a word" : "Anywhere, also inside words" }
}

public enum CaseMode: String, Codable, CaseIterable, Sendable {
    case match, ignore, follow
    public var label: String {
        switch self {
        case .match: return "Case must match"
        case .ignore: return "Case doesn't matter"
        case .follow: return "Follow the typed case"
        }
    }
}

/// Snippet options; a blank field takes the group's default, then the app's (H-A7.18).
public struct SnippetOptions: Codable, Hashable, Sendable {
    public var expandWhen: ExpandWhen?
    public var keepEnding: Bool?
    public var wordStart: WordStart?
    public var caseMode: CaseMode?
    public var ignoreDiacritics: Bool?
    public var erase: Bool?
    public var resetAfter: Bool?
    /// Show the expansion in a chooser first (Esc keeps what was typed) (H-A7.16).
    public var ask: Bool?
    public init() {}

    public var isEmpty: Bool { self == SnippetOptions() }

    /// Fields left blank come from `base`.
    public func over(_ base: SnippetOptions) -> SnippetOptions {
        var o = self
        o.expandWhen = expandWhen ?? base.expandWhen
        o.keepEnding = keepEnding ?? base.keepEnding
        o.wordStart = wordStart ?? base.wordStart
        o.caseMode = caseMode ?? base.caseMode
        o.ignoreDiacritics = ignoreDiacritics ?? base.ignoreDiacritics
        o.erase = erase ?? base.erase
        o.resetAfter = resetAfter ?? base.resetAfter
        o.ask = ask ?? base.ask
        return o
    }

    /// The defaults when nothing is set (also the app's starting defaults).
    public static let standard: SnippetOptions = {
        var o = SnippetOptions()
        o.expandWhen = .immediately; o.keepEnding = true; o.wordStart = .wordStart; o.caseMode = .follow
        o.ignoreDiacritics = false; o.erase = true; o.resetAfter = true; o.ask = false
        return o
    }()

    var resolved: ResolvedSnippetOptions {
        let s = over(.standard)
        return ResolvedSnippetOptions(expandWhen: s.expandWhen!, keepEnding: s.keepEnding!, wordStart: s.wordStart!, caseMode: s.caseMode!,
                                      ignoreDiacritics: s.ignoreDiacritics!, erase: s.erase!, resetAfter: s.resetAfter!, ask: s.ask!)
    }
}

public struct ResolvedSnippetOptions: Equatable, Sendable {
    public var expandWhen: ExpandWhen
    public var keepEnding: Bool
    public var wordStart: WordStart
    public var caseMode: CaseMode
    public var ignoreDiacritics: Bool
    public var erase: Bool
    public var resetAfter: Bool
    public var ask: Bool
}

/// The typed text that sets a snippet off (H-A7.1, H-A7.2).
public struct Abbreviation: Codable, Hashable, Sendable {
    public var text: String
    /// A regular expression matched against the end of what was just typed (H-A7.14).
    public var regex = false
    public var options = SnippetOptions()
    /// Its own ending characters instead of the app's (nil = the app's) (H-A7.10).
    public var endings: String?
    /// Keeps working while hotkeys are paused (H-A7.23).
    public var keepActiveWhenPaused = false
    public init(_ text: String) { self.text = text }

    /// Spaces, tabs and line breaks as symbols, for lists (H-A7.38).
    public var readable: String {
        text.map { c -> String in
            switch c {
            case " ": return "◇"
            case "\t": return "⇥"
            case "\n", "\r": return "↩"
            case "\u{3}": return "⌤"
            default: return String(c)
            }
        }.joined()
    }
    /// The long form, for details: «Space», «Tab», «Return».
    public var longForm: String {
        text.map { c -> String in
            switch c {
            case " ": return "«Space»"
            case "\t": return "«Tab»"
            case "\n", "\r": return "«Return»"
            case "\u{3}": return "«Enter»"
            default: return String(c)
            }
        }.joined()
    }
    public var display: String { regex ? "/\(text)/" : readable }
}

/// The Insert Snippet action (H-A5.52, H-A5.53, H-A7.25–H-A7.31).
public struct SnippetInsert: Codable, Hashable, Sendable {
    public enum Method: String, Codable, CaseIterable, Sendable {
        case type, paste, pasteStyled
        public var label: String { self == .type ? "Type it" : self == .paste ? "Paste it (plain)" : "Paste it with styles" }
    }
    public enum Destination: Codable, Hashable, Sendable {
        case frontApp
        case app(AppRef)
        case clipboard
        case email(to: String)
        case file(String)
        public var label: String {
            switch self {
            case .frontApp: return "the app in front"
            case .app(let a): return a.name
            case .clipboard: return "the clipboard"
            case .email: return "a new email"
            case .file(let p): return (p as NSString).lastPathComponent
            }
        }
    }
    public enum Format: String, Codable, CaseIterable, Sendable {
        case plain, rtf, html
        public var label: String { self == .plain ? "Plain text" : self == .rtf ? "Styled (RTF)" : "HTML" }
    }
    public var text: String
    /// The styled version, for pasting with styles or RTF output (H-A5.53).
    public var rtf: Data?
    public var method: Method = .type
    /// false = key names such as {Return} and {Tab} are pressed as keys (H-A7.26).
    public var literal = true
    /// nil = Settings › Snippets (H-A7.27).
    public var keyDelayMs: Int?
    public var destination: Destination = .frontApp
    public var format: Format = .plain
    public var returnAfter = false
    public init(_ text: String) { self.text = text }

    public var summary: String {
        let short = text.count > 40 ? String(text.prefix(40)) + "…" : text
        switch destination {
        case .frontApp: return (method == .type ? "Type “" : "Paste “") + short.replacingOccurrences(of: "\n", with: "↩") + "”"
        default: return "Put “\(short.replacingOccurrences(of: "\n", with: "↩"))” in \(destination.label)"
        }
    }
}

/// Changes to the clipboard or the selection (H-A5.154).
public struct ClipboardChange: Codable, Hashable, Sendable {
    public enum Op: String, Codable, CaseIterable, Sendable {
        case plain, upper, lower, title, sentence, trim, oneLine, pasteAsPlain, copyStyle, pasteStyle, removeFlavours
        public var label: String {
            switch self {
            case .plain: return "Make it plain text"
            case .upper: return "UPPERCASE"
            case .lower: return "lowercase"
            case .title: return "Title Case"
            case .sentence: return "Sentence case"
            case .trim: return "Trim spaces and blank lines"
            case .oneLine: return "Join into one line"
            case .pasteAsPlain: return "Paste as plain text"
            case .copyStyle: return "Copy the text style"
            case .pasteStyle: return "Paste the text style"
            case .removeFlavours: return "Keep only the text (remove other kinds)"
            }
        }
        /// Applies to text (the others are key presses or clipboard kinds).
        public var transformsText: Bool { [.upper, .lower, .title, .sentence, .trim, .oneLine].contains(self) }
    }
    public enum Target: String, Codable, CaseIterable, Sendable {
        case clipboard, selection
        public var label: String { self == .clipboard ? "The clipboard" : "The selected text" }
    }
    public var op: Op
    public var target: Target = .clipboard
    public init(_ op: Op, _ target: Target = .clipboard) { self.op = op; self.target = target }
    public var summary: String { "\(target.label): \(op.label.lowercased())" }

    public static func transform(_ s: String, _ op: Op) -> String {
        switch op {
        case .upper: return s.uppercased()
        case .lower: return s.lowercased()
        case .title: return s.capitalized
        case .sentence:
            var out = "", capNext = true
            for c in s.lowercased() {
                if capNext, c.isLetter { out += c.uppercased(); capNext = false } else { out.append(c) }
                if ".!?\n".contains(c) { capNext = true }
            }
            return out
        case .trim:
            return s.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                .split(whereSeparator: \.isEmpty).map { $0.joined(separator: "\n") }.joined(separator: "\n\n")
        case .oneLine:
            return s.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        default: return s
        }
    }
}

/// The snippet picker, the phrase menu and quick-add (H-A7.34, H-A9.73, H-A7.41).
public enum SnippetTool: String, Codable, CaseIterable, Sendable {
    case picker, phraseMenu, newFromSelection
    public var label: String {
        switch self {
        case .picker: return "Search snippets and insert one"
        case .phraseMenu: return "Pop-up menu of snippets"
        case .newFromSelection: return "New snippet from the selected text"
        }
    }
}

// MARK: - Settings

public struct ChordWord: Codable, Hashable, Sendable {
    public var letters: String
    public var word: String
    public init(_ letters: String, _ word: String) { self.letters = letters; self.word = word }
    public var key: String { String(letters.lowercased().filter(\.isLetter).sorted()) }
}

/// Chorded words: press several letters together and a word is typed (H-A7.8).
public struct ChordSettings: Codable, Hashable, Sendable {
    public var enabled = false
    /// All keys pressed within this time.
    public var deadlineMs = 50
    /// Only after this long without typing, so fast typing isn't taken for a chord (0 = always).
    public var idleMs = 0
    public var addSpace = true
    public var words: [ChordWord] = []
    public init() {}
}

/// Emoji shortcodes such as :smile: (H-A7.35).
public struct EmojiSettings: Codable, Hashable, Sendable {
    public var enabled = false
    public var left = ":"
    public var right = ":"
    /// Apps with their own shortcodes (bundle IDs).
    public var excludedApps: [String] = ["com.tinyspeck.slackmacgap", "com.hnc.Discord", "com.github.GitHubClient"]
    public init() {}
}

public struct SnippetSettings: Codable, Hashable, Sendable {
    public var enabled = true
    public var defaults = SnippetOptions.standard
    /// Characters that end an abbreviation; Space, Tab and Return too when `spaceTabReturn` is on (H-A7.10).
    public var endings = "-()[]{}':;\"/\\,.?!"
    public var spaceTabReturn = true
    // What makes it forget what was typed (H-A7.20).
    public var resetOnClick = true
    public var resetOnShiftSpace = false
    /// Modifier taps count inside abbreviations ("em⇧") (H-A3.29).
    public var modifierTaps = true
    /// Pause between typed keys (H-A7.27).
    public var typeDelayMs = 0
    /// What the user types while a long text is typed out waits until it's done (H-A7.25).
    public var holdTyping = true
    /// Longer texts are pasted even when set to type (H-A7.39).
    public var maxTypeLength = 5000
    public var chords = ChordSettings()
    public var emoji = EmojiSettings()
    public init() {}

    public func endingSet(_ own: String?) -> Set<Character> {
        var s = Set(own ?? endings)
        if spaceTabReturn { s.formUnion([" ", "\t", "\n"]) }
        return s
    }
}

// MARK: - Firing

public enum CaseStyle: String, Equatable, Sendable { case asIs, upper, capitalized
    public func apply(_ s: String) -> String {
        switch self {
        case .asIs: return s
        case .upper: return s.uppercased()
        case .capitalized: return s.prefix(1).uppercased() + s.dropFirst()
        }
    }
}

/// What the engine found: items to run, or text to put in (emoji, chorded word) (H-A7.1, H-A7.8, H-A7.35).
public struct SnippetFire: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case items([Firing]), text(String) }
    public var kind: Kind
    /// Characters to delete first (those that reached the app).
    public var erase: Int
    /// Typed before inserting (the swallowed key, when the abbreviation stays).
    public var before: String
    /// Typed after inserting (the ending character, when kept).
    public var after: String
    /// The key the engine held back; typed again if the user cancels.
    public var swallowed: String
    public var match: String
    public var captures: [String]
    public var caseStyle: CaseStyle
    public var ask: Bool
}

// MARK: - Templates

/// A question a fill-in snippet asks before inserting (H-A7.32).
public struct SnippetField: Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case text(String), multiline(String), choice([String]), check(String) }
    public var name: String
    public var kind: Kind
}

public enum SnippetPiece: Equatable, Sendable {
    case text(String)
    case key(Combo)
    case wait(Int)
    case cursor
    case click
    case focus(String)
    case launch(String)
}

public struct SnippetValues {
    public var clipboard = ""
    public var selection = ""
    public var frontApp = ""
    public var now = Date()
    public var env: [String: String] = ProcessInfo.processInfo.environment
    public var vars: [String: String] = [:]
    public var fields: [String: String] = [:]
    public var match = ""
    public var captures: [String] = []
    public var caseStyle: CaseStyle = .asIs
    /// Another snippet's text by its abbreviation or name (H-A7.36 linked snippets).
    public var linked: (String) -> String? = { _ in nil }
    public var locale = Locale.current
    public init() {}
}

/// Placeholders in snippet text, our own syntax (H-A5.54, H-A5.55, H-A5.56, H-A7.29, H-A7.31, H-A7.32):
/// {clipboard} {selection} {frontapp} {date} {time} {datetime}, {date:yyyy-MM-dd} with offsets {date+1d:EEEE},
/// {env:NAME} {var:Name} {U+1F600} {snippet:abbr} {match} {1}…{9} {cursor}, {key:cmd+shift+a} {wait:300} {click}
/// {focus:Window title} {launch:App}, fields {field:Name=default} {multiline:Name} {choice:Name=a|b|c}
/// {check:Name=text}. With key names on, {Return} {Tab} {Esc} {Left} and so on are pressed. Anything else stays as typed.
public enum SnippetTemplate {
    static let keyNames: [String: UInt16] = [
        "return": 36, "enter": 76, "tab": 48, "esc": 53, "escape": 53, "space": 49, "backspace": 51, "delete": 51,
        "forwarddelete": 117, "del": 117, "left": 123, "right": 124, "down": 125, "up": 126, "home": 115, "end": 119,
        "pageup": 116, "pagedown": 121,
    ]

    /// Every {…} in the text with its range.
    static func tokens(_ s: String) -> [(Range<String.Index>, String)] {
        var out: [(Range<String.Index>, String)] = []
        var i = s.startIndex
        while let open = s[i...].firstIndex(of: "{") {
            guard let close = s[s.index(after: open)...].firstIndex(of: "}") else { break }
            let inner = String(s[s.index(after: open)..<close])
            if inner.contains("{") { i = s.index(after: open); continue }
            out.append((open..<s.index(after: close), inner))
            i = s.index(after: close)
        }
        return out
    }

    static func splitField(_ inner: String) -> (kind: String, name: String, rest: String?)? {
        guard let colon = inner.firstIndex(of: ":") else { return nil }
        let kind = inner[..<colon].lowercased()
        guard ["field", "multiline", "choice", "check"].contains(kind) else { return nil }
        let body = String(inner[inner.index(after: colon)...])
        if let eq = body.firstIndex(of: "=") { return (kind, String(body[..<eq]).trimmingCharacters(in: .whitespaces), String(body[body.index(after: eq)...])) }
        return (kind, body.trimmingCharacters(in: .whitespaces), nil)
    }

    /// The questions to ask, in order, each name once (H-A7.32).
    public static func fields(_ s: String) -> [SnippetField] {
        var out: [SnippetField] = []
        for (_, inner) in tokens(s) {
            guard let f = splitField(inner), !f.name.isEmpty, !out.contains(where: { $0.name == f.name }) else { continue }
            let kind: SnippetField.Kind
            switch f.kind {
            case "multiline": kind = .multiline(f.rest ?? "")
            case "choice": kind = .choice((f.rest ?? "").components(separatedBy: "|").filter { !$0.isEmpty })
            case "check": kind = .check(f.rest ?? "")
            default: kind = .text(f.rest ?? "")
            }
            out.append(SnippetField(name: f.name, kind: kind))
        }
        return out
    }

    /// The default answers (the self-test and "insert without asking").
    public static func defaultAnswers(_ fields: [SnippetField]) -> [String: String] {
        var v: [String: String] = [:]
        for f in fields {
            switch f.kind {
            case .text(let d), .multiline(let d): v[f.name] = d
            case .choice(let c): v[f.name] = c.first ?? ""
            case .check(let t): v[f.name] = t
            }
        }
        return v
    }

    /// The text cut into what to type and what to do, placeholders filled (depth stops linked loops).
    public static func render(_ s: String, _ v: SnippetValues, literal: Bool = true, depth: Int = 0) -> [SnippetPiece] {
        var pieces: [SnippetPiece] = []
        var text = ""
        func flush() { if !text.isEmpty { pieces.append(.text(v.caseStyle.apply(text))); text = "" } }
        var last = s.startIndex
        for (range, inner) in tokens(s) {
            text += s[last..<range.lowerBound]
            last = range.upperBound
            if let value = value(inner, v, depth: depth) { text += value; continue }
            if let p = piece(inner, literal: literal) { flush(); pieces.append(p); continue }
            text += s[range]
        }
        text += s[last...]
        flush()
        return pieces
    }

    /// Text only (for the clipboard, files and previews): keys and waits are left out.
    public static func plain(_ s: String, _ v: SnippetValues) -> String {
        render(s, v).compactMap { if case .text(let t) = $0 { return t }; return nil }.joined()
    }

    static func value(_ inner: String, _ v: SnippetValues, depth: Int) -> String? {
        let lower = inner.lowercased()
        switch lower {
        case "clipboard": return v.clipboard
        case "selection", "query": return v.selection
        case "frontapp": return v.frontApp
        case "match": return v.match
        case "cursor": return nil
        default: break
        }
        if let n = Int(inner), (1...9).contains(n) { return n <= v.captures.count ? v.captures[n - 1] : "" }
        if lower.hasPrefix("u+"), let code = UInt32(inner.dropFirst(2), radix: 16), let scalar = Unicode.Scalar(code) { return String(Character(scalar)) }
        if let f = splitField(inner) { return v.fields[f.name] ?? "" }
        if lower.hasPrefix("env:") { return v.env[String(inner.dropFirst(4))] ?? "" }
        if lower.hasPrefix("var:") { return v.vars[String(inner.dropFirst(4))] ?? "" }
        if lower.hasPrefix("snippet:") {
            guard depth < 5, let t = v.linked(String(inner.dropFirst(8))) else { return "" }
            return render(t, v, depth: depth + 1).compactMap { if case .text(let x) = $0 { return x }; return nil }.joined()
        }
        return date(inner, v)
    }

    /// {date}, {time}, {datetime}, with offsets (+1d, -2w, +3M, +1y, +2h, +30m) and a format after ":".
    static func date(_ inner: String, _ v: SnippetValues) -> String? {
        var head = inner, format: String?
        if let c = inner.firstIndex(of: ":") { head = String(inner[..<c]); format = String(inner[inner.index(after: c)...]) }
        let base = ["datetime", "date", "time"].first { head.lowercased().hasPrefix($0) }
        guard let base else { return nil }
        var rest = head.dropFirst(base.count)
        var date = v.now
        let cal = Calendar(identifier: .gregorian)
        while let sign = rest.first, sign == "+" || sign == "-" {
            rest = rest.dropFirst()
            let digits = rest.prefix { $0.isNumber }
            guard let n = Int(digits), let unit = rest.dropFirst(digits.count).first else { return nil }
            rest = rest.dropFirst(digits.count + 1)
            let amount = sign == "-" ? -n : n
            let comp: Calendar.Component
            switch unit {
            case "d": comp = .day
            case "w": comp = .weekOfYear
            case "M": comp = .month
            case "y": comp = .year
            case "h": comp = .hour
            case "m": comp = .minute
            default: return nil
            }
            date = cal.date(byAdding: comp, value: amount, to: date) ?? date
        }
        guard rest.isEmpty else { return nil }
        let f = DateFormatter()
        f.locale = v.locale
        if let format, !format.isEmpty { f.dateFormat = format } else {
            f.dateStyle = base == "time" ? .none : .medium
            f.timeStyle = base == "date" ? .none : .short
        }
        return f.string(from: date)
    }

    static func piece(_ inner: String, literal: Bool) -> SnippetPiece? {
        let lower = inner.lowercased()
        if lower == "cursor" { return .cursor }
        if lower == "click" { return .click }
        if lower.hasPrefix("wait:"), let ms = Int(inner.dropFirst(5)) { return .wait(max(0, min(ms, 10_000))) }
        if lower.hasPrefix("focus:") { return .focus(String(inner.dropFirst(6))) }
        if lower.hasPrefix("launch:") { return .launch(String(inner.dropFirst(7))) }
        if lower.hasPrefix("key:") { return combo(String(inner.dropFirst(4))).map { .key($0) } }
        if !literal, let code = keyNames[lower.replacingOccurrences(of: " ", with: "")] { return .key(Combo(code: code)) }
        return nil
    }

    /// "cmd+shift+a", "⌥←", "return".
    public static func combo(_ s: String) -> Combo? {
        var kinds = Set<ModKind>()
        var rest = s.trimmingCharacters(in: .whitespaces)
        let glyphs: [(String, ModKind)] = [("⌘", .command), ("⌥", .option), ("⌃", .control), ("⇧", .shift)]
        for (g, k) in glyphs where rest.contains(g) && rest.count > 1 { kinds.insert(k); rest = rest.replacingOccurrences(of: g, with: "") }
        var parts = rest.split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        let names: [String: ModKind] = ["cmd": .command, "command": .command, "opt": .option, "option": .option, "alt": .option,
                                        "ctrl": .control, "control": .control, "shift": .shift]
        while parts.count > 1, let k = names[parts[0]] { kinds.insert(k); parts.removeFirst() }
        guard let key = parts.first, parts.count == 1 else { return nil }
        let arrows: [String: UInt16] = ["←": 123, "→": 124, "↓": 125, "↑": 126, "↩": 36, "⇥": 48, "⎋": 53, "⌫": 51]
        guard let code = keyNames[key] ?? arrows[key] ?? KeyCodes.code(named: key) else { return nil }
        return Combo(code: code, kinds)
    }

    /// Characters typed after the cursor marker (to step back over) (H-A7.29).
    public static func charactersAfterCursor(_ pieces: [SnippetPiece]) -> Int? {
        guard let i = pieces.firstIndex(of: .cursor) else { return nil }
        return pieces[(i + 1)...].reduce(0) { n, p in if case .text(let t) = p { return n + t.count }; return n }
    }
}

// MARK: - Checks and display

public enum SnippetCheck {
    public static let maxAbbreviation = 40

    /// Problems to show under a snippet (H-A7.39).
    public static func problems(_ item: Item, in doc: Document, settings: SnippetSettings) -> [String] {
        var out: [String] = []
        let abbrs = item.triggers.compactMap { t -> Abbreviation? in if case .abbreviation(let a) = t.kind { return a }; return nil }
        for a in abbrs {
            if a.text.isEmpty { out.append("The abbreviation is empty.") }
            if a.text.count > maxAbbreviation { out.append("The abbreviation is longer than \(maxAbbreviation) characters.") }
            if a.regex, (try? NSRegularExpression(pattern: a.text)) == nil { out.append("The regular expression isn't valid.") }
            let others = doc.items.filter { o in
                o.id != item.id && o.enabled && o.triggers.contains { t in if case .abbreviation(let b) = t.kind { return b.text == a.text && b.regex == a.regex }; return false }
            }
            if !others.isEmpty, !a.text.isEmpty { out.append("“\(a.text)” is also used by \(others.map { "“\($0.name)”" }.joined(separator: ", ")); a chooser will ask.") }
        }
        for step in item.actions {
            if case .insertSnippet(let s) = step.action {
                if s.text.isEmpty, s.rtf == nil { out.append("There's no text to insert.") }
                if s.method == .type, s.text.count > settings.maxTypeLength { out.append("The text is long to type (\(s.text.count) characters); it will be pasted.") }
            }
        }
        return out
    }
}

// MARK: - Import and export (H-A7.3, H-A7.42, H-A10.25)

public struct ImportedSnippet: Equatable, Sendable {
    public var abbreviation: String
    public var text: String
    public var name: String
    public init(_ abbreviation: String, _ text: String, name: String? = nil) {
        self.abbreviation = abbreviation; self.text = text
        self.name = name ?? (text.count > 30 ? String(text.prefix(30)) + "…" : text).replacingOccurrences(of: "\n", with: " ")
    }
}

public enum SnippetImport {
    /// `trigger;replacement` (or comma / tab) per line; `#` starts a comment; quoted fields may hold the separator.
    static let headerWords: Set<String> = ["abbreviation", "abbr", "shortcut", "trigger", "keyword", "snippet", "text", "phrase", "content",
                                           "replace", "replacement", "with", "expansion", "plain text", "name", "label"]
    public static func csv(_ s: String) -> [ImportedSnippet] {
        var out: [ImportedSnippet] = []
        for raw in s.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let sep: Character = line.contains(";") ? ";" : line.contains("\t") ? "\t" : ","
            let fields = splitCSV(line, sep)
            guard fields.count >= 2, !fields[0].isEmpty else { continue }
            // A header row from another app's export ("abbreviation,text", "shortcut,phrase").
            if out.isEmpty, Self.headerWords.contains(fields[0].lowercased()), Self.headerWords.contains(fields[1].lowercased()) { continue }
            let text = fields[1].replacingOccurrences(of: "\\n", with: "\n")
            out.append(ImportedSnippet(fields[0], text, name: fields.count > 2 && !fields[2].isEmpty ? fields[2] : nil))
        }
        return out
    }

    static func splitCSV(_ line: String, _ sep: Character) -> [String] {
        var out: [String] = [], cur = "", quoted = false
        var chars = Array(line)[...]
        while let c = chars.popFirst() {
            if c == "\"" {
                if quoted, chars.first == "\"" { cur.append("\""); chars = chars.dropFirst() } else { quoted.toggle() }
            } else if c == sep, !quoted {
                out.append(cur); cur = ""
            } else { cur.append(c) }
        }
        out.append(cur)
        return out
    }

    /// A JSON array of objects with trigger/abbreviation/keyword/shortcut and content/text/replacement/snippet/phrase.
    public static func json(_ data: Data) -> [ImportedSnippet]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return nil }
        let list = (root as? [[String: Any]]) ?? ((root as? [String: Any])?["snippets"] as? [[String: Any]])
        guard let list else { return nil }
        func first(_ d: [String: Any], _ keys: [String]) -> String? { keys.lazy.compactMap { d[$0] as? String }.first }
        return list.compactMap { d in
            guard let a = first(d, ["trigger", "abbreviation", "keyword", "shortcut"]), !a.isEmpty,
                  let t = first(d, ["content", "text", "replacement", "snippet", "phrase", "plainText"]) else { return nil }
            return ImportedSnippet(a, t, name: first(d, ["name", "label", "title"]))
        }
    }

    /// The simple form of Espanso's match files: `- trigger: ":x"` with `replace: "…"` (single line, quoted or not,
    /// or a `|` block). Other keys are skipped.
    public static func espanso(_ s: String) -> [ImportedSnippet] {
        var out: [ImportedSnippet] = []
        var trigger: String?, block: [String]?, blockIndent = 0
        func unquote(_ v: String) -> String {
            var t = v.trimmingCharacters(in: .whitespaces)
            if t.count >= 2, let f = t.first, f == t.last, f == "\"" || f == "'" {
                t = String(t.dropFirst().dropLast())
                if f == "\"" { t = t.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\\"", with: "\"") }
            }
            return t
        }
        func finishBlock() {
            if let b = block, let tr = trigger { out.append(ImportedSnippet(tr, b.joined(separator: "\n"))); trigger = nil }
            block = nil
        }
        for line in s.components(separatedBy: "\n") {
            let indent = line.prefix { $0 == " " }.count
            let t = line.trimmingCharacters(in: .whitespaces)
            if block != nil {
                if t.isEmpty || indent >= blockIndent { block!.append(String(line.dropFirst(min(indent, blockIndent)))); continue }
                finishBlock()
            }
            if t.hasPrefix("- trigger:") || t.hasPrefix("trigger:") {
                trigger = unquote(String(t[t.range(of: "trigger:")!.upperBound...]))
            } else if t.hasPrefix("replace:"), let tr = trigger {
                let v = String(t.dropFirst("replace:".count)).trimmingCharacters(in: .whitespaces)
                if v == "|" || v == ">" { block = []; blockIndent = indent + 2 } else { out.append(ImportedSnippet(tr, unquote(v))); trigger = nil }
            }
        }
        finishBlock()
        while let last = out.last, last.text.hasSuffix("\n") { out[out.count - 1].text.removeLast() }
        return out
    }

    /// macOS Text Replacements as read from the system list or an exported .plist (`shortcut` + `phrase`, or the
    /// preference form `replace` + `with`).
    public static func textReplacements(_ list: [[String: Any]]) -> [ImportedSnippet] {
        list.compactMap { d in
            guard let a = (d["shortcut"] ?? d["replace"]) as? String, !a.isEmpty, let t = (d["phrase"] ?? d["with"]) as? String else { return nil }
            return ImportedSnippet(a, t)
        }
    }
    public static func textReplacementsPlist(_ data: Data) -> [ImportedSnippet]? {
        guard let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]] else { return nil }
        return textReplacements(list)
    }

    /// A .plist that can be dragged into System Settings › Keyboard › Text Replacements.
    public static func textReplacementsExport(_ snippets: [ImportedSnippet]) -> Data? {
        let list = snippets.map { ["shortcut": $0.abbreviation, "phrase": $0.text] }
        return try? PropertyListSerialization.data(fromPropertyList: list, format: .xml, options: 0)
    }

    /// Text snippets of a document in the shared form (for exporting).
    public static func exportable(_ doc: Document) -> [ImportedSnippet] {
        doc.items.compactMap { it in
            guard let a = it.triggers.lazy.compactMap({ t -> Abbreviation? in if case .abbreviation(let a) = t.kind, !a.regex { return a }; return nil }).first,
                  let s = it.actions.lazy.compactMap({ st -> SnippetInsert? in if case .insertSnippet(let s) = st.action { return s }; return nil }).first else { return nil }
            return ImportedSnippet(a.text, s.text, name: it.name)
        }
    }
}

// MARK: - The engine's part

struct SnippetDef {
    var entry: Engine.Entry
    var abbr: Abbreviation
    var opts: ResolvedSnippetOptions
    var regex: NSRegularExpression?
    var endings: Set<Character>
}

struct SnippetConfig {
    var defs: [SnippetDef] = []
    var settings = SnippetSettings()
    var chords: [String: String] = [:]
    var active: Bool { settings.enabled && (!defs.isEmpty || settings.emoji.enabled || (settings.chords.enabled && !chords.isEmpty)) }
}

struct SnippetState {
    struct Typed { var ch: Character; var reached: Bool }
    var buffer: [Typed] = []
    var swallowUp: Set<UInt16> = []
    var lastTyping: TimeInterval = -1000
    /// Seconds without typing after which the typed text is forgotten (H-A12.36).
    static let forgetAfter: TimeInterval = 5
    // Chords.
    var chordDown: [UInt16: (ch: Character, time: TimeInterval)] = [:]
    var chordPressed: [(code: UInt16, ch: Character, time: TimeInterval)] = []
    var chordMax = 0
    var chordIdleOK = true
    // Modifier taps.
    var lonelyMod: ModKind?
}

extension Engine {
    func loadSnippets(_ doc: Document, groupsOn: Set<UUID>, modeGroups: Set<UUID>) {
        var c = SnippetConfig()
        c.settings = doc.settings.snippets
        let groupDefaults = Dictionary(uniqueKeysWithValues: doc.groups.map { ($0.id, $0.snippetDefaults) })
        for item in doc.items where item.enabled && groupsOn.contains(item.group) {
            let modes = modeGroups.contains(item.group) ? [item.group] + item.alsoIn.filter { modeGroups.contains($0) } : []
            for t in item.triggers where t.enabled {
                guard case .abbreviation(let a) = t.kind, !a.text.isEmpty else { continue }
                let opts = a.options.over(groupDefaults[item.group] ?? SnippetOptions()).over(c.settings.defaults).resolved
                var rx: NSRegularExpression?
                if a.regex {
                    var o: NSRegularExpression.Options = []
                    if opts.caseMode != .match { o.insert(.caseInsensitive) }
                    guard let r = try? NSRegularExpression(pattern: "(?:\(a.text))$", options: o) else { continue }
                    rx = r
                }
                let e = Entry(item: item.id, trigger: t, options: item.options, modes: modes, wantsRelease: false)
                c.defs.append(SnippetDef(entry: e, abbr: a, opts: opts, regex: rx, endings: c.settings.endingSet(a.endings)))
            }
        }
        for w in c.settings.chords.words where w.key.count >= 2 && !w.word.isEmpty { c.chords[w.key] = w.word }
        snipCfg = c
    }

    /// Forget what was typed: clicks, app switches, arrows (H-A7.20).
    public func snippetReset() { snip.buffer = []; snip.chordDown = [:]; snip.chordPressed = []; snip.lonelyMod = nil }

    /// Looks at each key the app received; on a match the key that completed it is held back and the app is told
    /// what to erase and insert (H-A7.1, H-A7.9–H-A7.24).
    func snippetFeed(_ e: KeyEvent, _ d: inout Decision) {
        guard snipCfg.active, !recording, e.origin == .hardware else { return }
        if e.kind == .up, let code = e.key.code, snip.swallowUp.remove(code) != nil { d.pass = false; return }
        if frontIgnored { snippetReset(); return }
        let s = snipCfg.settings
        switch e.kind {
        case .flags:
            // A modifier pressed and released alone counts as its symbol (H-A3.29).
            guard s.modifierTaps else { return }
            let held = e.mods.subtracting([.capsLock, .fn])
            let kinds = held.kinds
            if kinds.count == 1, let k = kinds.first {
                if snip.lonelyMod == nil { snip.lonelyMod = k } else if snip.lonelyMod != k { snip.lonelyMod = nil }
            } else if kinds.isEmpty, let k = snip.lonelyMod {
                snip.lonelyMod = nil
                guard let glyph = k.glyph.first else { return }
                snip.buffer.append(.init(ch: glyph, reached: false))
                if let f = match(trigger: nil) { d.commands.append(.snippet(f)) }
            } else { snip.lonelyMod = nil }
            return
        case .up:
            chordUp(e, &d)
            return
        case .down:
            break
        }
        snip.lonelyMod = nil
        guard d.pass, d.replacement == nil, let code = e.key.code else { snippetReset(); return }
        let mods = e.mods
        // Shortcuts and moving keys forget what was typed.
        if !mods.intersection(Mods.bits(.command, .either).union(.bits(.control, .either))).isEmpty { snippetReset(); return }
        if [123, 124, 125, 126, 115, 119, 116, 121, 117, 53].contains(code) { snippetReset(); return }
        if code == KeyCodes.delete {
            if mods.has(.option) { snippetReset() } else if !snip.buffer.isEmpty { snip.buffer.removeLast() }
            return
        }
        if code == KeyCodes.space, mods.has(.shift), s.resetOnShiftSpace { snippetReset(); return }
        guard !e.isRepeat else { return }
        let ch: Character?
        switch code {
        case KeyCodes.returnKey, 76: ch = "\n"
        case KeyCodes.tab: ch = "\t"
        default: ch = e.chars.flatMap { $0.count == 1 ? $0.first : nil }
        }
        guard let ch, !(ch.unicodeScalars.first.map { CharacterSet.controlCharacters.contains($0) } ?? false) || ch == "\n" || ch == "\t" else { return }
        let idleBefore = e.time - snip.lastTyping
        snip.lastTyping = e.time
        chordDown(code, ch, e.time, idleBefore: idleBefore)
        // Text typed before a long pause is forgotten, so an abbreviation can't be finished minutes later by accident
        // (H-A12.36).
        if idleBefore > SnippetState.forgetAfter { snip.buffer = [] }
        snip.buffer.append(.init(ch: ch, reached: true))
        if snip.buffer.count > 120 { snip.buffer.removeFirst(snip.buffer.count - 120) }
        if var f = match(trigger: ch) {
            // The key that completed it is held back (it hasn't reached the app yet).
            d.pass = false
            snip.swallowUp.insert(code)
            f.swallowed = String(ch)
            d.commands.append(.snippet(f))
        }
    }

    /// Finds the longest abbreviation ending at the cursor; ties go to a chooser (H-A7.15).
    func match(trigger: Character?) -> SnippetFire? {
        let s = snipCfg.settings
        var buf = snip.buffer
        // The completing key was appended with reached = true; it is about to be held back.
        if trigger != nil, !buf.isEmpty { buf[buf.count - 1].reached = false }
        let paused = !enabled
        var best: [(def: SnippetDef, len: Int, endLen: Int, captures: [String], typed: String)] = []
        for def in snipCfg.defs {
            if paused && !def.abbr.keepActiveWhenPaused { continue }
            guard entryLive(def.entry) || (paused && def.abbr.keepActiveWhenPaused && contextAllows(def.entry.item)) else { continue }
            var body = buf
            var endLen = 0
            switch def.opts.expandWhen {
            case .immediately: break
            case .afterEnding:
                guard let t = trigger, def.endings.contains(t) else { continue }
                body.removeLast(); endLen = 1
            case .afterSpace:
                guard trigger == " " else { continue }
                body.removeLast(); endLen = 1
            }
            guard let (len, caps, typed) = matchEnd(def, body) else { continue }
            if def.opts.wordStart == .wordStart, body.count > len {
                let prev = body[body.count - len - 1].ch
                if prev.isLetter || prev.isNumber { continue }
            }
            let total = len + endLen
            if let top = best.first {
                if total > top.len + top.endLen { best = [(def, len, endLen, caps, typed)] } else if total == top.len + top.endLen { best.append((def, len, endLen, caps, typed)) }
            } else { best = [(def, len, endLen, caps, typed)] }
        }
        if !best.isEmpty, !(snippetAllowed?(false) ?? true) { return nil }
        if let top = best.first {
            let o = top.def.opts
            let segment = Array(buf.suffix(top.len + top.endLen))
            let abbrPart = Array(segment.prefix(top.len))
            let reachedAbbr = abbrPart.filter(\.reached).count
            let endChar = top.endLen > 0 ? String(segment.last!.ch) : ""
            var style = CaseStyle.asIs
            if o.caseMode == .follow { style = caseStyle(typed: top.typed, abbreviation: top.def.abbr.text) }
            let erase = o.erase ? reachedAbbr : 0
            // Kept abbreviation: the held-back key goes in first (immediately) or the ending goes after.
            let before = trigger != nil && !o.erase && top.endLen == 0 ? String(abbrPart.last.map { $0.reached ? "" : String($0.ch) } ?? "") : ""
            let after = top.endLen > 0 && (o.keepEnding || !o.erase) ? endChar : ""
            if best.contains(where: { $0.def.opts.resetAfter }) { snip.buffer = [] }
            let firings = best.map { Firing(item: $0.def.entry.item, trigger: $0.def.entry.trigger.id, key: nil) }
            return SnippetFire(kind: .items(firings), erase: erase, before: before, after: after, swallowed: "", match: top.typed,
                               captures: top.captures, caseStyle: style, ask: o.ask)
        }
        // Emoji shortcodes (H-A7.35).
        if s.emoji.enabled, let t = trigger, String(t) == s.emoji.right, let (len, emoji) = emojiMatch(buf), snippetAllowed?(true) ?? true {
            snip.buffer = []
            return SnippetFire(kind: .text(emoji), erase: len, before: "", after: "", swallowed: "", match: "", captures: [], caseStyle: .asIs, ask: false)
        }
        return nil
    }

    /// Length, captures and the typed text of an abbreviation at the end of `body`.
    func matchEnd(_ def: SnippetDef, _ body: [SnippetState.Typed]) -> (Int, [String], String)? {
        let text = String(body.map(\.ch))
        if let rx = def.regex {
            let ns = text as NSString
            guard let m = rx.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)), m.range.length > 0 else { return nil }
            let matched = ns.substring(with: m.range)
            let caps = (1..<max(1, m.numberOfRanges)).map { i in m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i)) }
            return (matched.count, caps, matched)
        }
        let a = def.abbr.text
        guard body.count >= a.count else { return nil }
        let typed = String(body.suffix(a.count).map(\.ch))
        var opts: String.CompareOptions = []
        if def.opts.caseMode != .match { opts.insert(.caseInsensitive) }
        if def.opts.ignoreDiacritics { opts.insert(.diacriticInsensitive) }
        guard typed.compare(a, options: opts) == .orderedSame else { return nil }
        return (a.count, [], typed)
    }

    /// Typed in capitals → capitals; first letter capital → first letter capital (H-A7.12).
    func caseStyle(typed: String, abbreviation a: String) -> CaseStyle {
        let letters = typed.filter(\.isLetter)
        guard !letters.isEmpty, a.filter(\.isLetter).allSatisfy({ !$0.isUppercase }) else { return .asIs }
        if letters.count > 1, letters.allSatisfy(\.isUppercase) { return .upper }
        if letters.first?.isUppercase == true { return .capitalized }
        return .asIs
    }

    func emojiMatch(_ buf: [SnippetState.Typed]) -> (Int, String)? {
        let s = snipCfg.settings.emoji
        let text = String(buf.map(\.ch))
        guard text.hasSuffix(s.right), let leftRange = text.dropLast(s.right.count).range(of: s.left, options: .backwards) else { return nil }
        let name = String(text[leftRange.upperBound..<text.index(text.endIndex, offsetBy: -s.right.count)])
        guard !name.isEmpty, name.count <= 32, name.allSatisfy({ $0.isLetter || $0.isNumber || "_+-".contains($0) }),
              let emoji = EmojiShortcodes.table[name.lowercased()] else { return nil }
        let typedCount = s.left.count + name.count
        return (typedCount, emoji)
    }

    // Chorded words (H-A7.8): letters pressed together within the deadline, all down at once.
    func chordDown(_ code: UInt16, _ ch: Character, _ time: TimeInterval, idleBefore: TimeInterval) {
        guard snipCfg.settings.chords.enabled, !snipCfg.chords.isEmpty else { return }
        guard ch.isLetter else { snip.chordDown = [:]; snip.chordPressed = []; return }
        if snip.chordDown.isEmpty {
            snip.chordPressed = []; snip.chordMax = 0
            snip.chordIdleOK = snipCfg.settings.chords.idleMs == 0 || idleBefore * 1000 >= Double(snipCfg.settings.chords.idleMs)
        }
        snip.chordDown[code] = (ch, time)
        snip.chordPressed.append((code, ch, time))
        snip.chordMax = max(snip.chordMax, snip.chordDown.count)
    }

    func chordUp(_ e: KeyEvent, _ d: inout Decision) {
        guard snipCfg.settings.chords.enabled, let code = e.key.code, snip.chordDown.removeValue(forKey: code) != nil, snip.chordDown.isEmpty else { return }
        let pressed = snip.chordPressed
        snip.chordPressed = []
        let c = snipCfg.settings.chords
        guard snip.chordIdleOK, pressed.count >= 2, snip.chordMax == pressed.count, let first = pressed.first, let last = pressed.last,
              (last.time - first.time) * 1000 <= Double(c.deadlineMs) else { return }
        let key = String(pressed.map { Character($0.ch.lowercased()) }.sorted())
        guard let word = snipCfg.chords[key], enabled, snippetAllowed?(false) ?? true else { return }
        snip.buffer = []
        d.commands.append(.snippet(SnippetFire(kind: .text(word + (c.addSpace ? " " : "")), erase: pressed.count, before: "", after: "", swallowed: "",
                                               match: "", captures: [], caseStyle: .asIs, ask: false)))
    }
}

// MARK: - URL commands (H-A7.40)

/// grabwell-hotkeys://run?name=…, enable, disable or toggle, by name, abbreviation or id. Scripts reach it with
/// `open "grabwell-hotkeys://toggle?name=Signature"`. M11 adds trigger?name=…&value=… (a named trigger), text?text=…
/// (Text received) and set?name=…&value=… (a variable); run also takes value=…, passed as {var:TriggerValue}.
public struct URLCommand: Equatable, Sendable {
    public enum Verb: String, Sendable { case run, enable, disable, toggle, trigger, text, set, edit }
    public var verb: Verb
    public var key: String
    public var value: String?

    public init?(_ url: URL) {
        guard url.scheme == "grabwell-hotkeys", let host = url.host, let v = Verb(rawValue: host.lowercased()),
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        let names = v == .text ? ["text"] : ["name", "id", "abbreviation"]
        guard let key = items.first(where: { names.contains($0.name) })?.value, !key.isEmpty else { return nil }
        verb = v; self.key = key
        value = items.first { $0.name == "value" }?.value
    }

    /// The item it names: id, then exact name, then abbreviation.
    public func item(in doc: Document) -> Item? { Self.item(named: key, in: doc) }
    public static func item(named key: String, in doc: Document) -> Item? {
        if let id = UUID(uuidString: key), let it = doc.items.first(where: { $0.id == id }) { return it }
        if let it = doc.items.first(where: { $0.name == key }) { return it }
        return doc.items.first { it in it.triggers.contains { t in if case .abbreviation(let a) = t.kind { return a.text == key }; return false } }
    }
}
