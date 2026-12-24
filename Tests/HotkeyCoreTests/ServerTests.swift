import XCTest
@testable import HotkeyCore

final class ServerTests: XCTestCase {
    func testParseRequest() {
        let raw = "POST /hook/deploy?x=1&key=k HTTP/1.1\r\nHost: localhost\r\nX-Key: k\r\nContent-Length: 4\r\n\r\ndone"
        let r = ServerRequest.parse(Data(raw.utf8))
        XCTAssertEqual(r?.method, "POST")
        XCTAssertEqual(r?.path, "/hook/deploy")
        XCTAssertEqual(r?.query["x"], "1")
        XCTAssertEqual(r?.headers["x-key"], "k")
        XCTAssertEqual(r?.body, "done")
        XCTAssertEqual(r?.route, .hook("deploy"))
        XCTAssertTrue(r?.allowed(secret: "k") == true)
        XCTAssertFalse(r?.allowed(secret: "other") == true)
        XCTAssertFalse(ServerRequest(method: "GET", path: "/").allowed(secret: ""), "an empty secret refuses everything")
    }

    func testIncompleteRequestWaits() {
        XCTAssertNil(ServerRequest.parse(Data("GET /status HTTP/1.1\r\nHost: x\r\n".utf8)))
        XCTAssertNil(ServerRequest.parse(Data("POST /set HTTP/1.1\r\nContent-Length: 10\r\n\r\nabc".utf8)))
    }

    func testFormBodyAndRoutes() {
        let raw = "POST /set HTTP/1.1\r\nContent-Type: application/x-www-form-urlencoded\r\nContent-Length: 20\r\n\r\nname=Mood&value=good"
        XCTAssertEqual(ServerRequest.parse(Data(raw.utf8))?.route, .set("Mood", value: "good"))
        XCTAssertEqual(ServerRequest(method: "GET", path: "/run", query: ["name": "A b", "value": "v"]).route, .run("A b", value: "v"))
        XCTAssertEqual(ServerRequest(method: "GET", path: "/run").route, .notFound)
        XCTAssertEqual(ServerRequest(method: "GET", path: "/get", query: ["name": "X"]).route, .get("X"))
        XCTAssertEqual(ServerRequest(method: "GET", path: "/").route, .status)
        XCTAssertEqual(ServerRequest(method: "GET", path: "/what").route, .notFound)
        let resp = String(decoding: ServerRequest.response(200, "ok"), as: UTF8.self)
        XCTAssertTrue(resp.hasPrefix("HTTP/1.1 200 OK\r\n") && resp.contains("Content-Length: 2") && resp.hasSuffix("\r\n\r\nok"))
    }

    func testOSC() {
        let m = OSCMessage("/cue/1", ["go", "now"])
        XCTAssertEqual(OSCMessage.parse(m.encoded()), m)
        // An int and a float, built by hand: /x ,if 7 1.5
        var d = Data("/x\0\0,if\0".utf8)
        d += Data([0, 0, 0, 7])
        d += withUnsafeBytes(of: Float(1.5).bitPattern.bigEndian) { Data($0) }
        XCTAssertEqual(OSCMessage.parse(d), OSCMessage("/x", ["7", "1.5"]))
        // A bundle holding one message.
        let inner = m.encoded()
        var b = Data("#bundle\0".utf8) + Data(repeating: 0, count: 8)
        b += withUnsafeBytes(of: UInt32(inner.count).bigEndian) { Data($0) } + inner
        XCTAssertEqual(OSCMessage.parse(b), m)
        XCTAssertNil(OSCMessage.parse(Data("nope".utf8)))
    }

    func testURLCommandVerbs() {
        XCTAssertEqual(URLCommand(URL(string: "grabwell-hotkeys://trigger?name=go&value=1")!)?.value, "1")
        XCTAssertEqual(URLCommand(URL(string: "grabwell-hotkeys://text?text=hello%20there")!)?.key, "hello there")
        XCTAssertEqual(URLCommand(URL(string: "grabwell-hotkeys://set?name=A&value=b")!)?.verb, .set)
        XCTAssertNil(URLCommand(URL(string: "grabwell-hotkeys://text?name=x")!), "text needs text=")
        XCTAssertEqual(URLCommand(URL(string: "grabwell-hotkeys://run?name=x")!)?.value, nil)
    }
}
