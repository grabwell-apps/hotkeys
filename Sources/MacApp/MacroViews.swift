import AppKit
import HotkeyCore
import SwiftUI

/// Names in the action picker for each macro step (M11).
enum MacroTitles {
    static func catalogName(_ m: MacroAction) -> String {
        switch m {
        case .ifThen: return "If… Then… Otherwise"
        case .repeatTimes: return "Repeat"
        case .whileLoop: return "While or Until"
        case .forEach: return "For Each"
        case .loop: return "Leave or Continue the Loop"
        case .group: return "Group of Steps"
        case .comment: return "Comment"
        case .pause: return "Pause"
        case .waitUntil: return "Wait Until"
        case .stop: return "Stop Running Hotkeys"
        case .call: return "Run as a Subroutine"
        case .returnValue: return "Return a Value"
        case .tryCatch: return "Try… On Error"
        case .throwError: return "Stop with an Error"
        case .assert: return "Make Sure"
        case .semaphore: return "One at a Time"
        case .debounce: return "Debounce"
        case .fireTrigger: return "Fire a Named Trigger"
        case .setVariable: return "Set a Variable"
        case .filter: return "Change Text"
        case .script: return "Run a Script with Its Result"
        case .setClipboard: return "Set the Clipboard To"
        case .clipboardSlot: return "Save or Restore the Clipboard"
        case .ocr: return "Read Text on Screen"
        case .pixelColor: return "Colour at a Point"
        case .ask: return "Ask for Input"
        case .alert: return "Show a Message"
        case .pickFromList: return "Choose from a List"
        case .collectTyping: return "Collect What's Typed"
        case .highlightArea: return "Highlight an Area"
        case .http: return "Web Request"
        case .file: return "File Action"
        case .log: return "Log a Line to a File"
        case .browser: return "Browser"
        case .keychain: return "Keychain Password"
        case .message: return "Send an Email or Message"
        case .finder: return "Finder Helper"
        case .image: return "Change an Image"
        case .musicLibrary: return "Music Library"
        case .quickTime: return "QuickTime Player"
        case .calendarEvent: return "Calendar Event"
        case .desktopPicture: return "Desktop Picture"
        case .networkLocation: return "Network Location"
        case .pressUIElement: return "Press a Button in a Window"
        case .clickMenuExtra: return "Click a Menu Bar Item"
        case .postNotification: return "Send a System Notification"
        case .record: return "Record a Macro"
        case .play: return "Play a Recording"
        case .quickMacro: return "Quick Recording"
        case .blockInput: return "Block Keyboard and Mouse"
        }
    }
}

/// The controller for views that need it outside the main window's tree.
@MainActor var appController: AppController? { (NSApp.delegate as? AppDelegate)?.controller }

// MARK: - Nested steps

/// A list of steps inside If, Repeat, Group and the others: add, remove, reorder, switch off (H-A5.8).
struct StepList: View {
    let model: AppModel
    let title: String
    let steps: [ActionStep]
    let set: ([ActionStep]) -> Void
    @State private var picking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(Array(steps.enumerated()), id: \.element.id) { i, s in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        let (t, icon) = ActionTitles.title(s.action)
                        Label(t, systemImage: icon).font(.callout.weight(.medium)).foregroundStyle(s.enabled ? .primary : .secondary)
                        Spacer()
                        Toggle("", isOn: Binding(get: { s.enabled }, set: { v in var n = steps; n[i].enabled = v; set(n) })).labelsHidden().toggleStyle(.checkbox)
                        Button { var n = steps; n.swapAt(i, i - 1); set(n) } label: { Image(systemName: "chevron.up") }.disabled(i == 0)
                        Button { var n = steps; n.swapAt(i, i + 1); set(n) } label: { Image(systemName: "chevron.down") }.disabled(i == steps.count - 1)
                        Button { var n = steps; n.remove(at: i); set(n) } label: { Image(systemName: "minus.circle") }
                    }
                    .buttonStyle(.borderless)
                    ActionFields(model: model, action: s.action) { a in var n = steps; n[i].action = a; set(n) }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.04)))
            }
            Button(L("Add Step…")) { picking = true }
                .popover(isPresented: $picking, arrowEdge: .bottom) {
                    ActionPicker(model: model) { a in picking = false; set(steps + [ActionStep(a)]) }
                }
        }
        .padding(.leading, 12)
        .overlay(alignment: .leading) { Rectangle().fill(Color.accentColor.opacity(0.4)).frame(width: 2) }
    }
}

// MARK: - Conditions

/// One macro condition, with All/Any/Not nesting (H-A5.197).
struct MacroConditionFields: View {
    let model: AppModel
    let condition: MacroCondition
    var depth = 0
    let set: (MacroCondition) -> Void

    static let blanks: [(String, MacroCondition)] = [
        ("A variable", .variable("Result", TextCompare(.is, ""))),
        ("Some text", .text("{clipboard}", TextCompare(.contains, ""))),
        ("A calculation", .calculation("{var:Count} > 3")),
        ("The clipboard", .clipboard(.hasText)),
        ("A file or folder", .file("~/Desktop", .exists)),
        ("A disk is connected", .volumeMounted("")),
        ("A key is held", .keyDown(.code(KeyCodes.space))),
        ("Modifiers are held", .modifiers(Mods.bits(.shift, .either))),
        ("A mouse button is held", .mouseButton(0)),
        ("A hotkey is running", .itemRunning(UUID())),
        ("The last step failed", .lastStepFailed),
        ("A button or menu item", .uiElement(UIElementTest())),
        ("A colour on screen", .pixel(PixelTest())),
        ("Text on screen", .screenText(TextMatch(.contains, ""), area: nil)),
        ("A script says yes", .script(.shell, "test -e ~/Desktop")),
        ("The case of what was typed", .typedCase(.title)),
        ("All of these", .all([])),
        ("Any of these", .any([])),
        ("Not", .not(.lastStepFailed)),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Menu(L(condition.label)) {
                    ForEach(Self.blanks, id: \.0) { b in Button(L(b.0)) { set(b.1) } }
                }
                .fixedSize()
                Spacer()
            }
            fields
        }
    }

    private func compare(_ c: TextCompare, _ make: @escaping (TextCompare) -> MacroCondition) -> some View {
        HStack {
            Picker("", selection: Binding(get: { c.test }, set: { v in var n = c; n.test = v; set(make(n)) })) {
                ForEach(CompareTest.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }.labelsHidden().fixedSize()
            if c.test.needsValue { TextField("", text: Binding(get: { c.value }, set: { v in var n = c; n.value = v; set(make(n)) })).textFieldStyle(.roundedBorder) }
        }
    }

    @ViewBuilder private var fields: some View {
        switch condition {
        case .all(let l), .any(let l):
            let isAll: Bool = { if case .all = condition { return true }; return false }()
            let make: ([MacroCondition]) -> MacroCondition = { isAll ? .all($0) : .any($0) }
            VStack(alignment: .leading) {
                ForEach(Array(l.enumerated()), id: \.offset) { i, c in
                    HStack(alignment: .top) {
                        MacroConditionFields(model: model, condition: c, depth: depth + 1) { n in var x = l; x[i] = n; set(make(x)) }
                        Button { var x = l; x.remove(at: i); set(make(x)) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                    }
                }
                if depth < 3 {
                    Menu(L("Add Condition")) { ForEach(Self.blanks, id: \.0) { b in Button(L(b.0)) { set(make(l + [b.1])) } } }.fixedSize()
                }
            }
            .padding(.leading, 12)
        case .not(let c):
            MacroConditionFields(model: model, condition: c, depth: depth + 1) { set(.not($0)) }.padding(.leading, 12)
        case .variable(let n, let c):
            HStack {
                TextField(L("Variable"), text: Binding(get: { n }, set: { set(.variable($0, c)) })).frame(width: 120).textFieldStyle(.roundedBorder)
                compare(c) { .variable(n, $0) }
            }
        case .text(let t, let c):
            TextField(L("Text, with {var:Name} and tokens"), text: Binding(get: { t }, set: { set(.text($0, c)) })).textFieldStyle(.roundedBorder)
            compare(c) { .text(t, $0) }
        case .calculation(let s):
            TextField(L("e.g. {var:Count} >= 3 and {var:Count} < 10"), text: Binding(get: { s }, set: { set(.calculation($0)) })).textFieldStyle(.roundedBorder)
        case .clipboard(let t):
            Picker("", selection: Binding(get: { Self.clipName(t) }, set: { v in set(.clipboard(Self.clip(v, t))) })) {
                ForEach(["hasText", "hasImage", "hasFiles", "isEmpty", "text"], id: \.self) { Text(L(Self.clip($0, t).label)).tag($0) }
            }.labelsHidden().fixedSize()
            if case .text(let c) = t { compare(c) { .clipboard(.text($0)) } }
        case .file(let p, let t):
            HStack {
                PathField(path: p, folders: true) { set(.file($0, t)) }
                Picker("", selection: Binding(get: { t }, set: { set(.file(p, $0)) })) { ForEach(FileTest.allCases, id: \.self) { Text(L($0.label)).tag($0) } }.labelsHidden().fixedSize()
            }
        case .volumeMounted(let v):
            TextField(L("Disk name"), text: Binding(get: { v }, set: { set(.volumeMounted($0)) })).textFieldStyle(.roundedBorder)
        case .keyDown(let k):
            KeyIDField(label: L("Key"), key: k) { set(.keyDown($0)) }
        case .modifiers(let m):
            ModsToggles(label: L("Held"), mods: m) { set(.modifiers($0)) }
        case .mouseButton(let b):
            Stepper(String(format: L("Button %d"), b + 1), value: Binding(get: { b }, set: { set(.mouseButton(max(0, min($0, 31)))) }), in: 0...31)
        case .itemRunning(let id):
            ItemChooser(model: model, id: id) { set(.itemRunning($0)) }
        case .lastStepFailed, .typedCase:
            if case .typedCase(let tc) = condition {
                Picker("", selection: Binding(get: { tc }, set: { set(.typedCase($0)) })) { ForEach(TypedCase.allCases, id: \.self) { Text(L($0.label)).tag($0) } }.labelsHidden().fixedSize()
                Hint(L("For snippets and typed triggers: how the abbreviation was typed."))
            }
        case .uiElement(let u):
            UIElementFields(test: u, showState: true) { set(.uiElement($0)) }
        case .pixel(let p):
            PixelFields(test: p) { set(.pixel($0)) }
        case .screenText(let m, let area):
            TextMatchFields(match: m) { set(.screenText($0, area: area)) }
            AreaField(area: area) { set(.screenText(m, area: $0)) }
            Hint(L("Reads the screen with text recognition on this Mac. Needs Screen Recording."))
        case .script(let k, let s):
            Picker("", selection: Binding(get: { k }, set: { set(.script($0, s)) })) { ForEach(ScriptKind.allCases, id: \.self) { Text(L($0.label)).tag($0) } }.labelsHidden().fixedSize()
            TextEditor(text: Binding(get: { s }, set: { set(.script(k, $0)) })).font(.callout.monospaced()).frame(minHeight: 40, maxHeight: 90)
            Hint(L("Yes when the script ends without an error and doesn't print false, no or 0. At most 2 seconds."))
        case .context(let c):
            if let ctl = appController {
                ConditionItemRow(model: model, controller: ctl, item: c, depth: 1) { set(.context($0)) }
            } else { Text(c.kindLabel) }
        }
    }

    static func clipName(_ t: ClipboardTest) -> String {
        switch t { case .hasText: return "hasText"; case .hasImage: return "hasImage"; case .hasFiles: return "hasFiles"; case .isEmpty: return "isEmpty"; case .text: return "text" }
    }
    static func clip(_ n: String, _ old: ClipboardTest) -> ClipboardTest {
        switch n {
        case "hasImage": return .hasImage
        case "hasFiles": return .hasFiles
        case "isEmpty": return .isEmpty
        case "text": if case .text = old { return old }; return .text(TextCompare(.contains, ""))
        default: return .hasText
        }
    }
}

// MARK: - Small fields

struct ItemChooser: View {
    let model: AppModel
    let id: UUID
    let set: (UUID) -> Void
    var body: some View {
        Picker(L("Hotkey"), selection: Binding(get: { id }, set: set)) {
            if model.item(id) == nil { Text(L("Choose…")).tag(id) }
            ForEach(model.doc.items) { it in Text(it.name).tag(it.id) }
        }
    }
}

struct UIElementFields: View {
    let test: UIElementTest
    var showState = false
    let set: (UIElementTest) -> Void
    var body: some View {
        HStack {
            Picker("", selection: Binding(get: { test.kind }, set: { v in var t = test; t.kind = v; set(t) })) {
                ForEach(UIElementTest.Kind.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }.labelsHidden().fixedSize()
            TextField(L("Its title, as shown"), text: Binding(get: { test.title }, set: { v in var t = test; t.title = v; set(t) })).textFieldStyle(.roundedBorder)
            if showState {
                Picker("", selection: Binding(get: { test.state }, set: { v in var t = test; t.state = v; set(t) })) {
                    ForEach(UIElementTest.State.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }.labelsHidden().fixedSize()
            }
        }
        Hint(L("Looks in the front app's window, then its menus. Needs Accessibility."))
    }
}

struct PixelFields: View {
    let test: PixelTest
    let set: (PixelTest) -> Void
    var body: some View {
        HStack {
            Toggle(L("Under the pointer"), isOn: Binding(get: { test.point == nil }, set: { v in var t = test; t.point = v ? nil : CGPoint(x: 100, y: 100); set(t) }))
            if let p = test.point {
                TextField("x", value: Binding(get: { Int(p.x) }, set: { v in var t = test; t.point = CGPoint(x: CGFloat(v), y: p.y); set(t) }), format: .number).frame(width: 60)
                TextField("y", value: Binding(get: { Int(p.y) }, set: { v in var t = test; t.point = CGPoint(x: p.x, y: CGFloat(v)); set(t) }), format: .number).frame(width: 60)
            }
        }
        .textFieldStyle(.roundedBorder)
        HStack {
            TextField("#RRGGBB", text: Binding(get: { test.colour }, set: { v in var t = test; t.colour = v; set(t) })).frame(width: 90).textFieldStyle(.roundedBorder)
            Stepper(String(format: L("Tolerance %d"), test.tolerance), value: Binding(get: { test.tolerance }, set: { v in var t = test; t.tolerance = max(0, min(v, 255)); set(t) }), in: 0...255, step: 5)
            if let hex = System.selfTest ? nil : Optional(test.colour), let c = PixelTest.rgb(hex) {
                RoundedRectangle(cornerRadius: 3).fill(Color(red: Double(c.0) / 255, green: Double(c.1) / 255, blue: Double(c.2) / 255)).frame(width: 18, height: 18)
            }
        }
    }
}

struct AreaField: View {
    let area: CGRect?
    let set: (CGRect?) -> Void
    var body: some View {
        HStack {
            Toggle(L("The whole main screen"), isOn: Binding(get: { area == nil }, set: { v in set(v ? nil : CGRect(x: 0, y: 0, width: 400, height: 300)) }))
            if let r = area {
                ForEach(0..<4, id: \.self) { i in
                    TextField(["x", "y", "w", "h"][i], value: Binding(get: { Int([r.minX, r.minY, r.width, r.height][i]) }, set: { v in
                        var a = [r.minX, r.minY, r.width, r.height]; a[i] = CGFloat(v); set(CGRect(x: a[0], y: a[1], width: max(1, a[2]), height: max(1, a[3])))
                    }), format: .number).frame(width: 52)
                }
            }
        }
        .textFieldStyle(.roundedBorder)
    }
}

// MARK: - Fields per macro step

struct MacroActionFields: View {
    let model: AppModel
    let action: MacroAction
    let set: (MacroAction) -> Void

    private func field(_ label: String, _ v: String, _ make: @escaping (String) -> MacroAction) -> some View {
        TextField(label, text: Binding(get: { v }, set: { set(make($0)) })).textFieldStyle(.roundedBorder)
    }
    private func number(_ label: String, _ v: Int, _ range: ClosedRange<Int>, _ make: @escaping (Int) -> MacroAction) -> some View {
        HStack {
            Text(label).font(.caption)
            TextField("", value: Binding(get: { v }, set: { set(make(max(range.lowerBound, min($0, range.upperBound)))) }), format: .number).frame(width: 80).textFieldStyle(.roundedBorder)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) { fields }
    }

    @ViewBuilder private var fields: some View {
        switch action {
        case .ifThen(let c, let a, let b):
            MacroConditionFields(model: model, condition: c) { set(.ifThen($0, then: a, otherwise: b)) }
            StepList(model: model, title: L("Then"), steps: a) { set(.ifThen(c, then: $0, otherwise: b)) }
            StepList(model: model, title: L("Otherwise"), steps: b) { set(.ifThen(c, then: a, otherwise: $0)) }
        case .repeatTimes(let n, let body):
            field(L("How many times (a number, {var:Name} or a calculation)"), n) { .repeatTimes($0, body) }
            StepList(model: model, title: L("Steps (the round is in {var:Index})"), steps: body) { set(.repeatTimes(n, $0)) }
        case .whileLoop(let c, let until, let body):
            Picker("", selection: Binding(get: { until }, set: { set(.whileLoop(c, until: $0, body)) })) {
                Text(L("While")).tag(false); Text(L("Until")).tag(true)
            }.pickerStyle(.segmented).fixedSize()
            MacroConditionFields(model: model, condition: c) { set(.whileLoop($0, until: until, body)) }
            StepList(model: model, title: L("Steps"), steps: body) { set(.whileLoop(c, until: until, $0)) }
        case .forEach(let s, let v, let body):
            ForEachFields(source: s) { set(.forEach($0, variable: v, body)) }
            field(L("Each one goes in variable"), v) { .forEach(s, variable: $0, body) }
            StepList(model: model, title: L("Steps"), steps: body) { set(.forEach(s, variable: v, $0)) }
        case .loop(let l):
            Picker("", selection: Binding(get: { l }, set: { set(.loop($0)) })) { ForEach(LoopControl.allCases, id: \.self) { Text(L($0.label)).tag($0) } }.labelsHidden().fixedSize()
        case .group(let n, let conc, let body):
            field(L("Name (optional)"), n) { .group($0, concurrent: conc, body) }
            Toggle(L("Run the steps all at once"), isOn: Binding(get: { conc }, set: { set(.group(n, concurrent: $0, body)) }))
            StepList(model: model, title: L("Steps"), steps: body) { set(.group(n, concurrent: conc, $0)) }
        case .comment(let t):
            field(L("Comment"), t) { .comment($0) }
        case .pause(let ms, let r):
            HStack {
                MsField(label: L("Wait"), value: ms, zeroMeans: "0") { set(.pause(ms: $0, randomMs: r)) }
                MsField(label: L("plus up to"), value: r, zeroMeans: L("none")) { set(.pause(ms: ms, randomMs: $0)) }
            }
        case .waitUntil(let w, let t, let o):
            WaitFields(model: model, wait: w) { set(.waitUntil($0, timeoutMs: t, onTimeout: o)) }
            HStack {
                MsField(label: L("At most"), value: t, zeroMeans: L("no limit")) { set(.waitUntil(w, timeoutMs: $0, onTimeout: o)) }
                Picker(L("Then"), selection: Binding(get: { o }, set: { set(.waitUntil(w, timeoutMs: t, onTimeout: $0)) })) {
                    ForEach(TimeoutChoice.allCases, id: \.self) { Text(L($0.label)).tag($0) }
                }.fixedSize()
            }
        case .stop(let s):
            Picker("", selection: Binding(get: { Self.stopName(s) }, set: { v in set(.stop(v == "item" ? .item(model.doc.items.first?.id ?? UUID()) : v == "all" ? .all : v == "others" ? .allOthers : .this)) })) {
                Text(L("This hotkey")).tag("this"); Text(L("Every running hotkey")).tag("all"); Text(L("Every other running hotkey")).tag("others"); Text(L("A chosen hotkey")).tag("item")
            }.labelsHidden().fixedSize()
            if case .item(let id) = s { ItemChooser(model: model, id: id) { set(.stop(.item($0))) } }
        case .call(let id, let args, let r):
            ItemChooser(model: model, id: id) { set(.call($0, args: args, result: r)) }
            let names = model.item(id)?.options.parameters.filter { !$0.isEmpty } ?? []
            ForEach(0..<max(names.count, args.count), id: \.self) { i in
                TextField(i < names.count ? names[i] : String(format: L("Value %d"), i + 1), text: Binding(get: { i < args.count ? args[i] : "" }, set: { v in
                    var a = args; while a.count <= i { a.append("") }; a[i] = v; set(.call(id, args: a, result: r))
                })).textFieldStyle(.roundedBorder)
            }
            HStack {
                Button(L("Add Value")) { set(.call(id, args: args + [""], result: r)) }
                if !args.isEmpty { Button(L("Remove Value")) { set(.call(id, args: Array(args.dropLast()), result: r)) } }
            }
            field(L("Its returned value goes in variable"), r) { .call(id, args: args, result: $0) }
            Hint(L("The other hotkey gets the values as {var:Arg1}, {var:Arg2}… or by its parameter names, and hands one back with Return a Value."))
        case .returnValue(let v):
            field(L("Value"), v) { .returnValue($0) }
        case .tryCatch(let a, let b):
            StepList(model: model, title: L("Try"), steps: a) { set(.tryCatch($0, catch: b)) }
            StepList(model: model, title: L("On error (the message is in {var:Error})"), steps: b) { set(.tryCatch(a, catch: $0)) }
        case .throwError(let m):
            field(L("Error message"), m) { .throwError($0) }
        case .assert(let c, let m):
            MacroConditionFields(model: model, condition: c) { set(.assert($0, message: m)) }
            field(L("Message when it isn't so (optional)"), m) { .assert(c, message: $0) }
        case .semaphore(let n, let lock, let t):
            Picker("", selection: Binding(get: { lock }, set: { set(.semaphore(n, lock: $0, timeoutMs: t)) })) {
                Text(L("Wait for my turn")).tag(true); Text(L("Let the next one in")).tag(false)
            }.pickerStyle(.segmented).fixedSize()
            field(L("Name shared by the hotkeys"), n) { .semaphore($0, lock: lock, timeoutMs: t) }
            if lock { MsField(label: L("Give up after"), value: t, zeroMeans: L("never")) { set(.semaphore(n, lock: lock, timeoutMs: $0)) } }
            Hint(L("Only one hotkey at a time gets past this step for the same name; the turn ends at Let the Next One In or when the hotkey finishes."))
        case .debounce(let ms):
            MsField(label: L("Quiet for"), value: ms, zeroMeans: "0") { set(.debounce(ms: $0)) }
            Hint(L("When the hotkey is set off again within this time, only the last run goes on."))
        case .fireTrigger(let n):
            field(L("Trigger name"), n) { .fireTrigger($0) }
            Hint(L("Runs every hotkey with the trigger When… ▸ A named trigger fires, with this name."))
        case .setVariable(let v):
            VariableFields(change: v) { set(.setVariable($0)) }
        case .filter(let f):
            FilterFields(action: f) { set(.filter($0)) }
        case .script(let s):
            ScriptStepFields(step: s) { set(.script($0)) }
        case .setClipboard(let c):
            ClipboardSetFields(value: c) { set(.setClipboard($0)) }
        case .clipboardSlot(let save, let n):
            Picker("", selection: Binding(get: { save }, set: { set(.clipboardSlot(save: $0, slot: n)) })) {
                Text(L("Save the clipboard")).tag(true); Text(L("Put it back")).tag(false)
            }.pickerStyle(.segmented).fixedSize()
            Stepper(String(format: L("Slot %d"), n), value: Binding(get: { n }, set: { set(.clipboardSlot(save: save, slot: max(1, min($0, 9)))) }), in: 1...9)
            Hint(L("Keeps everything on the clipboard (text, pictures, files) until the app quits."))
        case .ocr(let s, let v):
            OCRFields(source: s) { set(.ocr($0, variable: v)) }
            field(L("Into variable"), v) { .ocr(s, variable: $0) }
        case .pixelColor(let p, let v):
            PixelFields(test: p) { set(.pixelColor($0, variable: v)) }
            field(L("Into variable (as #RRGGBB)"), v) { .pixelColor(p, variable: $0) }
        case .ask(let p):
            PromptFields(prompt: p) { set(.ask($0)) }
        case .alert(let a):
            AlertFields(alert: a) { set(.alert($0)) }
        case .pickFromList(let l):
            TextField(L("Title"), text: Binding(get: { l.title }, set: { v in var n = l; n.title = v; set(.pickFromList(n)) })).textFieldStyle(.roundedBorder)
            TextEditor(text: Binding(get: { l.source }, set: { v in var n = l; n.source = v; set(.pickFromList(n)) })).font(.callout.monospaced()).frame(minHeight: 50, maxHeight: 110)
            Hint(L("One choice per line, or a variable such as {var:Lines}."))
            HStack {
                TextField(L("Into variable"), text: Binding(get: { l.variable }, set: { v in var n = l; n.variable = v; set(.pickFromList(n)) })).textFieldStyle(.roundedBorder)
                Toggle(L("Several"), isOn: Binding(get: { l.multiple }, set: { v in var n = l; n.multiple = v; set(.pickFromList(n)) }))
            }
        case .collectTyping(let t):
            TextField(L("Into variable"), text: Binding(get: { t.variable }, set: { v in var n = t; n.variable = v; set(.collectTyping(n)) })).textFieldStyle(.roundedBorder)
            HStack {
                TextField(L("Also ends at (characters)"), text: Binding(get: { t.endCharacters }, set: { v in var n = t; n.endCharacters = v; set(.collectTyping(n)) })).textFieldStyle(.roundedBorder)
                Stepper(String(format: L("At most %d s"), t.maxSeconds), value: Binding(get: { t.maxSeconds }, set: { v in var n = t; n.maxSeconds = max(0, min(v, 600)); set(.collectTyping(n)) }), in: 0...600, step: 5)
            }
            Toggle(L("Typed keys still reach the app"), isOn: Binding(get: { t.passThrough }, set: { v in var n = t; n.passThrough = v; set(.collectTyping(n)) }))
            Hint(L("Return ends it, Esc stops the hotkey."))
        case .highlightArea(let r, let oval, let s):
            AreaField(area: r) { set(.highlightArea($0 ?? r, oval: oval, seconds: s)) }
            HStack {
                Toggle(L("Oval"), isOn: Binding(get: { oval }, set: { set(.highlightArea(r, oval: $0, seconds: s)) }))
                Stepper(String(format: L("%.1f s"), s), value: Binding(get: { s }, set: { set(.highlightArea(r, oval: oval, seconds: max(0.3, min($0, 30)))) }), in: 0.3...30, step: 0.5)
            }
        case .http(let h):
            HTTPFields(request: h) { set(.http($0)) }
        case .file(let f):
            FileActionFields(action: f) { set(.file($0)) }
        case .log(let p, let t):
            PathField(path: p, folders: false) { set(.log(path: $0, text: t)) }
            field(L("Line"), t) { .log(path: p, text: $0) }
        case .browser(let b):
            BrowserFields(action: b) { set(.browser($0)) }
        case .keychain(let k):
            Picker("", selection: Binding(get: { k.save }, set: { v in var n = k; n.save = v; set(.keychain(n)) })) {
                Text(L("Read a password")).tag(false); Text(L("Save a password")).tag(true)
            }.pickerStyle(.segmented).fixedSize()
            HStack {
                TextField(L("Name"), text: Binding(get: { k.service }, set: { v in var n = k; n.service = v; set(.keychain(n)) }))
                TextField(L("Account (optional)"), text: Binding(get: { k.account }, set: { v in var n = k; n.account = v; set(.keychain(n)) }))
            }.textFieldStyle(.roundedBorder)
            if k.save {
                SecureField(L("Password, or {var:Name}"), text: Binding(get: { k.value }, set: { v in var n = k; n.value = v; set(.keychain(n)) })).textFieldStyle(.roundedBorder)
            } else {
                TextField(L("Into variable"), text: Binding(get: { k.variable }, set: { v in var n = k; n.variable = v; set(.keychain(n)) })).textFieldStyle(.roundedBorder)
            }
            Hint(L("Kept in your login keychain, never in the settings file."))
        case .message(let m):
            Picker("", selection: Binding(get: { m.kind }, set: { v in var n = m; n.kind = v; set(.message(n)) })) { ForEach(MessageAction.Kind.allCases, id: \.self) { Text(L($0.label)).tag($0) } }.labelsHidden().fixedSize()
            TextField(L("To"), text: Binding(get: { m.to }, set: { v in var n = m; n.to = v; set(.message(n)) })).textFieldStyle(.roundedBorder)
            if m.kind == .email { TextField(L("Subject"), text: Binding(get: { m.subject }, set: { v in var n = m; n.subject = v; set(.message(n)) })).textFieldStyle(.roundedBorder) }
            TextEditor(text: Binding(get: { m.text }, set: { v in var n = m; n.text = v; set(.message(n)) })).frame(minHeight: 50, maxHeight: 110)
            Toggle(L("Send at once (otherwise it opens to check first)"), isOn: Binding(get: { m.send }, set: { v in var n = m; n.send = v; set(.message(n)) }))
        case .finder(let f):
            Picker("", selection: Binding(get: { f }, set: { set(.finder($0)) })) { ForEach(FinderHelper.allCases, id: \.self) { Text(L($0.label)).tag($0) } }.labelsHidden().fixedSize()
        case .image(let i):
            ImageFields(action: i) { set(.image($0)) }
        case .musicLibrary(let m):
            MusicFields(value: m) { set(.musicLibrary($0)) }
        case .quickTime(let q):
            Picker("", selection: Binding(get: { Self.qtName(q) }, set: { v in set(.quickTime(v == "forward" ? .stepForward : v == "back" ? .stepBackward : v == "volume" ? .volume(50) : .playPause)) })) {
                Text(L("Play or pause")).tag("play"); Text(L("Step forward")).tag("forward"); Text(L("Step back")).tag("back"); Text(L("Movie volume")).tag("volume")
            }.labelsHidden().fixedSize()
            if case .volume(let v) = q { Slider(value: Binding(get: { Double(v) }, set: { set(.quickTime(.volume(Int($0)))) }), in: 0...100) }
        case .calendarEvent(let t, let inMin, let len):
            field(L("Title"), t) { .calendarEvent(title: $0, inMinutes: inMin, lengthMinutes: len) }
            HStack {
                number(L("Starts in (minutes)"), inMin, 0...100_000) { .calendarEvent(title: t, inMinutes: $0, lengthMinutes: len) }
                number(L("Lasts (minutes)"), len, 1...10_000) { .calendarEvent(title: t, inMinutes: inMin, lengthMinutes: $0) }
            }
        case .desktopPicture(let p):
            PathField(path: p, folders: false) { set(.desktopPicture($0)) }
        case .networkLocation(let n):
            field(L("Location name"), n) { .networkLocation($0) }
        case .pressUIElement(let u):
            UIElementFields(test: u) { set(.pressUIElement($0)) }
        case .clickMenuExtra(let n):
            field(L("Its name or description (e.g. Wi-Fi, Bluetooth)"), n) { .clickMenuExtra($0) }
        case .postNotification(let n, let o):
            field(L("Notification name"), n) { .postNotification(name: $0, object: o) }
            field(L("Value sent with it (optional)"), o) { .postNotification(name: n, object: $0) }
            Hint(L("Other apps and scripts can listen for it; hotkeys can too, with When… ▸ A system notification arrives."))
        case .record:
            Hint(L("Starts the recorder; stop it from its panel. The recording becomes a new hotkey."))
        case .play(let r):
            RecordingFields(recording: r) { set(.play($0)) }
        case .quickMacro(let q):
            Picker("", selection: Binding(get: { q }, set: { set(.quickMacro($0)) })) { ForEach(QuickMacroChange.allCases, id: \.self) { Text(L($0.label)).tag($0) } }.labelsHidden().fixedSize()
        case .blockInput(let s):
            Picker("", selection: Binding(get: { s }, set: { set(.blockInput($0)) })) { ForEach(Switch.allCases, id: \.self) { Text(L($0.label)).tag($0) } }.labelsHidden().fixedSize()
            Hint(L("Keys and clicks are ignored until a later step turns it off or the hotkey ends. The emergency stop (⌃⌥⌘ Esc) always works."))
        }
    }

    static func stopName(_ s: StopTarget) -> String { switch s { case .this: return "this"; case .all: return "all"; case .allOthers: return "others"; case .item: return "item" } }
    static func qtName(_ q: QuickTimeCommand) -> String { switch q { case .playPause: return "play"; case .stepForward: return "forward"; case .stepBackward: return "back"; case .volume: return "volume" } }
}

// MARK: - Payload editors

struct ForEachFields: View {
    let source: ForEachSource
    let set: (ForEachSource) -> Void
    static let blanks: [ForEachSource] = [.lines("{clipboard}"), .words("{clipboard}"), .characters("{clipboard}"), .numbers(from: "1", to: "10", step: "1"),
                                          .files(folder: "~/Desktop", pattern: "*"), .finderSelection, .runningApps, .jsonArray("{var:Response}")]
    var body: some View {
        Picker("", selection: Binding(get: { source.label }, set: { v in if let b = Self.blanks.first(where: { $0.label == v }) { set(b) } })) {
            ForEach(Self.blanks, id: \.label) { Text(L($0.label)).tag($0.label) }
        }.labelsHidden().fixedSize()
        switch source {
        case .lines(let s): TextField(L("Text"), text: Binding(get: { s }, set: { set(.lines($0)) })).textFieldStyle(.roundedBorder)
        case .words(let s): TextField(L("Text"), text: Binding(get: { s }, set: { set(.words($0)) })).textFieldStyle(.roundedBorder)
        case .characters(let s): TextField(L("Text"), text: Binding(get: { s }, set: { set(.characters($0)) })).textFieldStyle(.roundedBorder)
        case .jsonArray(let s): TextField(L("JSON"), text: Binding(get: { s }, set: { set(.jsonArray($0)) })).textFieldStyle(.roundedBorder)
        case .numbers(let a, let b, let st):
            HStack {
                TextField(L("From"), text: Binding(get: { a }, set: { set(.numbers(from: $0, to: b, step: st)) }))
                TextField(L("To"), text: Binding(get: { b }, set: { set(.numbers(from: a, to: $0, step: st)) }))
                TextField(L("Step"), text: Binding(get: { st }, set: { set(.numbers(from: a, to: b, step: $0)) }))
            }.textFieldStyle(.roundedBorder)
        case .files(let f, let p):
            PathField(path: f, folders: true) { set(.files(folder: $0, pattern: p)) }
            TextField(L("Names like (e.g. *.png)"), text: Binding(get: { p }, set: { set(.files(folder: f, pattern: $0)) })).textFieldStyle(.roundedBorder)
        case .finderSelection, .runningApps: EmptyView()
        }
    }
}

struct WaitFields: View {
    let model: AppModel
    let wait: MacroWait
    let set: (MacroWait) -> Void
    static let blanks: [(String, MacroWait)] = [
        ("A condition", .condition(.clipboard(.hasText))), ("An app opens", .appLaunched(AppRef(bundleID: "", name: ""))),
        ("An app quits", .appQuit(AppRef(bundleID: "", name: ""))), ("An app is in front", .appFront(AppRef(bundleID: "", name: ""))),
        ("The clipboard changes", .clipboardChanged), ("A file exists", .fileExists("~/Downloads/")), ("A file is gone", .fileGone("~/Downloads/")),
        ("Return or Esc is pressed", .key), ("The front window's title", .windowTitle(TextMatch(.contains, ""))),
    ]
    var body: some View {
        Menu(L(wait.label)) { ForEach(Self.blanks, id: \.0) { b in Button(L(b.0)) { set(b.1) } } }.fixedSize()
        switch wait {
        case .condition(let c): MacroConditionFields(model: model, condition: c) { set(.condition($0)) }
        case .appLaunched(let a): AppField(app: a) { set(.appLaunched($0)) }
        case .appQuit(let a): AppField(app: a) { set(.appQuit($0)) }
        case .appFront(let a): AppField(app: a) { set(.appFront($0)) }
        case .fileExists(let p): PathField(path: p, folders: true) { set(.fileExists($0)) }
        case .fileGone(let p): PathField(path: p, folders: true) { set(.fileGone($0)) }
        case .windowTitle(let m): TextMatchFields(match: m) { set(.windowTitle($0)) }
        case .clipboardChanged, .key: EmptyView()
        }
    }
}

struct VariableFields: View {
    let change: VariableChange
    let set: (VariableChange) -> Void
    var body: some View {
        HStack {
            TextField(L("Variable"), text: Binding(get: { change.name }, set: { v in var c = change; c.name = v; set(c) })).frame(width: 130)
            Picker("", selection: Binding(get: { change.op }, set: { v in var c = change; c.op = v; set(c) })) {
                ForEach(VariableChange.Op.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }.labelsHidden().fixedSize()
            if change.op != .delete && change.op != .toggle {
                TextField(change.op == .calculate ? L("e.g. {var:Count} * 2 + 1") : L("Value, with {var:Name} and tokens"), text: Binding(get: { change.value }, set: { v in var c = change; c.value = v; set(c) }))
            }
        }
        .textFieldStyle(.roundedBorder)
        if !MacroText.isName(change.name) && !change.name.contains("{") {
            Label(L("Use letters, digits and _ only."), systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
        }
        Toggle(L("Keep it after the app quits"), isOn: Binding(get: { change.keep }, set: { v in var c = change; c.keep = v; set(c) }))
        Hint(L("Use it anywhere as {var:Name}. Variables are shared by all hotkeys; values set by a run's parameters stay in that run."))
    }
}

struct FilterFields: View {
    let action: TextFilterAction
    let set: (TextFilterAction) -> Void
    static let sources: [TextSource] = [.clipboard, .selection, .variable("Result"), .text("")]
    static let destinations: [TextDestination] = [.clipboard, .variable("Result"), .type, .paste, .show]
    static func opBlanks() -> [TextFilterOp] {
        TextFilterOp.simple + [.replace(find: "", with: "", regex: false), .extract(regex: ""), .prefix(""), .suffix(""), .substring(from: 0, length: 10), .jsonValue(path: "name"), .javaScript("return text")]
    }
    var body: some View {
        HStack {
            Picker(L("From"), selection: Binding(get: { action.source.label }, set: { v in var a = action; a.source = Self.sources.first { $0.label == v } ?? .clipboard; set(a) })) {
                ForEach(Self.sources, id: \.label) { Text(L($0.label)).tag($0.label) }
            }.fixedSize()
            switch action.source {
            case .variable(let n): TextField(L("Variable"), text: Binding(get: { n }, set: { v in var a = action; a.source = .variable(v); set(a) })).textFieldStyle(.roundedBorder)
            case .text(let t): TextField(L("Text"), text: Binding(get: { t }, set: { v in var a = action; a.source = .text(v); set(a) })).textFieldStyle(.roundedBorder)
            default: EmptyView()
            }
        }
        ForEach(Array(action.ops.enumerated()), id: \.offset) { i, op in
            HStack {
                Text(L(op.label)).frame(minWidth: 150, alignment: .leading)
                opFields(op) { n in var a = action; a.ops[i] = n; set(a) }
                Spacer()
                Button { var a = action; a.ops.remove(at: i); set(a) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
            }
        }
        Menu(L("Add a Change")) { ForEach(Self.opBlanks(), id: \.label) { op in Button(L(op.label)) { var a = action; a.ops.append(op); set(a) } } }.fixedSize()
        HStack {
            Picker(L("To"), selection: Binding(get: { action.destination.label }, set: { v in var a = action; a.destination = Self.destinations.first { $0.label == v } ?? .clipboard; set(a) })) {
                ForEach(Self.destinations, id: \.label) { Text(L($0.label)).tag($0.label) }
            }.fixedSize()
            if case .variable(let n) = action.destination {
                TextField(L("Variable"), text: Binding(get: { n }, set: { v in var a = action; a.destination = .variable(v); set(a) })).textFieldStyle(.roundedBorder)
            }
        }
    }

    @ViewBuilder private func opFields(_ op: TextFilterOp, _ set: @escaping (TextFilterOp) -> Void) -> some View {
        switch op {
        case .replace(let f, let w, let re):
            TextField(L("Find"), text: Binding(get: { f }, set: { set(.replace(find: $0, with: w, regex: re)) }))
            TextField(L("Replace with"), text: Binding(get: { w }, set: { set(.replace(find: f, with: $0, regex: re)) }))
            Toggle(L("Pattern"), isOn: Binding(get: { re }, set: { set(.replace(find: f, with: w, regex: $0)) }))
        case .extract(let p): TextField(L("Pattern"), text: Binding(get: { p }, set: { set(.extract(regex: $0)) }))
        case .prefix(let p): TextField(L("Text"), text: Binding(get: { p }, set: { set(.prefix($0)) }))
        case .suffix(let p): TextField(L("Text"), text: Binding(get: { p }, set: { set(.suffix($0)) }))
        case .substring(let f, let l):
            TextField(L("From"), value: Binding(get: { f }, set: { set(.substring(from: $0, length: l)) }), format: .number).frame(width: 60)
            TextField(L("Length"), value: Binding(get: { l }, set: { set(.substring(from: f, length: $0)) }), format: .number).frame(width: 60)
        case .jsonValue(let p): TextField(L("Path, e.g. items.0.name"), text: Binding(get: { p }, set: { set(.jsonValue(path: $0)) }))
        case .javaScript(let b): TextField(L("Body using text, e.g. return text.trim()"), text: Binding(get: { b }, set: { set(.javaScript($0)) }))
        default: EmptyView()
        }
    }
}

struct ScriptStepFields: View {
    let step: ScriptStep
    let set: (ScriptStep) -> Void
    static let outputs: [ScriptOutput] = [.variable("Result"), .ignore, .hud, .notification, .largeText, .type, .paste, .clipboard, .file("~/Desktop/output.txt")]
    var body: some View {
        Picker("", selection: Binding(get: { step.kind }, set: { v in var s = step; s.kind = v; set(s) })) { ForEach(ScriptKind.allCases, id: \.self) { Text(L($0.label)).tag($0) } }.labelsHidden().fixedSize()
        TextEditor(text: Binding(get: { step.script }, set: { v in var s = step; s.script = v; set(s) })).font(.callout.monospaced()).frame(minHeight: 60, maxHeight: 160)
        HStack {
            Picker(L("Result"), selection: Binding(get: { Self.tag(step.output) }, set: { v in var s = step; s.output = Self.outputs.first { Self.tag($0) == v } ?? .ignore; set(s) })) {
                ForEach(Self.outputs, id: \.self) { Text(L(Self.name($0))).tag(Self.tag($0)) }
            }.fixedSize()
            switch step.output {
            case .variable(let n): TextField(L("Variable"), text: Binding(get: { n }, set: { v in var s = step; s.output = .variable(v); set(s) })).textFieldStyle(.roundedBorder)
            case .file(let p): PathField(path: p, folders: false) { v in var s = step; s.output = .file(v); set(s) }
            default: EmptyView()
            }
        }
        Stepper(String(format: L("Stop it after %d s"), step.timeoutS), value: Binding(get: { step.timeoutS }, set: { v in var s = step; s.timeoutS = max(1, min(v, 3600)); set(s) }), in: 1...3600, step: 10)
        Hint(step.kind == .swift ? L("Swift scripts need the Command Line Tools (xcode-select --install).") : L("{var:Name} and tokens are filled in before it runs."))
    }
    static func tag(_ o: ScriptOutput) -> String { switch o { case .variable: return "variable"; case .file: return "file"; default: return o.label } }
    static func name(_ o: ScriptOutput) -> String { switch o { case .variable: return "Save it in a variable"; case .file: return "Save it to a file"; default: return o.label } }
}

struct ClipboardSetFields: View {
    let value: ClipboardSet
    let set: (ClipboardSet) -> Void
    var body: some View {
        Picker("", selection: Binding(get: { value.label }, set: { v in
            switch v {
            case ClipboardSet.file("").label: set(.file(""))
            case ClipboardSet.image("").label: set(.image(""))
            case ClipboardSet.findPasteboard("").label: set(.findPasteboard(""))
            default: set(.text(""))
            }
        })) {
            ForEach([ClipboardSet.text(""), .file(""), .image(""), .findPasteboard("")], id: \.label) { Text(L($0.label)).tag($0.label) }
        }.labelsHidden().fixedSize()
        switch value {
        case .text(let t): TextField(L("Text, with {var:Name} and tokens"), text: Binding(get: { t }, set: { set(.text($0)) })).textFieldStyle(.roundedBorder)
        case .findPasteboard(let t): TextField(L("Text"), text: Binding(get: { t }, set: { set(.findPasteboard($0)) })).textFieldStyle(.roundedBorder)
        case .file(let p): PathField(path: p, folders: true) { set(.file($0)) }
        case .image(let p): PathField(path: p, folders: false) { set(.image($0)) }
        }
    }
}

struct OCRFields: View {
    let source: OCRSource
    let set: (OCRSource) -> Void
    var body: some View {
        Picker("", selection: Binding(get: { Self.tag(source) }, set: { v in set(v == "window" ? .frontWindow : v == "clipboard" ? .clipboard : v == "file" ? .file("") : .screen(nil)) })) {
            Text(L("The screen")).tag("screen"); Text(L("The front window")).tag("window"); Text(L("The image on the clipboard")).tag("clipboard"); Text(L("An image file")).tag("file")
        }.labelsHidden().fixedSize()
        switch source {
        case .screen(let r): AreaField(area: r) { set(.screen($0)) }
        case .file(let p): PathField(path: p, folders: false) { set(.file($0)) }
        default: EmptyView()
        }
    }
    static func tag(_ s: OCRSource) -> String { switch s { case .screen: return "screen"; case .frontWindow: return "window"; case .clipboard: return "clipboard"; case .file: return "file" } }
}

struct PromptFields: View {
    let prompt: InputPrompt
    let set: (InputPrompt) -> Void
    var body: some View {
        TextField(L("Title"), text: Binding(get: { prompt.title }, set: { v in var p = prompt; p.title = v; set(p) })).textFieldStyle(.roundedBorder)
        TextField(L("Message (optional)"), text: Binding(get: { prompt.message }, set: { v in var p = prompt; p.message = v; set(p) })).textFieldStyle(.roundedBorder)
        ForEach(Array(prompt.fields.enumerated()), id: \.element.id) { i, f in
            HStack {
                Picker("", selection: Binding(get: { f.kind }, set: { v in var p = prompt; p.fields[i].kind = v; set(p) })) { ForEach(PromptField.Kind.allCases, id: \.self) { Text(L($0.label)).tag($0) } }.labelsHidden().fixedSize()
                TextField(L("Label"), text: Binding(get: { f.label }, set: { v in var p = prompt; p.fields[i].label = v; set(p) }))
                TextField(L("Variable"), text: Binding(get: { f.variable }, set: { v in var p = prompt; p.fields[i].variable = v; set(p) })).frame(width: 100)
                TextField(L("Default"), text: Binding(get: { f.defaultValue }, set: { v in var p = prompt; p.fields[i].defaultValue = v; set(p) })).frame(width: 100)
                Button { var p = prompt; p.fields.remove(at: i); set(p) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
            }
            .textFieldStyle(.roundedBorder)
            if f.kind == .menu {
                TextField(L("Choices, separated by commas"), text: Binding(get: { f.options.joined(separator: ", ") }, set: { v in
                    var p = prompt; p.fields[i].options = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }; set(p)
                })).textFieldStyle(.roundedBorder).padding(.leading, 20)
            }
        }
        Button(L("Add Field")) { var p = prompt; p.fields.append(PromptField(label: L("Text"), variable: "Field\(p.fields.count + 1)")); set(p) }
        TextField(L("Buttons, separated by commas (the last one stops the hotkey)"), text: Binding(get: { prompt.buttons.joined(separator: ", ") }, set: { v in
            var p = prompt; p.buttons = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }; set(p)
        })).textFieldStyle(.roundedBorder)
        HStack {
            TextField(L("Button chosen into variable"), text: Binding(get: { prompt.buttonVariable }, set: { v in var p = prompt; p.buttonVariable = v; set(p) })).textFieldStyle(.roundedBorder)
            Stepper(prompt.timeoutS == 0 ? L("No time limit") : String(format: L("Closes after %d s"), prompt.timeoutS), value: Binding(get: { prompt.timeoutS }, set: { v in var p = prompt; p.timeoutS = max(0, min(v, 3600)); set(p) }), in: 0...3600, step: 5)
        }
    }
}

struct AlertFields: View {
    let alert: AlertBox
    let set: (AlertBox) -> Void
    var body: some View {
        TextField(L("Title"), text: Binding(get: { alert.title }, set: { v in var a = alert; a.title = v; set(a) })).textFieldStyle(.roundedBorder)
        TextEditor(text: Binding(get: { alert.text }, set: { v in var a = alert; a.text = v; set(a) })).frame(minHeight: 40, maxHeight: 100)
        TextField(L("Buttons, separated by commas"), text: Binding(get: { alert.buttons.joined(separator: ", ") }, set: { v in
            var a = alert; a.buttons = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }; set(a)
        })).textFieldStyle(.roundedBorder)
        Toggle(L("The last button stops the hotkey"), isOn: Binding(get: { alert.lastStops }, set: { v in var a = alert; a.lastStops = v; set(a) }))
        HStack {
            TextField(L("Button chosen into variable"), text: Binding(get: { alert.variable }, set: { v in var a = alert; a.variable = v; set(a) })).textFieldStyle(.roundedBorder)
            Stepper(alert.timeoutS == 0 ? L("No time limit") : String(format: L("Closes after %d s"), alert.timeoutS), value: Binding(get: { alert.timeoutS }, set: { v in var a = alert; a.timeoutS = max(0, min(v, 3600)); set(a) }), in: 0...3600, step: 5)
        }
    }
}

struct HTTPFields: View {
    let request: HTTPRequest
    let set: (HTTPRequest) -> Void
    var body: some View {
        HStack {
            Picker("", selection: Binding(get: { request.method }, set: { v in var r = request; r.method = v; set(r) })) { ForEach(HTTPRequest.Method.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.labelsHidden().fixedSize()
            TextField("https://", text: Binding(get: { request.url }, set: { v in var r = request; r.url = v; set(r) })).textFieldStyle(.roundedBorder)
        }
        TextEditor(text: Binding(get: { request.headers }, set: { v in var r = request; r.headers = v; set(r) })).font(.callout.monospaced()).frame(minHeight: 30, maxHeight: 70)
        Hint(L("Headers, one per line: Name: value"))
        if request.method != .GET {
            TextEditor(text: Binding(get: { request.body }, set: { v in var r = request; r.body = v; set(r) })).font(.callout.monospaced()).frame(minHeight: 40, maxHeight: 120)
        }
        HStack {
            TextField(L("Answer into variable"), text: Binding(get: { request.variable }, set: { v in var r = request; r.variable = v; set(r) }))
            TextField(L("Status into variable"), text: Binding(get: { request.statusVariable }, set: { v in var r = request; r.statusVariable = v; set(r) }))
        }.textFieldStyle(.roundedBorder)
        Hint(L("An answer of 400 or more counts as an error. Read a value from JSON with Change Text ▸ Value from JSON."))
    }
}

struct FileActionFields: View {
    let action: FileAction
    let set: (FileAction) -> Void
    var body: some View {
        Picker("", selection: Binding(get: { action.op }, set: { v in var a = action; a.op = v; set(a) })) { ForEach(FileAction.Op.allCases, id: \.self) { Text(L($0.label)).tag($0) } }.labelsHidden().fixedSize()
        PathField(path: action.path, folders: true) { v in var a = action; a.path = v; set(a) }
        if action.op.needsTarget {
            if action.op == .rename {
                TextField(L("New name"), text: Binding(get: { action.target }, set: { v in var a = action; a.target = v; set(a) })).textFieldStyle(.roundedBorder)
            } else {
                PathField(path: action.target, folders: true) { v in var a = action; a.target = v; set(a) }
            }
        }
        if action.op.needsText {
            TextEditor(text: Binding(get: { action.text }, set: { v in var a = action; a.text = v; set(a) })).frame(minHeight: 40, maxHeight: 110)
        }
        if action.op.needsVariable {
            TextField(action.op == .info ? L("Variable name start (gives …Name, …Size, …Modified)") : L("Into variable"), text: Binding(get: { action.variable }, set: { v in var a = action; a.variable = v; set(a) })).textFieldStyle(.roundedBorder)
        }
        if action.op == .delete { Hint(L("Deleted at once, without going to the Bin.")) }
    }
}

struct BrowserFields: View {
    let action: BrowserAction
    let set: (BrowserAction) -> Void
    private func put(_ n: BrowserCommand) { var a = action; a.command = n; set(a) }
    static let blanks: [BrowserCommand] = [.newTab(""), .nextTab, .previousTab, .closeTab, .closeOtherTabs, .closeTabsRight, .closeTabsLeft, .newWindow(""), .reload,
                                           .setURL("https://"), .getURL(variable: "URL"), .getTitle(variable: "Title"), .runJS("document.title", variable: "Result"),
                                           .clickLink(""), .setField(selector: "#search", value: ""), .submitForm(selector: "form"), .fieldValue(selector: "#search", variable: "Value"), .check]
    var body: some View {
        HStack {
            Picker("", selection: Binding(get: { action.browser }, set: { v in var a = action; a.browser = v; set(a) })) { ForEach(BrowserChoice.allCases, id: \.self) { Text(L($0.label)).tag($0) } }.labelsHidden().fixedSize()
            Picker("", selection: Binding(get: { action.command.label }, set: { v in var a = action; a.command = Self.blanks.first { $0.label == v } ?? .reload; set(a) })) {
                ForEach(Self.blanks, id: \.label) { Text(L($0.label)).tag($0.label) }
            }.labelsHidden().fixedSize()
        }
        let c = action.command
        switch c {
        case .newTab(let u): TextField(L("Address (optional)"), text: Binding(get: { u }, set: { put(.newTab($0)) })).textFieldStyle(.roundedBorder)
        case .newWindow(let u): TextField(L("Address (optional)"), text: Binding(get: { u }, set: { put(.newWindow($0)) })).textFieldStyle(.roundedBorder)
        case .setURL(let u): TextField(L("Address"), text: Binding(get: { u }, set: { put(.setURL($0)) })).textFieldStyle(.roundedBorder)
        case .getURL(let v): TextField(L("Into variable"), text: Binding(get: { v }, set: { put(.getURL(variable: $0)) })).textFieldStyle(.roundedBorder)
        case .getTitle(let v): TextField(L("Into variable"), text: Binding(get: { v }, set: { put(.getTitle(variable: $0)) })).textFieldStyle(.roundedBorder)
        case .runJS(let js, let v):
            TextEditor(text: Binding(get: { js }, set: { put(.runJS($0, variable: v)) })).font(.callout.monospaced()).frame(minHeight: 40, maxHeight: 120)
            TextField(L("Result into variable"), text: Binding(get: { v }, set: { put(.runJS(js, variable: $0)) })).textFieldStyle(.roundedBorder)
        case .clickLink(let t): TextField(L("The link's text"), text: Binding(get: { t }, set: { put(.clickLink($0)) })).textFieldStyle(.roundedBorder)
        case .setField(let s, let v):
            TextField(L("Field (CSS selector, name or id)"), text: Binding(get: { s }, set: { put(.setField(selector: $0, value: v)) })).textFieldStyle(.roundedBorder)
            TextField(L("Value"), text: Binding(get: { v }, set: { put(.setField(selector: s, value: $0)) })).textFieldStyle(.roundedBorder)
        case .submitForm(let s): TextField(L("Form (CSS selector)"), text: Binding(get: { s }, set: { put(.submitForm(selector: $0)) })).textFieldStyle(.roundedBorder)
        case .fieldValue(let s, let v):
            TextField(L("Field (CSS selector, name or id)"), text: Binding(get: { s }, set: { put(.fieldValue(selector: $0, variable: v)) })).textFieldStyle(.roundedBorder)
            TextField(L("Into variable"), text: Binding(get: { v }, set: { put(.fieldValue(selector: s, variable: $0)) })).textFieldStyle(.roundedBorder)
        default: EmptyView()
        }
        if c.pageScript != nil || c == .check { Hint(L("Steps inside the page need Allow JavaScript from Apple Events, in the browser's Developer settings.")) }
    }
}

struct ImageFields: View {
    let action: ImageAction
    let set: (ImageAction) -> Void
    var body: some View {
        Picker("", selection: Binding(get: { Self.tag(action.op) }, set: { v in
            var a = action
            a.op = v == "rotate" ? .rotate(degrees: 90) : v == "flipH" ? .flipHorizontal : v == "flipV" ? .flipVertical : v == "convert" ? .convert(format: "png") : .resize(maxPixels: 1024)
            set(a)
        })) {
            Text(L("Fit in a size")).tag("resize"); Text(L("Rotate")).tag("rotate"); Text(L("Flip left to right")).tag("flipH"); Text(L("Flip upside down")).tag("flipV"); Text(L("Convert")).tag("convert")
        }.labelsHidden().fixedSize()
        switch action.op {
        case .resize(let p): Stepper(String(format: L("%d pixels"), p), value: Binding(get: { p }, set: { v in var a = action; a.op = .resize(maxPixels: max(16, v)); set(a) }), in: 16...20_000, step: 64)
        case .rotate(let d): Picker("", selection: Binding(get: { d }, set: { v in var a = action; a.op = .rotate(degrees: v); set(a) })) { ForEach([90, 180, 270], id: \.self) { Text("\($0)°").tag($0) } }.labelsHidden().fixedSize()
        case .convert(let f): Picker("", selection: Binding(get: { f }, set: { v in var a = action; a.op = .convert(format: v); set(a) })) { ForEach(["png", "jpeg", "heic", "tiff", "gif", "bmp"], id: \.self) { Text($0.uppercased()).tag($0) } }.labelsHidden().fixedSize()
        default: EmptyView()
        }
        PathField(path: action.path, folders: false) { v in var a = action; a.path = v; set(a) }
        Hint(L("Empty: the pictures selected in Finder. Changes the file itself; Convert makes a new file."))
    }
    static func tag(_ o: ImageAction.Op) -> String { switch o { case .resize: return "resize"; case .rotate: return "rotate"; case .flipHorizontal: return "flipH"; case .flipVertical: return "flipV"; case .convert: return "convert" } }
}

struct MusicFields: View {
    let value: MusicLibrary
    let set: (MusicLibrary) -> Void
    var body: some View {
        Picker("", selection: Binding(get: { Self.tag(value) }, set: { v in
            set(v == "love" ? .love : v == "playlist" ? .playPlaylist("") : v == "shuffle" ? .shufflePlaylist("") : v == "track" ? .playTrack("") : .rate(stars: 5))
        })) {
            Text(L("Rate the song")).tag("rate"); Text(L("Favourite the song")).tag("love"); Text(L("Play a playlist")).tag("playlist"); Text(L("Shuffle a playlist")).tag("shuffle"); Text(L("Play a song")).tag("track")
        }.labelsHidden().fixedSize()
        switch value {
        case .rate(let s): Stepper(String(format: L("%d stars"), s), value: Binding(get: { s }, set: { set(.rate(stars: max(0, min($0, 5)))) }), in: 0...5)
        case .playPlaylist(let p): TextField(L("Playlist"), text: Binding(get: { p }, set: { set(.playPlaylist($0)) })).textFieldStyle(.roundedBorder)
        case .shufflePlaylist(let p): TextField(L("Playlist"), text: Binding(get: { p }, set: { set(.shufflePlaylist($0)) })).textFieldStyle(.roundedBorder)
        case .playTrack(let t): TextField(L("Song name"), text: Binding(get: { t }, set: { set(.playTrack($0)) })).textFieldStyle(.roundedBorder)
        case .love: EmptyView()
        }
    }
    static func tag(_ m: MusicLibrary) -> String { switch m { case .rate: return "rate"; case .love: return "love"; case .playPlaylist: return "playlist"; case .shufflePlaylist: return "shuffle"; case .playTrack: return "track" } }
}

/// A recording's events: switch some off, change the speed and repeats, export (H-A8.8, H-A8.13, H-A8.14, H-A8.21).
struct RecordingFields: View {
    let recording: Recording
    let set: (Recording) -> Void
    @State private var showEvents = false
    var body: some View {
        HStack {
            TextField(L("Name"), text: Binding(get: { recording.name }, set: { v in var r = recording; r.name = v; set(r) })).textFieldStyle(.roundedBorder)
            Text(String(format: L("%d events, %.1f s"), recording.events.count, RecordingTools.duration(recording))).font(.caption).foregroundStyle(.secondary)
        }
        HStack {
            Text(L("Speed")).font(.caption)
            Picker("", selection: Binding(get: { recording.speed }, set: { v in var r = recording; r.speed = v; set(r) })) {
                ForEach([0.5, 1, 2, 4, 10], id: \.self) { Text("\(Calc.format($0))×").tag($0) }
            }.labelsHidden().fixedSize()
            Stepper(String(format: L("Play %d times"), recording.loops), value: Binding(get: { recording.loops }, set: { v in var r = recording; r.loops = max(1, min(v, 1000)); set(r) }), in: 1...1000)
            Toggle(L("Keep the pauses"), isOn: Binding(get: { recording.keepPauses }, set: { v in var r = recording; r.keepPauses = v; set(r) }))
        }
        HStack {
            DisclosureGroup(L("Events"), isExpanded: $showEvents) {
                ForEach(Array(recording.events.enumerated()), id: \.element.id) { i, e in
                    HStack {
                        Toggle("", isOn: Binding(get: { e.enabled }, set: { v in var r = recording; r.events[i].enabled = v; set(r) })).labelsHidden().toggleStyle(.checkbox)
                        Text(String(format: "%.2f s", e.at)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 60, alignment: .trailing)
                        Text(e.label).font(.callout)
                        Spacer()
                        Button { var r = recording; r.events.remove(at: i); set(r) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                    }
                }
            }
        }
        HStack {
            Button(L("Simplify")) { set(RecordingTools.simplify(recording)) }.help(L("Removes pointer moves between clicks and joins typing"))
            Button(L("Export…")) { Recorder.export(recording) }
            Button(L("Import…")) {
                let p = NSOpenPanel(); p.allowedContentTypes = [Recorder.fileType]
                NSApp.activate(ignoringOtherApps: true)
                if p.runModal() == .OK, let u = p.url, let r = Recorder.load(u) { set(r) }
            }
        }
        Hint(L("Esc stops playing."))
    }
}

// MARK: - "When…" triggers

struct WhenTriggerFields: View {
    let trigger: WhenTrigger
    let set: (WhenTrigger) -> Void
    var body: some View {
        Picker(L("When"), selection: Binding(get: { trigger.kind }, set: { set(WhenTrigger($0)) })) {
            ForEach(WhenKind.Category.allCases, id: \.self) { cat in
                Section(L(cat.rawValue)) { ForEach(WhenKind.allCases.filter { $0.category == cat }, id: \.self) { Text(L($0.label)).tag($0) } }
            }
        }
        switch trigger.kind.field {
        case .apps:
            ForEach(Array(trigger.apps.enumerated()), id: \.offset) { i, a in
                HStack {
                    AppField(app: a) { n in var t = trigger; t.apps[i] = n; set(t) }
                    Button { var t = trigger; t.apps.remove(at: i); set(t) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
            }
            Button(trigger.apps.isEmpty ? L("Only for Some Apps…") : L("Add App…")) { if let r = AppPicker.pick() { var t = trigger; t.apps.append(r); set(t) } }
            if trigger.apps.isEmpty { Hint(L("Any app.")) }
        case .text(let label):
            HStack {
                Text(L(label)).font(.caption)
                if trigger.kind.exactName {
                    TextField("", text: Binding(get: { trigger.match.value }, set: { v in var t = trigger; t.match = TextMatch(.is, v); set(t) })).textFieldStyle(.roundedBorder)
                } else if trigger.kind == .fileChanged {
                    PathField(path: trigger.match.value, folders: true) { v in var t = trigger; t.match = TextMatch(.is, v); set(t) }
                } else {
                    TextMatchFields(match: trigger.match) { v in var t = trigger; t.match = v; set(t) }
                }
            }
            if trigger.kind == .fileChanged {
                Toggle(L("Wait until the folder is quiet (files still copying fire once)"), isOn: Binding(get: { trigger.settle }, set: { v in var t = trigger; t.settle = v; set(t) }))
            }
        case .number(let label):
            HStack {
                Text(L(label)).font(.caption)
                TextField("", value: Binding(get: { trigger.number }, set: { v in var t = trigger; t.number = max(0, v); set(t) }), format: .number).frame(width: 70).textFieldStyle(.roundedBorder)
            }
            if trigger.kind == .idle {
                Toggle(L("Again every time this much more passes"), isOn: Binding(get: { trigger.repeatWhileIdle }, set: { v in var t = trigger; t.repeatWhileIdle = v; set(t) }))
            }
        case .textAndNumber(let a, let b):
            TextEditor(text: Binding(get: { trigger.match.value }, set: { v in var t = trigger; t.match = TextMatch(.is, v); set(t) })).font(.callout.monospaced()).frame(minHeight: 40, maxHeight: 90)
                .help(L(a))
            HStack {
                Text(L(b)).font(.caption)
                TextField("", value: Binding(get: { trigger.number }, set: { v in var t = trigger; t.number = max(2, v); set(t) }), format: .number).frame(width: 70).textFieldStyle(.roundedBorder)
            }
        case .schedule:
            ScheduleFields(schedule: trigger.schedule) { v in var t = trigger; t.schedule = v; set(t) }
        case .none:
            EmptyView()
        }
        if let h = Self.hint(trigger.kind) { Hint(L(h)) }
    }

    static func hint(_ k: WhenKind) -> String? {
        switch k {
        case .wifiJoined, .wifiLeft: return "macOS shows the network name only to apps allowed Location Services; without it, the name is empty."
        case .namedTrigger: return "Fired by the Fire a Named Trigger step, or from scripts: open \"grabwell-hotkeys://trigger?name=…&value=…\"."
        case .textReceived: return "From scripts: open \"grabwell-hotkeys://text?text=…\". The text is in {var:TriggerValue}."
        case .webhook: return "A request to the local server (Settings ▸ Automation) at /hook/ and this path."
        case .oscMessage: return "An OSC message on the port set in Settings ▸ Automation. Its values are in {var:OSC1}, {var:OSC2}…"
        case .fileChanged: return "The new files are in {var:AddedFiles}, the first one in {var:FilePath}."
        case .clipboardChanged: return "The copied text is in {var:ClipboardText}."
        case .variableChanged: return "Its new value is in {var:VariableValue}."
        case .bluetoothConnected, .bluetoothDisconnected: return "macOS asks once to allow Bluetooth."
        default: return nil
        }
    }
}

struct ScheduleFields: View {
    let schedule: Schedule
    let set: (Schedule) -> Void
    var body: some View {
        Picker("", selection: Binding(get: { schedule.kind }, set: { v in var s = schedule; s.kind = v; if v == .once, s.date < Date() { s.date = Date().addingTimeInterval(3600) }; set(s) })) {
            ForEach(Schedule.Kind.allCases, id: \.self) { Text(L($0.label)).tag($0) }
        }.pickerStyle(.segmented).fixedSize()
        switch schedule.kind {
        case .daily:
            DatePicker(L("At"), selection: Binding(get: {
                Calendar.current.date(bySettingHour: schedule.hour, minute: schedule.minute, second: 0, of: Date()) ?? Date()
            }, set: { d in var s = schedule; let c = Calendar.current.dateComponents([.hour, .minute], from: d); s.hour = c.hour ?? 9; s.minute = c.minute ?? 0; set(s) }), displayedComponents: .hourAndMinute)
            WeekdayToggles(days: schedule.weekdays) { v in var s = schedule; s.weekdays = v; set(s) }
        case .interval:
            HStack {
                Text(L("Every")).font(.caption)
                TextField("", value: Binding(get: { schedule.everySeconds / 60 }, set: { v in var s = schedule; s.everySeconds = max(1, v) * 60; set(s) }), format: .number).frame(width: 60).textFieldStyle(.roundedBorder)
                Text(L("minutes")).font(.caption)
            }
            WeekdayToggles(days: schedule.weekdays) { v in var s = schedule; s.weekdays = v; set(s) }
        case .once:
            DatePicker(L("On"), selection: Binding(get: { schedule.date }, set: { v in var s = schedule; s.date = v; set(s) }))
        case .cron:
            TextField(L("minute hour day month weekday"), text: Binding(get: { schedule.cron }, set: { v in var s = schedule; s.cron = v; set(s) })).font(.callout.monospaced()).textFieldStyle(.roundedBorder)
            if Cron(schedule.cron) == nil { Label(L("Not a valid cron line."), systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange) }
        }
        if let n = schedule.next(after: Date()) { Text(String(format: L("Next: %@"), n.formatted(date: .abbreviated, time: .shortened))).font(.caption).foregroundStyle(.secondary) }
    }
}

struct WeekdayToggles: View {
    let days: Set<Int>
    let set: (Set<Int>) -> Void
    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...7, id: \.self) { d in
                Toggle(Calendar.current.veryShortWeekdaySymbols[d - 1], isOn: Binding(get: { days.contains(d) }, set: { v in set(v ? days.union([d]) : days.subtracting([d])) })).toggleStyle(.button)
            }
            if days.isEmpty { Text(L("every day")).font(.caption).foregroundStyle(.secondary) }
        }
    }
}
