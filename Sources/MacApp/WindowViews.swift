import AppKit
import HotkeyCore
import SwiftUI
import UniformTypeIdentifiers

/// Which catalogue entry a window command belongs to (for the action picker's title and icon).
enum WindowTitles {
    static func catalogName(_ c: WindowCommand) -> String {
        switch c {
        case .place: return "Move and Resize a Window"
        case .display: return "Window to Another Display"
        case .restore: return "Window Back to Its Size Before"
        case .state: return "Minimise, Zoom, Close or Hide"
        case .exact: return "Exact Place and Size"
        case .grow: return "Window Larger or Smaller"
        case .nudge: return "Nudge a Window"
        case .moveWithPointer, .resizeWithPointer: return "Move or Resize with the Pointer"
        case .saveLayout, .restoreLayout: return "Save or Restore a Window Layout"
        case .saveFrame, .restoreFrame: return "Remember or Restore a Window's Place"
        case .tile: return "Arrange Windows Side by Side"
        case .native: return "macOS Tiling Command"
        case .focus: return "Go to Another Window"
        case .remember, .returnTo: return "Remember a Window and Go Back to It"
        case .toSpace: return "Window to Another Desktop"
        case .focusFollowsMouse: return "Focus Follows the Pointer"
        case .stageManager: return "Stage Manager On/Off"
        case .keepOnTop: return "Keep a Window on Top"
        case .snapArea: return "Window to a Snap Area"
        }
    }
}

/// Fields for a window action (H-A5.71–H-A5.93).
struct WindowCommandFields: View {
    let model: AppModel
    let command: WindowCommand
    let target: WindowTarget
    let set: (WindowCommand, WindowTarget) -> Void

    private func c(_ n: WindowCommand) { set(n, target) }

    var body: some View {
        switch command {
        case .place(let p):
            PlacementPicker(selection: p) { c(.place($0)) }
            if !p.cycle.dropFirst().isEmpty, model.doc.settings.windows.cycleSizes {
                Hint(String(format: L("Pressed again: %@."), p.cycle.dropFirst().map { L($0.label).lowercased() }.joined(separator: L(", then "))))
            }
        case .display(let d, let f):
            Picker(L("To"), selection: Binding(get: { d }, set: { c(.display($0, f)) })) { ForEach(DisplayMove.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
            Picker(L("There"), selection: Binding(get: { f }, set: { c(.display(d, $0)) })) { ForEach(DisplayFit.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
        case .restore:
            Hint(L("Puts the window back to where it was before the last hotkey moved it (up to 10 steps)."))
        case .state(let st):
            Picker(L("Do"), selection: Binding(get: { st }, set: { c(.state($0)) })) { ForEach(WindowStateChange.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
        case .exact(let e):
            ExactFrameFields(frame: e) { c(.exact($0)) }
        case .grow(let g):
            Picker("", selection: Binding(get: { g }, set: { c(.grow($0)) })) { Text(L("Larger")).tag(true); Text(L("Smaller")).tag(false) }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
            Hint(String(format: L("By %d points on each side (Settings ▸ Windows)."), Int(model.doc.settings.windows.step)))
        case .nudge(let d):
            Picker("", selection: Binding(get: { d }, set: { c(.nudge($0)) })) { ForEach(Direction.allCases, id: \.self) { Text($0.glyph).tag($0) } }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
        case .moveWithPointer(let sw), .resizeWithPointer(let sw):
            let moving: Bool = { if case .moveWithPointer = command { return true }; return false }()
            Picker("", selection: Binding(get: { moving }, set: { m in c(m ? .moveWithPointer(sw) : .resizeWithPointer(sw)) })) {
                Text(L("Move")).tag(true); Text(L("Resize")).tag(false)
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
            Picker("", selection: Binding(get: { sw }, set: { v in c(moving ? .moveWithPointer(v) : .resizeWithPointer(v)) })) {
                ForEach(Switch.allCases, id: \.self) { Text(L($0.label)).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
            Hint(L("While on, moving the pointer moves or resizes the window; a click stops it. Holding modifiers instead: Settings ▸ Windows."))
        case .saveLayout(let name):
            Picker("", selection: Binding(get: { true }, set: { save in if !save, let l = model.doc.windowLayouts.first { c(.restoreLayout(l.id)) } })) {
                Text(L("Save")).tag(true); Text(L("Restore")).tag(false)
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
            TextField(L("Layout name"), text: Binding(get: { name }, set: { c(.saveLayout($0)) }))
            Hint(L("Saves where every window on screen is. Saving again under the same name replaces it."))
        case .restoreLayout(let id):
            Picker("", selection: Binding(get: { false }, set: { save in if save { c(.saveLayout(model.doc.windowLayouts.first { $0.id == id }?.name ?? L("Layout"))) } })) {
                Text(L("Save")).tag(true); Text(L("Restore")).tag(false)
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
            Picker(L("Layout"), selection: Binding(get: { id }, set: { c(.restoreLayout($0)) })) {
                ForEach(model.doc.windowLayouts) { Text($0.name).tag($0.id) }
                if !model.doc.windowLayouts.contains(where: { $0.id == id }) { Text(L("Choose…")).tag(id) }
            }
            if model.doc.windowLayouts.isEmpty { Hint(L("No layouts yet: save one first with a Save action or in Settings ▸ Windows.")) }
        case .saveFrame(let n), .restoreFrame(let n):
            let saving: Bool = { if case .saveFrame = command { return true }; return false }()
            Picker("", selection: Binding(get: { saving }, set: { v in c(v ? .saveFrame(n) : .restoreFrame(n)) })) { Text(L("Remember")).tag(true); Text(L("Put back")).tag(false) }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
            Stepper(String(format: L("Slot %d"), n), value: Binding(get: { n }, set: { v in c(saving ? .saveFrame(v) : .restoreFrame(v)) }), in: 1...9)
        case .tile:
            Hint(L("The front app's windows share its screen: side by side up to three, then in a grid."))
        case .native(let t):
            Picker(L("Command"), selection: Binding(get: { t }, set: { c(.native($0)) })) { ForEach(NativeTile.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
            Hint(L("Chooses the command from the app's Window menu (macOS 15 and later)."))
        case .focus(let f):
            FocusMovePicker(move: f) { c(.focus($0)) }
        case .remember(let n), .returnTo(let n):
            let marking: Bool = { if case .remember = command { return true }; return false }()
            Picker("", selection: Binding(get: { marking }, set: { v in c(v ? .remember(n) : .returnTo(n)) })) { Text(L("Remember")).tag(true); Text(L("Go back to it")).tag(false) }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
            Stepper(String(format: L("Slot %d"), n), value: Binding(get: { n }, set: { v in c(marking ? .remember(v) : .returnTo(v)) }), in: 1...9)
        case .toSpace(let sp):
            Picker(L("To"), selection: Binding(get: { sp }, set: { c(.toSpace($0)) })) {
                Text(L("The desktop to the left")).tag(Space.left)
                Text(L("The desktop to the right")).tag(Space.right)
                ForEach(1...9, id: \.self) { n in Text(String(format: L("Desktop %d"), n)).tag(Space.number(n)) }
            }
            Hint(L("Uses the Mission Control shortcuts (⌃← ⌃→, ⌃1…): turn on “Switch to Desktop N” in Keyboard Shortcuts for numbers."))
        case .keepOnTop(let sw):
            Picker("", selection: Binding(get: { sw }, set: { c(.keepOnTop($0)) })) { ForEach(Switch.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
            Hint(L("A live copy of the window floats above the others (Screen Recording permission). Double-click the copy to go to the window; right-click to unpin."))
        case .snapArea(let id):
            Picker(L("Area"), selection: Binding(get: { id }, set: { c(.snapArea($0)) })) {
                ForEach(model.doc.settings.windows.snapAreas) { Text($0.name).tag($0.id) }
                if !model.doc.settings.windows.snapAreas.contains(where: { $0.id == id }) { Text(L("Choose…")).tag(id) }
            }
            if model.doc.settings.windows.snapAreas.isEmpty { Hint(L("Draw snap areas in Settings ▸ Windows first.")) }
        case .focusFollowsMouse(let sw), .stageManager(let sw):
            let ffm: Bool = { if case .focusFollowsMouse = command { return true }; return false }()
            Picker("", selection: Binding(get: { sw }, set: { v in c(ffm ? .focusFollowsMouse(v) : .stageManager(v)) })) { ForEach(Switch.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
        }
        if command.needsWindow { WindowTargetPicker(target: target) { set(command, $0) } }
    }
}

struct PlacementPicker: View {
    let selection: HotkeyCore.WindowPlacement
    let set: (HotkeyCore.WindowPlacement) -> Void
    var body: some View {
        Picker(L("Place"), selection: Binding(get: { selection }, set: set)) {
            ForEach(["Whole screen", "Halves", "Thirds", "Quarters", "Fourths", "Sixths"], id: \.self) { g in
                Section(L(g)) { ForEach(HotkeyCore.WindowPlacement.allCases.filter { $0.group == g }, id: \.self) { Text(L($0.label)).tag($0) } }
            }
        }
        HStack { SnapTile(placement: selection); Spacer() }
    }
}

struct FocusMovePicker: View {
    let move: FocusMove
    let set: (FocusMove) -> Void
    private var all: [FocusMove] { [.nextOfApp, .previousOfApp, .nextVisible, .previousVisible, .previousWindow] + Direction.allCases.map { .direction($0) } }
    var body: some View {
        Picker(L("Go to"), selection: Binding(get: { move }, set: set)) { ForEach(all, id: \.self) { Text(L($0.label)).tag($0) } }
    }
}

struct WindowTargetPicker: View {
    let target: WindowTarget
    let set: (WindowTarget) -> Void
    private enum Kind: Hashable { case front, under, titled, index }
    var body: some View {
        let kind: Kind = { switch target { case .front: return .front; case .underPointer: return .under; case .titled: return .titled; case .index: return .index } }()
        Picker(L("Window"), selection: Binding(get: { kind }, set: { k in
            switch k {
            case .front: set(.front)
            case .under: set(.underPointer)
            case .titled: set(.titled(TextMatch(.contains, ""), app: nil))
            case .index: set(.index(2))
            }
        })) {
            Text(L("The front window")).tag(Kind.front)
            Text(L("The window under the pointer")).tag(Kind.under)
            Text(L("A window by its title")).tag(Kind.titled)
            Text(L("The front app's window number…")).tag(Kind.index)
        }
        switch target {
        case .titled(let m, let app):
            TextMatchFields(match: m) { set(.titled($0, app: app)) }
            OptionalAppField(label: L("Of"), none: L("Any app"), app: app) { set(.titled(m, app: $0)) }
        case .index(let n):
            Stepper(String(format: L("Window %d (1 = the front one)"), n), value: Binding(get: { n }, set: { set(.index($0)) }), in: 1...20)
        default: EmptyView()
        }
    }
}

struct ExactFrameFields: View {
    let frame: ExactFrame
    let set: (ExactFrame) -> Void
    private func b<T>(_ k: WritableKeyPath<ExactFrame, T>) -> Binding<T> { Binding(get: { frame[keyPath: k] }, set: { v in var f = frame; f[keyPath: k] = v; set(f) }) }
    private func opt(_ k: WritableKeyPath<ExactFrame, Double?>) -> Binding<String> {
        Binding(get: { frame[keyPath: k].map { String(Int($0)) } ?? "" }, set: { v in var f = frame; f[keyPath: k] = Double(v); set(f) })
    }
    var body: some View {
        Picker(L("Place at"), selection: b(\.anchor)) { ForEach(ExactFrame.Anchor.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
        HStack {
            TextField(L("Width"), text: opt(\.width), prompt: Text(L("same")))
            Text("×")
            TextField(L("Height"), text: opt(\.height), prompt: Text(L("same")))
            Picker("", selection: b(\.sizeUnit)) { ForEach(ExactFrame.Unit.allCases, id: \.self) { Text(L($0.label)).tag($0) } }.labelsHidden().fixedSize()
        }
        Toggle(L("A blank width or height fills the rest of the screen"), isOn: b(\.fillRest))
        Picker(L("Measured on"), selection: b(\.screen)) { ForEach(ScreenChoice.allCases, id: \.self) { Text(L($0.label)).tag($0) } }
        HStack {
            Text(L("Offset"))
            TextField("x", value: b(\.offsetX), format: .number)
            TextField("y", value: b(\.offsetY), format: .number)
            Picker("", selection: b(\.offsetUnit)) { ForEach(ExactFrame.Unit.allCases, id: \.self) { Text(L($0.label)).tag($0) } }.labelsHidden().fixedSize()
        }
    }
}

// MARK: - Settings ▸ Windows

struct WindowsSettingsTab: View {
    @Bindable var model: AppModel
    let controller: AppController
    private var w: WindowSettings { model.doc.settings.windows }
    private func bind<T>(_ k: WritableKeyPath<WindowSettings, T>) -> Binding<T> {
        Binding(get: { model.doc.settings.windows[keyPath: k] }, set: { v in model.change { $0.settings.windows[keyPath: k] = v } })
    }

    var body: some View {
        Form {
            Section(L("Moving and resizing")) {
                Stepper(String(format: L("Gap between windows: %d pt"), Int(w.gap)), value: bind(\.gap), in: 0...60, step: 2)
                Stepper(String(format: L("Gap at the screen edges: %d pt"), Int(w.screenGap)), value: bind(\.screenGap), in: 0...60, step: 2)
                Toggle(L("Pressing the same command again steps through sizes (½ → ⅔ → ⅓)"), isOn: bind(\.cycleSizes))
                Stepper(String(format: L("Step for nudge, larger and smaller: %d pt"), Int(w.step)), value: bind(\.step), in: 5...200, step: 5)
                Toggle(L("Leave room for Stage Manager's strip when it's on"), isOn: bind(\.respectStageManager))
                Toggle(L("Say so when a command can't act (no window, fixed size)"), isOn: bind(\.hudWhenCantAct))
            }
            Section {
                Toggle(L("Snap windows dragged to a screen edge or corner"), isOn: bind(\.snapByDragging))
                if w.snapByDragging {
                    Toggle(L("Show where it will go"), isOn: bind(\.snapPreview))
                    Toggle(L("Show a strip of layouts at the top of the screen"), isOn: bind(\.snapMenu))
                    Stepper(String(format: L("Wait %d ms at the edge"), w.snapDelayMs), value: bind(\.snapDelayMs), in: 0...1000, step: 50)
                    Toggle(L("Dragged away from a snap, it gets its size back"), isOn: bind(\.restoreSizeWhenDraggedAway))
                }
                Toggle(L("Line up with other windows when dropped near them"), isOn: bind(\.snapToWindows))
                MacTilingRow(model: model)
                Text(L("Left or right edge: half; corners: quarters; top: fill; bottom: thirds. macOS 15 has its own tiling (System Settings ▸ Desktop & Dock); turn one of them off if both act."))
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text(L("Dragging")) }
            SnapAreasSection(model: model)
            Section(L("With the pointer")) {
                Toggle(L("Hold modifiers and move the pointer to move or resize the window under it"), isOn: bind(\.pointerModsOn))
                if w.pointerModsOn {
                    ModsToggles(label: L("Move with"), mods: w.moveMods) { m in model.change { $0.settings.windows.moveMods = m } }
                    ModsToggles(label: L("Resize with"), mods: w.resizeMods) { m in model.change { $0.settings.windows.resizeMods = m } }
                    Stepper(String(format: L("Start after %d pt"), Int(w.pointerThreshold)), value: bind(\.pointerThreshold), in: 0...30)
                }
                Toggle(L("Focus follows the pointer"), isOn: bind(\.focusFollowsMouse))
                if w.focusFollowsMouse {
                    Stepper(String(format: L("After %d ms"), w.focusDelayMs), value: bind(\.focusDelayMs), in: 0...2000, step: 50)
                }
            }
            LayoutsSection(model: model, controller: controller)
            Section {
                Button(L("Import Shortcuts from Rectangle…")) { WindowImport.rectangle(model) }
            } header: { Text(L("From another window manager")) } footer: {
                Text(L("Reads Rectangle's exported settings file (Rectangle ▸ Settings ▸ Export) and makes a hotkey for each shortcut, in a new group."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct ModsToggles: View {
    let label: String
    let mods: Mods
    let set: (Mods) -> Void
    var body: some View {
        HStack {
            Text(label)
            Spacer()
            ForEach([ModKind.control, .option, .shift, .command], id: \.self) { k in
                Toggle(k.glyph, isOn: Binding(get: { mods.has(k) }, set: { on in
                    var m = mods.subtracting(Mods.bits(k, .either))
                    if on { m.formUnion(Mods.bits(k, .either)) }
                    set(m)
                })).toggleStyle(.button)
            }
        }
    }
}

/// User-drawn drop zones (H-A5.91): a zone where the pointer goes and the frame the window gets.
struct SnapAreasSection: View {
    let model: AppModel
    var body: some View {
        Section {
            ForEach(model.doc.settings.windows.snapAreas) { a in SnapAreaRow(model: model, area: a) }
            Button(L("New Snap Area")) {
                model.change { $0.settings.windows.snapAreas.append(SnapArea(name: L("Untitled Area"), zone: CGRect(x: 0.4, y: 0, width: 0.2, height: 0.05),
                                                                             target: CGRect(x: 0.2, y: 0, width: 0.6, height: 1))) }
            }
        } header: { Text(L("Snap areas")) } footer: {
            Text(L("Drop a window with the pointer in the zone (blue) and it takes the frame (green). Checked before the screen edges."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct SnapAreaRow: View {
    let model: AppModel
    let area: SnapArea
    private func set(_ body: @escaping (inout SnapArea) -> Void) {
        model.change { d in if let i = d.settings.windows.snapAreas.firstIndex(where: { $0.id == area.id }) { body(&d.settings.windows.snapAreas[i]) } }
    }
    var body: some View {
        DisclosureGroup {
            HStack(alignment: .top, spacing: 16) {
                VStack { Text(L("Zone")).font(.caption); AreaDrawer(rect: area.zone, colour: .blue) { r in set { $0.zone = r } } }
                VStack { Text(L("Window goes to")).font(.caption); AreaDrawer(rect: area.target, colour: .green) { r in set { $0.target = r } } }
            }
            ModsToggles(label: L("Only while holding"), mods: area.mods) { m in set { $0.mods = m } }
            Picker(L("Then run"), selection: Binding(get: { area.runItem }, set: { v in set { $0.runItem = v } })) {
                Text(L("Nothing")).tag(UUID?.none)
                ForEach(model.doc.items) { Text($0.name).tag(UUID?.some($0.id)) }
            }
            if area.runItem != nil {
                Toggle(L("Move the window too"), isOn: Binding(get: { area.target.width > 0 && area.target.height > 0 },
                                                              set: { on in set { $0.target = on ? CGRect(x: 0.2, y: 0, width: 0.6, height: 1) : .zero } }))
            }
            AppScopeEditor(model: model, scope: area.scope) { s in set { $0.scope = s } }
            Button(L("Delete Area"), role: .destructive) { model.change { $0.settings.windows.snapAreas.removeAll { $0.id == area.id } } }
        } label: {
            TextField(L("Name"), text: Binding(get: { area.name }, set: { v in set { $0.name = v } }))
        }
    }
}

/// A small screen: drag to draw a rectangle (as fractions of the screen).
struct AreaDrawer: View {
    let rect: CGRect
    let colour: Color
    let set: (CGRect) -> Void
    @State private var start: CGPoint?
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 4).fill(.quaternary)
                Rectangle().fill(colour.opacity(0.5))
                    .frame(width: rect.width * g.size.width, height: rect.height * g.size.height)
                    .offset(x: rect.minX * g.size.width, y: rect.minY * g.size.height)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2).onChanged { v in
                let s = start ?? v.startLocation
                start = s
                func clamp(_ p: CGPoint) -> CGPoint { CGPoint(x: min(max(p.x / g.size.width, 0), 1), y: min(max(p.y / g.size.height, 0), 1)) }
                let a = clamp(s), b = clamp(v.location)
                set(CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)))
            }.onEnded { _ in start = nil })
        }
        .frame(width: 160, height: 100)
    }
}

/// Saved layouts: save now, restore, rename, delete (H-A5.80).
struct LayoutsSection: View {
    let model: AppModel
    let controller: AppController
    var body: some View {
        Section {
            ForEach(model.doc.windowLayouts) { l in
                HStack {
                    TextField(L("Name"), text: Binding(get: { l.name }, set: { v in model.change { d in if let i = d.windowLayouts.firstIndex(where: { $0.id == l.id }) { d.windowLayouts[i].name = v } } }))
                    Text(String(format: L("%d windows"), l.windows.count)).font(.caption).foregroundStyle(.secondary)
                    Toggle(L("Open missing apps"), isOn: Binding(get: { l.launchApps }, set: { v in model.change { d in if let i = d.windowLayouts.firstIndex(where: { $0.id == l.id }) { d.windowLayouts[i].launchApps = v } } }))
                        .toggleStyle(.checkbox).font(.caption)
                    Toggle(L("Hide other apps"), isOn: Binding(get: { l.hideOthers }, set: { v in model.change { d in if let i = d.windowLayouts.firstIndex(where: { $0.id == l.id }) { d.windowLayouts[i].hideOthers = v } } }))
                        .toggleStyle(.checkbox).font(.caption).help(L("Makes the layout a workspace: apps not in it are hidden when it's restored."))
                    Button(L("Restore")) { if let e = controller.windowManager.restoreLayout(l.id) { model.add(.failed, e) } }
                    Button { model.change { $0.windowLayouts.removeAll { $0.id == l.id } } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
            }
            Button(L("Save the Windows on Screen as a Layout")) {
                _ = controller.windowManager.run(.saveLayout(String(format: L("Layout %d"), model.doc.windowLayouts.count + 1)), .front)
            }
        } header: { Text(L("Window layouts")) }
    }
}

/// macOS 15's own edge tiling: shows whether it's on and turns it off or back on, so it and our snapping don't both
/// act (H-A5.90). It's macOS's setting (System Settings ▸ Desktop & Dock), written through `defaults`.
struct MacTilingRow: View {
    let model: AppModel
    @State private var on: Bool? = MacTiling.edgeTilingOn
    var body: some View {
        if let on {
            HStack {
                Text(on ? L("macOS's own edge tiling is on") : L("macOS's own edge tiling is off"))
                    .foregroundStyle(on && model.doc.settings.windows.snapByDragging ? .orange : .secondary)
                Spacer()
                Button(on ? L("Turn It Off") : L("Turn It On")) {
                    MacTiling.set(!on) { err in
                        if let err { model.add(.failed, err) } else { self.on = !on }
                    }
                }
            }
        }
    }
}

enum MacTiling {
    static let keys = ["EnableTilingByEdgeDrag", "EnableTopTilingByEdgeDrag"]
    /// nil before macOS 15 (no edge tiling to manage).
    static var edgeTilingOn: Bool? {
        guard ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0)) else { return nil }
        if System.selfTest { return true }
        return UserDefaults(suiteName: "com.apple.WindowManager")?.object(forKey: keys[0]) as? Bool ?? true
    }
    static func set(_ on: Bool, done: @escaping (String?) -> Void) {
        let cmd = keys.map { "defaults write com.apple.WindowManager \($0) -bool \(on ? "true" : "false")" }.joined(separator: " && ")
        System.runShell(cmd) { code, out in DispatchQueue.main.async { done(code == 0 ? nil : out) } }
    }
}

enum WindowImport {
    /// Rectangle's shortcuts as hotkeys in a new group.
    static func items(_ data: Data, model: AppModel) -> Int? {
        guard let list = RectangleImport.shortcuts(data) else { return nil }
        let g = model.newGroup()
        model.updateGroup(g) { $0.name = L("Windows (from Rectangle)"); $0.icon = "rectangle.split.2x1" }
        model.change { d in
            for (name, cmd, combo) in list {
                var it = Item(name: L(cmd.summary.replacingOccurrences(of: "Window: ", with: "").capitalizedFirst), group: g)
                it.triggers = [Trigger(.hotkey(combo))]
                it.actions = [ActionStep(.window(cmd, .front))]
                it.notes = "Rectangle: \(name)"
                d.items.append(it)
            }
        }
        return list.count
    }

    static func rectangle(_ model: AppModel) {
        guard !System.selfTest else { return }
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json]
        guard p.runModal() == .OK, let url = p.url, let data = try? Data(contentsOf: url) else { return }
        if let n = items(data, model: model) { model.add(.info, String(format: L("Imported %d window shortcuts from Rectangle."), n)) }
        else { model.add(.failed, L("That file isn't a Rectangle settings export.")) }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
