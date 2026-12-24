import Foundation
import CoreGraphics
import JavaScriptCore

// MARK: - Macros and automation (M11): actions, conditions, variables, text tools

/// Variables in text: `{Name}` is replaced when a variable of that name exists (names ignore case), `{var:Name}`
/// always (empty when unset). Unknown braces stay as they are.
public enum MacroText {
    static let pattern = try! NSRegularExpression(pattern: "\\{(var:)?([A-Za-z_][A-Za-z0-9_.]*)\\}")

    public static func expand(_ s: String, _ vars: [String: String]) -> String {
        guard s.contains("{") else { return s }
        let lower = Dictionary(vars.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in pattern.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let explicit = m.range(at: 1).location != NSNotFound
            let name = ns.substring(with: m.range(at: 2)).lowercased()
            if let v = lower[name] { out += v } else if explicit { out += "" } else { out += ns.substring(with: m.range) }
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    /// Variable names a text refers to.
    public static func names(in s: String) -> [String] {
        let ns = s as NSString
        return pattern.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 2)) }
    }

    /// A valid variable name: a letter or _ first, then letters, digits, _ and dots.
    public static func isName(_ s: String) -> Bool {
        guard let f = s.first, f.isLetter || f == "_" else { return false }
        return s.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." } && s.allSatisfy(\.isASCII)
    }
}

// MARK: Calculations (H-A5.207)

/// Arithmetic on text: + - * / % ^, brackets, comparisons (< <= > >= == != give 1 or 0), and the functions abs,
/// round, floor, ceil, sqrt, min, max, pow, log (base 10), ln, exp, sin, cos, tan, random(a, b); constants pi and e.
public enum Calc {
    public static func evaluate(_ s: String, random: @escaping (Double, Double) -> Double = { Double.random(in: $0...max($0, $1)) }) -> Double? {
        var p = Parser(Array(s), random: random)
        guard let v = p.comparison() else { return nil }
        p.skip()
        return p.i == p.c.count && v.isFinite ? v : nil
    }

    /// "3" rather than "3.0"; up to 10 decimals otherwise.
    public static func format(_ d: Double) -> String {
        if d == d.rounded(), abs(d) < 1e15 { return String(Int64(d)) }
        var s = String(format: "%.10f", d)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    struct Parser {
        let c: [Character]
        var i = 0
        let random: (Double, Double) -> Double
        init(_ c: [Character], random: @escaping (Double, Double) -> Double) { self.c = c; self.random = random }

        mutating func skip() { while i < c.count, c[i].isWhitespace { i += 1 } }
        mutating func eat(_ s: String) -> Bool {
            skip()
            let a = Array(s)
            guard i + a.count <= c.count, Array(c[i..<(i + a.count)]) == a else { return false }
            i += a.count
            return true
        }
        mutating func comparison() -> Double? {
            guard var l = expr() else { return nil }
            while true {
                if eat("<=") { guard let r = expr() else { return nil }; l = l <= r ? 1 : 0 }
                else if eat(">=") { guard let r = expr() else { return nil }; l = l >= r ? 1 : 0 }
                else if eat("==") { guard let r = expr() else { return nil }; l = l == r ? 1 : 0 }
                else if eat("!=") { guard let r = expr() else { return nil }; l = l != r ? 1 : 0 }
                else if eat("<") { guard let r = expr() else { return nil }; l = l < r ? 1 : 0 }
                else if eat(">") { guard let r = expr() else { return nil }; l = l > r ? 1 : 0 }
                else { return l }
            }
        }
        mutating func expr() -> Double? {
            guard var l = term() else { return nil }
            while true {
                if eat("+") { guard let r = term() else { return nil }; l += r }
                else if eat("-") { guard let r = term() else { return nil }; l -= r }
                else { return l }
            }
        }
        mutating func term() -> Double? {
            guard var l = power() else { return nil }
            while true {
                if eat("*") { guard let r = power() else { return nil }; l *= r }
                else if eat("/") { guard let r = power() else { return nil }; l /= r }
                else if eat("%") { guard let r = power() else { return nil }; l = l.truncatingRemainder(dividingBy: r) }
                else { return l }
            }
        }
        mutating func power() -> Double? {
            guard let b = unary() else { return nil }
            if eat("^") { guard let e = power() else { return nil }; return pow(b, e) }
            return b
        }
        mutating func unary() -> Double? {
            if eat("-") { return unary().map { -$0 } }
            if eat("+") { return unary() }
            return primary()
        }
        mutating func primary() -> Double? {
            skip()
            if eat("(") { let v = comparison(); guard eat(")") else { return nil }; return v }
            guard i < c.count else { return nil }
            if c[i].isNumber || c[i] == "." {
                let start = i
                while i < c.count, c[i].isNumber || c[i] == "." { i += 1 }
                if i < c.count, c[i] == "e" || c[i] == "E", i + 1 < c.count, c[i + 1].isNumber || c[i + 1] == "-" {
                    i += 2
                    while i < c.count, c[i].isNumber { i += 1 }
                }
                return Double(String(c[start..<i]))
            }
            if c[i].isLetter {
                let start = i
                while i < c.count, c[i].isLetter || c[i].isNumber { i += 1 }
                let name = String(c[start..<i]).lowercased()
                if eat("(") {
                    var args: [Double] = []
                    if !eat(")") {
                        repeat { guard let a = comparison() else { return nil }; args.append(a) } while eat(",")
                        guard eat(")") else { return nil }
                    }
                    return call(name, args)
                }
                switch name { case "pi": return .pi; case "e": return M_E; default: return nil }
            }
            return nil
        }
        func call(_ f: String, _ a: [Double]) -> Double? {
            func one(_ g: (Double) -> Double) -> Double? { a.count == 1 ? g(a[0]) : nil }
            switch f {
            case "abs": return one(abs)
            case "round": return a.count == 2 ? (a[0] * pow(10, a[1])).rounded() / pow(10, a[1]) : one { $0.rounded() }
            case "floor": return one(floor)
            case "ceil": return one(ceil)
            case "sqrt": return one(sqrt)
            case "ln": return one(Foundation.log)
            case "log": return one(log10)
            case "exp": return one(Foundation.exp)
            case "sin": return one(Foundation.sin)
            case "cos": return one(Foundation.cos)
            case "tan": return one(Foundation.tan)
            case "min": return a.min()
            case "max": return a.max()
            case "pow": return a.count == 2 ? pow(a[0], a[1]) : nil
            case "random": return a.count == 2 ? random(a[0], a[1]).rounded() : a.isEmpty ? random(0, 1) : nil
            default: return nil
            }
        }
    }
}

// MARK: Text filters (H-A5.155, H-A5.209, H-A7.33, H-A4.77)

public enum TextFilterOp: Codable, Hashable, Sendable {
    case uppercase, lowercase, titleCase, sentenceCase
    case trim, collapseSpaces, removeLineBreaks, removeBlankLines
    case urlEncode, urlDecode, base64Encode, base64Decode, htmlEscape, jsonEscape
    case cleanTrackingURLs
    case replace(find: String, with: String, regex: Bool)
    case extract(regex: String)
    case prefix(String), suffix(String)
    case sortLines, uniqueLines, reverseLines, reverseText, numberLines
    case countCharacters, countWords, countLines
    case substring(from: Int, length: Int)
    case jsonValue(path: String)
    case calculate
    /// The body of a JavaScript function of `text` that returns the new text.
    case javaScript(String)

    public var label: String {
        switch self {
        case .uppercase: return "UPPERCASE"
        case .lowercase: return "lowercase"
        case .titleCase: return "Title Case"
        case .sentenceCase: return "Sentence case"
        case .trim: return "Trim spaces at the ends"
        case .collapseSpaces: return "One space between words"
        case .removeLineBreaks: return "Join lines"
        case .removeBlankLines: return "Remove blank lines"
        case .urlEncode: return "Encode for a web address"
        case .urlDecode: return "Decode a web address"
        case .base64Encode: return "Base64 encode"
        case .base64Decode: return "Base64 decode"
        case .htmlEscape: return "Escape for HTML"
        case .jsonEscape: return "Escape for JSON"
        case .cleanTrackingURLs: return "Remove tracking from links"
        case .replace: return "Find and replace"
        case .extract: return "Keep what a pattern matches"
        case .prefix: return "Add before"
        case .suffix: return "Add after"
        case .sortLines: return "Sort lines"
        case .uniqueLines: return "Remove repeated lines"
        case .reverseLines: return "Reverse the lines"
        case .reverseText: return "Reverse the text"
        case .numberLines: return "Number the lines"
        case .countCharacters: return "Count characters"
        case .countWords: return "Count words"
        case .countLines: return "Count lines"
        case .substring: return "Part of the text"
        case .jsonValue: return "Value from JSON"
        case .calculate: return "Calculate"
        case .javaScript: return "JavaScript"
        }
    }

    /// The plain filters, for menus.
    public static let simple: [TextFilterOp] = [.uppercase, .lowercase, .titleCase, .sentenceCase, .trim, .collapseSpaces, .removeLineBreaks,
                                                .removeBlankLines, .urlEncode, .urlDecode, .base64Encode, .base64Decode, .htmlEscape, .jsonEscape,
                                                .cleanTrackingURLs, .sortLines, .uniqueLines, .reverseLines, .reverseText, .numberLines,
                                                .countCharacters, .countWords, .countLines, .calculate]
    public static let withValues: [TextFilterOp] = [.replace(find: "", with: "", regex: false), .extract(regex: ""), .prefix(""), .suffix(""),
                                                    .substring(from: 0, length: 10), .jsonValue(path: ""), .javaScript("return text")]
}

public enum TextFilters {
    static let trackingParams: Set<String> = ["fbclid", "gclid", "dclid", "msclkid", "mc_eid", "mc_cid", "igshid", "yclid", "_hsenc", "_hsmi",
                                              "ref_src", "ref_url", "si", "spm", "oly_enc_id", "oly_anon_id", "vero_id", "wickedid", "twclid"]

    public static func apply(_ ops: [TextFilterOp], to text: String) -> String { ops.reduce(text) { apply($1, $0) } }

    public static func apply(_ op: TextFilterOp, _ s: String) -> String {
        func lines(_ body: ([String]) -> [String]) -> String { body(s.components(separatedBy: "\n")).joined(separator: "\n") }
        switch op {
        case .uppercase: return s.uppercased()
        case .lowercase: return s.lowercased()
        case .titleCase: return s.capitalized
        case .sentenceCase:
            var out = "", start = true
            for ch in s.lowercased() {
                if start, ch.isLetter { out += ch.uppercased(); start = false } else { out.append(ch) }
                if ".!?\n".contains(ch) { start = true }
            }
            return out
        case .trim: return s.trimmingCharacters(in: .whitespacesAndNewlines)
        case .collapseSpaces: return s.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        case .removeLineBreaks: return s.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        case .removeBlankLines: return lines { $0.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
        case .urlEncode: return s.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? s
        case .urlDecode: return s.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? s
        case .base64Encode: return Data(s.utf8).base64EncodedString()
        case .base64Decode:
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            let padded = t + String(repeating: "=", count: (4 - t.count % 4) % 4)
            return Data(base64Encoded: padded).flatMap { String(data: $0, encoding: .utf8) } ?? s
        case .htmlEscape:
            return s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&#39;")
        case .jsonEscape:
            let d = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data()
            let j = String(data: d, encoding: .utf8) ?? "[\"\"]"
            return String(j.dropFirst(2).dropLast(2)).replacingOccurrences(of: "\\/", with: "/")
        case .cleanTrackingURLs: return cleanURLs(s)
        case .replace(let f, let w, let regex):
            guard !f.isEmpty else { return s }
            return regex ? s.replacingOccurrences(of: f, with: w, options: .regularExpression) : s.replacingOccurrences(of: f, with: w)
        case .extract(let p):
            guard let r = try? NSRegularExpression(pattern: p), let m = r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return "" }
            let range = m.numberOfRanges > 1 && m.range(at: 1).location != NSNotFound ? m.range(at: 1) : m.range
            return Range(range, in: s).map { String(s[$0]) } ?? ""
        case .prefix(let p): return p + s
        case .suffix(let x): return s + x
        case .sortLines: return lines { $0.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
        case .uniqueLines: return lines { ls in var seen = Set<String>(); return ls.filter { seen.insert($0).inserted } }
        case .reverseLines: return lines { $0.reversed() }
        case .reverseText: return String(s.reversed())
        case .numberLines: return lines { $0.enumerated().map { "\($0.offset + 1). \($0.element)" } }
        case .countCharacters: return String(s.count)
        case .countWords: return String(s.split { $0.isWhitespace || $0.isNewline }.count)
        case .countLines: return s.isEmpty ? "0" : String(s.components(separatedBy: "\n").count)
        case .substring(let from, let length):
            let a = Array(s)
            let start = from < 0 ? max(0, a.count + from) : min(from, a.count)
            return String(a[start..<min(a.count, start + max(0, length))])
        case .jsonValue(let path): return jsonValue(s, path) ?? ""
        case .calculate: return Calc.evaluate(s).map(Calc.format) ?? s
        case .javaScript(let body): return javaScript(body, s) ?? s
        }
    }

    /// Links lose utm_… and the usual click-tracking parameters.
    public static func cleanURLs(_ s: String) -> String {
        guard let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return s }
        var out = s
        for m in det.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
            guard let r = Range(m.range, in: s), var c = URLComponents(string: String(s[r])), let items = c.queryItems else { continue }
            let kept = items.filter { q in let n = q.name.lowercased(); return !n.hasPrefix("utm_") && !trackingParams.contains(n) }
            guard kept.count != items.count else { continue }
            c.queryItems = kept.isEmpty ? nil : kept
            if let clean = c.string, let ro = Range(m.range, in: out) { out.replaceSubrange(ro, with: clean) }
        }
        return out
    }

    /// "a.b[0].c" or "a.b.0.c"; objects and arrays come back as JSON, the rest as plain text.
    public static func jsonValue(_ json: String, _ path: String) -> String? {
        guard let data = json.data(using: .utf8), var v = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
        let parts = path.replacingOccurrences(of: "[", with: ".").replacingOccurrences(of: "]", with: "").split(separator: ".").map(String.init)
        for p in parts {
            if let d = v as? [String: Any], let n = d[p] { v = n }
            else if let a = v as? [Any], let i = Int(p), a.indices.contains(i) { v = a[i] }
            else { return nil }
        }
        switch v {
        case let s as String: return s
        case let n as NSNumber: return CFGetTypeID(n) == CFBooleanGetTypeID() ? (n.boolValue ? "true" : "false") : Calc.format(n.doubleValue)
        case is NSNull: return ""
        default:
            guard let d = try? JSONSerialization.data(withJSONObject: v, options: [.sortedKeys]) else { return nil }
            return String(data: d, encoding: .utf8)
        }
    }

    /// Runs `function(text) { body }` in a fresh JavaScript context (no file or network access there).
    public static func javaScript(_ body: String, _ text: String) -> String? {
        guard let ctx = JSContext() else { return nil }
        ctx.setObject(text, forKeyedSubscript: "input" as NSString)
        let r = ctx.evaluateScript("(function(text){\n\(body)\n})(input)")
        guard ctx.exception == nil, let r, !r.isUndefined, !r.isNull else { return nil }
        return r.toString()
    }
}

// MARK: - Conditions (H-A5.197, H-A3.38, H-A4.17, H-A4.26, H-A4.41, H-A4.45–H-A4.54)

public enum CompareTest: String, Codable, CaseIterable, Sendable {
    case `is`, isNot, contains, notContains, beginsWith, endsWith, matches, isEmpty, isNotEmpty, lessThan, greaterThan, equalNumber
    public var label: String {
        switch self {
        case .is: return "is"
        case .isNot: return "is not"
        case .contains: return "contains"
        case .notContains: return "doesn't contain"
        case .beginsWith: return "begins with"
        case .endsWith: return "ends with"
        case .matches: return "matches the pattern"
        case .isEmpty: return "is empty"
        case .isNotEmpty: return "isn't empty"
        case .lessThan: return "<"
        case .greaterThan: return ">"
        case .equalNumber: return "= (number)"
        }
    }
    public var needsValue: Bool { self != .isEmpty && self != .isNotEmpty }
}

public struct TextCompare: Codable, Hashable, Sendable {
    public var test: CompareTest = .is
    public var value = ""
    public init(_ test: CompareTest = .is, _ value: String = "") { self.test = test; self.value = value }

    public func check(_ s: String) -> Bool {
        let a = s.lowercased(), v = value.lowercased()
        switch test {
        case .is: return a == v
        case .isNot: return a != v
        case .contains: return a.contains(v)
        case .notContains: return !a.contains(v)
        case .beginsWith: return a.hasPrefix(v)
        case .endsWith: return a.hasSuffix(v)
        case .matches: return TextMatch.regex(value, s)
        case .isEmpty: return s.isEmpty
        case .isNotEmpty: return !s.isEmpty
        case .lessThan, .greaterThan, .equalNumber:
            guard let x = Calc.evaluate(s), let y = Calc.evaluate(value) else { return false }
            return test == .lessThan ? x < y : test == .greaterThan ? x > y : x == y
        }
    }
    public var label: String { test.needsValue ? "\(test.label) “\(value)”" : test.label }
}

public enum ClipboardTest: Codable, Hashable, Sendable {
    case hasText, hasImage, hasFiles, isEmpty
    case text(TextCompare)
    public var label: String {
        switch self {
        case .hasText: return "holds text"
        case .hasImage: return "holds an image"
        case .hasFiles: return "holds files"
        case .isEmpty: return "is empty"
        case .text(let c): return "text \(c.label)"
        }
    }
}

public enum FileTest: String, Codable, CaseIterable, Sendable {
    case exists, missing, isFile, isFolder
    public var label: String { self == .exists ? "exists" : self == .missing ? "doesn't exist" : self == .isFile ? "is a file" : "is a folder" }
}

public enum FileKind: Sendable { case file, folder }

public struct UIElementTest: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case button, menuItem, checkbox, any
        public var label: String { self == .button ? "Button" : self == .menuItem ? "Menu item" : self == .checkbox ? "Checkbox" : "Any element" }
    }
    public enum State: String, Codable, CaseIterable, Sendable {
        case exists, missing, enabled, disabled, checked, unchecked
        public var label: String { rawValue == "missing" ? "doesn't exist" : rawValue == "unchecked" ? "isn't ticked" : rawValue == "checked" ? "is ticked" : "is \(rawValue)" }
    }
    public var kind: Kind = .button
    /// Its title; for a menu item, the path with " > " (File > Save).
    public var title = ""
    public var state: State = .exists
    public init(_ kind: Kind = .button, _ title: String = "", _ state: State = .exists) { self.kind = kind; self.title = title; self.state = state }
}

public struct UIElementState: Sendable {
    public var exists: Bool, enabled: Bool, checked: Bool
    public init(exists: Bool, enabled: Bool, checked: Bool) { self.exists = exists; self.enabled = enabled; self.checked = checked }
}

public struct PixelTest: Codable, Hashable, Sendable {
    /// nil = under the pointer. Top-left based screen points.
    public var point: CGPoint?
    public var colour = "#FFFFFF"
    /// Largest difference per channel (0–255).
    public var tolerance = 10
    public init(point: CGPoint? = nil, colour: String = "#FFFFFF", tolerance: Int = 10) { self.point = point; self.colour = colour; self.tolerance = tolerance }

    public static func rgb(_ hex: String) -> (Int, Int, Int)? {
        var h = hex.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6, let v = Int(h, radix: 16) else { return nil }
        return ((v >> 16) & 255, (v >> 8) & 255, v & 255)
    }
    public func matches(_ hex: String) -> Bool {
        guard let a = PixelTest.rgb(hex), let b = PixelTest.rgb(colour) else { return false }
        return abs(a.0 - b.0) <= tolerance && abs(a.1 - b.1) <= tolerance && abs(a.2 - b.2) <= tolerance
    }
}

public enum ScriptKind: String, Codable, CaseIterable, Sendable {
    case shell, appleScript, javaScript, swift
    public var label: String { self == .shell ? "Shell" : self == .appleScript ? "AppleScript" : self == .javaScript ? "JavaScript for Automation" : "Swift" }
}

public enum TypedCase: String, Codable, CaseIterable, Sendable {
    case lower, title, upper
    public var label: String { self == .lower ? "all lowercase" : self == .title ? "Title Case" : "UPPERCASE" }
    public static func of(_ s: String) -> TypedCase {
        let letters = s.filter(\.isLetter)
        if !letters.isEmpty, letters == letters.uppercased(), letters.count > 1 { return .upper }
        if let f = letters.first, f.isUppercase { return .title }
        return .lower
    }
}

public indirect enum MacroCondition: Codable, Hashable, Sendable {
    case all([MacroCondition])
    case any([MacroCondition])
    case not(MacroCondition)
    case variable(String, TextCompare)
    /// Text with tokens and variables, compared.
    case text(String, TextCompare)
    /// True when the calculation isn't 0.
    case calculation(String)
    case clipboard(ClipboardTest)
    case file(String, FileTest)
    case volumeMounted(String)
    case keyDown(KeyID)
    case modifiers(Mods)
    case mouseButton(Int)
    case itemRunning(UUID)
    case lastStepFailed
    case uiElement(UIElementTest)
    case pixel(PixelTest)
    case screenText(TextMatch, area: CGRect?)
    /// A script decides: exit status 0, or a result of "true", "yes" or "1".
    case script(ScriptKind, String)
    /// Any condition from Apps & Context (front app, windows, devices, battery…).
    case context(ConditionItem)
    /// The case the trigger was typed in (snippets).
    case typedCase(TypedCase)

    public var label: String {
        switch self {
        case .all(let l): return l.isEmpty ? "Always" : "All of \(l.count) conditions"
        case .any(let l): return "Any of \(l.count) conditions"
        case .not(let c): return "Not: \(c.label)"
        case .variable(let n, let c): return "Variable \(n) \(c.label)"
        case .text(let t, let c): return "“\(t)” \(c.label)"
        case .calculation(let s): return "\(s) is true"
        case .clipboard(let t): return "The clipboard \(t.label)"
        case .file(let p, let t): return "\((p as NSString).lastPathComponent) \(t.label)"
        case .volumeMounted(let v): return "The disk “\(v)” is connected"
        case .keyDown(let k): return "\(k.name) is held"
        case .modifiers(let m): return "\(m.glyphs()) held"
        case .mouseButton(let b): return "Mouse button \(b + 1) is held"
        case .itemRunning: return "A hotkey is running"
        case .lastStepFailed: return "The last step failed"
        case .uiElement(let u): return "\(u.kind.label) “\(u.title)” \(u.state.label)"
        case .pixel(let p): return "The colour \(p.point == nil ? "under the pointer" : "at a point") is \(p.colour)"
        case .screenText(let m, _): return "Text on screen \(m.test.rawValue) “\(m.value)”"
        case .script(let k, _): return "\(k.label) script says yes"
        case .context(let c): return c.kindLabel
        case .typedCase(let t): return "Typed in \(t.label)"
        }
    }

    /// The kinds offered in the editor, blank.
    public static let blanks: [MacroCondition] = [
        .variable("", TextCompare()), .text("{clipboard}", TextCompare(.contains)), .calculation("1 > 0"), .clipboard(.hasText),
        .file("~/Desktop", .exists), .volumeMounted(""), .keyDown(.code(56)), .modifiers(.bits(.shift, .either)), .mouseButton(0),
        .lastStepFailed, .uiElement(UIElementTest()), .pixel(PixelTest()), .screenText(TextMatch(.contains, ""), area: nil),
        .script(.shell, "test -d ~/Desktop"), .context(.system(.darkMode, true)), .typedCase(.title), .not(.lastStepFailed), .any([]),
    ]
}

/// What conditions read from the Mac and from the running macro.
public protocol MacroWorld: AnyObject {
    func variable(_ name: String) -> String?
    func expand(_ s: String) -> String
    func clipboard() -> (text: String?, image: Bool, files: Bool)
    func fileKind(_ path: String) -> FileKind?
    func volumes() -> [String]
    func keyDown(_ k: KeyID) -> Bool
    func heldModifiers() -> Mods
    func mouseButtonDown(_ b: Int) -> Bool
    func isRunning(_ item: UUID) -> Bool
    var lastFailed: Bool { get }
    func uiElement(_ t: UIElementTest) -> UIElementState
    func pixel(_ t: PixelTest) -> String?
    func screenText(_ area: CGRect?) -> String?
    func script(_ k: ScriptKind, _ s: String) -> Bool
    func context(_ c: ConditionItem) -> Bool
}

public enum MacroConditions {
    public static func check(_ c: MacroCondition, _ w: MacroWorld) -> Bool {
        switch c {
        case .all(let l): return l.allSatisfy { check($0, w) }
        case .any(let l): return l.contains { check($0, w) }
        case .not(let x): return !check(x, w)
        case .variable(let n, let t): return t.with(w).check(w.variable(n) ?? "")
        case .text(let s, let t): return t.with(w).check(w.expand(s))
        case .calculation(let s): return (Calc.evaluate(w.expand(s)) ?? 0) != 0
        case .clipboard(let t):
            let cb = w.clipboard()
            switch t {
            case .hasText: return !(cb.text ?? "").isEmpty
            case .hasImage: return cb.image
            case .hasFiles: return cb.files
            case .isEmpty: return (cb.text ?? "").isEmpty && !cb.image && !cb.files
            case .text(let x): return x.with(w).check(cb.text ?? "")
            }
        case .file(let p, let t):
            let k = w.fileKind((w.expand(p) as NSString).expandingTildeInPath)
            switch t { case .exists: return k != nil; case .missing: return k == nil; case .isFile: return k == .file; case .isFolder: return k == .folder }
        case .volumeMounted(let v): return w.volumes().contains { $0.caseInsensitiveCompare(w.expand(v)) == .orderedSame }
        case .keyDown(let k): return w.keyDown(k)
        case .modifiers(let m): return Combo.modsMatch(want: m, held: w.heldModifiers().subtracting(.capsLock), loose: true, key: nil)
        case .mouseButton(let b): return w.mouseButtonDown(b)
        case .itemRunning(let id): return w.isRunning(id)
        case .lastStepFailed: return w.lastFailed
        case .uiElement(let t):
            let s = w.uiElement(UIElementTest(t.kind, w.expand(t.title), t.state))
            switch t.state {
            case .exists: return s.exists
            case .missing: return !s.exists
            case .enabled: return s.exists && s.enabled
            case .disabled: return s.exists && !s.enabled
            case .checked: return s.exists && s.checked
            case .unchecked: return s.exists && !s.checked
            }
        case .pixel(let p): return w.pixel(p).map(p.matches) ?? false
        case .screenText(let m, let area): return m.check(w.screenText(area))
        case .script(let k, let s): return w.script(k, s)
        case .context(let x): return w.context(x)
        case .typedCase(let t): return TypedCase.of(w.variable("Typed") ?? "") == t
        }
    }
}

extension TextCompare {
    func with(_ w: MacroWorld) -> TextCompare { TextCompare(test, w.expand(value)) }
}

// MARK: - Actions

public struct VariableChange: Codable, Hashable, Sendable {
    public enum Op: String, Codable, CaseIterable, Sendable {
        case set, append, prepend, increase, decrease, toggle, calculate, delete
        public var label: String {
            switch self {
            case .set: return "Set to"
            case .append: return "Add text after"
            case .prepend: return "Add text before"
            case .increase: return "Increase by"
            case .decrease: return "Decrease by"
            case .toggle: return "Toggle (true / false)"
            case .calculate: return "Set to the result of"
            case .delete: return "Delete"
            }
        }
    }
    public var name = "Result"
    public var op: Op = .set
    public var value = ""
    /// Kept across restarts (saved with the settings); off = until the app quits.
    public var keep = false
    public init(_ name: String = "Result", _ op: Op = .set, _ value: String = "", keep: Bool = false) { self.name = name; self.op = op; self.value = value; self.keep = keep }

    /// The new value, or nil to delete.
    public func apply(to old: String?, value v: String) -> String? {
        switch op {
        case .set: return v
        case .append: return (old ?? "") + v
        case .prepend: return v + (old ?? "")
        case .increase, .decrease:
            let a = Calc.evaluate(old ?? "0") ?? 0, b = Calc.evaluate(v.isEmpty ? "1" : v) ?? 0
            return Calc.format(op == .increase ? a + b : a - b)
        case .toggle:
            let on = ["true", "yes", "1", "on"].contains((old ?? "").lowercased())
            return on ? "false" : "true"
        case .calculate: return Calc.evaluate(v).map(Calc.format) ?? ""
        case .delete: return nil
        }
    }
}

public enum ForEachSource: Codable, Hashable, Sendable {
    case lines(String), words(String), characters(String)
    case numbers(from: String, to: String, step: String)
    case files(folder: String, pattern: String)
    case finderSelection
    case runningApps
    case jsonArray(String)
    public var label: String {
        switch self {
        case .lines: return "Each line of"
        case .words: return "Each word of"
        case .characters: return "Each character of"
        case .numbers: return "Each number from"
        case .files: return "Each file in a folder"
        case .finderSelection: return "Each file selected in Finder"
        case .runningApps: return "Each running app"
        case .jsonArray: return "Each value of a JSON list"
        }
    }

    /// The items for the text kinds (the rest are read by the app).
    public func items(_ expand: (String) -> String) -> [String]? {
        switch self {
        case .lines(let s): return expand(s).components(separatedBy: "\n").filter { !$0.isEmpty }
        case .words(let s): return expand(s).split { $0.isWhitespace || $0.isNewline }.map(String.init)
        case .characters(let s): return expand(s).map(String.init)
        case .numbers(let f, let t, let st):
            guard let a = Calc.evaluate(expand(f)), let b = Calc.evaluate(expand(t)) else { return [] }
            let step = Calc.evaluate(expand(st)).map(abs) ?? 1
            guard step > 0 else { return [] }
            var out: [String] = []
            var x = a
            while (a <= b ? x <= b + 1e-9 : x >= b - 1e-9), out.count < 100_000 { out.append(Calc.format(x)); x += a <= b ? step : -step }
            return out
        case .jsonArray(let s):
            guard let d = expand(s).data(using: .utf8), let a = try? JSONSerialization.jsonObject(with: d) as? [Any] else { return [] }
            return a.map { v in
                if let s = v as? String { return s }
                if let n = v as? NSNumber { return Calc.format(n.doubleValue) }
                return (try? JSONSerialization.data(withJSONObject: v)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
            }
        case .files, .finderSelection, .runningApps: return nil
        }
    }
}

public enum LoopControl: String, Codable, CaseIterable, Sendable {
    case breakLoop, continueLoop
    public var label: String { self == .breakLoop ? "Leave the loop" : "Next round of the loop" }
}

public enum MacroWait: Codable, Hashable, Sendable {
    case condition(MacroCondition)
    case appLaunched(AppRef), appQuit(AppRef), appFront(AppRef)
    case clipboardChanged
    case fileExists(String), fileGone(String)
    /// A key: Return or the continue key goes on, Esc (or the cancel key) stops.
    case key
    case windowTitle(TextMatch)
    public var label: String {
        switch self {
        case .condition(let c): return "until \(c.label)"
        case .appLaunched(let a): return "until \(a.name) opens"
        case .appQuit(let a): return "until \(a.name) quits"
        case .appFront(let a): return "until \(a.name) is in front"
        case .clipboardChanged: return "until the clipboard changes"
        case .fileExists(let p): return "until \((p as NSString).lastPathComponent) exists"
        case .fileGone(let p): return "until \((p as NSString).lastPathComponent) is gone"
        case .key: return "for Return (go on) or Esc (stop)"
        case .windowTitle(let m): return "until the front window's title \(m.test.rawValue) “\(m.value)”"
        }
    }
}

public enum TimeoutChoice: String, Codable, CaseIterable, Sendable {
    case stop, goOn, notifyAndStop
    public var label: String { self == .stop ? "Stop the hotkey" : self == .goOn ? "Go on with the next step" : "Notify and stop" }
}

public struct PromptField: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case text, password, checkbox, menu, slider, date
        public var label: String { rawValue.capitalized }
    }
    public var id = UUID()
    public var kind: Kind = .text
    public var label = ""
    public var variable = "Input"
    public var defaultValue = ""
    /// Menu choices.
    public var options: [String] = []
    public var min = 0.0, max = 100.0
    public init(_ kind: Kind = .text, label: String = "", variable: String = "Input") { self.kind = kind; self.label = label; self.variable = variable }
}

public struct InputPrompt: Codable, Hashable, Sendable {
    public var title = "Grabwell Hotkeys"
    public var message = ""
    public var fields: [PromptField] = [PromptField(label: "Text")]
    /// The last button cancels (stops the hotkey).
    public var buttons: [String] = ["OK", "Cancel"]
    /// 0 = waits for ever.
    public var timeoutS = 0
    public var buttonVariable = "Button"
    public init() {}
}

public struct AlertBox: Codable, Hashable, Sendable {
    public var title = "Grabwell Hotkeys"
    public var text = ""
    public var buttons: [String] = ["Continue", "Stop"]
    public var timeoutS = 0
    public var variable = "Button"
    /// The last button stops the hotkey.
    public var lastStops = true
    public init() {}
}

public struct ListPick: Codable, Hashable, Sendable {
    public var title = "Choose"
    /// One choice per line, or a JSON list; tokens and variables allowed.
    public var source = ""
    public var variable = "Choice"
    public var multiple = false
    public init() {}
    public static func choices(_ s: String) -> [String] {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("["), let items = ForEachSource.jsonArray(t).items({ $0 }) { return items }
        return t.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

public enum StopTarget: Codable, Hashable, Sendable {
    case this, all, allOthers, item(UUID)
    public var label: String { switch self { case .this: return "This hotkey"; case .all: return "Every running hotkey"; case .allOthers: return "Every other running hotkey"; case .item: return "A chosen hotkey" } }
}

public struct HTTPRequest: Codable, Hashable, Sendable {
    public enum Method: String, Codable, CaseIterable, Sendable { case GET, POST, PUT, PATCH, DELETE }
    public var method: Method = .GET
    public var url = "https://"
    /// One "Name: value" per line.
    public var headers = ""
    public var body = ""
    public var variable = "Response"
    public var statusVariable = "Status"
    public var timeoutS = 30
    public init() {}
    public static func headerPairs(_ s: String) -> [(String, String)] {
        s.components(separatedBy: "\n").compactMap { l in
            guard let i = l.firstIndex(of: ":") else { return nil }
            let k = l[..<i].trimmingCharacters(in: .whitespaces), v = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
            return k.isEmpty ? nil : (k, v)
        }
    }
}

public struct FileAction: Codable, Hashable, Sendable {
    public enum Op: String, Codable, CaseIterable, Sendable {
        case copy, move, rename, duplicate, trash, delete, newFolder, reveal, read, write, append, info
        public var label: String {
            switch self {
            case .copy: return "Copy to a folder"
            case .move: return "Move to a folder"
            case .rename: return "Rename"
            case .duplicate: return "Duplicate"
            case .trash: return "Move to the Bin"
            case .delete: return "Delete at once"
            case .newFolder: return "New folder"
            case .reveal: return "Show in Finder"
            case .read: return "Read text into a variable"
            case .write: return "Write text (replace)"
            case .append: return "Add text at the end"
            case .info: return "Size, dates and kind into variables"
            }
        }
        public var needsTarget: Bool { [.copy, .move, .rename].contains(self) }
        public var needsText: Bool { self == .write || self == .append }
        public var needsVariable: Bool { self == .read || self == .info }
    }
    public var op: Op = .reveal
    public var path = ""
    /// The folder (copy, move) or the new name (rename).
    public var target = ""
    public var text = ""
    public var variable = "FileText"
    public init() {}

    /// A free name beside the original: "name 2.ext", "name 3.ext"… (duplicates and copies that would clash).
    public static func uniquePath(_ path: String, exists: (String) -> Bool) -> String {
        guard exists(path) else { return path }
        let url = URL(fileURLWithPath: path)
        let ext = url.pathExtension, base = url.deletingPathExtension().lastPathComponent, dir = url.deletingLastPathComponent().path
        var n = 2
        while true {
            let p = dir + "/" + base + " \(n)" + (ext.isEmpty ? "" : ".\(ext)")
            if !exists(p) { return p }
            n += 1
        }
    }
}

public enum TextSource: Codable, Hashable, Sendable {
    case clipboard, selection, variable(String), text(String)
    public var label: String { switch self { case .clipboard: return "The clipboard"; case .selection: return "The selected text"; case .variable(let n): return "Variable \(n)"; case .text: return "Text" } }
}

public enum TextDestination: Codable, Hashable, Sendable {
    case clipboard, variable(String), type, paste, show
    public var label: String { switch self { case .clipboard: return "The clipboard"; case .variable(let n): return "Variable \(n)"; case .type: return "Type it"; case .paste: return "Paste it (replaces the selection)"; case .show: return "Show it in large text" } }
}

public struct TextFilterAction: Codable, Hashable, Sendable {
    public var source: TextSource = .clipboard
    public var ops: [TextFilterOp] = [.trim]
    public var destination: TextDestination = .clipboard
    public init() {}
}

public enum ClipboardSet: Codable, Hashable, Sendable {
    case text(String), file(String), image(String), findPasteboard(String)
    public var label: String { switch self { case .text: return "Text"; case .file: return "A file"; case .image: return "An image file's picture"; case .findPasteboard: return "The Find text (⌘E)" } }
}

public enum OCRSource: Codable, Hashable, Sendable {
    /// nil = the main screen. Top-left based.
    case screen(CGRect?)
    case frontWindow, clipboard
    case file(String)
    public var label: String { switch self { case .screen(let r): return r == nil ? "The whole main screen" : "An area of the screen"; case .frontWindow: return "The front window"; case .clipboard: return "The image on the clipboard"; case .file: return "An image file" } }
}

public enum BrowserChoice: String, Codable, CaseIterable, Sendable {
    case front, safari, chrome, arc, brave, edge
    public var label: String { self == .front ? "The front browser" : rawValue == "edge" ? "Microsoft Edge" : rawValue.capitalized }
    public var bundleID: String? {
        switch self {
        case .front: return nil
        case .safari: return "com.apple.Safari"
        case .chrome: return "com.google.Chrome"
        case .arc: return "company.thebrowser.Browser"
        case .brave: return "com.brave.Browser"
        case .edge: return "com.microsoft.edgemac"
        }
    }
    public static let all: [String] = allCases.compactMap(\.bundleID)
}

public enum BrowserCommand: Codable, Hashable, Sendable {
    case newTab(String), nextTab, previousTab, closeTab, closeOtherTabs, closeTabsRight, closeTabsLeft, newWindow(String), reload
    case runJS(String, variable: String)
    case setURL(String)
    case getURL(variable: String), getTitle(variable: String)
    case clickLink(String)
    case setField(selector: String, value: String)
    case submitForm(selector: String)
    case fieldValue(selector: String, variable: String)
    case check

    public var label: String {
        switch self {
        case .newTab: return "New tab"
        case .nextTab: return "Next tab"
        case .previousTab: return "Previous tab"
        case .closeTab: return "Close the tab"
        case .closeOtherTabs: return "Close the other tabs"
        case .closeTabsRight: return "Close tabs to the right"
        case .closeTabsLeft: return "Close tabs to the left"
        case .newWindow: return "New window"
        case .reload: return "Reload"
        case .runJS: return "Run JavaScript in the page"
        case .setURL: return "Go to an address"
        case .getURL: return "Address into a variable"
        case .getTitle: return "Title into a variable"
        case .clickLink: return "Click a link by its text"
        case .setField: return "Fill in a field"
        case .submitForm: return "Submit a form"
        case .fieldValue: return "A field's value into a variable"
        case .check: return "Check that automation is allowed"
        }
    }
    public static let blanks: [BrowserCommand] = [.newTab(""), .nextTab, .previousTab, .closeTab, .closeOtherTabs, .closeTabsRight, .closeTabsLeft,
                                                   .newWindow(""), .reload, .runJS("document.title", variable: "Result"), .setURL("https://"),
                                                   .getURL(variable: "URL"), .getTitle(variable: "Title"), .clickLink(""),
                                                   .setField(selector: "input[name=q]", value: ""), .submitForm(selector: "form"),
                                                   .fieldValue(selector: "input", variable: "Field"), .check]

    /// The JavaScript run in the page for the page-control commands (selectors and text quoted safely).
    public var pageScript: String? {
        func q(_ s: String) -> String { TextFilters.apply(.jsonEscape, s) }
        switch self {
        case .runJS(let js, _): return js
        case .clickLink(let t):
            return "(function(){var t=\"\(q(t))\".toLowerCase();var a=[].slice.call(document.querySelectorAll('a,button'));var e=a.find(function(x){return (x.innerText||'').trim().toLowerCase()===t})||a.find(function(x){return (x.innerText||'').toLowerCase().indexOf(t)>=0});if(e){e.click();return 'ok'}return 'missing'})()"
        case .setField(let s, let v):
            return "(function(){var e=document.querySelector(\"\(q(s))\");if(!e)return 'missing';if(e.type==='checkbox'||e.type==='radio'){e.checked=/^(1|true|yes|on)$/i.test(\"\(q(v))\")}else{e.value=\"\(q(v))\"}e.dispatchEvent(new Event('input',{bubbles:true}));e.dispatchEvent(new Event('change',{bubbles:true}));return 'ok'})()"
        case .submitForm(let s):
            return "(function(){var e=document.querySelector(\"\(q(s))\");if(!e)return 'missing';if(e.requestSubmit){e.requestSubmit()}else{e.submit()}return 'ok'})()"
        case .fieldValue(let s, _):
            return "(function(){var e=document.querySelector(\"\(q(s))\");return e?(e.value!==undefined?e.value:e.innerText):''})()"
        default: return nil
        }
    }
}

public struct BrowserAction: Codable, Hashable, Sendable {
    public var browser: BrowserChoice = .front
    public var command: BrowserCommand = .newTab("")
    public init(_ b: BrowserChoice = .front, _ c: BrowserCommand = .newTab("")) { browser = b; command = c }
}

public struct KeychainAction: Codable, Hashable, Sendable {
    public var save = false
    public var service = ""
    public var account = ""
    /// Saved (when saving).
    public var value = ""
    /// Read into (when reading).
    public var variable = "Password"
    public init() {}
}

public struct MessageAction: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case email, iMessage; public var label: String { self == .email ? "Email (Mail)" : "Message (Messages)" } }
    public var kind: Kind = .email
    public var to = ""
    public var subject = ""
    public var text = ""
    /// Off = leave the email open to check before sending.
    public var send = false
    public init() {}
}

public struct TypingCollect: Codable, Hashable, Sendable {
    public var variable = "Typed"
    /// Keys that end it, besides Return; Esc stops the hotkey.
    public var endCharacters = ""
    public var maxSeconds = 30
    /// The typing also reaches the app.
    public var passThrough = true
    public init() {}
}

public enum QuickMacroChange: String, Codable, CaseIterable, Sendable {
    case toggleRecording, play
    public var label: String { self == .toggleRecording ? "Start or stop the quick recording" : "Play the quick recording" }
}

public enum FinderHelper: String, Codable, CaseIterable, Sendable {
    case newTextFile, compressSelection, copyPaths
    public var label: String { self == .newTextFile ? "New text file in the front Finder folder" : self == .compressSelection ? "Compress the Finder selection" : "Copy the selected files' paths" }
}

public struct ImageAction: Codable, Hashable, Sendable {
    public enum Op: Codable, Hashable, Sendable {
        case resize(maxPixels: Int), rotate(degrees: Int), flipHorizontal, flipVertical, convert(format: String)
        public var label: String {
            switch self {
            case .resize(let p): return "Fit in \(p) pixels"
            case .rotate(let d): return "Rotate \(d)°"
            case .flipHorizontal: return "Flip left to right"
            case .flipVertical: return "Flip upside down"
            case .convert(let f): return "Convert to \(f.uppercased())"
            }
        }
        public static let blanks: [Op] = [.resize(maxPixels: 1024), .rotate(degrees: 90), .flipHorizontal, .flipVertical, .convert(format: "png")]
    }
    public var op: Op = .resize(maxPixels: 1024)
    /// Empty = the image on the clipboard (changed in place); otherwise a file path (a copy is written beside it).
    public var path = ""
    public init() {}
}

public enum MusicLibrary: Codable, Hashable, Sendable {
    case rate(stars: Int), love, playPlaylist(String), playTrack(String), shufflePlaylist(String)
    public var label: String {
        switch self {
        case .rate(let s): return "Rate the song \(s) stars"
        case .love: return "Favourite the song"
        case .playPlaylist(let p): return "Play the playlist “\(p)”"
        case .playTrack(let t): return "Play the song “\(t)”"
        case .shufflePlaylist(let p): return "Shuffle the playlist “\(p)”"
        }
    }
}

public enum QuickTimeCommand: Codable, Hashable, Sendable {
    case playPause, stepForward, stepBackward, volume(Int)
    public var label: String { switch self { case .playPause: return "Play or pause"; case .stepForward: return "Step forward"; case .stepBackward: return "Step back"; case .volume(let v): return "Movie volume \(v)%" } }
}

public enum ScriptOutput: Codable, Hashable, Sendable {
    case ignore, hud, notification, largeText, type, paste, clipboard
    case variable(String), file(String)
    public var label: String {
        switch self {
        case .ignore: return "Ignore the result"
        case .hud: return "Show it as a notice"
        case .notification: return "Show it as a notification"
        case .largeText: return "Show it in large text"
        case .type: return "Type it"
        case .paste: return "Paste it"
        case .clipboard: return "Copy it"
        case .variable(let n): return "Save it in variable \(n)"
        case .file(let p): return "Save it to \((p as NSString).lastPathComponent)"
        }
    }
}

public struct ScriptStep: Codable, Hashable, Sendable {
    public var kind: ScriptKind = .shell
    public var script = ""
    public var output: ScriptOutput = .variable("Result")
    public var timeoutS = 60
    public init(_ kind: ScriptKind = .shell, _ script: String = "") { self.kind = kind; self.script = script }
}

/// Built-in automation actions (M11). Bodies are nested step lists.
public indirect enum MacroAction: Codable, Hashable, Sendable {
    // Flow (H-A5.8, H-A5.192–H-A5.206, H-A8.19)
    case ifThen(MacroCondition, then: [ActionStep], otherwise: [ActionStep])
    case repeatTimes(String, [ActionStep])
    case whileLoop(MacroCondition, until: Bool, [ActionStep])
    case forEach(ForEachSource, variable: String, [ActionStep])
    case loop(LoopControl)
    case group(String, concurrent: Bool, [ActionStep])
    case comment(String)
    case pause(ms: Int, randomMs: Int)
    case waitUntil(MacroWait, timeoutMs: Int, onTimeout: TimeoutChoice)
    case stop(StopTarget)
    case call(UUID, args: [String], result: String)
    case returnValue(String)
    case tryCatch([ActionStep], catch: [ActionStep])
    case throwError(String)
    case assert(MacroCondition, message: String)
    case semaphore(String, lock: Bool, timeoutMs: Int)
    case debounce(ms: Int)
    case fireTrigger(String)
    // Variables and text (H-A4.44, H-A5.155, H-A5.207)
    case setVariable(VariableChange)
    case filter(TextFilterAction)
    // Talking to the user (H-A5.178, H-A5.189, H-A5.190, H-A1.52, H-A5.199)
    case ask(InputPrompt)
    case alert(AlertBox)
    case pickFromList(ListPick)
    case collectTyping(TypingCollect)
    case highlightArea(CGRect, oval: Bool, seconds: Double)
    // Scripts, web and files (H-A5.61, H-A5.64, H-A5.226, H-A5.228–H-A5.230, H-A5.184)
    case script(ScriptStep)
    case http(HTTPRequest)
    case file(FileAction)
    case log(path: String, text: String)
    // Clipboard (H-A5.149, H-A5.156)
    case clipboardSlot(save: Bool, slot: Int)
    case setClipboard(ClipboardSet)
    // Screen (H-A5.232, H-A5.233)
    case ocr(OCRSource, variable: String)
    case pixelColor(PixelTest, variable: String)
    // Apps (H-A5.220–H-A5.224, H-A5.227, H-A5.210, H-A5.102, H-A5.103, H-A5.145, H-A5.146, H-A5.231, H-A5.234)
    case browser(BrowserAction)
    case keychain(KeychainAction)
    case message(MessageAction)
    case finder(FinderHelper)
    case image(ImageAction)
    case musicLibrary(MusicLibrary)
    case quickTime(QuickTimeCommand)
    case calendarEvent(title: String, inMinutes: Int, lengthMinutes: Int)
    case desktopPicture(String)
    case networkLocation(String)
    // UI (H-A5.167, H-A5.38, H-A5.69)
    case pressUIElement(UIElementTest)
    case clickMenuExtra(String)
    case postNotification(name: String, object: String)
    // Input (H-A5.200, H-A5.211, H-A8.*)
    case blockInput(Switch)
    case play(Recording)
    case quickMacro(QuickMacroChange)
    case record

    public var summary: String {
        switch self {
        case .ifThen(let c, let t, let e): return "If \(c.label) (\(t.count) steps\(e.isEmpty ? "" : ", otherwise \(e.count)"))"
        case .repeatTimes(let n, let b): return "Repeat \(n) times (\(b.count) steps)"
        case .whileLoop(let c, let until, let b): return "\(until ? "Until" : "While") \(c.label) (\(b.count) steps)"
        case .forEach(let s, let v, let b): return "\(s.label)… as \(v) (\(b.count) steps)"
        case .loop(let l): return l.label
        case .group(let n, let c, let b): return "\(n.isEmpty ? "Group" : n)\(c ? ", all at once" : "") (\(b.count) steps)"
        case .comment(let t): return t.isEmpty ? "—" : "// \(t)"
        case .pause(let ms, let r): return r > 0 ? "Wait \(ms)–\(ms + r) ms" : "Wait \(ms) ms"
        case .waitUntil(let w, let t, _): return "Wait \(w.label)" + (t > 0 ? ", at most \(t / 1000) s" : "")
        case .stop(let s): return "Stop: \(s.label)"
        case .call(_, let a, _): return "Run a hotkey as a subroutine" + (a.isEmpty ? "" : " with \(a.count) values")
        case .returnValue(let v): return "Return “\(v)”"
        case .tryCatch(let a, let b): return "Try \(a.count) steps, on error \(b.count)"
        case .throwError(let m): return "Stop with the error “\(m)”"
        case .assert(let c, _): return "Make sure \(c.label)"
        case .semaphore(let n, let lock, _): return lock ? "Only one at a time: “\(n)”" : "Let the next one in: “\(n)”"
        case .debounce(let ms): return "Go on only if not set off again within \(ms) ms"
        case .fireTrigger(let n): return "Fire the named trigger “\(n)”"
        case .setVariable(let v): return v.op == .delete ? "Delete variable \(v.name)" : "\(v.name): \(v.op.label.lowercased()) \(v.value)"
        case .filter(let f): return "\(f.source.label): \(f.ops.map(\.label).joined(separator: ", ")) → \(f.destination.label.lowercased())"
        case .ask(let p): return "Ask: \(p.fields.map(\.label).joined(separator: ", "))"
        case .alert(let a): return "Message: \(a.text)"
        case .pickFromList(let l): return "Choose from a list into \(l.variable)"
        case .collectTyping(let t): return "Collect what's typed into \(t.variable)"
        case .highlightArea(_, let oval, _): return oval ? "Highlight an area (oval)" : "Highlight an area"
        case .script(let s): return "\(s.kind.label) script → \(s.output.label.lowercased())"
        case .http(let h): return "\(h.method.rawValue) \(h.url)"
        case .file(let f): return "\(f.op.label): \((f.path as NSString).lastPathComponent)"
        case .log(let p, _): return "Log a line to \((p as NSString).lastPathComponent)"
        case .clipboardSlot(let save, let n): return save ? "Save the clipboard in slot \(n)" : "Put back clipboard slot \(n)"
        case .setClipboard(let c): return "Set the clipboard: \(c.label.lowercased())"
        case .ocr(let s, let v): return "Read text from \(s.label.lowercased()) into \(v)"
        case .pixelColor(_, let v): return "Colour into \(v)"
        case .browser(let b): return "\(b.browser.label): \(b.command.label)"
        case .keychain(let k): return k.save ? "Save a password in the keychain" : "Password from the keychain into \(k.variable)"
        case .message(let m): return "\(m.kind.label) to \(m.to)"
        case .finder(let f): return f.label
        case .image(let i): return i.op.label
        case .musicLibrary(let m): return m.label
        case .quickTime(let q): return "QuickTime: \(q.label.lowercased())"
        case .calendarEvent(let t, _, _): return "Calendar event “\(t)”"
        case .desktopPicture: return "Set the desktop picture"
        case .networkLocation(let n): return "Network location “\(n)”"
        case .pressUIElement(let u): return "Press \(u.kind.label.lowercased()) “\(u.title)”"
        case .clickMenuExtra(let n): return "Click the menu bar item “\(n)”"
        case .postNotification(let n, _): return "Send the notification \(n)"
        case .blockInput(let s): return "Block keyboard and mouse: \(s.rawValue)"
        case .play(let r): return "Play “\(r.name.isEmpty ? "recording" : r.name)” (\(r.events.count) events)"
        case .quickMacro(let q): return q.label
        case .record: return "Record a macro"
        }
    }

    /// The nested step lists, for walking and the editor.
    public var bodies: [[ActionStep]] {
        switch self {
        case .ifThen(_, let a, let b), .tryCatch(let a, let b): return [a, b]
        case .repeatTimes(_, let b), .whileLoop(_, _, let b), .forEach(_, _, let b), .group(_, _, let b): return [b]
        default: return []
        }
    }
    /// Steps that send keys or clicks (wait for held modifiers first).
    public var sendsInput: Bool {
        switch self {
        case .play, .quickMacro, .pressUIElement, .clickMenuExtra: return true
        case .filter(let f): return f.destination == .type || f.destination == .paste
        case .script(let s): return s.output == .type || s.output == .paste
        default: return false
        }
    }
}
