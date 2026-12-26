import AppKit
import CoreAudio
import CoreWLAN
import HotkeyCore
import IOBluetooth
import IOKit
import IOKit.ps
import IOKit.usb

/// Watches the Mac for the events of "When…" triggers and fires them (M11: H-A4.56–H-A4.86). Only what some trigger
/// needs is watched. The self-test starts nothing: it calls `fireWhen` and the pure helpers directly.
final class WhenWatcher {
    private weak var controller: AppController?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var timers: [Timer] = []
    private var scheduleTimers: [Timer] = []
    private var watching: Set<WhenKind> = []
    private var folderSources: [DispatchSourceFileSystemObject] = []
    private var usbPorts: [IONotificationPortRef] = []
    private var usbIterators: [io_iterator_t] = []
    private var btNotes: [IOBluetoothUserNotification] = []
    private var audioListeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    // Last seen values, to fire on changes only.
    private var battery: (percent: Double, onAC: Bool)?
    private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    private var displays: [String] = []
    private var wifi: String?
    private var idleFired: Set<String> = []
    private var lastIdle = 0.0
    private var clipCount = NSPasteboard.general.changeCount
    private var ourClipCount = -1
    private var frontWindow: WinRef?
    private var windowIDs: [Int: WinRef] = [:]
    private var scriptOutputs: [String: String] = [:]
    private var settleWork: [String: DispatchWorkItem] = [:]
    private var folderContents: [String: Set<String>] = [:]

    init(controller: AppController) { self.controller = controller }

    /// The triggers in use (enabled hotkeys in enabled groups).
    func triggers() -> [WhenTrigger] {
        guard let doc = controller?.model.doc else { return [] }
        return doc.items.flatMap { item -> [WhenTrigger] in
            guard item.enabled, doc.group(item.group)?.enabled != false else { return [] }
            return item.triggers.compactMap { t in if t.enabled, case .when(let w) = t.kind { return w }; return nil }
        }
    }

    /// Settings changed: watch what the triggers now need.
    func reload() {
        stop()
        guard !System.selfTest, let c = controller else { return }
        let all = triggers()
        watching = Set(all.map(\.kind))
        let needClipboard = watching.contains(.clipboardChanged) || c.model.doc.settings.macros.clipboardRules.contains(where: \.enabled)
        guard !watching.isEmpty || needClipboard else { return }

        let ws = NSWorkspace.shared.notificationCenter
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ body: @escaping (Notification) -> Void) {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main, using: body)))
        }
        func app(_ n: Notification) -> NSRunningApplication? { n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication }
        func appEvent(_ k: WhenKind, _ name: Notification.Name) {
            guard watching.contains(k) else { return }
            on(ws, name) { [weak self] n in
                guard let a = app(n) else { return }
                self?.fire(WhenEvent(k, bundleID: a.bundleIdentifier, appName: a.localizedName ?? "", text: a.localizedName ?? "", values: ["AppName": a.localizedName ?? "", "AppBundle": a.bundleIdentifier ?? ""]))
            }
        }
        appEvent(.appLaunched, NSWorkspace.didLaunchApplicationNotification)
        appEvent(.appQuit, NSWorkspace.didTerminateApplicationNotification)
        appEvent(.appActivated, NSWorkspace.didActivateApplicationNotification)
        appEvent(.appDeactivated, NSWorkspace.didDeactivateApplicationNotification)
        appEvent(.appHidden, NSWorkspace.didHideApplicationNotification)
        appEvent(.appUnhidden, NSWorkspace.didUnhideApplicationNotification)

        func simple(_ k: WhenKind, _ center: NotificationCenter, _ name: String) {
            guard watching.contains(k) else { return }
            on(center, Notification.Name(name)) { [weak self] _ in self?.fire(WhenEvent(k)) }
        }
        simple(.beforeSleep, ws, NSWorkspace.willSleepNotification.rawValue)
        simple(.afterWake, ws, NSWorkspace.didWakeNotification.rawValue)
        simple(.spaceChanged, ws, NSWorkspace.activeSpaceDidChangeNotification.rawValue)
        let dist = DistributedNotificationCenter.default()
        simple(.screenLocked, dist, "com.apple.screenIsLocked")
        simple(.screenUnlocked, dist, "com.apple.screenIsUnlocked")
        simple(.screenSaverStarted, dist, "com.apple.screensaver.didstart")
        simple(.screenSaverStopped, dist, "com.apple.screensaver.didstop")
        simple(.appearanceChanged, dist, "AppleInterfaceThemeChangedNotification")
        if watching.contains(.inputSourceChanged) {
            on(dist, Notification.Name("com.apple.Carbon.TISNotifySelectedKeyboardInputSourceChanged")) { [weak self] _ in
                let name = self?.controller?.host.reader.inputSource()[.name] ?? ""
                self?.fire(WhenEvent(.inputSourceChanged, text: name, values: ["LayoutName": name]))
            }
        }
        if watching.contains(.notificationReceived) {
            for t in all where t.kind == .notificationReceived && !t.match.value.isEmpty {
                on(dist, Notification.Name(t.match.value)) { [weak self] n in
                    self?.fire(WhenEvent(.notificationReceived, text: n.name.rawValue, values: ["NotificationObject": (n.object as? String) ?? ""]))
                }
            }
        }
        if watching.contains(.volumeMounted) || watching.contains(.volumeUnmounted) {
            for (k, name) in [(WhenKind.volumeMounted, NSWorkspace.didMountNotification), (.volumeUnmounted, NSWorkspace.didUnmountNotification)] where watching.contains(k) {
                on(ws, name) { [weak self] n in
                    let v = n.userInfo?[NSWorkspace.localizedVolumeNameUserInfoKey] as? String ?? ""
                    let path = (n.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL)?.path ?? ""
                    self?.fire(WhenEvent(k, text: v, values: ["VolumeName": v, "VolumePath": path]))
                }
            }
        }
        if !watching.isDisjoint(with: [.displayConnected, .displayDisconnected, .displayLayoutChanged]) {
            displays = Self.displayNames()
            on(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification) { [weak self] _ in self?.displaysChanged() }
        }
        if !watching.isDisjoint(with: [.powerConnected, .onBattery, .batteryBelow, .batteryAbove]) {
            battery = Self.batteryState()
            every(20) { [weak self] in self?.checkBattery() }
        }
        if watching.contains(.lowPowerChanged) {
            on(NotificationCenter.default, .NSProcessInfoPowerStateDidChange) { [weak self] _ in
                let now = ProcessInfo.processInfo.isLowPowerModeEnabled
                guard let self, now != self.lowPower else { return }
                self.lowPower = now
                self.fire(WhenEvent(.lowPowerChanged, text: now ? "on" : "off", values: ["LowPower": now ? "on" : "off"]))
            }
        }
        if watching.contains(.usbAttached) || watching.contains(.usbDetached) { watchUSB() }
        if watching.contains(.bluetoothConnected) || watching.contains(.bluetoothDisconnected) { watchBluetooth() }
        if watching.contains(.audioOutputChanged) { watchAudio(kAudioHardwarePropertyDefaultOutputDevice, .audioOutputChanged) }
        if watching.contains(.audioInputChanged) { watchAudio(kAudioHardwarePropertyDefaultInputDevice, .audioInputChanged) }
        if watching.contains(.wifiJoined) || watching.contains(.wifiLeft) {
            wifi = CWWiFiClient.shared().interface()?.ssid()
            every(10) { [weak self] in self?.checkWiFi() }
        }
        if watching.contains(.idle) { every(15) { [weak self] in self?.checkIdle() } }
        if watching.contains(.schedule) {
            armSchedules()
            // Timers count elapsed time, so a clock or time-zone change, or a long sleep, would leave them off: work
            // the next times out again (H-A12.79, H-A12.56).
            for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
                on(NotificationCenter.default, name) { [weak self] _ in self?.armSchedules() }
            }
            on(ws, NSWorkspace.didWakeNotification) { [weak self] _ in self?.armSchedules() }
        }
        if watching.contains(.fileChanged) { for t in all where t.kind == .fileChanged && !t.match.value.isEmpty { watchFolder(t.match.value, settle: t.settle) } }
        if needClipboard {
            clipCount = NSPasteboard.general.changeCount
            every(0.5) { [weak self] in self?.checkClipboard() }
        }
        if !watching.isDisjoint(with: [.windowFocused, .windowTitleChanged, .windowCreated, .windowClosed]) {
            frontWindow = c.windowManager.sys.frontWindow()
            windowIDs = Self.windowList()
            every(1) { [weak self] in self?.checkWindows() }
        }
        for t in all where t.kind == .scriptOutputChanged && !t.match.value.isEmpty {
            let script = t.match.value
            every(max(2, t.number)) { [weak self] in self?.checkScript(script) }
        }
    }

    func stop() {
        for (c, o) in observers { c.removeObserver(o) }
        observers = []
        timers.forEach { $0.invalidate() }; timers = []
        scheduleTimers.forEach { $0.invalidate() }; scheduleTimers = []
        folderSources.forEach { $0.cancel() }; folderSources = []
        usbIterators.forEach { IOObjectRelease($0) }; usbIterators = []
        usbPorts.forEach { IONotificationPortDestroy($0) }; usbPorts = []
        btNotes.forEach { $0.unregister() }; btNotes = []
        for (addr, block) in audioListeners {
            var a = addr
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, .main, block)
        }
        audioListeners = []
        watching = []
    }

    private func every(_ s: Double, _ body: @escaping () -> Void) {
        timers.append(Timer.scheduledTimer(withTimeInterval: s, repeats: true) { _ in body() })
    }

    private func fire(_ e: WhenEvent) { controller?.fireWhen(e) }

    // MARK: Sources

    static func displayNames() -> [String] { NSScreen.screens.map(\.localizedName).sorted() }

    private func displaysChanged() {
        let now = Self.displayNames()
        let added = now.filter { !displays.contains($0) }, removed = displays.filter { !now.contains($0) }
        displays = now
        for d in added { fire(WhenEvent(.displayConnected, text: d, values: ["DisplayName": d])) }
        for d in removed { fire(WhenEvent(.displayDisconnected, text: d, values: ["DisplayName": d])) }
        fire(WhenEvent(.displayLayoutChanged, number: Double(now.count)))
    }

    static func batteryState() -> (percent: Double, onAC: Bool)? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  let cur = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            return (Double(cur) * 100 / Double(max), (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue)
        }
        return nil
    }

    private func checkBattery() {
        guard let now = Self.batteryState() else { return }
        let before = battery
        battery = now
        guard let before else { return }
        let v = ["BatteryPercent": String(Int(now.percent))]
        if now.onAC != before.onAC { fire(WhenEvent(now.onAC ? .powerConnected : .onBattery, number: now.percent, values: v)) }
        if now.percent != before.percent {
            fire(WhenEvent(.batteryBelow, number: now.percent, previous: before.percent, values: v))
            fire(WhenEvent(.batteryAbove, number: now.percent, previous: before.percent, values: v))
        }
    }

    private func watchUSB() {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        usbPorts.append(port)
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .defaultMode)
        let me = Unmanaged.passUnretained(self).toOpaque()
        for (type, kind) in [(kIOFirstMatchNotification, WhenKind.usbAttached), (kIOTerminatedNotification, .usbDetached)] where watching.contains(kind) {
            var iter: io_iterator_t = 0
            let cb: IOServiceMatchingCallback = { refcon, iterator in
                guard let refcon else { return }
                let w = Unmanaged<WhenWatcher>.fromOpaque(refcon).takeUnretainedValue()
                w.drainUSB(iterator, report: true)
            }
            // The callback can't tell which notification it serves: attached and detached use separate refcons.
            let ref = kind == .usbAttached ? me : Unmanaged.passUnretained(DetachRelay.shared(self)).toOpaque()
            let realCB: IOServiceMatchingCallback = kind == .usbAttached ? cb : { refcon, iterator in
                guard let refcon else { return }
                Unmanaged<DetachRelay>.fromOpaque(refcon).takeUnretainedValue().watcher?.drainUSB(iterator, report: true, detached: true)
            }
            IOServiceAddMatchingNotification(port, type, IOServiceMatching("IOUSBHostDevice"), realCB, ref, &iter)
            usbIterators.append(iter)
            drainUSB(iter, report: false)  // arms the notification; devices already there don't fire
        }
    }

    fileprivate func drainUSB(_ iter: io_iterator_t, report: Bool, detached: Bool = false) {
        while case let dev = IOIteratorNext(iter), dev != 0 {
            defer { IOObjectRelease(dev) }
            guard report else { continue }
            let name = (IORegistryEntryCreateCFProperty(dev, "USB Product Name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String)
                ?? (IORegistryEntryCreateCFProperty(dev, "kUSBProductString" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String) ?? "USB"
            DispatchQueue.main.async { [weak self] in
                self?.fire(WhenEvent(detached ? .usbDetached : .usbAttached, text: name, values: ["DeviceName": name]))
            }
        }
    }

    private func watchBluetooth() {
        if watching.contains(.bluetoothConnected), let n = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(btConnected(_:device:))) {
            btNotes.append(n)
        }
        if watching.contains(.bluetoothDisconnected) {
            for d in IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? [] where d.isConnected() {
                if let n = d.register(forDisconnectNotification: self, selector: #selector(btDisconnected(_:device:))) { btNotes.append(n) }
            }
        }
    }
    @objc private func btConnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let name = device.name ?? "Bluetooth"
        fire(WhenEvent(.bluetoothConnected, text: name, values: ["DeviceName": name]))
        if watching.contains(.bluetoothDisconnected), let n = device.register(forDisconnectNotification: self, selector: #selector(btDisconnected(_:device:))) { btNotes.append(n) }
    }
    @objc private func btDisconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let name = device.name ?? "Bluetooth"
        fire(WhenEvent(.bluetoothDisconnected, text: name, values: ["DeviceName": name]))
    }

    private func watchAudio(_ selector: AudioObjectPropertySelector, _ kind: WhenKind) {
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            let name = Self.defaultDeviceName(selector)
            self?.fire(WhenEvent(kind, text: name, values: ["DeviceName": name]))
        }
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main, block) == noErr { audioListeners.append((addr, block)) }
    }

    static func defaultDeviceName(_ selector: AudioObjectPropertySelector) -> String {
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var dev = AudioObjectID(0); var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr else { return "" }
        var nameAddr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?; var nsize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(dev, &nameAddr, 0, nil, &nsize, &name) == noErr, let n = name?.takeRetainedValue() else { return "" }
        return n as String
    }

    private func checkWiFi() {
        let now = CWWiFiClient.shared().interface()?.ssid()
        guard now != wifi else { return }
        if let old = wifi { fire(WhenEvent(.wifiLeft, text: old, values: ["NetworkName": old])) }
        if let new = now { fire(WhenEvent(.wifiJoined, text: new, values: ["NetworkName": new])) }
        wifi = now
    }

    private func checkIdle() {
        let s = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        let minutes = s / 60
        if s < lastIdle { idleFired = [] }  // someone used the Mac
        lastIdle = s
        guard let doc = controller?.model.doc else { return }
        for item in doc.items where item.enabled {
            for t in item.triggers where t.enabled {
                guard case .when(let w) = t.kind, w.kind == .idle, minutes >= w.number else { continue }
                let key = t.id.uuidString
                let round = w.repeatWhileIdle ? Int(minutes / max(w.number, 1)) : 1
                let tag = "\(key)#\(round)"
                guard !idleFired.contains(tag) else { continue }
                idleFired.insert(tag)
                controller?.fireWhen(WhenEvent(.idle, number: minutes, values: ["IdleMinutes": Calc.format(minutes.rounded())]), only: t.id)
            }
        }
    }

    private func armSchedules() {
        scheduleTimers.forEach { $0.invalidate() }; scheduleTimers = []
        for t in triggers() where t.kind == .schedule { arm(t.schedule) }
    }

    private func arm(_ s: Schedule) {
        guard let next = s.next(after: Date()) else { return }
        let t = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.controller?.fireWhen(WhenEvent(.schedule, text: s.label, values: ["ScheduleTime": Date().formatted(date: .omitted, time: .shortened)]), schedule: s)
            self.arm(s)
        }
        RunLoop.main.add(t, forMode: .common)
        scheduleTimers.append(t)
    }

    private func watchFolder(_ raw: String, settle: Bool) {
        let path = (raw as NSString).expandingTildeInPath
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { controller?.model.add(.warning, String(format: L("The folder “%@” can't be watched: it doesn't exist."), raw)); return }
        folderContents[path] = Set((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [])
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        src.setEventHandler { [weak self] in
            guard let self else { return }
            self.settleWork[path]?.cancel()
            let w = DispatchWorkItem { [weak self] in self?.folderChanged(path, raw) }
            self.settleWork[path] = w
            // Waits until the folder is quiet, so a file still being copied fires once (H-A4.75).
            DispatchQueue.main.asyncAfter(deadline: .now() + (settle ? 1.5 : 0.1), execute: w)
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        folderSources.append(src)
    }

    private func folderChanged(_ path: String, _ raw: String) {
        let now = Set((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).filter { !$0.hasPrefix(".") }
        let before = folderContents[path] ?? []
        folderContents[path] = now
        let added = now.subtracting(before).sorted(), removed = before.subtracting(now).sorted()
        let names = added.isEmpty ? removed : added
        fire(WhenEvent(.fileChanged, text: raw, values: [
            "FolderPath": path,
            "AddedFiles": added.map { path + "/" + $0 }.joined(separator: "\n"),
            "RemovedFiles": removed.joined(separator: "\n"),
            "FileName": names.first ?? "",
            "FilePath": names.first.map { path + "/" + $0 } ?? "",
        ]))
    }

    private func checkClipboard() {
        let pb = NSPasteboard.general
        guard pb.changeCount != clipCount else { return }
        clipCount = pb.changeCount
        guard clipCount != ourClipCount, let text = pb.string(forType: .string) else { return }
        // Clipboard rules first; what they write doesn't count as a new copy (H-A4.77).
        if let c = controller {
            let front = System.frontApp?.bundleIdentifier ?? ""
            let out = Self.applyRules(c.model.doc.settings.macros.clipboardRules, text: text, app: front)
            if out != text {
                pb.clearContents(); pb.setString(out, forType: .string)
                ourClipCount = pb.changeCount; clipCount = ourClipCount
            }
        }
        if watching.contains(.clipboardChanged) {
            let now = pb.string(forType: .string) ?? text
            fire(WhenEvent(.clipboardChanged, text: now, values: ["ClipboardText": now]))
        }
    }

    /// The text after every matching clipboard rule (pure; the self-test calls it).
    static func applyRules(_ rules: [ClipboardRule], text: String, app: String) -> String {
        rules.filter { $0.enabled && ($0.apps.isEmpty || $0.apps.contains(app)) && ($0.match.value.isEmpty || $0.match.check(text)) }
            .reduce(text) { TextFilters.apply($1.ops, to: $0) }
    }

    static func windowList() -> [Int: WinRef] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [:] }
        var out: [Int: WinRef] = [:]
        for w in list where (w[kCGWindowLayer as String] as? Int) == 0 {
            guard let id = w[kCGWindowNumber as String] as? Int, let pid = w[kCGWindowOwnerPID as String] as? Int32 else { continue }
            let app = w[kCGWindowOwnerName as String] as? String ?? ""
            out[id] = WinRef(id: id, pid: pid, app: app, bundleID: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier, title: w[kCGWindowName as String] as? String ?? "")
        }
        return out
    }

    private func checkWindows() {
        guard let c = controller else { return }
        let front = c.windowManager.sys.frontWindow()
        func values(_ w: WinRef) -> [String: String] { ["WindowTitle": w.title, "AppName": w.app, "AppBundle": w.bundleID ?? ""] }
        if let f = front {
            if f.id != frontWindow?.id { fire(WhenEvent(.windowFocused, bundleID: f.bundleID, appName: f.app, text: f.title, values: values(f))) }
            else if f.title != frontWindow?.title { fire(WhenEvent(.windowTitleChanged, bundleID: f.bundleID, appName: f.app, text: f.title, values: values(f))) }
        }
        frontWindow = front
        if watching.contains(.windowCreated) || watching.contains(.windowClosed) {
            let now = Self.windowList()
            for (id, w) in now where windowIDs[id] == nil { fire(WhenEvent(.windowCreated, bundleID: w.bundleID, appName: w.app, text: w.title, values: values(w))) }
            for (id, w) in windowIDs where now[id] == nil { fire(WhenEvent(.windowClosed, bundleID: w.bundleID, appName: w.app, text: w.title, values: values(w))) }
            windowIDs = now
        }
    }

    private func checkScript(_ script: String) {
        System.run("/bin/zsh", ["-lc", script], timeout: 20) { [weak self] status, out in
            guard let self, status == 0 else { return }
            let text = out.trimmingCharacters(in: .whitespacesAndNewlines)
            defer { self.scriptOutputs[script] = text }
            guard let before = self.scriptOutputs[script], before != text else { return }
            self.fire(WhenEvent(.scriptOutputChanged, text: script, values: ["ScriptOutput": text, "PreviousOutput": before]))
        }
    }
}

/// Lets the USB "removed" callback reach the watcher through its own pointer.
private final class DetachRelay {
    weak var watcher: WhenWatcher?
    private static var relays: [ObjectIdentifier: DetachRelay] = [:]
    static func shared(_ w: WhenWatcher) -> DetachRelay {
        if let r = relays[ObjectIdentifier(w)] { return r }
        let r = DetachRelay(); r.watcher = w
        relays[ObjectIdentifier(w)] = r
        return r
    }
}

extension AppController {
    /// A "When…" event happened: every enabled hotkey with a matching trigger runs, with the event's details as
    /// variables (M11). `only` limits it to one trigger; `schedule` matches schedule triggers by their schedule.
    func fireWhen(_ e: WhenEvent, only: UUID? = nil, schedule: Schedule? = nil) {
        let m = model
        guard m.doc.settings.hotkeysEnabled, !m.safeStart, m.loadProblem == nil else { return }
        let doc = m.doc
        for item in doc.items where item.enabled && doc.group(item.group)?.enabled != false {
            guard let t = item.triggers.first(where: { t in
                guard t.enabled, only == nil || t.id == only, case .when(let w) = t.kind, w.kind == e.kind else { return false }
                if let schedule { return w.schedule == schedule }
                return w.matches(e)
            }), case .when(let w) = t.kind else { continue }
            var vars = e.values
            vars["Trigger"] = w.display
            if vars["TriggerValue"] == nil, !e.text.isEmpty { vars["TriggerValue"] = e.text }
            if System.selfTest { System.record("when \(e.kind.rawValue) → \(item.name)") }
            runner.run(item, value: vars["TriggerValue"], vars: vars)
        }
    }
}
