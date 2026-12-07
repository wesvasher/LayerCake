import SwiftUI

/// The colors the canvas can be, behind every frame.
enum CanvasBackground {
    /// Blacks, greys and whites, darkest first. Figma's dark and light canvas greys are among them.
    static let swatches: [Color.Resolved] = [
        0x000000, 0x141414, 0x1E1E1E, 0x2C2C2C, 0x3D3D3D, 0x555555,
        0x808080, 0xA6A6A6, 0xC8C8C8, 0xE5E5E5, 0xF5F5F5, 0xFFFFFF,
    ].map(resolved(hex:))

    /// The canvas color to draw: the page's own, or the app's light or dark grey.
    static func color(_ background: Color.Resolved?) -> Color {
        background.map { Color($0) } ?? Color(nsColor: .underPageBackgroundColor)
    }

    /// Light or dark, to match a canvas of this color, so frame names on it stay readable.
    /// Nil for the app's own grey, which already follows light and dark mode.
    static func colorScheme(for background: Color.Resolved?) -> ColorScheme? {
        guard let background, let srgb = NSColor(Color(background)).usingColorSpace(.sRGB) else { return nil }
        let brightness = 0.2126 * srgb.redComponent + 0.7152 * srgb.greenComponent + 0.0722 * srgb.blueComponent
        return brightness < 0.5 ? .dark : .light
    }

    /// An sRGB color from its hex code.
    static func resolved(hex: Int) -> Color.Resolved {
        Color(.sRGB,
              red: Double((hex >> 16) & 0xFF) / 255,
              green: Double((hex >> 8) & 0xFF) / 255,
              blue: Double(hex & 0xFF) / 255)
            .resolve(in: EnvironmentValues())
    }
}

/// The Design panel's canvas colors: a grid of black, grey and white swatches, and Auto
/// for the app's own grey, which follows light and dark mode.
struct CanvasBackgroundPicker: View {
    @Binding var selection: Color.Resolved?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: InspectorMetrics.spacing), count: 6)

    var body: some View {
        VStack(alignment: .leading, spacing: InspectorMetrics.spacing) {
            InspectorRow {
                LazyVGrid(columns: columns, spacing: InspectorMetrics.spacing) {
                    ForEach(CanvasBackground.swatches, id: \.self) { color in
                        swatch(color)
                    }
                }
            }
            .frame(height: InspectorMetrics.rowHeight * 2 + InspectorMetrics.spacing)
            InspectorRow {
                autoButton
            }
        }
    }

    private func swatch(_ color: Color.Resolved) -> some View {
        let isSelected = selection == color
        return Button {
            selection = color
        } label: {
            RoundedRectangle(cornerRadius: InspectorMetrics.boxRadius)
                .fill(Color(color))
                .overlay {
                    RoundedRectangle(cornerRadius: InspectorMetrics.boxRadius)
                        .strokeBorder(Color.primary.opacity(0.15))
                }
                .padding(isSelected ? 3 : 0)
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: InspectorMetrics.boxRadius + 2)
                            .strokeBorder(Color.accentColor, lineWidth: 2)
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("#\(ColorBox.hex(Color(color)))")
        .accessibilityLabel("Canvas color \(ColorBox.hex(Color(color)))")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The app's own grey: light in light mode, dark in dark mode.
    private var autoButton: some View {
        let isSelected = selection == nil
        return Button {
            selection = nil
        } label: {
            HStack(spacing: 0) {
                // Half light, half dark.
                HStack(spacing: 0) {
                    Color(white: 0.93)
                    Color(white: 0.18)
                }
                .frame(width: 14, height: 14)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(Color.primary.opacity(0.2)) }
                .frame(width: InspectorMetrics.labelSlot + 4, alignment: .leading)
                Text("Auto")
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                }
            }
            .inspectorBox()
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: InspectorMetrics.boxRadius)
                        .strokeBorder(Color.accentColor, lineWidth: 1.5)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Match light and dark mode")
    }
}
