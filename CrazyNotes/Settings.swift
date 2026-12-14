import AppKit
import Carbon
import ServiceManagement
import SwiftUI

struct NoteShortcut: Codable, Equatable {
    let keyCode: UInt32
    let modifiers: UInt32
    let key: String

    static let standard = Self(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(cmdKey | controlKey), key: "S")

    init(keyCode: UInt32, modifiers: UInt32, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }

    init?(legacy: String) {
        switch legacy {
        case "cmdControlS": self = .standard
        case "cmdControlN": self.init(keyCode: UInt32(kVK_ANSI_N), modifiers: UInt32(cmdKey | controlKey), key: "N")
        case "optCmdS": self.init(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(optionKey | cmdKey), key: "S")
        case "optCmdN": self.init(keyCode: UInt32(kVK_ANSI_N), modifiers: UInt32(optionKey | cmdKey), key: "N")
        case "shiftCmdN": self.init(keyCode: UInt32(kVK_ANSI_N), modifiers: UInt32(shiftKey | cmdKey), key: "N")
        default: return nil
        }
    }

    fileprivate init?(event: NSEvent) {
        let flags = event.modifierFlags
        var modifiers: UInt32 = 0
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        guard let characters = event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers,
              let first = characters.unicodeScalars.first else { return nil }
        let function = (UInt32(NSF1FunctionKey)...UInt32(NSF35FunctionKey)).contains(first.value)
        guard modifiers != 0 || function else { return nil }
        let names: [UInt32: String] = [
            9: "Tab", 13: "Return", 27: "Esc", 32: "Space", 127: "Delete",
            UInt32(NSDeleteFunctionKey): "Forward Delete", UInt32(NSHomeFunctionKey): "Home",
            UInt32(NSEndFunctionKey): "End", UInt32(NSPageUpFunctionKey): "Page Up",
            UInt32(NSPageDownFunctionKey): "Page Down", UInt32(NSLeftArrowFunctionKey): "←",
            UInt32(NSRightArrowFunctionKey): "→", UInt32(NSUpArrowFunctionKey): "↑",
            UInt32(NSDownArrowFunctionKey): "↓"
        ]
        let key = function ? "F\(first.value - UInt32(NSF1FunctionKey) + 1)" : names[first.value] ?? characters.uppercased()
        self.init(keyCode: UInt32(event.keyCode), modifiers: modifiers, key: key)
    }

    var label: String {
        let symbols: [(Int, String)] = [(cmdKey, "⌘"), (controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧")]
        return symbols.filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined() + key
    }
}

enum FloatingNoteSize: String, CaseIterable {
    case small = "Small", medium = "Medium", large = "Large"

    var dimensions: CGSize {
        switch self {
        case .small: CGSize(width: 330, height: 320)
        case .medium: CGSize(width: 410, height: 400)
        case .large: CGSize(width: 510, height: 480)
        }
    }
}

enum OutsideClickBehavior: String, CaseIterable {
    case stayVisible = "Stay Visible"
    case hide = "Hide Floating Notes"
}

enum NotesTheme: String, CaseIterable {
    case system = "System", light = "Light", dark = "Dark"

    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

@MainActor
@Observable
final class SettingsModel {
    @ObservationIgnored private let preferences: UserDefaults
    var shortcut: NoteShortcut
    var shortcutAvailable = true
    var shortcutMessage: String?
    var hapticsEnabled: Bool { didSet { preferences.set(hapticsEnabled, forKey: "trackpadHaptics") } }
    var alwaysOnTop: Bool { didSet { preferences.set(alwaysOnTop, forKey: "alwaysOnTop") } }
    var noteColor: String { didSet { preferences.set(noteColor, forKey: "floatingPaper") } }
    var noteSize: FloatingNoteSize { didSet { preferences.set(noteSize.rawValue, forKey: "floatingSize") } }
    var outsideClick: OutsideClickBehavior { didSet { preferences.set(outsideClick.rawValue, forKey: "outsideClick") } }
    var theme: NotesTheme { didSet { preferences.set(theme.rawValue, forKey: "theme") } }
    var textSize: NoteTextSize { didSet { preferences.set(textSize.rawValue, forKey: "defaultTextSize") } }
    var loginStatus: SMAppService.Status = SMAppService.mainApp.status
    var statusMessage: String?
    var storageMessage: String?

    init(preferences: UserDefaults) {
        self.preferences = preferences
        shortcut = preferences.data(forKey: "customGlobalShortcut").flatMap { try? JSONDecoder().decode(NoteShortcut.self, from: $0) }
            ?? preferences.string(forKey: "globalShortcut").flatMap(NoteShortcut.init(legacy:)) ?? .standard
        hapticsEnabled = preferences.object(forKey: "trackpadHaptics") as? Bool ?? true
        alwaysOnTop = preferences.object(forKey: "alwaysOnTop") as? Bool ?? true
        noteColor = preferences.string(forKey: "floatingPaper") ?? Paper.lemon.rawValue
        noteSize = preferences.string(forKey: "floatingSize").flatMap(FloatingNoteSize.init(rawValue:)) ?? .medium
        outsideClick = preferences.string(forKey: "outsideClick").flatMap(OutsideClickBehavior.init(rawValue:)) ?? .stayVisible
        theme = preferences.string(forKey: "theme").flatMap(NotesTheme.init(rawValue:)) ?? .system
        textSize = preferences.string(forKey: "defaultTextSize").flatMap(NoteTextSize.init(rawValue:)) ?? .regular
    }

    func chooseShortcut(_ shortcut: NoteShortcut) {
        self.shortcut = shortcut
        if let encoded = try? JSONEncoder().encode(shortcut) {
            preferences.set(encoded, forKey: "customGlobalShortcut")
        }
    }

    func refreshLoginStatus() {
        loginStatus = SMAppService.mainApp.status
    }

    func floatingPaper() -> Paper {
        noteColor == "random" ? Paper.allCases.randomElement() ?? .lemon : Paper(rawValue: noteColor) ?? .lemon
    }
}

private enum SettingsPalette {
    static let cobalt = Color(red: 0.22, green: 0.49, blue: 0.98)
    static let textPrimary = Color.white.opacity(0.95)
    static let textSecondary = Color.white.opacity(0.68)
    static let cardFill = Color.white.opacity(0.065)
    static let cardHeaderFill = Color.white.opacity(0.04)
    static let cardStroke = Color.white.opacity(0.17)
    static let divider = Color.white.opacity(0.11)
    static let sidebarFill = Color.white.opacity(0.065)
    static let sidebarSelectedFill = Color.white.opacity(0.14)
    static let sidebarSelectedStroke = Color.white.opacity(0.28)
}

struct SettingsView: View {
    @Bindable var model: SettingsModel
    let library: CrazyNotesLibrary
    let onSelectShortcut: (NoteShortcut) -> Void
    let onRecordShortcut: (Bool) -> Void
    let onToggleLogin: () -> Void
    let onThemeChange: () -> Void
    let onChooseStorage: () -> Void
    let onRevealStorage: () -> Void

    private enum Page: String, CaseIterable {
        case general = "General"
        case floating = "Floating Notes"
        case appearance = "Appearance"
        case storage = "Folders & Storage"

        var icon: String {
            switch self {
            case .general: "gearshape"
            case .floating: "square.on.square"
            case .appearance: "circle.lefthalf.filled"
            case .storage: "folder"
            }
        }

        var tint: Color {
            switch self {
            case .general: Paper.lemon.color
            case .floating: Paper.aqua.color
            case .appearance: Paper.lavender.color
            case .storage: Paper.peach.color
            }
        }
    }

    @State private var page: Page = .general
    @State private var showsFolders = false
    @State private var selectedFolder: UUID?

    static let size = CGSize(width: 770, height: 596)

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: model.textSize == .large ? 274 : 248)
                .background(SettingsPalette.sidebarFill)

            Rectangle()
                .fill(SettingsPalette.divider)
                .frame(width: 1)

            VStack(alignment: .leading, spacing: 0) {
                Text(page.rawValue)
                    .crazyNotesFont(30)
                    .tracking(CrazyNotesType.letterSpacing)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(SettingsPalette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 26)
                    .padding(.top, 38)
                    .padding(.bottom, 16)

                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 14) {
                        switch page {
                        case .general: general
                        case .floating: floating
                        case .appearance: appearance
                        case .storage: storage
                        }
                    }
                    .padding(.horizontal, 26)
                    .padding(.bottom, 26)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .crazyNotesFont(13)
        .overlay(alignment: .top) {
            WindowDragArea(zoom: false)
                .frame(height: 34)
                .accessibilityHidden(true)
        }
        .background { SettingsGlassBackdrop() }
        .preferredColorScheme(.dark)
        .tint(SettingsPalette.cobalt)
        .onAppear { model.refreshLoginStatus() }
        .onChange(of: model.theme) { _, _ in onThemeChange() }
        .environment(\.crazyNotesTextSize, model.textSize)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 8) {
                CrazyNotesWordmark()
                    .frame(width: 148)
                Text("Settings")
                    .crazyNotesFont(20)
                    .tracking(1.35)
                    .foregroundStyle(SettingsPalette.textPrimary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 42)
            .padding(.bottom, 24)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(Page.allCases, id: \.self) { option in
                    let isSelected = option == page
                    Button {
                        page = option
                    } label: {
                        HStack(spacing: 11) {
                            Image(systemName: option.icon)
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(option.tint)
                                .frame(width: 22, alignment: .center)
                            Text(option.rawValue)
                                .crazyNotesFont(16)
                                .tracking(CrazyNotesType.letterSpacing)
                                .foregroundStyle(isSelected ? SettingsPalette.textPrimary : Color.white.opacity(0.84))
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .frame(height: 40)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(SettingsPalette.sidebarSelectedFill)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .strokeBorder(SettingsPalette.sidebarSelectedStroke, lineWidth: 1)
                                    }
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(option.rawValue)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 14)

            Spacer()
        }
        .frame(maxHeight: .infinity)
    }

    private var general: some View {
        Group {
            SettingsGlassCard(title: "Startup") {
                SettingsRow("Launch in Background at Login") {
                    Toggle("Launch in Background at Login", isOn: Binding(
                        get: { model.loginStatus == .enabled || model.loginStatus == .requiresApproval },
                        set: { _ in onToggleLogin() }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .accessibilityLabel("Launch in Background at Login")
                    .accessibilityIdentifier("launch-at-login-toggle")
                }
                if model.loginStatus == .requiresApproval {
                    SettingsFootnote("Approve Crazy Notes in System Settings → Login Items & Extensions.")
                }
                if let message = model.statusMessage {
                    SettingsFootnote(message, color: Color(red: 1.0, green: 0.56, blue: 0.54))
                }
            }

            SettingsGlassCard(title: "Global Shortcut") {
                SettingsRow("New Floating Note") {
                    HStack(spacing: 8) {
                        ShortcutRecorder(label: model.shortcut.label, onSelect: onSelectShortcut, onRecording: onRecordShortcut)
                            .frame(width: 96, height: 28)
                        Button("Reset to Default") { onSelectShortcut(.standard) }
                            .buttonStyle(SettingsGlassButtonStyle())
                            .accessibilityIdentifier("shortcut-reset")
                    }
                }
                if let message = model.shortcutMessage {
                    SettingsFootnote(message, color: Color(red: 1.0, green: 0.56, blue: 0.54))
                } else if !model.shortcutAvailable {
                    SettingsFootnote("\(model.shortcut.label) is unavailable. Try another shortcut.",
                                     color: Color(red: 1.0, green: 0.56, blue: 0.54))
                }
            }

            SettingsGlassCard(title: "Notes") {
                SettingsRow("Confirm Closing Untitled Notes") {
                    Toggle("Confirm Closing Untitled Notes", isOn: Binding(
                        get: { !library.skipsUntitledWarning },
                        set: { library.setUntitledConfirmation($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .accessibilityLabel("Confirm Closing Untitled Notes")
                    .accessibilityIdentifier("confirm-untitled-setting")
                }

                SettingsRowDivider()

                SettingsRow("Default Sort Order") {
                    Picker("Default Sort Order", selection: Binding(get: { library.sort }, set: { library.setSort($0) })) {
                        ForEach(NoteSort.allCases) { Text($0.name).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    .accessibilityLabel("Default Sort Order")
                    .accessibilityIdentifier("default-sort-setting")
                }

                SettingsRowDivider()

                SettingsRow("Trackpad Haptics") {
                    Toggle("Trackpad Haptics", isOn: $model.hapticsEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .accessibilityLabel("Trackpad Haptics")
                        .accessibilityIdentifier("trackpad-haptics-toggle")
                }
            }
        }
    }

    private var floating: some View {
        Group {
            SettingsGlassCard(title: "New Floating Notes") {
                SettingsRow("Always on Top by Default") {
                    Toggle("Always on Top by Default", isOn: $model.alwaysOnTop)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .accessibilityLabel("Always on Top by Default")
                        .accessibilityIdentifier("top-by-default-setting")
                }

                SettingsRowDivider()

                SettingsRow("Default Note Size") {
                    Picker("Default Note Size", selection: $model.noteSize) {
                        ForEach(FloatingNoteSize.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    .accessibilityLabel("Default Note Size")
                    .accessibilityIdentifier("floating-size-setting")
                }
            }

            SettingsGlassCard(title: "Default Note Color") {
                VStack(alignment: .leading, spacing: 14) {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(46), alignment: .leading), count: 5),
                              alignment: .leading, spacing: 10) {
                        ForEach(Paper.allCases) { paper in
                            Button {
                                model.noteColor = paper.rawValue
                            } label: {
                                Circle()
                                    .fill(paper.color)
                                    .overlay { Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 1) }
                                    .frame(width: 28, height: 28)
                                    .padding(3)
                                    .overlay {
                                        Circle()
                                            .strokeBorder(Color.white.opacity(model.noteColor == paper.rawValue ? 0.92 : 0),
                                                          lineWidth: 2)
                                    }
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(paper.name) paper")
                            .accessibilityAddTraits(model.noteColor == paper.rawValue ? .isSelected : [])
                            .accessibilityIdentifier("default-paper-\(paper.rawValue)")
                            .help(paper.name)
                        }
                    }

                    SettingsRowDivider()

                    HStack {
                        Text("Choose a random color for each new note")
                            .crazyNotesFont(13.5)
                            .foregroundStyle(SettingsPalette.textPrimary)
                        Spacer()
                        Toggle("Choose a random color for each new note", isOn: Binding(
                            get: { model.noteColor == "random" },
                            set: { model.noteColor = $0 ? "random" : Paper.lemon.rawValue }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .accessibilityLabel("Choose a random color for each new note")
                        .accessibilityIdentifier("random-paper-setting")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }

            SettingsGlassCard(title: "Outside Clicks") {
                SettingsRow("When You Click Outside a Floating Note") {
                    Picker("When You Click Outside a Floating Note", selection: $model.outsideClick) {
                        ForEach(OutsideClickBehavior.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    .accessibilityLabel("When You Click Outside a Floating Note")
                    .accessibilityIdentifier("outside-click-setting")
                }
                if model.outsideClick == .hide {
                    SettingsFootnote("Use Show All Floating Notes in the menu bar to bring them back.")
                }
            }
        }
    }

    private var appearance: some View {
        SettingsGlassCard(title: "Appearance") {
            SettingsRow("Theme") {
                Picker("Theme", selection: $model.theme) {
                    ForEach(NotesTheme.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .accessibilityLabel("Theme")
                .accessibilityIdentifier("theme-setting")
            }

            SettingsRowDivider()

            SettingsRow("Text Size") {
                Picker("Text Size", selection: $model.textSize) {
                    ForEach(NoteTextSize.allCases) { Text($0 == .regular ? "Medium" : $0.name).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .accessibilityLabel("Text Size")
                .accessibilityIdentifier("default-font-size-setting")
            }
        }
    }

    private var storage: some View {
        Group {
            SettingsGlassCard(title: "Folders") {
                SettingsRow("Manage Folders & Colors") {
                    Button("Manage Folders & Colors…") { showsFolders.toggle() }
                        .buttonStyle(SettingsGlassButtonStyle())
                        .accessibilityIdentifier("manage-folders-setting")
                        .popover(isPresented: $showsFolders, arrowEdge: .bottom) {
                            FolderPopover(library: library, selected: selectedFolder) { selectedFolder = $0 }
                        }
                }
            }

            SettingsGlassCard(title: "Storage & Sync") {
                let path = library.location.deletingLastPathComponent().path(percentEncoded: false)
                SettingsRow("Save Location") {
                    Text(library.usesDefaultFolder ? "Default local folder" : (path as NSString).abbreviatingWithTildeInPath)
                        .crazyNotesFont(12.5)
                        .foregroundStyle(SettingsPalette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(path)
                }
                .accessibilityIdentifier("library-location-setting")

                SettingsRowDivider()

                HStack(spacing: 10) {
                    Button("Reveal in Finder", action: onRevealStorage)
                        .buttonStyle(SettingsGlassButtonStyle())
                    Button("Choose Folder…", action: onChooseStorage)
                        .buttonStyle(SettingsGlassButtonStyle())
                        .accessibilityIdentifier("choose-library-folder")
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                SettingsFootnote("Choose a folder in iCloud Drive to sync through your Apple Account.")

                if let message = model.storageMessage {
                    SettingsFootnote(message, color: Color(red: 1.0, green: 0.56, blue: 0.54))
                }
            }
        }
    }
}

private struct SettingsGlassCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .crazyNotesFont(16.5)
                .tracking(1.1)
                .foregroundStyle(SettingsPalette.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(SettingsPalette.cardHeaderFill)

            Rectangle()
                .fill(SettingsPalette.divider)
                .frame(height: 1)

            content
        }
        .background(SettingsPalette.cardFill)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(SettingsPalette.cardStroke, lineWidth: 1)
        }
    }
}

private struct SettingsRow<Control: View>: View {
    let label: String
    @ViewBuilder let control: Control

    init(_ label: String, @ViewBuilder control: () -> Control) {
        self.label = label
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .crazyNotesFont(13.5)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(SettingsPalette.textPrimary)
            Spacer(minLength: 12)
            control
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

private struct SettingsRowDivider: View {
    var body: some View {
        Rectangle()
            .fill(SettingsPalette.divider)
            .frame(height: 1)
            .padding(.horizontal, 16)
    }
}

private struct SettingsFootnote: View {
    let text: String
    var color: Color = SettingsPalette.textSecondary

    init(_ text: String, color: Color = SettingsPalette.textSecondary) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .crazyNotesFont(12)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
    }
}

private struct SettingsGlassButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .crazyNotesFont(13)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(SettingsPalette.textPrimary)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.18 : 0.10))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
                    }
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct SettingsGlassBackdrop: View {
    var body: some View {
        ZStack {
            VisualEffectGlassView()
            LinearGradient(colors: [
                Color(red: 0.14, green: 0.16, blue: 0.21).opacity(0.84),
                Color(red: 0.11, green: 0.15, blue: 0.20).opacity(0.86),
                Color(red: 0.15, green: 0.16, blue: 0.20).opacity(0.84)
            ], startPoint: .topLeading, endPoint: .bottomTrailing)
            GeometryReader { area in
                Ellipse()
                    .fill(Color(red: 0.96, green: 0.68, blue: 0.56).opacity(0.09))
                    .frame(width: area.size.width * 0.72, height: area.size.height * 0.64)
                    .blur(radius: 42)
                    .offset(x: -area.size.width * 0.24, y: -area.size.height * 0.18)
                Ellipse()
                    .fill(Color(red: 0.44, green: 0.72, blue: 0.92).opacity(0.11))
                    .frame(width: area.size.width * 0.80, height: area.size.height * 0.56)
                    .blur(radius: 46)
                    .offset(x: area.size.width * 0.26, y: area.size.height * 0.34)
            }
        }
        .clipped()
        .allowsHitTesting(false)
    }
}

private struct VisualEffectGlassView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct ShortcutRecorder: NSViewRepresentable {
    @Environment(\.crazyNotesTextSize) private var textSize
    let label: String
    let onSelect: (NoteShortcut) -> Void
    let onRecording: (Bool) -> Void

    func makeNSView(context: Context) -> RecorderButton {
        let button = RecorderButton()
        button.isBordered = false
        button.wantsLayer = true
        button.target = button
        button.action = #selector(RecorderButton.start)
        button.setAccessibilityLabel("Record global shortcut")
        button.setAccessibilityIdentifier("shortcut-recorder")
        button.applyGlassChrome(recording: false)
        return button
    }

    func updateNSView(_ button: RecorderButton, context: Context) {
        button.font = CrazyNotesType.native(textSize.scaled(13))
        button.savedLabel = label
        button.onSelect = onSelect
        button.onRecording = onRecording
        if !button.recording {
            button.applyTitle(label)
            button.applyGlassChrome(recording: false)
        }
    }

    final class RecorderButton: NSButton {
        var savedLabel = ""
        var onSelect: ((NoteShortcut) -> Void)?
        var onRecording: ((Bool) -> Void)?
        private(set) var recording = false

        func applyTitle(_ text: String) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            attributedTitle = NSAttributedString(string: text, attributes: [
                .font: font ?? CrazyNotesType.native(13),
                .foregroundColor: NSColor.white.withAlphaComponent(0.95),
                .kern: 1.1,
                .paragraphStyle: paragraph
            ])
        }

        func applyGlassChrome(recording: Bool) {
            wantsLayer = true
            layer?.cornerRadius = 8
            layer?.masksToBounds = true
            layer?.backgroundColor = recording
                ? NSColor(red: 0.22, green: 0.49, blue: 0.98, alpha: 0.34).cgColor
                : NSColor.white.withAlphaComponent(0.10).cgColor
            layer?.borderColor = recording
                ? NSColor(red: 0.36, green: 0.62, blue: 1.0, alpha: 0.85).cgColor
                : NSColor.white.withAlphaComponent(0.24).cgColor
            layer?.borderWidth = 1
        }

        @objc func start() {
            if recording { finish(); return }
            guard window?.makeFirstResponder(self) == true else { return }
            recording = true
            applyTitle("Press shortcut")
            applyGlassChrome(recording: true)
            onRecording?(true)
        }

        override func keyDown(with event: NSEvent) {
            guard recording else { super.keyDown(with: event); return }
            if event.keyCode == UInt16(kVK_Escape),
               event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
                finish()
            } else if let shortcut = NoteShortcut(event: event) {
                onSelect?(shortcut)
                finish()
            } else {
                applyTitle("Add a modifier")
                NSSound.beep()
            }
        }

        override func resignFirstResponder() -> Bool {
            finish()
            return super.resignFirstResponder()
        }

        func finish() {
            guard recording else { return }
            recording = false
            applyTitle(savedLabel)
            applyGlassChrome(recording: false)
            onRecording?(false)
        }
    }
}

final class ShortcutSettingsWindow: NSWindow {
    override func resignKey() {
        (firstResponder as? ShortcutRecorder.RecorderButton)?.finish()
        super.resignKey()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let recorder = firstResponder as? ShortcutRecorder.RecorderButton, recorder.recording {
            recorder.keyDown(with: event)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
