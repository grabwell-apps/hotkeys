import Foundation

/// Reads and writes the settings file (H-A10.39, H-A11.32, H-A11.49): one readable JSON file, written atomically,
/// with a backup copy before every format migration and once a day, and clear messages when it can't be read.
public final class Store {
    public enum LoadError: Error, CustomStringConvertible {
        case unreadable(String)
        case invalid(String)
        case tooNew(Int)
        public var description: String {
            switch self {
            case .unreadable(let r): return "The settings file can't be read: \(r)"
            case .invalid(let r): return "The settings file isn't valid: \(r)"
            case .tooNew(let v): return "The settings file was written by a newer version (format \(v))."
            }
        }
    }

    public let folder: URL
    public var file: URL { folder.appendingPathComponent("settings.json") }
    /// Backups next to the settings file, or in the folder chosen in Settings (M15, H-A10.36).
    public var backups: URL { backupFolder ?? folder.appendingPathComponent("Backups") }
    public var backupFolder: URL?
    /// Days of daily backups kept.
    public var keepDays = 14
    public var profilesFolder: URL { folder.appendingPathComponent("Profiles") }

    public init(folder: URL) { self.folder = folder }

    public static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }
    public static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    /// Loads the document. A missing file gives a fresh setup; anything else that fails throws a readable error.
    public func load() throws -> Document {
        guard FileManager.default.fileExists(atPath: file.path) else { return Document.fresh() }
        let data: Data
        do { data = try Data(contentsOf: file) } catch { throw LoadError.unreadable(error.localizedDescription) }
        return try Store.decode(data, backupTo: self)
    }

    public static func decode(_ data: Data, backupTo store: Store? = nil) throws -> Document {
        struct Header: Decodable { var formatVersion: Int? }
        let v = (try? decoder().decode(Header.self, from: data))?.formatVersion ?? 1
        if v > Document.currentVersion { throw LoadError.tooNew(v) }
        do {
            let filled = fillDefaults(data, template: try encoder().encode(Document.template))
            var doc = try decoder().decode(Document.self, from: filled)
            if v < Document.currentVersion {
                store?.backup(data, reason: "before format \(Document.currentVersion)")
                doc.formatVersion = Document.currentVersion
            }
            if doc.groups.isEmpty { doc.groups = Document.fresh().groups }
            return doc
        } catch let DecodingError.dataCorrupted(c) {
            throw LoadError.invalid(Store.describe(c))
        } catch let DecodingError.keyNotFound(k, c) {
            throw LoadError.invalid("“\(k.stringValue)” is missing at \(Store.path(c.codingPath))")
        } catch let DecodingError.typeMismatch(_, c) {
            throw LoadError.invalid(Store.describe(c))
        } catch let DecodingError.valueNotFound(_, c) {
            throw LoadError.invalid(Store.describe(c))
        } catch {
            throw LoadError.invalid(error.localizedDescription)
        }
    }

    /// Files written by an older version lack newer fields; fill them from a template so they still load.
    /// A key is only added where the file's object and the template's object share a key, which keeps enum cases
    /// (`{"openApp": …}` vs `{"showHUD": …}`) apart while still filling new fields inside a case. Array elements
    /// are filled from the template's first element.
    public static func fillDefaults(_ data: Data, template: Data) -> Data {
        guard let file = try? JSONSerialization.jsonObject(with: data), let tmpl = try? JSONSerialization.jsonObject(with: template) else { return data }
        // A missing value comes from the template, but its lists of entries start empty: the template's sample
        // entries only shape existing ones. Lists of plain values (key codes, days) keep their defaults.
        func blank(_ t: Any) -> Any {
            if let td = t as? [String: Any] { return td.mapValues(blank) }
            if let ta = t as? [Any], ta.first is [String: Any] { return [Any]() }
            return t
        }
        func fill(_ v: Any, _ t: Any) -> Any {
            if let d = v as? [String: Any], let td = t as? [String: Any] {
                var out = d
                let shared = !Set(d.keys).isDisjoint(with: td.keys)
                for (k, tv) in td {
                    if let fv = d[k] { out[k] = fill(fv, tv) } else if shared { out[k] = blank(tv) }
                }
                return out
            }
            if let a = v as? [Any], let ta = t as? [Any], let first = ta.first { return a.map { fill($0, first) } }
            return v
        }
        return (try? JSONSerialization.data(withJSONObject: fill(file, tmpl))) ?? data
    }

    static func path(_ p: [CodingKey]) -> String { p.isEmpty ? "the top" : p.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".") }
    public static func describe(_ c: DecodingError.Context) -> String { "\(c.debugDescription) (at \(path(c.codingPath)))" }

    /// Writes atomically; makes the folder if needed; keeps one backup per day.
    public func save(_ doc: Document) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try Store.encoder().encode(doc)
        if FileManager.default.fileExists(atPath: file.path) { dailyBackup() }
        try data.write(to: file, options: .atomic)
    }

    private func dailyBackup() {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        let name = "settings \(f.string(from: Date())).json"
        let dest = backups.appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: dest.path), let data = try? Data(contentsOf: file) else { return }
        backup(data, name: name)
        pruneBackups(keep: max(1, keepDays))
    }

    public func backup(_ data: Data, reason: String = "", name: String? = nil) {
        try? FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let n = name ?? "settings \(f.string(from: Date()))\(reason.isEmpty ? "" : " " + reason).json"
        try? data.write(to: backups.appendingPathComponent(n), options: .atomic)
    }

    private func pruneBackups(keep: Int) {
        guard let all = try? FileManager.default.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil) else { return }
        let daily = all.filter { $0.lastPathComponent.range(of: #"^settings \d{4}-\d{2}-\d{2}\.json$"#, options: .regularExpression) != nil }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        for old in daily.dropFirst(keep) { try? FileManager.default.removeItem(at: old) }
    }

    // MARK: Backups, revert points and restore (M15, H-A10.36, H-A10.37)

    public struct BackupInfo: Equatable, Sendable {
        public var url: URL
        public var date: Date
        /// "daily", "manual", "before update", "at launch", "before revert", "before sync", "before load"…
        public var reason: String
        public var bytes: Int
        public var isRevertPoint: Bool { Store.revertReasons.contains(reason) }
    }

    public static let revertReasons = ["before update", "at launch", "before revert", "before sync", "before load", "before profile switch"]

    /// Every backup, newest first.
    public func listBackups() -> [BackupInfo] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let all = try? FileManager.default.contentsOfDirectory(at: backups, includingPropertiesForKeys: keys) else { return [] }
        return all.filter { $0.pathExtension == "json" && $0.lastPathComponent.hasPrefix("settings ") }.map { u in
            let v = try? u.resourceValues(forKeys: Set(keys))
            return BackupInfo(url: u, date: v?.contentModificationDate ?? .distantPast, reason: Store.reason(u.lastPathComponent), bytes: v?.fileSize ?? 0)
        }
        .sorted { $0.date != $1.date ? $0.date > $1.date : $0.url.lastPathComponent > $1.url.lastPathComponent }
    }

    /// "settings 2026-12-24.json" → daily; "settings 2026-12-24 10.00.00 before update.json" → before update.
    static func reason(_ name: String) -> String {
        var n = String(name.dropFirst("settings ".count).dropLast(".json".count))
        if n.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil { return "daily" }
        if let r = n.range(of: #"^\d{4}-\d{2}-\d{2} \d{2}\.\d{2}\.\d{2} ?"#, options: .regularExpression) { n.removeSubrange(r) }
        return n.isEmpty ? "manual" : n
    }

    /// Saves the current file as a revert point; only the newest one of each kind is kept.
    public func revertPoint(_ reason: String) {
        guard let data = try? Data(contentsOf: file) else { return }
        for old in listBackups() where old.reason == reason { try? FileManager.default.removeItem(at: old.url) }
        backup(data, reason: reason)
    }

    /// Reads a backup (or a full backup) without changing anything.
    public func readBackup(_ url: URL) throws -> Document {
        let data: Data
        do { data = try Data(contentsOf: url) } catch { throw LoadError.unreadable(error.localizedDescription) }
        if let full = try? Store.decoder().decode(FullBackup.Header.self, from: data), full.kind == FullBackup.kindName {
            return try Store.decode(Store.subdocument(data, "document"))
        }
        return try Store.decode(data)
    }

    /// Restores a backup: the current file becomes a "before revert" point first.
    public func restore(_ url: URL) throws -> Document {
        let doc = try readBackup(url)
        revertPoint("before revert")
        try save(doc)
        return doc
    }

    static func subdocument(_ data: Data, _ key: String) -> Data {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let d = o[key],
              let out = try? JSONSerialization.data(withJSONObject: d) else { return data }
        return out
    }

    // MARK: Profiles (M15, H-A10.19)

    /// The active profile lives in settings.json; the others sit in Profiles/<name>.json.
    public func otherProfiles() -> [String] {
        let all = (try? FileManager.default.contentsOfDirectory(at: profilesFolder, includingPropertiesForKeys: nil)) ?? []
        return all.filter { $0.pathExtension == "json" }.map { $0.deletingPathExtension().lastPathComponent }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func profileFile(_ name: String) -> URL { profilesFolder.appendingPathComponent(name + ".json") }

    /// Adds a profile: an empty setup, or a copy of `from`.
    public func addProfile(_ name: String, from: Document?, active: String) throws {
        if let why = ProfileNames.check(name, existing: otherProfiles() + [active]) { throw LoadError.invalid(why) }
        var d = from ?? Document.fresh()
        d.settings.ship.state.profile = name
        try FileManager.default.createDirectory(at: profilesFolder, withIntermediateDirectories: true)
        try Store.encoder().encode(d).write(to: profileFile(name), options: .atomic)
    }

    public func deleteProfile(_ name: String) {
        guard let data = try? Data(contentsOf: profileFile(name)) else { return }
        backup(data, reason: "profile \(name)")
        try? FileManager.default.removeItem(at: profileFile(name))
    }

    /// Renames a stored profile (the active one is renamed in its own settings).
    public func renameProfile(_ old: String, to new: String, active: String) throws {
        if let why = ProfileNames.check(new, existing: (otherProfiles() + [active]).filter { $0 != old }) { throw LoadError.invalid(why) }
        var d = try Store.decode(Data(contentsOf: profileFile(old)))
        d.settings.ship.state.profile = new
        let data = try Store.encoder().encode(d)
        // Remove first: on a case-insensitive disk "work" and "Work" are the same file.
        try FileManager.default.removeItem(at: profileFile(old))
        try data.write(to: profileFile(new), options: .atomic)
    }

    /// Switches: the current setup is stored under its name, the chosen one becomes settings.json. App-wide shell
    /// settings (updates, sync, scripting…) come along, so they don't change with the profile.
    public func switchProfile(to name: String, current: Document) throws -> Document {
        let f = profileFile(name)
        guard FileManager.default.fileExists(atPath: f.path) else { throw LoadError.unreadable("There's no profile called “\(name)”.") }
        var next = try Store.decode(Data(contentsOf: f))
        var cur = current
        let curName = cur.settings.ship.state.profile.isEmpty ? "Default" : cur.settings.ship.state.profile
        cur.settings.ship.state.profile = curName
        try FileManager.default.createDirectory(at: profilesFolder, withIntermediateDirectories: true)
        try Store.encoder().encode(cur).write(to: profileFile(curName), options: .atomic)
        var ship = cur.settings.ship
        ship.state.profile = name
        next.settings.ship = ship
        revertPoint("before profile switch")
        try save(next)
        try? FileManager.default.removeItem(at: f)
        return next
    }

    // MARK: Full backup (H-A10.36)

    /// The settings plus every stored profile, in one file.
    public struct FullBackup: Codable {
        public static let kindName = "Grabwell Hotkeys full backup"
        struct Header: Decodable { var kind: String? }
        public var kind = FullBackup.kindName
        public var created = Date()
        public var appVersion: String
        public var document: Document
        public var profiles: [String: Document]
    }

    public func fullBackup(_ doc: Document, appVersion: String) -> Data? {
        var profiles: [String: Document] = [:]
        for n in otherProfiles() { profiles[n] = try? Store.decode(Data(contentsOf: profileFile(n))) }
        return try? Store.encoder().encode(FullBackup(appVersion: appVersion, document: doc, profiles: profiles))
    }

    /// Export of items or groups as a small file of the same format (H-A10.22), with an optional description for
    /// sharing as a library (M15, H-A10.50).
    public struct Bundle: Codable {
        public var formatVersion = Document.currentVersion
        public var info: BundleInfo?
        public var groups: [Group]
        public var items: [Item]
        public init(groups: [Group], items: [Item], info: BundleInfo? = nil) { self.groups = groups; self.items = items; self.info = info }
    }

    /// Merges an exported bundle: groups with the same id are kept, items get new ids so nothing is overwritten.
    /// `keepTriggers: false` strips the hotkeys so a shared set can't take over keys unasked (H-A1.69).
    /// Reads an export file, filling fields missing from older versions.
    public static func decodeBundle(_ data: Data) -> Bundle? {
        var tmpl = Bundle(groups: Document.template.groups, items: Document.template.items)
        tmpl.formatVersion = Document.currentVersion
        guard let t = try? encoder().encode(tmpl) else { return nil }
        return try? decoder().decode(Bundle.self, from: fillDefaults(data, template: t))
    }

    /// `enable` switches every imported item on or off (safe import: off unless ⌥ is held, H-A10.23).
    public static func merge(_ b: Bundle, into doc: inout Document, keepTriggers: Bool, enable: Bool? = nil) -> Int {
        var groupMap: [UUID: UUID] = [:]
        for g in b.groups {
            if doc.group(g.id) != nil { groupMap[g.id] = g.id; continue }
            var ng = g; ng.isGlobal = false
            doc.groups.append(ng); groupMap[g.id] = ng.id
        }
        let fallback = doc.globalGroup?.id ?? doc.groups[0].id
        for var it in b.items {
            it.id = UUID()
            it.group = groupMap[it.group] ?? fallback
            if !keepTriggers { it.triggers = [] }
            it.useCount = 0; it.lastUsed = nil
            if let enable { it.enabled = enable }
            doc.items.append(it)
        }
        return b.items.count
    }
}
