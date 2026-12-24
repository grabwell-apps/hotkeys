import AppKit
import HotkeyCore

/// Answers the command-line tool over a local message port that only programs of this user on this Mac can reach
/// (M15: H-A11.52, H-A11.74, H-A5.57, H-A1.68, H-A3.18, H-A4.40, H-A10.43). AppleScript commands go through the same
/// `respond`. The self-test calls `respond` directly.
final class CLIService {
    unowned let c: AppController
    private var port: CFMessagePort?

    init(_ c: AppController) { self.c = c }

    static var portName: String { (Bundle.main.bundleIdentifier ?? "app.grabwell.hotkeys") + ".cli" }

    func start() {
        guard !System.selfTest, port == nil else { return }
        var ctx = CFMessagePortContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        var shouldFree: DarwinBoolean = false
        port = CFMessagePortCreateLocal(nil, Self.portName as CFString, { _, _, data, info in
            guard let info, let data else { return nil }
            let me = Unmanaged<CLIService>.fromOpaque(info).takeUnretainedValue()
            return Unmanaged.passRetained(me.handle(data as Data) as CFData)
        }, &ctx, &shouldFree)
        guard let port else { return c.model.add(.warning, L("The command-line tool can't reach the app: another copy may be running.")) }
        let src = CFMessagePortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
    }

    /// {"args": […], "cwd": "…"} → {"code": 0, "out": "…"}
    func handle(_ data: Data) -> Data {
        let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let args = o?["args"] as? [String] ?? []
        let cwd = o?["cwd"] as? String ?? NSHomeDirectory()
        let (code, out) = respond(args, cwd: cwd)
        return (try? JSONSerialization.data(withJSONObject: ["code": code, "out": out])) ?? Data()
    }

    func respond(_ args: [String], cwd: String, viaScript: Bool = false) -> (Int32, String) {
        let ship = c.model.doc.settings.ship
        guard ship.allowScripting else {
            return (5, c.ship.policy.on("DisableScripting") ? L("Scripting is turned off by your administrator.")
                                                             : L("Scripting is off: turn on “Allow AppleScript and the command line” in Settings ▸ App & Updates."))
        }
        switch CLIRequest.parse(args, cwd: cwd) {
        case .failure(let e): return (2, e.message)
        case .success(let r):
            // AppleScript is already guarded by macOS's own Automation permission; the tool needs the secret when set.
            if !viaScript, !ship.secret.isEmpty, r.secret != ship.secret, !(r.command == .help || r.command == .version) {
                return (4, L("Wrong or missing --key. Settings ▸ App & Updates has the secret."))
            }
            if !r.readOnly { c.model.add(.info, String(format: L("Command line: %@"), args.filter { $0 != r.secret }.joined(separator: " "))) }
            return respond(r)
        }
    }

    private func ok(_ s: String) -> (Int32, String) { (0, s) }
    private func fail(_ s: String) -> (Int32, String) { (1, s) }
    private func json(_ v: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: v, options: [.prettyPrinted, .sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }

    func respond(_ r: CLIRequest) -> (Int32, String) {
        let m = c.model
        let item = { (n: String) in URLCommand.item(named: n, in: m.doc) }
        let missing = { (n: String) in self.fail(String(format: L("No hotkey or snippet is called “%@”."), n)) }
        switch r.command {
        case .help: return ok(CLIRequest.usage)
        case .version: return ok(r.json ? json(["version": ShipController.appVersion]) : ShipController.appVersion)
        case .status:
            let on = m.doc.settings.hotkeysEnabled && !m.safeStart
            let d: [String: Any] = ["hotkeysEnabled": on, "profile": c.ship.activeProfile, "hotkeys": m.doc.items.count,
                                    "accessibility": m.accessibility, "listening": m.tapRunning, "version": ShipController.appVersion]
            if r.json { return ok(json(d)) }
            return ok("Hotkeys \(on ? "on" : "off") · profile \(c.ship.activeProfile) · \(m.doc.items.count) hotkeys · Accessibility \(m.accessibility ? "allowed" : "not allowed")")
        case .run(let n, let v):
            guard let it = item(n) else { return missing(n) }
            c.runner.run(it, value: v, vars: v.map { ["TriggerValue": $0] } ?? [:])
            return ok(String(format: L("Ran “%@”."), it.name))
        case .trigger(let n, let v):
            c.fireWhen(WhenEvent(.namedTrigger, text: n, values: ["TriggerValue": v ?? ""]))
            return ok(String(format: L("Trigger “%@” fired."), n))
        case .enable(let n), .disable(let n), .toggle(let n):
            guard let it = item(n) else { return missing(n) }
            let on: Bool
            switch r.command { case .enable: on = true; case .disable: on = false; default: on = !it.enabled }
            m.updateItem(it.id) { $0.enabled = on }
            return ok(String(format: on ? L("“%@” is on.") : L("“%@” is off."), it.name))
        case .hotkeys(let s):
            switch s {
            case .resume: c.setEnabled(true)
            case .pause: c.setEnabled(false)
            case .toggle: c.setEnabled(!(m.doc.settings.hotkeysEnabled && !m.safeStart))
            }
            return ok(m.doc.settings.hotkeysEnabled ? L("Hotkeys on.") : L("Hotkeys off."))
        case .set(let n, let v):
            guard MacroText.isName(n) else { return fail(L("Use letters, digits and _ in variable names.")) }
            c.runner.setVariable(n, v, keep: false, run: nil)
            return ok("")
        case .get(let n):
            guard let v = c.runner.lookup(n, nil) else { return fail(String(format: L("No variable called “%@”."), n)) }
            return ok(r.json ? json([n: v]) : v)
        case .list(let detailed):
            let items = m.doc.items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            if r.json {
                return ok(json(items.map { it -> [String: Any] in
                    var d: [String: Any] = ["name": it.name, "id": it.id.uuidString, "enabled": it.enabled,
                                            "group": m.doc.group(it.group)?.name ?? "", "triggers": it.triggers.filter(\.enabled).map(\.display)]
                    if detailed { d["actions"] = it.actions.map(\.action.summary); d["uses"] = it.useCount; d["notes"] = it.notes }
                    return d
                }))
            }
            return ok(items.map { it in
                var line = "\(it.enabled ? "●" : "○") \(it.name)"
                if !it.triggerSummary.isEmpty { line += "\t" + it.triggerSummary }
                if detailed {
                    line += "\t[\(m.doc.group(it.group)?.name ?? "")]"
                    line += "\t" + it.actions.map(\.action.summary).joined(separator: "; ")
                }
                return line
            }.joined(separator: "\n"))
        case .groups:
            let gs = m.doc.groups.map { g in (g.name.isEmpty ? L("Global") : g.name, g.enabled, m.doc.items(in: g.id).count) }
            if r.json { return ok(json(gs.map { ["name": $0.0, "enabled": $0.1, "hotkeys": $0.2] })) }
            return ok(gs.map { "\($0.1 ? "●" : "○") \($0.0) (\($0.2))" }.joined(separator: "\n"))
        case .type(let t):
            runSteps([.typeText(t)])
            return ok("")
        case .key(let k):
            guard let combos = ComboText.parse(k) else { return fail(String(format: L("“%@” isn't a key. Write it like cmd+shift+4 or ⌘⇧4."), k)) }
            runSteps([.pressKeys(KeySend(combos))])
            return ok("")
        case .virtualKey(let n, let ch):
            guard m.doc.virtualKeys.contains(where: { $0.name == n }) else { return fail(String(format: L("No virtual key is called “%@”."), n)) }
            c.host.engineCall { e, t in e.setVirtualKey(n, ch, time: t) }
            return ok("")
        case .settings(let pane):
            let tab = pane.flatMap { p in
                SettingsTab.allCases.first { $0.rawValue.lowercased() == p.lowercased() } ?? SettingsTab.allCases.first { $0.title.lowercased().hasPrefix(p.lowercased()) }
            }
            c.windows.showSettings(tab: tab)
            return ok("")
        case .edit(let n):
            guard let it = item(n) else { return missing(n) }
            c.windows.showMain()
            m.selectedItem = it.id
            return ok("")
        case .load(let p):
            if let why = c.ship.load(URL(fileURLWithPath: p)) { return fail(why) }
            return ok(String(format: L("Loaded %@. The previous settings are a revert point in Backups."), (p as NSString).lastPathComponent))
        case .merge(let p):
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: p)) else { return fail(String(format: L("Can't read %@."), p)) }
            guard let b = Store.decodeBundle(data) else { return fail(L("That file isn't a Grabwell Hotkeys export.")) }
            var n = 0
            m.change { n = Store.merge(b, into: &$0, keepTriggers: true, enable: false) }
            return ok(String(format: L("Added %d hotkeys, switched off."), n))
        case .profiles:
            c.ship.refreshProfiles()
            if r.json { return ok(json(["active": c.ship.activeProfile, "profiles": c.ship.profiles])) }
            return ok(c.ship.profiles.map { ($0 == c.ship.activeProfile ? "* " : "  ") + $0 }.joined(separator: "\n"))
        case .profile(let n):
            c.ship.refreshProfiles()
            guard let name = c.ship.profiles.first(where: { $0.caseInsensitiveCompare(n) == .orderedSame }) else {
                return fail(String(format: L("No profile is called “%@”."), n))
            }
            if let why = c.ship.switchProfile(name) { return fail(why) }
            return ok(String(format: L("Switched to profile “%@”."), name))
        case .devices:
            let kb = m.keyboards.map { "keyboard\t\($0.name)" + ($0.builtIn ? " (built-in)" : "") }
            let mice = MouseDevices.shared.list().map { "pointer\t\($0.name)" }
            let pads = (c.trackpad?.devices ?? []).map { "touch\t\($0.rawValue)" }
            if r.json { return ok(json(["keyboards": m.keyboards.map(\.name), "pointers": MouseDevices.shared.list().map(\.name), "touch": pads.map { String($0.dropFirst(6)) }])) }
            return ok((kb + mice + pads).joined(separator: "\n"))
        case .windows(let detailed):
            let list = windowList()
            if r.json {
                return ok(json(list.enumerated().map { i, e in ["number": i + 1, "app": e.app, "title": e.title, "minimized": e.minimized, "hidden": e.hidden] }))
            }
            return ok(list.enumerated().map { i, e in
                "\(i + 1)\t\(e.app)\t\(e.title)" + (detailed ? "\t\(e.minimized ? "minimized" : e.hidden ? "hidden" : "")\tpid \(e.pid)" : "")
            }.joined(separator: "\n"))
        case .focus(let q):
            let list = windowList()
            let pick = Int(q).flatMap { n in list.indices.contains(n - 1) ? list[n - 1] : nil }
                ?? list.first { $0.title.localizedCaseInsensitiveContains(q) } ?? list.first { $0.app.localizedCaseInsensitiveContains(q) }
            guard let e = pick else { return fail(String(format: L("No window matches “%@”."), q)) }
            c.switcher.activate(e, Self.windowsConfig)
            return ok(e.title)
        case .focusLast:
            guard let e = windowList().first(where: { $0.recency == 1 }) else { return fail(L("There's no earlier window.")) }
            c.switcher.activate(e, Self.windowsConfig)
            return ok(e.title)
        case .showSwitcher:
            var dummy = Item(name: "Command line", group: UUID())
            dummy.triggers = []
            if let err = c.switcher.run(.show(nil), item: dummy) { return fail(err) }
            return ok("")
        case .hideSwitcher:
            c.switcher.close()
            return ok("")
        case .backup(let p):
            if let why = c.ship.saveFullBackup(to: p.map { URL(fileURLWithPath: $0) }) { return fail(why) }
            return ok(p ?? m.store.backups.path)
        case .stats:
            let rows = UsageStats.rows(m.doc)
            let total = UsageStats.totalSeconds(m.doc)
            if r.json { return ok(json(["totalSecondsSaved": total, "items": rows.map { ["name": $0.name, "uses": $0.uses, "secondsSaved": $0.secondsSaved] }])) }
            return ok((rows.prefix(20).map { "\($0.uses)\t\($0.name)\t\(UsageStats.duration($0.secondsSaved))" }
                       + [String(format: L("Time saved in all: %@"), UsageStats.duration(total))]).joined(separator: "\n"))
        }
    }

    static let windowsConfig = SwitcherConfig(name: "Command line", kind: .windows, mods: [], key: .code(48))
    func windowList() -> [SwitcherEntry] { c.switcher.gather(Self.windowsConfig).sorted { $0.recency < $1.recency } }

    /// Keys and text from the command line run as a one-off hotkey, so variables and timing work as usual.
    private func runSteps(_ actions: [Action]) {
        var it = Item(name: L("Command line"), group: c.model.doc.globalGroup?.id ?? UUID())
        it.actions = actions.map { ActionStep($0) }
        c.runner.run(it, tryNow: true)
    }
}

// MARK: - AppleScript (H-A11.53, H-A1.68)

/// Turns an AppleScript command into the same arguments the command-line tool sends.
enum ScriptBridge {
    weak static var controller: AppController?

    static func args(verb: String, direct: String?, params: [String: Any]) -> [String] {
        var a = [verb]
        if let d = direct, !d.isEmpty {
            // "do command" takes a whole command line; split it the way a shell would for simple quoting.
            a = verb == "do" ? split(d) : a + [d]
        }
        if let v = params["value"] as? String { a += ["--value", v] }
        if let v = params["to"] as? String { a.append(v) }
        if verb == "list", params["detailed"] as? Bool == true { a.append("--detailed") }
        return a
    }

    /// `run "My hotkey" --value 'a b'` → ["run", "My hotkey", "--value", "a b"].
    static func split(_ s: String) -> [String] {
        var out: [String] = [], cur = "", quote: Character?
        var any = false
        for ch in s {
            if let q = quote {
                if ch == q { quote = nil } else { cur.append(ch) }
            } else if ch == "\"" || ch == "'" {
                quote = ch; any = true
            } else if ch == " " {
                if !cur.isEmpty || any { out.append(cur); cur = ""; any = false }
            } else { cur.append(ch) }
        }
        if !cur.isEmpty || any { out.append(cur) }
        return out
    }
}

class GHScriptCommand: NSScriptCommand {
    var verb: String { "" }
    override func performDefaultImplementation() -> Any? {
        guard let c = ScriptBridge.controller else { return nil }
        let a = ScriptBridge.args(verb: verb, direct: directParameter as? String, params: evaluatedArguments ?? [:])
        let (code, out) = c.cli.respond(a, cwd: NSHomeDirectory(), viaScript: true)
        if code != 0 {
            scriptErrorNumber = Int(code)
            scriptErrorString = out
            return nil
        }
        if verb == "list" { return out.split(separator: "\n").map { String($0.dropFirst(2).split(separator: "\t").first ?? "") } }
        return out
    }
}

@objc(GHRunCommand) final class GHRunCommand: GHScriptCommand { override var verb: String { "run" } }
@objc(GHEnableCommand) final class GHEnableCommand: GHScriptCommand { override var verb: String { "enable" } }
@objc(GHDisableCommand) final class GHDisableCommand: GHScriptCommand { override var verb: String { "disable" } }
@objc(GHToggleCommand) final class GHToggleCommand: GHScriptCommand { override var verb: String { "toggle" } }
@objc(GHTriggerCommand) final class GHTriggerCommand: GHScriptCommand { override var verb: String { "trigger" } }
@objc(GHSetVariableCommand) final class GHSetVariableCommand: GHScriptCommand { override var verb: String { "set" } }
@objc(GHGetVariableCommand) final class GHGetVariableCommand: GHScriptCommand { override var verb: String { "get" } }
@objc(GHListCommand) final class GHListCommand: GHScriptCommand { override var verb: String { "list" } }
@objc(GHTypeCommand) final class GHTypeCommand: GHScriptCommand { override var verb: String { "type" } }
@objc(GHKeysCommand) final class GHKeysCommand: GHScriptCommand { override var verb: String { "key" } }
@objc(GHProfileCommand) final class GHProfileCommand: GHScriptCommand { override var verb: String { "profile" } }
@objc(GHEditCommand) final class GHEditCommand: GHScriptCommand { override var verb: String { "edit" } }
@objc(GHDoCommand) final class GHDoCommand: GHScriptCommand { override var verb: String { "do" } }
