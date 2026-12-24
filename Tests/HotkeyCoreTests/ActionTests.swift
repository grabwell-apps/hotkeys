import XCTest
@testable import HotkeyCore

final class ActionTests: XCTestCase {
    func testTokens() {
        let v: [Tokens: String] = [.selection: "a b&c", .clipboard: "it's"]
        XCTAssertEqual(Tokens.expand("q={selection}", v, quoting: .url), "q=a%20b%26c")
        XCTAssertEqual(Tokens.expand("echo {clipboard}", v, quoting: .shell), "echo 'it'\\''s'")
        XCTAssertEqual(Tokens.expand("say {SELECTION} {selection}", v), "say a b&c a b&c")
        XCTAssertEqual(Tokens.used(in: "{query} and {Date}"), [.query, .date])
    }

    func testMacShortcutKeys() {
        // Not stored: macOS default.
        XCTAssertEqual(MacShortcuts.keys(32, stored: [:]).0, Combo(code: 126, [.control]))
        // Stored with the user's own keys (flags as macOS stores them: ⌃ = 262144, plus fn on arrows).
        let stored: [String: Any] = ["32": ["enabled": true, "value": ["parameters": [65535, 126, 8650752], "type": "standard"]],
                                     "79": ["enabled": false]]
        XCTAssertEqual(MacShortcuts.keys(32, stored: stored).0, Combo(code: 126, [.control]))
        XCTAssertNil(MacShortcuts.keys(79, stored: stored).0)
        XCTAssertNotNil(MacShortcuts.keys(79, stored: stored).1)
        // Off by default and not switched on.
        XCTAssertNil(MacShortcuts.keys(118, stored: [:]).0)
        XCTAssertEqual(MacShortcuts.keys(64, stored: ["64": ["enabled": 1, "value": ["parameters": [32, 49, 1048576]]]]).0, Combo(code: 49, [.command]))
    }

    func testCatalogSearch() {
        XCTAssertTrue(ActionCatalog.search("volume").contains { $0.name == "Volume up" })
        XCTAssertTrue(ActionCatalog.search("open app").contains { $0.name == "Open App" })
        XCTAssertTrue(ActionCatalog.search("undo").contains { $0.name == "Undo" })
        XCTAssertEqual(ActionCatalog.search("").count, ActionCatalog.all.count)
    }

    func testOldFilesGainNewFields() throws {
        // A file written before favourites, newer options and the new-style HUD payload existed.
        let old = """
        {"formatVersion":1,"settings":{"hotkeysEnabled":false},"groups":[{"id":"\(UUID())","name":"Global","isGlobal":true}],
         "items":[{"id":"\(UUID())","name":"Old","group":"\(UUID())","triggers":[],"actions":[{"id":"\(UUID())","action":{"delay":{"ms":5}}}]}]}
        """
        let d = try Store.decode(Data(old.utf8))
        XCTAssertFalse(d.settings.hotkeysEnabled, "stored value kept")
        XCTAssertEqual(d.settings.longPressMs, 500, "missing setting filled")
        XCTAssertEqual(d.items[0].actions[0].action, .delay(ms: 5))
        XCTAssertTrue(d.items[0].actions[0].enabled, "missing step field filled")
        XCTAssertTrue(d.favourites.isEmpty)
        XCTAssertEqual(d.groups[0].icon, "folder")
    }

    func testEveryActionRoundTrips() throws {
        for e in ActionCatalog.all {
            let data = try Store.encoder().encode(ActionStep(e.blank))
            XCTAssertEqual(try Store.decoder().decode(ActionStep.self, from: data).action, e.blank, e.name)
        }
    }
}

final class ExampleTests: XCTestCase {
    func testExamplesAreValidAndDistinct() {
        var seen = Set<String>()
        for e in Examples.all {
            XCTAssertTrue(seen.insert(e.name).inserted, "duplicate \(e.name)")
            XCTAssertFalse(e.actions.isEmpty, e.name)
            if let t = e.trigger, case .hotkey(let c) = t.kind { XCTAssertNil(Conflicts.validate(c), e.name) }
        }
        // The starter set doesn't clash with itself.
        var d = Document.fresh()
        for e in Examples.starters {
            if let t = e.trigger { XCTAssertTrue(Conflicts.own(t, in: d, excluding: nil).isEmpty, e.name) }
            d.items.append(e.item(group: d.groups[0].id, enabled: true))
        }
        XCTAssertFalse(Examples.starters.isEmpty)
    }
}
