import AppKit
import Observation
import SwiftUI

let paperInk = Color(red: 0.19, green: 0.16, blue: 0.13)
let ink = Color(nsColor: NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        ? NSColor(srgbRed: 0.96, green: 0.92, blue: 0.88, alpha: 1)
        : NSColor(srgbRed: 0.19, green: 0.16, blue: 0.13, alpha: 1)
})

struct GlassIcon: View {
    let symbol: String
    let label: String
    let action: () -> Void
    var highlighted = false
    var rockets = 0
    var symbolColor: Color?
    var glassTint: Color?

    var body: some View {
        Button(action: action) {
            Group {
                if rockets == 3 {
                    ThreeRockets()
                } else if rockets == 1 {
                    RocketGlyph().fill(style: FillStyle(eoFill: true)).frame(width: 16, height: 16)
                } else {
                    Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                }
            }
            .foregroundStyle(symbolColor ?? ink.opacity(highlighted ? 1 : 0.68))
            .frame(width: 34, height: 34)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(glassTint).interactive(), in: .circle)
        .accessibilityLabel(label)
        .help(label)
    }
}

enum NoteProtectionIcon {
    static func symbol(_ enabled: Bool) -> String { enabled ? "lock.fill" : "lock.open" }
    static func label(_ enabled: Bool) -> String { enabled ? "Turn off note lock" : "Lock note" }
    static func value(_ enabled: Bool) -> String { enabled ? "On" : "Off" }
    static func color(_ enabled: Bool, onDarkSurface: Bool = false) -> Color {
        Color(white: enabled ? 0.82 : onDarkSurface ? 0.61 : 0.28)
    }
    static func glassTint(_ enabled: Bool) -> Color? { enabled ? .black.opacity(0.60) : nil }
}

struct RocketGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        var icon = Path()
        icon.move(to: CGPoint(x: 3, y: 9))
        icon.addQuadCurve(to: CGPoint(x: 14.5, y: 1), control: CGPoint(x: 7, y: 1))
        icon.addQuadCurve(to: CGPoint(x: 7, y: 12.5), control: CGPoint(x: 15, y: 9))
        icon.addLine(to: CGPoint(x: 6, y: 15))
        icon.addLine(to: CGPoint(x: 4.5, y: 11.5))
        icon.addLine(to: CGPoint(x: 1, y: 10))
        icon.closeSubpath()
        icon.addEllipse(in: CGRect(x: 9, y: 4, width: 2.6, height: 2.6))
        icon.move(to: CGPoint(x: 3.5, y: 12))
        icon.addQuadCurve(to: CGPoint(x: 0.5, y: 15.5), control: CGPoint(x: 0.5, y: 12.5))
        icon.addQuadCurve(to: CGPoint(x: 3.5, y: 12), control: CGPoint(x: 4, y: 15))
        icon.closeSubpath()
        return icon.applying(CGAffineTransform(scaleX: rect.width / 16, y: rect.height / 16))
    }
}

struct ThreeRockets: View {
    var body: some View {
        ZStack {
            ForEach(-1...1, id: \.self) { column in
                RocketGlyph()
                    .fill(style: FillStyle(eoFill: true))
                    .frame(width: 11, height: 11)
                    .rotationEffect(.degrees(-45))
                    .offset(x: CGFloat(column) * 8, y: column == 0 ? -4 : 4)
            }
        }
        .frame(width: 26, height: 22)
        .accessibilityHidden(true)
    }
}

struct NoteEditor: View {
    let library: CrazyNotesLibrary
    let note: CrazyNote
    var focusRequest: Int?
    var turnOffLockRequest: Int = 0
    var titleSize: CGFloat = 29
    var drawingCopy = false
    @Environment(\.crazyNotesTextSize) private var textSize
    @State private var authentication: Task<Void, Never>?
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Group {
                if drawingCopy || library.isLocked(note) {
                    Text(note.title.isEmpty ? "Optional title…" : note.title)
                        .foregroundStyle(paperInk.opacity(note.title.isEmpty ? 0.43 : 1))
                        .lineLimit(1)
                } else {
                    NoteTitleField(text: title, size: textSize.scaled(titleSize))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                }
            }
            .crazyNotesFont(titleSize)
            Rectangle()
                .fill(paperInk.opacity(0.14))
                .frame(height: 1)
                .accessibilityHidden(true)
            if library.isLocked(note) {
                if drawingCopy {
                    VStack(spacing: 8) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 24, weight: .semibold))
                        Text("Locked note")
                            .crazyNotesFont(19)
                    }
                    .foregroundStyle(paperInk.opacity(0.62))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    LockedNoteContent(errorMessage: errorMessage, isAuthenticating: authentication != nil,
                                      unlock: { authenticate(.openNote) })
                }
            } else {
                let style = note.effectiveStyle
                let bodyFont = style.font(at: textSize)
                ZStack(alignment: .topLeading) {
                    if note.text.isEmpty {
                        Text("Write something…")
                            .font(Font(bodyFont))
                            .foregroundStyle(style.color.opacity(0.50))
                            .padding(.top, 1)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    if drawingCopy {
                        Text(note.text)
                            .font(Font(bodyFont))
                            .foregroundStyle(style.color)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .clipped()
                    } else {
                        NoteTextView(text: bodyText, font: bodyFont, color: NSColor(style.color), focusRequest: focusRequest)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if !drawingCopy, let errorMessage {
                    NoteAuthenticationError(message: errorMessage)
                }
            }
        }
        .foregroundStyle(paperInk)
        .tracking(CrazyNotesType.letterSpacing)
        .onChange(of: turnOffLockRequest) { _, _ in authenticate(.turnOffLock) }
        .onChange(of: note.isProtected) { _, _ in errorMessage = nil }
        .onDisappear {
            authentication?.cancel()
            authentication = nil
        }
    }

    private func authenticate(_ action: NoteAuthenticator.Action) {
        guard !drawingCopy, note.isProtected, authentication == nil else { return }
        errorMessage = nil
        let id = note.id
        let title = note.displayTitle
        authentication = Task { @MainActor in
            let outcome = await NoteAuthenticator.authenticate(noteTitle: title, action: action)
            guard !Task.isCancelled else { return }
            authentication = nil
            switch outcome {
            case .authenticated:
                switch action {
                case .openNote: library.unlock(id)
                case .turnOffLock: library.setProtection(id, enabled: false)
                }
            case .cancelled:
                break
            case .failed(let message):
                errorMessage = message
            }
        }
    }

    private var title: Binding<String> {
        Binding(get: { library.note(note.id)?.title ?? "" }, set: { value in
            library.edit(note.id) { $0.title = value }
        })
    }

    private var bodyText: Binding<String> {
        Binding(get: { library.note(note.id)?.text ?? "" }, set: { value in
            library.edit(note.id) { $0.text = value }
        })
    }
}

private struct LockedNoteContent: View {
    let errorMessage: String?
    let isAuthenticating: Bool
    let unlock: () -> Void

    var body: some View {
        VStack(spacing: 11) {
            Image(systemName: "lock.fill")
                .font(.system(size: 25, weight: .medium))
                .foregroundStyle(paperInk.opacity(0.74))
                .accessibilityHidden(true)
            Text("This note is locked")
                .crazyNotesFont(22)
            Text("Unlock with Touch ID or your Mac password.")
                .crazyNotesFont(14)
                .foregroundStyle(paperInk.opacity(0.70))
            if let errorMessage { NoteAuthenticationError(message: errorMessage) }
            Button(action: unlock) {
                Label("Unlock", systemImage: "touchid")
                    .crazyNotesFont(16)
                    .padding(.horizontal, 18)
                    .frame(height: 32)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)
            .disabled(isAuthenticating)
            .accessibilityIdentifier("unlock-note")
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("locked-note-view")
    }
}

private struct NoteAuthenticationError: View {
    let message: String

    var body: some View {
        Text(message)
            .crazyNotesFont(14)
            .foregroundStyle(Color(red: 0.65, green: 0.14, blue: 0.16))
            .accessibilityIdentifier("unlock-error")
    }
}

private struct NoteTitleField: NSViewRepresentable {
    @Binding var text: String
    let size: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator($text) }

    func makeNSView(context: Context) -> ClickableTitle {
        let field = ClickableTitle()
        field.isEditable = true
        field.isSelectable = true
        field.isBordered = false
        field.drawsBackground = false
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.focusRingType = .none
        field.textColor = NSColor(paperInk)
        field.delegate = context.coordinator
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel("Note title")
        field.setAccessibilityIdentifier("note-title")
        return field
    }

    func updateNSView(_ field: ClickableTitle, context: Context) {
        context.coordinator.text = $text
        let font = CrazyNotesType.native(size)
        let changed = field.font != font
        if changed {
            field.font = font
            field.placeholderAttributedString = NSAttributedString(string: "Optional title…", attributes: [
                .font: font, .foregroundColor: NSColor(paperInk.opacity(0.43))
            ])
        }
        // Never replace the live field editor's text during typing or IME composition.
        if field.currentEditor() == nil, changed || field.stringValue != text {
            field.attributedStringValue = NSAttributedString(string: text, attributes: [
                .font: font, .foregroundColor: NSColor(paperInk), .tracking: CrazyNotesType.letterSpacing
            ])
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        init(_ text: Binding<String>) { self.text = text }
        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            text.wrappedValue = field.currentEditor()?.string ?? field.stringValue
        }
    }
}

private final class ClickableTitle: NSTextField {
    override var needsPanelToBecomeKey: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
func positionNoteCaret(for event: NSEvent) {
    guard let window = event.window, let root = window.contentView,
          let hit = root.hitTest(root.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow) else { return }
    let editor: NSTextView
    if let field = hit as? ClickableTitle, field.isEditable, field.isEnabled {
        guard window.makeFirstResponder(field), let active = field.currentEditor() as? NSTextView else { return }
        editor = active
    } else if let text = hit as? NSTextView, text is CrazyNoteTextView || text.isFieldEditor {
        editor = text
    } else {
        return
    }
    guard editor.isEditable, !editor.hasMarkedText() else { return }
    let point = editor.convert(event.locationInWindow, from: nil)
    let index = editor.characterIndexForInsertion(at: point)
    guard index != NSNotFound, index <= (editor.string as NSString).length else { return }
    NSAnimationContext.runAnimationGroup { context in
        context.duration = 0
        context.allowsImplicitAnimation = false
        editor.setSelectedRange(NSRange(location: index, length: 0))
        if window.firstResponder !== editor { window.makeFirstResponder(editor) }
    }
}

private struct NoteTextView: NSViewRepresentable {
    @Binding var text: String
    let font: NSFont
    let color: NSColor
    let focusRequest: Int?

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder

        let field = CrazyNoteTextView()
        field.drawsBackground = false
        field.isRichText = false
        field.importsGraphics = false
        field.allowsUndo = true
        field.isVerticallyResizable = true
        field.autoresizingMask = [.width]
        field.textContainerInset = .zero
        field.textContainer?.lineFragmentPadding = 0
        field.textContainer?.widthTracksTextView = true
        field.textColor = color
        field.insertionPointColor = color
        field.setAccessibilityLabel("Note body")
        field.setAccessibilityIdentifier("note-body")
        field.delegate = context.coordinator
        scroll.documentView = field
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let field = scroll.documentView as? NSTextView else { return }
        let coordinator = context.coordinator
        coordinator.text = $text
        let textChanged = field.string != text
        if textChanged {
            let selection = field.selectedRange()
            field.string = text
            if NSMaxRange(selection) <= (text as NSString).length { field.setSelectedRange(selection) }
        }
        let fontChanged = field.font != font
        if fontChanged { field.font = font }
        if field.textColor != color {
            field.textColor = color
            field.insertionPointColor = color
        }
        Self.applyTracking(to: field, updateStorage: textChanged || fontChanged)
        if let focusRequest, coordinator.lastFocusRequest != focusRequest {
            coordinator.lastFocusRequest = focusRequest
            DispatchQueue.main.async { [weak field] in
                guard let field, let window = field.window, window.isKeyWindow,
                      window.firstResponder === window || window.firstResponder == nil else { return }
                window.makeFirstResponder(field)
            }
        }
    }

    private static func applyTracking(to field: NSTextView, updateStorage: Bool) {
        let spacing = NSNumber(value: Double(CrazyNotesType.letterSpacing))
        if updateStorage, let storage = field.textStorage, storage.length > 0 {
            storage.addAttribute(.tracking, value: spacing, range: NSRange(location: 0, length: storage.length))
        }
        if field.typingAttributes[.tracking] as? NSNumber != spacing {
            field.typingAttributes[.tracking] = spacing
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        var lastFocusRequest: Int?

        init(text: Binding<String>) { self.text = text }

        func textDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextView else { return }
            NoteTextView.applyTracking(to: field, updateStorage: false)
            text.wrappedValue = field.string
        }
    }
}

private final class CrazyNoteTextView: NSTextView {
    override var needsPanelToBecomeKey: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        let input = (string as? NSAttributedString)?.string ?? (string as? String)
        let caret = selectedRange()
        let range = replacementRange.location == NSNotFound ? caret : replacementRange
        // Only expand a typed space immediately after a lone asterisk on this line.
        if input == " ", !hasMarkedText(), selectedRanges.count == 1, range == caret,
           range.length == 0, range.location != NSNotFound, range.location > 0 {
            let text = self.string as NSString
            let star = range.location - 1
            if star < text.length, text.character(at: star) == 0x2A {
                var start = 0, end = 0
                text.getLineStart(&start, end: nil, contentsEnd: &end, for: NSRange(location: star, length: 1))
                if start == star, end == range.location {
                    super.insertText("• ", replacementRange: NSRange(location: star, length: 1))
                    return
                }
            }
        }
        super.insertText(string, replacementRange: replacementRange)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let panel = window as? NotePanel else { return }
        panel.initialFirstResponder = self
        if panel.isKeyWindow, panel.firstResponder === panel || panel.firstResponder == nil {
            panel.makeFirstResponder(self)
        }
    }
}

@MainActor
@Observable
final class FloatingNoteState {
    var pinned = true
    var showsWarning = false
    var skipFutureWarnings = false
    var focusRequest = 0
    var turnOffLockRequest = 0
    var concealed = false
}

struct FloatingNoteView: View {
    let library: CrazyNotesLibrary
    let noteID: UUID
    let settings: SettingsModel
    @Bindable var state: FloatingNoteState
    let close: () -> Void
    let updatePin: () -> Void
    let returnToLibrary: () -> Void
    let returnAllToLibrary: () -> Void
    let discard: () -> Void
    let move: (NoteDragUpdate) -> Void
    @State private var pickup = 0

    private static let buttonSize: CGFloat = 34
    private static let buttonSpacing: CGFloat = 8
    private static let sidePadding: CGFloat = 10
    private static let topPadding: CGFloat = 7
    private static let editorPadding: CGFloat = 21
    static let secondRow = buttonSize + buttonSpacing
    private static let immediateDragHeight: CGFloat = topPadding * 2 + buttonSize + secondRow + editorPadding

    static func coversControl(x: CGFloat, top: CGFloat, width: CGFloat) -> Bool {
        if (topPadding + secondRow...topPadding + secondRow + buttonSize).contains(top) {
            let right = width - sidePadding - secondRow
            return (right - buttonSize...right).contains(x)
        }
        guard top >= topPadding, top <= topPadding + buttonSize else { return false }
        let rightGroup = 3 * buttonSize + 2 * buttonSpacing
        return (sidePadding...sidePadding + buttonSize).contains(x)
            || (width - sidePadding - rightGroup...width - sidePadding).contains(x)
    }

    var body: some View {
        if let note = library.note(noteID) {
            VStack(spacing: 0) {
                GlassEffectContainer {
                    HStack(alignment: .top, spacing: Self.buttonSpacing) {
                        GlassIcon(symbol: "xmark", label: "Close note", action: close)
                            .accessibilityIdentifier("close-note")
                        Spacer()
                        GlassIcon(symbol: NoteProtectionIcon.symbol(note.isProtected),
                                  label: NoteProtectionIcon.label(note.isProtected),
                                  action: { toggleLock(note) },
                                  symbolColor: NoteProtectionIcon.color(note.isProtected),
                                  glassTint: NoteProtectionIcon.glassTint(note.isProtected))
                            .accessibilityIdentifier("lock-note")
                            .accessibilityValue(NoteProtectionIcon.value(note.isProtected))
                        VStack(spacing: Self.buttonSpacing) {
                            GlassIcon(symbol: "", label: "Return to app", action: returnToLibrary, rockets: 1)
                                .accessibilityIdentifier("return-note")
                            GlassIcon(symbol: "", label: "Return all notes to Dock", action: returnAllToLibrary, rockets: 3)
                                .accessibilityIdentifier("return-all-notes")
                        }
                        GlassIcon(symbol: state.pinned ? "pin.fill" : "pin",
                                  label: state.pinned ? "Unpin note" : "Pin note",
                                  action: { state.pinned.toggle(); updatePin() },
                                  highlighted: state.pinned)
                            .accessibilityIdentifier("pin-note")
                    }
                    .padding(.horizontal, Self.sidePadding)
                    .padding(.vertical, Self.topPadding)
                }
                NoteEditor(library: library, note: note, focusRequest: state.focusRequest,
                           turnOffLockRequest: state.turnOffLockRequest, titleSize: 26)
                    .padding(Self.editorPadding)
                if let error = library.storageError {
                    Text(error).crazyNotesFont(15).padding(12)
                }
            }
            .disabled(state.showsWarning)
            .accessibilityHidden(state.showsWarning || state.concealed)
            .overlay {
                if state.showsWarning { closeWarning }
            }
            .background {
                RoundedRectangle(cornerRadius: 18).fill(note.paper.color.gradient)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.50))
                    .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .environment(\.colorScheme, .light)
            .tracking(CrazyNotesType.letterSpacing)
            .modifier(NotePickupEffect(pickup: pickup))
            .background {
                NotePickupArea(available: !state.showsWarning && !state.concealed,
                               hapticsEnabled: settings.hapticsEnabled, excludesFloatingControls: true,
                               immediateDragHeight: Self.immediateDragHeight) { update in
                    if update.pickedUp { pickup += 1 }
                    move(update)
                }
            }
            .padding(8)
            .environment(\.crazyNotesTextSize, settings.textSize)
        }
    }

    private func toggleLock(_ note: CrazyNote) {
        if note.isProtected {
            state.turnOffLockRequest += 1
        } else {
            library.setProtection(noteID, enabled: true)
        }
    }

    private var closeWarning: some View {
        ZStack {
            Rectangle().fill(paperInk.opacity(0.13))
            VStack(spacing: 11) {
                Text("Delete untitled note?")
                    .crazyNotesFont(24)
                Text("Closing an untitled note will delete it.")
                    .crazyNotesFont(16)
                Toggle("Don’t show this warning again", isOn: $state.skipFutureWarnings)
                    .toggleStyle(.checkbox)
                    .accessibilityIdentifier("skip-untitled-warning")
                    .padding(.vertical, 3)
                HStack(spacing: 10) {
                    Button {
                        state.showsWarning = false
                        state.skipFutureWarnings = false
                        state.focusRequest += 1
                    } label: {
                        Text("Cancel").frame(width: 104, height: 29)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .keyboardShortcut(.cancelAction)
                    Button(role: .destructive, action: discard) {
                        Text("Delete")
                            .foregroundStyle(Color(red: 0.45, green: 0.19, blue: 0.18))
                            .frame(width: 104, height: 29)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.tint(.pink.opacity(0.26)).interactive(), in: .capsule)
                    .accessibilityIdentifier("delete-untitled")
                }
            }
            .foregroundStyle(paperInk)
            .crazyNotesFont(16)
            .multilineTextAlignment(.center)
            .padding(20)
            .background(.white.opacity(0.32), in: .rect(cornerRadius: 18))
            .glassEffect(.regular, in: .rect(cornerRadius: 18))
            .shadow(color: .black.opacity(0.18), radius: 19, y: 12)
            .padding(17)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("untitled-warning")
        }
    }
}
