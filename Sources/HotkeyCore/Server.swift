import Foundation

/// A request to the local server, read from the bytes received (M11: H-A4.86, H-A11.56).
public struct ServerRequest: Equatable, Sendable {
    public var method: String
    public var path: String
    public var query: [String: String]
    public var headers: [String: String]
    public var body: String

    public init(method: String, path: String, query: [String: String] = [:], headers: [String: String] = [:], body: String = "") {
        self.method = method; self.path = path; self.query = query; self.headers = headers; self.body = body
    }

    /// nil while the request is incomplete (headers not ended, or fewer body bytes than Content-Length).
    public static func parse(_ data: Data) -> ServerRequest? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[..<end.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return nil }
        let first = lines.removeFirst().split(separator: " ")
        guard first.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for l in lines {
            guard let c = l.firstIndex(of: ":") else { continue }
            headers[l[..<c].trimmingCharacters(in: .whitespaces).lowercased()] = l[l.index(after: c)...].trimmingCharacters(in: .whitespaces)
        }
        let bodyData = data[end.upperBound...]
        let length = Int(headers["content-length"] ?? "") ?? 0
        guard bodyData.count >= length else { return nil }
        let target = String(first[1])
        let comps = URLComponents(string: target)
        var query: [String: String] = [:]
        for q in comps?.queryItems ?? [] { query[q.name] = q.value ?? "" }
        var body = String(decoding: bodyData.prefix(length), as: UTF8.self)
        // A form post fills the query too.
        if headers["content-type"]?.hasPrefix("application/x-www-form-urlencoded") == true {
            for q in URLComponents(string: "?" + body)?.queryItems ?? [] { query[q.name] = q.value ?? "" }
            body = body.removingPercentEncoding ?? body
        }
        return ServerRequest(method: String(first[0]).uppercased(), path: comps?.percentEncodedPath.removingPercentEncoding ?? target, query: query, headers: headers, body: body)
    }

    /// What the request asks for.
    public enum Route: Equatable, Sendable {
        case status
        case run(String, value: String?)
        case trigger(String, value: String?)
        case set(String, value: String)
        case get(String)
        case hook(String)
        case notFound
    }

    public var route: Route {
        let p = path.split(separator: "/").map(String.init)
        guard let first = p.first?.lowercased() else { return .status }
        let name = query["name"] ?? ""
        switch first {
        case "status": return .status
        case "run": return name.isEmpty ? .notFound : .run(name, value: query["value"])
        case "trigger": return name.isEmpty ? .notFound : .trigger(name, value: query["value"] ?? (body.isEmpty ? nil : body))
        case "set": return name.isEmpty ? .notFound : .set(name, value: query["value"] ?? body)
        case "get": return name.isEmpty ? .notFound : .get(name)
        case "hook": return .hook(p.dropFirst().joined(separator: "/"))
        default: return .notFound
        }
    }

    /// The secret, as ?key=… or an X-Key header. An empty secret refuses everything.
    public func allowed(secret: String) -> Bool {
        guard !secret.isEmpty else { return false }
        return query["key"] == secret || headers["x-key"] == secret
    }

    public static func response(_ status: Int, _ body: String, type: String = "text/plain; charset=utf-8") -> Data {
        let reason = [200: "OK", 202: "Accepted", 400: "Bad Request", 403: "Forbidden", 404: "Not Found"][status] ?? "OK"
        let b = Data(body.utf8)
        return Data("HTTP/1.1 \(status) \(reason)\r\nContent-Type: \(type)\r\nContent-Length: \(b.count)\r\nConnection: close\r\n\r\n".utf8) + b
    }
}

/// An OSC message: an address and its values as text (M11: H-A4.85).
public struct OSCMessage: Equatable, Sendable {
    public var address: String
    public var values: [String]
    public init(_ address: String, _ values: [String] = []) { self.address = address; self.values = values }

    /// Reads one message (bundles: their first message). Integers, floats, strings and true/false; others skipped.
    public static func parse(_ d: Data) -> OSCMessage? {
        let b = [UInt8](d)
        var i = 0
        func string() -> String? {
            guard let z = b[i...].firstIndex(of: 0) else { return nil }
            let s = String(decoding: b[i..<z], as: UTF8.self)
            i = (z + 4) & ~3
            return s
        }
        func int32() -> Int32? {
            guard i + 4 <= b.count else { return nil }
            let v = Int32(bitPattern: UInt32(b[i]) << 24 | UInt32(b[i + 1]) << 16 | UInt32(b[i + 2]) << 8 | UInt32(b[i + 3]))
            i += 4
            return v
        }
        guard !b.isEmpty else { return nil }
        if b.starts(with: Array("#bundle".utf8) + [0]) {
            i = 16
            guard let size = int32(), size > 0, i + Int(size) <= b.count else { return nil }
            return parse(Data(b[i..<(i + Int(size))]))
        }
        guard b[0] == UInt8(ascii: "/"), let address = string() else { return nil }
        guard i < b.count, let tags = string(), tags.hasPrefix(",") else { return OSCMessage(address) }
        var values: [String] = []
        for t in tags.dropFirst() {
            switch t {
            case "i": guard let v = int32() else { return OSCMessage(address, values) }; values.append(String(v))
            case "f": guard let v = int32() else { return OSCMessage(address, values) }; values.append(Calc.format(Double(Float(bitPattern: UInt32(bitPattern: v)))))
            case "s", "S": guard let s = string() else { return OSCMessage(address, values) }; values.append(s)
            case "T": values.append("true")
            case "F": values.append("false")
            case "b": guard let n = int32() else { return OSCMessage(address, values) }; i = (i + Int(n) + 3) & ~3
            case "h", "t", "d": i += 8
            default: break
            }
        }
        return OSCMessage(address, values)
    }

    /// Builds a message, for tests and for sending.
    public func encoded() -> Data {
        func pad(_ s: String) -> [UInt8] { var a = Array(s.utf8) + [0]; while a.count % 4 != 0 { a.append(0) }; return a }
        var out = pad(address) + pad("," + String(repeating: "s", count: values.count))
        for v in values { out += pad(v) }
        return Data(out)
    }
}
