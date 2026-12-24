import AppKit
import ApplicationServices
import Carbon
import HotkeyCore
import ServiceManagement
import UserNotifications

/// Localised text (M15 adds the tables; English is the key).
func L(_ s: String) -> String { NSLocalizedString(s, comment: "") }

/// Marks key events we post, so our own tap lets them pass and never fires on them (H-A1.46).
let ourEventMark: Int64 = 0x4752_4257  // "GRBW"

/// Everything that reaches outside the app: posting keys, opening things, running commands, changing key mappings,
/// sounds, notifications and alerts. During the self-test it only records what would have happened, so tests never
/// touch the user's Mac.
enum System {
    static var selfTest = false
    static private(set) var recorded: [String] = []
    static func record(_ s: String) { recorded.append(s) }
    static func resetRecorded() { recorded = [] }

    // MARK: Keys

    /// Rewrites what actions send (output overrides, H-A2.22); set by the engine host.
    static var outputFilter: (([Synth]) -> [Synth])?

    /// Posts key events marked as ours. `filtered`: false for the engine's own output, which has its overrides already.
    static func post(_ synths: [Synth], filtered: Bool = true) {
        let synths = filtered ? (outputFilter?(synths) ?? synths) : synths
        if selfTest { return record("post " + synths.map { "\($0.kind == .down ? "↓" : "↑")\($0.mods.glyphs())\($0.key.glyph)" }.joined(separator: " ")) }
        let src = CGEventSource(stateID: .hidSystemState)
        for s in synths {
            switch s.key {
            case .code(let c):
                guard let e = CGEvent(keyboardEventSource: src, virtualKey: c, keyDown: s.kind == .down) else { continue }
                // Modifier keys go out as modifier changes, so apps see ⌃ held (⌃-click, ⌥ menus).
                if KeyCodes.modifierKind[c] != nil { e.type = .flagsChanged }
                e.flags = CGEventFlags(rawValue: s.mods.cgFlags)
                e.setIntegerValueField(.eventSourceUserData, value: ourEventMark)
                e.post(tap: .cgSessionEventTap)
            case .media(let m):
                postMedia(m, down: s.kind == .down, mods: s.mods)
            case .mouse:
                break  // M9
            }
        }
    }

    /// Media and hardware keys (volume, brightness, keyboard light, playback, eject). ⌥⇧ held makes macOS
    /// change volume and brightness in small steps.
    static func postMedia(_ m: MediaKey, down: Bool, mods: Mods = []) {
        if selfTest { return record("media \(mods.glyphs())\(m.name) \(down ? "down" : "up")") }
        let data1 = (Int(m.rawValue) << 16) | ((down ? 0xA : 0xB) << 8)
        let flags = NSEvent.ModifierFlags(rawValue: UInt(down ? 0xA00 : 0xB00) | UInt(mods.cgFlags))
        guard let ev = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags,
                                          timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1),
              let cg = ev.cgEvent else { return }
        cg.setIntegerValueField(.eventSourceUserData, value: ourEventMark)
        cg.post(tap: .cgSessionEventTap)
    }

    /// Types text as keyboard input, independent of the keyboard layout (H-A2 type text).
    static func type(_ text: String) {
        if selfTest { return record("type \(text)") }
        let src = CGEventSource(stateID: .hidSystemState)
        let units = Array(text.utf16)
        var i = 0
        while i < units.count {
            let chunk = Array(units[i..<min(i + 20, units.count)])
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down) else { continue }
                e.flags = []
                chunk.withUnsafeBufferPointer { e.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: $0.baseAddress) }
                e.setIntegerValueField(.eventSourceUserData, value: ourEventMark)
                e.post(tap: .cgSessionEventTap)
            }
            i += 20
            usleep(2000)
        }
    }

    /// The modifiers physically held right now.
    static var heldModifiers: Mods {
        if selfTest { return testHeld }
        return Mods(cgFlags: CGEventSource.flagsState(.hidSystemState).rawValue)
    }
    static var testHeld: Mods = []

    // MARK: Permissions and state

    static var accessibilityGranted: Bool { selfTest ? testAccessibility : AXIsProcessTrusted() }
    static var testAccessibility = true

    /// Shows macOS's own Accessibility request (adds the app to the list, switched off, and opens the pane).
    static func requestAccessibility() {
        if selfTest { return record("request accessibility") }
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// Secure Input: while another app has it on (password fields, some terminals), no hotkey tool sees keys
    /// (H-A1.60). Returns the owning app when known.
    static func secureInput() -> (on: Bool, app: NSRunningApplication?) {
        if selfTest { return (testSecureInput != nil, nil) }
        guard IsSecureEventInputEnabled() else { return (false, nil) }
        var app: NSRunningApplication?
        if let dict = CGSessionCopyCurrentDictionary() as? [String: Any], let pid = dict["kCGSSessionSecureInputPID"] as? Int32 {
            app = NSRunningApplication(processIdentifier: pid)
        }
        return (true, app)
    }
    static var testSecureInput: String?

    enum Pane: String {
        case accessibility = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case keyboard = "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"
        case shortcuts = "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Shortcuts"
        case notifications = "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
        case loginItems = "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
        case inputMonitoring = "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
        /// Accessibility › Keyboard: Sticky Keys and Slow Keys (exact anchor is a hypothesis; the pane opens either way).
        case accessibilityKeyboard = "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?Keyboard"
    }

    static func open(_ pane: Pane) {
        if selfTest { return record("open \(pane)") }
        if let url = URL(string: pane.rawValue) { NSWorkspace.shared.open(url) }
    }

    // MARK: Opening things

    @discardableResult
    static func open(_ url: URL) -> Bool {
        if selfTest { record("open \(url.isFileURL ? url.path : url.absoluteString)"); return true }
        return NSWorkspace.shared.open(url)
    }

    /// Opens (or brings forward) an app by bundle id, falling back to its path.
    static func openApp(_ a: AppRef, completion: @escaping (String?) -> Void) {
        if selfTest { record("open app \(a.bundleID)"); return completion(nil) }
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: a.bundleID) ?? a.path.map { URL(fileURLWithPath: $0) }
        guard let url else { return completion(String(format: L("“%@” isn't installed."), a.name)) }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, err in
            DispatchQueue.main.async { completion(err?.localizedDescription) }
        }
    }

    /// Runs a shell command with the user's login shell; reports the exit status and the first lines of output.
    static func runShell(_ command: String, timeout: TimeInterval = 60, completion: @escaping (Int32, String) -> Void) {
        if selfTest { record("shell \(command)"); return completion(0, "") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
        p.arguments = ["-lc", command]
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        p.terminationHandler = { proc in
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let out = String(decoding: data.prefix(4000), as: UTF8.self)
            DispatchQueue.main.async { completion(proc.terminationStatus, out) }
        }
        do { try p.run() } catch { return completion(-1, error.localizedDescription) }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } }
    }

    // MARK: Key mappings (hidutil, Apple TN2450)

    /// The current system key mapping, so we can leave other tools' entries alone.
    static func userKeyMapping() -> [(src: UInt64, dst: UInt64)] {
        if selfTest { return testMapping }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
        p.arguments = ["property", "--get", "UserKeyMapping"]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        return HIDMapping.parse(text)
    }
    static var testMapping: [(src: UInt64, dst: UInt64)] = []

    // MARK: Feedback

    static func play(_ name: String) {
        if selfTest { return record("sound \(name)") }
        NSSound(named: NSSound.Name(name))?.play()
    }

    /// A tap felt on a Force Touch trackpad (M12, H-A5.183). Nothing happens on other trackpads.
    static func haptic() {
        if selfTest { record("haptic"); return }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }

    static func notify(title: String, body: String) {
        if selfTest { return record("notify \(title)") }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = String(body.prefix(200))
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    /// Asks a question with buttons; returns the index of the button chosen (0 = first). The self-test answers
    /// `testAnswer`.
    @discardableResult
    static func ask(_ message: String, info: String = "", buttons: [String], style: NSAlert.Style = .informational) -> Int {
        if selfTest { record("ask \(message)"); return testAnswer }
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = info
        alert.alertStyle = style
        for b in buttons { alert.addButton(withTitle: b) }
        NSApp.activate(ignoringOtherApps: true)
        let r = alert.runModal()
        return r.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }
    static var testAnswer = 0

    static func reveal(_ url: URL) {
        if selfTest { return record("reveal \(url.lastPathComponent)") }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: Login item

    static func setLaunchAtLogin(_ on: Bool) -> String? {
        if selfTest { record("login item \(on)"); return nil }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch { return error.localizedDescription }
    }

    // MARK: System timings (the defaults behind "0 = system")

    static var doubleClickInterval: TimeInterval { selfTest ? 0.5 : NSEvent.doubleClickInterval }
    static var keyRepeatDelay: TimeInterval { selfTest ? 0.5 : NSEvent.keyRepeatDelay }
    static var keyRepeatInterval: TimeInterval { selfTest ? 0.083 : NSEvent.keyRepeatInterval }
}

/// Reading and changing the hidutil mapping list.
enum HIDMapping {
    /// Parses `hidutil property --get UserKeyMapping` output (a property-list-like dump); Src and Dst may come in
    /// either order inside each entry.
    static func parse(_ text: String) -> [(src: UInt64, dst: UInt64)] {
        var out: [(src: UInt64, dst: UInt64)] = []
        var s: UInt64?, d: UInt64?
        for raw in text.components(separatedBy: CharacterSet(charactersIn: ";\n{}")) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let eq = line.firstIndex(of: "=") else { continue }
            let v = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            let n = v.hasPrefix("0x") ? UInt64(v.dropFirst(2), radix: 16) : UInt64(v)
            if line.hasPrefix("HIDKeyboardModifierMappingSrc") { s = n }
            if line.hasPrefix("HIDKeyboardModifierMappingDst") { d = n }
            if let a = s, let b = d { out.append((a, b)); s = nil; d = nil }
        }
        return out
    }
}
