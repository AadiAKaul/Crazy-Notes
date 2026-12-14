import AppKit
import SwiftUI

struct NoteBodyStyle: Codable, Equatable {
    static let sizes = 8...96
    var family = "Monoid"
    var points = 18
    var bold = false
    private(set) var inkColor: RGB?

    struct RGB: Codable, Equatable {
        let red: Double
        let green: Double
        let blue: Double
    }

    var color: Color {
        get {
            guard let inkColor else { return paperInk }
            return Color(.sRGB, red: inkColor.red, green: inkColor.green, blue: inkColor.blue)
        }
        set {
            guard let rgb = NSColor(newValue).usingColorSpace(.sRGB) else { return }
            inkColor = RGB(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent)
        }
    }

    @MainActor
    func font(at scale: NoteTextSize) -> NSFont {
        let size = scale.scaled(CGFloat(min(max(points, Self.sizes.lowerBound), Self.sizes.upperBound)))
        if family != "Monoid", let base = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size) {
            return bold ? NSFontManager.shared.convert(base, toHaveTrait: .boldFontMask) : base
        }
        // A synced note may specify a font that is unavailable on this Mac.
        return NSFont(name: bold ? "Monoid-Bold" : CrazyNotesType.postScriptName, size: size)
            ?? .systemFont(ofSize: size, weight: bold ? .bold : .regular)
    }
}

struct NoteFormatBar: View {
    @Binding var style: NoteBodyStyle
    private static let families = NSFontManager.shared.availableFontFamilies
        .filter { !$0.hasPrefix(".") && $0 != "Monoid" }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }

    var body: some View {
        HStack(spacing: 8) {
            Picker("Font", selection: $style.family) {
                Text("Monoid").tag("Monoid")
                if style.family != "Monoid", !Self.families.contains(style.family) {
                    Text("\(style.family) (unavailable)").tag(style.family)
                }
                Divider()
                ForEach(Self.families, id: \.self) { name in Text(name).tag(name) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(minWidth: 80, maxWidth: 176)
            .help("Font for the entire note body")

            HStack(spacing: 3) {
                TextField("Font size", value: Binding(
                    get: { style.points },
                    set: { style.points = min(max($0, NoteBodyStyle.sizes.lowerBound), NoteBodyStyle.sizes.upperBound) }
                ), format: .number.grouping(.never))
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.center)
                .frame(width: 42)
                .help("Base size in points, scaled by Appearance settings")
                Stepper("Font size", value: $style.points, in: NoteBodyStyle.sizes)
                    .labelsHidden()
            }

            Toggle(isOn: $style.bold) {
                Label("Bold", systemImage: "bold").labelStyle(.iconOnly)
            }
            .toggleStyle(.button)
            .help("Bold")

            ColorPicker("Text color", selection: $style.color, supportsOpacity: false)
                .labelsHidden()
                .help("Text color")

            Button {
                style = NoteBodyStyle()
            } label: {
                Label("Reset Formatting", systemImage: "arrow.counterclockwise").labelStyle(.iconOnly)
            }
            .help("Reset Formatting")
        }
        .crazyNotesFont(13)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .glassEffect(.regular, in: .capsule)
    }
}
