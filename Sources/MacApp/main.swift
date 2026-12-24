import AppKit
import HotkeyCore

/// Where settings live: ~/Library/Application Support/Grabwell Hotkeys, or a scratch folder for tests.
func supportFolder() -> URL {
    if let p = ProcessInfo.processInfo.environment["GRABWELL_HOTKEYS_SUPPORT_DIR"], !p.isEmpty { return URL(fileURLWithPath: p) }
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return base.appendingPathComponent("Grabwell Hotkeys")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: AppController!

    /// A hotkey opened from Spotlight (H-A9.90).
    func application(_ application: NSApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        controller.map { SpotlightIndex.open(userActivity, controller: $0) } ?? false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // One copy only: a second launch brings the first one's window forward.
        let me = NSRunningApplication.current
        if let id = Bundle.main.bundleIdentifier,
           let other = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { $0 != me }) {
            other.activate()
            DistributedNotificationCenter.default().postNotificationName(.init("app.grabwell.hotkeys.open"), object: nil, deliverImmediately: true)
            NSApp.terminate(nil); return
        }
        let model = AppModel(store: Store(folder: supportFolder()))
        // Safe start: holding ⇧ while the app opens starts it with hotkeys off, in case one misbehaves (H-A10.27).
        if NSEvent.modifierFlags.contains(.shift) { model.safeStart = true }
        controller = AppController(model: model)
        MainMenu.install(controller: controller)
        NSApp.servicesProvider = ServicesProvider.shared
        ServicesProvider.shared.controller = controller
        controller.status = StatusItem(controller: controller)
        ScriptBridge.controller = controller
        controller.start()
        if model.safeStart { model.add(.warning, L("⇧ was held at launch, so hotkeys start switched off.")) }

        DistributedNotificationCenter.default().addObserver(forName: .init("app.grabwell.hotkeys.open"), object: nil, queue: .main) { [weak self] _ in
            self?.controller.windows.showMain()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.controller.model.checkExternalChange()
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.controller.host.didWake()
        }
        if !model.doc.settings.showMenuBarIcon || model.doc.items.isEmpty { controller.windows.showMain() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for u in urls { controller?.handleURL(u) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller.fireWhen(WhenEvent(.dockIconClicked))
        controller.windows.showMain(); return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { .terminateNow }
    func applicationWillTerminate(_ notification: Notification) { controller?.willTerminate() }
}

/// Services ▸ Run a Grabwell Hotkey on the Selection: the selected text is passed to the hotkey chosen in Run by Name,
/// as {var:ServiceText} and {input}; Finder files as their paths (M11, H-A4.84, H-A4.95, H-A11.57).
final class ServicesProvider: NSObject {
    static let shared = ServicesProvider()
    weak var controller: AppController?
    @objc func runOnSelection(_ pboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        guard let c = controller else { return }
        // Finder files come as their paths, one per line.
        let files = (pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).map(\.path)
        c.serviceText(files.isEmpty ? (pboard.string(forType: .string) ?? "") : files.joined(separator: "\n"))
    }
}

if CommandLine.arguments.contains("--selftest") {
    SelfTest.run()
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
