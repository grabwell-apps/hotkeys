import AppKit
import Carbon
import HotkeyCore
import IOKit
import IOKit.hid
import IOKit.hidsystem

/// Keyboard-level system routes for M3: the hidutil key mapping per keyboard, connected keyboards, lock keys and
/// the Caps Lock light, the F-key mode, key repeat, the current layout's characters, menu shortcuts in other apps'
/// preferences, and mouse buttons. Like the rest of `System`, the self-test records instead of touching the Mac.
extension System {
    // MARK: Key mapping

    /// Sets the system key mapping for all keyboards, or for one keyboard (TN2450 "matching"). It lasts until restart.
    static func setKeyMapping(_ pairs: [HIDPair], keyboard: KeyboardInfo? = nil) -> Bool {
        let json = "{\"UserKeyMapping\":[" + pairs.map { "{\"HIDKeyboardModifierMappingSrc\":\($0.src.usage),\"HIDKeyboardModifierMappingDst\":\($0.dst.usage)}" }.joined(separator: ",") + "]}"
        var args = ["property"]
        if let k = keyboard { args += ["--matching", "{\"VendorID\":\(k.vendorID),\"ProductID\":\(k.productID)}"] }
        args += ["--set", json]
        if selfTest {
            record("hidutil" + (keyboard.map { " [\($0.name)]" } ?? "") + " " + pairs.map(\.description).joined(separator: ", "))
            if keyboard == nil { testMapping = pairs.map { ($0.src.usage, $0.dst.usage) } }
            return true
        }
        return hidutil(args) != nil
    }

    static func keyMapping() -> [HIDPair] { userKeyMapping().map { HIDPair(src: $0.src, dst: $0.dst) } }

    @discardableResult
    static func hidutil(_ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
        p.arguments = args
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        return p.terminationStatus == 0 ? text : nil
    }

    /// Caps Lock toggles on a quick tap (0) or after macOS's usual short hold (H-A2.31; hypothesis, not tested).
    static func setCapsLockQuickTap(_ on: Bool) {
        let key = "capsDelayOriginal"
        if selfTest { return record("caps lock quick tap \(on)") }
        if on {
            if UserDefaults.standard.object(forKey: key) == nil,
               let v = hidutil(["property", "--get", "CapsLockDelayOverride"])?.trimmingCharacters(in: .whitespacesAndNewlines), let n = Int(v) {
                UserDefaults.standard.set(n, forKey: key)
            }
            hidutil(["property", "--set", "{\"CapsLockDelayOverride\":0}"])
        } else if let n = UserDefaults.standard.object(forKey: key) as? Int {
            hidutil(["property", "--set", "{\"CapsLockDelayOverride\":\(n)}"])
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    // MARK: Keyboards

    /// Connected keyboards, from the I/O Registry (no permission needed).
    static func keyboards() -> [KeyboardInfo] {
        if selfTest { return testKeyboards }
        var out: [KeyboardInfo] = []
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDDevice"), &it) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(it) }
        func prop(_ s: io_object_t, _ k: String) -> Any? { IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
        while case let s = IOIteratorNext(it), s != 0 {
            defer { IOObjectRelease(s) }
            guard (prop(s, "PrimaryUsagePage") as? Int) == 1, (prop(s, "PrimaryUsage") as? Int) == 6 else { continue }
            let k = KeyboardInfo(name: prop(s, "Product") as? String ?? L("Keyboard"), vendorID: prop(s, "VendorID") as? Int ?? 0,
                                 productID: prop(s, "ProductID") as? Int ?? 0, builtIn: (prop(s, "Built-In") as? Bool) ?? false)
            if !out.contains(k) { out.append(k) }
        }
        return out.sorted { ($0.builtIn ? 0 : 1, $0.name) < ($1.builtIn ? 0 : 1, $1.name) }
    }
    static var testKeyboards: [KeyboardInfo] = []

    /// The physical layout macOS reports: "ANSI", "ISO" or "JIS" (used to draw the on-screen keyboard).
    static var keyboardType: String {
        if selfTest { return "ANSI" }
        switch KBGetLayoutType(Int16(LMGetKbdType())) {
        case OSType(kKeyboardISO): return "ISO"
        case OSType(kKeyboardJIS): return "JIS"
        default: return "ANSI"
        }
    }

    // MARK: Lock keys and the Caps Lock light

    private static func hidSystem() -> io_connect_t? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var connect: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connect) == KERN_SUCCESS else { return nil }
        return connect
    }

    static func lockState(_ k: LockKey) -> Bool {
        if selfTest { return testLocks.contains(k) }
        guard let c = hidSystem() else { return false }
        defer { IOServiceClose(c) }
        var on = false
        IOHIDGetModifierLockState(c, Int32(k == .capsLock ? kIOHIDCapsLockState : kIOHIDNumLockState), &on)
        return on
    }

    /// Turns Caps Lock or Num Lock on or off (H-A2.33).
    @discardableResult
    static func setLock(_ k: LockKey, _ change: LockChange) -> Bool {
        let now = lockState(k)
        let want = change == .toggle ? !now : change == .on
        if selfTest {
            record("\(k.label) \(want ? "on" : "off")")
            if want { testLocks.insert(k) } else { testLocks.remove(k) }
            return true
        }
        guard want != now, let c = hidSystem() else { return true }
        defer { IOServiceClose(c) }
        return IOHIDSetModifierLockState(c, Int32(k == .capsLock ? kIOHIDCapsLockState : kIOHIDNumLockState), want) == KERN_SUCCESS
    }
    static var testLocks: Set<LockKey> = []

    /// Sets the Caps Lock light on every keyboard (H-A2.32). Opening keyboards may need Input Monitoring.
    static func setCapsLight(_ s: Switch) -> String? {
        if selfTest { record("caps light \(s.rawValue)"); return nil }
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(m, [kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 6] as CFDictionary)
        guard IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess,
              let devices = IOHIDManagerCopyDevices(m) as? Set<IOHIDDevice> else {
            return L("Couldn't reach the keyboard light. Allow Grabwell Hotkeys under Input Monitoring in System Settings.")
        }
        defer { IOHIDManagerClose(m, IOOptionBits(kIOHIDOptionsTypeNone)) }
        var done = false
        for d in devices {
            let match = [kIOHIDElementUsagePageKey: 0x08, kIOHIDElementUsageKey: 0x02] as CFDictionary
            guard let els = IOHIDDeviceCopyMatchingElements(d, match, IOOptionBits(kIOHIDOptionsTypeNone)) as? [IOHIDElement] else { continue }
            for e in els {
                var on = s == .on
                if s == .toggle {
                    var current = Unmanaged.passRetained(IOHIDValueCreateWithIntegerValue(kCFAllocatorDefault, e, 0, 0))
                    if IOHIDDeviceGetValue(d, e, &current) == kIOReturnSuccess { on = IOHIDValueGetIntegerValue(current.takeUnretainedValue()) == 0 }
                }
                let value = IOHIDValueCreateWithIntegerValue(kCFAllocatorDefault, e, 0, on ? 1 : 0)
                if IOHIDDeviceSetValue(d, e, value) == kIOReturnSuccess { done = true }
            }
        }
        return done ? nil : L("No keyboard accepted the Caps Lock light change.")
    }

    // MARK: Function keys

    /// Whether F1, F2… act as standard function keys (the "Use F1, F2, etc. keys as standard function keys" setting).
    static var functionKeysStandard: Bool {
        if selfTest { return testFnState }
        return UserDefaults.standard.bool(forKey: "com.apple.keyboard.fnState")
    }
    static var testFnState = false

    /// Changes the F-key mode now and in the preference System Settings shows (H-A2.35; not tested on a real Mac).
    static func setFunctionKeysStandard(_ on: Bool) -> String? {
        if selfTest { testFnState = on; record("function keys standard \(on)"); return nil }
        CFPreferencesSetValue("com.apple.keyboard.fnState" as CFString, on as CFBoolean, kCFPreferencesAnyApplication,
                              kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard let c = hidSystem() else { return L("Couldn't change the function-key mode.") }
        defer { IOServiceClose(c) }
        var mode: UInt32 = on ? 1 : 0
        let r = IOHIDSetParameter(c, "HIDFKeyMode" as CFString, &mode, IOByteCount(MemoryLayout<UInt32>.size))
        DistributedNotificationCenter.default().postNotificationName(NSNotification.Name("com.apple.keyboard.fnstatedidchange"), object: nil, userInfo: nil, deliverImmediately: true)
        return r == KERN_SUCCESS ? nil : L("macOS refused the function-key mode change.")
    }

    /// What the 🌐 key does in macOS (H-A2.34): 0 nothing, 1 input source, 2 emoji, 3 dictation; nil = macOS default.
    static var globeKeyUsage: Int? {
        if selfTest { return 2 }
        return UserDefaults(suiteName: "com.apple.HIToolbox")?.object(forKey: "AppleFnUsageType") as? Int
    }

    // MARK: Key repeat (H-A3.31)

    /// In 15 ms units, as macOS stores them: delay until repeat (15…120) and repeat interval (2…120).
    static var keyRepeat: (initial: Int, interval: Int) {
        if selfTest { return testRepeat }
        let ud = UserDefaults.standard
        return (ud.object(forKey: "InitialKeyRepeat") as? Int ?? 25, ud.object(forKey: "KeyRepeat") as? Int ?? 6)
    }
    static var testRepeat = (initial: 25, interval: 6)

    /// Saved to the system preference; apps pick it up after they restart (macOS reads it at login).
    static func setKeyRepeat(initial: Int, interval: Int) {
        if selfTest { testRepeat = (initial, interval); return record("key repeat \(initial) \(interval)") }
        CFPreferencesSetValue("InitialKeyRepeat" as CFString, initial as CFNumber, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSetValue("KeyRepeat" as CFString, interval as CFNumber, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    // MARK: Notices

    /// Keyboards whose modifier keys were changed in System Settings › Keyboard › Modifier Keys (H-A2.25).
    static func macModifierChanges() -> [String] {
        if selfTest { return testModifierChanges }
        guard let keys = CFPreferencesCopyKeyList(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost) as? [String] else { return [] }
        return keys.filter { k in
            k.hasPrefix("com.apple.keyboard.modifiermapping") &&
                ((CFPreferencesCopyValue(k as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost) as? [Any])?.isEmpty == false)
        }
    }
    static var testModifierChanges: [String] = []

    /// Other keyboard tools that are running and may change keys before or after us (H-A11.65).
    static func knownTools() -> [String] {
        if selfTest { return testTools }
        let known: [String: String] = [
            "org.pqrs.Karabiner-Elements.Settings": "Karabiner-Elements", "org.pqrs.Karabiner-Menu": "Karabiner-Elements",
            "org.pqrs.Karabiner-NotificationWindow": "Karabiner-Elements",
            "com.hegenberg.BetterTouchTool": "BetterTouchTool", "com.stairways.keyboardmaestro.engine": "Keyboard Maestro",
            "org.hammerspoon.Hammerspoon": "Hammerspoon", "com.raycast.macos": "Raycast", "com.runningwithcrayons.Alfred": "Alfred",
            "com.knollsoft.Rectangle": "Rectangle", "com.lwouis.alt-tab-macos": "AltTab",
        ]
        var out: [String] = []
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier, let n = known[id], !out.contains(n) { out.append(n) }
        }
        return out.sorted()
    }
    static var testTools: [String] = []

    // MARK: App menu shortcuts (H-A1.89)

    /// The menu shortcuts set for an app (nil = All Applications), title → key string.
    static func menuEquivalents(_ bundleID: String?) -> [String: String] {
        if selfTest { return testMenuEquivalents[bundleID ?? "*"] ?? [:] }
        let app = (bundleID.map { $0 as CFString }) ?? kCFPreferencesAnyApplication
        return CFPreferencesCopyValue("NSUserKeyEquivalents" as CFString, app, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String: String] ?? [:]
    }
    static var testMenuEquivalents: [String: [String: String]] = [:]

    /// Adds, changes (keys) or removes (nil) one menu shortcut. The app sees it after it restarts.
    @discardableResult
    static func setMenuEquivalent(_ bundleID: String?, title: String, keys: String?) -> Bool {
        var d = menuEquivalents(bundleID)
        d[title] = keys
        if selfTest {
            testMenuEquivalents[bundleID ?? "*"] = d
            record("menu key \(bundleID ?? "all apps") \(MenuKeyEquivalents.typedTitle(title)) = \(keys ?? "none")")
            return true
        }
        let app = (bundleID.map { $0 as CFString }) ?? kCFPreferencesAnyApplication
        CFPreferencesSetValue("NSUserKeyEquivalents" as CFString, d.isEmpty ? nil : d as CFDictionary, app, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        return CFPreferencesSynchronize(app, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    /// Apps that already have menu shortcuts set, from the list System Settings keeps.
    static func appsWithMenuShortcuts() -> [String] {
        if selfTest { return testMenuEquivalents.keys.filter { $0 != "*" }.sorted() }
        let ua = UserDefaults(suiteName: "com.apple.universalaccess")
        return (ua?.array(forKey: "com.apple.custommenu.apps") as? [String]) ?? []
    }

    // MARK: Mouse buttons (key → mouse button, H-A2.19)

    static func mouse(_ button: Int, down: Bool) {
        if selfTest { return record("mouse \(button) \(down ? "down" : "up")") }
        let loc = CGEvent(source: nil)?.location ?? .zero
        let type: CGEventType
        switch button {
        case 0: type = down ? .leftMouseDown : .leftMouseUp
        case 1: type = down ? .rightMouseDown : .rightMouseUp
        default: type = down ? .otherMouseDown : .otherMouseUp
        }
        let src = CGEventSource(stateID: .hidSystemState)
        guard let e = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: loc,
                              mouseButton: CGMouseButton(rawValue: UInt32(max(0, button))) ?? .center) else { return }
        e.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button))
        e.setIntegerValueField(.eventSourceUserData, value: ourEventMark)
        e.post(tap: .cghidEventTap)
    }
}

/// The characters the current keyboard layout types on each key, for the on-screen keyboard (H-A1.17) and for
/// combos that follow the layout (H-A1.15, H-A2.48).
enum KeyLayout {
    private(set) static var map: [UInt16: String] = [:]
    private(set) static var shifted: [UInt16: String] = [:]

    static func refresh() {
        if System.selfTest {
            map = [:]
            for c in KeyCodes.allCodes where KeyCodes.glyph(c).count == 1 { map[c] = KeyCodes.glyph(c).lowercased() }
            shifted = map.mapValues { $0.uppercased() }
            return
        }
        map = [:]; shifted = [:]
        guard let src = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            let layout = base.assumingMemoryBound(to: UCKeyboardLayout.self)
            for c in KeyCodes.allCodes where KeyCodes.modifierKind[c] == nil {
                for shift in [false, true] {
                    var dead: UInt32 = 0
                    var chars = [UniChar](repeating: 0, count: 4)
                    var len = 0
                    let mods: UInt32 = shift ? UInt32(shiftKey >> 8) & 0xFF : 0
                    let st = UCKeyTranslate(layout, c, UInt16(kUCKeyActionDisplay), mods, UInt32(LMGetKbdType()),
                                            OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &len, &chars)
                    guard st == noErr, len > 0 else { continue }
                    let s = String(utf16CodeUnits: chars, count: len)
                    guard let u = s.unicodeScalars.first, !CharacterSet.controlCharacters.contains(u), s != " " else { continue }
                    if shift { shifted[c] = s } else { map[c] = s }
                }
            }
        }
    }

    static func character(_ code: UInt16) -> String? {
        if map.isEmpty { refresh() }
        return map[code]
    }

    static func code(for ch: String) -> UInt16? {
        if map.isEmpty { refresh() }
        let l = ch.lowercased()
        return map.first { $0.value.lowercased() == l }?.key
    }

    /// What a key shows: the layout's character for typing keys, the key's glyph otherwise.
    static func label(_ code: UInt16) -> String {
        if let c = character(code), KeyCodes.glyph(code).count == 1 { return c.uppercased() }
        return KeyCodes.glyph(code)
    }
}

/// Raw key reports straight from the keyboards, for keys macOS has no code for (H-A2.14). Needs Input Monitoring.
final class RawKeyWatcher {
    static let shared = RawKeyWatcher()
    private var manager: IOHIDManager?
    var onKey: ((HIDKey) -> Void)?

    var access: Bool { System.selfTest || IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted }

    func start() -> Bool {
        if System.selfTest { return true }
        guard manager == nil else { return true }
        if !access { _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent); if !access { return false } }
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatchingMultiple(m, [[kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 6],
                                                  [kIOHIDDeviceUsagePageKey: 0x0C, kIOHIDDeviceUsageKey: 1]] as CFArray)
        let me = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputValueCallback(m, { ctx, _, _, value in
            guard let ctx else { return }
            let w = Unmanaged<RawKeyWatcher>.fromOpaque(ctx).takeUnretainedValue()
            let el = IOHIDValueGetElement(value)
            let page = IOHIDElementGetUsagePage(el), usage = IOHIDElementGetUsage(el)
            guard IOHIDValueGetIntegerValue(value) != 0, usage != 0, usage < 0xFFFF, page != 0xFF00 else { return }
            if page == 7 && (usage < 4 || usage == 0xFFFFFFFF) { return }
            let k = HIDKey(UInt64(page) << 32 | UInt64(usage))
            DispatchQueue.main.async { w.onKey?(k) }
        }, me)
        IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        guard IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else { return false }
        manager = m
        return true
    }

    func stop() {
        guard let m = manager else { return }
        IOHIDManagerUnscheduleFromRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerClose(m, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = nil
    }
}
