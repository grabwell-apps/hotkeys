import AppKit
import HotkeyCore

/// Keeps the system-level key mapping (hidutil) in line with the simple remaps and the Hyper key: one list for all
/// keyboards, plus a list per keyboard that has rows of its own (H-A2.42). Entries other tools put there stay; the
/// entries we wrote are remembered across launches, so a crash never makes them look like someone else's.
final class KeyMapper {
    let model: AppModel
    private var ours: [HIDPair]
    private var lastKey: String?
    private var touched: Set<String> = []
    private var warnedClash: Set<HIDKey> = []
    private static let defaultsKey = "appliedKeyMapping"

    init(model: AppModel) {
        self.model = model
        let saved = System.selfTest ? nil : UserDefaults.standard.array(forKey: KeyMapper.defaultsKey) as? [[UInt64]]
        ours = (saved ?? []).compactMap { $0.count == 2 ? HIDPair(src: $0[0], dst: $0[1]) : nil }
    }

    private func remember() {
        guard !System.selfTest else { return }
        UserDefaults.standard.set(ours.map { [$0.src.usage, $0.dst.usage] }, forKey: KeyMapper.defaultsKey)
    }

    /// Pairs the Hyper key and Caps Lock rules need, from the last apply (taken out on quit even when remaps stay).
    private var lastSystem: [HIDPair] = []

    /// Applies what should be in effect. Paused = nothing of ours (pausing the app pauses its remaps, H-A2.44).
    /// `system`: the Hyper key and Caps Lock rule pairs (AdvancedSystem.pairs); `skip`: keyboards they are not set on
    /// (H-A2.27, each keyboard separately).
    func apply(remaps: [Remap], system: [HIDPair], skip: [KeyboardMatch] = [], paused: Bool, keyboards: [KeyboardInfo], standalone: [String], force: Bool = false) {
        let sys = paused ? [] : system
        lastSystem = sys
        let global = paused ? [] : (RemapRules.pairs(remaps) ?? [])
        var want = global.filter { g in !sys.contains { $0.src == g.src } }
        want += sys
        var devices: [(KeyboardInfo, [HIDPair])] = []
        if !paused {
            for k in keyboards {
                let skipped = !sys.isEmpty && skip.contains { $0.matches(k) }
                let ownRows = RemapRules.pairs(remaps, keyboard: k, standalone: standalone)
                guard ownRows != nil || skipped else { continue }
                var own = ownRows ?? global
                own.removeAll { o in sys.contains { $0.src == o.src } }
                if !skipped { own += sys }
                devices.append((k, own))
            }
        }
        let key = "\(want)|\(devices.map { "\($0.0.id)=\($0.1)" })|\(keyboards.map(\.id))"
        if key == lastKey && !force { return }
        lastKey = key

        let current = System.keyMapping()
        let others = current.filter { !ours.contains($0) }
        for o in others where want.contains(where: { $0.src == o.src && $0.dst != o.dst }) && !warnedClash.contains(o.src) {
            warnedClash.insert(o.src)
            model.add(.warning, String(format: L("%@ was already remapped by another tool (%@); ours replaces it while the app runs."), o.src.name, o.description))
        }
        let list = others.filter { o in !want.contains { $0.src == o.src } } + want
        var ok = true
        if list != current || force { ok = System.setKeyMapping(list) }
        ours = ok ? want : []
        remember()
        model.hyperApplied = ok && !sys.isEmpty
        if !ok { model.add(.failed, L("Couldn't change the system key mapping; simple remaps and Hyper from Caps Lock won't work.")) }

        // Keyboards with their own rows get their own list; keyboards that had one go back to the shared list.
        let base = others.filter { o in !want.contains { $0.src == o.src } }
        var nowTouched: Set<String> = []
        for (k, own) in devices {
            let devList = base.filter { o in !own.contains { $0.src == o.src } } + own
            if System.setKeyMapping(devList, keyboard: k) { nowTouched.insert(k.id) }
            else { model.add(.failed, String(format: L("Couldn't set the remaps for %@."), k.name)) }
        }
        for k in keyboards where touched.contains(k.id) && !nowTouched.contains(k.id) {
            _ = System.setKeyMapping(list, keyboard: k)
        }
        touched = nowTouched
        refreshInEffect()
    }

    /// What the system holds now, for the "In effect" view (H-A9.39, H-A11.16).
    func refreshInEffect() {
        model.systemMapping = System.keyMapping()
        model.oursMapping = Set(ours)
    }

    /// After sleep or a new keyboard: write everything again (macOS may have dropped it).
    func reapply() { lastKey = nil }

    /// On quit: take our entries out; with "keep after quitting", the simple remaps stay (not Hyper, which needs us).
    func restore(keepRemaps: Bool, keyboards: [KeyboardInfo]) {
        let current = System.keyMapping()
        let drop = keepRemaps ? ours.filter { lastSystem.contains($0) } : ours
        guard !drop.isEmpty || !touched.isEmpty else { return }
        let list = current.filter { !drop.contains($0) }
        _ = System.setKeyMapping(list)
        if !keepRemaps { for k in keyboards where touched.contains(k.id) { _ = System.setKeyMapping(list, keyboard: k) } }
        ours = ours.filter { !drop.contains($0) }
        remember()
        model.hyperApplied = false
        lastKey = nil
    }

    /// "Reset all": our list emptied; with `others`, entries other tools left are cleared as well (H-A2.7).
    func clearOthers() {
        _ = System.setKeyMapping(ours)
        lastKey = nil
        refreshInEffect()
    }
}
