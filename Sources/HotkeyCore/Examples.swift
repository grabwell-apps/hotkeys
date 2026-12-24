import Foundation

/// Ready-made hotkeys to insert, by category (H-A10.27). The starter set is offered on first run and inserted
/// switched off, so nothing takes keys until the user turns it on (H-A10.48).
public enum Examples {
    public struct Example: Identifiable, Sendable {
        public var id: String { name }
        public let category: String
        public let name: String
        public let about: String
        public let starter: Bool
        public let trigger: Trigger?
        public let actions: [Action]

        /// A new item in `group`; `enabled` false inserts it switched off.
        public func item(group: UUID, enabled: Bool) -> Item {
            var it = Item(name: name, group: group)
            it.notes = about
            it.enabled = enabled
            if let trigger { it.triggers = [trigger] }
            it.actions = actions.map { ActionStep($0) }
            return it
        }
    }

    private static func hk(_ code: UInt16, _ kinds: Set<ModKind>, _ fire: Fire = .pressed) -> Trigger { .hotkey(Combo(code: code, kinds), fire) }
    private static let hyper: Set<ModKind> = [.control, .option, .shift, .command]
    private static func app(_ id: String, _ name: String) -> Action { .openApp(AppRef(bundleID: id, name: name), OpenAppOptions()) }

    public static let all: [Example] = [
        // Apps
        Example(category: "Apps", name: "Safari: open, or hide when in front", about: "Press once to bring Safari forward, again to hide it.",
                starter: true, trigger: hk(1, hyper), actions: [app("com.apple.Safari", "Safari")]),
        Example(category: "Apps", name: "Terminal on ✦T", about: "Opens Terminal with the Hyper key and T.",
                starter: true, trigger: hk(17, hyper), actions: [app("com.apple.Terminal", "Terminal")]),
        Example(category: "Apps", name: "Finder on ✦F", about: "Opens a Finder window, or brings Finder forward.",
                starter: true, trigger: hk(3, hyper), actions: [app("com.apple.finder", "Finder")]),
        Example(category: "Apps", name: "Previous app", about: "Jumps back to the app you used before this one.",
                starter: false, trigger: hk(50, [.option]), actions: [.switchApp(.previous)]),
        Example(category: "Apps", name: "Hide everything else", about: "Hides all apps but the one in front.",
                starter: false, trigger: hk(4, hyper), actions: [.appCommand(.front, .hideOthers)]),
        Example(category: "Apps", name: "Quit the app under the pointer", about: "Quits whatever app the pointer is over.",
                starter: false, trigger: nil, actions: [.appCommand(.underPointer, .quit)]),
        // Text
        Example(category: "Text", name: "Type today's date", about: "Types the date where the cursor is.",
                starter: true, trigger: hk(2, [.control, .option]), actions: [.typeText("{date}")]),
        Example(category: "Text", name: "Paste as plain text", about: "Pastes the clipboard without its formatting.",
                starter: true, trigger: hk(9, [.option, .shift, .command]), actions: [.pasteText("{clipboard}")]),
        Example(category: "Text", name: "Search the web for the selection", about: "Searches Google for the selected text (or the clipboard).",
                starter: true, trigger: hk(5, hyper), actions: [.webSearch(WebSearches.engines[0].template)]),
        Example(category: "Text", name: "Speak the selection", about: "Reads the selected text aloud.",
                starter: false, trigger: hk(1, [.control, .option, .command]), actions: [.speak("{selection}")]),
        // System
        Example(category: "System", name: "Lock the screen", about: "Locks the Mac at once.",
                starter: true, trigger: hk(37, hyper), actions: [.system(.lockScreen)]),
        Example(category: "System", name: "Screenshot of an area to the clipboard", about: "Uses macOS's own screenshot tool.",
                starter: true, trigger: hk(21, hyper), actions: [.system(.screenshotAreaToClipboard)]),
        Example(category: "System", name: "Dark mode on/off", about: "Switches between light and dark appearance.",
                starter: false, trigger: hk(2, hyper), actions: [.system(.toggleDarkMode)]),
        Example(category: "System", name: "Keep the Mac awake", about: "Stops the Mac sleeping until you run it again.",
                starter: false, trigger: hk(0, hyper), actions: [.keepAwake(minutes: 0)]),
        Example(category: "System", name: "Microphone mute on/off", about: "Mutes the microphone, with a notice saying which.",
                starter: false, trigger: hk(46, hyper), actions: [.audioDevice(AudioChoice(.toggleMicMute))]),
        Example(category: "System", name: "Show desktop", about: "Moves windows aside to show the desktop.",
                starter: false, trigger: hk(103, []), actions: [.system(.showDesktop)]),
        Example(category: "System", name: "Next input source", about: "Switches keyboard layout.",
                starter: false, trigger: Trigger(.modifierOnly(ModifierTrigger([.fn], .tap))), actions: [.inputSource("")]),
        Example(category: "System", name: "Clean the keyboard", about: "Ignores every key press until you click Done.",
                starter: false, trigger: nil, actions: [.system(.keyboardCleaner)]),
        // Windows habits
        Example(category: "Windows habits", name: "Ctrl+Backspace deletes a word", about: "Sends ⌥⌫, the Mac's delete-a-word.",
                starter: false, trigger: hk(51, [.control]), actions: [.pressKeys(KeySend([Combo(code: 51, [.option])]))]),
        Example(category: "Windows habits", name: "Home goes to the start of the line", about: "Sends ⌘←.",
                starter: false, trigger: hk(115, []), actions: [.pressKeys(KeySend([Combo(code: 123, [.command])]))]),
        Example(category: "Windows habits", name: "End goes to the end of the line", about: "Sends ⌘→.",
                starter: false, trigger: hk(119, []), actions: [.pressKeys(KeySend([Combo(code: 124, [.command])]))]),
        // Hotkeys
        Example(category: "Hotkeys", name: "Pause hotkeys for a minute", about: "Turns hotkeys off for 60 seconds, e.g. for a game.",
                starter: false, trigger: hk(35, hyper), actions: [.hotkeysOnOff(.pause, seconds: 60), .showHUD(text: "Hotkeys paused for a minute", style: .normal)]),
    ]

    public static var categories: [String] {
        var seen: [String] = []
        for e in all where !seen.contains(e.category) { seen.append(e.category) }
        return seen
    }
    public static var starters: [Example] { all.filter(\.starter) }
}
