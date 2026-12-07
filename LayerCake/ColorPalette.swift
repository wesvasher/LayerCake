import AppKit
import SwiftUI

/// A color as hue, saturation, brightness and opacity, each 0…1, as the color picker
/// edits it. Kept apart from `Color` so a gray keeps its hue while it's dragged through.
struct HSBColor: Equatable {
    var hue: Double
    var saturation: Double
    var brightness: Double
    var alpha: Double = 1

    init(hue: Double, saturation: Double, brightness: Double, alpha: Double = 1) {
        self.hue = hue
        self.saturation = saturation
        self.brightness = brightness
        self.alpha = alpha
    }

    /// From sRGB components, each 0…1. A gray takes `hue`, since it has none of its own.
    init(red: Double, green: Double, blue: Double, alpha: Double = 1, hue fallbackHue: Double = 0) {
        let maxC = max(red, green, blue), minC = min(red, green, blue)
        let delta = maxC - minC
        var h = fallbackHue
        if delta > 0.000001 {
            if maxC == red {
                h = ((green - blue) / delta).truncatingRemainder(dividingBy: 6)
            } else if maxC == green {
                h = (blue - red) / delta + 2
            } else {
                h = (red - green) / delta + 4
            }
            h /= 6
            if h < 0 { h += 1 }
        }
        self.init(hue: h, saturation: maxC > 0 ? delta / maxC : 0, brightness: maxC, alpha: alpha)
    }

    /// From a SwiftUI color, by way of sRGB. Nil if it can't be read as one.
    init?(_ color: Color, hue fallbackHue: Double = 0) {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        self.init(red: c.redComponent, green: c.greenComponent, blue: c.blueComponent,
                  alpha: c.alphaComponent, hue: fallbackHue)
    }

    /// Its sRGB red, green and blue, each 0…1.
    var rgb: (red: Double, green: Double, blue: Double) {
        let h = (hue.truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1) * 6
        let c = brightness * saturation
        let x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
        let m = brightness - c
        let (r, g, b): (Double, Double, Double)
        switch Int(h) {
        case 0: (r, g, b) = (c, x, 0)
        case 1: (r, g, b) = (x, c, 0)
        case 2: (r, g, b) = (0, c, x)
        case 3: (r, g, b) = (0, x, c)
        case 4: (r, g, b) = (x, 0, c)
        default: (r, g, b) = (c, 0, x)
        }
        return (r + m, g + m, b + m)
    }

    var color: Color {
        let (r, g, b) = rgb
        return Color(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }

    /// The same hue at full saturation and brightness, for the square's corner.
    var pureHue: Color { HSBColor(hue: hue, saturation: 1, brightness: 1).color }

    /// Its sRGB hex code, like 94A68E.
    var hex: String {
        let (r, g, b) = rgb
        func byte(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "%02X%02X%02X", byte(r), byte(g), byte(b))
    }

    /// The color a hex code names: six digits, or three for short, with or without a #.
    /// Keeps `alpha`, and keeps `hue` for a gray. Nil if it isn't a hex code.
    static func fromHex(_ text: String, alpha: Double = 1, hue: Double = 0) -> HSBColor? {
        var digits = text.trimmingCharacters(in: .whitespaces)
        if digits.hasPrefix("#") { digits.removeFirst() }
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        return HSBColor(red: Double((value >> 16) & 0xFF) / 255,
                        green: Double((value >> 8) & 0xFF) / 255,
                        blue: Double(value & 0xFF) / 255,
                        alpha: alpha, hue: hue)
    }
}

/// How the picker spells a color out underneath, as Figma's menu offers.
/// A color picker like Figma's: a square of saturation across and brightness down for the
/// current hue, a hue slider, an opacity slider, an eyedropper, and the color written out
/// as hex, RGB or HSB with its opacity.
struct ColorPalette: View {
    @Binding var color: Color
    /// What's being edited. Set from `color` when it changes from outside.
    @State private var hsb = HSBColor(hue: 0, saturation: 0, brightness: 0)

    private static let margin: CGFloat = 16

    var body: some View {
        VStack(spacing: 12) {
            SaturationBrightnessSquare(hsb: $hsb)
                .frame(height: 200)
                .padding(.horizontal, -Self.margin)
                .padding(.top, -Self.margin)
            HStack(spacing: 12) {
                Button {
                    NSColorSampler().show { picked in
                        guard let picked, let c = picked.usingColorSpace(.sRGB) else { return }
                        hsb = HSBColor(red: c.redComponent, green: c.greenComponent, blue: c.blueComponent,
                                       alpha: hsb.alpha, hue: hsb.hue)
                    }
                } label: {
                    Image(systemName: "eyedropper")
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Pick a color from the screen")
                VStack(spacing: 10) {
                    ColorSlider(value: $hsb.hue, thumb: hsb.pureHue) {
                        LinearGradient(colors: stride(from: 0.0, through: 1.0, by: 1.0 / 12).map {
                            HSBColor(hue: $0, saturation: 1, brightness: 1).color
                        }, startPoint: .leading, endPoint: .trailing)
                    }
                    .accessibilityLabel("Hue")
                    ColorSlider(value: $hsb.alpha, thumb: hsb.color, checkered: true) {
                        LinearGradient(colors: [hsb.color.opacity(0), HSBColor(hue: hsb.hue, saturation: hsb.saturation,
                                                                               brightness: hsb.brightness).color],
                                       startPoint: .leading, endPoint: .trailing)
                    }
                    .accessibilityLabel("Opacity")
                }
            }
            ColorValueRow(hsb: $hsb)
        }
        .padding(Self.margin)
        // As wide as the `PaletteContainer` around it.
        .frame(maxWidth: .infinity)
        .font(.system(size: InspectorMetrics.fontSize))
        .onAppear { load(color) }
        .onChange(of: color) { _, new in
            // Changes coming back from this picker are already in `hsb`.
            if new != hsb.color { load(new) }
        }
        .onChange(of: hsb) { _, new in
            if new.color != color { color = new.color }
        }
    }

    private func load(_ color: Color) {
        if let read = HSBColor(color, hue: hsb.hue) { hsb = read }
    }
}

/// Saturation across and brightness down, for one hue, with a ring on the current color.
private struct SaturationBrightnessSquare: View {
    @Binding var hsb: HSBColor

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack(alignment: .topLeading) {
                Rectangle().fill(hsb.pureHue)
                LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom)
                ColorThumb(fill: HSBColor(hue: hsb.hue, saturation: hsb.saturation, brightness: hsb.brightness).color)
                    .position(x: hsb.saturation * size.width, y: (1 - hsb.brightness) * size.height)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        hsb.saturation = min(max(value.location.x / max(size.width, 1), 0), 1)
                        hsb.brightness = 1 - min(max(value.location.y / max(size.height, 1), 0), 1)
                    }
            )
        }
        .accessibilityElement()
        .accessibilityLabel("Saturation and brightness")
    }
}

/// A rounded track with a ring that slides along it, for hue or opacity.
private struct ColorSlider<Track: View>: View {
    @Binding var value: Double
    let thumb: Color
    var checkered = false
    @ViewBuilder var track: Track

    private static var height: CGFloat { 12 }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                if checkered {
                    Checkerboard().clipShape(Capsule())
                }
                track.clipShape(Capsule())
                Capsule().strokeBorder(Color.black.opacity(0.1), lineWidth: 0.5)
                ColorThumb(fill: thumb)
                    // The ring's middle stays inside the rounded ends.
                    .position(x: Self.height / 2 + value * (width - Self.height), y: Self.height / 2)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        value = min(max((drag.location.x - Self.height / 2) / max(width - Self.height, 1), 0), 1)
                    }
            )
        }
        .frame(height: Self.height)
        .accessibilityElement()
        .accessibilityValue("\(Int((value * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(value + 0.05, 1)
            case .decrement: value = max(value - 0.05, 0)
            @unknown default: break
            }
        }
    }
}

/// The white ring on the square and the sliders, filled with the color it's on.
private struct ColorThumb: View {
    let fill: Color

    var body: some View {
        Circle()
            .fill(fill)
            .stroke(.white, lineWidth: 3)
            .frame(width: 14, height: 14)
            .shadow(color: .black.opacity(0.35), radius: 1.5, y: 0.5)
            .allowsHitTesting(false)
    }
}

/// Light and darker gray squares, to show through a see-through color.
struct Checkerboard: View {
    var square: CGFloat = 4

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            let columns = Int((size.width / square).rounded(.up)), rows = Int((size.height / square).rounded(.up))
            for row in 0..<rows {
                for column in 0..<columns where (row + column).isMultiple(of: 2) {
                    let rect = CGRect(x: CGFloat(column) * square, y: CGFloat(row) * square, width: square, height: square)
                    context.fill(Path(rect), with: .color(Color(white: 0.8)))
                }
            }
        }
    }
}

/// The color written out under the sliders, every way at once: hex, RGB, HSB and the
/// opacity as a percentage, each group named underneath. Each field takes typing, applied
/// on Return or on leaving it, and the number fields scrub with a middle-button drag sideways.
private struct ColorValueRow: View {
    @Binding var hsb: HSBColor

    var body: some View {
        // One row when there's room; in a narrow palette, hex and opacity above RGB and HSB.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 6) {
                hexGroup
                rgbGroup
                hsbGroup
                opacityGroup
            }
            VStack(spacing: 6) {
                HStack(alignment: .top, spacing: 6) {
                    hexGroup.frame(maxWidth: .infinity)
                    opacityGroup
                }
                HStack(alignment: .top, spacing: 6) {
                    rgbGroup
                    hsbGroup
                }
            }
        }
    }

    private var hexGroup: some View {
        group("Hex") {
            ColorTextField(text: hsb.hex, label: "Hex") { typed in
                HSBColor.fromHex(typed, alpha: hsb.alpha, hue: hsb.hue).map { hsb = $0 }
            }
        }
        .frame(minWidth: 76)
    }

    private var rgbGroup: some View {
        let (r, g, b) = hsb.rgb
        return group("RGB") {
            ForEach(Array([("R", r), ("G", g), ("B", b)].enumerated()), id: \.offset) { index, item in
                numberField(item.0, value: item.1 * 255, range: 0...255) { n in
                    var parts = [r, g, b]
                    parts[index] = n / 255
                    hsb = HSBColor(red: parts[0], green: parts[1], blue: parts[2], alpha: hsb.alpha, hue: hsb.hue)
                }
            }
        }
    }

    private var hsbGroup: some View {
        group("HSB") {
            numberField("H", value: hsb.hue * 360, range: 0...360) { hsb.hue = $0 / 360 }
            numberField("S", value: hsb.saturation * 100, range: 0...100) { hsb.saturation = $0 / 100 }
            numberField("B", value: hsb.brightness * 100, range: 0...100) { hsb.brightness = $0 / 100 }
        }
    }

    private var opacityGroup: some View {
        group("Opacity") {
            ColorTextField(text: "\(Int((hsb.alpha * 100).rounded()))", label: "Opacity") { typed in
                guard let n = Double(typed.replacingOccurrences(of: "%", with: "")) else { return }
                hsb.alpha = min(max(n, 0), 100) / 100
            }
            Text("%").foregroundStyle(.secondary).padding(.trailing, 6)
        }
        .paletteScrub(hsb.alpha * 100, range: 0...100) { hsb.alpha = $0 / 100 }
        .frame(width: 64)
    }

    /// Fields sharing one box, named underneath.
    private func group(_ title: String, @ViewBuilder fields: () -> some View) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 0) { fields() }
                .frame(height: InspectorMetrics.rowHeight)
                .background(IconButtonGroup.fill, in: RoundedRectangle(cornerRadius: InspectorMetrics.boxRadius))
            Text(title)
                .font(.system(size: InspectorMetrics.fontSize - 1))
                .foregroundStyle(.secondary)
        }
    }

    private func numberField(_ label: String, value: Double, range: ClosedRange<Double>,
                             set: @escaping (Double) -> Void) -> some View {
        ColorTextField(text: "\(Int(value.rounded()))", label: label) { typed in
            guard let n = Double(typed) else { return }
            set(min(max(n, range.lowerBound), range.upperBound))
        }
        .paletteScrub(value, range: range, set: set)
        // Room for three digits; narrower and the row moves onto two lines.
        .frame(minWidth: 34)
    }
}

extension View {
    /// Dragging sideways on this field with the middle mouse button changes its number
    /// within `range`, a step per point (a tenth with ⇧). The palette's owner folds the
    /// burst of changes into one undo step, as it does for dragging in the color square.
    func paletteScrub(_ value: Double, range: ClosedRange<Double>, set: @escaping (Double) -> Void) -> some View {
        scrubbable(value: value, minimum: range.lowerBound, maximum: range.upperBound,
                   onBegan: {}, onChanged: { set(Double($0)) }, onEnded: {})
    }
}

/// A plain field in the value row showing `text`, which hands back what's typed on
/// Return or on leaving it, and shows `text` again while not being typed in.
private struct ColorTextField: View {
    let text: String
    let label: String
    var width: CGFloat? = nil
    let commit: (String) -> Void
    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(label, text: $draft)
            .textFieldStyle(.plain)
            .labelsHidden()
            .monospacedDigit()
            .multilineTextAlignment(.leading)
            .focused($isFocused)
            .padding(.horizontal, 6)
            .frame(maxWidth: width ?? .infinity)
            .frame(width: width)
            .onSubmit { commit(draft) }
            .onAppear { draft = text }
            .onChange(of: text) { _, new in draft = new }
            .onChange(of: isFocused) { _, focused in
                if !focused {
                    commit(draft)
                    draft = text
                }
            }
            .accessibilityLabel(label)
    }
}
