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
    var usesRocket = false
    var symbolColor: Color?
    var glassTint: Color?

    var body: some View {
        Button(action: action) {
            Group {
                if usesRocket {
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
                    TextField("Note title", text: title, prompt: Text("Optional title…").foregroundStyle(paperInk.opacity(0.43)))
                        .textFieldStyle(.plain)
                        .accessibilityIdentifier("note-title")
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
                ZStack(alignment: .topLeading) {
                    if note.text.isEmpty {
                        Text("Write something…")
                            .crazyNotesFont(note.textSize.points)
                            .foregroundStyle(paperInk.opacity(0.40))
                            .padding(.top, 1)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    if drawingCopy {
                        Text(note.text)
                            .crazyNotesFont(note.textSize.points)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .clipped()
                    } else {
                        NoteTextView(text: bodyText, size: textSize.scaled(note.textSize.points), focusRequest: focusRequest)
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

private struct NoteTextView: NSViewRepresentable {
    @Binding var text: String
    let size: CGFloat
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
        field.textColor = NSColor(paperInk)
        field.insertionPointColor = NSColor(paperInk)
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
        let font = CrazyNotesType.native(size)
        let fontChanged = field.font != font
        if fontChanged { field.font = font }
        Self.applyTracking(to: field, updateStorage: textChanged || fontChanged)
        if let focusRequest, coordinator.lastFocusRequest != focusRequest {
            coordinator.lastFocusRequest = focusRequest
            DispatchQueue.main.async { [weak field] in
                guard let field, let window = field.window, window.isKeyWindow else { return }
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

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let panel = window as? NotePanel else { return }
        panel.initialFirstResponder = self
        if panel.isKeyWindow { panel.makeFirstResponder(self) }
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
    let discard: () -> Void
    let move: (NoteDragUpdate) -> Void
    @State private var pickup = 0

    private static let buttonSize: CGFloat = 34
    private static let buttonSpacing: CGFloat = 8
    private static let sidePadding: CGFloat = 10
    private static let topPadding: CGFloat = 7
    private static let editorPadding: CGFloat = 21
    private static let immediateDragHeight: CGFloat = topPadding * 2 + buttonSize + editorPadding

    static func coversControl(x: CGFloat, top: CGFloat, width: CGFloat) -> Bool {
        guard top >= topPadding, top <= topPadding + buttonSize else { return false }
        let rightGroup = 3 * buttonSize + 2 * buttonSpacing
        return (sidePadding...sidePadding + buttonSize).contains(x)
            || (width - sidePadding - rightGroup...width - sidePadding).contains(x)
    }

    var body: some View {
        if let note = library.note(noteID) {
            VStack(spacing: 0) {
                GlassEffectContainer {
                    HStack(spacing: Self.buttonSpacing) {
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
                        GlassIcon(symbol: "", label: "Return to app", action: returnToLibrary, usesRocket: true)
                            .accessibilityIdentifier("return-note")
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
