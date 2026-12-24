import Foundation
import CoreGraphics

// MARK: - The action set (M2)

/// What a hotkey does. Rows: H-A5.* (actions), H-A4.13 (app toggle), H-A2.47 (input source), H-A2.50 (cleaner).
public enum Action: Codable, Hashable, Sendable {
    // Apps
    case openApp(AppRef, OpenAppOptions)
    case appCommand(AppTarget, AppVerb)
    case switchApp(AppSwitch)
    // Files and web
    case openFile(String, with: AppRef?)
    case openFinderSelection(with: AppRef?)
    case openURL(String, with: AppRef?, background: Bool)
    case webSearch(String)
    case openSettingsPane(String)
    case setDefaultBrowser(AppRef)
    // Menus and services
    case menuItem(path: [String], app: AppRef?)
    case contextMenu
    case runService(String)
    // Keys and text
    case pressKeys(KeySend)
    case modifierKeys(Mods, ModifierPress)
    case typeText(String)
    case pasteText(String)
    case macShortcut(Int)
    case command(StandardCommand)
    // Scripts
    case runShell(ScriptRun)
    case appleScript(ScriptRun)
    case javaScript(ScriptRun)
    case runShortcut(name: String, input: String)
    case automator(String)
    // System
    case system(SystemCommand)
    case setVolume(Int)
    case audioDevice(AudioChoice)
    case music(MusicCommand)
    case inputSource(String)
    case keepAwake(minutes: Int)
    case wifi(Switch)
    case desktop(Int)
    // Keyboard (M3)
    /// Sets a remap until reset or quit; a key mapped to itself removes it (H-A2.44).
    case setRemap(from: HIDKey, to: HIDKey)
    case resetActionRemaps
    case lockKey(LockKey, LockChange)
    case capsLight(Switch)
    /// On = F1, F2… act as standard function keys (H-A2.35).
    case functionKeys(Switch)
    // Advanced keys (M4)
    /// Turn a mode (a group set up as a mode or layer) on, off, or on for one hotkey (H-A1.43, H-A3.15, H-A5.214).
    case mode(UUID, ModeChange)
    /// Repeat the last key typed or the last action run (H-A1.28).
    case repeatLast(RepeatWhat)
    /// Caps word: the next word in capitals (H-A3.23).
    case capsWord(Switch)
    /// Forget a key sequence or typed string in progress (H-A5.50).
    case resetSequences
    /// Keys with millisecond timing, cancellable, optionally repeated while held (H-A5.51).
    case keyMacro(KeyMacro)
    /// Press, release, tap or toggle a virtual key (H-A3.18).
    case virtualKey(String, VirtualKeyChange)
    // Feedback
    case showHUD(text: String, style: HUDStyle)
    case notify(title: String, text: String, subtitle: String, sound: Bool)
    case playSound(String)
    case speak(String)
    // Control
    case delay(ms: Int)
    case hotkeysOnOff(HotkeysSwitch, seconds: Int)
    case setEnabled(target: UUID, group: Bool, Switch)
    case runItem(UUID)
    case fireShortcut(Combo)
    case reloadSettings
    case passThrough
    // Discoverability (M6)
    case cheatSheet(Switch)
    case runByName
    case palette(PaletteSource)
    case palettes(PalettesChange)
    case appShortcutsMenu
    case keyViewer(Switch)
    case presenter(Switch)
    // Window management (M7)
    case window(WindowCommand, WindowTarget)
    // Text expansion (M8)
    case insertSnippet(SnippetInsert)
    case clipboardChange(ClipboardChange)
    case snippetTool(SnippetTool)
    // Mouse and pointer (M9)
    case pointer(PointerAction)
    // Switchers (M10)
    case switcher(SwitcherAction)
    // Macros and automation (M11)
    case macro(MacroAction)
    // Keyboard clicking (M14)
    case keyClick(KeyClickMode)
    // The app's own commands (M15, H-A5.219)
    case app(AppCommand)

    public enum HotkeysSwitch: String, Codable, Sendable, CaseIterable { case toggle, pause, resume }

    /// One line for lists and the log.
    public var summary: String {
        switch self {
        case .openApp(let a, _): return "Open \(a.name.isEmpty ? "an app" : a.name)"
        case .appCommand(let t, let v): return "\(v.label) \(t.label)"
        case .switchApp(let s): return s.label
        case .openFile(let p, let w): return "Open \((p as NSString).lastPathComponent)" + (w.map { " with \($0.name)" } ?? "")
        case .openFinderSelection(let w): return "Open Finder selection" + (w.map { " with \($0.name)" } ?? "")
        case .openURL(let u, _, _): return "Open \(u)"
        case .webSearch(let t): return "Search the web (\(URL(string: t.replacingOccurrences(of: "{query}", with: "x"))?.host ?? t))"
        case .openSettingsPane(let p): return "Open Settings: \(SettingsPanes.name(p))"
        case .setDefaultBrowser(let a): return "Make \(a.name) the default browser"
        case .menuItem(let path, let app): return "Choose \(path.joined(separator: " ▸ "))" + (app.map { " in \($0.name)" } ?? "")
        case .contextMenu: return "Open the context menu"
        case .runService(let s): return "Run service “\(s)”"
        case .pressKeys(let k): return "Press " + k.keys.map(\.display).joined(separator: " ") + (k.count > 1 ? " ×\(k.count)" : "")
        case .modifierKeys(let m, let p): return "\(p.label) \(m.glyphs())"
        case .cheatSheet(let s): return "Cheat sheet: \(s.label)"
        case .runByName: return "Run a hotkey by name"
        case .palette(let p): return "Show a palette of \(p.label)"
        case .palettes(let c): return c.label
        case .appShortcutsMenu: return "Show the front app's shortcuts as a menu"
        case .keyViewer(let s): return "Key viewer: \(s.label)"
        case .presenter(let s): return "Presenter mode: \(s.label)"
        case .window(let c, let t): return c.summary + (t == .front || !c.needsWindow ? "" : " (\(t.label))")
        case .insertSnippet(let s): return s.summary
        case .clipboardChange(let c): return c.summary
        case .snippetTool(let t): return t.label
        case .pointer(let p): return p.summary
        case .switcher(let w): return w.summary
        case .macro(let m): return m.summary
        case .keyClick(let k): return k.label
        case .app(let a): return a.label
        case .typeText(let t): return "Type “\(t.prefix(30))”"
        case .pasteText(let t): return "Paste “\(t.prefix(30))”"
        case .macShortcut(let id): return MacShortcuts.name(id)
        case .command(let c): return c.label
        case .runShell(let s): return "Run “\(s.script.prefix(30))”"
        case .appleScript(let s): return "AppleScript “\(s.script.prefix(30))”"
        case .javaScript(let s): return "JavaScript “\(s.script.prefix(30))”"
        case .runShortcut(let n, _): return "Run shortcut “\(n)”"
        case .automator(let p): return "Run workflow \((p as NSString).lastPathComponent)"
        case .system(let c): return c.label
        case .setVolume(let v): return "Set volume to \(v)%"
        case .audioDevice(let a): return a.label
        case .music(let m): return "Music: \(m.label)"
        case .inputSource(let id): return id.isEmpty ? "Next input source" : "Input source \(id.components(separatedBy: ".").last ?? id)"
        case .keepAwake(let m): return m == 0 ? "Keep the Mac awake (on/off)" : "Keep the Mac awake for \(m) min"
        case .wifi(let s): return "Wi-Fi \(s.label)"
        case .desktop(let n): return "Go to Desktop \(n)"
        case .setRemap(let f, let t): return f == t ? "Remove the remap of \(f.name)" : "Remap \(f.name) to \(t == .noKey ? "nothing" : t.name)"
        case .resetActionRemaps: return "Reset remaps made by actions"
        case .lockKey(let k, let c): return "\(k.label): \(c.label)"
        case .capsLight(let s): return "Caps Lock light: \(s.label)"
        case .mode(_, let c): return "\(c.label) a mode"
        case .repeatLast(let w): return "Repeat \(w == .key ? "the last key" : "the last action")"
        case .capsWord(let s): return "Caps word: \(s.label)"
        case .resetSequences: return "Reset key sequences in progress"
        case .keyMacro(let m): return "Key macro: " + m.steps.map(\.combo.display).joined(separator: " ")
        case .virtualKey(let n, let c): return "\(c.label) virtual key “\(n)”"
        case .functionKeys(let s): return s == .toggle ? "Switch F-keys between standard and special" : s == .on ? "Use F-keys as standard function keys" : "Use F-keys as special keys"
        case .showHUD(let t, let st): return (st == .large ? "Large text “" : st == .whileHeld ? "While held, show “" : "Show “") + "\(t.prefix(30))”"
        case .notify(let t, _, _, _): return "Notify “\(t)”"
        case .playSound(let s): return "Play \((s as NSString).lastPathComponent)"
        case .speak(let t): return "Speak “\(t.prefix(30))”"
        case .delay(let ms): return "Wait \(Double(ms) / 1000) s"
        case .hotkeysOnOff(let s, let sec):
            switch s {
            case .toggle: return "Turn hotkeys on/off"
            case .pause: return sec > 0 ? "Pause hotkeys for \(sec) s" : "Pause hotkeys"
            case .resume: return "Resume hotkeys"
            }
        case .setEnabled(_, let g, let s): return "\(s.label) a \(g ? "group" : "hotkey")"
        case .runItem: return "Run another hotkey"
        case .fireShortcut(let c): return "Run whatever \(c.display) does"
        case .reloadSettings: return "Reload settings"
        case .passThrough: return "Let the key through"
        }
    }

    /// Actions that send keys or text to the front app (they wait for held modifiers and stop under Secure Input).
    public var sendsKeys: Bool {
        switch self {
        case .pressKeys(let k): return k.toApp == nil
        case .typeText, .pasteText, .command, .macShortcut, .desktop, .modifierKeys, .keyMacro: return true
        case .system(let c): return c.sendsKeys
        case .insertSnippet(let s): return s.destination == .frontApp
        case .clipboardChange(let c): return c.target == .selection || [.pasteAsPlain, .copyStyle, .pasteStyle].contains(c.op)
        default: return false
        }
    }
}

public enum Switch: String, Codable, Sendable, CaseIterable {
    case toggle, on, off
    public var label: String { self == .toggle ? "Toggle" : self == .on ? "Turn on" : "Turn off" }
}

// MARK: Apps

/// What opening an app does when it's already in front (H-A4.13, H-A5.12).
public struct OpenAppOptions: Codable, Hashable, Sendable {
    public enum IfFront: String, Codable, Sendable, CaseIterable {
        case hide, cycleWindows, nothing
        public var label: String { self == .hide ? "Hide it" : self == .cycleWindows ? "Show its next window" : "Leave it" }
    }
    public var ifFront: IfFront = .hide
    /// Open a new copy even if one is running (H-A5.11).
    public var newInstance = false
    /// Launch without bringing it forward.
    public var hidden = false
    public var arguments: [String] = []
    public init() {}
}

public enum AppTarget: Codable, Hashable, Sendable {
    case front, underPointer, app(AppRef)
    public var label: String {
        switch self {
        case .front: return "the front app"
        case .underPointer: return "the app under the pointer"
        case .app(let a): return a.name
        }
    }
}

/// App commands (H-A5.15, H-A5.16, H-A5.19).
public enum AppVerb: String, Codable, Sendable, CaseIterable {
    case show, hide, hideOthers, showAll, quit, quitOthers, forceQuit, relaunch, cycleWindows, bringAllForward
    public var label: String {
        switch self {
        case .show: return "Show"
        case .hide: return "Hide"
        case .hideOthers: return "Hide all but"
        case .showAll: return "Show all apps, starting with"
        case .quit: return "Quit"
        case .quitOthers: return "Quit all but"
        case .forceQuit: return "Force quit"
        case .relaunch: return "Quit and reopen"
        case .cycleWindows: return "Next window of"
        case .bringAllForward: return "Bring forward all windows of"
        }
    }
}

public enum AppSwitch: String, Codable, Sendable, CaseIterable {
    case previous, next
    public var label: String { self == .previous ? "Switch to the previous app" : "Switch to the next app" }
}

// MARK: Keys

/// Keys to press: one shortcut or a series, to the front app or a chosen one (H-A5.41–H-A5.46).
public struct KeySend: Codable, Hashable, Sendable {
    public enum Phase: String, Codable, Sendable, CaseIterable {
        case press, down, up, whileHeld
        public var label: String {
            switch self {
            case .press: return "Press and release"
            case .down: return "Press down only"
            case .up: return "Release only"
            case .whileHeld: return "Hold down while the trigger is held"
            }
        }
    }
    public var keys: [Combo]
    public var count = 1
    /// Pause between keys, ms.
    public var gapMs = 0
    /// How long each key is held down, ms.
    public var holdMs = 0
    public var phase: Phase = .press
    /// Send to this app even in the background, instead of the front app (H-A5.42).
    public var toApp: AppRef?
    public init(_ keys: [Combo]) { self.keys = keys }
}

public enum ModifierPress: String, Codable, Sendable, CaseIterable {
    case down, up, releaseAll
    public var label: String { self == .down ? "Hold down" : self == .up ? "Release" : "Release all modifiers" }
}

// MARK: Scripts

/// A shell, AppleScript or JavaScript run (H-A5.58–H-A5.60).
public struct ScriptRun: Codable, Hashable, Sendable {
    public enum Output: String, Codable, Sendable, CaseIterable {
        case ignore, hud, notification, copy, type
        public var label: String {
            switch self {
            case .ignore: return "Ignore the result"
            case .hud: return "Show it as a notice"
            case .notification: return "Show it as a notification"
            case .copy: return "Copy it"
            case .type: return "Type it"
            }
        }
    }
    public var script: String
    /// Wait for it to finish before the next action (off = run in the background).
    public var wait = true
    public var output: Output = .ignore
    public init(_ script: String) { self.script = script }
}

// MARK: System

public enum HUDStyle: String, Codable, Sendable, CaseIterable {
    case normal, large, whileHeld
    public var label: String { self == .normal ? "Notice" : self == .large ? "Large text across the screen" : "Notice while the trigger is held" }
}

/// Audio devices (H-A5.100).
public struct AudioChoice: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case output, input, toggleMicMute
        public var label: String { self == .output ? "Use output" : self == .input ? "Use input" : "Microphone mute on/off" }
    }
    public var kind: Kind
    /// Device name (names survive reconnecting better than ids); empty for the mute toggle.
    public var device: String
    public init(_ kind: Kind, _ device: String = "") { self.kind = kind; self.device = device }
    public var label: String { kind == .toggleMicMute ? kind.label : "\(kind.label) \(device.isEmpty ? "…" : device)" }
}

public enum MusicCommand: String, Codable, Sendable, CaseIterable {
    case playPause, play, pause, stop, next, previous, volumeUp, volumeDown
    public var label: String {
        switch self {
        case .playPause: return "Play/Pause"
        case .play: return "Play"
        case .pause: return "Pause"
        case .stop: return "Stop"
        case .next: return "Next track"
        case .previous: return "Previous track"
        case .volumeUp: return "Music volume up"
        case .volumeDown: return "Music volume down"
        }
    }
}

/// Fixed system commands with no settings (H-A5.94–H-A5.143).
public enum SystemCommand: String, Codable, Sendable, CaseIterable {
    // Sound and media
    case volumeUp, volumeDown, volumeUpSmall, volumeDownSmall, mute
    case playPause, nextTrack, previousTrack, fastForward, rewind
    // Brightness
    case brightnessUp, brightnessDown, brightnessUpSmall, brightnessDownSmall
    case keyboardLightUp, keyboardLightDown, keyboardLightToggle
    // Session and power
    case lockScreen, sleep, displaySleep, screenSaver, logOut, restart, shutDown
    // Desktop
    case missionControl, appWindows, showDesktop, launchpad, spaceLeft, spaceRight
    case notificationCenter, controlCenter, spotlight, characterViewer, siri, lookUp
    // Screenshots (macOS's own, with its own settings)
    case screenshotScreen, screenshotScreenToClipboard, screenshotArea, screenshotAreaToClipboard, screenshotOptions
    // Finder
    case newFinderWindow, emptyTrash, toggleHiddenFiles, eject
    // Appearance and input
    case toggleDarkMode, darkModeOn, darkModeOff, nextInputSource
    // Tools
    case colorPicker, showColorPanel, keyboardCleaner
    // Trackpad (M12)
    case haptic

    public var label: String {
        switch self {
        case .volumeUp: return "Volume up"
        case .volumeDown: return "Volume down"
        case .volumeUpSmall: return "Volume up a little"
        case .volumeDownSmall: return "Volume down a little"
        case .mute: return "Mute on/off"
        case .playPause: return "Play/Pause"
        case .nextTrack: return "Next track"
        case .previousTrack: return "Previous track"
        case .fastForward: return "Fast forward"
        case .rewind: return "Rewind"
        case .brightnessUp: return "Brightness up"
        case .brightnessDown: return "Brightness down"
        case .brightnessUpSmall: return "Brightness up a little"
        case .brightnessDownSmall: return "Brightness down a little"
        case .keyboardLightUp: return "Keyboard light up"
        case .keyboardLightDown: return "Keyboard light down"
        case .keyboardLightToggle: return "Keyboard light on/off"
        case .lockScreen: return "Lock screen"
        case .sleep: return "Sleep"
        case .displaySleep: return "Turn off the display"
        case .screenSaver: return "Start the screen saver"
        case .logOut: return "Log out…"
        case .restart: return "Restart…"
        case .shutDown: return "Shut down…"
        case .missionControl: return "Mission Control"
        case .appWindows: return "Application windows"
        case .showDesktop: return "Show desktop"
        case .launchpad: return "Launchpad / Apps"
        case .spaceLeft: return "Move left a space"
        case .spaceRight: return "Move right a space"
        case .notificationCenter: return "Notification Centre"
        case .controlCenter: return "Control Centre"
        case .spotlight: return "Spotlight"
        case .characterViewer: return "Emoji & Symbols"
        case .siri: return "Siri"
        case .lookUp: return "Look up"
        case .screenshotScreen: return "Screenshot of the screen"
        case .screenshotScreenToClipboard: return "Screenshot of the screen to the clipboard"
        case .screenshotArea: return "Screenshot of an area"
        case .screenshotAreaToClipboard: return "Screenshot of an area to the clipboard"
        case .screenshotOptions: return "Screenshot and recording options"
        case .newFinderWindow: return "New Finder window"
        case .emptyTrash: return "Empty the Trash…"
        case .toggleHiddenFiles: return "Show/hide hidden files"
        case .eject: return "Eject"
        case .toggleDarkMode: return "Dark mode on/off"
        case .darkModeOn: return "Dark mode on"
        case .darkModeOff: return "Dark mode off"
        case .nextInputSource: return "Next input source"
        case .colorPicker: return "Pick a colour from the screen"
        case .showColorPanel: return "Show the colour panel"
        case .keyboardCleaner: return "Lock the keyboard for cleaning"
        case .haptic: return "Haptic tap on the trackpad"
        }
    }

    public var category: String {
        switch self {
        case .volumeUp, .volumeDown, .volumeUpSmall, .volumeDownSmall, .mute, .playPause, .nextTrack, .previousTrack, .fastForward, .rewind: return "Sound and media"
        case .brightnessUp, .brightnessDown, .brightnessUpSmall, .brightnessDownSmall, .keyboardLightUp, .keyboardLightDown, .keyboardLightToggle: return "Brightness"
        case .lockScreen, .sleep, .displaySleep, .screenSaver, .logOut, .restart, .shutDown: return "Session and power"
        case .missionControl, .appWindows, .showDesktop, .launchpad, .spaceLeft, .spaceRight, .notificationCenter, .controlCenter, .spotlight, .characterViewer, .siri, .lookUp: return "Desktop"
        case .screenshotScreen, .screenshotScreenToClipboard, .screenshotArea, .screenshotAreaToClipboard, .screenshotOptions: return "Screenshots"
        case .newFinderWindow, .emptyTrash, .toggleHiddenFiles, .eject: return "Finder"
        case .toggleDarkMode, .darkModeOn, .darkModeOff, .nextInputSource: return "Appearance and input"
        case .colorPicker, .showColorPanel, .keyboardCleaner, .haptic: return "Tools"
        }
    }

    /// Commands that work by pressing keys in the front app or system.
    public var sendsKeys: Bool {
        switch self {
        case .toggleHiddenFiles, .lookUp, .characterViewer, .spotlight, .spaceLeft, .spaceRight, .missionControl, .appWindows, .showDesktop,
             .screenshotScreen, .screenshotScreenToClipboard, .screenshotArea, .screenshotAreaToClipboard, .screenshotOptions, .lockScreen, .nextInputSource:
            return true
        default: return false
        }
    }

    /// The media key behind it, if any, with the modifiers macOS reads as "a little" (⌥⇧).
    public var mediaKey: (MediaKey, Mods)? {
        let fine: Mods = [.leftOption, .leftShift]
        switch self {
        case .volumeUp: return (.volumeUp, [])
        case .volumeDown: return (.volumeDown, [])
        case .volumeUpSmall: return (.volumeUp, fine)
        case .volumeDownSmall: return (.volumeDown, fine)
        case .mute: return (.mute, [])
        case .playPause: return (.play, [])
        case .nextTrack: return (.next, [])
        case .previousTrack: return (.previous, [])
        case .fastForward: return (.fast, [])
        case .rewind: return (.rewind, [])
        case .brightnessUp: return (.brightnessUp, [])
        case .brightnessDown: return (.brightnessDown, [])
        case .brightnessUpSmall: return (.brightnessUp, fine)
        case .brightnessDownSmall: return (.brightnessDown, fine)
        case .keyboardLightUp: return (.illuminationUp, [])
        case .keyboardLightDown: return (.illuminationDown, [])
        case .keyboardLightToggle: return (.illuminationToggle, [])
        case .eject: return (.eject, [])
        default: return nil
        }
    }

    /// The macOS keyboard shortcut behind it (System Settings ▸ Keyboard Shortcuts), if any.
    public var macShortcut: Int? {
        switch self {
        case .missionControl: return 32
        case .appWindows: return 33
        case .showDesktop: return 36
        case .launchpad: return 160
        case .spaceLeft: return 79
        case .spaceRight: return 81
        case .notificationCenter: return 163
        case .spotlight: return 64
        case .nextInputSource: return 61
        case .screenshotScreen: return 28
        case .screenshotScreenToClipboard: return 29
        case .screenshotArea: return 30
        case .screenshotAreaToClipboard: return 31
        case .screenshotOptions: return 184
        default: return nil
        }
    }

    /// Fixed keys for commands that are plain shortcuts in every app.
    public var keys: Combo? {
        switch self {
        case .toggleHiddenFiles: return Combo(code: 47, [.command, .shift])      // ⇧⌘.
        case .lookUp: return Combo(code: 2, [.control, .command])               // ⌃⌘D
        case .characterViewer: return Combo(code: 49, [.control, .command])     // ⌃⌘Space
        case .lockScreen: return Combo(code: 12, [.control, .command])          // ⌃⌘Q
        default: return nil
        }
    }

    /// Commands that change things the user can't easily undo ask first.
    public var confirms: Bool { self == .logOut || self == .restart || self == .shutDown || self == .emptyTrash }
}

/// Everyday commands most apps share, sent as their standard shortcuts (H-A5.94, H-A5.147).
public enum StandardCommand: String, Codable, Sendable, CaseIterable {
    case copy, cut, paste, pasteAndMatchStyle, undo, redo, selectAll, find, findNext
    case newWindow, newTab, closeTab, closeWindow, nextTab, previousTab, reopenClosedTab
    case back, forward, reload, zoomIn, zoomOut, actualSize, fullScreen, minimize, save, print, preferences, quitApp
    public var label: String {
        switch self {
        case .copy: return "Copy"
        case .cut: return "Cut"
        case .paste: return "Paste"
        case .pasteAndMatchStyle: return "Paste and match style"
        case .undo: return "Undo"
        case .redo: return "Redo"
        case .selectAll: return "Select all"
        case .find: return "Find"
        case .findNext: return "Find next"
        case .newWindow: return "New window"
        case .newTab: return "New tab"
        case .closeTab: return "Close tab"
        case .closeWindow: return "Close window"
        case .nextTab: return "Next tab"
        case .previousTab: return "Previous tab"
        case .reopenClosedTab: return "Reopen closed tab"
        case .back: return "Back"
        case .forward: return "Forward"
        case .reload: return "Reload"
        case .zoomIn: return "Zoom in"
        case .zoomOut: return "Zoom out"
        case .actualSize: return "Actual size"
        case .fullScreen: return "Full screen"
        case .minimize: return "Minimise"
        case .save: return "Save"
        case .print: return "Print"
        case .preferences: return "Settings of the front app"
        case .quitApp: return "Quit the front app"
        }
    }
    public var combo: Combo {
        switch self {
        case .copy: return Combo(code: 8, [.command])
        case .cut: return Combo(code: 7, [.command])
        case .paste: return Combo(code: 9, [.command])
        case .pasteAndMatchStyle: return Combo(code: 9, [.option, .shift, .command])
        case .undo: return Combo(code: 6, [.command])
        case .redo: return Combo(code: 6, [.shift, .command])
        case .selectAll: return Combo(code: 0, [.command])
        case .find: return Combo(code: 3, [.command])
        case .findNext: return Combo(code: 5, [.command])
        case .newWindow: return Combo(code: 45, [.command])
        case .newTab: return Combo(code: 17, [.command])
        case .closeTab, .closeWindow: return Combo(code: 13, [.command])
        case .nextTab: return Combo(code: 30, [.shift, .command])
        case .previousTab: return Combo(code: 33, [.shift, .command])
        case .reopenClosedTab: return Combo(code: 17, [.shift, .command])
        case .back: return Combo(code: 33, [.command])
        case .forward: return Combo(code: 30, [.command])
        case .reload: return Combo(code: 15, [.command])
        case .zoomIn: return Combo(code: 24, [.command])
        case .zoomOut: return Combo(code: 27, [.command])
        case .actualSize: return Combo(code: 29, [.command])
        case .fullScreen: return Combo(code: 3, [.control, .command])
        case .minimize: return Combo(code: 46, [.command])
        case .save: return Combo(code: 1, [.command])
        case .print: return Combo(code: 35, [.command])
        case .preferences: return Combo(code: 43, [.command])
        case .quitApp: return Combo(code: 12, [.command])
        }
    }
}

// MARK: - macOS's own shortcuts

/// The keyboard shortcuts in System Settings ▸ Keyboard ▸ Keyboard Shortcuts, by their id in macOS's settings, with
/// the keys macOS uses when the user hasn't changed them. Actions press the user's current keys, so they keep
/// working when someone has changed them (H-A5.131). Ids 60, 61 and 64 were seen in a real settings file; the rest
/// are widely published and marked as such in the feature map.
public enum MacShortcuts {
    public struct Entry: Sendable {
        public let id: Int
        public let name: String
        public let defaultKeys: Combo?
        public let onByDefault: Bool
    }

    public static let all: [Entry] = {
        var e: [Entry] = [
            Entry(id: 32, name: "Mission Control", defaultKeys: Combo(code: 126, [.control]), onByDefault: true),
            Entry(id: 33, name: "Application windows", defaultKeys: Combo(code: 125, [.control]), onByDefault: true),
            Entry(id: 36, name: "Show desktop", defaultKeys: Combo(code: 103, []), onByDefault: true),
            Entry(id: 79, name: "Move left a space", defaultKeys: Combo(code: 123, [.control]), onByDefault: true),
            Entry(id: 81, name: "Move right a space", defaultKeys: Combo(code: 124, [.control]), onByDefault: true),
            Entry(id: 64, name: "Show Spotlight search", defaultKeys: Combo(code: 49, [.command]), onByDefault: true),
            Entry(id: 65, name: "Show Finder search window", defaultKeys: Combo(code: 49, [.option, .command]), onByDefault: true),
            Entry(id: 60, name: "Select the previous input source", defaultKeys: Combo(code: 49, [.control]), onByDefault: true),
            Entry(id: 61, name: "Select next source in Input menu", defaultKeys: Combo(code: 49, [.control, .option]), onByDefault: true),
            Entry(id: 28, name: "Save picture of screen as a file", defaultKeys: Combo(code: 20, [.shift, .command]), onByDefault: true),
            Entry(id: 29, name: "Copy picture of screen to the clipboard", defaultKeys: Combo(code: 20, [.control, .shift, .command]), onByDefault: true),
            Entry(id: 30, name: "Save picture of selected area as a file", defaultKeys: Combo(code: 21, [.shift, .command]), onByDefault: true),
            Entry(id: 31, name: "Copy picture of selected area to the clipboard", defaultKeys: Combo(code: 21, [.control, .shift, .command]), onByDefault: true),
            Entry(id: 184, name: "Screenshot and recording options", defaultKeys: Combo(code: 23, [.shift, .command]), onByDefault: true),
            Entry(id: 160, name: "Show Launchpad", defaultKeys: nil, onByDefault: false),
            Entry(id: 163, name: "Show Notification Centre", defaultKeys: nil, onByDefault: false),
        ]
        let digits: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
        for (i, k) in digits.enumerated() {
            e.append(Entry(id: 118 + i, name: "Switch to Desktop \(i + 1)", defaultKeys: Combo(code: k, [.control]), onByDefault: false))
        }
        return e
    }()

    public static func entry(_ id: Int) -> Entry? { all.first { $0.id == id } }
    public static func name(_ id: Int) -> String { entry(id)?.name ?? "macOS shortcut \(id)" }

    /// The keys to press for `id`, given macOS's stored shortcut settings (the `AppleSymbolicHotKeys` dictionary).
    /// nil with a reason when it's switched off or has no keys.
    public static func keys(_ id: Int, stored: [String: Any]?) -> (Combo?, String?) {
        let e = entry(id)
        if let s = stored?["\(id)"] as? [String: Any] {
            let enabled = (s["enabled"] as? Bool) ?? ((s["enabled"] as? Int).map { $0 != 0 } ?? true)
            if !enabled { return (nil, "“\(name(id))” is turned off in System Settings ▸ Keyboard ▸ Keyboard Shortcuts.") }
            if let v = s["value"] as? [String: Any], let p = v["parameters"] as? [Any], p.count == 3,
               let code = (p[1] as? Int) ?? (p[1] as? NSNumber)?.intValue, let flags = (p[2] as? Int) ?? (p[2] as? NSNumber)?.intValue,
               code != 65535 {
                var m = Mods(cgFlags: UInt64(flags))
                m.remove(.fn)
                return (Combo(.code(UInt16(code)), m.eitherSides), nil)
            }
        } else if let e, !e.onByDefault {
            return (nil, "“\(e.name)” is off by default: turn it on in System Settings ▸ Keyboard ▸ Keyboard Shortcuts.")
        }
        if let k = e?.defaultKeys { return (k, nil) }
        return (nil, "“\(name(id))” has no keys set in System Settings ▸ Keyboard ▸ Keyboard Shortcuts.")
    }
}

extension Mods {
    /// Side bits widened to "either side".
    public var eitherSides: Mods {
        var out: Mods = contains(.fn) ? [.fn] : []
        for k in ModKind.allCases where k != .fn && has(k) { out.formUnion(Mods.bits(k, .either)) }
        return out
    }
}

// MARK: - System Settings panes

public enum SettingsPanes {
    public static let all: [(id: String, name: String)] = [
        ("com.apple.Keyboard-Settings.extension", "Keyboard"),
        ("com.apple.Keyboard-Settings.extension?Shortcuts", "Keyboard Shortcuts"),
        ("com.apple.Trackpad-Settings.extension", "Trackpad"),
        ("com.apple.Mouse-Settings.extension", "Mouse"),
        ("com.apple.Displays-Settings.extension", "Displays"),
        ("com.apple.Sound-Settings.extension", "Sound"),
        ("com.apple.wifi-settings-extension", "Wi-Fi"),
        ("com.apple.BluetoothSettings", "Bluetooth"),
        ("com.apple.Network-Settings.extension", "Network"),
        ("com.apple.Notifications-Settings.extension", "Notifications"),
        ("com.apple.Focus-Settings.extension", "Focus"),
        ("com.apple.Battery-Settings.extension", "Battery"),
        ("com.apple.Appearance-Settings.extension", "Appearance"),
        ("com.apple.Desktop-Settings.extension", "Desktop & Dock"),
        ("com.apple.preference.security?Privacy_Accessibility", "Privacy & Security ▸ Accessibility"),
        ("com.apple.preference.security", "Privacy & Security"),
        ("com.apple.LoginItems-Settings.extension", "Login Items"),
        ("com.apple.Software-Update-Settings.extension", "Software Update"),
        ("com.apple.Users-Groups-Settings.extension", "Users & Groups"),
        ("com.apple.Date-Time-Settings.extension", "Date & Time"),
        ("com.apple.Accessibility-Settings.extension", "Accessibility"),
        ("com.apple.Lock-Screen-Settings.extension", "Lock Screen"),
    ]
    public static func name(_ id: String) -> String { all.first { $0.id == id }?.name ?? id }
    public static func url(_ id: String) -> URL? { URL(string: id.contains(":") ? id : "x-apple.systempreferences:" + id) }
}

// MARK: - Web search

public enum WebSearches {
    public static let engines: [(name: String, template: String)] = [
        ("Google", "https://www.google.com/search?q={query}"),
        ("DuckDuckGo", "https://duckduckgo.com/?q={query}"),
        ("Bing", "https://www.bing.com/search?q={query}"),
        ("Wikipedia", "https://en.wikipedia.org/wiki/Special:Search?search={query}"),
        ("YouTube", "https://www.youtube.com/results?search_query={query}"),
        ("Maps", "https://maps.apple.com/?q={query}"),
        ("GitHub", "https://github.com/search?q={query}"),
    ]
}

// MARK: - Favourites

public struct FavouriteAction: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var action: Action
    public init(name: String, action: Action) { self.name = name; self.action = action }
}

// MARK: - Tokens in text

/// Placeholders in typed text, URLs, scripts and spoken text: {selection}, {clipboard}, {date}, {time},
/// {datetime}, {frontapp}, {query} (= the selection, or the clipboard when nothing is selected).
public enum Tokens: String, CaseIterable, Sendable {
    case selection, clipboard, date, time, datetime, frontapp, query

    public static func used(in s: String) -> Set<Tokens> {
        Set(allCases.filter { s.localizedCaseInsensitiveContains("{\($0.rawValue)}") })
    }

    public enum Quoting: Sendable { case none, url, shell, appleScript }

    /// Replaces the tokens with `values`, quoted for where the text goes.
    public static func expand(_ s: String, _ values: [Tokens: String], quoting: Quoting = .none) -> String {
        var out = s
        for t in allCases {
            guard let r = out.range(of: "{\(t.rawValue)}", options: .caseInsensitive) else { continue }
            let v = quote(values[t] ?? "", quoting)
            out = out.replacingCharacters(in: r, with: v)
            while let r2 = out.range(of: "{\(t.rawValue)}", options: .caseInsensitive) { out = out.replacingCharacters(in: r2, with: v) }
        }
        return out
    }

    public static func quote(_ v: String, _ q: Quoting) -> String {
        switch q {
        case .none: return v
        case .url:
            var allowed = CharacterSet.urlQueryAllowed
            allowed.remove(charactersIn: "&+=?#")
            return v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v
        case .shell: return "'" + v.replacingOccurrences(of: "'", with: "'\\''") + "'"
        case .appleScript: return "\"" + v.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
    }
}

// MARK: - The action picker's catalogue

/// Actions grouped for the picker, each with a blank to start from (H-A5.2).
public enum ActionCatalog {
    public struct Entry: Identifiable, Sendable {
        public var id: String { category + "/" + name }
        public let category: String
        public let name: String
        public let icon: String
        public let blank: Action
        public let keywords: String
    }

    public static let all: [Entry] = {
        var e: [Entry] = []
        func add(_ c: String, _ n: String, _ i: String, _ a: Action, _ k: String = "") { e.append(Entry(category: c, name: n, icon: i, blank: a, keywords: k)) }
        let none = AppRef(bundleID: "", name: "")
        add("Apps", "Open App", "app", .openApp(none, OpenAppOptions()), "launch switch toggle focus")
        add("Apps", "Hide, Show or Quit an App", "eye.slash", .appCommand(.front, .hide), "hide quit force relaunch others")
        add("Apps", "Next Window of an App", "macwindow.on.rectangle", .appCommand(.front, .cycleWindows), "cycle windows")
        add("Apps", "Previous / Next App", "arrow.left.arrow.right", .switchApp(.previous), "switch last app")
        add("Files and Web", "Open File or Folder", "folder", .openFile("", with: nil), "finder document")
        add("Files and Web", "Open Finder Selection", "folder.badge.gearshape", .openFinderSelection(with: nil), "selected files")
        add("Files and Web", "Open Web Address", "link", .openURL("https://", with: nil, background: false), "url browser link")
        add("Files and Web", "Search the Web", "magnifyingglass", .webSearch(WebSearches.engines[0].template), "google selection query")
        add("Files and Web", "Open a System Settings Pane", "gearshape", .openSettingsPane(SettingsPanes.all[0].id), "preferences")
        add("Files and Web", "Change the Default Browser", "globe", .setDefaultBrowser(none), "browser")
        add("Menus", "Choose a Menu Item", "filemenu.and.selection", .menuItem(path: [], app: nil), "menu command")
        add("Menus", "Open the Context Menu", "contextualmenu.and.cursorarrow", .contextMenu, "right click")
        add("Menus", "Run a Service", "wand.and.stars", .runService(""), "services selection")
        add("Keys and Text", "Press Keys", "command", .pressKeys(KeySend([])), "shortcut keystroke send")
        add("Keys and Text", "Type Text", "character.cursor.ibeam", .typeText(""), "insert string")
        add("Keys and Text", "Paste Text", "doc.on.clipboard", .pasteText(""), "clipboard insert")
        add("Keys and Text", "Everyday Command", "doc.on.doc", .command(.copy), "copy paste undo tab back reload")
        add("Keys and Text", "macOS Keyboard Shortcut", "keyboard", .macShortcut(32), "symbolic system")
        add("Keys and Text", "Hold or Release Modifiers", "shift", .modifierKeys([.leftShift], .down), "shift control option command")
        add("Scripts", "Run Shell Command", "terminal", .runShell(ScriptRun("")), "bash zsh script command line")
        add("Scripts", "Run AppleScript", "applescript", .appleScript(ScriptRun("")), "osascript")
        add("Scripts", "Run JavaScript", "curlybraces", .javaScript(ScriptRun("")), "jxa")
        add("Scripts", "Run a Shortcut", "square.stack.3d.up", .runShortcut(name: "", input: ""), "shortcuts app")
        add("Scripts", "Run Automator Workflow", "gearshape.2", .automator(""), "workflow")
        add("System", "System Command", "desktopcomputer", .system(.missionControl), "volume brightness lock sleep screenshot mission control")
        add("System", "Set Volume", "speaker.wave.2", .setVolume(50), "sound level")
        add("System", "Audio Device", "hifispeaker", .audioDevice(AudioChoice(.output)), "speaker headphones microphone mute")
        add("System", "Control Music", "music.note", .music(.playPause), "itunes play")
        add("System", "Switch Input Source", "globe", .inputSource(""), "keyboard layout language")
        add("System", "Go to Desktop N", "rectangle.split.3x1", .desktop(1), "space")
        add("System", "Keep the Mac Awake", "cup.and.saucer", .keepAwake(minutes: 0), "caffeinate sleep")
        add("System", "Wi-Fi On/Off", "wifi", .wifi(.toggle), "wireless network")
        add("Windows", "Move and Resize a Window", "rectangle.split.2x1", .window(.place(.leftHalf), .front), "snap half left right maximize thirds quarters")
        add("Windows", "Window to Another Display", "display.2", .window(.display(.next, .keepRelative), .front), "monitor screen")
        add("Windows", "Window Back to Its Size Before", "arrow.uturn.backward.square", .window(.restore, .front), "undo restore")
        add("Windows", "Minimise, Zoom, Close or Hide", "macwindow", .window(.state(.minimize), .front), "minimize full screen close gather")
        add("Windows", "Exact Place and Size", "ruler", .window(.exact(ExactFrame()), .front), "position pixels")
        add("Windows", "Window Larger or Smaller", "arrow.up.left.and.arrow.down.right", .window(.grow(true), .front), "grow shrink")
        add("Windows", "Nudge a Window", "arrow.left.and.right", .window(.nudge(.left), .front), "move step")
        add("Windows", "Move or Resize with the Pointer", "cursorarrow.motionlines", .window(.moveWithPointer(.toggle), .front), "drag mouse")
        add("Windows", "Save or Restore a Window Layout", "square.grid.2x2", .window(.saveLayout("Layout"), .front), "workspace arrangement")
        add("Windows", "Remember or Restore a Window's Place", "pin", .window(.saveFrame(1), .front), "frame slot")
        add("Windows", "Arrange Windows Side by Side", "rectangle.split.3x1", .window(.tile, .front), "tile")
        add("Windows", "macOS Tiling Command", "rectangle.lefthalf.inset.filled", .window(.native(.left), .front), "native sequoia split view")
        add("Windows", "Go to Another Window", "arrow.right.square", .window(.focus(.nextVisible), .front), "focus switch direction")
        add("Windows", "Remember a Window and Go Back to It", "bookmark", .window(.remember(1), .front), "mark return")
        add("Windows", "Window to Another Desktop", "rectangle.on.rectangle", .window(.toSpace(.right), .front), "space")
        add("Windows", "Focus Follows the Pointer", "cursorarrow.rays", .window(.focusFollowsMouse(.toggle), .front), "hover mouse")
        add("Windows", "Stage Manager On/Off", "squares.leading.rectangle", .window(.stageManager(.toggle), .front), "stage")
        add("Windows", "Keep a Window on Top", "pin", .window(.keepOnTop(.toggle), .front), "pin float always on top")
        add("Windows", "Window to a Snap Area", "rectangle.dashed", .window(.snapArea(UUID()), .front), "zone drop area")
        add("Text and Snippets", "Insert Snippet", "text.insert", .insertSnippet(SnippetInsert("")), "type paste text expand placeholder fill-in")
        add("Text and Snippets", "Set the Clipboard", "doc.on.clipboard.fill", .insertSnippet({ var s = SnippetInsert(""); s.destination = .clipboard; return s }()), "copy clipboard text")
        add("Text and Snippets", "Change the Clipboard or Selection", "textformat", .clipboardChange(ClipboardChange(.plain)), "plain uppercase lowercase title trim format style")
        add("Text and Snippets", "Search Snippets", "magnifyingglass", .snippetTool(.picker), "picker find insert")
        add("Text and Snippets", "Snippets Menu", "list.bullet", .snippetTool(.phraseMenu), "phrase menu popup")
        add("Text and Snippets", "New Snippet from Selection", "plus.square.on.square", .snippetTool(.newFromSelection), "quick add")
        add("Mouse and Pointer", "Click", "cursorarrow.click", .pointer(.click(button: 0, count: 1, mods: [], phase: .click)), "mouse button press right middle double triple")
        add("Mouse and Pointer", "Move the Pointer", "arrow.up.and.down.and.arrow.left.and.right", .pointer(.move(.right, .normal, held: true)), "mouse keys cursor nudge")
        add("Mouse and Pointer", "Move the Pointer to a Place", "scope", .pointer(.moveTo(PointerSpot())), "position corner centre window button")
        add("Mouse and Pointer", "Scroll", "arrow.up.arrow.down", .pointer(.scroll(.down, amount: 3, unit: .lines, smooth: false)), "wheel page")
        add("Mouse and Pointer", "Remember the Pointer Position", "pin", .pointer(.save("")), "save store")
        add("Mouse and Pointer", "Put the Pointer Back", "arrow.uturn.backward", .pointer(.restore("")), "restore return")
        add("Mouse and Pointer", "Click Lock", "lock", .pointer(.clickLock(.toggle)), "drag hold button")
        add("Mouse and Pointer", "Autoscroll", "arrow.up.and.down.circle", .pointer(.autoscroll(.toggle)), "windows middle click scroll")
        add("Mouse and Pointer", "Block Scrolling", "nosign", .pointer(.scrollBlock(.toggle)), "stop wheel")
        add("Mouse and Pointer", "Scroll One Way Only", "arrow.up.and.down.square", .pointer(.axisLock(.vertical, .toggle)), "lock axis vertical horizontal")
        add("Mouse and Pointer", "Show Where the Pointer Is", "circle.dashed", .pointer(.highlight), "find locate cursor")
        add("Mouse and Pointer", "Pointer Position Window", "number.square", .pointer(.positionWindow), "coordinates live")
        add("Mouse and Pointer", "Copy the Pointer Position", "doc.on.doc", .pointer(.copyPosition), "coordinates")
        add("Mouse and Pointer", "Pointer Speed", "gauge.with.dots.needle.33percent", .pointer(.speed(1)), "tracking speed slow fast")
        add("Mouse and Pointer", "Pointer Acceleration", "speedometer", .pointer(.acceleration(.toggle)), "linear")
        add("Mouse and Pointer", "Pointer to a Window Button", "button.programmable", .pointer(.snapTo(.defaultButton, clickAndReturn: false)), "snap default close ok")
        add("Mouse and Pointer", "Mouse and Trackpad Battery", "battery.75percent", .pointer(.battery), "charge level")
        add("Mouse and Pointer", "Practise Drawn Gestures", "scribble", .pointer(.practiceGestures), "mouse gesture test")
        add("Switchers", "Window Switcher", "rectangle.stack", .switcher(.windows(frontAppOnly: false)), "alt tab windows cycle")
        add("Switchers", "Switch Between the Front App's Windows", "macwindow.on.rectangle", .switcher(.windows(frontAppOnly: true)), "cmd backtick same app")
        add("Switchers", "App Switcher", "square.grid.3x1.below.line.grid.1x2", .switcher(.apps), "cmd tab applications")
        add("Switchers", "Show a Switcher from Settings", "rectangle.stack.badge.person.crop", .switcher(.show(nil)), "custom")
        add("Switchers", "Pick an App to Open", "magnifyingglass", .switcher(.launcher), "launcher palette type name running recent")
        add("Switchers", "Window Hints", "character.cursor.ibeam", .switcher(.hints), "letters over windows jump")
        add("Keyboard Clicking", "Click with Hints", "keyboard.badge.ellipsis", .keyClick(.hints), "homerow shortcat vimac labels click without mouse")
        add("Keyboard Clicking", "Scroll with the Keyboard", "scroll", .keyClick(.scroll), "vim hjkl scroll mode")
        add("Keyboard Clicking", "Search to Click", "text.magnifyingglass", .keyClick(.search), "find button link menu by name click")
        add("Grabwell Hotkeys", "Open the Hotkey Editor", "square.grid.2x2", .app(.openMain), "editor window main")
        add("Grabwell Hotkeys", "Open Settings", "gearshape", .app(.openSettings("general")), "preferences pane tab")
        add("Grabwell Hotkeys", "Show the Menu-Bar Menu", "menubar.rectangle", .app(.showMenu), "status menu icon")
        add("Grabwell Hotkeys", "Switch Profile", "person.2", .app(.switchProfile("")), "profile work gaming set")
        add("Grabwell Hotkeys", "Next Profile", "person.2.circle", .app(.nextProfile), "profile cycle")
        add("Grabwell Hotkeys", "Save a Full Backup", "externaldrive", .app(.exportBackup), "backup export")
        add("Grabwell Hotkeys", "Check for Updates", "arrow.down.circle", .app(.checkUpdates), "update version")
        add("Grabwell Hotkeys", "Our Windows Light or Dark", "circle.lefthalf.filled", .app(.toggleAppearance), "dark mode theme appearance")
        add("Grabwell Hotkeys", "Open Help", "questionmark.circle", .app(.help), "help guide manual")
        add("Grabwell Hotkeys", "Restart Grabwell Hotkeys", "arrow.clockwise", .app(.restart), "relaunch restart")
        add("Grabwell Hotkeys", "Quit Grabwell Hotkeys", "power", .app(.quit), "quit exit")
        add("Flow", "If… Then… Otherwise", "arrow.triangle.branch", .macro(.ifThen(.clipboard(.hasText), then: [], otherwise: [])), "condition else branch case")
        add("Flow", "Repeat", "repeat", .macro(.repeatTimes("3", [])), "loop times")
        add("Flow", "While or Until", "arrow.clockwise", .macro(.whileLoop(.lastStepFailed, until: false, [])), "loop condition")
        add("Flow", "For Each", "list.bullet", .macro(.forEach(.lines("{clipboard}"), variable: "Item", [])), "loop lines files collection")
        add("Flow", "Leave or Continue the Loop", "arrow.uturn.right", .macro(.loop(.breakLoop)), "break continue")
        add("Flow", "Group of Steps", "square.stack", .macro(.group("", concurrent: false, [])), "block concurrent parallel")
        add("Flow", "Comment", "text.bubble", .macro(.comment("")), "note separator")
        add("Flow", "Pause", "pause.circle", .macro(.pause(ms: 500, randomMs: 0)), "wait delay random sleep")
        add("Flow", "Wait Until", "hourglass", .macro(.waitUntil(.clipboardChanged, timeoutMs: 10000, onTimeout: .stop)), "wait for app file key condition")
        add("Flow", "Stop Running Hotkeys", "stop.circle", .macro(.stop(.this)), "cancel abort")
        add("Flow", "Run as a Subroutine", "arrow.right.to.line", .macro(.call(UUID(), args: [], result: "Result")), "call function parameters return")
        add("Flow", "Return a Value", "return", .macro(.returnValue("")), "subroutine result")
        add("Flow", "Try… On Error", "exclamationmark.shield", .macro(.tryCatch([], catch: [])), "catch error handling")
        add("Flow", "Stop with an Error", "xmark.octagon", .macro(.throwError("")), "throw fail")
        add("Flow", "Make Sure", "checkmark.shield", .macro(.assert(.lastStepFailed, message: "")), "assert check")
        add("Flow", "One at a Time", "lock", .macro(.semaphore("", lock: true, timeoutMs: 30000)), "semaphore mutex")
        add("Flow", "Debounce", "timer", .macro(.debounce(ms: 500)), "settle wait repeated")
        add("Flow", "Fire a Named Trigger", "dot.radiowaves.right", .macro(.fireTrigger("")), "named trigger run")
        add("Variables and Text", "Set a Variable", "x.squareroot", .macro(.setVariable(VariableChange())), "variable increase calculate toggle")
        add("Variables and Text", "Change Text", "textformat", .macro(.filter(TextFilterAction())), "filter case trim replace regex encode json javascript transform")
        add("Variables and Text", "Run a Script with Its Result", "terminal", .macro(.script(ScriptStep())), "shell applescript swift output variable")
        add("Variables and Text", "Set the Clipboard To", "doc.on.clipboard", .macro(.setClipboard(.text(""))), "image file find pasteboard")
        add("Variables and Text", "Save or Restore the Clipboard", "tray.and.arrow.down", .macro(.clipboardSlot(save: true, slot: 1)), "slot keep")
        add("Variables and Text", "Read Text on Screen", "text.viewfinder", .macro(.ocr(.screen(nil), variable: "Text")), "ocr recognise")
        add("Variables and Text", "Colour at a Point", "eyedropper", .macro(.pixelColor(PixelTest(), variable: "Colour")), "pixel")
        add("Ask and Show", "Ask for Input", "rectangle.and.pencil.and.ellipsis", .macro(.ask(InputPrompt())), "prompt dialog form password")
        add("Ask and Show", "Show a Message", "exclamationmark.bubble", .macro(.alert(AlertBox())), "alert dialog buttons")
        add("Ask and Show", "Choose from a List", "list.bullet.rectangle.portrait", .macro(.pickFromList(ListPick())), "pick chooser")
        add("Ask and Show", "Collect What's Typed", "keyboard.badge.ellipsis", .macro(.collectTyping(TypingCollect())), "typed input wait key")
        add("Ask and Show", "Highlight an Area", "rectangle.dashed", .macro(.highlightArea(CGRect(x: 100, y: 100, width: 300, height: 200), oval: false, seconds: 2)), "screen rectangle oval")
        add("Files, Web and Apps", "Web Request", "network", .macro(.http(HTTPRequest())), "http get post api url")
        add("Files, Web and Apps", "File Action", "doc", .macro(.file(FileAction())), "copy move rename trash read write")
        add("Files, Web and Apps", "Log a Line to a File", "doc.text", .macro(.log(path: "~/Desktop/Hotkeys log.txt", text: "{datetime} ")), "append")
        add("Files, Web and Apps", "Browser", "safari", .macro(.browser(BrowserAction())), "tab javascript url chrome safari page")
        add("Files, Web and Apps", "Keychain Password", "key", .macro(.keychain(KeychainAction())), "secret")
        add("Files, Web and Apps", "Send an Email or Message", "envelope", .macro(.message(MessageAction())), "mail imessage")
        add("Files, Web and Apps", "Finder Helper", "folder", .macro(.finder(.newTextFile)), "new file compress paths")
        add("Files, Web and Apps", "Change an Image", "photo", .macro(.image(ImageAction())), "resize rotate flip convert")
        add("Files, Web and Apps", "Music Library", "music.note.list", .macro(.musicLibrary(.rate(stars: 5))), "rating playlist")
        add("Files, Web and Apps", "QuickTime Player", "play.rectangle", .macro(.quickTime(.playPause)), "movie video")
        add("Files, Web and Apps", "Calendar Event", "calendar.badge.plus", .macro(.calendarEvent(title: "", inMinutes: 0, lengthMinutes: 30)), "meeting")
        add("Files, Web and Apps", "Desktop Picture", "photo.on.rectangle", .macro(.desktopPicture("")), "wallpaper")
        add("Files, Web and Apps", "Network Location", "network.badge.shield.half.filled", .macro(.networkLocation("Automatic")), "location")
        add("Files, Web and Apps", "Press a Button in a Window", "button.horizontal.top.press", .macro(.pressUIElement(UIElementTest())), "ui element click checkbox")
        add("Files, Web and Apps", "Click a Menu Bar Item", "menubar.rectangle", .macro(.clickMenuExtra("")), "status item extra")
        add("Files, Web and Apps", "Send a System Notification", "antenna.radiowaves.left.and.right", .macro(.postNotification(name: "", object: "")), "distributed message")
        add("Recording and Input", "Record a Macro", "record.circle", .macro(.record), "recorder keys mouse")
        add("Recording and Input", "Play a Recording", "play.circle", .macro(.play(Recording())), "playback macro")
        add("Recording and Input", "Quick Recording", "record.circle.fill", .macro(.quickMacro(.toggleRecording)), "quick macro replay")
        add("Recording and Input", "Block Keyboard and Mouse", "hand.raised", .macro(.blockInput(.on)), "input lock")
        add("Help and Discovery", "Show the Cheat Sheet", "list.bullet.rectangle", .cheatSheet(.toggle), "overlay shortcuts help guide")
        add("Help and Discovery", "Run a Hotkey by Name", "magnifyingglass", .runByName, "search launcher spotlight")
        add("Help and Discovery", "Show a Palette", "square.grid.2x2", .palette(.activeHotkeys), "floating menu buttons")
        add("Help and Discovery", "Show or Hide All Palettes", "eye.slash", .palettes(.toggle), "floating menu")
        add("Help and Discovery", "Front App's Shortcuts as a Menu", "filemenu.and.selection", .appShortcutsMenu, "menu bar shortcuts popup")
        add("Help and Discovery", "Key Viewer", "keyboard.badge.eye", .keyViewer(.toggle), "keys pressed show")
        add("Help and Discovery", "Presenter Mode", "person.wave.2", .presenter(.toggle), "keystrokes screencast clicks spotlight")
        add("Keyboard", "Remap a Key", "arrow.left.arrow.right.square", .setRemap(from: .capsLock, to: .escape), "remap mode key change")
        add("Keyboard", "Reset Remaps Made by Actions", "arrow.uturn.backward.square", .resetActionRemaps, "remap restore")
        add("Keyboard", "Caps Lock / Num Lock", "capslock", .lockKey(.capsLock, .toggle), "caps num lock state")
        add("Keyboard", "Caps Lock Light", "lightbulb", .capsLight(.toggle), "led indicator")
        add("Keyboard", "Standard Function Keys On/Off", "f.cursive", .functionKeys(.toggle), "fn f1 f2 special keys media")
        add("Keyboard", "Turn a Mode On/Off", "square.3.layers.3d", .mode(UUID(), .toggle), "layer modal leader arm group")
        add("Keyboard", "Repeat Last Key or Action", "repeat", .repeatLast(.key), "again")
        add("Keyboard", "Caps Word", "textformat.size.larger", .capsWord(.toggle), "capitals upper case word")
        add("Keyboard", "Reset Key Sequences", "xmark.circle", .resetSequences, "leader typed cancel")
        add("Keyboard", "Key Macro with Timing", "metronome", .keyMacro(KeyMacro([])), "taps delays repeat while held")
        add("Keyboard", "Virtual Key", "keyboard.badge.ellipsis", .virtualKey("", .tap), "press release toggle")
        add("Feedback", "Show Notice", "text.bubble", .showHUD(text: "", style: .normal), "hud message large type")
        add("Feedback", "Show Notification", "bell", .notify(title: "", text: "", subtitle: "", sound: false), "alert")
        add("Feedback", "Play Sound", "speaker.wave.3", .playSound("Glass"), "beep")
        add("Feedback", "Speak Text", "waveform", .speak("{selection}"), "say voice")
        add("Control", "Wait", "hourglass", .delay(ms: 500), "delay pause")
        add("Control", "Hotkeys On/Off", "power", .hotkeysOnOff(.toggle, seconds: 0), "pause disable")
        add("Control", "Turn a Hotkey or Group On/Off", "switch.2", .setEnabled(target: UUID(), group: false, .toggle), "enable disable")
        add("Control", "Run Another Hotkey", "arrow.triangle.turn.up.right.diamond", .runItem(UUID()), "call")
        add("Control", "Run Whatever a Shortcut Does", "arrow.uturn.right", .fireShortcut(Combo(.code(0), [])), "trigger")
        add("Control", "Reload Settings", "arrow.clockwise", .reloadSettings, "config file")
        return e
    }()

    public static var categories: [String] {
        var seen: [String] = []
        for e in all where !seen.contains(e.category) { seen.append(e.category) }
        return seen
    }

    /// Search by every word; system commands are searchable one by one.
    public static func search(_ q: String) -> [Entry] {
        let words = q.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return all }
        var out = all.filter { e in words.allSatisfy { w in (e.name + " " + e.keywords + " " + e.category).lowercased().contains(w) } }
        for c in SystemCommand.allCases where words.allSatisfy({ (c.label + " " + c.category).lowercased().contains($0) }) {
            out.append(Entry(category: "System", name: c.label, icon: "desktopcomputer", blank: .system(c), keywords: ""))
        }
        for c in StandardCommand.allCases where words.allSatisfy({ c.label.lowercased().contains($0) }) {
            out.append(Entry(category: "Keys and Text", name: c.label, icon: "doc.on.doc", blank: .command(c), keywords: ""))
        }
        return out
    }
}
