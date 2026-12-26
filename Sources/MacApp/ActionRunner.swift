import AppKit
import HotkeyCore

/// Runs an item's actions in order, one after another, honouring delays, held modifiers and what to do when the
/// item is set off again while still running (H-A5.1–H-A5.6, H-A1.48, H-A1.49).
final class ActionRunner {
    let model: AppModel
    /// Set by the controller.
    var setHotkeys: ((Action.HotkeysSwitch, Int) -> Void)?
    var lockKeyboard: (() -> Void)?
    var runOther: ((UUID) -> Void)?
    var fireShortcut: ((Combo) -> Void)?
    /// Mode, virtual key, caps word and sequence calls go to the engine (M4).
    var engineCall: ((@escaping (Engine, TimeInterval) -> [EngineCommand]) -> Void)?
    var lastTypedKey: (() -> Combo?)?
    /// Cheat sheet, palettes, run by name, key viewer and presenter (M6); returns an error to show, or nil.
    var discover: ((Action, Item) -> String?)?
    /// Window commands (M7); returns an error to show, or nil.
    var window: ((WindowCommand, WindowTarget) -> String?)?
    /// The controller, for snippets (M8).
    weak var controller: AppController?
    /// How each running snippet was set off (M8).
    private var snippetContext: [UUID: SnippetRunContext] = [:]
    let history = AppHistory()
    /// Variables, slots, semaphores and running macros (M11).
    let macros = MacroState()
    /// The last item run, for "repeat the last action" (H-A1.28).
    private var lastRun: Item?
    /// Which action runs next for items that cycle (H-A5.208).
    private var cycleIndex: [UUID: Int] = [:]
    /// Keys held, notices shown and macros running until the trigger is released (H-A3.27, H-A5.51, H-A5.177).
    private var heldUntilRelease: [UUID: [Synth]] = [:]
    private var hudUntilRelease: Set<UUID> = []
    private var releasedItems: Set<UUID> = []
    private var running: [UUID: Int] = [:]
    private var queued: [UUID: Int] = [:]

    init(model: AppModel) { self.model = model }

    func isRunning(_ id: UUID) -> Bool { (running[id] ?? 0) > 0 }

    /// Runs an item because its trigger fired (or "Try now" was pressed).
    /// A value passed from Run by Name: fills {query} and {selection} for that run (H-A5.188).
    private var passedValue: String?

    func run(_ item: Item, key: KeyID? = nil, tryNow: Bool = false, value: String? = nil, snippet: SnippetRunContext? = nil, vars: [String: String] = [:]) {
        if value != nil { passedValue = value }
        if let snippet { snippetContext[item.id] = snippet }
        if isRunning(item.id) {
            switch item.options.concurrency {
            case .ignore: model.add(.info, String(format: L("“%@” is still running; the new press was ignored."), item.name)); return
            case .queue: queued[item.id, default: 0] += 1; return
            case .parallel: break
            }
        }
        running[item.id, default: 0] += 1
        if !tryNow { model.noteUsed(item.id) }
        model.add(.fired, item.name + (key.map { " (\($0.glyph))" } ?? ""))
        if item.options.showHUD ?? model.doc.settings.hudForAll {
            Feedback.shared.hud(item.options.hudTitle.isEmpty ? item.name : item.options.hudTitle, model: model)
        }
        var steps = item.actions.filter(\.enabled).map(\.action)
        if !steps.contains(where: { if case .repeatLast = $0 { return true }; return false }) { lastRun = item }
        releasedItems.remove(item.id)
        // Cycling: each press runs the next action only (H-A5.208).
        if item.options.cycle, !steps.isEmpty {
            let i = (cycleIndex[item.id] ?? 0) % steps.count
            cycleIndex[item.id] = i + 1
            steps = [steps[i]]
        }
        let run = MacroRun(item: item)
        run.vars = macroStartVars(item, key: key, value: value, extra: vars)
        if let snippet { run.vars["Typed"] = snippet.match; for (i, c) in snippet.captures.enumerated() { run.vars["Match\(i + 1)"] = c } }
        register(run)
        prepareInput(item, run) { [weak self] in
            guard let self else { return }
            if item.options.concurrentSteps, steps.count > 1 {
                self.stepAll(steps, run: run) { [weak self] in self?.finished(item, run) }
            } else {
                self.step(steps[...], run: run) { [weak self] in self?.finished(item, run) }
            }
        }
    }

    /// The trigger of a running or finished item was released (from the engine's `.released`).
    func triggerReleased(_ id: UUID) {
        releasedItems.insert(id)
        controller?.mouse?.released(id)
        if let held = heldUntilRelease.removeValue(forKey: id), !held.isEmpty {
            System.post(held.reversed().map { Synth(.up, $0.key, []) })
        }
        if hudUntilRelease.remove(id) != nil { Feedback.shared.hideHUD() }
    }

    /// Runs one action on its own ("Try" on an action row, H-A5.5).
    func tryAction(_ a: Action, in item: Item) {
        step([a][...], run: MacroRun(item: item)) {}
    }

    /// What an advanced remap turns a key into: run at once, with the modifiers as they are.
    func runRemap(_ a: Action) {
        var it = Item(name: L("Key remap"), group: UUID())
        it.options.heldModifiers = .keep
        step([a][...], run: MacroRun(item: it)) {}
    }

    /// Keys an item pressed down and didn't release are released when it ends (H-A2.23).
    private var heldByItem: [UUID: [Synth]] = [:]

    private func finished(_ item: Item, _ r: MacroRun) {
        unregister(r)
        passedValue = nil
        // An ending not typed yet (the text step failed or was skipped) still goes in.
        if let ctx = snippetContext.removeValue(forKey: item.id), !ctx.after.isEmpty { System.type(ctx.after) }
        if let held = heldByItem.removeValue(forKey: item.id), !held.isEmpty {
            System.post(held.reversed().map { Synth(.up, $0.key, []) })
        }
        running[item.id, default: 1] -= 1
        if let n = queued[item.id], n > 0, let fresh = model.item(item.id) {
            queued[item.id] = n - 1
            run(fresh)
        }
    }

    // MARK: Steps

    func step(_ rest: ArraySlice<Action>, run r: MacroRun, done: @escaping () -> Void) {
        let item = r.item
        // Stopping, leaving a loop, returning or an error unwinds the step lists (M11).
        guard let a = rest.first, r.signal == nil else { return done() }
        // The debugger holds each step until Step is pressed (H-A5.206).
        if macros.runs[r.id] != nil, r.waitsForStep(model) { return r.hold { [weak self] in self?.step(rest, run: r, done: done) } }
        r.note(a)
        // Only hotkey runs show in the Macros window (not remaps or Try This Action).
        if macros.runs[r.id] != nil { MacroMonitor.shared.update(r) }
        let delay = item.options.stepDelayMs
        let next = { [weak self] in
            guard let self else { return }
            let go = { self.step(rest.dropFirst(), run: r, done: done) }
            if System.selfTest { go() }
            else if delay > 0, rest.count > 1, !a.isMacroStructure { DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay), execute: go) }
            else { DispatchQueue.main.async(execute: go) }
        }
        let fail: (String) -> Void = { [weak self] why in
            guard let self else { return }
            r.lastFailed = true
            self.model.add(.failed, "\(item.name): \(why)")
            // Inside Try the error goes to its On Error steps; otherwise as the settings say (H-A5.7, H-A11.34).
            if r.tryDepth == 0 {
                switch self.model.doc.settings.macros.failure {
                case .log: if self.model.doc.settings.notifyOnFailure { System.notify(title: item.name, body: why) }
                case .notify: System.notify(title: item.name, body: why)
                case .dialog:
                    let answer = System.ask(String(format: L("“%@” stopped"), item.name), info: why, buttons: [L("Stop"), L("Edit…"), L("Go On")], style: .warning)
                    if answer == 2 { return next() }
                    if answer == 1 { self.controller?.windows.showMain(); self.model.selectedItem = item.id }
                }
            }
            r.signal = .error(why)
            done()  // a failing step stops the list
        }
        // Keys can't reach apps under Secure Input: say so instead of failing silently (H-A5.47).
        if a.sendsKeys, System.secureInput().on {
            return fail(String(format: L("Secure Input is on in %@, so keys can't be sent."), System.secureInput().app?.localizedName ?? System.testSecureInput ?? L("another app")))
        }
        resolveTokens(for: a) { [weak self] values in
            guard let self else { return }
            let go = {
                // Caps Lock off while keys are sent, so letters arrive as asked; back on afterwards (H-A5.45).
                let capsOff = a.sendsKeys && self.model.doc.settings.remap.capsLockOffWhileSending && System.lockState(.capsLock)
                if capsOff { System.setLock(.capsLock, .off) }
                let after = { if capsOff { System.setLock(.capsLock, .on) } }
                self.perform(a, item: item, run: r, tokens: values, next: { after(); next() }, fail: { after(); fail($0) })
            }
            if a.sendsKeys { self.whenModifiersFree(item, go) } else { go() }
        }
    }

    /// Text fields of an action that may hold tokens.
    private func texts(_ a: Action) -> [String] {
        switch a {
        case .typeText(let t), .pasteText(let t), .speak(let t): return [t]
        case .insertSnippet(let s): return [s.text]
        case .openURL(let u, _, _): return [u]
        case .webSearch: return ["{query}"]
        case .openFile(let p, _): return [p]
        case .runShell(let s), .appleScript(let s), .javaScript(let s): return [s.script]
        case .runShortcut(_, let i): return [i]
        case .showHUD(let t, _): return [t]
        case .notify(let t, let x, let s, _): return [t, x, s]
        case .runService: return ["{selection}"]
        default: return []
        }
    }

    private func resolveTokens(for a: Action, _ done: @escaping ([Tokens: String]) -> Void) {
        let used = texts(a).reduce(into: Set<Tokens>()) { $0.formUnion(Tokens.used(in: $1)) }
        guard !used.isEmpty else { return done([:]) }
        var v: [Tokens: String] = [:]
        let now = Date()
        v[.date] = now.formatted(date: .abbreviated, time: .omitted)
        v[.time] = now.formatted(date: .omitted, time: .shortened)
        v[.datetime] = now.formatted(date: .abbreviated, time: .shortened)
        v[.frontapp] = System.frontApp?.localizedName ?? ""
        v[.clipboard] = System.clipboardText ?? ""
        if let p = passedValue {
            v[.selection] = p; v[.query] = p
            done(v)
        } else if used.contains(.selection) || used.contains(.query) {
            System.copySelection { sel in
                v[.selection] = sel ?? ""
                v[.query] = (sel?.isEmpty == false ? sel : System.clipboardText) ?? ""
                done(v)
            }
        } else {
            done(v)
        }
    }

    // MARK: Performing

    func perform(_ a: Action, item: Item, run r: MacroRun, tokens v: [Tokens: String], next: @escaping () -> Void, fail: @escaping (String) -> Void) {
        // Tokens, then variables (quoted the same way for scripts) (M11).
        func ex(_ s: String, _ q: Tokens.Quoting = .none) -> String {
            // Macro steps read tokens as variables ({clipboard}, {date}, {input}…), so unknown names stay as typed.
            let isMacro: Bool = { if case .macro = a { return true }; return false }()
            let t = isMacro ? s : Tokens.expand(s, v, quoting: q)
            guard t.contains("{") else { return t }
            return MacroText.expand(t, variables(r).mapValues { Tokens.quote($0, q) })
        }
        func check(_ err: String?) { if let err { fail(err) } else { next() } }

        switch a {
        // Apps
        case .openApp(let app, let o):
            guard !app.bundleID.isEmpty || app.path != nil else { return fail(L("No app chosen.")) }
            if let running = System.runningApp(app), !o.newInstance {
                if running.isActive {
                    switch o.ifFront {
                    case .hide: System.appAction(.hide, running)
                    case .cycleWindows: System.cycleWindows(running)
                    case .nothing: break
                    }
                    return next()
                }
                System.appAction(.show, running); return next()
            }
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) ?? app.path.map({ URL(fileURLWithPath: $0) }) ?? (System.selfTest ? URL(fileURLWithPath: "/Applications/\(app.name).app") : nil) else {
                return fail(String(format: L("“%@” isn't installed."), app.name))
            }
            System.openApp(at: url, options: o, completion: check)
        case .appCommand(let target, let verb):
            let app: NSRunningApplication?
            switch target {
            case .front: app = System.frontApp
            case .underPointer: app = System.appUnderPointer()
            case .app(let r): app = System.runningApp(r)
            }
            if System.selfTest { System.record("app \(verb.rawValue) \(target.label)"); return next() }
            guard let app else {
                if case .app(let ref) = target, verb == .show { return perform(.openApp(ref, OpenAppOptions()), item: item, run: r, tokens: v, next: next, fail: fail) }
                return verb == .hide || verb == .quit ? next() : fail(String(format: L("%@ isn't running."), target.label))
            }
            if verb == .forceQuit || verb == .quitOthers {
                let msg = verb == .forceQuit ? String(format: L("Force quit %@? Unsaved changes are lost."), app.localizedName ?? "") : L("Quit all other apps?")
                guard System.ask(msg, buttons: [L("Quit"), L("Cancel")], style: .warning) == 0 else { return next() }
            }
            System.appAction(verb, app); next()
        case .switchApp(let s):
            if System.selfTest { System.record("switch \(s.rawValue)"); return next() }
            guard let app = s == .previous ? history.previous() : history.next() else { return next() }
            app.unhide(); app.activate(); next()

        // Files and web
        case .openFile(let p, let with):
            let path = (ex(p) as NSString).expandingTildeInPath
            guard !path.isEmpty else { return fail(L("No file chosen.")) }
            guard System.selfTest || FileManager.default.fileExists(atPath: path) else { return fail(String(format: L("“%@” doesn't exist."), p)) }
            System.open([URL(fileURLWithPath: path)], with: with, background: false, completion: check)
        case .openFinderSelection(let with):
            let (out, err) = System.appleScript("tell application \"Finder\" to set s to selection as alias list\nset r to \"\"\nrepeat with f in s\nset r to r & POSIX path of f & linefeed\nend repeat\nreturn r")
            if let err { return fail(err) }
            let paths = (out ?? "").split(separator: "\n").map { URL(fileURLWithPath: String($0)) }
            guard !paths.isEmpty || System.selfTest else { return fail(L("Nothing is selected in the Finder.")) }
            System.open(paths, with: with, background: false, completion: check)
        case .openURL(let u, let with, let bg):
            let s = ex(u.trimmingCharacters(in: .whitespaces), .url)
            guard let url = URL(string: s), url.scheme != nil else { return fail(String(format: L("“%@” isn't a web address."), u)) }
            System.open([url], with: with, background: bg, completion: check)
        case .webSearch(let template):
            let q = v[.query] ?? ""
            guard !q.isEmpty else { return fail(L("Nothing to search for: select some text or copy it first.")) }
            guard let url = URL(string: Tokens.expand(template, [.query: q], quoting: .url)) else { return fail(L("The search address isn't valid.")) }
            System.open([url], with: nil, background: false, completion: check)
        case .openSettingsPane(let id):
            guard let url = SettingsPanes.url(id) else { return fail(L("Unknown settings pane.")) }
            System.open([url], with: nil, background: false, completion: check)
        case .setDefaultBrowser(let app):
            guard !app.bundleID.isEmpty else { return fail(L("No browser chosen.")) }
            System.setDefaultBrowser(app, completion: check)

        // Menus and services
        case .menuItem(let path, let app):
            guard !path.isEmpty else { return fail(L("No menu item chosen.")) }
            if let app {
                guard let r = System.runningApp(app) else {
                    if System.selfTest { return check(System.pressMenu(path, in: nil)) }
                    return fail(String(format: L("%@ isn't running."), app.name))
                }
                r.activate()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { check(System.pressMenu(path, in: r)) }
            } else {
                check(System.pressMenu(path, in: System.frontApp))
            }
        case .contextMenu:
            System.rightClickAtPointer(); next()
        case .runService(let name):
            let sel = v[.selection] ?? ""
            System.performService(name, text: sel) ? next() : fail(String(format: L("The service “%@” didn't run. Check its name in the Services menu."), name))

        // Keys and text
        case .pressKeys(var k):
            k.keys.removeAll { $0.isBlank }   // slots added but never recorded
            guard !k.keys.isEmpty else { return fail(L("No keys chosen.")) }
            var synths: [Synth] = []
            if k.phase == .whileHeld {
                // Held down until the trigger is released (H-A3.27).
                let downs = k.keys.map { Synth(.down, $0.key, $0.mods.concrete) }
                if releasedItems.contains(item.id) { System.post(downs + downs.reversed().map { Synth(.up, $0.key, []) }); return next() }
                heldUntilRelease[item.id, default: []] += downs
                System.post(downs); return next()
            }
            if k.phase == .down { heldByItem[item.id, default: []] += k.keys.map { Synth(.down, $0.key, []) } }
            if k.phase == .up { heldByItem[item.id]?.removeAll { s in k.keys.contains { $0.key == s.key } } }
            for _ in 0..<max(1, k.count) {
                for c in k.keys {
                    if k.phase != .up { synths.append(Synth(.down, c.key, c.mods.concrete)) }
                    if k.phase != .down { synths.append(Synth(.up, c.key, c.mods.concrete)) }
                }
            }
            if let target = k.toApp {
                guard let app = System.runningApp(target) ?? (System.selfTest ? NSRunningApplication.current : nil) else { return fail(String(format: L("%@ isn't running."), target.name)) }
                System.post(synths, toPID: System.selfTest ? 0 : app.processIdentifier); return next()
            }
            if k.gapMs == 0 && k.holdMs == 0 || System.selfTest { System.post(synths); return next() }
            postSlowly(synths[...], gap: k.gapMs, hold: k.holdMs, done: next)
        case .modifierKeys(let m, let p):
            switch p {
            case .down:
                let downs = KeyCodes.modifierKind.compactMap { m.concrete.contains($0.value.1) ? Synth(.down, .code($0.key), m.concrete) : nil }
                heldByItem[item.id, default: []] += downs
                System.post(downs)
            case .up: System.post(KeyCodes.modifierKind.compactMap { m.concrete.contains($0.value.1) ? Synth(.up, .code($0.key), []) : nil })
            case .releaseAll: System.post(System.heldModifiers.union([.leftCommand, .leftShift, .leftOption, .leftControl]).releaseEvents)
            }
            next()
        case .insertSnippet(let s):
            guard let c = controller else { return fail(L("Not available.")) }
            let ctx = snippetContext[item.id]
            // The ending is typed with the first text only.
            if ctx != nil { snippetContext[item.id]?.after = "" }
            SnippetInserter.insert(s, item: item, tokens: v, context: ctx, c: c, done: next, fail: fail)
        case .clipboardChange(let ch):
            ClipboardTools.apply(ch, done: check)
        case .snippetTool(let t):
            guard let c = controller else { return fail(L("Not available.")) }
            check(SnippetTools.run(t, c))
        case .pointer(let p):
            guard let c = controller else { return fail(L("Not available.")) }
            c.mouse.perform(p, item: item, done: check)
        case .switcher(let a):
            guard let c = controller else { return fail(L("Not available.")) }
            check(c.switcher.run(a, item: item))
        case .macro(let m):
            macro(m, run: r, ex: { ex($0) }, next: next, fail: fail)
        case .keyClick(let k):
            guard let c = controller else { return fail(L("Not available.")) }
            check(c.keyClick.run(k))
        case .app(let a):
            guard let c = controller else { return fail(L("Not available.")) }
            check(c.runApp(a))
        case .typeText(let t):
            System.type(ex(t)); next()
        case .pasteText(let t):
            System.paste(ex(t)); next()
        case .macShortcut(let id):
            let (combo, why) = MacShortcuts.keys(id, stored: System.symbolicHotkeys())
            guard let combo else { return fail(why ?? "") }
            System.post([Synth(.down, combo.key, combo.mods.concrete), Synth(.up, combo.key, combo.mods.concrete)]); next()
        case .desktop(let n):
            perform(.macShortcut(117 + max(1, min(n, 9))), item: item, run: r, tokens: v, next: next, fail: fail)

        // Keyboard (M3)
        case .setRemap(let f, let t):
            model.setActionRemap(from: f, to: t); next()
        case .resetActionRemaps:
            model.resetActionRemaps(); next()
        case .lockKey(let k, let ch):
            System.setLock(k, ch) ? next() : fail(String(format: L("Couldn't change %@."), k.label))
        case .capsLight(let sw):
            check(System.setCapsLight(sw))
        case .functionKeys(let sw):
            let on = sw == .toggle ? !System.functionKeysStandard : sw == .on
            check(System.setFunctionKeysStandard(on))
            Feedback.shared.hud(on ? L("F-keys: standard function keys") : L("F-keys: special keys"), model: model)
        // Advanced keys (M4)
        case .mode(let id, let change):
            guard model.doc.group(id) != nil else { return fail(L("That mode no longer exists.")) }
            engineCall? { e, t in e.setMode(id, change, time: t) }
            next()
        case .repeatLast(let what):
            if what == .key {
                guard let c = lastTypedKey?() else { return fail(L("No key typed yet.")) }
                System.post([Synth(.down, c.key, c.mods.concrete), Synth(.up, c.key, c.mods.concrete)]); next()
            } else {
                guard let last = lastRun, let fresh = model.item(last.id) else { return fail(L("No action has run yet.")) }
                next()
                run(fresh)
            }
        case .capsWord(let sw):
            engineCall? { e, t in e.setCapsWord(sw, time: t) }
            next()
        case .resetSequences:
            engineCall? { e, _ in e.resetSequences() }
            next()
        case .virtualKey(let name, let change):
            guard !name.isEmpty else { return fail(L("No virtual key named.")) }
            engineCall? { e, t in
                var out = e.setVirtualKey(name, change == .tap ? .press : change, time: t)
                if change == .tap { out += e.setVirtualKey(name, .release, time: t) }
                return out
            }
            next()
        case .keyMacro(let m):
            guard !m.steps.isEmpty else { return fail(L("The macro has no keys.")) }
            runMacro(m, item: item, startCount: model.keyDownCount, done: next)
        case .command(let c):
            let k = c.combo
            System.post([Synth(.down, k.key, k.mods.concrete), Synth(.up, k.key, k.mods.concrete)]); next()

        // Scripts
        case .runShell(let s):
            let script = ex(s.script, .shell)
            guard !script.trimmingCharacters(in: .whitespaces).isEmpty else { return fail(L("No command written.")) }
            let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
            runScript(s, item: item, next: next, fail: fail) { finish in System.run(shell, ["-lc", script], completion: finish) }
        case .javaScript(let s):
            let script = ex(s.script, .appleScript)
            runScript(s, item: item, next: next, fail: fail) { finish in System.run("/usr/bin/osascript", ["-l", "JavaScript", "-e", script], completion: finish) }
        case .appleScript(let s):
            let script = ex(s.script, .appleScript)
            let (out, err) = System.appleScript(script)
            if let err { return fail(err) }
            deliver(out ?? "", s.output, item: item); next()
        case .runShortcut(let name, let input):
            guard !name.isEmpty else { return fail(L("No shortcut chosen.")) }
            let i = ex(input)
            System.run("/usr/bin/shortcuts", ["run", name] + (i.isEmpty ? [] : ["--input-path", "-"]), input: i.isEmpty ? nil : i, timeout: 300) { status, out in
                status == 0 ? next() : fail(String(format: L("The shortcut “%@” failed: %@"), name, String(out.prefix(300))))
            }
        case .automator(let p):
            let path = (p as NSString).expandingTildeInPath
            guard !path.isEmpty else { return fail(L("No workflow chosen.")) }
            System.run("/usr/bin/automator", [path], timeout: 600) { status, out in
                status == 0 ? next() : fail(String(format: L("The workflow failed: %@"), String(out.prefix(300))))
            }

        // System
        case .system(let c):
            system(c, item: item, next: next, fail: fail)
        case .setVolume(let p):
            check(System.setVolume(p))
        case .audioDevice(let ch):
            switch ch.kind {
            case .output, .input: check(System.setDefaultAudio(ch.device, input: ch.kind == .input))
            case .toggleMicMute:
                guard let muted = System.toggleMicMute() else { return fail(L("The microphone can't be muted by apps.")) }
                Feedback.shared.hud(muted ? L("Microphone muted") : L("Microphone on"), model: model); next()
            }
        case .music(let m):
            let verb: String
            switch m {
            case .playPause: verb = "playpause"
            case .play: verb = "play"
            case .pause: verb = "pause"
            case .stop: verb = "stop"
            case .next: verb = "next track"
            case .previous: verb = "previous track"
            case .volumeUp: verb = "set sound volume to (sound volume + 10)"
            case .volumeDown: verb = "set sound volume to (sound volume - 10)"
            }
            check(System.appleScript("tell application \"Music\" to \(verb)").1)
        case .inputSource(let id):
            check(System.selectInputSource(id))
        case .keepAwake(let minutes):
            let on = System.keepAwake(minutes: minutes)
            Feedback.shared.hud(on ? (minutes > 0 ? String(format: L("Staying awake for %d min"), minutes) : L("Staying awake")) : L("Normal sleep again"), model: model)
            next()
        case .wifi(let s):
            check(System.wifi(s))

        // Feedback
        case .showHUD(let t, let style):
            let text = ex(t).isEmpty ? item.name : ex(t)
            switch style {
            case .large: Feedback.shared.largeType(text)
            case .normal: Feedback.shared.hud(text, model: model)
            case .whileHeld:
                // Shown until the trigger is released (H-A5.177).
                if !releasedItems.contains(item.id) {
                    hudUntilRelease.insert(item.id)
                    Feedback.shared.hud(text, model: model, seconds: .infinity)
                }
            }
            next()
        case .notify(let t, let x, let s, let sound):
            System.notify(title: ex(t).isEmpty ? item.name : ex(t), subtitle: ex(s), body: ex(x), sound: sound); next()
        case .playSound(let s):
            check(System.playSound(s))
        case .speak(let t):
            let text = ex(t)
            guard !text.isEmpty else { return fail(L("Nothing to say: the text is empty.")) }
            System.speak(text); next()

        // Control
        case .delay(let ms):
            if System.selfTest { System.record("wait \(ms)"); return next() }
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(max(0, ms))) { next() }
        case .hotkeysOnOff(let s, let seconds):
            setHotkeys?(s, seconds); next()
        case .setEnabled(let id, let isGroup, let sw):
            if isGroup {
                guard model.doc.group(id) != nil else { return fail(L("That group no longer exists.")) }
                model.updateGroup(id) { g in g.enabled = sw == .toggle ? !g.enabled : sw == .on }
            } else {
                guard model.item(id) != nil else { return fail(L("That hotkey no longer exists.")) }
                model.updateItem(id) { it in it.enabled = sw == .toggle ? !it.enabled : sw == .on }
            }
            next()
        case .runItem(let id):
            guard id != item.id else { return fail(L("A hotkey can't run itself.")) }
            guard model.item(id) != nil else { return fail(L("That hotkey no longer exists.")) }
            runOther?(id); next()
        case .fireShortcut(let c):
            guard !c.isBlank else { return fail(L("No shortcut chosen.")) }
            fireShortcut?(c); next()
        case .reloadSettings:
            model.reload(); next()
        case .passThrough:
            next()  // the engine handles it through the item's pass-through option
        case .cheatSheet, .runByName, .palette, .palettes, .appShortcutsMenu, .keyViewer, .presenter:
            check(discover?(a, item) ?? L("Not available."))
        case .window(let c, let t):
            check(window?(c, t) ?? L("Not available."))
        }
    }

    // MARK: System commands

    private func system(_ c: SystemCommand, item: Item, next: @escaping () -> Void, fail: @escaping (String) -> Void) {
        func check(_ err: String?) { if let err { fail(err) } else { next() } }
        if c.confirms {
            guard System.ask(String(format: L("%@ now?"), c.label.replacingOccurrences(of: "…", with: "")), buttons: [L("Continue"), L("Cancel")], style: .warning) == 0 else { return next() }
        }
        if let (key, mods) = c.mediaKey {
            System.postMedia(key, down: true, mods: mods); System.postMedia(key, down: false, mods: mods); return next()
        }
        if let k = c.keys {
            System.post([Synth(.down, k.key, k.mods.concrete), Synth(.up, k.key, k.mods.concrete)]); return next()
        }
        switch c {
        case .sleep:
            // Wait a moment so releasing the hotkey doesn't wake the Mac again (H-A5.109).
            if System.selfTest { System.run("/usr/bin/pmset", ["sleepnow"]) { _, _ in } }
            else { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { System.run("/usr/bin/pmset", ["sleepnow"]) { _, _ in } } }
            next()
        case .displaySleep:
            System.run("/usr/bin/pmset", ["displaysleepnow"]) { s, o in s == 0 ? next() : fail(o) }
        case .screenSaver:
            check(System.openSystemApp(["/System/Library/CoreServices/ScreenSaverEngine.app"]))
        case .logOut: check(System.appleScript("tell application \"loginwindow\" to «event aevtrlgo»").1)
        case .restart: check(System.appleScript("tell application \"loginwindow\" to «event aevtrrst»").1)
        case .shutDown: check(System.appleScript("tell application \"loginwindow\" to «event aevtrsdn»").1)
        case .launchpad:
            let (k, _) = MacShortcuts.keys(160, stored: System.symbolicHotkeys())
            if let k { System.post([Synth(.down, k.key, k.mods.concrete), Synth(.up, k.key, k.mods.concrete)]); return next() }
            check(System.openSystemApp(["/System/Applications/Launchpad.app", "/System/Applications/Apps.app"]))
        case .notificationCenter:
            let (k, _) = MacShortcuts.keys(163, stored: System.symbolicHotkeys())
            if let k { System.post([Synth(.down, k.key, k.mods.concrete), Synth(.up, k.key, k.mods.concrete)]); return next() }
            check(System.pressMenuExtra(bundleID: "com.apple.controlcenter", identifier: "com.apple.menuextra.clock"))
        case .controlCenter:
            check(System.pressMenuExtra(bundleID: "com.apple.controlcenter", identifier: "com.apple.menuextra.controlcenter"))
        case .siri:
            check(System.openSystemApp(["/System/Applications/Siri.app"]))
        case .newFinderWindow:
            System.open([FileManager.default.homeDirectoryForCurrentUser], with: AppRef(bundleID: "com.apple.finder", name: "Finder"), background: false) { e in check(e) }
        case .emptyTrash:
            check(System.appleScript("tell application \"Finder\" to empty trash").1)
        case .toggleDarkMode, .darkModeOn, .darkModeOff:
            let value = c == .toggleDarkMode ? "not dark mode" : c == .darkModeOn ? "true" : "false"
            check(System.appleScript("tell application \"System Events\" to tell appearance preferences to set dark mode to \(value)").1)
        case .colorPicker:
            System.pickColor { [weak self] hex in
                guard let self else { return }
                if let hex { System.clipboardText = hex; Feedback.shared.hud(String(format: L("Copied %@"), hex), model: self.model) }
                next()
            }
        case .showColorPanel:
            System.showColorPanel(); next()
        case .keyboardCleaner:
            lockKeyboard?(); next()
        case .haptic:
            System.haptic(); next()
        default:
            if let id = c.macShortcut {
                let (k, why) = MacShortcuts.keys(id, stored: System.symbolicHotkeys())
                guard let k else { return fail(why ?? "") }
                System.post([Synth(.down, k.key, k.mods.concrete), Synth(.up, k.key, k.mods.concrete)]); return next()
            }
            fail(L("This command isn't available."))
        }
    }

    // MARK: Helpers

    /// Shell and JavaScript runs: wait for them (default) or let them run in the background.
    private func runScript(_ s: ScriptRun, item: Item, next: @escaping () -> Void, fail: @escaping (String) -> Void,
                           start: (@escaping (Int32, String) -> Void) -> Void) {
        let finish: (Int32, String) -> Void = { [weak self] status, out in
            guard let self else { return }
            let text = out.trimmingCharacters(in: .whitespacesAndNewlines)
            if status == 0 {
                self.deliver(text, s.output, item: item)
                if s.wait { next() }
            } else {
                let why = String(format: L("the script ended with status %d. %@"), status, String(text.prefix(300)))
                if s.wait { fail(why) } else { self.model.add(.failed, "\(item.name): \(why)") }
            }
        }
        start(finish)
        if !s.wait { next() }
    }

    /// What to do with a script's result.
    private func deliver(_ out: String, _ o: ScriptRun.Output, item: Item) {
        let text = out.trimmingCharacters(in: .whitespacesAndNewlines)
        switch o {
        case .ignore: if !text.isEmpty { model.add(.info, "\(item.name): \(text.prefix(300))") }
        case .hud: if !text.isEmpty { Feedback.shared.hud(String(text.prefix(200)), model: model) }
        case .notification: System.notify(title: item.name, subtitle: "", body: text, sound: false)
        case .copy: System.clipboardText = text
        case .type: System.type(text)
        }
    }

    /// Keys with millisecond delays; stops on the trigger's release or another key when asked; repeats while held
    /// (H-A5.51).
    private func runMacro(_ m: KeyMacro, item: Item, startCount: Int, done: @escaping () -> Void) {
        func cancelled() -> Bool {
            (m.cancelOnRelease && releasedItems.contains(item.id)) || (m.cancelOnOtherKey && model.keyDownCount > startCount)
        }
        func go(_ rest: ArraySlice<KeyMacro.Step>) {
            if cancelled() { System.record("macro stopped"); return done() }
            guard let s = rest.first else {
                if m.repeatWhileHeld && !releasedItems.contains(item.id) && !System.selfTest { return go(m.steps[...]) }
                return done()
            }
            let k = s.combo
            System.post([Synth(.down, k.key, k.mods.concrete), Synth(.up, k.key, k.mods.concrete)])
            if System.selfTest { return go(rest.dropFirst()) }
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(max(1, s.delayMs))) { go(rest.dropFirst()) }
        }
        go(m.steps[...])
    }

    private func postSlowly(_ rest: ArraySlice<Synth>, gap: Int, hold: Int, done: @escaping () -> Void) {
        guard let s = rest.first else { return done() }
        System.post([s])
        let wait = s.kind == .down ? hold : gap
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(wait)) { [weak self] in self?.postSlowly(rest.dropFirst(), gap: gap, hold: hold, done: done) }
    }

    /// Keys sent while the user still holds the trigger's modifiers would mix with them (⌃⌥ + typed text);
    /// wait up to 1.5 s for release, or release them first, as the item says (H-A1.48, H-A3.24).
    private func whenModifiersFree(_ item: Item, _ go: @escaping () -> Void) {
        let held = System.heldModifiers.subtracting([.capsLock, .fn])
        guard !held.isEmpty else { return go() }
        switch item.options.heldModifiers {
        case .keep: go()
        case .releaseFirst:
            System.post(held.releaseEvents)
            go()
        case .waitForRelease:
            if System.selfTest { System.record("wait for release"); return go() }
            let start = Date()
            func check() {
                if System.heldModifiers.subtracting([.capsLock, .fn]).isEmpty || Date().timeIntervalSince(start) > 1.5 { go() }
                else { DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(15), execute: check) }
            }
            check()
        }
    }
}

/// The order apps were last used in, for "previous app" and "next app" (H-A5.17, H-A5.18).
final class AppHistory {
    private var order: [pid_t] = []
    private var observer: NSObjectProtocol?

    func start() {
        guard observer == nil, !System.selfTest else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.activationPolicy == .regular,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            self?.order.removeAll { $0 == app.processIdentifier }
            self?.order.insert(app.processIdentifier, at: 0)
        }
    }

    private var live: [NSRunningApplication] {
        order.compactMap { NSRunningApplication(processIdentifier: $0) }.filter { !$0.isTerminated }
    }

    func previous() -> NSRunningApplication? { live.dropFirst().first }
    /// Running apps by most recent use (M10 switchers).
    var mru: [pid_t] { order }

    /// Cycles through running apps in Dock order.
    func next() -> NSRunningApplication? {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        guard !apps.isEmpty else { return nil }
        let i = apps.firstIndex { $0.isActive } ?? -1
        return apps[(i + 1) % apps.count]
    }
}

extension Mods {
    /// Key-up events for each held modifier key.
    var releaseEvents: [Synth] {
        KeyCodes.modifierKind.compactMap { code, v in contains(v.1) ? Synth(.up, .code(code), []) : nil }
    }
}
