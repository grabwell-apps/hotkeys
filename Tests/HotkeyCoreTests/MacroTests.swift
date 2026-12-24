import XCTest
import CoreGraphics
@testable import HotkeyCore

/// M11: variables in text, calculations, text filters, conditions, variable changes, loops' items, schedules and
/// cron, "When…" matching, recordings, and the engine's typing watch.
final class MacroTests: XCTestCase {
    final class World: MacroWorld {
        var vars: [String: String] = [:]
        var clip: (text: String?, image: Bool, files: Bool) = ("hello", false, false)
        var files: [String: FileKind] = [:]
        var vols: [String] = ["Backup"]
        var keys: Set<UInt16> = []
        var mods = Mods()
        var buttons: Set<Int> = []
        var running: Set<UUID> = []
        var lastFailed = false
        var element = UIElementState(exists: true, enabled: false, checked: true)
        var pixelHex: String? = "#FF0000"
        var screen: String? = "Invoice total 42"
        var scriptOK = true
        var contextOK = false
        func variable(_ n: String) -> String? { vars.first { $0.key.lowercased() == n.lowercased() }?.value }
        func expand(_ s: String) -> String { MacroText.expand(s, vars) }
        func clipboard() -> (text: String?, image: Bool, files: Bool) { clip }
        func fileKind(_ p: String) -> FileKind? { files[p] }
        func volumes() -> [String] { vols }
        func keyDown(_ k: KeyID) -> Bool { k.code.map(keys.contains) ?? false }
        func heldModifiers() -> Mods { mods }
        func mouseButtonDown(_ b: Int) -> Bool { buttons.contains(b) }
        func isRunning(_ id: UUID) -> Bool { running.contains(id) }
        func uiElement(_ t: UIElementTest) -> UIElementState { t.title == "Save" ? element : UIElementState(exists: false, enabled: false, checked: false) }
        func pixel(_ t: PixelTest) -> String? { pixelHex }
        func screenText(_ area: CGRect?) -> String? { screen }
        func script(_ k: ScriptKind, _ s: String) -> Bool { scriptOK }
        func context(_ c: ConditionItem) -> Bool { contextOK }
    }

    func testVariablesInText() {
        let v = ["Name": "Ada", "count": "3"]
        XCTAssertEqual(MacroText.expand("Hi {name}, {COUNT} new", v), "Hi Ada, 3 new")
        XCTAssertEqual(MacroText.expand("{unknown} stays, {var:unknown} goes", v), "{unknown} stays,  goes")
        XCTAssertEqual(MacroText.expand("no braces", v), "no braces")
        XCTAssertEqual(MacroText.names(in: "{a} and {var:b.c}"), ["a", "b.c"])
        XCTAssertTrue(MacroText.isName("Total_2"))
        XCTAssertFalse(MacroText.isName("2x"))
        XCTAssertFalse(MacroText.isName("a b"))
    }

    func testCalc() {
        XCTAssertEqual(Calc.evaluate("1 + 2 * 3"), 7)
        XCTAssertEqual(Calc.evaluate("(1 + 2) * 3"), 9)
        XCTAssertEqual(Calc.evaluate("2 ^ 3 ^ 2"), 512)
        XCTAssertEqual(Calc.evaluate("-4 + 10 % 3"), -3)
        XCTAssertEqual(Calc.evaluate("max(2, 9, 4) + abs(-1)"), 10)
        XCTAssertEqual(Calc.evaluate("round(3.14159, 2)"), 3.14)
        XCTAssertEqual(Calc.evaluate("5 > 3"), 1)
        XCTAssertEqual(Calc.evaluate("5 <= 3"), 0)
        XCTAssertEqual(Calc.evaluate("random(1, 6)", random: { _, _ in 4 }), 4)
        XCTAssertEqual(Calc.evaluate("2e3"), 2000)
        XCTAssertNil(Calc.evaluate("1 +"))
        XCTAssertNil(Calc.evaluate("foo(1)"))
        XCTAssertNil(Calc.evaluate("1 / 0"))
        XCTAssertEqual(Calc.format(3), "3")
        XCTAssertEqual(Calc.format(2.5), "2.5")
        XCTAssertEqual(Calc.format(1.0 / 3), "0.3333333333")
    }

    func testTextFilters() {
        XCTAssertEqual(TextFilters.apply([.trim, .uppercase], to: "  hi there "), "HI THERE")
        XCTAssertEqual(TextFilters.apply(.sentenceCase, "hello WORLD. bye now"), "Hello world. Bye now")
        XCTAssertEqual(TextFilters.apply(.titleCase, "the quick fox"), "The Quick Fox")
        XCTAssertEqual(TextFilters.apply(.urlEncode, "a b&c"), "a%20b%26c")
        XCTAssertEqual(TextFilters.apply(.urlDecode, "a%20b+c"), "a b c")
        XCTAssertEqual(TextFilters.apply(.base64Decode, TextFilters.apply(.base64Encode, "Grabwell")), "Grabwell")
        XCTAssertEqual(TextFilters.apply(.htmlEscape, "<b>&"), "&lt;b&gt;&amp;")
        XCTAssertEqual(TextFilters.apply(.jsonEscape, "say \"hi\"\n"), "say \\\"hi\\\"\\n")
        XCTAssertEqual(TextFilters.apply(.replace(find: "\\d+", with: "#", regex: true), "a1b22"), "a#b#")
        XCTAssertEqual(TextFilters.apply(.replace(find: ".", with: "!", regex: false), "a.b"), "a!b")
        XCTAssertEqual(TextFilters.apply(.extract(regex: "order (\\d+)"), "your order 123 shipped"), "123")
        XCTAssertEqual(TextFilters.apply(.sortLines, "b\na\nc"), "a\nb\nc")
        XCTAssertEqual(TextFilters.apply(.uniqueLines, "a\nb\na"), "a\nb")
        XCTAssertEqual(TextFilters.apply(.numberLines, "x\ny"), "1. x\n2. y")
        XCTAssertEqual(TextFilters.apply(.countWords, "one two  three"), "3")
        XCTAssertEqual(TextFilters.apply(.substring(from: -3, length: 3), "abcdef"), "def")
        XCTAssertEqual(TextFilters.apply(.calculate, "6*7"), "42")
        XCTAssertEqual(TextFilters.apply(.removeLineBreaks, "a\n b\n\nc"), "a b c")
        XCTAssertEqual(TextFilters.apply(.cleanTrackingURLs, "see https://x.com/p?id=4&utm_source=tw&fbclid=9 ok"), "see https://x.com/p?id=4 ok")
        XCTAssertEqual(TextFilters.apply(.cleanTrackingURLs, "https://x.com/?utm_medium=a"), "https://x.com/")
    }

    func testJSONAndJavaScript() {
        let j = #"{"user":{"name":"Ada","tags":["a","b"],"age":36,"ok":true}}"#
        XCTAssertEqual(TextFilters.jsonValue(j, "user.name"), "Ada")
        XCTAssertEqual(TextFilters.jsonValue(j, "user.tags[1]"), "b")
        XCTAssertEqual(TextFilters.jsonValue(j, "user.age"), "36")
        XCTAssertEqual(TextFilters.jsonValue(j, "user.ok"), "true")
        XCTAssertEqual(TextFilters.jsonValue(j, "user.tags"), #"["a","b"]"#)
        XCTAssertNil(TextFilters.jsonValue(j, "user.missing"))
        XCTAssertEqual(TextFilters.apply(.javaScript("return text.split('').reverse().join('')"), "abc"), "cba")
        XCTAssertEqual(TextFilters.apply(.javaScript("throw 1"), "kept"), "kept", "a failing script leaves the text")
    }

    func testConditions() {
        let w = World()
        w.vars = ["Count": "5", "Name": "ada"]
        XCTAssertTrue(MacroConditions.check(.variable("count", TextCompare(.greaterThan, "4")), w))
        XCTAssertFalse(MacroConditions.check(.variable("count", TextCompare(.lessThan, "4")), w))
        XCTAssertTrue(MacroConditions.check(.variable("Name", TextCompare(.is, "ADA")), w))
        XCTAssertTrue(MacroConditions.check(.variable("Missing", TextCompare(.isEmpty)), w))
        XCTAssertTrue(MacroConditions.check(.text("{Name}!", TextCompare(.endsWith, "!")), w))
        XCTAssertTrue(MacroConditions.check(.calculation("{Count} * 2 == 10"), w))
        XCTAssertTrue(MacroConditions.check(.clipboard(.hasText), w))
        XCTAssertFalse(MacroConditions.check(.clipboard(.hasImage), w))
        XCTAssertTrue(MacroConditions.check(.clipboard(.text(TextCompare(.beginsWith, "hel"))), w))
        w.files["/tmp/x"] = .folder
        XCTAssertTrue(MacroConditions.check(.file("/tmp/x", .isFolder), w))
        XCTAssertTrue(MacroConditions.check(.file("/tmp/y", .missing), w))
        XCTAssertTrue(MacroConditions.check(.volumeMounted("backup"), w))
        w.keys = [56]; w.mods = .leftShift; w.buttons = [1]
        XCTAssertTrue(MacroConditions.check(.keyDown(.code(56)), w))
        XCTAssertTrue(MacroConditions.check(.modifiers(.bits(.shift, .either)), w))
        XCTAssertFalse(MacroConditions.check(.modifiers(.bits(.command, .either)), w))
        XCTAssertTrue(MacroConditions.check(.mouseButton(1), w))
        XCTAssertTrue(MacroConditions.check(.uiElement(UIElementTest(.button, "Save", .disabled)), w))
        XCTAssertTrue(MacroConditions.check(.uiElement(UIElementTest(.button, "Open", .missing)), w))
        XCTAssertTrue(MacroConditions.check(.uiElement(UIElementTest(.checkbox, "Save", .checked)), w))
        XCTAssertTrue(MacroConditions.check(.pixel(PixelTest(colour: "#F5050A", tolerance: 12)), w))
        XCTAssertFalse(MacroConditions.check(.pixel(PixelTest(colour: "#00FF00")), w))
        XCTAssertTrue(MacroConditions.check(.screenText(TextMatch(.contains, "total"), area: nil), w))
        XCTAssertTrue(MacroConditions.check(.all([.script(.shell, "true"), .not(.context(.system(.darkMode, true)))]), w))
        XCTAssertTrue(MacroConditions.check(.any([.lastStepFailed, .clipboard(.hasText)]), w))
        XCTAssertTrue(MacroConditions.check(.all([]), w), "an empty All is always true")
        w.vars["Typed"] = "Btw"
        XCTAssertTrue(MacroConditions.check(.typedCase(.title), w))
        XCTAssertEqual(TypedCase.of("BTW"), .upper)
        XCTAssertEqual(TypedCase.of("btw"), .lower)
    }

    func testVariableChanges() {
        XCTAssertEqual(VariableChange("x", .set).apply(to: "old", value: "new"), "new")
        XCTAssertEqual(VariableChange("x", .append).apply(to: "a", value: "b"), "ab")
        XCTAssertEqual(VariableChange("x", .prepend).apply(to: "a", value: "b"), "ba")
        XCTAssertEqual(VariableChange("x", .increase).apply(to: "4", value: ""), "5")
        XCTAssertEqual(VariableChange("x", .decrease).apply(to: nil, value: "2.5"), "-2.5")
        XCTAssertEqual(VariableChange("x", .toggle).apply(to: "true", value: ""), "false")
        XCTAssertEqual(VariableChange("x", .toggle).apply(to: nil, value: ""), "true")
        XCTAssertEqual(VariableChange("x", .calculate).apply(to: nil, value: "2*21"), "42")
        XCTAssertNil(VariableChange("x", .delete).apply(to: "a", value: ""))
    }

    func testLoopItems() {
        let id: (String) -> String = { $0 }
        XCTAssertEqual(ForEachSource.lines("a\n\nb").items(id), ["a", "b"])
        XCTAssertEqual(ForEachSource.words("one two\nthree").items(id), ["one", "two", "three"])
        XCTAssertEqual(ForEachSource.characters("ab").items(id), ["a", "b"])
        XCTAssertEqual(ForEachSource.numbers(from: "1", to: "3", step: "1").items(id), ["1", "2", "3"])
        XCTAssertEqual(ForEachSource.numbers(from: "10", to: "0", step: "5").items(id), ["10", "5", "0"])
        XCTAssertEqual(ForEachSource.numbers(from: "0", to: "1", step: "0.5").items(id), ["0", "0.5", "1"])
        XCTAssertEqual(ForEachSource.jsonArray(#"["x", 2, {"a":1}]"#).items(id), ["x", "2", #"{"a":1}"#])
        XCTAssertNil(ForEachSource.finderSelection.items(id))
        XCTAssertEqual(ListPick.choices("a\n b \n\n"), ["a", "b"])
        XCTAssertEqual(ListPick.choices(#"["x","y"]"#), ["x", "y"])
    }

    func testSmallHelpers() {
        XCTAssertEqual(HTTPRequest.headerPairs("Accept: json\nbad\nX-Key: a:b").map { $0.0 + "=" + $0.1 }, ["Accept=json", "X-Key=a:b"])
        let taken: Set<String> = ["/t/a.txt", "/t/a 2.txt"]
        XCTAssertEqual(FileAction.uniquePath("/t/a.txt") { taken.contains($0) }, "/t/a 3.txt")
        XCTAssertEqual(FileAction.uniquePath("/t/b.txt") { taken.contains($0) }, "/t/b.txt")
        XCTAssertEqual(PixelTest.rgb("#0A0B0C")?.2, 12)
        let js = BrowserCommand.setField(selector: "input[name=\"q\"]", value: "a\"b").pageScript ?? ""
        XCTAssertTrue(js.contains("input[name=\\\"q\\\"]") && js.contains("a\\\"b"), "selectors and values are quoted")
        XCTAssertNil(BrowserCommand.nextTab.pageScript)
        XCTAssertEqual(MacroAction.ifThen(.lastStepFailed, then: [ActionStep(.delay(ms: 1))], otherwise: []).bodies.map(\.count), [1, 0])
        XCTAssertTrue(MacroAction.play(Recording()).sendsInput)
    }

    func cal() -> Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    func date(_ s: String) -> Date { let f = ISO8601DateFormatter(); return f.date(from: s)! }

    func testDailySchedule() {
        var s = Schedule(); s.hour = 9; s.minute = 30
        XCTAssertEqual(s.next(after: date("2026-12-24T08:00:00Z"), calendar: cal()), date("2026-12-24T09:30:00Z"))
        XCTAssertEqual(s.next(after: date("2026-12-24T09:30:00Z"), calendar: cal()), date("2026-12-25T09:30:00Z"))
        s.weekdays = [2]   // Mondays; 24 Dec 2026 is a Thursday
        XCTAssertEqual(s.next(after: date("2026-12-24T10:00:00Z"), calendar: cal()), date("2026-12-28T09:30:00Z"))
        XCTAssertEqual(s.label, "At 09:30 on Mon")
    }

    func testIntervalSchedule() {
        var s = Schedule(); s.kind = .interval; s.everySeconds = 900
        XCTAssertEqual(s.next(after: date("2026-12-24T08:00:00Z"), calendar: cal()), date("2026-12-24T08:15:00Z"))
        s.fromMinute = 9 * 60; s.toMinute = 17 * 60
        XCTAssertEqual(s.next(after: date("2026-12-24T08:00:00Z"), calendar: cal()), date("2026-12-24T09:00:00Z"), "jumps to the window")
        XCTAssertEqual(s.next(after: date("2026-12-24T16:50:00Z"), calendar: cal()), date("2026-12-25T09:00:00Z"), "next day's window")
        XCTAssertEqual(s.label, "Every 15 min from 09:00 to 17:00")
        var once = Schedule(); once.kind = .once; once.date = date("2026-12-31T23:00:00Z")
        XCTAssertEqual(once.next(after: date("2026-12-24T00:00:00Z"), calendar: cal()), once.date)
        XCTAssertNil(once.next(after: date("2027-01-01T00:00:00Z"), calendar: cal()))
    }

    func testCron() {
        var s = Schedule(); s.kind = .cron
        s.cron = "0 9 * * 1-5"
        XCTAssertEqual(s.next(after: date("2026-12-25T10:00:00Z"), calendar: cal()), date("2026-12-28T09:00:00Z"), "Friday after 9 → Monday")
        s.cron = "*/15 * * * *"
        XCTAssertEqual(s.next(after: date("2026-12-24T08:07:30Z"), calendar: cal()), date("2026-12-24T08:15:00Z"))
        s.cron = "30 0 1 1 *"
        XCTAssertEqual(s.next(after: date("2026-12-24T08:00:00Z"), calendar: cal()), date("2027-01-01T00:30:00Z"))
        s.cron = "0 12 * * 0"
        XCTAssertEqual(s.next(after: date("2026-12-24T08:00:00Z"), calendar: cal()), date("2026-12-27T12:00:00Z"), "Sunday")
        XCTAssertNil(Cron("61 * * * *"))
        XCTAssertNil(Cron("* * *"))
        XCTAssertNotNil(Cron("0,30 8-18/2 * * 7"))
    }

    func testWhenMatching() {
        var t = WhenTrigger(.appLaunched)
        XCTAssertTrue(t.matches(WhenEvent(.appLaunched, bundleID: "com.apple.Safari")))
        XCTAssertFalse(t.matches(WhenEvent(.appQuit, bundleID: "com.apple.Safari")))
        t.apps = [AppRef(bundleID: "com.apple.Mail", name: "Mail")]
        XCTAssertFalse(t.matches(WhenEvent(.appLaunched, bundleID: "com.apple.Safari")))
        XCTAssertTrue(t.matches(WhenEvent(.appLaunched, bundleID: "com.apple.Mail")))
        let low = WhenTrigger(.batteryBelow)
        XCTAssertTrue(low.matches(WhenEvent(.batteryBelow, number: 19, previous: 21)), "crossing 20%")
        XCTAssertFalse(low.matches(WhenEvent(.batteryBelow, number: 18, previous: 19)), "already below")
        var wifi = WhenTrigger(.wifiJoined); wifi.match = TextMatch(.contains, "home")
        XCTAssertTrue(wifi.matches(WhenEvent(.wifiJoined, text: "Home 5G")))
        XCTAssertFalse(wifi.matches(WhenEvent(.wifiJoined, text: "Office")))
        var named = WhenTrigger(.namedTrigger); named.match.value = "deploy"
        XCTAssertTrue(named.matches(WhenEvent(.namedTrigger, text: "Deploy")))
        XCTAssertFalse(named.matches(WhenEvent(.namedTrigger, text: "deploy-now")), "names match whole")
        var folder = WhenTrigger(.fileChanged); folder.match.value = "/tmp/in"
        XCTAssertTrue(folder.matches(WhenEvent(.fileChanged, text: "/tmp/in/a.txt")))
        XCTAssertTrue(WhenTrigger(.idle).matches(WhenEvent(.idle, number: 6)))
        XCTAssertFalse(WhenTrigger(.idle).matches(WhenEvent(.idle, number: 4)))
        XCTAssertEqual(WhenTrigger(.idle).display, "No keyboard or mouse use for a while: 5 min")
        XCTAssertEqual(Set(WhenKind.allCases.map(\.category)).count, WhenKind.Category.allCases.count, "every category used")
    }

    func testRecordingTools() {
        var r = Recording(events: [
            RecEvent(at: 1.0, .move(x: 1, y: 1)), RecEvent(at: 1.1, .move(x: 5, y: 5)),
            RecEvent(at: 2.0, .button(0, down: true, x: 5, y: 5, clicks: 1)), RecEvent(at: 2.1, .button(0, down: false, x: 5, y: 5, clicks: 1)),
            RecEvent(at: 3.0, .key(code: 4, down: true, mods: [], chars: "h")), RecEvent(at: 3.1, .key(code: 4, down: false, mods: [], chars: "h")),
            RecEvent(at: 3.2, .key(code: 34, down: true, mods: .leftShift, chars: "I")), RecEvent(at: 3.3, .key(code: 34, down: false, mods: .leftShift, chars: "I")),
            RecEvent(at: 4.0, .key(code: 8, down: true, mods: .leftCommand, chars: "c")), RecEvent(at: 4.1, .key(code: 8, down: false, mods: .leftCommand, chars: "c")),
        ])
        XCTAssertEqual(RecordingTools.simplify(r).events.count, 9, "moves in a row become one")
        let typed = RecordingTools.collapseTyping(r)
        XCTAssertTrue(typed.events.contains { $0.kind == .text("hI") }, "plain typing becomes one Type step")
        XCTAssertEqual(typed.events.filter { if case .key = $0.kind { return true }; return false }.count, 2, "⌘C stays as keys")
        var s = RecordingTools.schedule(r)
        XCTAssertEqual(s.first?.at, 0)
        XCTAssertEqual(s.last?.at ?? 0, 3.1, accuracy: 0.0001)
        r.speed = 2
        XCTAssertEqual(RecordingTools.duration(r), 1.55, accuracy: 0.0001)
        r.keepPauses = false
        s = RecordingTools.schedule(r)
        XCTAssertEqual(s.last?.at ?? 0, RecordingTools.fixedGap * 9, accuracy: 0.0001)
        r.events[0].enabled = false
        XCTAssertEqual(RecordingTools.schedule(r).count, 9, "unticked steps are skipped")
        let rel = RecordingTools.relative(r, to: CGRect(x: 100, y: 50, width: 10, height: 10))
        XCTAssertEqual(rel.events[2].kind, .button(0, down: true, x: -95, y: -45, clicks: 1))
        XCTAssertEqual(r.events[2].label, "Press Left button at 5,5")
    }

    func testTypingWatch() {
        let engine = Engine()
        engine.load(Document.fresh(), timing: Timing())
        engine.observeKeys(true, pass: true)
        var d = engine.handle(KeyEvent(.down, .code(0), time: 1, chars: "a"))
        XCTAssertTrue(d.pass)
        XCTAssertEqual(d.commands, [.switcher(.keyTyped(code: 0, chars: "a"))])
        d = engine.handle(KeyEvent(.down, .code(36), time: 2))
        XCTAssertFalse(d.pass, "Return ends it and stays out of the app")
        XCTAssertFalse(engine.handle(KeyEvent(.up, .code(36), time: 2.1)).pass)
        engine.observeKeys(true, pass: false)
        XCTAssertFalse(engine.handle(KeyEvent(.down, .code(1), time: 3, chars: "s")).pass)
        XCTAssertFalse(engine.handle(KeyEvent(.up, .code(1), time: 3.1)).pass)
        engine.observeKeys(false)
        XCTAssertTrue(engine.handle(KeyEvent(.down, .code(1), time: 4)).pass)
    }
}
