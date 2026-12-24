import Foundation

/// What a shortcut field records, without any UI (H-A1.1–H-A1.19). The field feeds it key events; it answers with a
/// finished trigger or a live preview of the modifiers held so far.
public struct RecorderLogic {
    public enum Result: Equatable {
        /// Still recording: the modifiers held so far, for the field to show.
        case preview(Mods)
        case combo(Combo)
        case modifierOnly(ModifierTrigger)
        case cancelled
        /// ⌫ or ⌦ alone clears the field.
        case cleared
    }

    /// Keep left/right as pressed (true), or store "either side" (false, the default; H-A1.10).
    public var keepSides = false
    public var hyper = HyperSettings()
    /// Allow modifier-only triggers (⌘ tapped, ⇧⇧…) (H-A1.29).
    public var allowModifierOnly = true

    private var peak: Mods = []
    private var keyPressed = false
    private var hyperHeld = false

    public init(keepSides: Bool = false, hyper: HyperSettings = HyperSettings(), allowModifierOnly: Bool = true) {
        self.keepSides = keepSides; self.hyper = hyper; self.allowModifierOnly = allowModifierOnly
    }

    public mutating func reset() { peak = []; keyPressed = false; hyperHeld = false }

    private func effective(_ held: Mods) -> Mods {
        var m = held.subtracting([.capsLock])
        if let hc = hyper.source.keyCode, let (_, bit) = KeyCodes.modifierKind[hc], held.contains(bit) {
            m.subtract(bit); m.formUnion(hyper.mods)
        }
        if hyperHeld { m.formUnion(hyper.mods) }
        return m
    }

    private func store(_ m: Mods) -> Mods {
        guard !keepSides else { return m }
        var out: Mods = m.contains(.fn) ? [.fn] : []
        for k in ModKind.allCases where k != .fn && m.has(k) { out.formUnion(Mods.bits(k, .either)) }
        return out
    }

    public mutating func keyDown(_ key: KeyID, flags: UInt64) -> Result {
        let held = Mods(cgFlags: flags)
        if case .code(let c) = key {
            if c == KeyCodes.f18, hyper.source == .capsLock || hyper.source == .f18 { hyperHeld = true; return .preview(effective(held)) }
            let mods = effective(held)
            if mods.subtracting([.fn]).isEmpty {
                if c == KeyCodes.escape { reset(); return .cancelled }
                if c == KeyCodes.delete || c == 117 { reset(); return .cleared }
            }
        }
        keyPressed = true
        var mods = effective(held)
        // fn rides along with F-keys and arrows; keep it only when the key doesn't imply it.
        if case .code(let c) = key, KeyCodes.fnImplied.contains(c) { mods.remove(.fn) }
        let combo = Combo(key, store(mods))
        reset()
        return .combo(combo)
    }

    public mutating func keyUp(_ key: KeyID, flags: UInt64) -> Result? {
        if case .code(let c) = key, c == KeyCodes.f18, hyperHeld {
            hyperHeld = false
            // Hyper tapped alone: record it as a modifier-only tap of all four.
            if !keyPressed && allowModifierOnly {
                let t = ModifierTrigger(store(hyper.mods), .tap); reset(); return .modifierOnly(t)
            }
        }
        return nil
    }

    public mutating func flagsChanged(_ flags: UInt64) -> Result {
        // fn counts here, so fn (Globe) tapped alone can be a trigger (H-A1.14).
        let now = effective(Mods(cgFlags: flags))
        if !now.isEmpty { peak.formUnion(now); return .preview(now) }
        defer { reset() }
        if allowModifierOnly, !keyPressed, !peak.isEmpty { return .modifierOnly(ModifierTrigger(store(peak), .tap)) }
        return .preview([])
    }
}
