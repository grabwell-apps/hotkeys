import AppKit
import ApplicationServices
import HotkeyCore
import ScreenCaptureKit
import Vision

/// What macros read from the Mac (M11). The self-test answers from the test values and never looks at the screen,
/// the windows of other apps or the keychain.
extension System {
    static var testFindText: String?
    static var testRunningBundles: Set<String> = []
    static var testFinderSelection: [String] = []
    static var testVolumes: [String] = []
    static var testKeysDown: Set<UInt16> = []
    static var testMouseDown: Set<Int> = []
    static var testClipboardImage = false
    static var testPixel: String?
    static var testOCRText: String?
    static var testUIElements: [String: UIElementState] = [:]
    static var testClipboardCount = 0

    /// The Find text shared by apps (⌘E).
    static var findText: String? {
        get { selfTest ? testFindText : NSPasteboard(name: .find).string(forType: .string) }
        set {
            if selfTest { testFindText = newValue; return record("find text \(newValue ?? "")") }
            let pb = NSPasteboard(name: .find); pb.clearContents()
            if let newValue { pb.setString(newValue, forType: .string) }
        }
    }
    static var frontBundleID: String? { selfTest ? testFrontBundle : NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
    static var testFrontBundle: String?
    static func isRunning(_ a: AppRef) -> Bool {
        if selfTest { return testRunningBundles.contains(a.bundleID) || testRunningBundles.contains(a.name) }
        return runningApp(a) != nil
    }
    static var clipboardChangeCount: Int { selfTest ? testClipboardCount : NSPasteboard.general.changeCount }

    // MARK: The screen

    /// A picture of part of the screen (top-left coordinates), waiting at most 2 s. Needs Screen Recording.
    static func captureSync(_ rect: CGRect?) -> CGImage? {
        guard CGPreflightScreenCaptureAccess() else { return nil }
        var result: CGImage?
        let done = DispatchSemaphore(value: 0)
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { content, _ in
            let main = CGMainDisplayID()
            guard let display = content?.displays.first(where: { rect == nil ? $0.displayID == main : $0.frame.intersects(rect!) }) ?? content?.displays.first else { done.signal(); return }
            let cfg = SCStreamConfiguration()
            let area = rect.map { $0.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY) } ?? CGRect(origin: .zero, size: display.frame.size)
            cfg.sourceRect = area
            let scale = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == display.displayID }?.backingScaleFactor ?? 2
            cfg.width = max(1, Int(area.width * scale)); cfg.height = max(1, Int(area.height * scale))
            cfg.showsCursor = false
            SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: display, excludingWindows: []), configuration: cfg) { img, _ in
                result = img; done.signal()
            }
        }
        _ = done.wait(timeout: .now() + 2)
        return result
    }

    /// The colour at a point (nil = under the pointer) as #RRGGBB.
    static func pixelColour(_ p: CGPoint?) -> String? {
        if selfTest { return testPixel }
        let at = p ?? CGEvent(source: nil)?.location ?? .zero
        guard let img = captureSync(CGRect(x: at.x, y: at.y, width: 1, height: 1)) else { return nil }
        let rep = NSBitmapImageRep(cgImage: img)
        guard let c = rep.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB) else { return nil }
        return String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }

    /// Text recognised in a picture, on this Mac (Vision).
    static func recognise(_ img: CGImage) -> String {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: img).perform([req])
        return (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    static func screenTextSync(_ area: CGRect?) -> String? {
        if selfTest { return testOCRText }
        return captureSync(area).map(recognise)
    }

    // MARK: Elements of other apps (Accessibility)

    private static func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    /// Finds an element of the front app by kind and title (the front window first, then the menus).
    static func findElement(_ t: UIElementTest) -> AXUIElement? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(pid)
        let roles: Set<String>
        switch t.kind {
        case .button: roles = ["AXButton", "AXPopUpButton", "AXMenuButton", "AXRadioButton"]
        case .menuItem: roles = ["AXMenuItem", "AXMenuBarItem"]
        case .checkbox: roles = ["AXCheckBox"]
        case .any: roles = []
        }
        let want = t.title.lowercased()
        var seen = 0
        func search(_ e: AXUIElement, _ depth: Int) -> AXUIElement? {
            seen += 1
            if seen > 4000 || depth > 25 { return nil }
            let role = attr(e, kAXRoleAttribute) as? String ?? ""
            if roles.isEmpty || roles.contains(role) {
                for a in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, "AXIdentifier"] {
                    if let s = attr(e, a) as? String, s.lowercased() == want { return e }
                }
            }
            for c in attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] { if let f = search(c, depth + 1) { return f } }
            return nil
        }
        if t.kind != .menuItem, let w = attr(app, kAXFocusedWindowAttribute), let f = search(w as! AXUIElement, 0) { return f }
        if let bar = attr(app, kAXMenuBarAttribute) { return search(bar as! AXUIElement, 0) }
        return nil
    }

    static func elementState(_ t: UIElementTest) -> UIElementState {
        if selfTest { return testUIElements[t.title] ?? UIElementState(exists: false, enabled: false, checked: false) }
        guard let e = findElement(t) else { return UIElementState(exists: false, enabled: false, checked: false) }
        let enabled = attr(e, kAXEnabledAttribute) as? Bool ?? true
        let checked = (attr(e, kAXValueAttribute) as? NSNumber)?.intValue == 1 || attr(e, "AXMenuItemMarkChar") as? String != nil
        return UIElementState(exists: true, enabled: enabled, checked: checked)
    }

    /// Presses a button, menu item or checkbox of the front app; returns an error or nil (H-A5.167).
    static func pressElement(_ t: UIElementTest) -> String? {
        if selfTest {
            record("press element \(t.kind.rawValue) “\(t.title)”")
            return testUIElements[t.title]?.exists == true ? nil : String(format: L("There's no “%@” in the front app."), t.title)
        }
        guard accessibilityGranted else { return L("Allow Accessibility for Grabwell Hotkeys first.") }
        guard let e = findElement(t) else { return String(format: L("There's no “%@” in the front app."), t.title) }
        return AXUIElementPerformAction(e, kAXPressAction as CFString) == .success ? nil : String(format: L("“%@” couldn't be pressed."), t.title)
    }

    /// Clicks a menu bar item on the right (a status item) by its name or description (H-A5.38).
    static func clickMenuExtra(_ name: String) -> String? {
        if selfTest { record("click menu extra “\(name)”"); return nil }
        guard accessibilityGranted else { return L("Allow Accessibility for Grabwell Hotkeys first.") }
        let want = name.lowercased()
        for app in NSWorkspace.shared.runningApplications {
            let a = AXUIElementCreateApplication(app.processIdentifier)
            guard let bar = attr(a, "AXExtrasMenuBar") else { continue }
            for item in attr(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                let names = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute].compactMap { attr(item, $0) as? String }.map { $0.lowercased() }
                if names.contains(where: { $0.contains(want) }) || app.localizedName?.lowercased() == want {
                    return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success ? nil : String(format: L("“%@” couldn't be clicked."), name)
                }
            }
        }
        return String(format: L("No menu bar item is called “%@”."), name)
    }

    /// A condition script: yes when it ends without an error and doesn't print false, no or 0. At most 2 s.
    static func scriptSaysYes(_ k: ScriptKind, _ script: String) -> Bool {
        if selfTest { record("condition script \(script)"); return testRunStatus == 0 && !["false", "no", "0"].contains(testRunOutput.lowercased()) }
        let path: String, args: [String]
        switch k {
        case .shell: path = "/bin/zsh"; args = ["-c", script]
        case .appleScript: path = "/usr/bin/osascript"; args = ["-e", script]
        case .javaScript: path = "/usr/bin/osascript"; args = ["-l", "JavaScript", "-e", script]
        case .swift: path = "/usr/bin/swift"; args = ["-e", script]
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        let end = Date().addingTimeInterval(2)
        while p.isRunning && Date() < end { usleep(10_000) }
        if p.isRunning { p.terminate(); return false }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return p.terminationStatus == 0 && !["false", "no", "0"].contains(text)
    }
}

/// Windows macros show: questions with fields, messages with buttons, lists to choose from, highlights (M11).
enum MacroPanels {
    /// Values typed in the self-test, by variable name; the button chosen is `System.testAnswer`.
    static var testValues: [String: String] = [:]
    static var testPicked: [String]? = nil

    static func ask(_ p: InputPrompt, ex: (String) -> String, done: @escaping ([String: String], String?) -> Void) {
        if System.selfTest {
            System.record("ask “\(ex(p.title))”: " + p.fields.map { ex($0.label) }.joined(separator: ", "))
            var v: [String: String] = [:]
            for f in p.fields { v[f.variable] = testValues[f.variable] ?? ex(f.defaultValue) }
            let i = System.testAnswer
            return done(v, p.buttons.indices.contains(i) ? p.buttons[i] : nil)
        }
        let alert = NSAlert()
        alert.messageText = ex(p.title)
        alert.informativeText = ex(p.message)
        for b in p.buttons.isEmpty ? ["OK"] : p.buttons { alert.addButton(withTitle: ex(b)) }
        let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 6
        var readers: [(String, () -> String)] = []
        for f in p.fields {
            let label = NSTextField(labelWithString: ex(f.label))
            if f.kind != .checkbox { stack.addArrangedSubview(label) }
            switch f.kind {
            case .text, .password:
                let t: NSTextField = f.kind == .password ? NSSecureTextField() : NSTextField()
                t.stringValue = ex(f.defaultValue)
                t.widthAnchor.constraint(equalToConstant: 280).isActive = true
                stack.addArrangedSubview(t)
                readers.append((f.variable, { t.stringValue }))
            case .checkbox:
                let b = NSButton(checkboxWithTitle: ex(f.label), target: nil, action: nil)
                b.state = ["1", "true", "yes"].contains(ex(f.defaultValue).lowercased()) ? .on : .off
                stack.addArrangedSubview(b)
                readers.append((f.variable, { b.state == .on ? "true" : "false" }))
            case .menu:
                let m = NSPopUpButton()
                m.addItems(withTitles: f.options.map(ex))
                m.selectItem(withTitle: ex(f.defaultValue))
                stack.addArrangedSubview(m)
                readers.append((f.variable, { m.titleOfSelectedItem ?? "" }))
            case .slider:
                let s = NSSlider(value: Double(ex(f.defaultValue)) ?? f.min, minValue: f.min, maxValue: f.max, target: nil, action: nil)
                s.widthAnchor.constraint(equalToConstant: 280).isActive = true
                stack.addArrangedSubview(s)
                readers.append((f.variable, { Calc.format(s.doubleValue.rounded()) }))
            case .date:
                let d = NSDatePicker(); d.dateValue = Date(); d.datePickerElements = [.yearMonthDay, .hourMinute]
                stack.addArrangedSubview(d)
                readers.append((f.variable, { d.dateValue.formatted(date: .numeric, time: .shortened) }))
            }
        }
        stack.layoutSubtreeIfNeeded()
        stack.frame.size = stack.fittingSize
        alert.accessoryView = stack
        alert.window.initialFirstResponder = stack.arrangedSubviews.first { $0 is NSTextField && ($0 as! NSTextField).isEditable }
        if p.timeoutS > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(p.timeoutS)) { if alert.window.isVisible { NSApp.abortModal() } }
        }
        NSApp.activate(ignoringOtherApps: true)
        let r = alert.runModal()
        let i = r.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        guard r != .abort, i >= 0, i < max(1, p.buttons.count) else { return done([:], nil) }
        done(Dictionary(readers.map { ($0.0, $0.1()) }, uniquingKeysWith: { $1 }), p.buttons.isEmpty ? "OK" : p.buttons[i])
    }

    static func alert(_ a: AlertBox, ex: (String) -> String, done: @escaping (String?) -> Void) {
        if System.selfTest {
            System.record("message “\(ex(a.text))”")
            let i = System.testAnswer
            return done(a.buttons.indices.contains(i) ? a.buttons[i] : nil)
        }
        let alert = NSAlert()
        alert.messageText = ex(a.title)
        alert.informativeText = ex(a.text)
        for b in a.buttons.isEmpty ? ["OK"] : a.buttons { alert.addButton(withTitle: ex(b)) }
        if a.timeoutS > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(a.timeoutS)) { if alert.window.isVisible { NSApp.abortModal() } }
        }
        NSApp.activate(ignoringOtherApps: true)
        let r = alert.runModal()
        if r == .abort { return done(a.buttons.first) }  // timed out: the first button
        let i = r.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        done(a.buttons.isEmpty ? "OK" : (a.buttons.indices.contains(i) ? a.buttons[i] : nil))
    }

    static func pick(_ title: String, _ choices: [String], multiple: Bool, done: @escaping ([String]?) -> Void) {
        if System.selfTest {
            System.record("choose “\(title)” from \(choices.count)")
            return done(testPicked ?? [choices[0]])
        }
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: L("OK")); alert.addButton(withTitle: L("Cancel"))
        let table = PickList(choices, multiple: multiple)
        alert.accessoryView = table.view
        alert.window.initialFirstResponder = table.search
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return done(nil) }
        let picked = table.selected
        done(picked.isEmpty ? nil : picked)
    }

    /// A coloured frame around an area for a few seconds (H-A5.180).
    static func highlight(_ rect: CGRect, oval: Bool, seconds: Double) {
        if System.selfTest { return System.record("highlight \(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))×\(Int(rect.height))\(oval ? " oval" : "")") }
        guard let main = NSScreen.screens.first else { return }
        let frame = NSRect(x: rect.minX - 4, y: main.frame.maxY - rect.maxY - 4, width: rect.width + 8, height: rect.height + 8)
        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.level = .screenSaver; p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let v = NSView(frame: NSRect(origin: .zero, size: frame.size)); v.wantsLayer = true
        let shape = CAShapeLayer()
        let r = v.bounds.insetBy(dx: 2, dy: 2)
        shape.path = oval ? CGPath(ellipseIn: r, transform: nil) : CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil)
        shape.strokeColor = NSColor.systemRed.cgColor; shape.fillColor = NSColor.systemRed.withAlphaComponent(0.08).cgColor; shape.lineWidth = 4
        v.layer?.addSublayer(shape)
        p.contentView = v
        p.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.3, seconds)) { p.orderOut(nil) }
    }

    static func largeText(_ text: String) { Feedback.shared.largeType(text) }
}

/// A searchable list for Choose from a List.
private final class PickList: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    let all: [String]
    var shown: [String]
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 260))
    let search = NSSearchField(frame: NSRect(x: 0, y: 234, width: 320, height: 24))
    let table = NSTableView()

    init(_ choices: [String], multiple: Bool) {
        all = choices; shown = choices
        super.init()
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 320, height: 226))
        scroll.hasVerticalScroller = true; scroll.borderType = .bezelBorder
        let col = NSTableColumn(identifier: .init("c")); col.width = 300
        table.addTableColumn(col); table.headerView = nil
        table.allowsMultipleSelection = multiple
        table.dataSource = self; table.delegate = self
        scroll.documentView = table
        search.delegate = self
        view.addSubview(search); view.addSubview(scroll)
        table.reloadData()
        if !shown.isEmpty { table.selectRowIndexes([0], byExtendingSelection: false) }
    }
    var selected: [String] { table.selectedRowIndexes.compactMap { shown.indices.contains($0) ? shown[$0] : nil } }
    func numberOfRows(in tableView: NSTableView) -> Int { shown.count }
    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? { shown[row] }
    func controlTextDidChange(_ obj: Notification) {
        let q = search.stringValue.lowercased()
        shown = q.isEmpty ? all : all.filter { $0.lowercased().contains(q) }
        table.reloadData()
        if !shown.isEmpty { table.selectRowIndexes([0], byExtendingSelection: false) }
    }
}
