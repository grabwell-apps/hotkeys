import XCTest
import CoreGraphics
@testable import HotkeyCore

/// M14: hint labels, hint sessions (kinds of click, Space, Return, Backspace), scroll mode and search ranking.
final class KeyClickTests: XCTestCase {
    func targets(_ n: Int) -> [ClickTarget] {
        (0..<n).map { ClickTarget(id: $0, role: .button, title: "B\($0)", frame: CGRect(x: $0 * 10, y: 0, width: 8, height: 8)) }
    }

    func testLabelsArePrefixFree() {
        XCTAssertEqual(HintLabels.make(3, chars: "asdf"), ["a", "s", "d"])
        for n in [5, 26, 27, 100, 676] {
            let ls = HintLabels.make(n, chars: "asdfghjklqwertyuiopzxcvbnm")
            XCTAssertEqual(ls.count, n)
            XCTAssertEqual(Set(ls).count, n)
            for a in ls { for b in ls where a != b { XCTAssertFalse(b.hasPrefix(a), "\(a) starts \(b)") } }
        }
        XCTAssertEqual(HintLabels.make(1000, chars: "ab").count, 4, "two letters give at most four pairs")
        XCTAssertEqual(HintLabels.make(3, chars: "a"), [], "one letter can't label")
        // 27 with 26 letters: 25 singles and one prefix for the pairs.
        let l27 = HintLabels.make(27, chars: "abcdefghijklmnopqrstuvwxyz")
        XCTAssertEqual(l27.filter { $0.count == 1 }.count, 25)
    }

    func testHintSession() {
        var s = HintSession(targets: targets(30), chars: "abcdefghijklmnopqrstuvwxyz")
        let pairLabel = s.labels.last!
        XCTAssertEqual(pairLabel.count, 2)
        XCTAssertEqual(s.key(.char(pairLabel.first!)), .pending)
        XCTAssertTrue(s.visible.allSatisfy { $0.label.hasPrefix(String(pairLabel.first!)) })
        XCTAssertEqual(s.key(.char("?")), .nothing)
        XCTAssertEqual(s.key(.char(pairLabel.last!), mods: Mods.bits(.shift, .either)), .chose(s.targets[29], .right))
        var t = HintSession(targets: targets(3), chars: "asdf")
        XCTAssertEqual(t.key(.char("S"), mods: Mods.bits(.command, .either)), .chose(t.targets[1], .double))
        t = HintSession(targets: targets(3), chars: "asdf")
        XCTAssertEqual(t.key(.char("d"), mods: Mods.bits(.option, .either)), .chose(t.targets[2], .move))
        t = HintSession(targets: targets(3), chars: "asdf")
        XCTAssertEqual(t.key(.backspace), .cancel, "Backspace with nothing typed leaves")
        // Space turns the drawing order; Return takes the first match, or the default button.
        var u = HintSession(targets: targets(3), chars: "asdf")
        _ = u.key(.space)
        XCTAssertEqual(u.visible.map(\.label), ["s", "d", "a"])
        XCTAssertEqual(u.key(.enter), .chose(u.targets[0], .left))
        var tg = targets(3); tg[2].isDefault = true
        var v = HintSession(targets: tg, chars: "asdf")
        XCTAssertEqual(v.key(.enter), .chose(tg[2], .left))
        XCTAssertEqual(v.key(.escape), .cancel)
    }

    func testScrollSession() {
        let big = CGRect(x: 0, y: 0, width: 800, height: 600), small = CGRect(x: 820, y: 0, width: 200, height: 300)
        var s = ScrollSession(areas: [small, big])
        XCTAssertEqual(s.current, big, "the biggest area first")
        XCTAssertEqual(s.key(.char("j")), .scroll(dx: 0, dy: 60, at: CGPoint(x: 400, y: 300)))
        XCTAssertEqual(s.key(.char("u")), .scroll(dx: 0, dy: -300, at: CGPoint(x: 400, y: 300)))
        XCTAssertEqual(s.key(.char("g"), shift: true), .scroll(dx: 0, dy: 100_000, at: CGPoint(x: 400, y: 300)))
        XCTAssertEqual(s.key(.char("\t")), .area(small))
        XCTAssertEqual(s.key(.char("\t"), shift: true), .area(big))
        s.reverse = true
        XCTAssertEqual(s.key(.char("l")), .scroll(dx: -60, dy: 0, at: CGPoint(x: 400, y: 300)))
        s.keys.down = "n"
        XCTAssertEqual(s.key(.char("n")), .scroll(dx: 0, dy: -60, at: CGPoint(x: 400, y: 300)))
        XCTAssertEqual(s.key(.escape), .exit)
        var none = ScrollSession(areas: [])
        XCTAssertEqual(none.key(.char("j")), .nothing)
    }

    func testSearch() {
        let ts = [
            ClickTarget(id: 1, role: .button, title: "Save As…", frame: .zero),
            ClickTarget(id: 2, role: .link, title: "Saved items", frame: .zero),
            ClickTarget(id: 3, role: .button, title: "Done", frame: .zero),
            ClickTarget(id: 4, role: .menu, title: "Export", frame: .zero, place: .menus, path: "File ▸ Export"),
            ClickTarget(id: 5, role: .button, title: "Preferences", frame: .zero),
        ]
        XCTAssertEqual(ClickSearch.rank("save", ts).map(\.id), [1, 2])
        XCTAssertEqual(ClickSearch.rank("l: save", ts).map(\.id), [2], "a role filter")
        XCTAssertEqual(ClickSearch.rank("ok", ts).map(\.id), [3], "synonyms")
        XCTAssertEqual(ClickSearch.rank("file", ts).map(\.id), [4], "menus by their path")
        XCTAssertEqual(ClickSearch.rank("svas", ts).first?.id, 1, "letters in order")
        var k = KeyClickSettings(); k.synonyms = "prefs: preferences"
        XCTAssertEqual(ClickSearch.rank("prefs", ts, synonyms: k.synonymMap).map(\.id), [5])
        XCTAssertEqual(ClickKind.from([]), .left)
        XCTAssertEqual(ClickRole.of("AXLink"), .link)
        XCTAssertNil(ClickRole.of("AXWindow"))
    }
}
