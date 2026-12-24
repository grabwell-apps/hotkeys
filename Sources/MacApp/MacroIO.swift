import AppKit
import HotkeyCore
import Security

/// Files, web requests, the keychain and other apps for macros (M11). During the self-test files are only touched
/// inside the scratch support folder; everything else is recorded, and answers come from the test values.
enum MacroIO {
    static var testHTTP: (status: Int, body: String) = (200, "")
    static var testKeychain: [String: String] = [:]

    /// Files outside the scratch folder are never touched by the self-test.
    static func allowed(_ path: String) -> Bool {
        !System.selfTest || path.hasPrefix(supportFolder().standardizedFileURL.path)
    }
    static func full(_ p: String) -> String { ((p as NSString).expandingTildeInPath as NSString).standardizingPath }

    // MARK: Web

    static func http(_ h: HTTPRequest, _ ex: (String) -> String, done: @escaping (Int, String, String?) -> Void) {
        let address = ex(h.url)
        guard let url = URL(string: address), url.scheme == "http" || url.scheme == "https" else {
            return done(0, "", String(format: L("“%@” isn't a web address."), address))
        }
        if System.selfTest {
            System.record("http \(h.method.rawValue) \(address)" + (h.body.isEmpty ? "" : " \(ex(h.body))"))
            return done(testHTTP.status, testHTTP.body, testHTTP.status >= 400 ? String(format: L("The server answered %d."), testHTTP.status) : nil)
        }
        var req = URLRequest(url: url, timeoutInterval: TimeInterval(max(1, h.timeoutS)))
        req.httpMethod = h.method.rawValue
        for (k, v) in HTTPRequest.headerPairs(ex(h.headers)) { req.setValue(v, forHTTPHeaderField: k) }
        if h.method != .GET, !h.body.isEmpty { req.httpBody = Data(ex(h.body).utf8) }
        URLSession.shared.dataTask(with: req) { data, resp, err in
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let body = String(decoding: (data ?? Data()).prefix(2_000_000), as: UTF8.self)
            DispatchQueue.main.async {
                if let err { return done(status, body, err.localizedDescription) }
                done(status, body, status >= 400 ? String(format: L("The server answered %d."), status) : nil)
            }
        }.resume()
    }

    // MARK: Files

    static func write(_ path: String, _ text: String, append: Bool) -> String? {
        guard allowed(path) else { System.record("\(append ? "append" : "write") \((path as NSString).lastPathComponent)"); return nil }
        do {
            try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            if append, let h = FileHandle(forWritingAtPath: path) {
                h.seekToEndOfFile(); h.write(Data(text.utf8)); try h.close()
            } else {
                try text.write(toFile: path, atomically: true, encoding: .utf8)
            }
            return nil
        } catch { return error.localizedDescription }
    }

    /// One line with the date and time, for Log a Line (H-A5.184).
    static func appendLine(_ path: String, _ text: String) -> String? {
        let p = full(path.isEmpty ? supportFolder().appendingPathComponent("Macro log.txt").path : path)
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate, .withFullTime, .withSpaceBetweenDateAndTime])
        return write(p, "\(stamp)  \(text)\n", append: true)
    }

    static func file(_ f: FileAction, _ ex: (String) -> String, done: @escaping (String?, [String: String]) -> Void) {
        let path = full(ex(f.path))
        let fm = FileManager.default
        let name = (path as NSString).lastPathComponent
        guard !ex(f.path).isEmpty else { return done(L("No file chosen."), [:]) }
        if f.op != .newFolder, f.op != .write, f.op != .append, !fm.fileExists(atPath: path) {
            return done(String(format: L("“%@” doesn't exist."), name), [:])
        }
        let inScratch = allowed(path)
        func touching(_ what: String, _ body: () throws -> Void) -> String? {
            if !inScratch { System.record("\(what) \(name)"); return nil }
            do { try body(); return nil } catch { return error.localizedDescription }
        }
        switch f.op {
        case .copy, .move:
            let dir = full(ex(f.target))
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else { return done(String(format: L("The folder “%@” doesn't exist."), ex(f.target)), [:]) }
            let dest = FileAction.uniquePath((dir as NSString).appendingPathComponent(name)) { fm.fileExists(atPath: $0) }
            done(touching(f.op == .copy ? "copy" : "move") {
                if f.op == .copy { try fm.copyItem(atPath: path, toPath: dest) } else { try fm.moveItem(atPath: path, toPath: dest) }
            }, ["FilePath": dest])
        case .rename:
            let newName = ex(f.target)
            guard !newName.isEmpty, !newName.contains("/") else { return done(L("The new name can't be empty or contain /."), [:]) }
            let dest = ((path as NSString).deletingLastPathComponent as NSString).appendingPathComponent(newName)
            guard !fm.fileExists(atPath: dest) else { return done(String(format: L("“%@” already exists."), newName), [:]) }
            done(touching("rename") { try fm.moveItem(atPath: path, toPath: dest) }, ["FilePath": dest])
        case .duplicate:
            let dest = FileAction.uniquePath(path) { fm.fileExists(atPath: $0) }
            done(touching("duplicate") { try fm.copyItem(atPath: path, toPath: dest) }, ["FilePath": dest])
        case .trash:
            if System.selfTest { System.record("trash \(name)"); return done(nil, [:]) }
            done(touching("trash") { try fm.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil) }, [:])
        case .delete:
            done(touching("delete") { try fm.removeItem(atPath: path) }, [:])
        case .newFolder:
            let dest = FileAction.uniquePath(path) { fm.fileExists(atPath: $0) }
            done(touching("new folder") { try fm.createDirectory(atPath: dest, withIntermediateDirectories: true) }, ["FilePath": dest])
        case .reveal:
            System.reveal(URL(fileURLWithPath: path)); done(nil, [:])
        case .read:
            guard let data = fm.contents(atPath: path) else { return done(String(format: L("“%@” couldn't be read."), name), [:]) }
            guard data.count < 20_000_000 else { return done(String(format: L("“%@” is too big to read into a variable."), name), [:]) }
            done(nil, [f.variable.isEmpty ? "FileText" : f.variable: String(decoding: data, as: UTF8.self)])
        case .write, .append:
            done(write(path, ex(f.text), append: f.op == .append), [:])
        case .info:
            let a = (try? fm.attributesOfItem(atPath: path)) ?? [:]
            let v = f.variable.isEmpty ? "File" : f.variable
            let isDir = (a[.type] as? FileAttributeType) == .typeDirectory
            done(nil, [
                v + "Name": name,
                v + "Size": String((a[.size] as? NSNumber)?.intValue ?? 0),
                v + "Created": ((a[.creationDate] as? Date) ?? .distantPast).formatted(date: .numeric, time: .shortened),
                v + "Modified": ((a[.modificationDate] as? Date) ?? .distantPast).formatted(date: .numeric, time: .shortened),
                v + "Kind": isDir ? "folder" : ((path as NSString).pathExtension.isEmpty ? "file" : (path as NSString).pathExtension.lowercased()),
            ])
        }
    }

    // MARK: Clipboard

    static func setClipboard(_ c: ClipboardSet, _ ex: (String) -> String) -> String? {
        switch c {
        case .text(let t): System.clipboardText = ex(t); return nil
        case .findPasteboard(let t): System.findText = ex(t); return nil
        case .file(let p), .image(let p):
            let path = full(ex(p))
            guard FileManager.default.fileExists(atPath: path) else { return String(format: L("“%@” doesn't exist."), (path as NSString).lastPathComponent) }
            if System.selfTest { System.record("clipboard \(c.label.lowercased()) \((path as NSString).lastPathComponent)"); return nil }
            let pb = NSPasteboard.general
            pb.clearContents()
            if case .image = c {
                guard let img = NSImage(contentsOfFile: path) else { return L("That file isn't a picture.") }
                pb.writeObjects([img])
            } else {
                pb.writeObjects([URL(fileURLWithPath: path) as NSURL])
            }
            return nil
        }
    }

    // MARK: Text from pictures

    static func ocr(_ s: OCRSource, _ ex: (String) -> String, done: @escaping (String?, String?) -> Void) {
        if System.selfTest { System.record("read text from \(s.label.lowercased())"); return done(System.testOCRText ?? "", nil) }
        let noAccess = L("The screen couldn't be read: allow Screen Recording for Grabwell Hotkeys.")
        var image: CGImage?
        switch s {
        case .screen(let r): image = System.captureSync(r)
        case .frontWindow:
            guard CGPreflightScreenCaptureAccess() else { return done(nil, noAccess) }
            image = System.captureSync(System.frontWindowFrame())
        case .clipboard:
            guard let img = NSImage(pasteboard: .general) else { return done(nil, L("There's no picture on the clipboard.")) }
            image = img.cgImage(forProposedRect: nil, context: nil, hints: nil)
        case .file(let p):
            guard let img = NSImage(contentsOfFile: full(ex(p))) else { return done(nil, L("That file isn't a picture.")) }
            image = img.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        guard let image else { return done(nil, noAccess) }
        DispatchQueue.global(qos: .userInitiated).async {
            let text = System.recognise(image)
            DispatchQueue.main.async { done(text, nil) }
        }
    }

    // MARK: Browsers

    /// The browser to talk to: the chosen one, or the browser in front.
    static func browserID(_ b: BrowserChoice) -> String? {
        if let id = b.bundleID { return id }
        let front = System.frontBundleID ?? ""
        let known = BrowserChoice.allCases.compactMap(\.bundleID)
        if known.contains(front) { return front }
        return known.first { id in NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == id } }
    }

    static func browser(_ b: BrowserAction, _ ex: (String) -> String, done: @escaping (String?, String?) -> Void) {
        guard let id = System.selfTest ? (b.browser.bundleID ?? "com.apple.Safari") : browserID(b.browser) else { return done(nil, L("No supported browser is open.")) }
        let safari = id == "com.apple.Safari"
        let app = "application id \"\(id)\""
        func js(_ code: String) -> String {
            let q = TextFilters.apply(.jsonEscape, code)
            return safari ? "tell \(app) to do JavaScript \"\(q)\" in current tab of front window"
                          : "tell \(app) to execute active tab of front window javascript \"\(q)\""
        }
        let tab = safari ? "current tab of front window" : "active tab of front window"
        let script: String
        switch b.command {
        case .newTab(let u):
            let url = ex(u)
            script = safari ? "tell \(app) to tell front window to set current tab to (make new tab\(url.isEmpty ? "" : " with properties {URL:\"\(url)\"}"))"
                            : "tell \(app) to tell front window to make new tab\(url.isEmpty ? "" : " with properties {URL:\"\(url)\"}")"
        case .newWindow(let u):
            let url = ex(u)
            script = safari ? "tell \(app) to make new document\(url.isEmpty ? "" : " with properties {URL:\"\(url)\"}")"
                            : "tell \(app) to make new window\nif \"\(url)\" is not \"\" then tell \(app) to set URL of active tab of front window to \"\(url)\""
        case .nextTab, .previousTab:
            let step = b.command == .nextTab ? 1 : -1
            script = safari
                ? "tell \(app) to tell front window\nset n to count of tabs\nset i to (index of current tab) + (\(step))\nif i > n then set i to 1\nif i < 1 then set i to n\nset current tab to tab i\nend tell"
                : "tell \(app) to tell front window\nset n to count of tabs\nset i to (active tab index) + (\(step))\nif i > n then set i to 1\nif i < 1 then set i to n\nset active tab index to i\nend tell"
        case .closeTab: script = "tell \(app) to close \(tab)"
        case .closeOtherTabs, .closeTabsRight, .closeTabsLeft:
            let cur = safari ? "index of current tab" : "active tab index"
            let test = b.command == .closeOtherTabs ? "i is not c" : b.command == .closeTabsRight ? "i > c" : "i < c"
            script = "tell \(app) to tell front window\nset c to \(cur)\nrepeat with i from (count of tabs) to 1 by -1\nif \(test) then close tab i\nend repeat\nend tell"
        case .reload: script = safari ? js("location.reload()") : "tell \(app) to reload active tab of front window"
        case .setURL(let u): script = "tell \(app) to set URL of \(tab) to \"\(ex(u))\""
        case .getURL: script = "tell \(app) to get URL of \(tab)"
        case .getTitle: script = safari ? "tell \(app) to get name of current tab of front window" : "tell \(app) to get title of active tab of front window"
        case .check: script = js("1+1")
        case .runJS, .clickLink, .setField, .submitForm, .fieldValue:
            script = js(ex(b.command.pageScript ?? ""))
        }
        let (out, err) = System.appleScript(script)
        if let err {
            if err.contains("JavaScript") || err.contains("-1708") || err.contains("Allow JavaScript") {
                return done(nil, safari ? L("Safari blocks this: turn on Settings ▸ Developer ▸ Allow JavaScript from Apple Events.")
                                        : L("The browser blocks this: turn on View ▸ Developer ▸ Allow JavaScript from Apple Events."))
            }
            return done(nil, err)
        }
        done(out, nil)
    }

    // MARK: Keychain (H-A5.210)

    static func keychainSave(_ service: String, _ account: String, _ value: String) -> String? {
        guard !service.isEmpty else { return L("Give the password a name (service).") }
        if System.selfTest { testKeychain["\(service)/\(account)"] = value; System.record("keychain save \(service)"); return nil }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Grabwell Hotkeys: " + service, kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
        var add = q; add[kSecValueData as String] = Data(value.utf8)
        let s = SecItemAdd(add as CFDictionary, nil)
        return s == errSecSuccess ? nil : (SecCopyErrorMessageString(s, nil) as String? ?? L("The keychain refused it."))
    }

    static func keychainRead(_ service: String, _ account: String) -> String? {
        if System.selfTest { return testKeychain["\(service)/\(account)"] }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Grabwell Hotkeys: " + service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    // MARK: Other apps

    private static func q(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }

    static func message(_ m: MessageAction, _ ex: (String) -> String) -> String? {
        let to = ex(m.to), text = ex(m.text)
        guard !to.isEmpty else { return L("Who is it to?") }
        let script: String
        switch m.kind {
        case .email:
            script = """
            tell application "Mail"
            set m to make new outgoing message with properties {subject:"\(q(ex(m.subject)))", content:"\(q(text))", visible:true}
            tell m to make new to recipient with properties {address:"\(q(to))"}
            \(m.send ? "send m" : "activate")
            end tell
            """
        case .iMessage:
            if !m.send {
                let url = URL(string: "sms:\(to.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? to)&body=\(text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")")
                if let url { _ = System.open(url) }
                return nil
            }
            script = "tell application \"Messages\" to send \"\(q(text))\" to participant \"\(q(to))\" of (1st account whose service type = iMessage)"
        }
        return System.appleScript(script).1
    }

    static func finder(_ f: FinderHelper, done: @escaping (String?) -> Void) {
        switch f {
        case .newTextFile:
            let (dir, err) = System.appleScript("tell application \"Finder\" to if (count of Finder windows) > 0 then return POSIX path of (target of front Finder window as alias)\nreturn POSIX path of (path to desktop)")
            if let err { return done(err) }
            let folder = System.selfTest ? supportFolder().path : (dir ?? "")
            let path = FileAction.uniquePath((folder as NSString).appendingPathComponent(L("untitled") + ".txt")) { FileManager.default.fileExists(atPath: $0) }
            if let e = write(path, "", append: false) { return done(e) }
            System.reveal(URL(fileURLWithPath: path)); done(nil)
        case .compressSelection:
            let files = selection()
            guard !files.isEmpty else { return done(L("Nothing is selected in Finder.")) }
            let dir = (files[0] as NSString).deletingLastPathComponent
            let zip = FileAction.uniquePath((dir as NSString).appendingPathComponent(files.count == 1 ? ((files[0] as NSString).lastPathComponent + ".zip") : L("Archive") + ".zip")) { FileManager.default.fileExists(atPath: $0) }
            System.run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent"] + files + [zip]) { status, out in
                done(status == 0 ? nil : out)
            }
        case .copyPaths:
            let files = selection()
            guard !files.isEmpty else { return done(L("Nothing is selected in Finder.")) }
            System.clipboardText = files.joined(separator: "\n"); done(nil)
        }
    }

    static func selection() -> [String] {
        if System.selfTest { return System.testFinderSelection }
        let (out, _) = System.appleScript("tell application \"Finder\" to set s to selection as alias list\nset r to \"\"\nrepeat with f in s\nset r to r & POSIX path of f & linefeed\nend repeat\nreturn r")
        return (out ?? "").split(separator: "\n").map(String.init)
    }

    static func image(_ i: ImageAction, _ ex: (String) -> String, done: @escaping (String?) -> Void) {
        let files = i.path.isEmpty ? selection() : [full(ex(i.path))]
        guard !files.isEmpty else { return done(L("Choose a picture, or select some in Finder.")) }
        var args: [[String]] = []
        for f in files {
            switch i.op {
            case .resize(let p): args.append(["-Z", String(p), f])
            case .rotate(let d): args.append(["-r", String(d), f])
            case .flipHorizontal: args.append(["-f", "horizontal", f])
            case .flipVertical: args.append(["-f", "vertical", f])
            case .convert(let fmt):
                let out = FileAction.uniquePath(((f as NSString).deletingPathExtension as NSString).appendingPathExtension(fmt.lowercased()) ?? f) { FileManager.default.fileExists(atPath: $0) }
                args.append(["-s", "format", fmt.lowercased() == "jpg" ? "jpeg" : fmt.lowercased(), f, "--out", out])
            }
        }
        if System.selfTest || files.contains(where: { !allowed($0) && System.selfTest }) { for a in args { System.record("sips " + a.joined(separator: " ")) }; return done(nil) }
        var left = args
        func next() {
            guard !left.isEmpty else { return done(nil) }
            let a = left.removeFirst()
            System.run("/usr/bin/sips", a) { status, out in status == 0 ? next() : done(out) }
        }
        next()
    }

    static func music(_ m: MusicLibrary, _ ex: (String) -> String) -> String? {
        let s: String
        switch m {
        case .rate(let stars): s = "tell application \"Music\" to set rating of current track to \(max(0, min(5, stars)) * 20)"
        case .love: s = "tell application \"Music\" to set favorited of current track to true"
        case .playPlaylist(let p): s = "tell application \"Music\" to play playlist \"\(q(ex(p)))\""
        case .shufflePlaylist(let p): s = "tell application \"Music\"\nset shuffle enabled to true\nplay playlist \"\(q(ex(p)))\"\nend tell"
        case .playTrack(let t): s = "tell application \"Music\" to play (first track of library playlist 1 whose name contains \"\(q(ex(t)))\")"
        }
        return System.appleScript(s).1
    }

    static func quickTime(_ c: QuickTimeCommand) -> String? {
        let s: String
        switch c {
        case .playPause: s = "tell application \"QuickTime Player\" to tell front document to if playing then pause else play"
        case .stepForward: s = "tell application \"QuickTime Player\" to step forward front document by 1"
        case .stepBackward: s = "tell application \"QuickTime Player\" to step backward front document by 1"
        case .volume(let v): s = "tell application \"QuickTime Player\" to set audio volume of front document to \(Double(max(0, min(100, v))) / 100)"
        }
        return System.appleScript(s).1
    }

    static func calendar(_ title: String, _ inMinutes: Int, _ length: Int) -> String? {
        guard !title.isEmpty else { return L("The event needs a title.") }
        let s = """
        set s to (current date) + \(inMinutes * 60)
        tell application "Calendar" to tell (first calendar whose writable is true)
        make new event with properties {summary:"\(q(title))", start date:s, end date:s + \(max(1, length) * 60)}
        end tell
        """
        return System.appleScript(s).1
    }

    static func desktopPicture(_ path: String) -> String? {
        let p = full(path)
        guard FileManager.default.fileExists(atPath: p) else { return String(format: L("“%@” doesn't exist."), (p as NSString).lastPathComponent) }
        if System.selfTest { System.record("desktop picture \((p as NSString).lastPathComponent)"); return nil }
        do {
            for screen in NSScreen.screens { try NSWorkspace.shared.setDesktopImageURL(URL(fileURLWithPath: p), for: screen, options: [:]) }
            return nil
        } catch { return error.localizedDescription }
    }
}

extension System {
    /// The front window's frame (top-left coordinates), for reading its text.
    static func frontWindowFrame() -> CGRect? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for w in list where (w[kCGWindowOwnerPID as String] as? Int32) == pid && (w[kCGWindowLayer as String] as? Int) == 0 {
            if let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b) { return r }
        }
        return nil
    }
}
