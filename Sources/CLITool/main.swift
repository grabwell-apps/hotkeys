import CoreFoundation
import Foundation
import HotkeyCore

// The command-line tool (M15, H-A11.52, H-A5.57, H-A11.74, H-A4.40). It checks the command, sends it to the running
// app over a local message port and prints the answer. `-` reads one command per line from standard input and
// answers each with one line of JSON.

/// The app's id: from the app bundle this tool sits in (followed through links), else the default.
func bundleID() -> String {
    if let e = ProcessInfo.processInfo.environment["GRABWELL_HOTKEYS_BUNDLE_ID"], !e.isEmpty { return e }
    var url = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0]).resolvingSymlinksInPath()
    while url.path != "/" {
        url.deleteLastPathComponent()
        if url.lastPathComponent == "Contents", let d = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist")),
           let id = d["CFBundleIdentifier"] as? String { return id }
    }
    return "app.grabwell.hotkeys"
}

let id = bundleID()
let portName = id + ".cli"
let cwd = FileManager.default.currentDirectoryPath

func eprint(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

/// Opens the app in the background when it isn't running, and waits up to 10 s for it to answer.
func remotePort() -> CFMessagePort? {
    if let p = CFMessagePortCreateRemote(nil, portName as CFString) { return p }
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = ["-g", "-b", id]
    try? open.run()
    open.waitUntilExit()
    for _ in 0..<50 {
        Thread.sleep(forTimeInterval: 0.2)
        if let p = CFMessagePortCreateRemote(nil, portName as CFString) { return p }
    }
    return nil
}

/// Sends one command; returns the exit code and the answer.
func send(_ args: [String]) -> (Int32, String) {
    guard let port = remotePort() else { return (3, "Grabwell Hotkeys isn't running and couldn't be opened.") }
    guard let payload = try? JSONSerialization.data(withJSONObject: ["args": args, "cwd": cwd]) else { return (3, "Couldn't send the command.") }
    var reply: Unmanaged<CFData>?
    let r = CFMessagePortSendRequest(port, 0, payload as CFData, 5, 60, CFRunLoopMode.defaultMode.rawValue, &reply)
    guard r == kCFMessagePortSuccess, let data = reply?.takeRetainedValue() as Data?,
          let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        return (3, "No answer from Grabwell Hotkeys (it may be busy or showing a dialog).")
    }
    return (Int32((o["code"] as? Int) ?? 1), (o["out"] as? String) ?? "")
}

/// Checks the command here first, so a typo doesn't need the app.
func check(_ args: [String]) -> (Int32, String)? {
    switch CLIRequest.parse(args, cwd: cwd) {
    case .failure(let e): return (2, e.message)
    case .success(let r):
        if r.command == .help { return (0, CLIRequest.usage) }
        return nil
    }
}

let args = Array(CommandLine.arguments.dropFirst())
if args == ["-"] {
    // One command per line: a JSON array of arguments, or words separated by spaces.
    while let line = readLine() {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { continue }
        let a = (try? JSONSerialization.jsonObject(with: Data(t.utf8)) as? [String]) ?? t.split(separator: " ").map(String.init)
        let (code, out) = check(a) ?? send(a)
        let reply = (try? JSONSerialization.data(withJSONObject: ["code": code, "out": out])) ?? Data()
        print(String(decoding: reply, as: UTF8.self))
        fflush(stdout)
    }
    exit(0)
}
let (code, out) = check(args) ?? send(args)
if code == 0 { if !out.isEmpty { print(out) } } else { eprint(out) }
exit(code)
