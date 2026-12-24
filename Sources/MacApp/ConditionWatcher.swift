import AppKit
import HotkeyCore

/// Runs items whose trigger is "a condition becomes true / false" (H-A4.81). Checks when the front app changes,
/// after wake, when displays change, and once a second while any such trigger exists. The first check after a
/// change of settings only notes the state; edges after that fire (a window missed while asleep fires on wake, H-A4.42).
final class ConditionWatcher {
    private weak var controller: AppController?
    private var last: [String: Bool] = [:]
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private(set) var watchCount = 0

    init(controller: AppController) {
        self.controller = controller
        guard !System.selfTest else { return }
        let ws = NSWorkspace.shared.notificationCenter
        observers.append(ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.check() })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.check()
        })
    }

    struct Watch { let key: String; let item: Item; let condition: ConditionSet; let edge: ConditionWatch.Edge }

    func watches() -> [Watch] {
        guard let m = controller?.model else { return [] }
        let doc = m.doc
        let reader = controller?.host.reader
        return doc.items.flatMap { item -> [Watch] in
            guard item.enabled, let g = doc.group(item.group), g.enabled, g.macs.mode == .all || g.macs.allows(reader?.macID() ?? "") else { return [] }
            return item.triggers.compactMap { t in
                guard t.enabled, case .condition(let w) = t.kind else { return nil }
                let cond = w.group.flatMap { doc.group($0)?.condition } ?? w.condition
                guard !cond.isEmpty else { return nil }
                return Watch(key: "\(item.id)/\(t.id)", item: item, condition: cond, edge: w.edge)
            }
        }
    }

    /// Settings changed: forget old states and start or stop the timer.
    func reload() {
        let ws = watches()
        watchCount = ws.count
        let keys = Set(ws.map(\.key))
        last = last.filter { keys.contains($0.key) }
        timer?.invalidate(); timer = nil
        if !ws.isEmpty && !System.selfTest {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.check() }
        }
        check()
    }

    /// Checks every watch; runs the items whose condition crossed the edge they wait for.
    func check() {
        guard let c = controller else { return }
        let m = c.model
        guard m.doc.settings.hotkeysEnabled, !m.safeStart, m.loadProblem == nil else { return }
        for w in watches() {
            let ev = ConditionEvaluator(reader: c.host.reader, press: KeyPressContext(modesOn: Set(c.host.engine.state.modes)),
                                        timeoutMs: m.doc.settings.context.conditionTimeoutMs, appGroups: m.doc.appGroups)
            let now = ev.check(w.condition)
            defer { last[w.key] = now }
            guard let before = last[w.key], before != now else { continue }
            let fire = w.edge == .both || (w.edge == .becomesTrue && now) || (w.edge == .becomesFalse && !now)
            if fire {
                m.add(.fired, String(format: now ? L("Condition became true: %@") : L("Condition became false: %@"), w.item.name))
                c.runner.run(w.item)
            }
        }
    }
}
