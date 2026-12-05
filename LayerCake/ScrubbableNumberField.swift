import AppKit
import SwiftUI

/// Scrub math for number fields, kept separate from the view so it can be tested.
enum Scrubbing {
    /// How much the value changes per point the pointer moves sideways.
    static let step: CGFloat = 1
    /// The multiplier while ⇧ is held, for big changes.
    static let fastMultiplier: CGFloat = 10

    /// The unrounded running value after the pointer moves `deltaX` points sideways.
    /// Kept unrounded so slow movements still add up instead of rounding away.
    static func advance(_ raw: CGFloat, deltaX: CGFloat, fast: Bool) -> CGFloat {
        raw + deltaX * step * (fast ? fastMultiplier : 1)
    }

    /// The value to show and store: whole points, never below `minimum`.
    static func value(fromRaw raw: CGFloat, minimum: CGFloat?) -> CGFloat {
        max(raw.rounded(), minimum ?? -.infinity)
    }
}

/// A number field you can type into, or scrub by dragging sideways anywhere on
/// its row with the middle mouse button. Right raises the value, left lowers it;
/// hold ⇧ to move ten times faster.
///
/// Typing goes through `value`. Scrubbing reports live changes through the
/// scrub callbacks instead, so the owner can record the whole scrub as one undo step.
struct ScrubbableNumberField: View {
    let label: String
    /// The value, committed on Return or when focus leaves the field.
    @Binding var value: CGFloat
    var minimum: CGFloat? = nil
    var onScrubBegan: () -> Void
    /// The new value, each time the pointer moves.
    var onScrubChanged: (CGFloat) -> Void
    var onScrubEnded: () -> Void

    @State private var rawValue: CGFloat = 0
    @State private var lastTranslation: CGFloat = 0

    var body: some View {
        TextField(label, value: clampedValue, format: .number.precision(.fractionLength(0...2)))
            .background {
                PointerEventReader(
                    dragCursor: .resizeLeftRight,
                    onDragBegan: {
                        rawValue = value
                        lastTranslation = 0
                        onScrubBegan()
                    },
                    onDragChanged: { translation in
                        // Step from the last position, so pressing or releasing ⇧ mid-scrub doesn't jump.
                        let fast = NSEvent.modifierFlags.contains(.shift)
                        rawValue = Scrubbing.advance(rawValue, deltaX: translation.width - lastTranslation, fast: fast)
                        lastTranslation = translation.width
                        onScrubChanged(Scrubbing.value(fromRaw: rawValue, minimum: minimum))
                    },
                    onDragEnded: onScrubEnded
                )
            }
    }

    private var clampedValue: Binding<Double> {
        Binding(
            get: { Double(value) },
            set: { value = max(CGFloat($0), minimum ?? -.infinity) }
        )
    }
}
