import AppKit
import HotkeyCore
import SwiftUI

/// Menu-bar items of groups that ask for one: the icon (and a title with variables), and a menu of the group's
/// hotkeys that runs them (M11: H-A9.63, H-A4.93). The self-test records what would show.
final class GroupMenuBars: NSObject {
    private weak var controller: AppController?
    private var items: [UUID: NSStatusItem] = [:]
    private var timers: [UUID: Timer] = [:]
    private(set) var shown: [UUID: String] = [:]

    init(controller: AppController) { self.controller = controller }

    func reload() {
        guard let c = controller else { return }
        let groups = c.model.doc.groups.filter { $0.enabled && $0.menuBar.enabled }
        let ids = Set(groups.map(\.id))
        for (id, it) in items where !ids.contains(id) { NSStatusBar.system.removeStatusItem(it); items[id] = nil }
        for (id, t) in timers where !ids.contains(id) { t.invalidate(); timers[id] = nil }
        shown = shown.filter { ids.contains($0.key) }
        for g in groups {
            refresh(g)
            timers[g.id]?.invalidate(); timers[g.id] = nil
            if g.menuBar.refreshS > 0, !System.selfTest {
                let id = g.id
                timers[id] = Timer.scheduledTimer(withTimeInterval: TimeInterval(max(1, g.menuBar.refreshS)), repeats: true) { [weak self] _ in
                    if let g = self?.controller?.model.doc.group(id) { self?.refresh(g) }
                }
            }
        }
    }

    /// Variables changed: titles that show them follow.
    func variablesChanged() {
        guard let c = controller else { return }
        for g in c.model.doc.groups where g.enabled && g.menuBar.enabled && g.menuBar.title.contains("{") { refresh(g) }
    }

    private func title(_ g: HotkeyCore.Group) -> String {
        guard let c = controller else { return "" }
        return MacroText.expand(g.menuBar.title, c.runner.variables(nil))
    }

    private func refresh(_ g: HotkeyCore.Group) {
        guard let c = controller else { return }
        let t = title(g)
        let hotkeys = c.model.doc.items.filter { $0.group == g.id && $0.enabled }
        shown[g.id] = t
        if System.selfTest { return System.record("group menu \(g.name): “\(t)” with \(hotkeys.count) hotkeys") }
        let it = items[g.id] ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        items[g.id] = it
        it.button?.image = NSImage(systemSymbolName: g.menuBar.icon, accessibilityDescription: g.name)
        it.button?.imagePosition = t.isEmpty ? .imageOnly : .imageLeading
        it.button?.title = t
        it.button?.toolTip = g.name
        let menu = NSMenu()
        let head = NSMenuItem(title: g.name.isEmpty ? L("Global") : g.name, action: nil, keyEquivalent: ""); head.isEnabled = false
        menu.addItem(head)
        for h in hotkeys {
            let mi = NSMenuItem(title: h.name, action: #selector(run(_:)), keyEquivalent: "")
            mi.representedObject = h.id
            mi.target = self
            if !h.triggerSummary.isEmpty { mi.toolTip = h.triggerSummary }
            if !h.options.icon.isEmpty { mi.image = NSImage(systemSymbolName: h.options.icon, accessibilityDescription: nil) }
            menu.addItem(mi)
        }
        if hotkeys.isEmpty { let e = NSMenuItem(title: L("No hotkeys in this group"), action: nil, keyEquivalent: ""); e.isEnabled = false; menu.addItem(e) }
        it.menu = menu
    }

    @objc private func run(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let c = controller, let it = c.model.item(id) else { return }
        c.runner.run(it)
    }

    /// The self-test picks an entry this way.
    func pick(_ id: UUID) { if let c = controller, let it = c.model.item(id) { c.runner.run(it) } }
}

struct GroupMenuBarSection: View {
    let model: AppModel
    let group: HotkeyCore.Group
    private func set(_ body: @escaping (inout GroupMenuBar) -> Void) { model.updateGroup(group.id) { body(&$0.menuBar) } }
    var body: some View {
        Section {
            Toggle(L("Its own menu-bar item listing its hotkeys"), isOn: Binding(get: { group.menuBar.enabled }, set: { v in set { $0.enabled = v } }))
            if group.menuBar.enabled {
                Picker(L("Icon"), selection: Binding(get: { group.menuBar.icon }, set: { v in set { $0.icon = v } })) {
                    ForEach(["bolt.circle", "star", "keyboard", "terminal", "folder", "music.note", "gearshape", "briefcase", "house", "globe"], id: \.self) {
                        Label($0, systemImage: $0).labelStyle(.iconOnly).tag($0)
                    }
                }
                TextField(L("Title (optional)"), text: Binding(get: { group.menuBar.title }, set: { v in set { $0.title = v } }), prompt: Text(L("e.g. {var:Status}")))
                Stepper(group.menuBar.refreshS == 0 ? L("Title follows variable changes") : String(format: L("Title refreshes every %d s"), group.menuBar.refreshS),
                        value: Binding(get: { group.menuBar.refreshS }, set: { v in set { $0.refreshS = max(0, min(v, 3600)) } }), in: 0...3600, step: 5)
            }
        } header: { Text(L("Menu bar")) } footer: {
            Text(L("Shows an icon in the menu bar whose menu runs this group's hotkeys. A title can show a variable that a hotkey or script sets, such as a status or a count."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
