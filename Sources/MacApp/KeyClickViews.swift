import SwiftUI
import HotkeyCore

// MARK: - Overlays (M14)

struct HintLabel { let text: String; let typed: Int; let at: CGPoint }

/// Hint labels at the left edge of each element; letters already typed are dimmed (H-A5.172, H-A5.174).
struct HintLayer: View {
    let labels: [HintLabel]
    let size: Double
    var body: some View {
        GeometryReader { _ in
            ForEach(Array(labels.enumerated()), id: \.offset) { _, l in
                let done = String(l.text.prefix(l.typed)).uppercased(), rest = String(l.text.dropFirst(l.typed)).uppercased()
                (Text(done).foregroundColor(.black.opacity(0.35)) + Text(rest).foregroundColor(.black))
                    .font(.system(size: size, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(Color.yellow, in: RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.black.opacity(0.3)))
                    .fixedSize()
                    .position(x: l.at.x + size, y: l.at.y)
            }
        }
    }
}

/// The scroll area in use, or the search result chosen.
struct AreaFrame: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 3)
            .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
    }
}

// MARK: - Search palette

struct ClickSearchView: View {
    @Bindable var state: ClickSearchState
    let controller: KeyClickController
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "text.magnifyingglass").foregroundStyle(.secondary)
                TextField(L("Type a button, link or menu item"), text: $state.query)
                    .textFieldStyle(.plain).font(.title3).focused($focused)
                    .onSubmit { controller.pickSearch(state.index) }
                    .onChange(of: state.query) { state.index = 0; controller.filterSearch() }
                    .onKeyPress(.downArrow) { state.index = min(state.index + 1, max(state.hits.count - 1, 0)); controller.showSelected(); return .handled }
                    .onKeyPress(.upArrow) { state.index = max(state.index - 1, 0); controller.showSelected(); return .handled }
                    .onKeyPress(.escape) { controller.closeSearch(); return .handled }
                Picker("", selection: Binding(get: { state.role }, set: { state.role = $0; controller.filterSearch() })) {
                    Text(L("Everything")).tag(ClickRole?.none)
                    ForEach(ClickRole.allCases, id: \.self) { Text(L($0.label)).tag(ClickRole?.some($0)) }
                }.labelsHidden().fixedSize()
            }
            .padding(12)
            Divider()
            if state.hits.isEmpty {
                Text(L("Nothing matches")).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List(Array(state.hits.enumerated()), id: \.offset) { i, t in
                        HStack {
                            Image(systemName: icon(t.role)).frame(width: 18).foregroundStyle(.secondary)
                            Text(t.path.isEmpty ? (t.title.isEmpty ? L("(no name)") : t.title) : t.path).lineLimit(1)
                            Spacer()
                            if i < 10 { Text("⌘\((i + 1) % 10)").font(.caption.monospaced()).foregroundStyle(.secondary) }
                        }
                        .padding(.vertical, 1)
                        .listRowBackground(i == state.index ? Color.accentColor.opacity(0.25) : Color.clear)
                        .contentShape(Rectangle())
                        .onTapGesture { controller.pickSearch(i) }
                        .id(i)
                    }
                    .onChange(of: state.index) { proxy.scrollTo(state.index) }
                }
            }
            Divider()
            Text(L("Return clicks · ⌘1–⌘0 the first ten · b: buttons, l: links, m: menus, w: windows, a: apps"))
                .font(.caption).foregroundStyle(.secondary).padding(8)
        }
        .frame(minWidth: 420, minHeight: 280)
        .background(
            // ⌘1–⌘0 pick the first ten (H-A9.83).
            ZStack {
                ForEach(0..<10, id: \.self) { i in
                    Button("") { controller.pickSearch(i) }.keyboardShortcut(KeyEquivalent(Character(String((i + 1) % 10))), modifiers: .command).opacity(0)
                }
            }
        )
        .onAppear { focused = true }
    }

    private func icon(_ r: ClickRole) -> String {
        switch r {
        case .button: return "button.programmable"
        case .link: return "link"
        case .field: return "character.cursor.ibeam"
        case .menu: return "filemenu.and.selection"
        case .tab: return "rectangle.split.3x1"
        case .check: return "checkmark.square"
        case .cell: return "list.bullet"
        case .window: return "macwindow"
        case .app: return "app"
        case .other: return "square.dashed"
        }
    }
}

// MARK: - Settings and action fields

struct KeyClickSettingsTab: View {
    @Bindable var model: AppModel
    let controller: AppController

    private func b<T>(_ kp: WritableKeyPath<KeyClickSettings, T>) -> Binding<T> {
        Binding(get: { model.doc.settings.keyClick[keyPath: kp] }, set: { v in model.change { $0.settings.keyClick[keyPath: kp] = v } })
    }
    private var s: KeyClickSettings { model.doc.settings.keyClick }
    private var hasGroup: Bool { model.doc.groups.contains { $0.name == KeyClickPresets.groupName } }

    var body: some View {
        ScrollView {
            Form {
                Section {
                    Text(L("Click, scroll and find buttons without the mouse. Hints put letters on everything clickable; type them to click. Hold ⇧ for a right-click, ⌘ for a double-click, ⌥ to only move the pointer; Space shows hints that were underneath."))
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    Button(hasGroup ? L("Keyboard Clicking hotkeys added") : L("Add the Keyboard Clicking Hotkeys")) { KeyClickPresets.add(model) }
                        .disabled(hasGroup)
                    Hint(L("⇧⌘Space for hints, ⇧⌘J for scrolling, ⌥⌘Space to search, and holding Space for hints (off at first). Change them like any hotkey."))
                } header: { Text(L("Keyboard Clicking")) }
                Section(L("Hints")) {
                    HStack {
                        Text(L("Letters"))
                        TextField("", text: b(\.hintChars)).textFieldStyle(.roundedBorder).font(.body.monospaced())
                    }
                    if Set(s.hintChars.lowercased().filter { $0.isLetter || $0.isNumber }).count < 2 {
                        Label(L("Use at least two letters."), systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    HStack {
                        Text(L("Text size"))
                        Slider(value: b(\.textSize), in: 9...24, step: 1)
                        Text(String(format: "%.0f pt", s.textSize)).monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                    Toggle(L("Hints on the menu bar"), isOn: b(\.includeMenuBar))
                    Toggle(L("Hints on menu bar extras"), isOn: b(\.includeMenuExtras))
                    Toggle(L("Hints on notifications"), isOn: b(\.includeNotifications))
                    Toggle(L("Letters by key position on a US keyboard"), isOn: b(\.usKeyPositions))
                        .help(L("For input sources whose keys don't type Latin letters"))
                    Toggle(L("Make Chrome and Electron apps readable"), isOn: b(\.enhanceElectron))
                }
                Section(L("Scrolling")) {
                    HStack {
                        keyField(L("Left"), \.scrollKeys.left); keyField(L("Down"), \.scrollKeys.down)
                        keyField(L("Up"), \.scrollKeys.up); keyField(L("Right"), \.scrollKeys.right)
                    }
                    HStack {
                        keyField(L("Half down"), \.scrollKeys.halfDown); keyField(L("Half up"), \.scrollKeys.halfUp)
                        keyField(L("Top (⇧ bottom)"), \.scrollKeys.top)
                    }
                    HStack {
                        Text(L("Step"))
                        Slider(value: b(\.scrollStep), in: 20...300, step: 10)
                        Text(String(format: "%.0f pt", s.scrollStep)).monospacedDigit().frame(width: 52, alignment: .trailing)
                    }
                    Toggle(L("Reverse"), isOn: b(\.reverseScroll))
                    Toggle(L("Put the pointer back afterwards"), isOn: b(\.restorePointer))
                    Hint(L("Tab goes to the next scrolling area, ⇧Tab back; Esc or Return ends."))
                }
                Section(L("Search to click")) {
                    Toggle(L("Also the app's menus"), isOn: b(\.searchMenus))
                    Toggle(L("Also open windows"), isOn: b(\.searchWindows))
                    Toggle(L("Also running apps"), isOn: b(\.searchApps))
                    Toggle(L("Stay open after a click"), isOn: b(\.continuousSearch))
                        .help(L("Reads the window again after each click; closes when a text field or a menu takes over"))
                    VStack(alignment: .leading) {
                        Text(L("Other words (one per line: word: other, other)"))
                        TextEditor(text: b(\.synonyms)).font(.body.monospaced()).frame(minHeight: 60)
                    }
                }
            }
            .formStyle(.grouped)
        }
    }

    private func keyField(_ label: String, _ kp: WritableKeyPath<KeyClickSettings, String>) -> some View {
        HStack(spacing: 4) {
            Text(label).font(.caption)
            TextField("", text: Binding(get: { model.doc.settings.keyClick[keyPath: kp] }, set: { v in
                if let ch = v.lowercased().last, ch.isLetter || ch.isNumber { model.change { $0.settings.keyClick[keyPath: kp] = String(ch) } }
            })).frame(width: 28).textFieldStyle(.roundedBorder).multilineTextAlignment(.center)
        }
    }
}

enum KeyClickPresets {
    static let groupName = "Keyboard Clicking"
    /// A group with the usual shortcuts (H-A1.80): hints, scroll mode, search, and holding Space (off at first).
    static func add(_ model: AppModel) {
        guard !model.doc.groups.contains(where: { $0.name == groupName }) else { return }
        var g = HotkeyCore.Group(name: groupName)
        g.icon = "keyboard.badge.ellipsis"
        let gid = g.id
        func item(_ name: String, _ t: Trigger, _ m: KeyClickMode, enabled: Bool = true) -> Item {
            var it = Item(name: name, group: gid)
            it.triggers = [t]; it.actions = [ActionStep(.keyClick(m))]; it.enabled = enabled
            return it
        }
        let shiftCmd = Mods.bits(.shift, .either).union(Mods.bits(.command, .either))
        let optCmd = Mods.bits(.option, .either).union(Mods.bits(.command, .either))
        let items = [
            item(L("Click with Hints"), .hotkey(Combo(.code(KeyCodes.space), shiftCmd)), .hints),
            item(L("Scroll with the Keyboard"), .hotkey(Combo(.code(38), shiftCmd)), .scroll),
            item(L("Search to Click"), .hotkey(Combo(.code(KeyCodes.space), optCmd)), .search),
            item(L("Hold Space for Hints"), .hotkey(Combo(.code(KeyCodes.space)), .longPress(ms: 250, onRelease: false)), .hints, enabled: false),
        ]
        model.change { d in d.groups.append(g); d.items += items }
    }
}
