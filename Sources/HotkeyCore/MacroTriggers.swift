import Foundation
import CoreGraphics

// MARK: - "When…" triggers (M11: H-A1.78, H-A4.56–H-A4.86, H-A4.103, H-A12.64)

public enum WhenKind: String, Codable, CaseIterable, Sendable {
    // Apps
    case appLaunched, appQuit, appActivated, appDeactivated, appHidden, appUnhidden
    // Windows
    case windowFocused, windowTitleChanged, windowCreated, windowClosed
    // The Mac
    case beforeSleep, afterWake, screenLocked, screenUnlocked, screenSaverStarted, screenSaverStopped
    case appStarted, settingsReloaded, spaceChanged, appearanceChanged, inputSourceChanged
    // Power
    case powerConnected, onBattery, batteryBelow, batteryAbove, lowPowerChanged
    // Devices
    case usbAttached, usbDetached, bluetoothConnected, bluetoothDisconnected
    case displayConnected, displayDisconnected, displayLayoutChanged, audioOutputChanged, audioInputChanged
    case volumeMounted, volumeUnmounted
    // Network
    case wifiJoined, wifiLeft
    // Time
    case idle, schedule
    // Files and clipboard
    case fileChanged, clipboardChanged
    // From outside and our own
    case namedTrigger, textReceived, variableChanged, notificationReceived, dockIconClicked, webhook, oscMessage, scriptOutputChanged

    public enum Category: String, CaseIterable, Sendable {
        case apps = "Apps", windows = "Windows", mac = "The Mac", power = "Power", devices = "Devices", network = "Network"
        case time = "Time", files = "Files and clipboard", outside = "From scripts and other apps"
    }

    public var category: Category {
        switch self {
        case .appLaunched, .appQuit, .appActivated, .appDeactivated, .appHidden, .appUnhidden: return .apps
        case .windowFocused, .windowTitleChanged, .windowCreated, .windowClosed: return .windows
        case .beforeSleep, .afterWake, .screenLocked, .screenUnlocked, .screenSaverStarted, .screenSaverStopped, .appStarted, .settingsReloaded,
             .spaceChanged, .appearanceChanged, .inputSourceChanged: return .mac
        case .powerConnected, .onBattery, .batteryBelow, .batteryAbove, .lowPowerChanged: return .power
        case .usbAttached, .usbDetached, .bluetoothConnected, .bluetoothDisconnected, .displayConnected, .displayDisconnected, .displayLayoutChanged,
             .audioOutputChanged, .audioInputChanged, .volumeMounted, .volumeUnmounted: return .devices
        case .wifiJoined, .wifiLeft: return .network
        case .idle, .schedule: return .time
        case .fileChanged, .clipboardChanged: return .files
        case .namedTrigger, .textReceived, .variableChanged, .notificationReceived, .dockIconClicked, .webhook, .oscMessage, .scriptOutputChanged: return .outside
        }
    }

    public var label: String {
        switch self {
        case .appLaunched: return "An app opens"
        case .appQuit: return "An app quits"
        case .appActivated: return "An app comes to the front"
        case .appDeactivated: return "An app goes to the background"
        case .appHidden: return "An app is hidden"
        case .appUnhidden: return "An app is shown again"
        case .windowFocused: return "Another window comes to the front"
        case .windowTitleChanged: return "The front window's title changes"
        case .windowCreated: return "A window opens"
        case .windowClosed: return "A window closes"
        case .beforeSleep: return "The Mac is going to sleep"
        case .afterWake: return "The Mac wakes up"
        case .screenLocked: return "The screen is locked"
        case .screenUnlocked: return "The screen is unlocked"
        case .screenSaverStarted: return "The screen saver starts"
        case .screenSaverStopped: return "The screen saver stops"
        case .appStarted: return "Grabwell Hotkeys starts (also at login)"
        case .settingsReloaded: return "The settings are reloaded"
        case .spaceChanged: return "The desktop (Space) changes"
        case .appearanceChanged: return "Light or Dark Mode changes"
        case .inputSourceChanged: return "The keyboard layout changes"
        case .powerConnected: return "The power adapter is connected"
        case .onBattery: return "The Mac runs on battery"
        case .batteryBelow: return "The battery falls below a level"
        case .batteryAbove: return "The battery rises above a level"
        case .lowPowerChanged: return "Low Power Mode turns on or off"
        case .usbAttached: return "A USB device is connected"
        case .usbDetached: return "A USB device is disconnected"
        case .bluetoothConnected: return "A Bluetooth device connects"
        case .bluetoothDisconnected: return "A Bluetooth device disconnects"
        case .displayConnected: return "A display is connected"
        case .displayDisconnected: return "A display is disconnected"
        case .displayLayoutChanged: return "The display arrangement changes"
        case .audioOutputChanged: return "The sound output changes"
        case .audioInputChanged: return "The sound input changes"
        case .volumeMounted: return "A disk is connected"
        case .volumeUnmounted: return "A disk is ejected"
        case .wifiJoined: return "The Mac joins a Wi-Fi network"
        case .wifiLeft: return "The Mac leaves a Wi-Fi network"
        case .idle: return "No keyboard or mouse use for a while"
        case .schedule: return "At a time or at intervals"
        case .fileChanged: return "Files in a folder change"
        case .clipboardChanged: return "The clipboard changes"
        case .namedTrigger: return "A named trigger fires (link, script or another hotkey)"
        case .textReceived: return "Text arrives from a link or script"
        case .variableChanged: return "A variable changes"
        case .notificationReceived: return "A system notification arrives"
        case .dockIconClicked: return "The app is opened again (Dock or Finder)"
        case .webhook: return "A web request arrives (local server)"
        case .oscMessage: return "An OSC message arrives"
        case .scriptOutputChanged: return "A script's result changes"
        }
    }

    /// Which field it uses to narrow it down.
    public enum Field: Sendable { case none, apps, text(String), number(String), schedule, textAndNumber(String, String) }
    public var field: Field {
        switch self {
        case .appLaunched, .appQuit, .appActivated, .appDeactivated, .appHidden, .appUnhidden, .windowCreated, .windowClosed: return .apps
        case .windowFocused, .windowTitleChanged: return .text("Window title")
        case .usbAttached, .usbDetached, .bluetoothConnected, .bluetoothDisconnected, .displayConnected, .displayDisconnected,
             .audioOutputChanged, .audioInputChanged: return .text("Device name")
        case .volumeMounted, .volumeUnmounted: return .text("Disk name")
        case .wifiJoined, .wifiLeft: return .text("Network name")
        case .inputSourceChanged: return .text("Layout name")
        case .batteryBelow, .batteryAbove: return .number("Percent")
        case .idle: return .number("Minutes")
        case .schedule: return .schedule
        case .fileChanged: return .text("Folder")
        case .clipboardChanged: return .text("Text on the clipboard")
        case .namedTrigger: return .text("Name")
        case .textReceived: return .text("Text")
        case .variableChanged: return .text("Variable name")
        case .notificationReceived: return .text("Notification name")
        case .webhook: return .text("Path after /hook/")
        case .oscMessage: return .text("Address (e.g. /cue/1)")
        case .scriptOutputChanged: return .textAndNumber("Shell script", "Every (seconds)")
        default: return .none
        }
    }

    /// Kinds whose text is matched as a whole name (not "contains"), and where an empty text means "any".
    public var exactName: Bool { self == .namedTrigger || self == .webhook || self == .oscMessage || self == .variableChanged }
}

/// A time or an interval (H-A4.74).
public struct Schedule: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case daily, interval, once, cron
        public var label: String { self == .daily ? "At a time of day" : self == .interval ? "Every…" : self == .once ? "Once, at a date" : "Cron line" }
    }
    public var kind: Kind = .daily
    public var hour = 9, minute = 0
    /// 1 = Sunday … 7 = Saturday; empty = every day.
    public var weekdays: Set<Int> = []
    public var everySeconds = 3600
    /// Only between these minutes of the day (interval), nil = all day.
    public var fromMinute: Int?
    public var toMinute: Int?
    public var date = Date(timeIntervalSince1970: 0)
    public var cron = "0 9 * * 1-5"
    public init() {}

    public var label: String {
        switch kind {
        case .daily:
            let t = String(format: "%02d:%02d", hour, minute)
            return weekdays.isEmpty || weekdays.count == 7 ? "Every day at \(t)" : "At \(t) on \(Schedule.dayNames(weekdays))"
        case .interval:
            let e = everySeconds % 3600 == 0 ? "\(everySeconds / 3600) h" : everySeconds % 60 == 0 ? "\(everySeconds / 60) min" : "\(everySeconds) s"
            return "Every \(e)" + (fromMinute != nil && toMinute != nil ? String(format: " from %02d:%02d to %02d:%02d", fromMinute! / 60, fromMinute! % 60, toMinute! / 60, toMinute! % 60) : "")
        case .once: return "Once at \(date.formatted(date: .abbreviated, time: .shortened))"
        case .cron: return "Cron “\(cron)”"
        }
    }
    static func dayNames(_ d: Set<Int>) -> String {
        let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        return d.sorted().compactMap { (1...7).contains($0) ? names[$0 - 1] : nil }.joined(separator: ", ")
    }

    /// The next time strictly after `after`, or nil (a past one-off, an impossible cron line).
    public func next(after: Date, calendar cal: Calendar = .current) -> Date? {
        switch kind {
        case .once: return date > after ? date : nil
        case .daily:
            let start = cal.startOfDay(for: after)
            for d in 0..<8 {
                guard let day = cal.date(byAdding: .day, value: d, to: start),
                      let t = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day) else { continue }
                if t > after, weekdays.isEmpty || weekdays.contains(cal.component(.weekday, from: t)) { return t }
            }
            return nil
        case .interval:
            let step = TimeInterval(max(1, everySeconds))
            var t = after.addingTimeInterval(step)
            for _ in 0..<(8 * 24 * 60) {
                if inWindow(t, cal) { return t }
                // Jump to the next window start (or the next day).
                let day = cal.startOfDay(for: t)
                if let f = fromMinute, let s = cal.date(byAdding: .minute, value: f, to: day), s > t, inWindow(s, cal) { return s }
                if let f = fromMinute, let nextDay = cal.date(byAdding: .day, value: 1, to: day), let s = cal.date(byAdding: .minute, value: f, to: nextDay) {
                    t = s
                    if inWindow(t, cal) { return t }
                } else {
                    t = cal.date(byAdding: .day, value: 1, to: day) ?? t.addingTimeInterval(86400)
                }
            }
            return nil
        case .cron:
            guard let c = Cron(cron) else { return nil }
            return c.next(after: after, calendar: cal)
        }
    }

    func inWindow(_ t: Date, _ cal: Calendar) -> Bool {
        if !weekdays.isEmpty, !weekdays.contains(cal.component(.weekday, from: t)) { return false }
        guard let f = fromMinute, let to = toMinute else { return true }
        let m = cal.component(.hour, from: t) * 60 + cal.component(.minute, from: t)
        return f <= to ? (m >= f && m <= to) : (m >= f || m <= to)
    }
}

/// Five-field cron: minute hour day-of-month month day-of-week, with *, lists, ranges and steps (0 or 7 = Sunday).
public struct Cron: Sendable {
    let minutes: Set<Int>, hours: Set<Int>, days: Set<Int>, months: Set<Int>, weekdays: Set<Int>
    let anyDay: Bool, anyWeekday: Bool

    public init?(_ line: String) {
        let f = line.split(separator: " ").map(String.init)
        guard f.count == 5,
              let mi = Cron.field(f[0], 0, 59), let h = Cron.field(f[1], 0, 23), let d = Cron.field(f[2], 1, 31),
              let mo = Cron.field(f[3], 1, 12), var w = Cron.field(f[4], 0, 7) else { return nil }
        if w.contains(7) { w.remove(7); w.insert(0) }
        minutes = mi; hours = h; days = d; months = mo; weekdays = w
        anyDay = f[2] == "*"; anyWeekday = f[4] == "*"
    }

    static func field(_ s: String, _ lo: Int, _ hi: Int) -> Set<Int>? {
        var out = Set<Int>()
        for part in s.split(separator: ",") {
            let bits = part.split(separator: "/")
            let step = bits.count == 2 ? Int(bits[1]) : 1
            guard let step, step > 0, bits.count <= 2 else { return nil }
            var a = lo, b = hi
            if bits[0] != "*" {
                let r = bits[0].split(separator: "-")
                guard let x = Int(r[0]) else { return nil }
                a = x; b = r.count == 2 ? (Int(r[1]) ?? -1) : (bits.count == 2 ? hi : x)
            }
            guard a >= lo, b <= hi, a <= b else { return nil }
            out.formUnion(stride(from: a, through: b, by: step))
        }
        return out.isEmpty ? nil : out
    }

    public func next(after: Date, calendar cal: Calendar = .current) -> Date? {
        guard var t = cal.date(bySetting: .second, value: 0, of: after.addingTimeInterval(60)) else { return nil }
        if t <= after { t = t.addingTimeInterval(60) }
        // Day by day for up to five years, then hour and minute within a matching day.
        var day = cal.startOfDay(for: t)
        for _ in 0..<(366 * 5) {
            let c = cal.dateComponents([.month, .day, .weekday], from: day)
            let dayOK = days.contains(c.day!), wdOK = weekdays.contains(c.weekday! - 1)
            let match = anyDay && anyWeekday ? true : anyDay ? wdOK : anyWeekday ? dayOK : (dayOK || wdOK)
            if months.contains(c.month!), match {
                for h in hours.sorted() {
                    for m in minutes.sorted() {
                        if let x = cal.date(bySettingHour: h, minute: m, second: 0, of: day), x >= t { return x }
                    }
                }
            }
            guard let n = cal.date(byAdding: .day, value: 1, to: day) else { return nil }
            day = n
        }
        return nil
    }
}

public struct WhenTrigger: Codable, Hashable, Sendable {
    public var kind: WhenKind
    /// The apps it's about; empty = any app.
    public var apps: [AppRef] = []
    /// Name, path, network, notification, URL name…; empty value = any.
    public var match = TextMatch(.contains, "")
    /// Percent, idle minutes, seconds between script runs.
    public var number = 0.0
    public var schedule = Schedule()
    /// Idle: run again every minute while still idle.
    public var repeatWhileIdle = false
    /// Files: wait until changes settle (2 s with no change) before running.
    public var settle = true
    public init(_ kind: WhenKind) {
        self.kind = kind
        switch kind {
        case .batteryBelow: number = 20
        case .batteryAbove: number = 80
        case .idle: number = 5
        case .scriptOutputChanged: number = 60
        default: break
        }
    }

    public var display: String {
        switch kind.field {
        case .apps: return kind.label + (apps.isEmpty ? "" : ": " + apps.map(\.name).joined(separator: ", "))
        case .number: return kind.label + ": \(Calc.format(number))" + (kind == .idle ? " min" : "%")
        case .schedule: return schedule.label
        case .text, .textAndNumber: return kind.label + (match.value.isEmpty ? "" : ": \(match.value)")
        case .none: return kind.label
        }
    }

    /// Whether this trigger fires for an event of its kind.
    public func matches(_ e: WhenEvent) -> Bool {
        guard e.kind == kind else { return false }
        switch kind.field {
        case .apps:
            guard !apps.isEmpty else { return true }
            return apps.contains { a in (!a.bundleID.isEmpty && a.bundleID == e.bundleID) || (a.bundleID.isEmpty && a.name.caseInsensitiveCompare(e.appName) == .orderedSame) }
        case .number:
            switch kind {
            case .batteryBelow: return e.number < number && (e.previous ?? 100) >= number
            case .batteryAbove: return e.number > number && (e.previous ?? 0) <= number
            case .idle: return e.number >= number
            default: return true
            }
        case .text, .textAndNumber:
            guard !match.value.isEmpty else { return true }
            if kind.exactName { return match.value.caseInsensitiveCompare(e.text) == .orderedSame }
            if kind == .fileChanged { return e.text.hasPrefix((match.value as NSString).expandingTildeInPath) }
            return match.check(e.text)
        case .schedule, .none: return true
        }
    }
}

/// Something the app saw happen.
public struct WhenEvent: Equatable, Sendable {
    public var kind: WhenKind
    public var bundleID: String?
    public var appName = ""
    /// Device, network, path, title, notification, name or the text received.
    public var text = ""
    public var number = 0.0
    /// The number before (battery thresholds fire when crossed).
    public var previous: Double?
    /// Extra values the actions get as variables (Trigger, TriggerValue, query fields…).
    public var values: [String: String] = [:]
    public init(_ kind: WhenKind, bundleID: String? = nil, appName: String = "", text: String = "", number: Double = 0, previous: Double? = nil, values: [String: String] = [:]) {
        self.kind = kind; self.bundleID = bundleID; self.appName = appName; self.text = text; self.number = number; self.previous = previous; self.values = values
    }
}

// MARK: - Recordings (H-A8.1–H-A8.22, H-A5.211)

public struct RecEvent: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: Codable, Hashable, Sendable {
        case key(code: UInt16, down: Bool, mods: Mods, chars: String?)
        case button(Int, down: Bool, x: Double, y: Double, clicks: Int)
        case move(x: Double, y: Double)
        case drag(Int, x: Double, y: Double)
        case scroll(dx: Double, dy: Double)
        /// Typed with tokens and variables (replaces recorded keys, H-A8.10).
        case text(String)
    }
    public var id = UUID()
    /// Seconds from the start.
    public var at: Double
    public var kind: Kind
    /// Unticked steps are skipped (H-A8.8).
    public var enabled = true
    public init(at: Double, _ kind: Kind) { self.at = at; self.kind = kind }

    public var label: String {
        switch kind {
        case .key(let c, let down, let m, _): return "\(down ? "Press" : "Release") \(m.glyphs())\(KeyCodes.glyph(c))"
        case .button(let b, let down, let x, let y, let n):
            return "\(down ? "Press" : "Release") \(MouseButtons.name(b))\(n > 1 ? " ×\(n)" : "") at \(Int(x)),\(Int(y))"
        case .move(let x, let y): return "Move to \(Int(x)),\(Int(y))"
        case .drag(let b, let x, let y): return "Drag \(MouseButtons.name(b)) to \(Int(x)),\(Int(y))"
        case .scroll(let dx, let dy): return "Scroll \(Calc.format(dy)) \(dx == 0 ? "" : "/ \(Calc.format(dx))")"
        case .text(let t): return "Type “\(t)”"
        }
    }
}

public struct Recording: Codable, Hashable, Sendable {
    public var name = ""
    public var events: [RecEvent] = []
    /// 1 = as recorded; 2 = twice as fast… up to 100.
    public var speed = 1.0
    /// 0 = until stopped.
    public var loops = 1
    /// Keep the recorded pauses; off = a short fixed gap between events.
    public var keepPauses = true
    /// Clicks were recorded relative to the front window, and play back relative to the front window then.
    public var relativeToWindow = false
    public init(name: String = "", events: [RecEvent] = []) { self.name = name; self.events = events }
}

public enum RecordingTools {
    public static let fixedGap = 0.03

    /// When each enabled event goes out, from the start of one loop.
    public static func schedule(_ r: Recording) -> [(at: Double, kind: RecEvent.Kind)] {
        let ev = r.events.filter(\.enabled)
        let speed = min(max(r.speed, 0.1), 100)
        var out: [(Double, RecEvent.Kind)] = []
        var t = 0.0, prev = ev.first?.at ?? 0
        for e in ev {
            t += r.keepPauses ? max(0, e.at - prev) / speed : (out.isEmpty ? 0 : fixedGap)
            prev = e.at
            out.append((t, e.kind))
        }
        return out
    }

    public static func duration(_ r: Recording) -> Double { schedule(r).last?.at ?? 0 }

    /// Keeps only the last of several moves in a row and drops moves right before a press at the same place.
    public static func simplify(_ r: Recording) -> Recording {
        var out = r
        var kept: [RecEvent] = []
        for e in r.events {
            if case .move = e.kind, let last = kept.last, case .move = last.kind { kept[kept.count - 1] = RecEvent(at: e.at, e.kind); continue }
            kept.append(e)
        }
        out.events = kept
        return out
    }

    /// Runs of plain typing (key presses with characters and no ⌘ ⌃ ⌥) become one Type step each (H-A8.10).
    public static func collapseTyping(_ r: Recording) -> Recording {
        var out = r
        var result: [RecEvent] = []
        var text = "", start: Double?
        func flush() { if let s = start, !text.isEmpty { result.append(RecEvent(at: s, .text(text))) }; text = ""; start = nil }
        for e in r.events {
            if case .key(_, let down, let m, let chars) = e.kind, let ch = chars, !ch.isEmpty,
               m.intersection(Mods.bits(.command, .either).union(.bits(.control, .either)).union(.bits(.option, .either))).isEmpty,
               ch.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) {
                if down { if start == nil { start = e.at }; text += ch }
                continue
            }
            if case .key(_, false, _, _) = e.kind, start != nil { continue }
            flush()
            result.append(e)
        }
        flush()
        out.events = result
        return out
    }

    /// Clicks become relative to a window frame (when it stays put) or stay absolute (H-A8.4).
    public static func relative(_ r: Recording, to frame: CGRect) -> Recording {
        var out = r
        out.events = r.events.map { e in
            var e = e
            switch e.kind {
            case .button(let b, let d, let x, let y, let n): e.kind = .button(b, down: d, x: x - frame.minX, y: y - frame.minY, clicks: n)
            case .move(let x, let y): e.kind = .move(x: x - frame.minX, y: y - frame.minY)
            case .drag(let b, let x, let y): e.kind = .drag(b, x: x - frame.minX, y: y - frame.minY)
            default: break
            }
            return e
        }
        return out
    }
}

// MARK: - Settings

public enum FailureMode: String, Codable, CaseIterable, Sendable {
    case log, notify, dialog
    public var label: String { self == .log ? "Write it in the log" : self == .notify ? "Log and show a notification" : "Log and ask: stop, edit or go on" }
}

public struct RecorderSettings: Codable, Hashable, Sendable {
    public var countdownS = 3
    public var sounds = true
    public var recordMoves = false
    public var recordScroll = true
    /// Clicks always at screen positions; off = relative to the front window when it stays put.
    public var absoluteClicks = false
    /// Typing becomes Type steps.
    public var collapseTyping = true
    public init() {}
}

public struct ServerSettings: Codable, Hashable, Sendable {
    public var enabled = false
    public var port = 52_147
    /// Required as ?key=… or an X-Key header; empty = no requests are accepted.
    public var secret = ""
    /// Accept requests from other devices on the network, not only this Mac.
    public var allowNetwork = false
    public init() {}
}

public struct OSCSettings: Codable, Hashable, Sendable {
    public var enabled = false
    public var port = 53_000
    public init() {}
}

/// A rule that rewrites the clipboard as it's copied (H-A4.77).
public struct ClipboardRule: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name = ""
    public var enabled = true
    /// Only when the copied text matches (empty = all text).
    public var match = TextMatch(.contains, "")
    /// Only when copied in these apps (empty = all apps).
    public var apps: [String] = []
    public var ops: [TextFilterOp] = [.cleanTrackingURLs]
    public init(name: String = "") { self.name = name }
}

public struct MacroSettings: Codable, Hashable, Sendable {
    public var failure: FailureMode = .log
    public var recorder = RecorderSettings()
    /// The quick recording (H-A5.211, H-A8.12).
    public var quick = Recording(name: "Quick recording")
    public var server = ServerSettings()
    public var osc = OSCSettings()
    public var clipboardRules: [ClipboardRule] = []
    /// Every running hotkey waits at each step for Step in the debugger (H-A5.206).
    public var stepMode = false
    public init() {}
}

/// What a hotkey passes to its actions as {input} (H-A1.51).
public enum ItemInput: String, Codable, CaseIterable, Sendable {
    case none, selection, clipboard, findPasteboard, text
    public var label: String {
        switch self {
        case .none: return "Nothing"
        case .selection: return "The selected text"
        case .clipboard: return "The clipboard"
        case .findPasteboard: return "The Find text (⌘E)"
        case .text: return "This text"
        }
    }
}
