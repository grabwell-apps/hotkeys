import AppKit
import ApplicationServices
import Carbon
import CryptoKit
import HotkeyCore
import IOKit
import IOKit.hid
import IOKit.ps

/// Reads the Mac's state for conditions (M5): the front app and window through Accessibility (with a short
/// messaging timeout), running apps, devices from the I/O Registry, the input source, displays and power. Reads only.
final class SystemContext: ContextReader, WindowDisplayReader, TouchStateReader {
    func restingFingers() -> RestingFingers { TrackpadController.resting }
    let model: AppModel
    init(model: AppModel) { self.model = model }

    /// Accessibility calls give up after this, so a hung app can't stall the key listener (H-A4.37).
    var timeout: Float { Float(max(10, min(model.doc.settings.context.conditionTimeoutMs, 1000))) / 1000 }

    static func info(_ a: NSRunningApplication) -> RunningApp {
        RunningApp(bundleID: a.bundleIdentifier, name: a.localizedName ?? "", path: a.bundleURL?.path, executable: a.executableURL?.path,
                   pid: a.processIdentifier)
    }

    func frontApp() -> RunningApp? { NSWorkspace.shared.frontmostApplication.map(SystemContext.info) }
    func runningApps() -> [RunningApp] { NSWorkspace.shared.runningApplications.filter { $0.activationPolicy != .prohibited }.map(SystemContext.info) }

    private func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }
    private func appElement(_ pid: pid_t) -> AXUIElement {
        let e = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(e, timeout)
        return e
    }
    private func window(_ w: AXUIElement, app: RunningApp?) -> WindowInfo {
        var frame = CGRect.zero
        if let p = attr(w, kAXPositionAttribute), let s = attr(w, kAXSizeAttribute) {
            var pt = CGPoint.zero, sz = CGSize.zero
            AXValueGetValue(p as! AXValue, .cgPoint, &pt); AXValueGetValue(s as! AXValue, .cgSize, &sz)
            frame = CGRect(origin: pt, size: sz)
        }
        return WindowInfo(title: attr(w, kAXTitleAttribute) as? String ?? "", fullScreen: (attr(w, "AXFullScreen") as? Bool) ?? false,
                          app: app, frame: frame)
    }

    func frontWindow() -> WindowInfo? {
        guard let a = frontApp() else { return nil }
        let el = appElement(a.pid)
        guard let w = attr(el, kAXFocusedWindowAttribute) else { return nil }
        return window(w as! AXUIElement, app: a)
    }

    func windows(of app: AppRef?) -> [WindowInfo] {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(SystemContext.info)
            .filter { a in app.map { $0.matches(a) } ?? true }
        var out: [WindowInfo] = []
        for a in apps {
            guard let ws = attr(appElement(a.pid), kAXWindowsAttribute) as? [AXUIElement] else { continue }
            out += ws.map { window($0, app: a) }
        }
        return out
    }

    func focusedElement() -> [ElementField: String] {
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, timeout)
        guard let f = attr(sys, kAXFocusedUIElementAttribute) else { return [:] }
        let e = f as! AXUIElement
        var out: [ElementField: String] = [:]
        out[.role] = attr(e, kAXRoleAttribute) as? String
        out[.subrole] = attr(e, kAXSubroleAttribute) as? String
        out[.title] = attr(e, kAXTitleAttribute) as? String
        out[.description] = attr(e, kAXDescriptionAttribute) as? String
        out[.identifier] = attr(e, "AXIdentifier") as? String
        // Never read what is typed in a password field.
        if out[.subrole] != kAXSecureTextFieldSubrole, let v = attr(e, kAXValueAttribute) as? String { out[.value] = String(v.prefix(500)) }
        return out
    }

    func devices() -> [DeviceInfo] { System.hidDevices() }
    func keyboardType() -> KeyboardType { KeyboardType(rawValue: System.keyboardType.lowercased()) ?? .unknown }

    func inputSource() -> [InputSourceField: String] {
        guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return [:] }
        func prop(_ k: CFString) -> AnyObject? {
            guard let p = TISGetInputSourceProperty(src, k) else { return nil }
            return Unmanaged<AnyObject>.fromOpaque(p).takeUnretainedValue()
        }
        var out: [InputSourceField: String] = [:]
        out[.id] = prop(kTISPropertyInputSourceID) as? String
        out[.name] = prop(kTISPropertyLocalizedName) as? String
        out[.language] = (prop(kTISPropertyInputSourceLanguages) as? [String])?.first
        return out
    }

    func lockState(_ k: LockKey) -> Bool { System.lockState(k) }
    func mouseButtons() -> Set<Int> {
        let bits = NSEvent.pressedMouseButtons
        return Set((0..<16).filter { bits & (1 << $0) != 0 })
    }

    func pointer() -> PointerInfo {
        let loc = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(loc, $0.frame, false) }) ?? NSScreen.main else { return PointerInfo() }
        let f = screen.frame
        var p = PointerInfo(fx: (loc.x - f.minX) / max(1, f.width), fy: (f.maxY - loc.y) / max(1, f.height), display: screen.localizedName)
        let menuBar = f.maxY - screen.visibleFrame.maxY
        p.overMenuBar = screen == NSScreen.screens.first && loc.y >= f.maxY - max(menuBar, 24)
        // The element under the pointer tells whose window it is (top-left coordinates).
        let top = (NSScreen.screens.first?.frame.maxY ?? f.maxY) - loc.y
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, timeout)
        var el: AXUIElement?
        if AXUIElementCopyElementAtPosition(sys, Float(loc.x), Float(top), &el) == .success, let el {
            var pid: pid_t = 0
            AXUIElementGetPid(el, &pid)
            if let a = NSRunningApplication(processIdentifier: pid) {
                p.overDock = a.bundleIdentifier == "com.apple.dock"
                if !p.overDock && !p.overMenuBar { p.app = SystemContext.info(a) }
            }
        }
        return p
    }

    func displays() -> [String] { NSScreen.screens.map(\.localizedName) }
    func display(of w: WindowInfo) -> String? {
        guard w.frame != .zero, let top = NSScreen.screens.first?.frame.maxY else { return nil }
        let centre = CGPoint(x: w.frame.midX, y: top - w.frame.midY)
        return NSScreen.screens.first { NSMouseInRect(centre, $0.frame, false) }?.localizedName
    }

    func macID() -> String { System.macID }

    func systemValue(_ v: SystemValue) -> Bool {
        switch v {
        case .standardFunctionKeys: return UserDefaults(suiteName: "Apple Global Domain")?.bool(forKey: "com.apple.keyboard.fnState") ?? false
        case .darkMode: return NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        case .onBattery:
            guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
                  let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else { return false }
            return type == kIOPMBatteryPowerKey
        case .externalDisplay:
            return NSScreen.screens.contains { s in
                (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDisplayIsBuiltin($0.uint32Value) == 0 } ?? false
            }
        case .secureInput: return model.secureInputOn
        }
    }

    func now() -> Date { Date() }
    func device(forKey code: UInt16, at time: TimeInterval) -> KeyboardInfo? { HIDTracker.shared.device(forKey: code, at: time) }
    func physicalCode(forKey code: UInt16, at time: TimeInterval) -> UInt16? { HIDTracker.shared.physicalCode(near: time, for: code) }
}

// MARK: - Devices and this Mac

extension System {
    static var testDevices: [DeviceInfo] = []
    /// Left alone by Hide Others and Quit Others (H-A11.47).
    static var excludedApps: [AppRef] = []

    /// HID devices with the identifiers that tell identical ones apart (H-A4.21, H-A4.22, H-A10.45).
    static func hidDevices() -> [DeviceInfo] {
        if selfTest { return testDevices }
        var out: [DeviceInfo] = []
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDDevice"), &it) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(it) }
        func prop(_ s: io_object_t, _ k: String) -> Any? { IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
        while case let s = IOIteratorNext(it), s != 0 {
            defer { IOObjectRelease(s) }
            let page = prop(s, "PrimaryUsagePage") as? Int ?? 0, usage = prop(s, "PrimaryUsage") as? Int ?? 0
            let kind: DeviceInfo.Kind
            switch (page, usage) {
            case (1, 6), (1, 7): kind = .keyboard
            case (1, 1), (1, 2), (13, _): kind = .pointer
            case (1, 4), (1, 5), (1, 8): kind = .gamepad
            default: continue   // vendor-specific and system-control interfaces are not devices people pick
            }
            let d = DeviceInfo(name: prop(s, "Product") as? String ?? L("Device"), vendorID: prop(s, "VendorID") as? Int ?? 0,
                               productID: prop(s, "ProductID") as? Int ?? 0, kind: kind, builtIn: (prop(s, "Built-In") as? Bool) ?? false,
                               serial: prop(s, "SerialNumber") as? String ?? "", location: prop(s, "LocationID") as? Int ?? 0,
                               transport: prop(s, "Transport") as? String ?? "")
            if !out.contains(where: { $0.id == d.id && $0.kind == d.kind }) { out.append(d) }
        }
        return out.sorted { ($0.kind.rawValue, $0.name) < ($1.kind.rawValue, $1.name) }
    }

    /// This Mac, as a hash of its hardware UUID; the UUID itself never goes into the settings file (H-A4.32).
    static let macID: String = {
        if selfTest { return "selftest-mac" }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        defer { IOObjectRelease(service) }
        let uuid = IORegistryEntryCreateCFProperty(service, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String ?? ""
        let digest = SHA256.hash(data: Data(("GrabwellHotkeys:" + uuid).utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }()

    static var macName: String { selfTest ? "Self-test Mac" : (Host.current().localizedName ?? L("This Mac")) }
}

// MARK: - Which keyboard a key came from

/// Watches raw key reports per keyboard (Input Monitoring) so a key press can be traced to its keyboard and to the
/// key really pressed before simple remaps (H-A1.19, H-A4.21, H-A4.38). Runs only while a rule needs it.
final class HIDTracker {
    static let shared = HIDTracker()
    private struct Report { var code: UInt16?; var device: KeyboardInfo; var time: TimeInterval }
    private var manager: IOHIDManager?
    private var thread: Thread?
    private var reports: [Report] = []
    private let lock = NSLock()
    /// Self-test: what the "keyboard" reports.
    var testDevice: KeyboardInfo?
    var testPhysical: [UInt16: UInt16] = [:]

    var running: Bool { manager != nil }
    var access: Bool { System.selfTest || IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted }

    func setNeeded(_ on: Bool) {
        if System.selfTest { return }
        if on { _ = start() } else { stop() }
    }

    private static let timebase: Double = { var t = mach_timebase_info(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) / 1e9 }()

    func start() -> Bool {
        guard manager == nil, access else { return manager != nil }
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(m, [kIOHIDDeviceUsagePageKey: 1, kIOHIDDeviceUsageKey: 6] as CFDictionary)
        let me = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputValueCallback(m, { ctx, _, sender, value in
            guard let ctx, let sender else { return }
            let t = Unmanaged<HIDTracker>.fromOpaque(ctx).takeUnretainedValue()
            let el = IOHIDValueGetElement(value)
            guard IOHIDElementGetUsagePage(el) == 7, IOHIDValueGetIntegerValue(value) != 0 else { return }
            let usage = IOHIDElementGetUsage(el)
            guard usage >= 4, usage < 0xFFFF else { return }
            let dev = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
            func p(_ k: String) -> Any? { IOHIDDeviceGetProperty(dev, k as CFString) }
            let kb = KeyboardInfo(name: p(kIOHIDProductKey) as? String ?? "", vendorID: p(kIOHIDVendorIDKey) as? Int ?? 0,
                                  productID: p(kIOHIDProductIDKey) as? Int ?? 0, builtIn: (p("Built-In") as? Bool) ?? false)
            let code = HIDKey(7 << 32 | UInt64(usage)).keyID?.code
            t.add(Report(code: code, device: kb, time: Double(IOHIDValueGetTimeStamp(value)) * HIDTracker.timebase))
        }, me)
        let th = Thread { [m] in
            IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
            CFRunLoopRun()
        }
        th.name = "Grabwell Hotkeys keyboards"
        th.start()
        guard IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else { return false }
        manager = m; thread = th
        return true
    }

    func stop() {
        guard let m = manager else { return }
        IOHIDManagerClose(m, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = nil; thread?.cancel(); thread = nil
    }

    private func add(_ r: Report) {
        lock.lock(); defer { lock.unlock() }
        reports.append(r)
        if reports.count > 32 { reports.removeFirst(reports.count - 32) }
    }

    /// The report closest in time to a press (it may arrive a moment after the listener sees the key).
    private func nearest(_ time: TimeInterval, _ ok: (Report) -> Bool) -> Report? {
        for attempt in 0..<4 {
            lock.lock()
            let r = reports.filter { abs($0.time - time) < 0.05 && ok($0) }.min { abs($0.time - time) < abs($1.time - time) }
            lock.unlock()
            if r != nil || attempt == 3 { return r }
            usleep(1000)
        }
        return nil
    }

    func device(forKey code: UInt16, at time: TimeInterval) -> KeyboardInfo? {
        if System.selfTest { return testDevice }
        guard running else { return nil }
        return (nearest(time) { $0.code == code } ?? nearest(time) { _ in true })?.device
    }

    func physicalCode(near time: TimeInterval, for code: UInt16) -> UInt16? {
        if System.selfTest { return testPhysical[code] }
        guard running else { return nil }
        return nearest(time) { _ in true }?.code
    }
}

// MARK: - Front app history (H-A9.40)

final class FrontAppHistory {
    static let shared = FrontAppHistory()
    struct Entry: Identifiable { let id = UUID(); let app: RunningApp; let time: Date; let how: String }
    private(set) var entries: [Entry] = []
    func add(_ a: RunningApp, how: String) {
        entries.insert(Entry(app: a, time: Date(), how: how), at: 0)
        if entries.count > 30 { entries.removeLast() }
    }
}

// MARK: - Self-test reader

/// The self-test's Mac: values set by the test, nothing read from the real Mac.
final class TestContextReader: ContextReader, TouchStateReader {
    func restingFingers() -> RestingFingers { TrackpadController.resting }
    let model: AppModel
    init(model: AppModel) { self.model = model }
    var window: WindowInfo?
    var element: [ElementField: String] = [:]
    var input: [InputSourceField: String] = [.id: "com.apple.keylayout.US", .name: "U.S.", .language: "en"]
    var pointerInfo = PointerInfo(display: "Built-in Retina Display")
    var displayNames = ["Built-in Retina Display"]
    var running: [RunningApp] = []
    var values: Set<SystemValue> = []
    var date = Date()

    func frontApp() -> RunningApp? { model.testFrontApp.map { RunningApp(bundleID: $0, name: $0.components(separatedBy: ".").last ?? $0, pid: 1) } }
    func runningApps() -> [RunningApp] { running + (frontApp().map { [$0] } ?? []) }
    func frontWindow() -> WindowInfo? { window }
    func windows(of app: AppRef?) -> [WindowInfo] { window.map { [$0] } ?? [] }
    func focusedElement() -> [ElementField: String] { element }
    func devices() -> [DeviceInfo] { System.testDevices }
    func keyboardType() -> KeyboardType { .ansi }
    func inputSource() -> [InputSourceField: String] { input }
    func lockState(_ k: LockKey) -> Bool { System.lockState(k) }
    func mouseButtons() -> Set<Int> { [] }
    func pointer() -> PointerInfo { pointerInfo }
    func displays() -> [String] { displayNames }
    func macID() -> String { System.macID }
    func systemValue(_ v: SystemValue) -> Bool { v == .secureInput ? model.secureInputOn : values.contains(v) }
    func now() -> Date { date }
    func device(forKey code: UInt16, at time: TimeInterval) -> KeyboardInfo? { HIDTracker.shared.device(forKey: code, at: time) }
    func physicalCode(forKey code: UInt16, at time: TimeInterval) -> UInt16? { HIDTracker.shared.physicalCode(near: time, for: code) }
}
