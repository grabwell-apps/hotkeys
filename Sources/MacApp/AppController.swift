import AppKit
import HotkeyCore
import SwiftUI

/// Owns the model, the engine host and the action runner, and turns engine commands into actions and windows.
final class AppController {
    let model: AppModel
    let host: EngineHost
    let runner: ActionRunner
    var windows: Windows!
    var status: StatusItem?
    var watcher: ConditionWatcher!
    var windowManager: WindowManager!
    var mouse: MouseController!
    var switcher: SwitcherController!
    /// "When…" triggers (M11).
    var when: WhenWatcher!
    var server: LocalServer!
    var groupMenus: GroupMenuBars!
    var trackpad: TrackpadController!
    var keyClick: KeyClickController!
    /// Updates, profiles, backups, sync and the rest of the shell (M15).
    var ship: ShipController!
    var cli: CLIService!
    /// Text from Services ▸ Run a Grabwell Hotkey on the Selection, for the hotkey picked next in Run by Name.
    var pendingServiceText: String?
    func serviceText(_ t: String) { pendingServiceText = t; RunByName.shared.show(self) }

    init(model: AppModel) {
        self.model = model
        host = EngineHost(model: model)
        runner = ActionRunner(model: model)
        model.onChange = { [weak self] in
            guard let self else { return }
            self.host.reload(); self.status?.refresh(); self.applyAppearance(); self.watcher?.reload(); self.windowManager?.reloadMonitors()
            self.mouseSettingsChanged()
            self.switcher?.settingsChanged()
            self.when?.reload()
            self.server?.reload()
            self.groupMenus?.reload()
            self.trackpad?.reload()
            self.ship?.settingsChanged()
            if !System.selfTest { SpotlightIndex.update(self.model); Palettes.shared.refresh(self) }
        }
        host.onCommand = { [weak self] c in self?.handle(c) }
        runner.setHotkeys = { [weak self] s, seconds in
            guard let self else { return }
            switch s {
            case .toggle: self.setEnabled(!self.model.doc.settings.hotkeysEnabled || self.model.safeStart)
            case .pause:
                self.setEnabled(false)
                // Paused for a while: back on by itself (H-A5.216).
                if seconds > 0 {
                    Feedback.shared.hud(String(format: L("Hotkeys paused for %d s"), seconds), model: self.model)
                    let token = UUID(); self.pauseToken = token
                    let resume = { [weak self] in if self?.pauseToken == token { self?.setEnabled(true) } }
                    if System.selfTest { resume() } else { DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds), execute: resume) }
                }
            case .resume: self.setEnabled(true)
            }
        }
        runner.lockKeyboard = { [weak self] in if let h = self?.host { KeyboardCleaner.shared.show(host: h) } }
        runner.runOther = { [weak self] id in if let it = self?.model.item(id) { self?.runner.run(it) } }
        runner.fireShortcut = { [weak self] c in self?.fireShortcut(c) }
        runner.engineCall = { [weak self] body in self?.host.engineCall(body) }
        runner.lastTypedKey = { [weak self] in self?.host.engine.lastTypedKey }
        runner.discover = { [weak self] a, _ in self?.discover(a) ?? L("Not available.") }
        runner.window = { [weak self] c, t in self?.windowManager.run(c, t) ?? L("Not available.") }
        runner.history.start()
        windows = Windows(controller: self)
        watcher = ConditionWatcher(controller: self)
        windowManager = WindowManager(model: model, system: System.selfTest ? FakeWindowSystem() : AXWindowSystem())
        windowManager.controller = self
        mouse = MouseController(self)
        host.mouse = mouse
        switcher = SwitcherController(self)
        when = WhenWatcher(controller: self)
        server = LocalServer(controller: self)
        groupMenus = GroupMenuBars(controller: self)
        trackpad = TrackpadController(controller: self)
        keyClick = KeyClickController(self)
        ship = ShipController(self)
        cli = CLIService(self)
        model.onReload = { [weak self] in self?.fireWhen(WhenEvent(.settingsReloaded)) }
        runner.controller = self
        host.engine.snippetAllowed = { [weak self] emoji in self.map { SnippetRunner.allowed(emoji: emoji, $0) } ?? false }
        host.onFrontAppChanged = { [weak self] in
            guard let self else { return }
            self.host.engine.snippetReset()
            self.host.ensureTap()
            self.watcher.check()
            Palettes.shared.frontAppChanged(self)
            self.windowManager.noteFocus()
        }
    }

    // MARK: URL commands (M8, H-A7.40)

    /// Runs or switches a hotkey or snippet from a script; says so when the name isn't found.
    func handleURL(_ url: URL) {
        // A recording file opened from Finder becomes a hotkey that plays it (H-A8.21).
        if url.isFileURL {
            guard url.pathExtension.lowercased() == "ghmacro", let r = Recorder.load(url) else {
                return model.add(.failed, String(format: L("“%@” isn't a Grabwell Hotkeys recording."), url.lastPathComponent))
            }
            let id = model.newItem()
            model.updateItem(id) { $0.name = r.name.isEmpty ? url.deletingPathExtension().lastPathComponent : r.name; $0.actions = [ActionStep(.macro(.play(r)))] }
            windows.showMain()
            return model.add(.info, String(format: L("“%@” was added from a recording file."), url.lastPathComponent))
        }
        // A secret, when set, must come with every URL command (M15, H-A11.50).
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let secret = model.doc.settings.ship.secret
        if !secret.isEmpty, query.first(where: { $0.name == "key" })?.value != secret {
            return model.add(.failed, String(format: L("A URL command without the right key was ignored: %@"), url.host ?? ""))
        }
        if url.host?.lowercased() == "settings" {
            let pane = query.first { $0.name == "pane" }?.value
            windows.showSettings(tab: pane.flatMap { SettingsTab(rawValue: $0) })
            return
        }
        guard let cmd = URLCommand(url) else { return model.add(.failed, String(format: L("Unknown command: %@"), url.absoluteString)) }
        switch cmd.verb {
        case .trigger: return fireWhen(WhenEvent(.namedTrigger, text: cmd.key, values: ["TriggerValue": cmd.value ?? ""]))
        case .text: return fireWhen(WhenEvent(.textReceived, text: cmd.key, values: ["TriggerValue": cmd.key]))
        case .set:
            guard MacroText.isName(cmd.key) else { return model.add(.failed, String(format: L("“%@” can't be a variable name: use letters, digits and _."), cmd.key)) }
            return runner.setVariable(cmd.key, cmd.value ?? "", keep: false, run: nil)
        default: break
        }
        guard let it = cmd.item(in: model.doc) else {
            let why = String(format: L("No hotkey or snippet is called “%@”."), cmd.key)
            model.add(.failed, why); Feedback.shared.hud(why, model: model)
            return
        }
        switch cmd.verb {
        case .run: runner.run(it, value: cmd.value, vars: cmd.value.map { ["TriggerValue": $0] } ?? [:])
        case .edit: windows.showMain(); model.selectedItem = it.id
        case .trigger, .text, .set: break
        case .enable, .disable, .toggle:
            let on = cmd.verb == .toggle ? !it.enabled : cmd.verb == .enable
            model.updateItem(it.id) { $0.enabled = on }
            model.add(.info, String(format: on ? L("“%@” turned on by a script.") : L("“%@” turned off by a script."), it.name))
        }
    }

    // MARK: Discoverability (M6)

    func runnerRun(_ id: UUID) { if let it = model.item(id) { runner.run(it) } }

    /// An event the app watches happened: hotkeys with that event trigger run (M7, H-A4.63).
    func fireEvent(_ e: EventTrigger) {
        for it in model.doc.items where it.enabled && model.doc.group(it.group)?.enabled != false {
            if it.triggers.contains(where: { $0.enabled && $0.kind == .event(e) }) { runner.run(it) }
        }
    }

    /// Cheat sheet, palettes, run by name, key viewer and presenter actions; returns an error or nil.
    func discover(_ a: Action) -> String? {
        switch a {
        case .cheatSheet(let sw):
            let p = CheatSheetPanel.shared
            switch sw {
            case .toggle: p.toggle(self)
            case .on: if !p.isShown { p.show(self, byHold: false) }
            case .off: p.hide()
            }
        case .runByName: RunByName.shared.show(self)
        case .palette(let s):
            if case .group(let g) = s, model.doc.group(g) == nil { return L("That group no longer exists.") }
            Palettes.shared.show(s, self, forOnePick: true)
        case .palettes(let ch): Palettes.shared.change(ch, self)
        case .appShortcutsMenu: return AppShortcutsMenu.show(self)
        case .keyViewer(let sw):
            let v = KeyViewerModel.shared
            let want = sw == .toggle ? !v.isOn : sw == .on
            if want { windows.showKeyViewer(); if System.selfTest { v.start(host) } } else { windows.close("keyviewer"); v.stop() }
        case .presenter(let sw): Presenter.shared.set(sw, self)
        default: return L("Not available.")
        }
        return nil
    }

    // MARK: Context (M5)

    /// Groups whose apps, Macs and conditions hold right now (H-A9.64).
    func activeGroups() -> [HotkeyCore.Group] {
        let doc = model.doc
        let front = host.reader.frontApp()
        let ev = ConditionEvaluator(reader: host.reader, press: KeyPressContext(modesOn: Set(host.engine.state.modes)),
                                    timeoutMs: doc.settings.context.conditionTimeoutMs, appGroups: doc.appGroups)
        return doc.groups.filter { g in
            guard g.enabled, !g.mode.isMode || host.engine.state.modes.contains(g.id) else { return false }
            guard g.macs.allows(host.reader.macID()), g.scope.resolved(doc.appGroups).allows(front) else { return false }
            return g.condition.map(ev.check) ?? true
        }
    }

    /// "Ignore the frontmost app": its rule set to Off, or removed (H-A4.9).
    func toggleIgnore(_ app: RunningApp) {
        let ref = AppRef(bundleID: app.bundleID ?? "", name: app.name, path: app.path)
        model.change { d in
            if let i = d.settings.context.appRules.firstIndex(where: { $0.app.matches(app) }) {
                if d.settings.context.appRules[i].globals == .allOff { d.settings.context.appRules.remove(at: i) } else { d.settings.context.appRules[i].globals = .allOff }
            } else {
                d.settings.context.appRules.append(AppRule(app: ref, globals: .allOff))
            }
        }
        host.frontAppChanged(how: L("rule changed"))
    }

    func applyAppearance() {
        guard !System.selfTest else { return }
        switch model.doc.settings.appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    func start() {
        applyAppearance()
        host.reload()
        if let p = model.loadProblem {
            model.add(.failed, String(format: L("The settings file couldn't be read: %@"), p))
        }
        if !host.start() { windows.showOnboarding() }
        CheatSheetPanel.shared.prepare(self)
        Palettes.shared.refresh(self)
        SpotlightIndex.update(model)
        windowManager.reloadMonitors()
        mouseSettingsChanged()
        mouse.startBatteryWatch()
        switcher.settingsChanged()
        when.reload()
        server.reload()
        groupMenus.reload()
        trackpad.reload()
        ship.start()
        cli.start()
        fireWhen(WhenEvent(.appStarted))
        if !System.selfTest {
            NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                self?.mouseSettingsChanged()
            }
        }
        if model.loadProblem != nil { windows.showMain() }
    }

    // MARK: Engine commands

    func handle(_ c: EngineCommand) {
        switch c {
        case .fire(let f):
            // The cheat sheet's own hold and shortcut (H-A1.81, H-A1.82).
            if f.item == CheatSheet.itemID {
                if f.trigger == CheatSheet.holdTrigger { CheatSheetPanel.shared.show(self, byHold: true) } else { CheatSheetPanel.shared.toggle(self) }
                return
            }
            guard let it = model.item(f.item) else { return }
            if let v = f.value {
                // Continuous gestures pass where along the movement they are (M12).
                let text = v == v.rounded() ? String(Int(v)) : String(v)
                runner.run(it, key: f.key, value: text, vars: ["TriggerValue": text])
            } else {
                runner.run(it, key: f.key)
            }
        case .choose(let fs):
            let items = fs.compactMap { model.item($0.item) }
            Chooser.shared.show(items) { [weak self] it in self?.runner.run(it) }
        case .post(let s):
            System.post(s)
        case .emergencyStop:
            setEnabled(false)
            Feedback.shared.hud(L("Emergency stop: hotkeys off"), model: model)
            model.add(.warning, L("Emergency stop (⌃ Space Esc): all hotkeys switched off."))
        case .runaway(let n):
            model.doc.settings.hotkeysEnabled = false
            host.reload(); status?.refresh(); model.scheduleSave()
            model.add(.warning, String(format: L("%d hotkeys fired within a second, so hotkeys were paused."), n))
            let r = System.ask(L("Hotkeys were paused"),
                               info: String(format: L("%d hotkeys fired within one second, which usually means a loop (a hotkey that presses its own shortcut). Check the log, then turn hotkeys back on."), n),
                               buttons: [L("Keep Paused"), L("Show Log"), L("Turn Back On")], style: .warning)
            if r == 1 { windows.showLog() } else if r == 2 { setEnabled(true) }
        case .toggleHotkeys:
            setEnabled(!model.doc.settings.hotkeysEnabled || model.safeStart)
            Feedback.shared.hud(model.doc.settings.hotkeysEnabled ? L("Hotkeys on") : L("Hotkeys off"), model: model)
        case .openEditor:
            windows.showMain()
        // Advanced remaps (M3)
        case .typeText(let t): runner.runRemap(.typeText(t))
        case .sendKeys(let k): runner.runRemap(.pressKeys(k))
        case .system(let sc): runner.runRemap(.system(sc))
        case .mouse(let b, let down): System.mouse(b, down: down)
        case .lockKey(let k, let ch): System.setLock(k, ch)
        // Advanced keys (M4)
        case .modeChanged(let id, let on): modeChanged(id, on: on)
        case .released(let f):
            if f.item == CheatSheet.itemID { CheatSheetPanel.shared.released(self); return }
            runner.triggerReleased(f.item)
        case .log(let s): model.add(.info, s)
        case .sound(let n): _ = System.playSound(n)
        case .snippet(let f):
            SnippetRunner.shared.fire(f, self)
        case .pointer(let p):
            mouse.handle(p)
        case .switcher(.keyTyped(let code, let chars)):
            if keyClick.active { keyClick.key(code, chars) } else { runner.keyTyped(code, chars) }
        case .switcher(let s):
            switcher.handle(s)
        case .stateChanged:
            model.engineState = host.engine.state
            StatePanel.shared.update(model)
            status?.refresh()
        case .haptic:
            System.haptic()
        }
    }

    /// A mode or layer went on or off: notice, log and menu bar (H-A1.43, H-A3.15, H-A9.48).
    private func modeChanged(_ id: UUID, on: Bool) {
        model.engineState = host.engine.state
        guard let g = model.doc.group(id) else { return }
        if g.mode.showHUD {
            Feedback.shared.hud(String(format: on ? L("Mode “%@” on") : L("Mode “%@” off"), g.name), model: model,
                                atPointer: model.doc.settings.advanced.modeHUDAtPointer)
        }
        model.add(.info, String(format: on ? L("Mode “%@” on.") : L("Mode “%@” off."), g.name))
        StatePanel.shared.update(model)
        status?.refresh()
        Palettes.shared.modeChanged(id, on: on, self)
    }

    private var pauseToken: UUID?

    /// Runs whatever hotkey owns a shortcut, as if it had been pressed (H-A5.217).
    func fireShortcut(_ c: Combo) {
        let owners = model.doc.items.filter { it in
            it.enabled && model.doc.group(it.group)?.enabled != false && it.triggers.contains { t in
                guard t.enabled, case .hotkey(let o) = t.kind else { return false }
                return o.matches(c.key, held: c.mods.concrete)
            }
        }
        if owners.count == 1 { runner.run(owners[0]) }
        else if owners.count > 1 { Chooser.shared.show(owners) { [weak self] it in self?.runner.run(it) } }
        else { model.add(.info, String(format: L("No hotkey uses %@."), c.display)) }
    }

    func setEnabled(_ on: Bool) {
        model.safeStart = false
        model.change { $0.settings.hotkeysEnabled = on }
        model.add(.info, on ? L("Hotkeys on.") : L("Hotkeys off."))
    }

    /// "Try now" in the editor: runs the actions without the trigger, after a short pause so focus can return to
    /// the app the user was in.
    func tryNow(_ id: UUID) {
        guard let it = model.item(id) else { return }
        if System.selfTest { return runner.run(it, tryNow: true) }
        NSApp.hide(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.runner.run(it, tryNow: true) }
    }

    func quit() {
        if model.doc.settings.confirmQuit && !System.selfTest {
            let r = System.ask(L("Quit Grabwell Hotkeys?"), info: L("Your hotkeys stop working until you open the app again."),
                               buttons: [L("Quit"), L("Cancel")])
            guard r == 0 else { return }
        }
        NSApp.terminate(nil)
    }

    /// Screens, pointer speed, battery watch and device watching follow the settings (M9).
    func mouseSettingsChanged() {
        guard let mouse else { return }
        host.engine.mouseScreens = mouse.screens()
        host.engine.systemDoubleClick = System.doubleClickInterval
        mouse.applyPointerSettings()
        let s = model.doc.settings.mouse
        let deviceRules = !s.devices.isEmpty || model.doc.items.contains { it in it.triggers.contains { t in if case .mouse(let m) = t.kind { return m.device != nil }; return false } }
        MouseDevices.shared.setWatching(deviceRules)
    }

    /// The app's own commands as actions (M15, H-A5.219); returns an error or nil.
    func runApp(_ a: AppCommand) -> String? {
        switch a {
        case .openMain: windows.showMain()
        case .openSettings(let t): windows.showSettings(tab: SettingsTab(rawValue: t))
        case .showMenu: (System.selfTest ? StatusItem(controller: self, live: false) : status)?.popUp()
        case .restart: System.relaunch()
        case .quit:
            if System.selfTest { System.record("quit"); return nil }
            quit()
        case .exportBackup: return ship.saveFullBackup(to: nil)
        case .checkUpdates: ship.checkNow(manual: true)
        case .appearance(let ap): model.change { $0.settings.appearance = ap }
        case .toggleAppearance:
            let dark = model.doc.settings.appearance == .dark
                || (model.doc.settings.appearance == .system && !System.selfTest && NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
            model.change { $0.settings.appearance = dark ? .light : .dark }
        case .switchProfile(let p):
            guard !p.isEmpty else { return L("Choose a profile.") }
            ship.refreshProfiles()
            guard ship.profiles.contains(p) else { return String(format: L("No profile is called “%@”."), p) }
            return ship.switchProfile(p)
        case .nextProfile: return ship.nextProfile()
        case .help: windows.showHelp(page: "start")
        }
        return nil
    }

    func willTerminate() {
        mouse?.restorePointer()
        model.saveNow()
        ship?.willTerminate()
        host.stop()
    }
}

/// The menu bar item (H-A10.1–H-A10.8).
final class StatusItem: NSObject, NSMenuDelegate {
    let controller: AppController
    private var item: NSStatusItem?
    private let menu = NSMenu()

    /// `live: false` builds the menu without a menu-bar icon (the self-test).
    init(controller: AppController, live: Bool = true) {
        self.controller = controller
        super.init()
        if live { refresh() }
    }

    func refresh() {
        let s = controller.model.doc.settings
        guard s.showMenuBarIcon else {
            if let i = item { NSStatusBar.system.removeStatusItem(i); item = nil }
            return
        }
        if item == nil {
            item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            menu.delegate = self
        }
        // Left click opens the editor and the menu is on a right click, or the menu on any click (H-A11.1).
        if s.ship.leftClickOpensWindow {
            item?.menu = nil
            item?.button?.target = self
            item?.button?.action = #selector(clicked)
            item?.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        } else {
            item?.button?.action = nil
            item?.menu = menu
        }
        let symbol: String
        switch s.menuBarIcon { case .star: symbol = "sparkle"; case .keyboard: symbol = "keyboard"; case .command: symbol = "command" }
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "Grabwell Hotkeys")
        img?.isTemplate = true
        item?.button?.image = img
        let on = s.hotkeysEnabled && !controller.model.safeStart
        item?.button?.appearsDisabled = !on || (controller.model.tapNeeded && !controller.model.tapRunning)
        item?.button?.toolTip = on ? L("Grabwell Hotkeys: on") : L("Grabwell Hotkeys: off")
        // Modes with an indicator show their initial next to the icon (H-A9.48).
        let shown = controller.model.engineState.modes.compactMap { controller.model.doc.group($0) }.filter(\.mode.indicator)
        if shown.isEmpty {
            item?.length = NSStatusItem.squareLength
            item?.button?.title = ""
        } else {
            item?.length = NSStatusItem.variableLength
            item?.button?.title = " " + shown.map { String($0.name.prefix(1)).uppercased() }.joined()
            item?.button?.imagePosition = .imageLeading
            item?.button?.toolTip = String(format: L("Modes on: %@"), shown.map(\.name).joined(separator: ", "))
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let m = controller.model
        let on = m.doc.settings.hotkeysEnabled && !m.safeStart
        let toggle = NSMenuItem(title: on ? L("Hotkeys On") : L("Hotkeys Off"), action: #selector(toggle), keyEquivalent: "")
        toggle.state = on ? .on : .off
        toggle.target = self
        if let c = m.doc.settings.toggleShortcut { toggle.title += "    " + c.display }
        menu.addItem(toggle)
        if !m.accessibility && !System.selfTest {
            menu.addItem(withTitle: L("⚠︎ Needs Accessibility permission…"), action: #selector(onboarding), keyEquivalent: "").target = self
        }
        if m.secureInputOn {
            let i = NSMenuItem(title: String(format: L("⚠︎ Secure Input is on in %@"), m.secureInputApp ?? L("another app")), action: nil, keyEquivalent: "")
            i.isEnabled = false; menu.addItem(i)
        }
        if m.safeStart {
            let i = NSMenuItem(title: L("Started with hotkeys off (⇧ held at launch)"), action: nil, keyEquivalent: ""); i.isEnabled = false; menu.addItem(i)
        }
        if m.loadProblem != nil {
            menu.addItem(withTitle: L("⚠︎ Settings file couldn't be read…"), action: #selector(openMain), keyEquivalent: "").target = self
        }
        // Warnings and chosen items (M15, H-A9.62).
        if let r = controller.ship.available {
            menu.addItem(withTitle: String(format: L("⬆︎ Version %@ is available…"), r.version), action: #selector(showUpdate), keyEquivalent: "").target = self
        }
        if controller.ship.crashedLastTime {
            menu.addItem(withTitle: L("⚠︎ The app quit unexpectedly last time…"), action: #selector(showCrash), keyEquivalent: "").target = self
        }
        let pinned = m.doc.items.filter { $0.options.inStatusMenu && $0.enabled }
        if !pinned.isEmpty {
            menu.addItem(.separator())
            for it in pinned {
                let i = NSMenuItem(title: it.name, action: #selector(runPinned(_:)), keyEquivalent: "")
                if !it.options.icon.isEmpty { i.image = NSImage(systemSymbolName: it.options.icon, accessibilityDescription: nil) }
                i.representedObject = it.id
                i.target = self
                menu.addItem(i)
            }
        }
        // Profiles (H-A10.19).
        controller.ship.refreshProfiles()
        if controller.ship.profiles.count > 1 {
            let pi = NSMenuItem(title: String(format: L("Profile: %@"), controller.ship.activeProfile), action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for p in controller.ship.profiles {
                let i = NSMenuItem(title: p, action: #selector(switchProfile(_:)), keyEquivalent: "")
                i.state = p == controller.ship.activeProfile ? .on : .off
                i.representedObject = p
                i.target = self
                sub.addItem(i)
            }
            pi.submenu = sub
            menu.addItem(pi)
        }
        // Modes can be switched from here too (H-A1.43).
        let modes = m.doc.modes.filter(\.enabled)
        if !modes.isEmpty {
            menu.addItem(.separator())
            for g in modes {
                let i = NSMenuItem(title: String(format: L("Mode: %@"), g.name), action: #selector(toggleMode(_:)), keyEquivalent: "")
                i.state = m.engineState.modes.contains(g.id) ? .on : .off
                i.representedObject = g.id
                i.target = self
                menu.addItem(i)
            }
        }
        // Context (M5): ignore the app in front, and which groups are active (H-A4.9, H-A9.64).
        menu.addItem(.separator())
        if let front = controller.host.reader.frontApp(), front.bundleID != Bundle.main.bundleIdentifier {
            let ignored = m.doc.settings.context.appRules.contains { $0.globals == .allOff && $0.app.matches(front) }
            let i = NSMenuItem(title: String(format: L("Ignore %@"), front.name), action: #selector(toggleIgnore(_:)), keyEquivalent: "")
            i.state = ignored ? .on : .off
            i.representedObject = front.bundleID
            i.target = self
            ignoreTarget = front
            menu.addItem(i)
        }
        let active = NSMenuItem(title: L("Active Now"), action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for g in controller.activeGroups() {
            let i = NSMenuItem(title: g.name.isEmpty ? L("Global") : g.name, action: nil, keyEquivalent: "")
            i.isEnabled = false
            sub.addItem(i)
        }
        if sub.items.isEmpty { let i = NSMenuItem(title: L("No groups"), action: nil, keyEquivalent: ""); i.isEnabled = false; sub.addItem(i) }
        active.submenu = sub
        menu.addItem(active)
        menu.addItem(withTitle: L("Context Inspector…"), action: #selector(inspector), keyEquivalent: "").target = self
        // Discoverability (M6), with their shortcuts shown (H-A9.34).
        menu.addItem(.separator())
        let cheat = NSMenuItem(title: L("Show Cheat Sheet"), action: #selector(cheatSheet), keyEquivalent: "")
        if let c = m.doc.settings.cheatSheet.shortcut { cheat.title += "    " + c.display }
        cheat.target = self; menu.addItem(cheat)
        menu.addItem(withTitle: L("Run a Hotkey by Name…"), action: #selector(runByName), keyEquivalent: "").target = self
        menu.addItem(withTitle: L("Key Viewer…"), action: #selector(keyViewer), keyEquivalent: "").target = self
        menu.addItem(withTitle: L("Snippets…"), action: #selector(snippets), keyEquivalent: "").target = self
        // Macros (M11).
        let rec = Recorder.shared.state
        menu.addItem(withTitle: rec.recording || rec.countdown > 0 ? L("Stop Recording") : L("Record a Macro…"), action: #selector(recordMacro), keyEquivalent: "").target = self
        if !controller.runner.macros.runs.isEmpty || m.doc.settings.macros.stepMode {
            menu.addItem(withTitle: String(format: L("Running Macros (%d)…"), controller.runner.macros.runs.count), action: #selector(macros), keyEquivalent: "").target = self
        }
        let pres = NSMenuItem(title: L("Presenter Mode"), action: #selector(presenter), keyEquivalent: "")
        pres.state = Presenter.shared.on ? .on : .off; pres.target = self; menu.addItem(pres)
        menu.addItem(.separator())
        menu.addItem(withTitle: L("Open Grabwell Hotkeys…"), action: #selector(openMain), keyEquivalent: "").target = self
        menu.addItem(withTitle: L("New Hotkey…"), action: #selector(newHotkey), keyEquivalent: "").target = self
        menu.addItem(withTitle: L("Key Remapping…"), action: #selector(remaps), keyEquivalent: "").target = self
        menu.addItem(withTitle: L("Settings…"), action: #selector(settings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: L("Log"), action: #selector(log), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: L("Check for Updates…"), action: #selector(checkUpdates), keyEquivalent: "").target = self
        menu.addItem(withTitle: L("Help"), action: #selector(help), keyEquivalent: "").target = self
        menu.addItem(withTitle: L("About Grabwell Hotkeys"), action: #selector(about), keyEquivalent: "").target = self
        menu.addItem(withTitle: L("Quit Grabwell Hotkeys"), action: #selector(quit), keyEquivalent: "q").target = self
    }

    @objc func toggle() { controller.handle(.toggleHotkeys) }
    private var ignoreTarget: RunningApp?
    @objc func toggleIgnore(_ sender: NSMenuItem) { if let a = ignoreTarget { controller.toggleIgnore(a) } }
    @objc func inspector() { controller.windows.showInspector() }
    @objc func cheatSheet() { CheatSheetPanel.shared.show(controller, byHold: false) }
    @objc func runByName() { RunByName.shared.show(controller) }
    @objc func keyViewer() { controller.windows.showKeyViewer() }
    @objc func snippets() { controller.windows.showSnippets() }
    @objc func recordMacro() {
        let r = Recorder.shared
        if r.state.recording || r.state.countdown > 0 { r.stop(save: true) } else { r.start(controller, quick: false) }
    }
    @objc func macros() { controller.windows.showMacros() }
    @objc func presenter() { Presenter.shared.set(.toggle, controller) }
    @objc func toggleMode(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        controller.host.engineCall { e, t in e.setMode(id, .toggle, time: t) }
    }
    @objc func onboarding() { controller.windows.showOnboarding() }
    @objc func openMain() { controller.windows.showMain() }
    @objc func newHotkey() { controller.windows.showMain(); controller.model.newItem() }
    @objc func settings() { controller.windows.showSettings() }
    @objc func log() { controller.windows.showLog() }
    @objc func remaps() { controller.windows.showRemaps() }
    @objc func about() { controller.windows.showAbout() }
    @objc func quit() { controller.quit() }
    @objc func showUpdate() { if let r = controller.ship.available { controller.windows.showUpdate(r) } }
    @objc func showCrash() { controller.windows.showCrash() }
    @objc func checkUpdates() { controller.ship.checkNow(manual: true) }
    @objc func help() { controller.windows.showHelp(page: "start") }
    @objc func runPinned(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let it = controller.model.item(id) else { return }
        controller.runner.run(it)
    }
    @objc func switchProfile(_ sender: NSMenuItem) { if let p = sender.representedObject as? String { controller.ship.switchProfile(p) } }

    @objc func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true { popUp() } else { controller.windows.showMain() }
    }

    /// Opens the menu from a hotkey or a right click (H-A5.219).
    func popUp() {
        if System.selfTest { menuNeedsUpdate(menu); return System.record("status menu: " + menu.items.map(\.title).filter { !$0.isEmpty }.joined(separator: " | ")) }
        guard let button = item?.button else { return }
        menuNeedsUpdate(menu)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }
}
