import AppKit
import HotkeyCore
import SwiftUI

/// A small window in a corner that shows what is on right now: modes, one-shot modifiers, caps word, virtual keys
/// (H-A11.36), and while a key sequence is in progress the keys that can come next and what they do (H-A9.49).
/// It never takes focus, lets clicks through and keeps clear of the Dock.
final class StatePanel {
    static let shared = StatePanel()
    private var panel: NSPanel?
    private(set) var lastLines: [String] = []

    func update(_ model: AppModel) {
        let lines = StatePanel.lines(model)
        guard lines != lastLines else { return }
        lastLines = lines
        if System.selfTest {
            if !lines.isEmpty { System.record("panel " + lines.joined(separator: " | ")) }
            return
        }
        guard !lines.isEmpty else { panel?.orderOut(nil); return }
        let a = model.doc.settings.advanced
        let view = StatePanelView(lines: lines, fontSize: CGFloat(a.statePanelFontSize))
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let p = panel ?? makePanel()
        panel = p
        p.contentView = host
        p.setContentSize(size)
        p.setFrameOrigin(Feedback.shared.origin(for: size, position: a.statePanelPosition))
        p.orderFrontRegardless()
    }

    static func lines(_ model: AppModel) -> [String] {
        let s = model.engineState, a = model.doc.settings.advanced
        var out: [String] = []
        if a.statePanel {
            let modes = s.modes.compactMap { model.doc.group($0)?.name }
            if !modes.isEmpty { out.append(String(format: L("Mode: %@"), modes.joined(separator: ", "))) }
            if !s.oneShotMods.isEmpty { out.append(String(format: L("Next key: %@"), s.oneShotMods.glyphs())) }
            if s.capsWord { out.append(L("CAPS WORD")) }
            if !s.virtualKeys.isEmpty { out.append(String(format: L("Virtual keys down: %@"), s.virtualKeys.joined(separator: ", "))) }
        }
        if a.sequenceHints {
            for h in s.hints.prefix(12) { out.append("\(h.keys)   →   \(h.name)") }
            if s.hints.count > 12 { out.append(String(format: L("…and %d more"), s.hints.count - 12)) }
        }
        return out
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
        p.level = .statusBar
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        return p
    }
}

struct StatePanelView: View {
    let lines: [String]
    let fontSize: CGFloat
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                Text(l).font(.system(size: fontSize, weight: .medium, design: .rounded)).lineLimit(1)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .fixedSize()
    }
}
