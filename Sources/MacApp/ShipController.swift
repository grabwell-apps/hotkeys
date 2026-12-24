import AppKit
import HotkeyCore
import Observation

// MARK: - Update fetching (H-A11.40)

/// Gets the update feed. The self-test uses a fake that never goes online.
protocol UpdateFetcher { func fetch(_ url: URL, _ done: @escaping (Data?, String?) -> Void) }

struct WebFetcher: UpdateFetcher {
    func fetch(_ url: URL, _ done: @escaping (Data?, String?) -> Void) {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        // A neutral client name: nothing about the user or this Mac.
        r.setValue("GrabwellHotkeys-UpdateCheck", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: r) { data, resp, err in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let problem = err?.localizedDescription ?? (code >= 400 ? "The server answered \(code)." : nil)
            DispatchQueue.main.async { done(problem == nil ? data : nil, problem) }
        }.resume()
    }
}

final class FakeFetcher: UpdateFetcher {
    var data: Data?
    var error: String?
    func fetch(_ url: URL, _ done: @escaping (Data?, String?) -> Void) {
        System.record("update check \(url.absoluteString)")
        done(error == nil ? data : nil, error)
    }
}

// MARK: - The shell

/// Updates, crash check, What's New, profiles, backups, sync, the drop-in folder and administrator settings (M15).
@Observable
final class ShipController {
    @ObservationIgnored unowned let c: AppController
    @ObservationIgnored var fetcher: UpdateFetcher = System.selfTest ? FakeFetcher() : WebFetcher()
    var available: AppRelease?
    var checking = false
    var lastResult: String?
    var crashedLastTime = false
    var crashReport: URL?
    var policy = ManagedPolicy()
    var profiles: [String] = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var ticks = 0

    // What the self-test sets instead of the real app bundle and the managed preferences.
    static var testVersion = "0.2.0"
    static var testFeed = "https://example.invalid/releases"
    static var testPolicy: [String: Bool] = [:]

    /// When this copy of the app opened.
    static let launchDate = Date()
    init(_ c: AppController) { self.c = c; _ = Self.launchDate }

    var model: AppModel { c.model }
    var ship: ShipSettings { model.doc.settings.ship }
    static var appVersion: String {
        System.selfTest ? testVersion : (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0")
    }
    static func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }
    var feedURL: String { System.selfTest ? Self.testFeed : Self.info("UpdateFeedURL") }
    var feedbackURL: String { System.selfTest ? "https://example.invalid/issues/new" : Self.info("FeedbackURL") }
    var flagFile: URL { model.store.folder.appendingPathComponent("running.flag") }
    var dropInFolder: URL { model.store.folder.appendingPathComponent("Drop In") }

    /// Changes what the app remembers for itself, without an undo step or an engine reload.
    func remember(_ body: (inout ShipState) -> Void) {
        let before = model.doc.settings.ship.state
        body(&model.doc.settings.ship.state)
        if model.doc.settings.ship.state != before { model.scheduleSave() }
    }

    // MARK: Launch and quit

    func start() {
        applyStore()
        readPolicy()
        checkCrash()
        let current = Self.appVersion
        let last = ship.state.lastVersion
        if last != current {
            // A backup before the new version saves anything (H-A10.36), and What's New after a real update (H-A11.41).
            if !last.isEmpty { model.store.revertPoint("before update") }
            if ReleaseNotes.shouldShow(lastVersion: last, current: current) { c.windows.showWhatsNew(since: last) }
            remember { $0.lastVersion = current }
            model.saveNow()
        }
        model.store.revertPoint("at launch")
        refreshProfiles()
        applyDock()
        if !System.selfTest {
            timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.tick() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.autoCheck() }
        }
    }

    func willTerminate() {
        syncNow()
        try? FileManager.default.removeItem(at: flagFile)
    }

    /// Every 15 s: sync, the drop-in folder; every 4 minutes: whether an update check is due.
    func tick() {
        ticks += 1
        syncNow()
        scanDropIn()
        if ticks % 16 == 0 { autoCheck() }
    }

    func settingsChanged() {
        applyStore()
        applyDock()
        if !policy.isEmpty {
            var s = model.doc.settings
            if policy.apply(to: &s) { model.doc.settings = s; model.scheduleSave() }
        }
    }

    func applyStore() {
        model.store.keepDays = ship.backupDays
        model.store.backupFolder = ship.backupFolder.isEmpty ? nil : URL(fileURLWithPath: (ship.backupFolder as NSString).expandingTildeInPath)
    }

    /// Always in the Dock, or only while a window is open (H-A11.5).
    func applyDock() {
        guard !System.selfTest else { return }
        if ship.showInDock { NSApp.setActivationPolicy(.regular) } else if !c.windows.anyOpen { NSApp.setActivationPolicy(.accessory) }
    }

    // MARK: Administrator settings (H-A10.47)

    func readPolicy() {
        var forced: [String: Bool] = [:]
        if System.selfTest { forced = Self.testPolicy } else if let id = Bundle.main.bundleIdentifier {
            for k in ManagedPolicy.keys where CFPreferencesAppValueIsForced(k as CFString, id as CFString) {
                forced[k] = (CFPreferencesCopyAppValue(k as CFString, id as CFString) as? Bool) ?? false
            }
        }
        policy = ManagedPolicy(forced)
        var s = model.doc.settings
        if policy.apply(to: &s) {
            model.change { $0.settings = s }
            model.add(.info, L("Some settings are set by your administrator."))
        }
    }

    // MARK: Crash check (H-A11.63)

    func checkCrash() {
        let fm = FileManager.default
        let since = (try? fm.attributesOfItem(atPath: flagFile.path)[.modificationDate] as? Date) ?? nil
        if fm.fileExists(atPath: flagFile.path) {
            crashedLastTime = true
            crashReport = findReport(since: since ?? .distantPast)
            model.add(.warning, L("Grabwell Hotkeys quit unexpectedly last time."))
            if System.selfTest { System.record("crashed last time") }
            if CrashCheck.shouldAsk(flagFound: true, pref: ship.crashReports) { c.windows.showCrash() }
        }
        try? fm.createDirectory(at: model.store.folder, withIntermediateDirectories: true)
        try? Data(Self.appVersion.utf8).write(to: flagFile)
    }

    /// macOS's own crash report for this app, if it wrote one.
    func findReport(since: Date) -> URL? {
        guard !System.selfTest else { return nil }
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
        let exe = Bundle.main.executableURL?.lastPathComponent ?? "GrabwellHotkeys"
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix(exe) }
            .compactMap { u -> (URL, Date)? in
                guard let d = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, d >= since else { return nil }
                return (u, d)
            }
            .max { $0.1 < $1.1 }?.0
    }

    /// Opens a new-issue page in the browser with the version filled in; the user decides what to attach.
    func sendCrashReport() {
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        guard let u = CrashCheck.issueURL(base: feedbackURL, version: Self.appVersion, os: os) else { return }
        System.open(u)
    }

    func sendFeedback() {
        guard let u = URL(string: feedbackURL), !feedbackURL.isEmpty else {
            return model.add(.info, L("This copy has no feedback address."))
        }
        System.open(u)
    }

    // MARK: Updates (H-A11.40)

    func autoCheck() {
        guard !policy.on("DisableUpdateChecks"), UpdateCheck.due(ship, now: Date()) else { return }
        checkNow(manual: false)
    }

    func checkNow(manual: Bool) {
        if policy.on("DisableUpdateChecks") { lastResult = L("Update checks are turned off by your administrator."); return }
        guard !feedURL.isEmpty, let url = URL(string: feedURL) else { lastResult = L("This copy has no update address."); return }
        guard !checking else { return }
        checking = true
        fetcher.fetch(url) { [weak self] data, err in
            guard let self else { return }
            self.checking = false
            self.remember { $0.lastUpdateCheck = Date() }
            if let err {
                self.lastResult = String(format: L("Couldn't check for updates: %@"), err)
                if manual { self.model.add(.failed, self.lastResult!) }
                return
            }
            let releases = UpdateCheck.parse(data ?? Data())
            let s = self.ship
            guard let r = UpdateCheck.newest(releases, current: Self.appVersion, beta: s.betaUpdates, skipped: manual ? "" : s.state.skippedVersion) else {
                self.available = nil
                self.lastResult = String(format: L("You have the newest version (%@)."), Self.appVersion)
                if manual { System.notify(title: L("No update"), body: self.lastResult!) }
                return
            }
            self.available = r
            self.lastResult = String(format: L("Version %@ is available."), r.version)
            self.model.add(.info, self.lastResult!)
            self.c.status?.refresh()
            if manual || (s.state.remindAfter.map { Date() >= $0 } ?? true) { self.c.windows.showUpdate(r) }
        }
    }

    func download(_ r: AppRelease) {
        if let u = URL(string: r.page), !r.page.isEmpty { System.open(u) }
        c.windows.close("update")
    }
    func skip(_ r: AppRelease) {
        remember { $0.skippedVersion = r.version }
        available = nil
        c.windows.close("update")
        c.status?.refresh()
    }
    func remindLater() {
        remember { $0.remindAfter = Date().addingTimeInterval(3 * 86_400) }
        c.windows.close("update")
    }

    // MARK: Profiles (H-A10.19)

    var activeProfile: String { ship.state.profile.isEmpty ? "Default" : ship.state.profile }

    func refreshProfiles() { profiles = [activeProfile] + model.store.otherProfiles() }

    @discardableResult
    func switchProfile(_ name: String) -> String? {
        guard name != activeProfile else { return nil }
        model.saveNow()
        do {
            let d = try model.store.switchProfile(to: name, current: model.doc)
            model.adopt(d)
            refreshProfiles()
            model.add(.info, String(format: L("Switched to profile “%@”."), name))
            Feedback.shared.hud(String(format: L("Profile: %@"), name), model: model)
            return nil
        } catch {
            let why = "\(error)"
            model.add(.failed, why)
            return why
        }
    }

    func nextProfile() -> String? {
        refreshProfiles()
        guard profiles.count > 1 else { return L("There's only one profile.") }
        let sorted = profiles.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let i = sorted.firstIndex(of: activeProfile) ?? 0
        return switchProfile(sorted[(i + 1) % sorted.count])
    }

    func addProfile(_ name: String, copy: Bool) -> String? {
        do {
            try model.store.addProfile(name, from: copy ? model.doc : nil, active: activeProfile)
            refreshProfiles()
            model.add(.info, String(format: L("Profile “%@” added."), name))
            return nil
        } catch { return "\(error)" }
    }

    func renameProfile(_ old: String, to new: String) -> String? {
        if old == activeProfile {
            if let why = ProfileNames.check(new, existing: model.store.otherProfiles()) { return why }
            model.change { $0.settings.ship.state.profile = new }
        } else {
            do { try model.store.renameProfile(old, to: new, active: activeProfile) } catch { return "\(error)" }
        }
        refreshProfiles()
        return nil
    }

    func deleteProfile(_ name: String) {
        guard name != activeProfile else { return }
        model.store.deleteProfile(name)
        refreshProfiles()
        model.add(.info, String(format: L("Profile “%@” deleted (a copy is in Backups)."), name))
    }

    // MARK: Backups (H-A10.36, H-A10.37)

    /// The settings plus every profile: into the Backups folder, or a chosen file.
    @discardableResult
    func saveFullBackup(to url: URL?) -> String? {
        model.saveNow()
        guard let data = model.store.fullBackup(model.doc, appVersion: Self.appVersion) else { return L("The backup couldn't be made.") }
        if let url {
            do { try data.write(to: url, options: .atomic) } catch { return error.localizedDescription }
        } else {
            model.store.backup(data, reason: "full backup")
        }
        model.add(.info, L("Full backup saved."))
        return nil
    }

    func restore(_ url: URL) -> String? {
        model.saveNow()
        do {
            let d = try model.store.restore(url)
            model.adopt(d)
            refreshProfiles()
            model.add(.info, String(format: L("Restored %@."), url.lastPathComponent))
            return nil
        } catch {
            return "\(error)"
        }
    }

    /// Replaces the settings with a file (command line `load`), keeping a revert point.
    func load(_ url: URL) -> String? {
        do {
            let d = try model.store.readBackup(url)
            model.saveNow()
            model.store.revertPoint("before load")
            var next = d
            next.settings.ship = model.doc.settings.ship
            try model.store.save(next)
            model.adopt(next)
            return nil
        } catch { return "\(error)" }
    }

    // MARK: Sync (H-A10.38)

    var syncURL: URL? { ship.state.syncFile.isEmpty ? nil : URL(fileURLWithPath: ship.state.syncFile) }

    /// Starts syncing with a file: a new one gets this Mac's hotkeys, an existing one replaces them.
    func startSync(_ url: URL, createNew: Bool) -> String? {
        if policy.on("DisableSync") { return L("Sync is turned off by your administrator.") }
        let fm = FileManager.default
        if createNew || !fm.fileExists(atPath: url.path) {
            let p = SyncPayload(model.doc, writer: Host.current().localizedName ?? "Mac")
            do { try Store.encoder().encode(p).write(to: url, options: .atomic) } catch { return error.localizedDescription }
            remember { $0.syncFile = url.path; $0.syncHash = p.hash }
        } else {
            guard let data = try? Data(contentsOf: url), let p = SyncPayload.decode(data) else { return L("That file isn't a Grabwell Hotkeys sync file.") }
            model.store.revertPoint("before sync")
            model.change { p.apply(to: &$0) }
            remember { $0.syncFile = url.path; $0.syncHash = p.hash }
        }
        model.add(.info, String(format: L("Syncing with %@."), url.lastPathComponent))
        return nil
    }

    func stopSync() {
        remember { $0.syncFile = ""; $0.syncHash = "" }
        model.add(.info, L("Sync stopped."))
    }

    /// Takes in what another Mac wrote, or writes what changed here. When both changed, the newer one wins and
    /// the other is kept as a "before sync" backup.
    func syncNow() {
        guard let url = syncURL else { return }
        let mine = SyncPayload(model.doc, writer: Host.current().localizedName ?? "Mac")
        let known = ship.state.syncHash
        let theirs = (try? Data(contentsOf: url)).flatMap(SyncPayload.decode)
        let remoteChanged = theirs.map { $0.hash != known } ?? false
        let localChanged = mine.hash != known
        if remoteChanged, let t = theirs {
            if localChanged && !remoteNewer(t) { return write(mine, url) }
            model.store.revertPoint("before sync")
            model.change { t.apply(to: &$0) }
            remember { $0.syncHash = t.hash }
            model.add(.info, String(format: L("Hotkeys updated from the sync file (written on %@)."), t.writer))
        } else if localChanged || theirs == nil {
            write(mine, url)
        }
    }

    /// Local edits are as new as the last save; the file's own time says when the other Mac wrote it.
    private func remoteNewer(_ t: SyncPayload) -> Bool {
        let localTime = model.store.modificationDate ?? .distantPast
        return t.written >= localTime
    }

    private func write(_ p: SyncPayload, _ url: URL) {
        do {
            try Store.encoder().encode(p).write(to: url, options: .atomic)
            remember { $0.syncHash = p.hash }
        } catch {
            model.add(.failed, String(format: L("Couldn't write the sync file: %@"), error.localizedDescription))
        }
    }

    // MARK: Drop-in folder (H-A10.29)

    /// Exported files dropped in the folder are added switched off, then moved to Imported (or Not Imported).
    func scanDropIn() {
        guard ship.dropInFolder else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: dropInFolder, withIntermediateDirectories: true)
        let files = (try? fm.contentsOfDirectory(at: dropInFolder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for f in files where (try? f.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true && !f.lastPathComponent.hasPrefix(".") {
            let ok: Bool
            if let data = try? Data(contentsOf: f), let b = Store.decodeBundle(data) {
                var n = 0
                model.change { n = Store.merge(b, into: &$0, keepTriggers: true, enable: false) }
                model.add(.info, String(format: L("Added %d hotkeys from %@ (switched off)."), n, f.lastPathComponent))
                ok = true
            } else {
                model.add(.failed, String(format: L("%@ in the Drop In folder isn't a Grabwell Hotkeys export."), f.lastPathComponent))
                ok = false
            }
            let dest = dropInFolder.appendingPathComponent(ok ? "Imported" : "Not Imported")
            try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
            var target = dest.appendingPathComponent(f.lastPathComponent)
            if fm.fileExists(atPath: target.path) { target = dest.appendingPathComponent("\(UUID().uuidString.prefix(6)) " + f.lastPathComponent) }
            try? fm.moveItem(at: f, to: target)
        }
    }

    // MARK: Command-line tool install (H-A11.52)

    /// The tool inside the app, linked into ~/bin (no administrator password needed).
    var toolInApp: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/bin/grabwell-hotkeys") }
    var toolLink: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("bin/grabwell-hotkeys") }

    func installTool() -> String? {
        if System.selfTest { System.record("install tool"); return nil }
        let fm = FileManager.default
        guard fm.fileExists(atPath: toolInApp.path) else { return L("This copy of the app has no command-line tool (it comes in the release build).") }
        do {
            try fm.createDirectory(at: toolLink.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? fm.destinationOfSymbolicLink(atPath: toolLink.path)) != nil || fm.fileExists(atPath: toolLink.path) { try fm.removeItem(at: toolLink) }
            try fm.createSymbolicLink(at: toolLink, withDestinationURL: toolInApp)
            model.add(.info, String(format: L("Command-line tool installed at %@."), toolLink.path))
            return nil
        } catch { return error.localizedDescription }
    }
}

// MARK: - App-level helpers

extension System {
    /// Starts the app again once this copy has quit (restart, reset permissions, move to Applications).
    static func relaunch(_ path: String = Bundle.main.bundlePath) {
        if selfTest { return record("relaunch \(URL(fileURLWithPath: path).lastPathComponent)") }
        let pid = ProcessInfo.processInfo.processIdentifier
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"", path]
        try? p.run()
        NSApp.terminate(nil)
    }

    /// macOS forgets permissions it still shows as on, typically after an update (H-A11.24).
    static func resetPermissions(bundleID: String, then: @escaping () -> Void) {
        run("/usr/bin/tccutil", ["reset", "Accessibility", bundleID]) { _, _ in
            run("/usr/bin/tccutil", ["reset", "ListenEvent", bundleID]) { _, _ in DispatchQueue.main.async(execute: then) }
        }
    }

    /// Copies the app into Applications and opens that copy (H-A11.42).
    static func moveToApplications() -> String? {
        if selfTest { record("move to Applications"); return nil }
        let src = Bundle.main.bundleURL
        let dest = URL(fileURLWithPath: "/Applications").appendingPathComponent(src.lastPathComponent)
        let fm = FileManager.default
        do {
            if fm.fileExists(atPath: dest.path) { try fm.trashItem(at: dest, resultingItemURL: nil) }
            try fm.copyItem(at: src, to: dest)
        } catch {
            return String(format: L("The app couldn't be copied: %@. Drag it into Applications in Finder instead."), error.localizedDescription)
        }
        relaunch(dest.path)
        return nil
    }
}

extension AppModel {
    /// Takes a whole document that's already on disk (restore, profile switch, load).
    func adopt(_ d: Document) {
        doc = d
        loadProblem = nil
        undo.removeAllActions()
        if let s = selectedItem, item(s) == nil { selectedItem = nil }
        selection = selection.filter { item($0) != nil }
        noteFileWritten()
        onChange?()
        onReload?()
    }
}
