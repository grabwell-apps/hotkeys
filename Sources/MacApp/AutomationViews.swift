import AppKit
import Combine
import HotkeyCore
import SwiftUI

/// Settings ▸ Automation: failures, the recorder, the local server, OSC and clipboard rules (M11).
struct AutomationSettingsTab: View {
    @Bindable var model: AppModel
    let controller: AppController
    @State private var showSecret = false

    private func b<T>(_ kp: WritableKeyPath<MacroSettings, T>) -> Binding<T> {
        Binding(get: { model.doc.settings.macros[keyPath: kp] }, set: { v in model.change { $0.settings.macros[keyPath: kp] = v } })
    }
    private var s: MacroSettings { model.doc.settings.macros }

    var body: some View {
        ScrollView {
            Form {
                Section(L("When a step fails")) {
                    Picker(L("Then"), selection: b(\.failure)) { ForEach(FailureMode.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                    Toggle(L("Step through every macro (debugging)"), isOn: b(\.stepMode))
                        .help(L("Every running hotkey waits at each step until Step is pressed in the Macros window"))
                    Button(L("Show Running Macros and Variables…")) { controller.windows.showMacros() }
                }
                Section(L("Recorder")) {
                    Stepper(s.recorder.countdownS == 0 ? L("Starts at once") : String(format: L("Starts after %d s"), s.recorder.countdownS), value: b(\.recorder.countdownS), in: 0...10)
                    Toggle(L("Sounds when it starts and stops"), isOn: b(\.recorder.sounds))
                    Toggle(L("Record pointer moves"), isOn: b(\.recorder.recordMoves))
                    Toggle(L("Record scrolling"), isOn: b(\.recorder.recordScroll))
                    Toggle(L("Typing becomes one Type step"), isOn: b(\.recorder.collapseTyping))
                    Toggle(L("Clicks always at screen positions"), isOn: b(\.recorder.absoluteClicks))
                        .help(L("Off: clicks are kept relative to the front window, when it stays where it was"))
                    HStack {
                        Text(String(format: L("Quick recording: %d events"), s.quick.events.count)).foregroundStyle(.secondary)
                        Spacer()
                        Button(L("Clear")) { model.change { $0.settings.macros.quick.events = [] } }.disabled(s.quick.events.isEmpty)
                    }
                }
                Section {
                    Toggle(L("Local web server"), isOn: b(\.server.enabled))
                    HStack {
                        Text(L("Port"))
                        TextField("", value: b(\.server.port), format: .number.grouping(.never)).frame(width: 80)
                    }
                    HStack {
                        Text(L("Secret"))
                        if showSecret { TextField("", text: b(\.server.secret)) } else { SecureField("", text: b(\.server.secret)) }
                        Button(showSecret ? L("Hide") : L("Show")) { showSecret.toggle() }
                        Button(L("New")) { model.change { $0.settings.macros.server.secret = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(20).lowercased() } }
                    }
                    Toggle(L("Accept requests from other devices on the network"), isOn: b(\.server.allowNetwork))
                    if s.server.enabled, let p = controller.server.problem { Label(p, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                    if s.server.enabled, !s.server.secret.isEmpty {
                        Text(verbatim: "curl \"http://localhost:\(s.server.port)/run?name=Hotkey%20Name&key=…\"").font(.caption.monospaced()).textSelection(.enabled)
                    }
                    Toggle(L("Listen for OSC messages"), isOn: b(\.osc.enabled))
                    HStack {
                        Text(L("OSC port"))
                        TextField("", value: b(\.osc.port), format: .number.grouping(.never)).frame(width: 80)
                    }
                } header: {
                    Text(L("Other apps and devices"))
                } footer: {
                    Text(L("The server answers /run?name=…, /trigger?name=…, /set?name=…&value=…, /get?name=…, /status and /hook/… (When… ▸ A web request arrives). Every request needs the secret as ?key=… or an X-Key header. Scripts can also use grabwell-hotkeys://run, trigger, text and set."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    ForEach(Array(s.clipboardRules.enumerated()), id: \.element.id) { i, r in
                        ClipboardRuleRow(rule: r) { n in model.change { $0.settings.macros.clipboardRules[i] = n } } remove: {
                            model.change { $0.settings.macros.clipboardRules.remove(at: i) }
                        }
                    }
                    Button(L("Add Rule")) { model.change { $0.settings.macros.clipboardRules.append(ClipboardRule(name: L("Clean links"))) } }
                } header: {
                    Text(L("Clipboard rules"))
                } footer: {
                    Text(L("Change copied text as it's copied: remove tracking from links, trim spaces, and more."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section(L("Saved variables")) {
                    if model.doc.variables.isEmpty { Text(L("None yet. Set a Variable with “Keep it after the app quits” saves one.")).foregroundStyle(.secondary) }
                    ForEach(model.doc.variables.keys.sorted(), id: \.self) { k in
                        HStack {
                            Text(k).font(.callout.monospaced())
                            TextField("", text: Binding(get: { model.doc.variables[k] ?? "" }, set: { v in model.change { $0.variables[k] = v } }))
                            Button { model.change { $0.variables[k] = nil } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                        }
                    }
                }
            }
            .formStyle(.grouped)
        }
    }
}

struct ClipboardRuleRow: View {
    let rule: ClipboardRule
    let set: (ClipboardRule) -> Void
    let remove: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Toggle("", isOn: Binding(get: { rule.enabled }, set: { v in var r = rule; r.enabled = v; set(r) })).labelsHidden().toggleStyle(.checkbox)
                TextField(L("Name"), text: Binding(get: { rule.name }, set: { v in var r = rule; r.name = v; set(r) }))
                Button(action: remove) { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
            }
            HStack {
                Text(L("When the text")).font(.caption)
                TextMatchFields(match: rule.match) { m in var r = rule; r.match = m; set(r) }
            }
            HStack {
                Text(L("Changes")).font(.caption)
                Menu(rule.ops.isEmpty ? L("None") : rule.ops.map { L($0.label) }.joined(separator: ", ")) {
                    ForEach(TextFilterOp.simple, id: \.label) { op in
                        Toggle(L(op.label), isOn: Binding(get: { rule.ops.contains(op) }, set: { v in var r = rule; if v { r.ops.append(op) } else { r.ops.removeAll { $0 == op } }; set(r) }))
                    }
                }.fixedSize()
            }
            TextField(L("Only in apps (bundle IDs, comma-separated; empty = all)"), text: Binding(get: { rule.apps.joined(separator: ", ") }, set: { v in
                var r = rule; r.apps = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }; set(r)
            })).font(.caption)
        }
    }
}

/// Running macros (with Step and Stop) and every variable, live (H-A5.201, H-A5.206, H-A9.43).
struct MacrosView: View {
    @Bindable var model: AppModel
    let controller: AppController
    @State private var monitor = MacroMonitor.shared
    @State private var tick = 0
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            List {
                Section(L("Running")) {
                    if monitor.entries.isEmpty { Text(L("No hotkey is running.")).foregroundStyle(.secondary) }
                    ForEach(monitor.entries) { e in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(e.name).font(.headline)
                                Text(String(format: L("%d s"), Int(Date().timeIntervalSince(e.started)))).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                Spacer()
                                if e.waiting { Button(L("Step")) { monitor.step(e.id) } }
                                Button(L("Stop")) { monitor.stop(e.id) }
                            }
                            Text(e.current).font(.callout).foregroundStyle(e.waiting ? Color.orange : .secondary)
                            if e.steps.count > 1 {
                                DisclosureGroup(L("Steps so far")) {
                                    ForEach(Array(e.steps.enumerated().reversed()), id: \.offset) { _, s in Text(s).font(.caption) }
                                }
                            }
                        }
                    }
                }
                Section(L("Variables")) {
                    let _ = (monitor.variablesVersion, tick)
                    let vars = controller.runner.variables(nil).sorted { $0.key.lowercased() < $1.key.lowercased() }
                    ForEach(vars, id: \.key) { k, v in
                        HStack(alignment: .top) {
                            Text(k).font(.callout.monospaced()).frame(width: 150, alignment: .leading)
                            Text(v.count > 300 ? String(v.prefix(300)) + "…" : v).font(.callout).textSelection(.enabled).lineLimit(4)
                            Spacer()
                            if model.doc.variables[k] != nil { Image(systemName: "pin.fill").foregroundStyle(.secondary).help(L("Saved: kept after the app quits")) }
                        }
                    }
                }
            }
            Divider()
            HStack {
                Toggle(L("Step through every macro"), isOn: Binding(get: { model.doc.settings.macros.stepMode }, set: { v in model.change { $0.settings.macros.stepMode = v } }))
                Spacer()
                Button(L("Stop All")) { for e in monitor.entries { monitor.stop(e.id) } }.disabled(monitor.entries.isEmpty)
            }
            .padding(10)
        }
        .onReceive(timer) { _ in tick += 1 }
    }
}
