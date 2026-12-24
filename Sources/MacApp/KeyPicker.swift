import HotkeyCore
import SwiftUI

/// Picking keys and modifiers from menus instead of pressing them: for keys a laptop lacks (F13–F20, keypad,
/// media keys) and for one-click modifier sets such as Hyper and Meh (H-A1.3, H-A1.10).
struct KeyPickerMenu: View {
    let combo: Combo
    let set: (Combo) -> Void

    static let functionKeys: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
    static let navigation: [UInt16] = [123, 124, 126, 125, 115, 119, 116, 121, 117, 114]
    static let keypad: [UInt16] = [82, 83, 84, 85, 86, 87, 88, 89, 91, 92, 65, 67, 69, 75, 78, 81, 76, 71]
    static let other: [UInt16] = [53, 48, 49, 36, 51, 50, 10]

    private func key(_ k: KeyID) { var c = combo; c.key = k; set(c) }
    private func mods(_ m: Mods) { var c = combo; c.mods = m; set(c) }
    private func toggle(_ k: ModKind) {
        var m = combo.mods
        if m.has(k) { m.subtract(Mods.bits(k, .either)) } else { m.formUnion(Mods.bits(k, .either)) }
        mods(m)
    }

    var body: some View {
        Menu {
            Section(L("Modifiers")) {
                ForEach([ModKind.control, .option, .shift, .command], id: \.self) { k in
                    Toggle("\(k.glyph) \(k.name)", isOn: Binding(get: { combo.mods.has(k) }, set: { _ in toggle(k) }))
                }
                Toggle("fn", isOn: Binding(get: { combo.mods.contains(.fn) }, set: { _ in var m = combo.mods; if m.contains(.fn) { m.remove(.fn) } else { m.insert(.fn) }; mods(m) }))
                Button(L("Hyper ✦ (⌃⌥⇧⌘)")) { mods(Combo(code: 0, [.control, .option, .shift, .command]).mods) }
                Button(L("Meh (⌃⌥⇧)")) { mods(Combo(code: 0, [.control, .option, .shift]).mods) }
                Button(L("No Modifiers")) { mods([]) }
            }
            Menu(L("Function Keys")) { ForEach(Self.functionKeys, id: \.self) { c in Button(KeyCodes.name(c)) { key(.code(c)) } } }
            Menu(L("Navigation")) { ForEach(Self.navigation, id: \.self) { c in Button(KeyCodes.name(c)) { key(.code(c)) } } }
            Menu(L("Keypad")) { ForEach(Self.keypad, id: \.self) { c in Button(KeyCodes.name(c)) { key(.code(c)) } } }
            Menu(L("Media Keys")) { ForEach(MediaKey.allCases, id: \.self) { m in Button(L(m.name)) { key(.media(m)) } } }
            Menu(L("Other Keys")) { ForEach(Self.other, id: \.self) { c in Button(KeyCodes.name(c)) { key(.code(c)) } } }
        } label: {
            Image(systemName: "keyboard.badge.ellipsis")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(L("Choose keys and modifiers from a list"))
    }
}
