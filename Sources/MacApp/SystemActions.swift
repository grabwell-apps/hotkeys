import AppKit
import ApplicationServices
import AVFoundation
import Carbon
import CoreAudio
import CoreWLAN
import HotkeyCore
import IOKit.pwr_mgt
import UserNotifications

/// The gateway for M2's actions. Like `System`, every call only records during the self-test.
extension System {
    // MARK: Processes

    /// Runs a program; reports exit status and output (first 20 000 characters).
    static func run(_ path: String, _ args: [String], input: String? = nil, env: [String: String] = [:], timeout: TimeInterval = 60, completion: @escaping (Int32, String) -> Void) {
        if selfTest {
            record("run \(path) \(args.joined(separator: " "))")
            if !env.isEmpty { record("env " + env.keys.sorted().map { "\($0)=\(env[$0]!)" }.joined(separator: " ")) }
            return completion(testRunStatus, testRunOutput)
        }
        let p = Process()
        if !env.isEmpty { p.environment = ProcessInfo.processInfo.environment.merging(env) { _, new in new } }
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out; p.standardError = out
        if let input {
            let inp = Pipe(); p.standardInput = inp
            inp.fileHandleForWriting.write(Data(input.utf8)); try? inp.fileHandleForWriting.close()
        }
        p.terminationHandler = { proc in
            let data = out.fileHandleForReading.readDataToEndOfFile()
            let text = String(decoding: data.prefix(20_000), as: UTF8.self)
            DispatchQueue.main.async { completion(proc.terminationStatus, text) }
        }
        do { try p.run() } catch { return completion(-1, error.localizedDescription) }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } }
    }
    static var testRunStatus: Int32 = 0
    static var testRunOutput = ""

    /// Runs AppleScript in-process. Returns the result text or an error message; "not allowed" errors say where to
    /// give permission (H-A11.23).
    static func appleScript(_ source: String) -> (String?, String?) {
        if selfTest { record("applescript \(source)"); return (testRunOutput, nil) }
        var err: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return (nil, L("The script couldn't be read.")) }
        let r = script.executeAndReturnError(&err)
        if let err {
            let n = err[NSAppleScript.errorNumber] as? Int ?? 0
            let msg = err[NSAppleScript.errorMessage] as? String ?? L("The script failed.")
            if n == -1743 { return (nil, L("Grabwell Hotkeys isn't allowed to control that app. Turn it on in System Settings ▸ Privacy & Security ▸ Automation.")) }
            return (nil, "\(msg) (\(n))")
        }
        return (r.stringValue ?? "", nil)
    }

    // MARK: Keys to one app, text, clipboard

    static func post(_ synths: [Synth], toPID pid: pid_t) {
        if selfTest { return record("post to \(pid) " + synths.map { "\($0.kind == .down ? "↓" : "↑")\($0.mods.glyphs())\($0.key.glyph)" }.joined(separator: " ")) }
        let src = CGEventSource(stateID: .hidSystemState)
        for s in synths {
            guard case .code(let c) = s.key, let e = CGEvent(keyboardEventSource: src, virtualKey: c, keyDown: s.kind == .down) else { continue }
            e.flags = CGEventFlags(rawValue: s.mods.cgFlags)
            e.setIntegerValueField(.eventSourceUserData, value: ourEventMark)
            e.postToPid(pid)
        }
    }

    static var clipboardText: String? {
        get { selfTest ? testClipboard : NSPasteboard.general.string(forType: .string) }
        set {
            if selfTest { testClipboard = newValue; return record("clipboard \(newValue ?? "")") }
            NSPasteboard.general.clearContents()
            if let newValue { NSPasteboard.general.setString(newValue, forType: .string) }
        }
    }
    static var testClipboard: String?
    static var testSelection: String?

    /// Everything on the clipboard, to put back after we borrow it.
    static func saveClipboard() -> [NSPasteboardItem] {
        if selfTest { return [] }
        return (NSPasteboard.general.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for t in item.types { if let d = item.data(forType: t) { copy.setData(d, forType: t) } }
            return copy
        }
    }
    static func restoreClipboard(_ items: [NSPasteboardItem]) {
        if selfTest { return record("restore clipboard") }
        NSPasteboard.general.clearContents()
        if !items.isEmpty { NSPasteboard.general.writeObjects(items) }
    }

    /// The selected text in the front app: presses ⌘C, waits up to 0.6 s for the clipboard to change, then puts
    /// the clipboard back (H-A5.147).
    static func copySelection(_ done: @escaping (String?) -> Void) {
        if selfTest { record("copy selection"); return done(testSelection) }
        let saved = saveClipboard()
        let before = NSPasteboard.general.changeCount
        post([Synth(.down, .code(8), [.leftCommand]), Synth(.up, .code(8), [.leftCommand])])
        let start = Date()
        func check() {
            if NSPasteboard.general.changeCount != before {
                let s = NSPasteboard.general.string(forType: .string)
                restoreClipboard(saved)
                done(s)
            } else if Date().timeIntervalSince(start) > 0.6 {
                done(nil)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(20), execute: check)
            }
        }
        check()
    }

    /// Pastes text through the clipboard and puts the old clipboard back afterwards.
    static func paste(_ text: String) {
        if selfTest { return record("paste \(text)") }
        let saved = saveClipboard()
        clipboardText = text
        post([Synth(.down, .code(9), [.leftCommand]), Synth(.up, .code(9), [.leftCommand])])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { restoreClipboard(saved) }
    }

    // MARK: Apps

    static var frontApp: NSRunningApplication? {
        selfTest ? nil : NSWorkspace.shared.frontmostApplication
    }

    static func runningApp(_ a: AppRef) -> NSRunningApplication? {
        if selfTest { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: a.bundleID).first
    }

    /// The app owning whatever is under the pointer.
    static func appUnderPointer() -> NSRunningApplication? {
        if selfTest { return nil }
        let loc = NSEvent.mouseLocation
        let h = NSScreen.screens.first?.frame.height ?? 0
        var el: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(loc.x), Float(h - loc.y), &el) == .success, let el else { return nil }
        var pid: pid_t = 0
        AXUIElementGetPid(el, &pid)
        return NSRunningApplication(processIdentifier: pid)
    }

    static func appAction(_ verb: AppVerb, _ app: NSRunningApplication) {
        if selfTest { return record("app \(verb.rawValue) \(app.bundleIdentifier ?? "")") }
        let others = NSWorkspace.shared.runningApplications.filter { r in
            r.activationPolicy == .regular && r != app && r.processIdentifier != ProcessInfo.processInfo.processIdentifier && r.bundleIdentifier != "com.apple.finder"
                && !excludedApps.contains(where: { ex in ex.matches(SystemContext.info(r)) })   // H-A11.47
        }
        switch verb {
        case .show: app.unhide(); app.activate()
        case .hide: app.hide()
        case .hideOthers: app.activate(); others.forEach { $0.hide() }
        case .showAll: NSWorkspace.shared.runningApplications.forEach { $0.unhide() }; app.activate()
        case .quit: app.terminate()
        case .quitOthers: others.forEach { $0.terminate() }
        case .forceQuit: app.forceTerminate()
        case .relaunch:
            guard let url = app.bundleURL else { return }
            app.terminate()
            func reopen(_ tries: Int) {
                if app.isTerminated || tries == 0 { NSWorkspace.shared.openApplication(at: url, configuration: .init()) }
                else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { reopen(tries - 1) } }
            }
            reopen(40)
        case .cycleWindows: cycleWindows(app)
        case .bringAllForward: app.activate(options: [.activateAllWindows])
        }
    }

    /// Brings the app's next window forward (its windows through Accessibility).
    static func cycleWindows(_ app: NSRunningApplication) {
        if selfTest { return record("cycle windows \(app.bundleIdentifier ?? "")") }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &v) == .success, let wins = v as? [AXUIElement], wins.count > 1 else {
            app.activate(); return
        }
        // The list is front to back: raise the last (least recently used) one.
        let next = wins.last!
        AXUIElementPerformAction(next, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(next, kAXMainAttribute as CFString, kCFBooleanTrue)
        app.activate()
    }

    // MARK: Menus, services

    /// Chooses a menu item by its titles (case-insensitive) in the app's menu bar (H-A5.33).
    static func pressMenu(_ path: [String], in app: NSRunningApplication?) -> String? {
        if selfTest { record("menu \(path.joined(separator: " > "))"); return nil }
        guard let app else { return L("No app is in front.") }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        func attr<T>(_ el: AXUIElement, _ n: String) -> T? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(el, n as CFString, &v) == .success ? v as? T : nil }
        guard var el: AXUIElement = attr(root, kAXMenuBarAttribute) else { return L("That app has no menu bar Accessibility can read.") }
        for (i, title) in path.enumerated() {
            var kids: [AXUIElement] = attr(el, kAXChildrenAttribute) ?? []
            // Menu bar items hold one menu whose children are the items.
            if i > 0, kids.count == 1, (attr(kids[0], kAXRoleAttribute) as String?) == (kAXMenuRole as String) { kids = attr(kids[0], kAXChildrenAttribute) ?? [] }
            guard let hit = kids.first(where: { ((attr($0, kAXTitleAttribute) as String?) ?? "").compare(title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) else {
                return String(format: L("No menu item “%@” in %@."), path[...i].joined(separator: " ▸ "), app.localizedName ?? "")
            }
            el = hit
        }
        let r = AXUIElementPerformAction(el, kAXPressAction as CFString)
        return r == .success ? nil : String(format: L("The menu item couldn't be chosen (%d)."), r.rawValue)
    }

    /// Presses a menu bar extra of a system process (the clock opens Notification Centre; Control Centre).
    static func pressMenuExtra(bundleID: String, identifier: String) -> String? {
        if selfTest { record("menu extra \(identifier)"); return nil }
        guard let proc = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return L("That part of macOS isn't running.") }
        let ax = AXUIElementCreateApplication(proc.processIdentifier)
        var bar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, kAXExtrasMenuBarAttribute as CFString, &bar) == .success else { return L("macOS didn't show its menu bar items.") }
        var kids: CFTypeRef?
        AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &kids)
        for k in (kids as? [AXUIElement]) ?? [] {
            var id: CFTypeRef?
            AXUIElementCopyAttributeValue(k, "AXIdentifier" as CFString, &id)
            if (id as? String) == identifier { AXUIElementPerformAction(k, kAXPressAction as CFString); return nil }
        }
        return L("That menu bar item wasn't found.")
    }

    static func performService(_ name: String, text: String) -> Bool {
        if selfTest { record("service \(name)"); return true }
        let pb = NSPasteboard(name: NSPasteboard.Name("app.grabwell.hotkeys.service"))
        pb.clearContents(); pb.setString(text, forType: .string)
        return NSPerformService(name, pb)
    }

    /// Right click at the pointer, which opens the context menu there.
    static func rightClickAtPointer() {
        if selfTest { return record("right click") }
        let src = CGEventSource(stateID: .hidSystemState)
        let pos = CGEvent(source: nil)?.location ?? .zero
        for t in [CGEventType.rightMouseDown, .rightMouseUp] {
            let e = CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: pos, mouseButton: .right)
            e?.setIntegerValueField(.eventSourceUserData, value: ourEventMark)
            e?.post(tap: .cgSessionEventTap)
        }
    }

    // MARK: Opening with options

    static func open(_ urls: [URL], with app: AppRef?, background: Bool, completion: @escaping (String?) -> Void) {
        if selfTest { record("open \(urls.map { $0.isFileURL ? $0.path : $0.absoluteString }.joined(separator: " "))" + (app.map { " with \($0.bundleID)" } ?? "") + (background ? " background" : "")); return completion(nil) }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = !background
        if let app {
            guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) ?? app.path.map({ URL(fileURLWithPath: $0) }) else {
                return completion(String(format: L("“%@” isn't installed."), app.name))
            }
            NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: cfg) { _, e in DispatchQueue.main.async { completion(e?.localizedDescription) } }
        } else if urls.count == 1, !urls[0].isFileURL {
            NSWorkspace.shared.open(urls[0], configuration: cfg) { _, e in DispatchQueue.main.async { completion(e?.localizedDescription) } }
        } else {
            for u in urls { NSWorkspace.shared.open(u) }
            completion(nil)
        }
    }

    static func openApp(at url: URL, options: OpenAppOptions, completion: @escaping (String?) -> Void) {
        if selfTest { record("launch \(url.lastPathComponent)\(options.newInstance ? " new" : "")\(options.hidden ? " hidden" : "") \(options.arguments.joined(separator: " "))"); return completion(nil) }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = !options.hidden
        cfg.hides = options.hidden
        cfg.createsNewApplicationInstance = options.newInstance
        cfg.arguments = options.arguments
        NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, e in DispatchQueue.main.async { completion(e?.localizedDescription) } }
    }

    static func setDefaultBrowser(_ a: AppRef, completion: @escaping (String?) -> Void) {
        if selfTest { record("default browser \(a.bundleID)"); return completion(nil) }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: a.bundleID) else { return completion(String(format: L("“%@” isn't installed."), a.name)) }
        NSWorkspace.shared.setDefaultApplication(at: url, toOpenURLsWithScheme: "http") { e in DispatchQueue.main.async { completion(e?.localizedDescription) } }
    }

    // MARK: macOS shortcut settings

    static func symbolicHotkeys() -> [String: Any]? {
        if selfTest { return testSymbolic }
        return UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys")
    }
    static var testSymbolic: [String: Any]? = [:]

    // MARK: Sound

    static func setVolume(_ percent: Int) -> String? {
        appleScript("set volume output volume \(max(0, min(100, percent)))").1
    }

    static func speak(_ text: String) {
        if selfTest { return record("speak \(text)") }
        speech.stopSpeaking(at: .immediate)
        speech.speak(AVSpeechUtterance(string: text))
    }
    private static let speech = AVSpeechSynthesizer()

    /// A system sound by name (Glass, Ping…) or a sound file.
    static func playSound(_ s: String) -> String? {
        if selfTest { record("sound \(s)"); return nil }
        let sound = s.contains("/") ? NSSound(contentsOfFile: (s as NSString).expandingTildeInPath, byReference: true) : NSSound(named: NSSound.Name(s))
        guard let sound else { return String(format: L("No sound “%@”."), s) }
        sound.play(); return nil
    }
    static var systemSounds: [String] {
        let dir = "/System/Library/Sounds"
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).map { ($0 as NSString).deletingPathExtension }.sorted()
    }

    static func notify(title: String, subtitle: String, body: String, sound: Bool) {
        if selfTest { return record("notify \(title)") }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let c = UNMutableNotificationContent()
            c.title = title; c.subtitle = subtitle; c.body = String(body.prefix(500))
            if sound { c.sound = .default }
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
        }
    }

    // MARK: Audio devices (Core Audio)

    struct AudioDevice: Hashable { let id: AudioDeviceID; let name: String; let output: Bool; let input: Bool }

    static func audioDevices() -> [AudioDevice] {
        if selfTest { return [AudioDevice(id: 1, name: "Test Speakers", output: true, input: false), AudioDevice(id: 2, name: "Test Mic", output: false, input: true)] }
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            var nameAddr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var name: Unmanaged<CFString>?
            var s = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(id, &nameAddr, 0, nil, &s, &name) == noErr, let n = name?.takeRetainedValue() as String? else { return nil }
            func has(_ scope: AudioObjectPropertyScope) -> Bool {
                var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: scope, mElement: kAudioObjectPropertyElementMain)
                var sz: UInt32 = 0
                return AudioObjectGetPropertyDataSize(id, &a, 0, nil, &sz) == noErr && sz > 0
            }
            return AudioDevice(id: id, name: n, output: has(kAudioDevicePropertyScopeOutput), input: has(kAudioDevicePropertyScopeInput))
        }
    }

    static func setDefaultAudio(_ name: String, input: Bool) -> String? {
        if selfTest { record("audio \(input ? "input" : "output") \(name)"); return nil }
        guard let d = audioDevices().first(where: { $0.name == name && (input ? $0.input : $0.output) }) else {
            return String(format: L("No audio device “%@” is connected."), name)
        }
        var addr = AudioObjectPropertyAddress(mSelector: input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = d.id
        let r = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &id)
        return r == noErr ? nil : L("macOS didn't switch the audio device.")
    }

    /// Mutes or unmutes the default input; returns the new state, or nil if the device can't be muted.
    static func toggleMicMute() -> Bool? {
        if selfTest { record("mic mute"); return true }
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var dev = AudioDeviceID(0); var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr else { return nil }
        var m = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var muted: UInt32 = 0; size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectHasProperty(dev, &m), AudioObjectGetPropertyData(dev, &m, 0, nil, &size, &muted) == noErr else { return nil }
        var new: UInt32 = muted == 0 ? 1 : 0
        guard AudioObjectSetPropertyData(dev, &m, 0, nil, size, &new) == noErr else { return nil }
        return new == 1
    }

    // MARK: Input sources

    struct InputSource: Hashable { let id: String; let name: String }

    static func inputSources() -> [InputSource] {
        if selfTest { return [InputSource(id: "com.apple.keylayout.US", name: "U.S."), InputSource(id: "com.apple.keylayout.British", name: "British")] }
        let props = [kTISPropertyInputSourceIsSelectCapable: true, kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource!] as CFDictionary
        guard let list = TISCreateInputSourceList(props, false)?.takeRetainedValue() as? [TISInputSource] else { return [] }
        return list.compactMap { src in
            guard let idp = TISGetInputSourceProperty(src, kTISPropertyInputSourceID), let np = TISGetInputSourceProperty(src, kTISPropertyLocalizedName) else { return nil }
            return InputSource(id: Unmanaged<CFString>.fromOpaque(idp).takeUnretainedValue() as String,
                               name: Unmanaged<CFString>.fromOpaque(np).takeUnretainedValue() as String)
        }
    }

    /// Selects a source by id; empty id = the next one in the list.
    static func selectInputSource(_ id: String) -> String? {
        if selfTest { record("input source \(id.isEmpty ? "next" : id)"); return nil }
        let props = [kTISPropertyInputSourceIsSelectCapable: true, kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource!] as CFDictionary
        guard let list = TISCreateInputSourceList(props, false)?.takeRetainedValue() as? [TISInputSource], !list.isEmpty else { return L("No input sources found.") }
        func sid(_ s: TISInputSource) -> String { TISGetInputSourceProperty(s, kTISPropertyInputSourceID).map { Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String } ?? "" }
        let target: TISInputSource?
        if id.isEmpty {
            let current = sid(TISCopyCurrentKeyboardInputSource().takeRetainedValue())
            let i = list.firstIndex { sid($0) == current } ?? -1
            target = list[(i + 1) % list.count]
        } else {
            target = list.first { sid($0) == id }
        }
        guard let target else { return String(format: L("The input source “%@” isn't turned on in Keyboard settings."), id) }
        return TISSelectInputSource(target) == noErr ? nil : L("macOS didn't switch the input source.")
    }

    // MARK: Power

    /// Keeps the Mac (and display) awake until `stopKeepAwake`, or for `minutes`.
    static func keepAwake(minutes: Int) -> Bool {
        if keepAwakeID != 0 { stopKeepAwake(); return false }
        if selfTest { record("keep awake \(minutes)"); keepAwakeID = 1; return true }
        var id: IOPMAssertionID = 0
        guard IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                          "Grabwell Hotkeys: keep awake" as CFString, &id) == kIOReturnSuccess else { return false }
        keepAwakeID = id
        if minutes > 0 {
            let mine = id
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(minutes * 60)) { if keepAwakeID == mine { stopKeepAwake() } }
        }
        return true
    }
    static func stopKeepAwake() {
        if selfTest { record("keep awake off"); keepAwakeID = 0; return }
        if keepAwakeID != 0 { IOPMAssertionRelease(keepAwakeID) }
        keepAwakeID = 0
    }
    static var keepAwakeOn: Bool { keepAwakeID != 0 }
    private static var keepAwakeID: IOPMAssertionID = 0

    static func wifi(_ s: Switch) -> String? {
        if selfTest { record("wifi \(s.rawValue)"); return nil }
        guard let i = CWWiFiClient.shared().interface() else { return L("This Mac has no Wi-Fi.") }
        let on = s == .toggle ? !i.powerOn() : s == .on
        do { try i.setPower(on); return nil } catch { return error.localizedDescription }
    }

    // MARK: Tools

    static func pickColor(_ done: @escaping (String?) -> Void) {
        if selfTest { record("color picker"); return done("#FF8800") }
        NSColorSampler().show { color in
            guard let c = color?.usingColorSpace(.sRGB) else { return done(nil) }
            done(String(format: "#%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255))))
        }
    }

    static func showColorPanel() {
        if selfTest { return record("color panel") }
        NSApp.activate(ignoringOtherApps: true)
        NSColorPanel.shared.orderFront(nil)
    }

    static func openSystemApp(_ candidates: [String]) -> String? {
        if selfTest { record("open \(candidates[0])"); return nil }
        guard let path = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else { return L("That part of macOS isn't on this Mac.") }
        NSWorkspace.shared.open(URL(fileURLWithPath: path)); return nil
    }
}
