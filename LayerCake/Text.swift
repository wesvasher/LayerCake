import AppKit
import SwiftUI

/// What a text layer says and how it's set: the font (the system font, SF Pro, unless
/// another family is picked), its size, weight and slant, alignment, spacing, and whether
/// the layer's box follows the text or the text wraps inside the box. The text's color is
/// the layer's fill.
struct TextStyle: Codable, Hashable {
    /// How the layer's box follows its text, like Figma's resizing options.
    enum Sizing: String, Codable, CaseIterable {
        /// One line per paragraph; the box is as wide and tall as the text.
        case autoWidth
        /// The text wraps at the box's width; the box is as tall as the text.
        case autoHeight
        /// The box keeps its size; text wraps at its width and may spill out the bottom.
        case fixed

        var title: String {
            switch self {
            case .autoWidth: "Auto width"
            case .autoHeight: "Auto height"
            case .fixed: "Fixed size"
            }
        }

        var systemImage: String {
            switch self {
            case .autoWidth: "arrow.left.and.right"
            case .autoHeight: "arrow.up.and.down"
            case .fixed: "square.dashed"
            }
        }
    }

    enum Alignment: String, Codable, CaseIterable {
        case left, center, right

        var title: String { rawValue.capitalized }

        var systemImage: String {
            switch self {
            case .left: "text.alignleft"
            case .center: "text.aligncenter"
            case .right: "text.alignright"
            }
        }

        var textAlignment: TextAlignment {
            switch self {
            case .left: .leading
            case .center: .center
            case .right: .trailing
            }
        }

        var horizontal: HorizontalAlignment {
            switch self {
            case .left: .leading
            case .center: .center
            case .right: .trailing
            }
        }

        var nsAlignment: NSTextAlignment {
            switch self {
            case .left: .left
            case .center: .center
            case .right: .right
            }
        }
    }

    /// Font weights, lightest first, with the names designers use.
    enum Weight: String, Codable, CaseIterable {
        case ultraLight, thin, light, regular, medium, semibold, bold, heavy, black

        var title: String {
            switch self {
            case .ultraLight: "Ultralight"
            case .thin: "Thin"
            case .light: "Light"
            case .regular: "Regular"
            case .medium: "Medium"
            case .semibold: "Semibold"
            case .bold: "Bold"
            case .heavy: "Heavy"
            case .black: "Black"
            }
        }

        var nsWeight: NSFont.Weight {
            switch self {
            case .ultraLight: .ultraLight
            case .thin: .thin
            case .light: .light
            case .regular: .regular
            case .medium: .medium
            case .semibold: .semibold
            case .bold: .bold
            case .heavy: .heavy
            case .black: .black
            }
        }

        /// The weight on NSFontManager's 0–15 scale, for families other than the system's.
        var fontManagerWeight: Int {
            switch self {
            case .ultraLight: 2
            case .thin: 3
            case .light: 4
            case .regular: 5
            case .medium: 6
            case .semibold: 8
            case .bold: 9
            case .heavy: 10
            case .black: 11
            }
        }
    }

    var string = ""
    /// The font family, or nil for the system font.
    var fontFamily: String? = nil
    var fontSize: CGFloat = 24
    var weight: Weight = .regular
    var italic = false
    var alignment: Alignment = .left
    /// The distance from one line to the next, in points, or nil for the font's own.
    var lineHeight: CGFloat? = nil
    /// Extra space after each letter, in points.
    var letterSpacing: CGFloat = 0
    var sizing: Sizing = .autoWidth

    /// How the system font is named in the font menu.
    static let systemFamilyName = "System"

    /// The smallest and largest font sizes the inspector takes.
    static let fontSizeRange: ClosedRange<CGFloat> = 1...1000

    /// The font at `scale` times its size: the system font, or the picked family with the
    /// nearest weight it has. A family that isn't installed falls back to the system font.
    func nsFont(scale: CGFloat = 1) -> NSFont {
        let size = max(fontSize, 1) * scale
        var font: NSFont
        if let fontFamily,
           let picked = NSFontManager.shared.font(withFamily: fontFamily, traits: italic ? .italicFontMask : [],
                                                  weight: weight.fontManagerWeight, size: size) {
            font = picked
        } else {
            font = NSFont.systemFont(ofSize: size, weight: weight.nsWeight)
            if italic {
                let descriptor = font.fontDescriptor.withSymbolicTraits(.italic)
                font = NSFont(descriptor: descriptor, size: size) ?? font
            }
        }
        return font
    }

    /// The font's own distance from one line to the next.
    func naturalLineHeight(scale: CGFloat = 1) -> CGFloat {
        NSLayoutManager().defaultLineHeight(for: nsFont(scale: scale))
    }

    /// Space added between lines to reach `lineHeight`. Lines can't be set closer than
    /// the font's own spacing.
    func extraLineSpacing(scale: CGFloat = 1) -> CGFloat {
        guard let lineHeight else { return 0 }
        return max(lineHeight * scale - naturalLineHeight(scale: scale), 0)
    }

    /// The attributes the text is laid out with, at `scale` times its size, in `color`.
    func attributes(scale: CGFloat = 1, color: NSColor = .black) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment.nsAlignment
        paragraph.lineSpacing = extraLineSpacing(scale: scale)
        // Auto width never wraps: lines only end where the text has a line break.
        paragraph.lineBreakMode = sizing == .autoWidth ? .byClipping : .byWordWrapping
        return [
            .font: nsFont(scale: scale),
            .kern: letterSpacing * scale,
            .paragraphStyle: paragraph,
            .foregroundColor: color,
        ]
    }

    /// The size the text takes up, wrapped at `width` or, for nil, only at line breaks.
    /// Empty text, or a last line that's empty, is still a line tall.
    func measuredSize(width: CGFloat? = nil) -> CGSize {
        TextLayout.cached(style: self, width: width).size
    }

    /// The font family's name in the inspector.
    var familyTitle: String { fontFamily ?? Self.systemFamilyName }
}

extension Layer {
    /// Makes a text layer's box fit its text, as its sizing says: both sides for auto
    /// width, the height for auto height. The top-left corner stays put.
    mutating func fitText() {
        guard kind == .text, let text else { return }
        switch text.sizing {
        case .autoWidth:
            frame.size = text.measuredSize()
        case .autoHeight:
            frame.size.height = text.measuredSize(width: frame.width).height
        case .fixed:
            break
        }
    }

    /// Changes a text layer's style, then fits its box to the text.
    mutating func updateText(_ change: (inout TextStyle) -> Void) {
        guard var style = text else { return }
        change(&style)
        text = style
        fitText()
    }
}

/// A text layer as it's drawn, in its own box: the letters' outlines, laid out by
/// AppKit exactly as the box was measured, so spacing never cuts a letter off, and sharp
/// at any zoom.
struct TextLayerView: View {
    let style: TextStyle
    let color: Color
    let size: CGSize

    var body: some View {
        // Auto width lays out at the text's own width, so alignment works between its lines.
        TextLayout.cached(style: style, width: style.sizing == .autoWidth ? nil : size.width).path
            .fill(color)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}

/// Text laid out with AppKit: how big it is and its letters' outlines, in points from its
/// top-left corner. Measuring and drawing both come from here, so they always agree.
struct TextLayout: Sendable {
    let size: CGSize
    let path: Path

    /// The layout for `style` at `width`, made once and then remembered: laying text out
    /// is slow, and the canvas asks again every time it redraws.
    static func cached(style: TextStyle, width: CGFloat?) -> TextLayout {
        let key = CacheKey(style: style, width: width)
        if let hit = cache.object(forKey: key) { return hit.layout }
        let layout = TextLayout(style: style, width: width)
        cache.setObject(CacheEntry(layout), forKey: key)
        return layout
    }

    nonisolated(unsafe) private static let cache: NSCache<CacheKey, CacheEntry> = {
        let cache = NSCache<CacheKey, CacheEntry>()
        cache.countLimit = 20_000
        return cache
    }()

    private final class CacheKey: NSObject {
        let style: TextStyle
        let width: CGFloat?
        init(style: TextStyle, width: CGFloat?) {
            self.style = style
            self.width = width
        }
        override var hash: Int {
            var hasher = Hasher()
            hasher.combine(style)
            hasher.combine(width)
            return hasher.finalize()
        }
        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? CacheKey else { return false }
            return style == other.style && width == other.width
        }
    }

    private final class CacheEntry {
        let layout: TextLayout
        init(_ layout: TextLayout) { self.layout = layout }
    }

    /// Lays out `style`'s text wrapped at `width`, or for nil only at line breaks.
    init(style: TextStyle, width: CGFloat?) {
        let storage = NSTextStorage(string: style.string, attributes: style.attributes())
        let manager = NSLayoutManager()
        manager.usesFontLeading = true
        let container = NSTextContainer(size: CGSize(width: width ?? 100_000, height: 100_000))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)

        var used = manager.usedRect(for: container)
        // Empty text is still a line tall.
        if storage.length == 0 {
            used.size.height = manager.defaultLineHeight(for: style.nsFont())
        }
        // Without a width, lay out again at the text's own width so lines align to each other.
        if width == nil, style.alignment != .left, storage.length > 0 {
            container.size = CGSize(width: ceil(used.width), height: 100_000)
            manager.ensureLayout(for: container)
        }
        size = CGSize(width: max(ceil(used.maxX), 1), height: max(ceil(used.maxY), 1))

        let path = CGMutablePath()
        let glyphs = manager.glyphRange(for: container)
        for index in glyphs.lowerBound..<glyphs.upperBound {
            let property = manager.propertyForGlyph(at: index)
            if property.contains(.null) || property.contains(.controlCharacter) || property.contains(.elastic) { continue }
            let charIndex = manager.characterIndexForGlyph(at: index)
            guard let font = storage.attribute(.font, at: charIndex, effectiveRange: nil) as? NSFont else { continue }
            let line = manager.lineFragmentRect(forGlyphAt: index, effectiveRange: nil)
            let location = manager.location(forGlyphAt: index)
            // Glyphs are drawn upward from the baseline; the layer's y goes down.
            var transform = CGAffineTransform(translationX: line.minX + location.x, y: line.minY + location.y)
                .scaledBy(x: 1, y: -1)
            if let glyph = CTFontCreatePathForGlyph(font as CTFont, manager.cgGlyph(at: index), &transform) {
                path.addPath(glyph)
            }
        }
        self.path = Path(path)
    }
}

/// Where a text layer is typed into, laid over the canvas at the layer's place and the
/// canvas's zoom so the text looks the same as it will once typing is done. Every change
/// goes straight to the layer, whose box grows with the text. Escape finishes.
struct TextEditingField: NSViewRepresentable {
    let style: TextStyle
    let color: NSColor
    /// The canvas zoom; the text is set at its size on screen.
    let zoom: CGFloat
    /// Selects everything when typing starts, for text that's already there.
    let selectsAll: Bool
    let onChange: (String) -> Void
    let onFinish: () -> Void

    func makeNSView(context: Context) -> NSTextView {
        let view = NSTextView()
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.focusRingType = .none
        view.delegate = context.coordinator
        apply(to: view)
        view.string = style.string
        DispatchQueue.main.async {
            view.window?.makeFirstResponder(view)
            if selectsAll { view.selectAll(nil) }
        }
        return view
    }

    func updateNSView(_ view: NSTextView, context: Context) {
        context.coordinator.parent = self
        apply(to: view)
        if view.string != style.string { view.string = style.string }
    }

    /// Sets the text view's font, spacing and color to the style's at this zoom.
    private func apply(to view: NSTextView) {
        let attributes = style.attributes(scale: zoom, color: color)
        view.typingAttributes = attributes
        view.textStorage?.setAttributes(attributes, range: NSRange(location: 0, length: view.textStorage?.length ?? 0))
        view.insertionPointColor = color
        view.textContainer?.widthTracksTextView = true
        view.isHorizontallyResizable = false
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: TextEditingField

        init(parent: TextEditingField) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.onChange(view.string)
        }

        func textDidEndEditing(_ notification: Notification) {
            parent.onFinish()
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                parent.onFinish()
                return true
            }
            return false
        }
    }
}

/// The Design panel's Text section for a text layer: font family, weight and italic, size,
/// line height and letter spacing, alignment, and how its box follows the text. The text's
/// color is the Fill section below.
struct TextSection: View {
    let document: DesignDocument
    let layer: Layer
    @Environment(\.undoManager) private var undoManager
    /// The layer as it was when the current middle-button scrub began.
    @State private var scrubOrigin: Layer?

    private var style: TextStyle { document.layer(withID: layer.id)?.text ?? layer.text ?? TextStyle() }

    var body: some View {
        let style = style
        InspectorSection("Text") {
            InspectorRow {
                menuBox(style.familyTitle, help: "Font") {
                    Toggle(TextStyle.systemFamilyName, isOn: picked(style.fontFamily == nil) { $0.fontFamily = nil })
                    Divider()
                    ForEach(FontFamilies.all, id: \.self) { family in
                        Toggle(family, isOn: picked(style.fontFamily == family) { $0.fontFamily = family })
                    }
                }
            }
            InspectorRow {
                menuBox(style.weight.title, help: "Weight") {
                    ForEach(TextStyle.Weight.allCases, id: \.self) { weight in
                        Toggle(weight.title, isOn: picked(style.weight == weight) { $0.weight = weight })
                    }
                }
                numberBox("Size", systemImage: "textformat.size", \.fontSize, range: TextStyle.fontSizeRange,
                          action: "Change Font Size")
            } trailing: {
                ToggleIconButton(symbol: "italic", isOn: style.italic, help: "Italic") {
                    update("Italic") { $0.italic.toggle() }
                }
            }
            InspectorRow {
                lineHeightBox(style)
                numberBox("Letter spacing", systemImage: "character", \.letterSpacing, range: -100...1000,
                          action: "Change Letter Spacing")
            }
            InspectorRow {
                ChoiceIcons(choices: TextStyle.Alignment.allCases, selected: style.alignment,
                            symbol: \.systemImage, help: { "Align \($0.title.lowercased())" }) { alignment in
                    update("Align Text") { $0.alignment = alignment }
                }
                ChoiceIcons(choices: TextStyle.Sizing.allCases, selected: style.sizing,
                            symbol: \.systemImage, help: \.title) { sizing in
                    update("Change Text Resizing") { $0.sizing = sizing }
                }
            }
        }
    }

    /// Changes the text's style as one undo step and fits the box to the text.
    private func update(_ action: String, coalesce: Bool = false, _ change: @escaping (inout TextStyle) -> Void) {
        let id = layer.id
        document.updateLayer(id, actionName: action, undoManager: undoManager,
                             coalesceKey: coalesce ? "\(action)-\(id)" : nil) { $0.updateText(change) }
    }

    /// A menu item's checkmark binding: on when `isOn`, and choosing it makes `change`.
    private func picked(_ isOn: Bool, _ change: @escaping (inout TextStyle) -> Void) -> Binding<Bool> {
        Binding(get: { isOn }, set: { _ in update("Change Font", change) })
    }

    /// A field-shaped menu showing the current choice, like Figma's font pickers.
    private func menuBox<Items: View>(_ title: String, help: String, @ViewBuilder items: () -> Items) -> some View {
        Menu {
            items()
        } label: {
            HStack(spacing: 4) {
                Text(title).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .inspectorBox()
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityValue(title)
    }

    /// A number in the text's style: typed changes are one undo step each, a scrub one in all.
    private func numberBox(_ label: String, systemImage: String, _ keyPath: WritableKeyPath<TextStyle, CGFloat>,
                           range: ClosedRange<CGFloat>, action: String) -> some View {
        let id = layer.id
        return NumberBox(
            label: label,
            systemImage: systemImage,
            value: Binding(
                get: { style[keyPath: keyPath] },
                set: { value in update(action) { $0[keyPath: keyPath] = min(max(value, range.lowerBound), range.upperBound) } }
            ),
            minimum: range.lowerBound,
            maximum: range.upperBound,
            onScrubBegan: { scrubOrigin = document.layer(withID: id) },
            onScrubChanged: { value in document.updateLayerLive(id) { $0.updateText { $0[keyPath: keyPath] = value } } },
            onScrubEnded: { commitScrub(action) }
        )
        .help(label)
    }

    /// The line height: the font's own until one is typed. Clearing it goes back to the font's own.
    private func lineHeightBox(_ style: TextStyle) -> some View {
        let id = layer.id
        let action = "Change Line Height"
        return NumberBox(
            label: "Line height",
            systemImage: "arrow.up.and.down.text.horizontal",
            value: Binding(
                get: { (self.style.lineHeight ?? self.style.naturalLineHeight()).rounded() },
                set: { value in update(action) { $0.lineHeight = max(value, 1) } }
            ),
            minimum: 1,
            onScrubBegan: { scrubOrigin = document.layer(withID: id) },
            onScrubChanged: { value in document.updateLayerLive(id) { $0.updateText { $0.lineHeight = max(value, 1) } } },
            onScrubEnded: { commitScrub(action) }
        )
        .help(style.lineHeight == nil ? "Line height (the font's own)" : "Line height")
        .contextMenu {
            Button("Use the Font's Line Height") { update(action) { $0.lineHeight = nil } }
                .disabled(style.lineHeight == nil)
        }
    }

    private func commitScrub(_ action: String) {
        if let start = scrubOrigin {
            document.commitLiveEdit(from: start, actionName: action, undoManager: undoManager)
        }
        scrubOrigin = nil
    }
}

/// A row of icon buttons sharing one box, one of them lit: the choice that's set.
struct ChoiceIcons<Choice: Hashable>: View {
    let choices: [Choice]
    let selected: Choice
    let symbol: (Choice) -> String
    let help: (Choice) -> String
    let pick: (Choice) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(choices, id: \.self) { choice in
                let isSelected = choice == selected
                Button { pick(choice) } label: {
                    Image(systemName: symbol(choice))
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity, minHeight: InspectorMetrics.rowHeight)
                        .background(isSelected ? Color.primary.opacity(0.1) : .clear,
                                    in: RoundedRectangle(cornerRadius: InspectorMetrics.boxRadius))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(help(choice))
                .accessibilityLabel(help(choice))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .background(IconButtonGroup.fill, in: RoundedRectangle(cornerRadius: InspectorMetrics.boxRadius))
    }
}

/// The installed font families, read once.
@MainActor
enum FontFamilies {
    static let all: [String] = NSFontManager.shared.availableFontFamilies
        .filter { !$0.hasPrefix(".") }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
}
