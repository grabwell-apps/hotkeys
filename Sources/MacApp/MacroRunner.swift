import AppKit
import ApplicationServices
import HotkeyCore
import Security

/// One run of a hotkey's actions: its own variables, loop and error signals, and what the debugger shows (M11).
final class MacroRun {
    enum Signal: Equatable { case breakLoop, continueLoop, stop, returned, error(String) }
    let id = UUID()
    let item: Item
    /// Local variables: parameters, loop items, Input, Trigger…
    var vars: [String: String] = [:]
    var signal: Signal?
    var returnValue: String?
    var lastFailed = false
    var tryDepth = 0
    var current = ""
    let started = Date()
    var steps: [String] = []
    private var held: (() -> Void)?
    private var stepOnce = false
    var waiting: Bool { held != nil }

    init(item: Item) { self.item = item }

    func note(_ a: Action) {
        current = a.summary
        steps.append(current)
        if steps.count > 40 { steps.removeFirst() }
    }
    /// Step mode: hold here until Step (H-A5.206).
    func waitsForStep(_ model: AppModel) -> Bool {
        if stepOnce { stepOnce = false; return false }
        return model.doc.settings.macros.stepMode
    }
    func hold(_ resume: @escaping () -> Void) { held = resume; MacroMonitor.shared.update(self) }
    func resume() { guard let h = held else { return }; held = nil; stepOnce = true; h() }
}

/// Running hotkeys for the Macros window: current step, recent steps, Step and Stop (H-A5.201, H-A5.206, H-A9.43).
@Observable final class MacroMonitor {
    static let shared = MacroMonitor()
    struct Entry: Identifiable { let id: UUID; var name: String; var current: String; var started: Date; var steps: [String]; var waiting: Bool }
    private(set) var entries: [Entry] = []
    /// Bumped when variables change, so the variables view refreshes.
    var variablesVersion = 0
    @ObservationIgnored private var runs: [UUID: MacroRun] = [:]

    func update(_ r: MacroRun) {
        runs[r.id] = r
        let e = Entry(id: r.id, name: r.item.name, current: r.current, started: r.started, steps: r.steps, waiting: r.waiting)
        if let i = entries.firstIndex(where: { $0.id == r.id }) { entries[i] = e } else { entries.append(e) }
    }
    func remove(_ r: MacroRun) { runs[r.id] = nil; entries.removeAll { $0.id == r.id } }
    func step(_ id: UUID) { runs[id]?.resume() }
    func stop(_ id: UUID) { guard let r = runs[id] else { return }; r.signal = .stop; r.resume() }
    func run(_ id: UUID) -> MacroRun? { runs[id] }
}

/// Shared macro state kept by the runner.
final class MacroState {
    var runs: [UUID: MacroRun] = [:]
    /// Variables until the app quits.
    var session: [String: String] = [:]
    var slots: [Int: [NSPasteboardItem]] = [:]
    var testSlots: [Int: String] = [:]
    var semaphores: [String: UUID] = [:]
    var lastTrigger: (key: String, time: Date)?
    /// The newest run of each hotkey (debounce).
    var latestRun: [UUID: UUID] = [:]
    /// Collect Typing / Wait for a Key in progress.
    var collector: ((UInt16, String?) -> Void)?
    var blockedBy: UUID?
}

extension Action {
    /// Steps that only arrange others (no pause between steps for them).
    var isMacroStructure: Bool {
        guard case .macro(let m) = self else { return false }
        switch m {
        case .comment, .group, .ifThen, .repeatTimes, .whileLoop, .forEach, .tryCatch, .loop: return true
        default: return false
        }
    }
}

extension ActionRunner {
    // MARK: Runs

    func macroStartVars(_ item: Item, key: KeyID?, value: String?, extra: [String: String] = [:]) -> [String: String] {
        var v = extra
        let now = Date()
        let trig = key?.glyph ?? extra["Trigger"] ?? item.name
        v["Trigger"] = trig
        if let last = macros.lastTrigger {
            v["PreviousTrigger"] = last.key
            v["SinceLast"] = Calc.format((now.timeIntervalSince(last.time) * 100).rounded() / 100)
        }
        macros.lastTrigger = (trig, now)
        v["HotkeyName"] = item.name
        if let value { v["TriggerValue"] = value }
        return v
    }

    /// What the hotkey passes as {input} (H-A1.51).
    func prepareInput(_ item: Item, _ run: MacroRun, _ start: @escaping () -> Void) {
        switch item.options.input {
        case .none:
            if let p = run.vars["TriggerValue"] { run.vars["Input"] = p }
            start()
        case .selection: System.copySelection { run.vars["Input"] = $0 ?? ""; start() }
        case .clipboard: run.vars["Input"] = System.clipboardText ?? ""; start()
        case .findPasteboard: run.vars["Input"] = System.findText ?? ""; start()
        case .text: run.vars["Input"] = MacroText.expand(item.options.inputText, variables(run)); start()
        }
    }

    func register(_ r: MacroRun) {
        macros.runs[r.id] = r
        macros.latestRun[r.item.id] = r.id
        MacroMonitor.shared.update(r)
    }
    func unregister(_ r: MacroRun) {
        macros.runs[r.id] = nil
        for (k, v) in macros.semaphores where v == r.id { macros.semaphores[k] = nil }
        if macros.blockedBy == r.id { setInputBlocked(false, by: r) }
        MacroMonitor.shared.remove(r)
        if case .error = r.signal {} else if r.signal == .stop { model.add(.info, String(format: L("“%@” was stopped."), r.item.name)) }
    }

    /// Every variable a run can see: built-in values, saved, session, then its own (later ones win).
    func variables(_ r: MacroRun?) -> [String: String] {
        var v: [String: String] = [:]
        let now = Date()
        v["date"] = now.formatted(date: .abbreviated, time: .omitted)
        v["time"] = now.formatted(date: .omitted, time: .shortened)
        v["datetime"] = now.formatted(date: .abbreviated, time: .shortened)
        v["clipboard"] = System.clipboardText ?? ""
        v["frontapp"] = System.selfTest ? (model.testFrontApp ?? "") : (System.frontApp?.localizedName ?? "")
        v["FrontBundle"] = System.selfTest ? (model.testFrontApp ?? "") : (System.frontApp?.bundleIdentifier ?? "")
        v["MacName"] = System.selfTest ? "Test Mac" : (Host.current().localizedName ?? "")
        v["ScreenCount"] = String(System.selfTest ? 2 : NSScreen.screens.count)
        if let q = r?.vars["TriggerValue"] { v["query"] = q }
        if let r, r.item.options.input == .selection { v["selection"] = r.vars["Input"] ?? "" }
        for (k, x) in model.doc.variables { v[k] = x }
        for (k, x) in macros.session { v[k] = x }
        for (k, x) in r?.vars ?? [:] { v[k] = x }
        return v
    }

    func lookup(_ name: String, _ r: MacroRun?) -> String? {
        let n = name.lowercased()
        return variables(r).first { $0.key.lowercased() == n }?.value
    }

    /// Sets (or with nil deletes) a variable: a run's own if it has one by that name, saved ones when `keep` or already
    /// saved, otherwise for the session. A change fires "A variable changes" (H-A4.79).
    func setVariable(_ name: String, _ value: String?, keep: Bool, run r: MacroRun?) {
        let n = name.lowercased()
        let old = lookup(name, r)
        if let r, let k = r.vars.keys.first(where: { $0.lowercased() == n }) {
            r.vars[k] = value
        } else if keep || model.doc.variables.keys.contains(where: { $0.lowercased() == n }) {
            let k = model.doc.variables.keys.first { $0.lowercased() == n } ?? name
            model.change { d in d.variables[k] = value }
            if let k2 = macros.session.keys.first(where: { $0.lowercased() == n }) { macros.session[k2] = nil }
        } else {
            let k = macros.session.keys.first { $0.lowercased() == n } ?? name
            macros.session[k] = value
        }
        MacroMonitor.shared.variablesVersion += 1
        controller?.groupMenus?.variablesChanged()
        if old != value { controller?.fireWhen(WhenEvent(.variableChanged, text: name, values: ["VariableName": name, "VariableValue": value ?? ""])) }
    }

    func stepAll(_ actions: [Action], run r: MacroRun, done: @escaping () -> Void) {
        var left = actions.count
        guard left > 0 else { return done() }
        for a in actions { step([a][...], run: r) { left -= 1; if left == 0 { done() } } }
    }

    private func enabled(_ steps: [ActionStep]) -> [Action] { steps.filter(\.enabled).map(\.action) }

    /// Waits without blocking, waking early when the run is stopped.
    private func sleep(_ seconds: Double, _ r: MacroRun, then: @escaping () -> Void) {
        if System.selfTest || seconds <= 0 { return then() }
        let end = Date().addingTimeInterval(seconds)
        func tick() {
            let left = end.timeIntervalSinceNow
            if r.signal != nil || left <= 0 { return then() }
            DispatchQueue.main.asyncAfter(deadline: .now() + min(0.1, left), execute: tick)
        }
        tick()
    }

    /// Checks every quarter second until `check` says yes, the time runs out, or the run is stopped. The self-test
    /// checks once.
    private func poll(_ timeoutMs: Int, _ r: MacroRun, check: @escaping () -> Bool, done: @escaping (Bool) -> Void) {
        if check() { return done(true) }
        if System.selfTest { return done(false) }
        let end = timeoutMs > 0 ? Date().addingTimeInterval(Double(timeoutMs) / 1000) : .distantFuture
        func tick() {
            if r.signal != nil { return done(false) }
            if check() { return done(true) }
            if Date() >= end { return done(false) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: tick)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: tick)
    }

    // MARK: Loops

    /// Runs `body` round after round; `round(i)` says whether to go (and sets loop variables). Leave and Next round
    /// are handled here; other signals pass on.
    private func loop(_ body: [Action], _ r: MacroRun, max: Int = 1_000_000, round: @escaping (Int) -> Bool, done: @escaping () -> Void) {
        func go(_ i: Int) {
            guard r.signal == nil, i < max, round(i) else { return done() }
            step(body[...], run: r) { [weak self] in
                switch r.signal {
                case .breakLoop: r.signal = nil; done()
                case .continueLoop: r.signal = nil; self?.again(i + 1, go)
                case nil: self?.again(i + 1, go)
                default: done()
                }
            }
        }
        go(0)
    }
    private func again(_ i: Int, _ go: @escaping (Int) -> Void) {
        if System.selfTest { go(i) } else { DispatchQueue.main.async { go(i) } }
    }

    // MARK: The actions

    func macro(_ m: MacroAction, run r: MacroRun, ex: @escaping (String) -> String, next: @escaping () -> Void, fail: @escaping (String) -> Void) {
        let world = MacWorld(self, r)
        func check(_ err: String?) { if let err { fail(err) } else { next() } }
        func set(_ name: String, _ value: String) { setVariable(ex(name), value, keep: false, run: r) }

        switch m {
        // Flow
        case .ifThen(let c, let a, let b):
            let yes = MacroConditions.check(c, world)
            step(enabled(yes ? a : b)[...], run: r, done: next)
        case .repeatTimes(let n, let body):
            let count = Int(Calc.evaluate(ex(n)) ?? 0)
            guard count >= 0 else { return fail(String(format: L("“%@” isn't a number of times."), n)) }
            loop(enabled(body), r, max: min(count, 1_000_000), round: { i in r.vars["Index"] = String(i + 1); return true }, done: next)
        case .whileLoop(let c, let until, let body):
            loop(enabled(body), r, max: System.selfTest ? 100 : 1_000_000, round: { i in
                r.vars["Index"] = String(i + 1)
                let ok = MacroConditions.check(c, world)
                return until ? !ok : ok
            }, done: next)
        case .forEach(let source, let v, let body):
            forEachItems(source, ex) { [weak self] items in
                guard let self else { return }
                self.loop(self.enabled(body), r, max: items.count, round: { i in
                    r.vars[v.isEmpty ? "Item" : v] = items[i]; r.vars["Index"] = String(i + 1); return true
                }, done: next)
            }
        case .loop(let l):
            r.signal = l == .breakLoop ? .breakLoop : .continueLoop
            next()
        case .group(_, let concurrent, let body):
            if concurrent { stepAll(enabled(body), run: r, done: next) } else { step(enabled(body)[...], run: r, done: next) }
        case .comment:
            next()
        case .pause(let ms, let rnd):
            let total = ms + (rnd > 0 ? Int.random(in: 0...rnd) : 0)
            if System.selfTest { System.record("pause \(ms)" + (rnd > 0 ? "+\(rnd)" : "")) }
            sleep(Double(total) / 1000, r, then: next)
        case .waitUntil(let w, let timeout, let onTimeout):
            waitFor(w, timeout, r, world, ex) { ok in
                if ok || r.signal != nil { return next() }
                if System.selfTest { System.record("wait timed out") }
                switch onTimeout {
                case .goOn: next()
                case .stop: fail(String(format: L("Waited %@ and gave up."), w.label))
                case .notifyAndStop:
                    System.notify(title: r.item.name, body: String(format: L("Waited %@ and gave up."), w.label))
                    r.signal = .stop; next()
                }
            }
        case .stop(let t):
            switch t {
            case .this: r.signal = .stop
            case .all: macros.runs.values.forEach { $0.signal = .stop; $0.resume() }; r.signal = .stop
            case .allOthers: macros.runs.values.filter { $0.id != r.id }.forEach { $0.signal = .stop; $0.resume() }
            case .item(let id): macros.runs.values.filter { $0.item.id == id }.forEach { $0.signal = .stop; $0.resume() }
            }
            next()
        case .call(let id, let args, let result):
            guard let target = model.item(id) else { return fail(L("The hotkey to run no longer exists.")) }
            let child = MacroRun(item: target)
            child.vars = r.vars.filter { ["Trigger", "Input", "TriggerValue"].contains($0.key) }
            for (i, name) in target.options.parameters.enumerated() where !name.isEmpty { child.vars[name] = i < args.count ? ex(args[i]) : "" }
            for (i, a) in args.enumerated() { child.vars["Arg\(i + 1)"] = ex(a) }
            register(child)
            step(enabled(target.actions)[...], run: child) { [weak self] in
                self?.unregister(child)
                if case .error(let w) = child.signal { return fail(String(format: L("“%@”: %@"), target.name, w)) }
                if child.signal == .stop { r.signal = .stop }
                if !result.isEmpty { self?.setVariable(ex(result), child.returnValue ?? "", keep: false, run: r) }
                next()
            }
        case .returnValue(let v):
            r.returnValue = ex(v); r.signal = .returned; next()
        case .tryCatch(let body, let handler):
            r.tryDepth += 1
            step(enabled(body)[...], run: r) { [weak self] in
                guard let self else { return }
                r.tryDepth -= 1
                if case .error(let why) = r.signal {
                    r.signal = nil
                    r.vars["Error"] = why
                    self.step(self.enabled(handler)[...], run: r, done: next)
                } else { next() }
            }
        case .throwError(let msg):
            fail(ex(msg).isEmpty ? L("Stopped with an error.") : ex(msg))
        case .assert(let c, let msg):
            MacroConditions.check(c, world) ? next() : fail(msg.isEmpty ? String(format: L("This wasn't so: %@"), c.label) : ex(msg))
        case .semaphore(let name, let lock, let timeout):
            let n = ex(name)
            if !lock {
                if macros.semaphores[n] == r.id { macros.semaphores[n] = nil }
                return next()
            }
            poll(timeout, r, check: { [weak self] in
                guard let self else { return false }
                if let h = self.macros.semaphores[n], h != r.id, self.macros.runs[h] != nil { return false }
                self.macros.semaphores[n] = r.id
                return true
            }) { ok in ok ? next() : fail(String(format: L("Another hotkey still holds “%@”."), n)) }
        case .debounce(let ms):
            sleep(Double(ms) / 1000, r) { [weak self] in
                guard let self else { return }
                if self.macros.latestRun[r.item.id] != r.id { r.signal = .stop; return next() }
                next()
            }
        case .fireTrigger(let name):
            controller?.fireWhen(WhenEvent(.namedTrigger, text: ex(name), values: ["TriggerValue": r.vars["Input"] ?? ""]))
            next()

        // Variables and text
        case .setVariable(let v):
            let name = ex(v.name)
            guard MacroText.isName(name) else { return fail(String(format: L("“%@” can't be a variable name: use letters, digits and _."), name)) }
            let new = v.apply(to: lookup(name, r), value: ex(v.value))
            if v.op == .calculate, new == "" { return fail(String(format: L("“%@” can't be calculated."), ex(v.value))) }
            setVariable(name, new, keep: v.keep, run: r)
            next()
        case .filter(let f):
            readSource(f.source, r, ex) { [weak self] text in
                guard let self else { return }
                let ops = f.ops.map { op -> TextFilterOp in
                    switch op {
                    case .replace(let a, let b, let re): return .replace(find: ex(a), with: ex(b), regex: re)
                    case .prefix(let p): return .prefix(ex(p))
                    case .suffix(let s): return .suffix(ex(s))
                    default: return op
                    }
                }
                self.deliverText(TextFilters.apply(ops, to: text), f.destination, r)
                next()
            }

        // Talking to the user
        case .ask(let p):
            MacroPanels.ask(p, ex: ex) { [weak self] values, button in
                guard let self else { return }
                for (k, v) in values { self.setVariable(k, v, keep: false, run: r) }
                if !p.buttonVariable.isEmpty, let b = button { self.setVariable(p.buttonVariable, b, keep: false, run: r) }
                if button == nil || (p.buttons.count > 1 && button == p.buttons.last) { r.signal = .stop }
                next()
            }
        case .alert(let a):
            MacroPanels.alert(a, ex: ex) { [weak self] button in
                guard let self else { return }
                if !a.variable.isEmpty { self.setVariable(a.variable, button ?? "", keep: false, run: r) }
                if a.lastStops, a.buttons.count > 1, button == a.buttons.last || button == nil { r.signal = .stop }
                next()
            }
        case .pickFromList(let l):
            let choices = ListPick.choices(ex(l.source))
            guard !choices.isEmpty else { return fail(L("The list to choose from is empty.")) }
            MacroPanels.pick(ex(l.title), choices, multiple: l.multiple) { [weak self] picked in
                guard let self else { return }
                guard let picked else { r.signal = .stop; return next() }
                self.setVariable(l.variable, picked.joined(separator: "\n"), keep: false, run: r)
                next()
            }
        case .collectTyping(let t):
            collect(t, r) { [weak self] text in
                guard let self else { return }
                guard let text else { r.signal = .stop; return next() }
                self.setVariable(t.variable.isEmpty ? "Typed" : t.variable, text, keep: false, run: r)
                next()
            }
        case .highlightArea(let rect, let oval, let s):
            MacroPanels.highlight(rect, oval: oval, seconds: s)
            next()

        // Scripts, web, files
        case .script(let s):
            runScriptStep(s, ex, env: scriptEnvironment(r)) { [weak self] status, out in
                guard let self else { return }
                guard status == 0 else { return fail(String(format: L("the script ended with status %d. %@"), status, String(out.prefix(300)))) }
                self.deliverScript(out.trimmingCharacters(in: .whitespacesAndNewlines), s.output, r)
                next()
            }
        case .http(let h):
            MacroIO.http(h, ex) { [weak self] status, body, err in
                guard let self else { return }
                if let err { return fail(err) }
                if !h.variable.isEmpty { self.setVariable(h.variable, body, keep: false, run: r) }
                if !h.statusVariable.isEmpty { self.setVariable(h.statusVariable, String(status), keep: false, run: r) }
                next()
            }
        case .file(let f):
            MacroIO.file(f, ex) { [weak self] err, values in
                guard let self else { return }
                if let err { return fail(err) }
                for (k, v) in values { self.setVariable(k, v, keep: false, run: r) }
                next()
            }
        case .log(let path, let text):
            check(MacroIO.appendLine(ex(path), ex(text)))

        // Clipboard
        case .clipboardSlot(let save, let n):
            if System.selfTest {
                if save { macros.testSlots[n] = System.clipboardText } else if let t = macros.testSlots[n] { System.clipboardText = t } else { return fail(String(format: L("Clipboard slot %d is empty."), n)) }
                return next()
            }
            if save { macros.slots[n] = System.saveClipboard(); return next() }
            guard let items = macros.slots[n] else { return fail(String(format: L("Clipboard slot %d is empty."), n)) }
            // A pasteboard item can only be written once: keep a copy for next time.
            let again = items.map { i -> NSPasteboardItem in let c = NSPasteboardItem(); for t in i.types { if let d = i.data(forType: t) { c.setData(d, forType: t) } }; return c }
            System.restoreClipboard(items); macros.slots[n] = again
            next()
        case .setClipboard(let c):
            check(MacroIO.setClipboard(c, ex))

        // Screen
        case .ocr(let src, let v):
            MacroIO.ocr(src, ex) { [weak self] text, err in
                guard let self else { return }
                if let err { return fail(err) }
                self.setVariable(v, text ?? "", keep: false, run: r); next()
            }
        case .pixelColor(let p, let v):
            guard let hex = System.pixelColour(p.point) else { return fail(L("The screen couldn't be read: allow Screen Recording for Grabwell Hotkeys.")) }
            setVariable(v, hex, keep: false, run: r); next()

        // Apps
        case .browser(let b):
            MacroIO.browser(b, ex) { [weak self] result, err in
                guard let self else { return }
                if let err { return fail(err) }
                switch b.command {
                case .runJS(_, let v), .getURL(let v), .getTitle(let v), .fieldValue(_, let v): self.setVariable(v, result ?? "", keep: false, run: r)
                case .clickLink, .setField, .submitForm: if result == "missing" { return fail(L("Nothing on the page matched.")) }
                case .check: Feedback.shared.hud(L("Browser automation works."), model: self.model)
                default: break
                }
                next()
            }
        case .keychain(let k):
            if k.save { check(MacroIO.keychainSave(ex(k.service), ex(k.account), ex(k.value))) }
            else {
                guard let v = MacroIO.keychainRead(ex(k.service), ex(k.account)) else { return fail(L("No such password in the keychain.")) }
                setVariable(k.variable, v, keep: false, run: r); next()
            }
        case .message(let msg): check(MacroIO.message(msg, ex))
        case .finder(let f): MacroIO.finder(f) { check($0) }
        case .image(let i): MacroIO.image(i, ex) { check($0) }
        case .musicLibrary(let ml): check(MacroIO.music(ml, ex))
        case .quickTime(let q): check(MacroIO.quickTime(q))
        case .calendarEvent(let t, let inMin, let len): check(MacroIO.calendar(ex(t), inMin, len))
        case .desktopPicture(let p): check(MacroIO.desktopPicture(ex(p)))
        case .networkLocation(let n):
            let name = ex(n)
            if System.selfTest { System.record("network location \(name)"); return next() }
            System.run("/usr/sbin/scselect", [name]) { status, out in status == 0 ? next() : fail(out.isEmpty ? L("That network location doesn't exist.") : out) }

        // UI
        case .pressUIElement(let u): check(System.pressElement(UIElementTest(u.kind, ex(u.title), u.state)))
        case .clickMenuExtra(let n): check(System.clickMenuExtra(ex(n)))
        case .postNotification(let n, let o):
            if System.selfTest { System.record("notification \(ex(n)) \(ex(o))") }
            else { DistributedNotificationCenter.default().postNotificationName(.init(ex(n)), object: ex(o).isEmpty ? nil : ex(o), userInfo: nil, deliverImmediately: true) }
            next()

        // Input
        case .blockInput(let s):
            let on: Bool
            switch s { case .on: on = true; case .off: on = false; case .toggle: on = macros.blockedBy == nil }
            setInputBlocked(on, by: r)
            next()
        case .play(let rec):
            guard let c = controller else { return fail(L("Not available.")) }
            Recorder.shared.play(rec, c, run: r) { next() }
        case .quickMacro(let q):
            guard let c = controller else { return fail(L("Not available.")) }
            switch q {
            case .toggleRecording: Recorder.shared.toggleQuick(c); next()
            case .play:
                let rec = model.doc.settings.macros.quick
                guard !rec.events.isEmpty else { return fail(L("Nothing has been recorded yet: start the quick recording first.")) }
                Recorder.shared.play(rec, c, run: r) { next() }
            }
        case .record:
            guard let c = controller else { return fail(L("Not available.")) }
            Recorder.shared.start(c, quick: false); next()
        }
    }

    // MARK: Helpers

    private func forEachItems(_ s: ForEachSource, _ ex: @escaping (String) -> String, _ done: @escaping ([String]) -> Void) {
        if let items = s.items(ex) { return done(items) }
        switch s {
        case .files(let folder, let pattern):
            let dir = (ex(folder) as NSString).expandingTildeInPath
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
            let p = ex(pattern)
            done(names.filter { !$0.hasPrefix(".") && (p.isEmpty || fnmatch(p, $0, 0) == 0) }.sorted().map { dir + "/" + $0 })
        case .finderSelection:
            if System.selfTest { return done(System.testFinderSelection) }
            let (out, _) = System.appleScript("tell application \"Finder\" to set s to selection as alias list\nset r to \"\"\nrepeat with f in s\nset r to r & POSIX path of f & linefeed\nend repeat\nreturn r")
            done((out ?? "").split(separator: "\n").map(String.init))
        case .runningApps:
            if System.selfTest { return done(System.testSwitcherApps.map(\.name)) }
            done(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName))
        default: done([])
        }
    }

    private func waitFor(_ w: MacroWait, _ timeout: Int, _ r: MacroRun, _ world: MacWorld, _ ex: @escaping (String) -> String, _ done: @escaping (Bool) -> Void) {
        let startCount = System.clipboardChangeCount
        switch w {
        case .key:
            collect(TypingCollect(), r, single: true) { text in
                if text == nil { r.signal = .stop }
                done(true)
            }
        default:
            poll(timeout, r, check: {
                switch w {
                case .condition(let c): return MacroConditions.check(c, world)
                case .appLaunched(let a): return System.isRunning(a)
                case .appQuit(let a): return !System.isRunning(a)
                case .appFront(let a): return System.frontBundleID == a.bundleID
                case .clipboardChanged: return System.clipboardChangeCount != startCount
                case .fileExists(let p): return FileManager.default.fileExists(atPath: (ex(p) as NSString).expandingTildeInPath)
                case .fileGone(let p): return !FileManager.default.fileExists(atPath: (ex(p) as NSString).expandingTildeInPath)
                case .windowTitle(let m): return m.check(world.frontWindowTitle())
                case .key: return true
                }
            }, done: done)
        }
    }

    /// Collect Typing and Wait for a Key: keys come from the engine until Return, an end character, Esc or the time
    /// limit (H-A1.52, H-A5.199). nil = Esc (stop).
    func collect(_ t: TypingCollect, _ r: MacroRun, single: Bool = false, _ done: @escaping (String?) -> Void) {
        var text = ""
        var finished = false
        let finish: (String?) -> Void = { [weak self] v in
            guard !finished else { return }
            finished = true
            self?.macros.collector = nil
            self?.engineCall? { e, _ in e.observeKeys(false); return [] }
            done(v)
        }
        macros.collector = { code, chars in
            if code == 53 { return finish(nil) }
            if single || code == 36 || code == 76 { return finish(text) }
            if code == 51 { if !text.isEmpty { text.removeLast() }; return }
            guard let ch = chars, !ch.isEmpty, ch.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return }
            if !t.endCharacters.isEmpty, t.endCharacters.contains(ch) { return finish(text) }
            text += ch
        }
        engineCall? { e, _ in e.observeKeys(true, pass: single ? false : t.passThrough); return [] }
        if System.selfTest { System.record(single ? "waiting for a key" : "collecting typing") }
        if t.maxSeconds > 0, !System.selfTest {
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(t.maxSeconds)) { finish(text) }
        }
        sleep(0, r) {}
    }

    /// A key from the engine while typing is collected.
    func keyTyped(_ code: UInt16, _ chars: String?) { macros.collector?(code, chars) }

    private func readSource(_ s: TextSource, _ r: MacroRun, _ ex: (String) -> String, _ done: @escaping (String) -> Void) {
        switch s {
        case .clipboard: done(System.clipboardText ?? "")
        case .selection: System.copySelection { done($0 ?? "") }
        case .variable(let n): done(lookup(ex(n), r) ?? "")
        case .text(let t): done(ex(t))
        }
    }

    private func deliverText(_ text: String, _ d: TextDestination, _ r: MacroRun) {
        switch d {
        case .clipboard: System.clipboardText = text
        case .variable(let n): setVariable(n, text, keep: false, run: r)
        case .type: System.type(text)
        case .paste: System.paste(text)
        case .show: MacroPanels.largeText(text)
        }
    }

    private func deliverScript(_ out: String, _ o: ScriptOutput, _ r: MacroRun) {
        switch o {
        case .ignore: if !out.isEmpty { model.add(.info, "\(r.item.name): \(out.prefix(300))") }
        case .hud: if !out.isEmpty { Feedback.shared.hud(String(out.prefix(200)), model: model) }
        case .notification: System.notify(title: r.item.name, body: out)
        case .largeText: MacroPanels.largeText(out)
        case .type: System.type(out)
        case .paste: System.paste(out)
        case .clipboard: System.clipboardText = out
        case .variable(let n): setVariable(n, out, keep: false, run: r)
        case .file(let p): if let err = MacroIO.write((p as NSString).expandingTildeInPath, out, append: false) { model.add(.failed, err) }
        }
    }

    /// Every variable the run can see, as GH_VAR_<NAME> environment variables for shell, JavaScript and Swift
    /// scripts (H-A5.58). Names are upper-cased; characters other than letters, digits and _ become _.
    func scriptEnvironment(_ r: MacroRun) -> [String: String] {
        var env: [String: String] = [:]
        for (k, v) in variables(r) {
            let name = String(k.uppercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" })
            env["GH_VAR_" + name] = v
        }
        return env
    }

    private func runScriptStep(_ s: ScriptStep, _ ex: (String) -> String, env: [String: String] = [:], _ done: @escaping (Int32, String) -> Void) {
        let script = ex(s.script)
        guard !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return done(1, L("No script written.")) }
        let t = TimeInterval(max(1, s.timeoutS))
        switch s.kind {
        case .shell:
            System.run(ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh", ["-lc", script], env: env, timeout: t, completion: done)
        case .appleScript:
            let (out, err) = System.appleScript(script)
            if let err { done(1, err) } else { done(0, out ?? "") }
        case .javaScript:
            System.run("/usr/bin/osascript", ["-l", "JavaScript", "-e", script], env: env, timeout: t, completion: done)
        case .swift:
            // Swift scripts need the Command Line Tools; the script goes in on standard input.
            System.run("/usr/bin/swift", ["-"], input: script, env: env, timeout: max(t, 120), completion: done)
        }
    }

    /// Keyboard and mouse blocked while a run asks for it; always released when the run ends (H-A5.200).
    func setInputBlocked(_ on: Bool, by r: MacroRun) {
        guard let c = controller else { return }
        if on {
            macros.blockedBy = r.id
            c.host.swallowAll = true
            c.host.swallowMouse = true
            if System.selfTest { System.record("input blocked") }
        } else {
            macros.blockedBy = nil
            c.host.swallowAll = false
            c.host.swallowMouse = false
            if System.selfTest { System.record("input unblocked") }
        }
    }
}

// MARK: - Conditions read from the Mac

final class MacWorld: MacroWorld {
    unowned let runner: ActionRunner
    let run: MacroRun?
    init(_ runner: ActionRunner, _ run: MacroRun?) { self.runner = runner; self.run = run }

    func variable(_ name: String) -> String? { runner.lookup(name, run) }
    func expand(_ s: String) -> String { MacroText.expand(s, runner.variables(run)) }
    func clipboard() -> (text: String?, image: Bool, files: Bool) {
        if System.selfTest { return (System.clipboardText, System.testClipboardImage, false) }
        let pb = NSPasteboard.general
        let types = pb.types ?? []
        return (pb.string(forType: .string), types.contains(.tiff) || types.contains(.png), types.contains(.fileURL))
    }
    func fileKind(_ path: String) -> FileKind? {
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &dir) else { return nil }
        return dir.boolValue ? .folder : .file
    }
    func volumes() -> [String] {
        if System.selfTest { return System.testVolumes }
        return (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []).map(\.lastPathComponent)
    }
    func keyDown(_ k: KeyID) -> Bool {
        guard let c = k.code else { return false }
        if System.selfTest { return System.testKeysDown.contains(c) }
        return CGEventSource.keyState(.combinedSessionState, key: c)
    }
    func heldModifiers() -> Mods { System.heldModifiers }
    func mouseButtonDown(_ b: Int) -> Bool {
        if System.selfTest { return System.testMouseDown.contains(b) }
        return CGEventSource.buttonState(.combinedSessionState, button: CGMouseButton(rawValue: UInt32(b)) ?? .left)
    }
    func isRunning(_ item: UUID) -> Bool { runner.isRunning(item) }
    var lastFailed: Bool { run?.lastFailed ?? false }
    func uiElement(_ t: UIElementTest) -> UIElementState { System.elementState(t) }
    func pixel(_ t: PixelTest) -> String? { System.pixelColour(t.point) }
    func screenText(_ area: CGRect?) -> String? { System.screenTextSync(area) }
    func script(_ k: ScriptKind, _ s: String) -> Bool { System.scriptSaysYes(k, expand(s)) }
    func context(_ c: ConditionItem) -> Bool {
        guard let ctl = runner.controller else { return false }
        let doc = ctl.model.doc
        return ConditionEvaluator(reader: ctl.host.reader, press: nil, timeoutMs: doc.settings.context.conditionTimeoutMs, appGroups: doc.appGroups).check(c)
    }
    func frontWindowTitle() -> String {
        runner.controller?.windowManager.sys.frontWindow()?.title ?? ""
    }
}
