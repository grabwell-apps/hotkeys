import AppKit
import CoreMedia
import HotkeyCore
import ScreenCaptureKit

/// Keep a window on top (H-A5.81). macOS has no public way to raise another app's window level, so a pinned window
/// gets a floating live copy above everything: double-click it to go to the window, right-click to unpin. Needs
/// Screen Recording permission. The self-test only records pins.
final class PinnedWindows {
    static let shared = PinnedWindows()
    private var pins: [UInt32: Pin] = [:]
    private var testPins: Set<UInt32> = []

    func isPinned(_ n: UInt32) -> Bool { pins[n] != nil || testPins.contains(n) }
    var count: Int { pins.count + testPins.count }

    func pin(_ w: WinRef, number n: UInt32, frame: CGRect, manager: WindowManager) {
        guard !isPinned(n) else { return }
        if System.selfTest { testPins.insert(n); System.record("win pin \(w.title)"); return }
        let pin = Pin(window: w, number: n, frame: frame)
        pin.goTo = { [weak manager] in _ = manager?.sys.raise(w); NSRunningApplication(processIdentifier: w.pid)?.activate() }
        pin.unpin = { [weak self] in self?.unpin(n) }
        pin.failed = { [weak manager, weak self] why in
            self?.unpin(n)
            if let m = manager?.model { m.add(.failed, why); Feedback.shared.hud(why, model: m) }
        }
        pins[n] = pin
        pin.start()
    }

    func unpin(_ n: UInt32) {
        if System.selfTest { if testPins.remove(n) != nil { System.record("win unpin \(n)") }; return }
        pins.removeValue(forKey: n)?.stop()
    }

    func unpinAll() {
        testPins.removeAll()
        pins.values.forEach { $0.stop() }
        pins.removeAll()
    }
}

private final class Pin: NSObject, SCStreamOutput, SCStreamDelegate {
    let window: WinRef
    let number: UInt32
    let frame: CGRect
    var goTo: (() -> Void)?
    var unpin: (() -> Void)?
    var failed: ((String) -> Void)?
    private var panel: NSPanel?
    private var stream: SCStream?
    private let view = PinView()

    init(window: WinRef, number: UInt32, frame: CGRect) {
        self.window = window; self.number = number; self.frame = frame
    }

    func start() {
        let h = NSScreen.screens.first?.frame.height ?? 0
        let p = NSPanel(contentRect: CGRect(x: frame.minX, y: h - frame.maxY, width: frame.width, height: frame.height),
                        styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        p.level = .floating
        p.isMovableByWindowBackground = true
        p.hasShadow = true
        p.backgroundColor = .clear
        p.isOpaque = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.title = String(format: L("%@ (kept on top)"), window.title)
        view.wantsLayer = true
        view.layer?.contentsGravity = .resizeAspect
        view.layer?.cornerRadius = 10
        view.layer?.masksToBounds = true
        view.onDoubleClick = { [weak self] in self?.goTo?() }
        view.menuItems = [(L("Go to the Window"), { [weak self] in self?.goTo?() }), (L("Unpin"), { [weak self] in self?.unpin?() })]
        p.contentView = view
        p.orderFrontRegardless()
        panel = p

        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { [weak self] content, error in
            DispatchQueue.main.async {
                guard let self else { return }
                guard let content else {
                    self.failed?(L("Keeping a window on top needs Screen Recording permission (System Settings ▸ Privacy & Security).") + (error.map { " (\($0.localizedDescription))" } ?? ""))
                    return
                }
                guard let win = content.windows.first(where: { $0.windowID == self.number }) else { self.failed?(L("That window can't be captured.")); return }
                let cfg = SCStreamConfiguration()
                let scale = NSScreen.main?.backingScaleFactor ?? 2
                cfg.width = Int(self.frame.width * scale); cfg.height = Int(self.frame.height * scale)
                cfg.minimumFrameInterval = CMTime(value: 1, timescale: 30)
                cfg.showsCursor = false
                cfg.pixelFormat = kCVPixelFormatType_32BGRA
                let s = SCStream(filter: SCContentFilter(desktopIndependentWindow: win), configuration: cfg, delegate: self)
                do { try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main) } catch { self.failed?(error.localizedDescription); return }
                s.startCapture { err in if let err { DispatchQueue.main.async { self.failed?(err.localizedDescription) } } }
                self.stream = s
            }
        }
    }

    func stop() {
        stream?.stopCapture { _ in }
        stream = nil
        panel?.orderOut(nil)
        panel = nil
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let buf = sampleBuffer.imageBuffer, let surface = CVPixelBufferGetIOSurface(buf)?.takeUnretainedValue() else { return }
        view.layer?.contents = surface
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        // The window closed or capture was stopped: the copy goes too.
        DispatchQueue.main.async { [weak self] in self?.unpin?() }
    }
}

private final class PinView: NSView {
    var onDoubleClick: (() -> Void)?
    var menuItems: [(String, () -> Void)] = []
    override var mouseDownCanMoveWindow: Bool { true }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick?() } else { super.mouseDown(with: event) }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let m = NSMenu()
        for (title, run) in menuItems { m.addItem(MenuClosureItem(title: title, run: run)) }
        return m
    }
}
