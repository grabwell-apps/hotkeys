import Foundation
import HotkeyCore
import Network

/// The local web server and OSC listener (M11: H-A4.85, H-A4.86, H-A11.56). Off until switched on in Settings ▸ Automation,
/// with a secret; only this Mac unless "other devices" is allowed. The self-test calls `respond` directly.
final class LocalServer {
    private weak var controller: AppController?
    private var listener: NWListener?
    private var osc: NWListener?
    private(set) var problem: String?
    private var running: (ServerSettings, OSCSettings)?

    init(controller: AppController) { self.controller = controller }

    func reload() {
        guard let c = controller else { return }
        let s = c.model.doc.settings.macros
        if let r = running, r.0 == s.server, r.1 == s.osc { return }
        stop()
        running = (s.server, s.osc)
        problem = nil
        guard !System.selfTest else { return }
        if s.server.enabled {
            if s.server.secret.isEmpty { problem = L("Set a secret first: requests without it are refused.") }
            listener = start(port: s.server.port, udp: false, local: !s.server.allowNetwork)
        }
        if s.osc.enabled { osc = start(port: s.osc.port, udp: true, local: !s.server.allowNetwork) }
    }

    func stop() {
        listener?.cancel(); listener = nil
        osc?.cancel(); osc = nil
        running = nil
    }

    private func start(port: Int, udp: Bool, local: Bool) -> NWListener? {
        let params: NWParameters = udp ? .udp : .tcp
        if local { params.requiredInterfaceType = .loopback }
        params.allowLocalEndpointReuse = true
        guard let p = NWEndpoint.Port(rawValue: UInt16(clamping: port)), let l = try? NWListener(using: params, on: p) else {
            problem = String(format: L("Port %d can't be used."), port)
            controller?.model.add(.failed, problem!)
            return nil
        }
        l.newConnectionHandler = { [weak self] conn in
            conn.start(queue: .main)
            if udp { self?.receiveOSC(conn) } else { self?.receiveHTTP(conn, Data()) }
        }
        l.stateUpdateHandler = { [weak self] state in
            if case .failed(let e) = state {
                DispatchQueue.main.async {
                    self?.problem = e.localizedDescription
                    self?.controller?.model.add(.failed, String(format: L("The local server stopped: %@"), e.localizedDescription))
                }
            }
        }
        l.start(queue: .main)
        return l
    }

    private func receiveHTTP(_ conn: NWConnection, _ buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, err in
            guard let self else { return }
            var buf = buffer
            if let data { buf.append(data) }
            if let req = ServerRequest.parse(buf) {
                let (status, body) = self.respond(req)
                conn.send(content: ServerRequest.response(status, body), completion: .contentProcessed { _ in conn.cancel() })
            } else if done || err != nil || buf.count > 1_000_000 {
                conn.send(content: ServerRequest.response(400, "Bad request"), completion: .contentProcessed { _ in conn.cancel() })
            } else {
                self.receiveHTTP(conn, buf)
            }
        }
    }

    private func receiveOSC(_ conn: NWConnection) {
        conn.receiveMessage { [weak self] data, _, _, err in
            if let data, let m = OSCMessage.parse(data) { self?.handleOSC(m) }
            if err == nil { self?.receiveOSC(conn) }
        }
    }

    func handleOSC(_ m: OSCMessage) {
        var v: [String: String] = ["OSCAddress": m.address, "TriggerValue": m.values.first ?? ""]
        for (i, x) in m.values.enumerated() { v["OSC\(i + 1)"] = x }
        controller?.fireWhen(WhenEvent(.oscMessage, text: m.address, values: v))
    }

    /// The answer to one request.
    func respond(_ req: ServerRequest) -> (Int, String) {
        guard let c = controller else { return (404, "") }
        guard req.allowed(secret: c.model.doc.settings.macros.server.secret) else { return (403, L("Wrong or missing key.")) }
        switch req.route {
        case .status:
            let n = c.runner.macros.runs.count
            return (200, "{\"hotkeysEnabled\":\(c.model.doc.settings.hotkeysEnabled),\"running\":\(n)}")
        case .run(let name, let value):
            guard let it = URLCommand.item(named: name, in: c.model.doc) else { return (404, String(format: L("No hotkey is called “%@”."), name)) }
            c.runner.run(it, value: value, vars: value.map { ["TriggerValue": $0] } ?? [:])
            return (202, "OK")
        case .trigger(let name, let value):
            c.fireWhen(WhenEvent(.namedTrigger, text: name, values: ["TriggerValue": value ?? ""]))
            return (202, "OK")
        case .set(let name, let value):
            guard MacroText.isName(name) else { return (400, L("Use letters, digits and _ in variable names.")) }
            c.runner.setVariable(name, value, keep: false, run: nil)
            return (200, "OK")
        case .get(let name):
            guard let v = c.runner.lookup(name, nil) else { return (404, "") }
            return (200, v)
        case .hook(let path):
            var v: [String: String] = ["WebhookPath": path, "WebhookBody": req.body, "WebhookMethod": req.method, "TriggerValue": req.body]
            for (k, x) in req.query where k != "key" { v["Query_" + k] = x }
            c.fireWhen(WhenEvent(.webhook, text: path, values: v))
            return (202, "OK")
        case .notFound:
            return (404, L("Not found. Try /status, /run, /trigger, /set, /get or /hook/…"))
        }
    }
}
