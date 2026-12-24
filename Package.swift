// swift-tools-version:5.10
import PackageDescription

// Target names are neutral on purpose: the product name lives only in app.env.
let package = Package(
    name: "GrabwellHotkeys",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "MacApp", targets: ["MacApp"]), .executable(name: "CLITool", targets: ["CLITool"])],
    targets: [
        // Hotkey logic with no interface: keys, triggers, items, the matching engine and its timers, settings file.
        .target(name: "HotkeyCore"),
        .testTarget(name: "HotkeyCoreTests", dependencies: ["HotkeyCore"]),
        // The menu bar app: event tap, windows, actions.
        .executableTarget(name: "MacApp", dependencies: ["HotkeyCore"]),
        // The command-line tool shipped inside the app; it talks to the running app (M15).
        .executableTarget(name: "CLITool", dependencies: ["HotkeyCore"]),
    ]
)
