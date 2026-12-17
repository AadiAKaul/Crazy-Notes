import AppKit
import CoreText
import SwiftUI

enum CrazyNotesType {
    static let postScriptName = "Monoid-Regular"
    static let logoPostScriptName = "SuperMellow-Regular"
    static let letterSpacing: CGFloat = 0.22

    static func register() {
        let resources = [
            logoPostScriptName,
            "MonoidRegular-lxnB0",
            "MonoidBold-1jwXB",
            "MonoidOblique-R9VX6",
            "MonoidRetina-nA8Y0"
        ]
        for name in resources {
            guard let file = Bundle.main.url(forResource: name, withExtension: "ttf") else { continue }
            CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
        }
    }

    static func native(_ size: CGFloat) -> NSFont {
        NSFont(name: postScriptName, size: size) ?? .systemFont(ofSize: size)
    }
}

extension EnvironmentValues {
    @Entry var crazyNotesTextSize: NoteTextSize = .regular
}

extension View {
    func crazyNotesFont(_ baseSize: CGFloat) -> some View {
        modifier(CrazyNotesFont(baseSize: baseSize))
    }
}

private struct CrazyNotesFont: ViewModifier {
    @Environment(\.crazyNotesTextSize) private var textSize
    let baseSize: CGFloat

    func body(content: Content) -> some View {
        content.font(.custom(CrazyNotesType.postScriptName, size: textSize.scaled(baseSize)))
    }
}

struct CrazyNotesWordmark: View {
    private static let title = "Crazy Notes"
    private static let artwork: (letters: [Path], size: CGSize) = {
        let font = CTFontCreateWithName(CrazyNotesType.logoPostScriptName as CFString, 25, nil)
        var letters: [CGPath] = []
        var x: CGFloat = 2

        for scalar in title.unicodeScalars {
            var character = UniChar(scalar.value)
            var glyph = CGGlyph()
            guard CTFontGetGlyphsForCharacters(font, &character, &glyph, 1) else { continue }
            var transform = CGAffineTransform(translationX: x, y: 0)
            if !scalar.properties.isWhitespace, let path = CTFontCreatePathForGlyph(font, glyph, &transform) {
                letters.append(path)
            }
            var advance = CGSize.zero
            CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &advance, 1)
            x += advance.width + (scalar.properties.isWhitespace ? 0 : 0.8 + CrazyNotesType.letterSpacing)
        }

        let bounds = letters.reduce(CGRect.null) { $0.union($1.boundingBoxOfPath) }
        guard !bounds.isNull else { return ([], .zero) }
        var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: bounds.maxY + 2)
        let paths = letters.compactMap { $0.copy(using: &flip) }.map { Path($0) }
        return (paths, CGSize(width: ceil(x + 2), height: ceil(bounds.height + 4)))
    }()

    var body: some View {
        Canvas { context, size in
            guard Self.artwork.size.width > 0 else { return }
            var context = context
            let scale = min(1, size.width / Self.artwork.size.width)
            context.translateBy(x: 0, y: (size.height - Self.artwork.size.height * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            for (letter, paper) in zip(Self.artwork.letters, Paper.allCases) {
                context.fill(letter, with: .color(paper.color))
                context.stroke(letter, with: .color(paperInk), style: StrokeStyle(lineWidth: 1.35, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(idealWidth: Self.artwork.size.width, maxWidth: Self.artwork.size.width)
        .frame(height: Self.artwork.size.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.title)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("crazynotes-wordmark")
    }
}

struct WindowDragArea: NSViewRepresentable {
    var zoom = false

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) { view.allowsZoom = zoom }

    final class DragView: NSView {
        var allowsZoom = false
        private var dragStart: (cursor: CGPoint, window: CGPoint)?

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            if allowsZoom, let window {
                let pointInWindow = convert(convert(point, from: superview), to: nil)
                let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
                for type in buttons {
                    if let button = window.standardWindowButton(type), !button.isHiddenOrHasHiddenAncestor,
                       button.convert(button.bounds, to: nil).contains(pointInWindow) { return nil }
                }
            }
            return super.hitTest(point)
        }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            if allowsZoom && event.clickCount == 2 {
                dragStart = nil
                window.zoom(nil)
                return
            }
            dragStart = (window.convertPoint(toScreen: event.locationInWindow), window.frame.origin)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window, let dragStart else { return }
            let cursor = window.convertPoint(toScreen: event.locationInWindow)
            window.setFrameOrigin(CGPoint(x: dragStart.window.x + cursor.x - dragStart.cursor.x,
                                         y: dragStart.window.y + cursor.y - dragStart.cursor.y))
        }

        override func mouseUp(with event: NSEvent) { dragStart = nil }
    }
}

struct NoteDragUpdate {
    let point: CGPoint
    let translation: CGSize
    let anchor: CGPoint
    let isOutside: Bool
    let pickedUp: Bool
    let ended: Bool
}

// Use AppKit coordinates (positive Y points up) for both the library and floating panels.
struct NoteResizeTarget {
    let frame: CGRect
    let limits: CGRect
    let minimum: CGSize
    let apply: (CGRect) -> Void

    @MainActor
    static func floating(_ window: NSWindow) -> Self {
        let frame = window.frame
        let limits = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? frame
        let minimum = window.frameRect(forContentRect: CGRect(origin: .zero, size: window.contentMinSize)).size
        return Self(frame: frame, limits: limits.union(frame), minimum: minimum) { [weak window] rect in
            window?.setFrame(rect, display: true)
        }
    }

    func resize(from corner: NSCursor.FrameResizePosition, by delta: CGPoint) {
        let left = corner == .topLeft || corner == .bottomLeft
        let bottom = corner == .bottomLeft || corner == .bottomRight
        let maxWidth = left ? frame.maxX - limits.minX : limits.maxX - frame.minX
        let maxHeight = bottom ? frame.maxY - limits.minY : limits.maxY - frame.minY
        let width = min(maxWidth, max(minimum.width, frame.width + (left ? -delta.x : delta.x)))
        let height = min(maxHeight, max(minimum.height, frame.height + (bottom ? -delta.y : delta.y)))
        apply(CGRect(x: left ? frame.maxX - width : frame.minX,
                     y: bottom ? frame.maxY - height : frame.minY, width: width, height: height))
    }
}

struct NotePickupArea: NSViewRepresentable {
    var available = true
    let hapticsEnabled: Bool
    var excludesFloatingControls = false
    var immediateDragHeight: CGFloat = 0
    let resizeTarget: (NSWindow) -> NoteResizeTarget
    let track: (NoteDragUpdate) -> Void

    func makeNSView(context: Context) -> TrackingView { TrackingView() }
    func updateNSView(_ view: TrackingView, context: Context) {
        view.available = available
        view.hapticsEnabled = hapticsEnabled
        view.excludesFloatingControls = excludesFloatingControls
        view.immediateDragHeight = immediateDragHeight
        view.resizeTarget = resizeTarget
        view.track = track
    }

    final class TrackingView: NSView, NSGestureRecognizerDelegate {
        var track: ((NoteDragUpdate) -> Void)?
        var available = true {
            didSet {
                if available != oldValue { window?.invalidateCursorRects(for: self) }
            }
        }
        var hapticsEnabled = true
        var excludesFloatingControls = false
        var immediateDragHeight: CGFloat = 0
        var resizeTarget: ((NSWindow) -> NoteResizeTarget)?
        private var resizing: (corner: NSCursor.FrameResizePosition, target: NoteResizeTarget)?
        private weak var host: NSView?
        private var anchor = CGPoint(x: 0.5, y: 0.5)
        private var detached = false
        private lazy var pressGesture: PickupRecognizer = {
            let gesture = PickupRecognizer(target: self, action: #selector(update(_:)))
            gesture.minimumPressDuration = 1
            gesture.allowableMovement = 6
            gesture.delegate = self
            return gesture
        }()
        private lazy var immediateGesture: ImmediatePickupRecognizer = {
            let gesture = ImmediatePickupRecognizer(target: self, action: #selector(update(_:)))
            gesture.delegate = self
            return gesture
        }()

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        // Keep the top handles clear of the close and pin buttons.
        private var corners: [(NSCursor.FrameResizePosition, CGRect)] {
            let width: CGFloat = excludesFloatingControls ? FloatingNoteView.sidePadding : 20
            var regions: [(NSCursor.FrameResizePosition, CGRect)] = [
                (.topLeft, CGRect(x: 0, y: bounds.height - 20, width: width, height: 20)),
                (.topRight, CGRect(x: bounds.width - width, y: bounds.height - 20, width: width, height: 20)),
                (.bottomLeft, CGRect(x: 0, y: 0, width: 20, height: 20)),
                (.bottomRight, CGRect(x: bounds.width - 20, y: 0, width: 20, height: 20))
            ]
            if excludesFloatingControls {
                let height = FloatingNoteView.topPadding
                regions.append((.topLeft, CGRect(x: width, y: bounds.height - height, width: 20 - width, height: height)))
                regions.append((.topRight, CGRect(x: bounds.width - 20, y: bounds.height - height, width: 20 - width, height: height)))
            }
            return regions
        }

        override func resetCursorRects() {
            super.resetCursorRects()
            guard available else { return }
            for (corner, rect) in corners {
                addCursorRect(rect, cursor: .frameResize(position: corner, directions: .all))
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if window !== newWindow {
                resizing = nil
                host?.removeGestureRecognizer(pressGesture)
                host?.removeGestureRecognizer(immediateGesture)
                host = nil
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Attach to the common ancestor of the paper and its native text editor.
            DispatchQueue.main.async { [weak self] in
                guard let self, let content = window?.contentView, host !== content else { return }
                content.addGestureRecognizer(pressGesture)
                content.addGestureRecognizer(immediateGesture)
                host = content
            }
        }

        func gestureRecognizer(_ gestureRecognizer: NSGestureRecognizer,
                               shouldAttemptToRecognizeWith event: NSEvent) -> Bool {
            guard available, event.type == .leftMouseDown, event.clickCount == 1,
                  event.modifierFlags.intersection([.control, .shift, .command, .option]).isEmpty else { return false }
            let local = convert(event.locationInWindow, from: nil)
            guard bounds.contains(local) else { return false }
            let top = bounds.maxY - local.y
            if excludesFloatingControls, FloatingNoteView.coversControl(x: local.x, top: top, width: bounds.width) {
                return false
            }
            if let (corner, _) = corners.first(where: { $0.1.contains(local) }) {
                guard gestureRecognizer === immediateGesture, let window,
                      let target = resizeTarget?(window) else { return false }
                // Snapshot the initial frame once, even as SwiftUI redraws during the drag.
                resizing = (corner, target)
                return true
            }
            resizing = nil
            let wantsImmediate = top < immediateDragHeight
            if gestureRecognizer === immediateGesture, !wantsImmediate { return false }
            if gestureRecognizer === pressGesture, wantsImmediate { return false }
            anchor = CGPoint(x: local.x / bounds.width, y: top / bounds.height)
            detached = false
            return true
        }

        @objc private func update(_ gesture: NSGestureRecognizer) {
            guard let window, let tracked = gesture as? ScreenPointGesture,
                  let start = tracked.start, let point = tracked.point else { return }
            let pickedUp = gesture.state == .began
            let ended = gesture.state == .ended || gesture.state == .cancelled
            if let resizing {
                if !pickedUp {
                    resizing.target.resize(from: resizing.corner,
                                           by: CGPoint(x: point.x - start.x, y: point.y - start.y))
                }
                if ended { self.resizing = nil }
                return
            }
            let offset = CGSize(width: point.x - start.x, height: start.y - point.y)
            if pickedUp, hapticsEnabled {
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            }
            if !window.frame.contains(point), hypot(offset.width, offset.height) >= 6 { detached = true }
            track?(NoteDragUpdate(point: point, translation: offset, anchor: anchor,
                                  isOutside: detached, pickedUp: pickedUp, ended: ended))
        }
    }
}

private protocol ScreenPointGesture: AnyObject {
    var start: CGPoint? { get }
    var point: CGPoint? { get }
}

private final class PickupRecognizer: NSPressGestureRecognizer, ScreenPointGesture {
    private(set) var start: CGPoint?
    private(set) var point: CGPoint?

    override func mouseDown(with event: NSEvent) {
        // NSPressGestureRecognizer delays the editor's mouseDown until the hold fails.
        // Place the caret now using the original click, before the pointer can move.
        positionNoteCaret(for: event)
        // Keep the pointer in screen coordinates as the note window moves beneath it.
        start = event.cgEvent?.unflippedLocation ?? NSEvent.mouseLocation
        point = start
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        point = event.cgEvent?.unflippedLocation ?? NSEvent.mouseLocation
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        point = event.cgEvent?.unflippedLocation ?? NSEvent.mouseLocation
        super.mouseUp(with: event)
    }
}

private final class ImmediatePickupRecognizer: NSGestureRecognizer, ScreenPointGesture {
    private(set) var start: CGPoint?
    private(set) var point: CGPoint?

    override func mouseDown(with event: NSEvent) {
        start = event.cgEvent?.unflippedLocation ?? NSEvent.mouseLocation
        point = start
        super.mouseDown(with: event)
        state = .began
    }

    override func mouseDragged(with event: NSEvent) {
        guard state == .began || state == .changed else { return }
        point = event.cgEvent?.unflippedLocation ?? NSEvent.mouseLocation
        super.mouseDragged(with: event)
        state = .changed
    }

    override func mouseUp(with event: NSEvent) {
        guard state == .began || state == .changed else { return }
        point = event.cgEvent?.unflippedLocation ?? NSEvent.mouseLocation
        super.mouseUp(with: event)
        state = .ended
    }

    override func reset() {
        start = nil
        point = nil
        super.reset()
    }
}

struct NotePickupEffect: ViewModifier {
    let pickup: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let animate = !reduceMotion
        return content.keyframeAnimator(initialValue: CGFloat(1), trigger: pickup) { view, scale in
            view.scaleEffect(animate ? scale : 1)
        } keyframes: { _ in
            CubicKeyframe(1.035, duration: 0.10)
            CubicKeyframe(1, duration: 0.17)
        }
    }
}

struct FloatNoteGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        var outline = Path()
        outline.addRoundedRect(in: CGRect(x: 1, y: 9, width: 10, height: 8), cornerSize: CGSize(width: 1.5, height: 1.5))
        outline.addRoundedRect(in: CGRect(x: 16, y: 1, width: 6, height: 6), cornerSize: CGSize(width: 1, height: 1))
        outline.move(to: CGPoint(x: 13.5, y: 15))
        outline.addQuadCurve(to: CGPoint(x: 19, y: 9.5), control: CGPoint(x: 19, y: 15))
        outline.move(to: CGPoint(x: 16.8, y: 11.6))
        outline.addLine(to: CGPoint(x: 19, y: 9.4))
        outline.addLine(to: CGPoint(x: 21.2, y: 11.6))
        return outline.applying(CGAffineTransform(scaleX: rect.width / 23, y: rect.height / 19))
    }
}

@MainActor
final class NoteCardSource {
    weak var view: NSView?
    var noteID: UUID?

    func frame(for id: UUID) -> NoteFlight.Source? {
        guard id == noteID, let view else { return nil }
        return NoteFlight.source(of: view)
    }
}

struct NoteCardCapture: NSViewRepresentable {
    let source: NoteCardSource
    let noteID: UUID

    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        source.view = view
        source.noteID = noteID
    }
}
