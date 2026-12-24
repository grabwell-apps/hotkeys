import Foundation

/// A macOS shortcut, for the conflict check and the cheat sheet (H-A1.58, H-A1.59, H-A1.62).
public struct SystemShortcut: Sendable {
    public var combo: Combo
    public var name: String
    /// Out of reach of an event tap: can't be taken at all (H-A1.59).
    public var reserved: Bool
    public var category: String
}

public enum SystemShortcuts {
    private static func c(_ code: UInt16, _ mods: Set<ModKind>) -> Combo { Combo(code: code, mods) }
    /// macOS defaults (System Settings › Keyboard › Keyboard Shortcuts, Apple's "Mac keyboard shortcuts" page).
    public static let all: [SystemShortcut] = [
        .init(combo: c(49, [.command]), name: "Spotlight", reserved: false, category: "Spotlight"),
        .init(combo: c(49, [.option, .command]), name: "Finder search window", reserved: false, category: "Spotlight"),
        .init(combo: c(49, [.control]), name: "Previous input source", reserved: false, category: "Input Sources"),
        .init(combo: c(49, [.control, .option]), name: "Next input source", reserved: false, category: "Input Sources"),
        .init(combo: c(49, [.control, .command]), name: "Emoji & Symbols", reserved: false, category: "Input"),
        .init(combo: c(48, [.command]), name: "App switcher", reserved: false, category: "Apps"),
        .init(combo: c(48, [.shift, .command]), name: "App switcher (backwards)", reserved: false, category: "Apps"),
        .init(combo: c(50, [.command]), name: "Next window of the app", reserved: false, category: "Keyboard"),
        .init(combo: c(20, [.shift, .command]), name: "Screenshot of the screen", reserved: false, category: "Screenshots"),
        .init(combo: c(21, [.shift, .command]), name: "Screenshot of an area", reserved: false, category: "Screenshots"),
        .init(combo: c(23, [.shift, .command]), name: "Screenshot and recording options", reserved: false, category: "Screenshots"),
        .init(combo: c(20, [.control, .shift, .command]), name: "Copy screenshot of the screen", reserved: false, category: "Screenshots"),
        .init(combo: c(21, [.control, .shift, .command]), name: "Copy screenshot of an area", reserved: false, category: "Screenshots"),
        .init(combo: c(12, [.control, .command]), name: "Lock Screen", reserved: false, category: "System"),
        .init(combo: c(12, [.shift, .command]), name: "Log Out", reserved: false, category: "System"),
        .init(combo: c(12, [.option, .shift, .command]), name: "Log Out immediately", reserved: false, category: "System"),
        .init(combo: c(53, [.option, .command]), name: "Force Quit", reserved: true, category: "System"),
        .init(combo: c(3, [.control, .command]), name: "Full screen", reserved: false, category: "Windows"),
        .init(combo: c(126, [.control]), name: "Mission Control", reserved: false, category: "Mission Control"),
        .init(combo: c(125, [.control]), name: "Application windows", reserved: false, category: "Mission Control"),
        .init(combo: c(123, [.control]), name: "Move left a space", reserved: false, category: "Mission Control"),
        .init(combo: c(124, [.control]), name: "Move right a space", reserved: false, category: "Mission Control"),
        .init(combo: c(103, []), name: "Show Desktop (F11)", reserved: false, category: "Mission Control"),
        .init(combo: c(2, [.option, .command]), name: "Turn Dock hiding on/off", reserved: false, category: "Dock"),
        .init(combo: c(44, [.shift, .command]), name: "Help menu search", reserved: false, category: "Menus"),
        .init(combo: c(120, [.control]), name: "Move focus to the menu bar", reserved: false, category: "Keyboard"),
        .init(combo: c(99, [.control]), name: "Move focus to the Dock", reserved: false, category: "Keyboard"),
        .init(combo: c(118, [.control]), name: "Move focus to the window", reserved: false, category: "Keyboard"),
        .init(combo: c(96, [.control]), name: "Move focus to the toolbar", reserved: false, category: "Keyboard"),
        .init(combo: c(97, [.control]), name: "Move focus to a floating window", reserved: false, category: "Keyboard"),
        .init(combo: c(98, [.control]), name: "Full Keyboard Access on/off", reserved: false, category: "Keyboard"),
        .init(combo: c(100, [.control]), name: "Move focus to status menus", reserved: false, category: "Keyboard"),
        .init(combo: c(96, [.command]), name: "VoiceOver on/off", reserved: false, category: "Accessibility"),
        .init(combo: c(96, [.option, .command]), name: "Accessibility Shortcuts", reserved: false, category: "Accessibility"),
        .init(combo: c(28, [.option, .command]), name: "Zoom on/off", reserved: false, category: "Accessibility"),
        .init(combo: c(4, [.command]), name: "Hide the app (most apps)", reserved: false, category: "Apps"),
        .init(combo: c(4, [.option, .command]), name: "Hide other apps (most apps)", reserved: false, category: "Apps"),
        .init(combo: c(12, [.command]), name: "Quit the app (all apps)", reserved: false, category: "Apps"),
        .init(combo: c(13, [.command]), name: "Close the window (most apps)", reserved: false, category: "Apps"),
        .init(combo: c(46, [.command]), name: "Minimise the window (most apps)", reserved: false, category: "Apps"),
        .init(combo: c(43, [.command]), name: "Settings (most apps)", reserved: false, category: "Apps"),
    ]

    /// The macOS shortcut a combo would collide with, if any.
    public static func clash(_ combo: Combo) -> SystemShortcut? {
        all.first { s in
            s.combo.key == combo.key && s.combo.mods.kinds == combo.mods.kinds
        }
    }
}

public enum Conflicts {
    /// Our own items whose enabled hotkey triggers would fire for the same keys as `trigger` (H-A1.54, H-A9.52).
    /// Different fire kinds on one key (press vs long press vs taps) are allowed on purpose (H-A1.27).
    public static func own(_ trigger: Trigger, in doc: Document, excluding item: UUID?) -> [Item] {
        let mine = item.flatMap { id in doc.items.first { $0.id == id } }
        return ownAnywhere(trigger, in: doc, excluding: item).filter { other in mine.map { sameContext($0, other, doc) } ?? true }
    }

    /// Two items with the same keys only clash when they can apply at the same time with the same priority: an app's
    /// own version beats the all-apps one, apps that never overlap and different conditions keep them apart (M5, H-A4.7).
    public static func sameContext(_ a: Item, _ b: Item, _ doc: Document) -> Bool {
        func scopes(_ i: Item) -> [AppScope] { [i.scope.resolved(doc.appGroups), (doc.group(i.group)?.scope ?? AppScope()).resolved(doc.appGroups)] }
        func specific(_ i: Item) -> Bool { scopes(i).contains { $0.mode == .only } }
        func conditions(_ i: Item) -> [ConditionSet] { [doc.group(i.group)?.condition, i.condition].compactMap { $0 }.filter { !$0.isEmpty } }
        if specific(a) != specific(b) { return false }
        for x in scopes(a) { for y in scopes(b) where !x.overlaps(y) { return false } }
        return conditions(a) == conditions(b)
    }

    static func ownAnywhere(_ trigger: Trigger, in doc: Document, excluding item: UUID?) -> [Item] {
        guard case .hotkey(let c) = trigger.kind else {
            if case .modifierOnly(let m) = trigger.kind {
                return doc.items.filter { it in
                    it.id != item && it.triggers.contains { t in
                        if case .modifierOnly(let o) = t.kind { return t.enabled && o == m }
                        return false
                    }
                }
            }
            // Sequences, keys together, hold-a-key combos and typed strings clash only when identical.
            return doc.items.filter { it in it.id != item && it.triggers.contains { $0.enabled && $0.kind == trigger.kind } }
        }
        return doc.items.filter { it in
            guard it.id != item else { return false }
            return it.triggers.contains { t in
                guard t.enabled, case .hotkey(let o) = t.kind, o.key == c.key, sameFireFamily(t.fire, trigger.fire) else { return false }
                return overlap(c, o)
            }
        }
    }

    static func sameFireFamily(_ a: Fire, _ b: Fire) -> Bool {
        switch (a, b) {
        case (.pressed, .pressed), (.pressed, .repeating), (.repeating, .pressed), (.repeating, .repeating), (.released, .released): return true
        case (.longPress, .longPress): return true
        case (.tapped(let x, _), .tapped(let y, _)): return x == y
        default: return false
        }
    }

    /// Two combos on the same key can both match some set of held modifiers.
    static func overlap(_ a: Combo, _ b: Combo) -> Bool {
        if a.mods == b.mods { return true }
        if a.mods.kinds != b.mods.kinds && !(a.loose || b.loose) { return false }
        // Same kinds with different sides overlap only where one side is "either".
        for k in ModKind.allCases where k != .fn {
            guard let sa = a.mods.side(k), let sb = b.mods.side(k) else { continue }
            if sa != .either && sb != .either && sa != sb { return false }
        }
        if a.loose || b.loose {
            let (small, big) = a.mods.kinds.count <= b.mods.kinds.count ? (a, b) : (b, a)
            return small.loose && big.mods.kinds.isSuperset(of: small.mods.kinds)
        }
        return true
    }

    /// Recorder validation (H-A1.5): returns a message when the shortcut can't be used.
    public static func validate(_ c: Combo) -> String? {
        if c.key.isModifier { return "A shortcut needs a key besides the modifiers. To use a modifier on its own, choose “Modifier only”." }
        if let s = SystemShortcuts.clash(c), s.reserved { return "\(c.display) is reserved by macOS (\(s.name)) and can't be used." }
        if c.mods.isEmpty, let code = c.key.code, code < 50 || code == 51 || code == 53 {
            return "A letter, digit or typing key without modifiers would stop you typing it. Add a modifier, or use a key like F13–F20."
        }
        return nil
    }
}
