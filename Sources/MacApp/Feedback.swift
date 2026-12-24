import AppKit
import HotkeyCore
import SwiftUI

/// The HUD: a small rounded panel that says what just happened, then fades (H-A1.56, H-A2.40). It never takes
/// focus and lets clicks through.
final class Feedback {
    static let shared = Feedback()
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?

    /// `seconds`: nil = the Settings value, .infinity = until `hideHUD` (a notice while a key is held, H-A5.177).
    /// `atPointer`: next to the pointer instead of the usual place (mode changes, H-A9.48).
    func hud(_ text: String, model: AppModel, seconds: Double? = nil, atPointer: Bool = false) {
        if System.selfTest { return System.record("hud \(text)") }
        let s = model.doc.settings
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 20, weight: .semibold)
        label.textColor = .labelColor
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 2
        let width = min(max(label.intrinsicContentSize.width + 48, 180), 560)
        let size = NSSize(width: width, height: max(64, label.intrinsicContentSize.height + 36))

        let p = panel ?? makePanel()
        panel = p
        let fx = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        fx.material = .hudWindow; fx.state = .active; fx.blendingMode = .behindWindow
        fx.wantsLayer = true; fx.layer?.cornerRadius = 14; fx.layer?.masksToBounds = true
        label.frame = NSRect(x: 16, y: (size.height - label.intrinsicContentSize.height) / 2, width: size.width - 32, height: label.intrinsicContentSize.height)
        fx.addSubview(label)
        p.contentView = fx
        p.setContentSize(size)
        if atPointer {
            let m = NSEvent.mouseLocation
            p.setFrameOrigin(NSPoint(x: m.x + 16, y: m.y - size.height - 16))
        } else {
            p.setFrameOrigin(origin(for: size, position: s.hudPosition))
        }
        p.alphaValue = 1
        p.orderFrontRegardless()

        hideWork?.cancel()
        let w = DispatchWorkItem { [weak p] in
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; p?.animator().alphaValue = 0 }) { p?.orderOut(nil) }
        }
        hideWork = w
        let secs = seconds ?? s.hudSeconds
        if secs.isFinite { DispatchQueue.main.asyncAfter(deadline: .now() + max(0.3, secs), execute: w) }
    }

    func hideHUD() {
        if System.selfTest { return System.record("hud hidden") }
        hideWork?.cancel()
        let p = panel
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; p?.animator().alphaValue = 0 }) { p?.orderOut(nil) }
    }

    /// Large type across the screen until clicked, Esc, or 4 s (H-A5.177).
    func largeType(_ text: String) {
        if System.selfTest { return System.record("large \(text)") }
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let f = screen?.frame else { return }
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: min(140, max(36, f.width / CGFloat(max(8, text.count)))), weight: .bold)
        label.textColor = .white
        label.alignment = .center
        let size = NSSize(width: f.width * 0.9, height: min(f.height * 0.8, label.sizeThatFits(NSSize(width: f.width * 0.9 - 60, height: .greatestFiniteMagnitude)).height + 60))
        let p = ClickPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.level = .screenSaver
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let bg = NSView(frame: NSRect(origin: .zero, size: size))
        bg.wantsLayer = true; bg.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.8).cgColor; bg.layer?.cornerRadius = 24
        label.frame = bg.bounds.insetBy(dx: 30, dy: 30)
        bg.addSubview(label)
        p.contentView = bg
        p.setFrameOrigin(NSPoint(x: f.midX - size.width / 2, y: f.midY - size.height / 2))
        p.onClose = { [weak p] in p?.orderOut(nil) }
        p.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak p] in p?.orderOut(nil) }
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
        p.level = .statusBar
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        return p
    }

    func origin(for size: NSSize, position: HotkeyCore.Settings.HUDPosition) -> NSPoint {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        let f = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let m: CGFloat = 40
        switch position {
        case .centre: return NSPoint(x: f.midX - size.width / 2, y: f.midY - size.height / 2)
        case .topCentre: return NSPoint(x: f.midX - size.width / 2, y: f.maxY - size.height - m)
        case .bottomCentre: return NSPoint(x: f.midX - size.width / 2, y: f.minY + m * 2)
        case .topLeft: return NSPoint(x: f.minX + m / 2, y: f.maxY - size.height - m / 2)
        case .bottomLeft: return NSPoint(x: f.minX + m / 2, y: f.minY + m / 2)
        case .topRight: return NSPoint(x: f.maxX - size.width - m / 2, y: f.maxY - size.height - m / 2)
        case .bottomRight: return NSPoint(x: f.maxX - size.width - m / 2, y: f.minY + m / 2)
        }
    }
}

/// When several items share one trigger: a small list to pick from, with number keys (H-A1.55).
final class Chooser: NSObject, NSWindowDelegate {
    static let shared = Chooser()
    private var window: NSPanel?

    /// The self-test's answer: an index to run, -1 to cancel, nil to leave it open.
    static var testPick: Int?

    func show(_ items: [Item], title: String? = nil, run: @escaping (Item) -> Void, cancelled: (() -> Void)? = nil) {
        if System.selfTest {
            System.record("choose " + items.map(\.name).joined(separator: ", "))
            if let p = Chooser.testPick { if items.indices.contains(p) { run(items[p]) } else if p < 0 { cancelled?() } }
            return
        }
        close()
        onCancel = cancelled
        let view = ChooserView(items: items, title: title) { [weak self] it in
            self?.onCancel = nil
            self?.close()
            if let it { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { run(it) } } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { cancelled?() } }
        }
        let host = NSHostingController(rootView: view)
        let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 60), styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        p.titleVisibility = .hidden; p.titlebarAppearsTransparent = true
        p.isMovableByWindowBackground = true
        p.level = .modalPanel
        p.contentViewController = host
        p.delegate = self
        p.center()
        p.makeKeyAndOrderFront(nil)
        window = p
    }

    private var onCancel: (() -> Void)?
    func close() { window?.orderOut(nil); window = nil; if let c = onCancel { onCancel = nil; c() } }
    func windowDidResignKey(_ notification: Notification) { close() }
}

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// A panel that closes on a click.
final class ClickPanel: NSPanel {
    var onClose: (() -> Void)?
    override func mouseDown(with event: NSEvent) { onClose?() }
}

/// Keyboard cleaning: every key is swallowed until the Done button is clicked (H-A2.50, H-A3.40, H-A5.141).
final class KeyboardCleaner {
    static let shared = KeyboardCleaner()
    private var window: NSWindow?

    func show(host: EngineHost) {
        host.swallowAll = true
        host.model.add(.info, L("Keyboard locked for cleaning."))
        if System.selfTest { return System.record("keyboard cleaner on") }
        let view = NSHostingView(rootView: CleanerView { [weak self, weak host] in
            host?.swallowAll = false
            host?.model.add(.info, L("Keyboard unlocked."))
            self?.window?.orderOut(nil); self?.window = nil
        })
        let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 220), styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        w.title = L("Keyboard Cleaner")
        w.level = .modalPanel
        w.contentView = view
        w.center()
        w.orderFrontRegardless()
        window = w
    }
}

struct CleanerView: View {
    let done: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "keyboard").font(.system(size: 42))
            Text(L("Keyboard Cleaner enabled")).font(.title2.bold())
            Text(L("Every key press is ignored, so you can wipe the keyboard. Click Done with the mouse or trackpad when you're finished."))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button(L("Done"), action: done).controlSize(.large)
        }
        .padding(24)
        .frame(width: 420)
    }
}

struct ChooserView: View {
    let items: [Item]
    var title: String?
    let done: (Item?) -> Void
    @State private var selected = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title ?? L("Several hotkeys share this shortcut")).font(.headline).padding(.bottom, 4)
            ForEach(Array(items.prefix(9).enumerated()), id: \.element.id) { i, it in
                Button { done(it) } label: {
                    HStack {
                        Text("\(i + 1)").font(.system(.body, design: .monospaced)).foregroundStyle(.secondary)
                        Text(it.name)
                        Spacer()
                    }
                    .padding(.vertical, 4).padding(.horizontal, 8)
                    .background(i == selected ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: [])
            }
            Text(L("Press a number, ↩ for the highlighted one, or Esc.")).font(.caption).foregroundStyle(.secondary).padding(.top, 4)
            Button("") { done(items[selected]) }.keyboardShortcut(.return, modifiers: []).hidden().frame(height: 0)
            Button("") { done(nil) }.keyboardShortcut(.cancelAction).hidden().frame(height: 0)
            Button("") { selected = max(0, selected - 1) }.keyboardShortcut(.upArrow, modifiers: []).hidden().frame(height: 0)
            Button("") { selected = min(items.count - 1, selected + 1) }.keyboardShortcut(.downArrow, modifiers: []).hidden().frame(height: 0)
        }
        .padding(16)
        .frame(width: 320)
    }
}
