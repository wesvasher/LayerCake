import AppKit
import SwiftUI

/// Scrub math for number fields, kept separate from the view so it can be tested.
enum Scrubbing {
    /// How much the value changes per point the pointer moves sideways.
    static let step: CGFloat = 1
    /// The multiplier while ⇧ is held, for slow, precise changes.
    static let preciseMultiplier: CGFloat = 0.1

    /// The unrounded running value after the pointer moves `deltaX` points sideways.
    /// Kept unrounded so slow movements still add up instead of rounding away.
    static func advance(_ raw: CGFloat, deltaX: CGFloat, precise: Bool) -> CGFloat {
        raw + deltaX * step * (precise ? preciseMultiplier : 1)
    }

    /// The value to show and store: whole points, or tenths while precise,
    /// kept between `minimum` and `maximum`.
    static func value(fromRaw raw: CGFloat, minimum: CGFloat?, maximum: CGFloat? = nil, precise: Bool = false) -> CGFloat {
        let rounded = precise ? (raw * 10).rounded() / 10 : raw.rounded()
        return min(max(rounded, minimum ?? -.infinity), maximum ?? .infinity)
    }
}

extension View {
    /// Dragging sideways anywhere on this view with the middle mouse button changes
    /// `value`: right raises it, left lowers it. Hold ⇧ to change it slowly, by tenths.
    /// Changes are reported live through the callbacks, so the owner can record the
    /// whole scrub as one undo step.
    func scrubbable(
        value: CGFloat,
        minimum: CGFloat? = nil,
        maximum: CGFloat? = nil,
        onBegan: @escaping () -> Void,
        onChanged: @escaping (CGFloat) -> Void,
        onEnded: @escaping () -> Void
    ) -> some View {
        modifier(Scrubbable(value: value, minimum: minimum, maximum: maximum, onBegan: onBegan, onChanged: onChanged, onEnded: onEnded))
    }
}

private struct Scrubbable: ViewModifier {
    let value: CGFloat
    let minimum: CGFloat?
    let maximum: CGFloat?
    let onBegan: () -> Void
    let onChanged: (CGFloat) -> Void
    let onEnded: () -> Void

    @State private var rawValue: CGFloat = 0
    @State private var lastTranslation: CGFloat = 0

    func body(content: Content) -> some View {
        content.background {
            PointerEventReader(
                dragCursor: .resizeLeftRight,
                onDragBegan: {
                    rawValue = value
                    lastTranslation = 0
                    onBegan()
                },
                onDragChanged: { translation in
                    // Step from the last position, so pressing or releasing ⇧ mid-scrub doesn't jump.
                    let precise = NSEvent.modifierFlags.contains(.shift)
                    rawValue = Scrubbing.advance(rawValue, deltaX: translation.width - lastTranslation, precise: precise)
                    // Held at the ends, so dragging back turns around straight away.
                    rawValue = min(max(rawValue, minimum ?? -.infinity), maximum ?? .infinity)
                    lastTranslation = translation.width
                    onChanged(Scrubbing.value(fromRaw: rawValue, minimum: minimum, maximum: maximum, precise: precise))
                },
                onDragEnded: onEnded
            )
        }
    }
}

/// A number field you can type into, or scrub by dragging sideways anywhere on
/// its row with the middle mouse button. Right raises the value, left lowers it;
/// hold ⇧ to move slowly, by tenths.
///
/// Typing goes through `value`. Scrubbing reports live changes through the
/// scrub callbacks instead, so the owner can record the whole scrub as one undo step.
struct ScrubbableNumberField: View {
    let label: String
    /// The value, committed on Return or when focus leaves the field.
    @Binding var value: CGFloat
    var minimum: CGFloat? = nil
    var maximum: CGFloat? = nil
    /// Off when a larger view around the field does the scrubbing.
    var scrubs = true
    /// Shows "Mixed" instead of a number, when the things it edits differ. Typing a number
    /// still sets them all.
    var isMixed = false
    var onScrubBegan: () -> Void
    /// The new value, each time the pointer moves.
    var onScrubChanged: (CGFloat) -> Void
    var onScrubEnded: () -> Void

    var body: some View {
        let field = TextField(label, value: clampedValue, format: .number.precision(.fractionLength(0...2)),
                              prompt: Text("Mixed"))
        if scrubs {
            field.scrubbable(value: value, minimum: minimum, maximum: maximum, onBegan: onScrubBegan,
                             onChanged: onScrubChanged, onEnded: onScrubEnded)
        } else {
            field
        }
    }

    private var clampedValue: Binding<Double?> {
        Binding(
            get: { isMixed ? nil : Double(value) },
            set: { typed in
                // Clearing the field leaves the value as it was.
                guard let typed else { return }
                value = min(max(CGFloat(typed), minimum ?? -.infinity), maximum ?? .infinity)
            }
        )
    }
}
