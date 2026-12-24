import AppKit
import SwiftUI
import HotkeyCore

/// M11: macro steps (flow, variables, text, dialogs, scripts, web, files, apps), conditions read from the Mac, "When…"
/// triggers, URL commands, the local server and OSC, the recorder and player, input blocking, the debugger and the
/// views. Files are only touched inside the scratch folder; everything else is recorded by the gateway.
extension SelfTest {
    static func runM11(_ c: AppController) {
        let model = c.model, host = c.host, runner = c.runner
        let globalID = model.doc.groups.first { $0.isGlobal }!.id
        let before = model.doc.items.map(\.id)
        let savedMacros = model.doc.settings.macros
        let scratch = supportFolder().appendingPathComponent("M11")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        func m(_ a: MacroAction) -> ActionStep { ActionStep(.macro(a)) }
        func item(_ name: String, _ steps: [ActionStep], add: Bool = false, _ opts: (inout ItemOptions) -> Void = { _ in }) -> Item {
            var it = Item(name: name, group: globalID)
            it.actions = steps
            opts(&it.options)
            if add { let x = it; model.change { $0.items.append(x) } }
            return it
        }
        func run(_ steps: [ActionStep], _ opts: (inout ItemOptions) -> Void = { _ in }) { runner.run(item("M11", steps, opts)) }
        func v(_ name: String) -> String? { runner.lookup(name, nil) }
        func set(_ name: String, _ value: String) -> ActionStep { m(.setVariable(VariableChange(name, .set, value))) }
        func lastLog() -> String { model.log.last { $0.kind == .failed }?.text ?? "" }

        begin("M11 variables and flow")
        run([set("Greeting", "Hello"), m(.setVariable(VariableChange("Greeting", .append, ", {var:Who}!"))), set("Who", "x")])
        check(v("Greeting") == "Hello, !", "Set a Variable, then Add Text After with a variable not set yet (H-A5.207)")
        run([set("Count", "2"), m(.setVariable(VariableChange("Count", .increase, "3"))), m(.setVariable(VariableChange("Twice", .calculate, "{var:Count} * 2")))])
        check(v("Count") == "5" && v("Twice") == "10", "Increase and Calculate")
        run([set("Flag", "true"), m(.setVariable(VariableChange("Flag", .toggle))), m(.setVariable(VariableChange("Gone", .set, "1"))), m(.setVariable(VariableChange("Gone", .delete)))])
        check(v("Flag") == "false" && v("Gone") == nil, "Toggle and Delete")
        run([m(.setVariable(VariableChange("bad name", .set, "1")))])
        check(lastLog().contains("can't be a variable name"), "a bad variable name stops the hotkey with a reason")
        run([m(.setVariable(VariableChange("Kept", .set, "yes", keep: true)))])
        check(model.doc.variables["Kept"] == "yes", "a kept variable is saved in the settings file (H-A4.44)")

        run([set("Seen", ""), m(.repeatTimes("3", [m(.setVariable(VariableChange("Seen", .append, "{var:Index}")))]))])
        check(v("Seen") == "123", "Repeat runs its steps with {var:Index} (H-A5.194)")
        run([set("N", "0"), m(.whileLoop(.calculation("{var:N} < 4"), until: false, [m(.setVariable(VariableChange("N", .increase, "1")))]))])
        check(v("N") == "4", "While runs until the condition is false")
        run([set("N", "0"), m(.whileLoop(.variable("N", TextCompare(.is, "2")), until: true, [m(.setVariable(VariableChange("N", .increase, "1")))]))])
        check(v("N") == "2", "Until stops when the condition holds")
        run([set("Out", ""), m(.forEach(.lines("a\nb\nc"), variable: "Line", [
            m(.ifThen(.variable("Line", TextCompare(.is, "b")), then: [m(.loop(.continueLoop))], otherwise: [])),
            m(.setVariable(VariableChange("Out", .append, "{var:Line}"))),
        ]))])
        check(v("Out") == "ac", "For Each over lines, with Next Round skipping one")
        run([set("Out", ""), m(.forEach(.numbers(from: "1", to: "9", step: "1"), variable: "I", [
            m(.ifThen(.calculation("{var:I} > 3"), then: [m(.loop(.breakLoop))], otherwise: [])),
            m(.setVariable(VariableChange("Out", .append, "{var:I}"))),
        ])), set("After", "ran")])
        check(v("Out") == "123" && v("After") == "ran", "Leave the Loop ends only the loop")
        run([m(.ifThen(.clipboard(.isEmpty), then: [set("Branch", "then")], otherwise: [set("Branch", "else")]))])
        System.clipboardText = "something"
        run([m(.ifThen(.clipboard(.isEmpty), then: [set("Branch2", "then")], otherwise: [set("Branch2", "else")]))])
        check(v("Branch2") == "else", "If… Otherwise takes the other branch")
        run([m(.group("g", concurrent: true, [set("G1", "a"), set("G2", "b")])), m(.comment("note")), m(.pause(ms: 200, randomMs: 100))])
        check(v("G1") == "a" && v("G2") == "b", "a group running its steps at once")
        expect("pause 200+100", "Pause with a random extra (H-A5.192)")

        System.resetRecorded()
        run([m(.tryCatch([m(.throwError("boom")), set("NotHere", "x")], catch: [set("Caught", "{var:Error}")])), set("Then", "go on")])
        check(v("Caught") == "boom" && v("NotHere") == nil && v("Then") == "go on", "Try… On Error catches, with {var:Error} (H-A5.204)")
        check(!System.recorded.contains { $0.hasPrefix("notify") }, "no notification for an error caught by Try")
        run([m(.assert(.variable("Then", TextCompare(.is, "go on")), message: "")), set("AssertOK", "1"), m(.assert(.lastStepFailed, message: "it should have failed")), set("NotReached", "1")])
        check(v("AssertOK") == "1" && v("NotReached") == nil && lastLog().contains("it should have failed"), "Make Sure stops with its message when false")
        run([m(.stop(.this)), set("AfterStop", "1")])
        check(v("AfterStop") == nil, "Stop: this hotkey")

        let sub = item("Doubler", [m(.setVariable(VariableChange("R", .calculate, "{var:Value} * 2"))), m(.returnValue("{var:R}")), set("Unreached", "1")], add: true) { $0.parameters = ["Value"] }
        run([m(.call(sub.id, args: ["21"], result: "Answer"))])
        check(v("Answer") == "42", "Run as a Subroutine with a parameter and a returned value (H-A5.68)")
        check(v("Unreached") == nil && v("Value") == nil, "the subroutine's own variables stay in its run")
        run([m(.call(UUID(), args: [], result: "X"))])
        check(lastLog().contains("no longer exists"), "a missing subroutine is an error")

        begin("M11 text, clipboard and the failure settings")
        System.clipboardText = "  hello world  "
        var f = TextFilterAction(); f.ops = [.trim, .uppercase]; f.destination = .variable("Shout")
        run([m(.filter(f))])
        check(v("Shout") == "HELLO WORLD", "Change Text: clipboard → trim, uppercase → variable (H-A5.155)")
        f.source = .variable("Shout"); f.ops = [.replace(find: "WORLD", with: "{var:Who}", regex: false), .lowercase]; f.destination = .clipboard
        run([set("Who", "Mac"), m(.filter(f))])
        check(System.clipboardText == "hello mac", "find and replace with a variable, into the clipboard")
        run([m(.clipboardSlot(save: true, slot: 2)), m(.setClipboard(.text("temp {var:Who}"))), m(.clipboardSlot(save: false, slot: 2))])
        check(System.clipboardText == "hello mac", "save, change and put back the clipboard (H-A5.149)")
        run([m(.clipboardSlot(save: false, slot: 7))])
        check(lastLog().contains("slot 7 is empty"), "an empty slot is an error")
        run([m(.setClipboard(.findPasteboard("needle")))])
        check(System.findText == "needle", "the Find text (⌘E)")

        model.change { $0.settings.macros.failure = .dialog }
        System.testAnswer = 2  // Go On
        System.resetRecorded()
        run([m(.throwError("ask me")), set("WentOn", "1")])
        expect("ask “M11” stopped", "the dialog failure mode asks (H-A11.34)")
        check(v("WentOn") == "1", "Go On carries on with the next step")
        System.testAnswer = 0
        model.change { $0.settings.macros.failure = .notify }
        System.resetRecorded()
        run([m(.throwError("tell me"))])
        expect("notify M11", "the notification failure mode")
        model.change { $0.settings.macros.failure = .log }

        begin("M11 asking and showing")
        MacroPanels.testValues = ["Name": "Ada", "Agree": "true"]
        var p = InputPrompt(); p.fields = [PromptField(.text, label: "Name", variable: "Name"), PromptField(.checkbox, label: "Agree", variable: "Agree")]
        run([m(.ask(p)), set("AfterAsk", "{var:Name}/{var:Agree}/{var:Button}")])
        check(v("AfterAsk") == "Ada/true/OK", "Ask for Input fills its variables and the button (H-A5.189, H-A11.35)")
        System.testAnswer = 1
        run([m(.ask(p)), set("AfterCancel", "1")])
        check(v("AfterCancel") == nil, "the last button (Cancel) stops the hotkey")
        var al = AlertBox(); al.text = "Sure, {var:Name}?"; al.buttons = ["Yes", "No"]
        System.testAnswer = 0
        run([m(.alert(al)), set("Answered", "{var:Button}")])
        expect("message “Sure, Ada?”", "Show a Message with a variable")
        check(v("Answered") == "Yes", "the button chosen")
        var lp = ListPick(); lp.source = "red\ngreen\nblue"
        MacroPanels.testPicked = ["green"]
        run([m(.pickFromList(lp))])
        check(v("Choice") == "green", "Choose from a List")
        MacroPanels.testPicked = nil
        run([m(.highlightArea(CGRect(x: 10, y: 20, width: 30, height: 40), oval: true, seconds: 1))])
        expect("highlight 10,20 30×40 oval", "Highlight an Area")

        // Collect typing: keys come through the engine.
        var tc = TypingCollect(); tc.variable = "Typed1"; tc.passThrough = false
        run([m(.collectTyping(tc)), set("Collected", "[{var:Typed1}]")])
        check(host.engine.observingKeys, "collecting typing watches the keys")
        for ch in ["h", "i", "x"] { t += 0.02; _ = host.handle(KeyEvent(.down, .code(4), time: t, origin: .hardware, chars: ch)); _ = host.handle(KeyEvent(.up, .code(4), time: t, origin: .hardware)) }
        t += 0.02; _ = host.handle(KeyEvent(.down, .code(51), time: t, origin: .hardware))
        t += 0.02; let dRet = host.handle(KeyEvent(.down, .code(36), time: t, origin: .hardware))
        check(!dRet.pass, "Return ends it and is kept from the app")
        check(v("Collected") == "[hi]" && !host.engine.observingKeys, "Collect What's Typed, with Delete (H-A1.52)")
        run([m(.waitUntil(.key, timeoutMs: 0, onTimeout: .stop)), set("AfterKey", "1")])
        t += 0.02; _ = host.handle(KeyEvent(.down, .code(53), time: t, origin: .hardware))
        check(v("AfterKey") == nil, "Wait for Return or Esc: Esc stops (H-A5.199)")

        begin("M11 scripts, web, files and the keychain")
        System.testRunOutput = "  result text \n"
        var st = ScriptStep(.shell, "echo {var:Who}"); st.output = .variable("ScriptOut")
        run([m(.script(st))])
        check(v("ScriptOut") == "result text", "a script's result into a variable (H-A5.64)")
        expect("run /bin/zsh -lc echo Mac", "the variable is filled in before it runs")
        expect("GH_VAR_WHO=Mac", "variables reach the script as GH_VAR_ environment variables (H-A5.58)")
        System.testRunStatus = 3
        run([m(.script(st))])
        check(lastLog().contains("status 3"), "a failing script stops with its status")
        System.testRunStatus = 0
        st.kind = .appleScript; st.output = .largeText
        run([m(.script(st))])
        expect("large result text", "AppleScript, shown in large text")

        MacroIO.testHTTP = (200, "{\"user\":{\"name\":\"Ada\"}}")
        var hr = HTTPRequest(); hr.url = "https://example.com/api?q={var:Who}"; hr.method = .POST; hr.body = "x={var:Who}"
        f = TextFilterAction(); f.source = .variable("Response"); f.ops = [.jsonValue(path: "user.name")]; f.destination = .variable("UserName")
        System.resetRecorded()
        run([m(.http(hr)), m(.filter(f))])
        expect("http POST https://example.com/api?q=Mac x=Mac", "Web Request with variables (H-A5.226)")
        check(v("UserName") == "Ada" && v("Status") == "200", "the answer and a value read from its JSON")
        MacroIO.testHTTP = (500, "oops")
        run([m(.http(hr))])
        check(lastLog().contains("500"), "an error answer stops the hotkey")
        hr.url = "not a url"
        run([m(.http(hr))])
        check(lastLog().contains("isn't a web address"), "a bad address")

        let path = scratch.appendingPathComponent("note.txt").path
        var fa = FileAction(); fa.op = .write; fa.path = path; fa.text = "line {var:Who}\n"
        run([m(.file(fa))])
        check((try? String(contentsOfFile: path, encoding: .utf8)) == "line Mac\n", "File Action: write (H-A5.229)")
        fa.op = .append; fa.text = "more"
        run([m(.file(fa))])
        fa.op = .read; fa.variable = "Contents"
        run([m(.file(fa))])
        check(v("Contents") == "line Mac\nmore", "append and read")
        fa.op = .info; fa.variable = "F"
        run([m(.file(fa))])
        check(v("FName") == "note.txt" && v("FSize") == "13" && v("FKind") == "txt", "size, name and kind into variables")
        fa.op = .duplicate
        run([m(.file(fa))])
        check(FileManager.default.fileExists(atPath: scratch.appendingPathComponent("note 2.txt").path), "duplicate gets a free name")
        fa.op = .rename; fa.target = "renamed.txt"
        run([m(.file(fa))])
        check(FileManager.default.fileExists(atPath: scratch.appendingPathComponent("renamed.txt").path), "rename")
        fa.path = scratch.appendingPathComponent("renamed.txt").path; fa.op = .trash
        System.resetRecorded()
        run([m(.file(fa))])
        expect("trash renamed.txt", "the Bin is only recorded by the self-test")
        fa.path = "~/Desktop"; fa.op = .newFolder
        System.resetRecorded()
        run([m(.file(fa))])
        expect("new folder Desktop", "outside the scratch folder nothing is touched")
        fa.path = scratch.appendingPathComponent("missing.txt").path; fa.op = .read
        run([m(.file(fa))])
        check(lastLog().contains("doesn't exist"), "a missing file")
        let logPath = scratch.appendingPathComponent("log.txt").path
        run([m(.log(path: logPath, text: "ran {var:Who}"))])
        check((try? String(contentsOfFile: logPath, encoding: .utf8))?.contains("  ran Mac\n") == true, "Log a Line with the date and time (H-A5.184)")

        var kc = KeychainAction(); kc.save = true; kc.service = "api"; kc.value = "s3cret"
        run([m(.keychain(kc))])
        kc.save = false; kc.variable = "Pw"
        run([m(.keychain(kc))])
        check(v("Pw") == "s3cret", "Keychain: save and read (H-A5.210)")
        check(!((try? String(contentsOf: model.store.file, encoding: .utf8)) ?? "").contains("s3cret"), "passwords never go in the settings file")
        kc.service = "nothing"
        run([m(.keychain(kc))])
        check(lastLog().contains("No such password"), "a missing password")

        begin("M11 apps and the screen")
        System.testRunOutput = "https://example.com/"
        System.resetRecorded()
        run([m(.browser(BrowserAction(.safari, .getURL(variable: "Page"))))])
        check(v("Page") == "https://example.com/", "Browser: address into a variable (H-A5.223)")
        run([m(.browser(BrowserAction(.chrome, .setField(selector: "#q", value: "{var:Who}"))))])
        expect("execute active tab of front window javascript", "a page step in Chrome")
        check(System.recorded.contains { $0.contains("#q") && $0.contains("Mac") }, "the field and value are in the page script")
        run([m(.browser(BrowserAction(.safari, .closeTabsRight)))])
        expect("i > c", "close the tabs to the right")
        System.testFinderSelection = ["/tmp/a.txt", "/tmp/b.txt"]
        run([m(.finder(.copyPaths))])
        check(System.clipboardText == "/tmp/a.txt\n/tmp/b.txt", "Finder: copy the selected files' paths")
        System.resetRecorded()
        run([m(.image(ImageAction()))])
        expect("sips -Z 1024 /tmp/a.txt", "Change an Image works on the Finder selection")
        run([m(.forEach(.finderSelection, variable: "F", [m(.setVariable(VariableChange("Files", .append, "{var:F};")))]))])
        check(v("Files")?.hasSuffix("/tmp/a.txt;/tmp/b.txt;") == true, "For Each file selected in Finder")
        var msg = MessageAction(); msg.to = "a@example.com"; msg.subject = "Hi {var:Who}"
        System.resetRecorded()
        run([m(.message(msg)), m(.musicLibrary(.rate(stars: 4))), m(.quickTime(.volume(50))), m(.calendarEvent(title: "Call", inMinutes: 5, lengthMinutes: 15))])
        expect("subject:\"Hi Mac\"", "an email in Mail")
        expect("set rating of current track to 80", "rate the song")
        expect("audio volume of front document to 0.5", "QuickTime volume")
        expect("summary:\"Call\"", "a calendar event")
        let pic = scratch.appendingPathComponent("pic.png").path
        FileManager.default.createFile(atPath: pic, contents: Data([0x89]))
        System.resetRecorded()
        run([m(.desktopPicture(pic)), m(.networkLocation("Office")), m(.postNotification(name: "com.example.ping", object: "{var:Who}")), m(.clickMenuExtra("Wi-Fi"))])
        expect("desktop picture pic.png", "Desktop Picture")
        expect("network location Office", "Network Location")
        expect("notification com.example.ping Mac", "Send a System Notification")
        expect("click menu extra “Wi-Fi”", "Click a Menu Bar Item (H-A5.38)")
        System.testUIElements = ["Save": UIElementState(exists: true, enabled: true, checked: false)]
        run([m(.pressUIElement(UIElementTest(.button, "Save"))), set("Pressed", "1"), m(.pressUIElement(UIElementTest(.button, "Nope")))])
        check(v("Pressed") == "1" && lastLog().contains("no “Nope”"), "Press a Button in a Window, and a missing one (H-A5.167)")
        System.testOCRText = "Invoice 42"
        System.testPixel = "#FF0000"
        run([m(.ocr(.screen(nil), variable: "Seen")), m(.pixelColor(PixelTest(), variable: "Col"))])
        check(v("Seen") == "Invoice 42" && v("Col") == "#FF0000", "Read Text on Screen and Colour at a Point (H-A5.232, H-A5.233)")

        begin("M11 conditions read from the Mac")
        let w = MacWorld(runner, nil)
        System.testVolumes = ["Backup"]; System.testKeysDown = [49]; System.testMouseDown = [1]; System.testHeld = Mods.leftShift
        check(MacroConditions.check(.volumeMounted("backup"), w), "a disk is connected")
        check(MacroConditions.check(.keyDown(.code(49)), w) && !MacroConditions.check(.keyDown(.code(0)), w), "a key is held")
        check(MacroConditions.check(.mouseButton(1), w), "a mouse button is held")
        check(MacroConditions.check(.modifiers(Mods.bits(.shift, .either)), w), "modifiers are held")
        check(MacroConditions.check(.uiElement(UIElementTest(.button, "Save", .enabled)), w) && MacroConditions.check(.uiElement(UIElementTest(.button, "X", .missing)), w), "a button exists and is enabled")
        check(MacroConditions.check(.pixel(PixelTest(point: nil, colour: "#FE0101", tolerance: 5)), w), "a colour within the tolerance")
        check(MacroConditions.check(.screenText(TextMatch(.contains, "Invoice"), area: nil), w), "text on screen")
        check(MacroConditions.check(.file(logPath, .isFile), w) && MacroConditions.check(.file(scratch.path, .isFolder), w), "a file and a folder")
        System.testRunStatus = 0; System.testRunOutput = "yes"
        check(MacroConditions.check(.script(.shell, "true"), w), "a script says yes")
        System.testRunOutput = "false"
        check(!MacroConditions.check(.script(.shell, "true"), w), "a script printing false says no")
        model.testFrontApp = "com.apple.TextEdit"
        check(MacroConditions.check(.text("{frontapp}", TextCompare(.is, "com.apple.TextEdit")), w), "{frontapp} in a condition")
        System.testVolumes = []; System.testKeysDown = []; System.testMouseDown = []; System.testHeld = []; System.testRunOutput = ""
        model.testFrontApp = nil

        begin("M11 waiting, one at a time, debounce")
        System.testClipboardCount = 1
        run([m(.waitUntil(.clipboardChanged, timeoutMs: 1000, onTimeout: .goOn)), set("Waited", "1")])
        check(v("Waited") == "1", "Wait Until with Go On after the time limit (H-A5.198)")
        run([m(.waitUntil(.fileExists(logPath), timeoutMs: 1000, onTimeout: .stop)), set("FileWait", "1")])
        check(v("FileWait") == "1", "Wait for a file that exists goes on at once")
        System.testRunningBundles = []
        run([m(.waitUntil(.appLaunched(AppRef(bundleID: "com.example.none", name: "None")), timeoutMs: 500, onTimeout: .stop)), set("NoApp", "1")])
        check(v("NoApp") == nil && lastLog().contains("gave up"), "timing out stops the hotkey")
        run([m(.semaphore("door", lock: true, timeoutMs: 0)), set("InDoor", "1"), m(.semaphore("door", lock: false, timeoutMs: 0))])
        check(v("InDoor") == "1" && runner.macros.semaphores["door"] == nil, "One at a Time: in and out (H-A5.205)")
        run([m(.semaphore("held", lock: true, timeoutMs: 0)), set("HeldIn", "1")])
        check(runner.macros.semaphores["held"] == nil, "a turn ends when its hotkey finishes")
        run([m(.debounce(ms: 300)), set("Debounced", "1")])
        check(v("Debounced") == "1", "Debounce goes on when not set off again")

        begin("M11 hotkey input and step options")
        System.clipboardText = "from clipboard"
        run([set("Got", "{input}")]) { $0.input = .clipboard }
        check(v("Got") == "from clipboard", "{input} from the clipboard (H-A1.51)")
        run([set("Got2", "{var:Input}")]) { $0.input = .text; $0.inputText = "fixed {var:Who}" }
        check(v("Got2") == "fixed Mac", "{input} from a text")
        System.testSelection = "picked"
        run([set("Got3", "{input}|{selection}")]) { $0.input = .selection }
        check(v("Got3") == "picked|picked", "{input} from the selected text")
        runner.run(item("M11", [set("Trig", "{var:TriggerValue}|{var:HotkeyName}")]), value: "passed", vars: ["TriggerValue": "passed"])
        check(v("Trig") == "passed|M11", "a passed value and the hotkey's name")
        run([set("A", "1"), set("B", "2")]) { $0.stepDelayMs = 50; $0.concurrentSteps = true }
        check(v("A") == "1" && v("B") == "2", "steps all at once")

        begin("M11 the debugger")
        model.change { $0.settings.macros.stepMode = true }
        run([set("Dbg1", "a"), set("Dbg2", "b")])
        check(MacroMonitor.shared.entries.first { $0.name == "M11" }?.waiting == true && v("Dbg1") == nil, "step mode holds the first step (H-A5.206)")
        let entry = MacroMonitor.shared.entries.first { $0.name == "M11" }!
        model.change { $0.settings.macros.stepMode = false }
        MacroMonitor.shared.step(entry.id)
        check(v("Dbg1") == "a" && v("Dbg2") == "b", "Step lets it go on")
        model.change { $0.settings.macros.stepMode = true }
        run([set("Dbg3", "c")])
        let e2 = MacroMonitor.shared.entries.first { $0.name == "M11" }!
        MacroMonitor.shared.stop(e2.id)
        check(v("Dbg3") == nil && MacroMonitor.shared.entries.isEmpty, "Stop ends a held run")
        model.change { $0.settings.macros.stepMode = false }

        begin("M11 blocking input")
        run([m(.blockInput(.on)), set("Blocked", host.swallowAll ? "y" : "n")])
        expect("input blocked", "Block Keyboard and Mouse (H-A5.200)")
        expect("input unblocked", "always released when the hotkey ends")
        check(!host.swallowAll && !host.swallowMouse, "keys and clicks reach the Mac again")

        begin("M11 When… triggers")
        var namedItem = item("On go", [set("NamedRan", "{var:TriggerValue}")], add: true)
        var trig = WhenTrigger(.namedTrigger); trig.match = TextMatch(.is, "go")
        namedItem.triggers = [Trigger(.when(trig))]
        let namedCopy = namedItem
        model.updateItem(namedItem.id) { $0.triggers = namedCopy.triggers }
        System.resetRecorded()
        run([set("Input", "payload"), m(.fireTrigger("go"))])
        expect("when namedTrigger → On go", "Fire a Named Trigger runs hotkeys with that trigger (H-A4.103)")
        c.handleURL(URL(string: "grabwell-hotkeys://trigger?name=go&value=from%20url")!)
        check(v("NamedRan") == "from url", "grabwell-hotkeys://trigger with a value")
        c.handleURL(URL(string: "grabwell-hotkeys://trigger?name=other")!)
        check(v("NamedRan") == "from url", "another name doesn't fire it")
        c.handleURL(URL(string: "grabwell-hotkeys://set?name=FromURL&value=42")!)
        check(v("FromURL") == "42", "grabwell-hotkeys://set")
        c.handleURL(URL(string: "grabwell-hotkeys://run?name=On%20go&value=direct")!)
        check(v("NamedRan") == "direct", "grabwell-hotkeys://run with a value")

        let watchItem = item("Var watch", [set("VarSeen", "{var:VariableValue}")], add: true)
        var vt = WhenTrigger(.variableChanged); vt.match = TextMatch(.is, "Mood")
        model.updateItem(watchItem.id) { $0.triggers = [Trigger(.when(vt))] }
        run([set("Mood", "happy")])
        check(v("VarSeen") == "happy", "A variable changes (H-A4.79)")
        let appItem = item("On TextEdit", [set("AppSeen", "{var:AppName}")], add: true)
        var at = WhenTrigger(.appLaunched); at.apps = [AppRef(bundleID: "com.apple.TextEdit", name: "TextEdit")]
        model.updateItem(appItem.id) { $0.triggers = [Trigger(.when(at))] }
        c.fireWhen(WhenEvent(.appLaunched, bundleID: "com.apple.Safari", appName: "Safari", values: ["AppName": "Safari"]))
        check(v("AppSeen") == nil, "another app doesn't fire it")
        c.fireWhen(WhenEvent(.appLaunched, bundleID: "com.apple.TextEdit", appName: "TextEdit", values: ["AppName": "TextEdit"]))
        check(v("AppSeen") == "TextEdit", "An app opens, with its name (H-A1.78, H-A4.57)")
        let batItem = item("Low battery", [set("Bat", "{var:BatteryPercent}")], add: true)
        model.updateItem(batItem.id) { $0.triggers = [Trigger(.when(WhenTrigger(.batteryBelow)))] }
        c.fireWhen(WhenEvent(.batteryBelow, number: 25, previous: 26, values: ["BatteryPercent": "25"]))
        check(v("Bat") == nil, "above the level: nothing")
        c.fireWhen(WhenEvent(.batteryBelow, number: 19, previous: 20, values: ["BatteryPercent": "19"]))
        check(v("Bat") == "19", "the battery drops below 20 % (H-A4.64)")
        model.updateItem(batItem.id) { $0.enabled = false }
        c.fireWhen(WhenEvent(.batteryBelow, number: 18, previous: 20, values: ["BatteryPercent": "18"]))
        check(v("Bat") == "19", "a switched-off hotkey doesn't fire")
        model.change { $0.settings.hotkeysEnabled = false }
        c.fireWhen(WhenEvent(.namedTrigger, text: "go", values: ["TriggerValue": "off"]))
        check(v("NamedRan") == "direct", "nothing fires while hotkeys are off")
        model.change { $0.settings.hotkeysEnabled = true }
        check(WhenWatcher.applyRules([ClipboardRule(name: "clean")], text: "https://x.com/a?utm_source=y&id=2", app: "") == "https://x.com/a?id=2", "a clipboard rule removes tracking (H-A4.77)")
        var rule = ClipboardRule(name: "only Safari"); rule.apps = ["com.apple.Safari"]; rule.ops = [.uppercase]
        check(WhenWatcher.applyRules([rule], text: "a", app: "com.apple.TextEdit") == "a" && WhenWatcher.applyRules([rule], text: "a", app: "com.apple.Safari") == "A", "a rule for one app only")

        begin("M11 local server and OSC")
        let hookItem = item("Hook", [set("HookBody", "{var:WebhookBody}|{var:Query_x}")], add: true)
        var ht = WhenTrigger(.webhook); ht.match = TextMatch(.is, "deploy")
        model.updateItem(hookItem.id) { $0.triggers = [Trigger(.when(ht))] }
        model.change { $0.settings.macros.server.secret = "" }
        check(c.server.respond(ServerRequest(method: "GET", path: "/status")).0 == 403, "with no secret everything is refused (H-A11.56)")
        model.change { $0.settings.macros.server.secret = "k1" }
        check(c.server.respond(ServerRequest(method: "GET", path: "/status", query: ["key": "wrong"])).0 == 403, "a wrong key is refused")
        check(c.server.respond(ServerRequest(method: "GET", path: "/status", headers: ["x-key": "k1"])).1.contains("\"hotkeysEnabled\":true"), "/status with the key in a header")
        check(c.server.respond(ServerRequest(method: "GET", path: "/set", query: ["key": "k1", "name": "Remote", "value": "7"])).0 == 200 && v("Remote") == "7", "/set")
        check(c.server.respond(ServerRequest(method: "GET", path: "/get", query: ["key": "k1", "name": "Remote"])).1 == "7", "/get")
        check(c.server.respond(ServerRequest(method: "GET", path: "/run", query: ["key": "k1", "name": "On go", "value": "srv"])).0 == 202 && v("NamedRan") == "srv", "/run with a value")
        check(c.server.respond(ServerRequest(method: "GET", path: "/run", query: ["key": "k1", "name": "Nobody"])).0 == 404, "/run of a missing hotkey")
        _ = c.server.respond(ServerRequest(method: "POST", path: "/hook/deploy", query: ["key": "k1", "x": "1"], body: "done"))
        check(v("HookBody") == "done|1", "/hook/… fires A web request arrives, with the body and query (H-A4.86)")
        let oscItem = item("Cue", [set("Cue", "{var:OSCAddress} {var:OSC1}")], add: true)
        var ot = WhenTrigger(.oscMessage); ot.match = TextMatch(.is, "/cue/1")
        model.updateItem(oscItem.id) { $0.triggers = [Trigger(.when(ot))] }
        c.server.handleOSC(OSCMessage.parse(OSCMessage("/cue/1", ["go"]).encoded())!)
        check(v("Cue") == "/cue/1 go", "an OSC message fires its hotkey")

        begin("M11 recorder and player")
        let rec = Recorder.shared
        let itemsBefore = model.doc.items.count
        rec.start(c, quick: false)
        expect("recording started", "Record a Macro starts (H-A8.1)")
        check(host.keyWatchers["recorder"] != nil && host.mouseSink != nil, "it watches keys and the mouse")
        rec.feedKey(KeyEvent(.down, .code(4), time: t + 0.1, origin: .hardware, chars: "h"))
        rec.feedKey(KeyEvent(.up, .code(4), time: t + 0.15, origin: .hardware))
        rec.feedKey(KeyEvent(.down, .code(34), time: t + 0.2, origin: .hardware, chars: "i"))
        rec.feedKey(KeyEvent(.up, .code(34), time: t + 0.25, origin: .hardware))
        let rs = model.doc.settings.macros.recorder
        rec.feedMouse(.leftMouseDown, at: CGPoint(x: 50, y: 60), button: 0, time: ProcessInfo.processInfo.systemUptime, settings: rs)
        rec.feedMouse(.leftMouseUp, at: CGPoint(x: 50, y: 60), button: 0, time: ProcessInfo.processInfo.systemUptime + 0.05, settings: rs)
        rec.stop(save: true)
        check(!rec.state.recording && host.keyWatchers["recorder"] == nil && host.mouseSink == nil, "stopping lets go of keys and mouse")
        check(model.doc.items.count == itemsBefore + 1, "the recording becomes a new hotkey")
        let recorded: Recording? = model.doc.items.last.flatMap { it in if case .macro(.play(let r)) = it.actions.first?.action { return r }; return nil }
        check(recorded?.events.contains { if case .text("hi") = $0.kind { return true }; return false } == true, "typing becomes one Type step")
        check(recorded?.events.contains { if case .button(0, true, 50, 60, 1) = $0.kind { return true }; return false } == true, "the click is kept")
        System.resetRecorded()
        if var r = recorded {
            r.loops = 2
            run([m(.play(r))])
            check(System.recorded.filter { $0 == "type hi" }.count == 2, "Play a Recording, twice (H-A8.14)")
            expect("mouse ↓Left 50,60", "the click is played")
        }
        rec.toggleQuick(c)
        rec.feedKey(KeyEvent(.down, .code(0), time: t + 1, origin: .hardware, chars: "a"))
        rec.feedKey(KeyEvent(.up, .code(0), time: t + 1.05, origin: .hardware))
        rec.toggleQuick(c)
        check(model.doc.settings.macros.quick.events.count == 1, "the quick recording is saved (H-A5.211, H-A8.12)")
        System.resetRecorded()
        run([m(.quickMacro(.play))])
        expect("type a", "Play the quick recording")
        model.change { $0.settings.macros.quick.events = [] }
        run([m(.quickMacro(.play))])
        check(lastLog().contains("Nothing has been recorded"), "nothing recorded yet")
        rec.start(c, quick: false); rec.stop(save: false)
        expect("recording cancelled", "Cancel keeps nothing")
        let data = try? JSONEncoder().encode(recorded ?? Recording())
        let file = scratch.appendingPathComponent("r.ghmacro")
        try? data?.write(to: file)
        check(Recorder.load(file)?.events.count == recorded?.events.count, "a recording file reads back (H-A8.21)")
        let countBefore = model.doc.items.count
        c.handleURL(file)
        check(model.doc.items.count == countBefore + 1 && model.doc.items.last?.name == recorded?.name, "opening a .ghmacro file adds a hotkey that plays it")
        c.handleURL(scratch.appendingPathComponent("x.txt"))
        check(lastLog().contains("isn't a Grabwell Hotkeys recording"), "another file is refused")
        c.pendingServiceText = nil
        let svcItem = item("Svc", [set("SvcGot", "{input}")], add: true)
        c.serviceText("/tmp/a.txt\n/tmp/b.txt")
        RunByName.run(.item(svcItem.id), text: "", edit: false, c: c)
        check(v("SvcGot") == "/tmp/a.txt\n/tmp/b.txt" && c.pendingServiceText == nil, "Services: the selection goes to the hotkey picked in Run by Name (H-A4.84, H-A4.95)")

        begin("M11 group menu-bar items")
        let gid = model.doc.groups.first { !$0.isGlobal }?.id ?? globalID
        model.updateGroup(gid) { $0.menuBar.enabled = true; $0.menuBar.title = "Mood: {var:Mood}" }
        expect("group menu", "a group shows its menu-bar item (H-A9.63)")
        check(c.groupMenus.shown[gid] == "Mood: happy", "its title shows a variable")
        run([set("Mood", "calm")])
        check(c.groupMenus.shown[gid] == "Mood: calm", "the title follows the variable")
        model.updateGroup(gid) { $0.menuBar.enabled = false }
        check(c.groupMenus.shown[gid] == nil, "switched off, it goes away")

        begin("M11 catalogue and views")
        let macroEntries = ActionCatalog.all.compactMap { e -> (String, MacroAction)? in if case .macro(let a) = e.blank { return (e.name, a) }; return nil }
        check(macroEntries.count >= 50, "the macro steps are in the action picker")
        check(macroEntries.allSatisfy { MacroTitles.catalogName($0.1) == $0.0 }, "every macro step has its picker name")
        let views: [(String, AnyView)] = [
            ("Macro step fields", AnyView(Form { ForEach(Array(macroEntries.enumerated()), id: \.offset) { _, e in MacroActionFields(model: model, action: e.1) { _ in } } })),
            ("Conditions", AnyView(Form { ForEach(Array(MacroConditionFields.blanks.enumerated()), id: \.offset) { _, b in MacroConditionFields(model: model, condition: b.1) { _ in } } })),
            ("When fields", AnyView(Form { ForEach(WhenKind.allCases, id: \.self) { k in WhenTriggerFields(trigger: WhenTrigger(k)) { _ in } } })),
            ("Automation settings", AnyView(AutomationSettingsTab(model: model, controller: c))),
            ("Macros window", AnyView(MacrosView(model: model, controller: c))),
            ("Recorder panel", AnyView(RecorderPanel(state: rec.state, stop: {}, cancel: {}))),
        ]
        for (name, view) in views {
            let h = NSHostingView(rootView: view.frame(width: 700, height: 600))
            h.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
            h.layoutSubtreeIfNeeded()
            check(h.fittingSize.width > 0, "\(name) lays out")
        }
        c.windows.showMacros()
        expect("window macros", "the Macros window opens")

        // Clean up for the later sections.
        model.change { d in
            d.items.removeAll { !before.contains($0.id) }
            d.settings.macros = savedMacros
            d.variables = [:]
        }
        runner.macros.session = [:]
        System.testClipboard = nil; System.testSelection = nil; System.testFindText = nil
        System.testOCRText = nil; System.testPixel = nil; System.testUIElements = [:]; System.testFinderSelection = []
        System.testRunOutput = ""; System.testRunStatus = 0; System.testAnswer = 0
        MacroPanels.testValues = [:]
        try? FileManager.default.removeItem(at: scratch)
    }
}
