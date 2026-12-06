import SwiftUI

/// A short burst of sparks flying out from the edges of the view it covers, to draw
/// the eye to it. Plays once when it appears; give it a new `id` to play it again.
struct SparkBurst: View {
    /// How long the burst lasts, in seconds.
    static let duration: Double = 1.1
    /// How far past the view's edges sparks can fly, in points.
    static let reach: CGFloat = 48

    @State private var start = Date.now
    private let sparks = Spark.burst(count: 34)

    var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSince(start)
            Canvas { context, size in
                guard t < Self.duration else { return }
                let reach = Self.reach
                let source = CGRect(x: reach, y: reach, width: size.width - reach * 2, height: size.height - reach * 2)
                context.blendMode = .plusLighter
                for spark in sparks {
                    draw(spark, at: t, from: source, in: &context)
                }
            }
            .padding(-Self.reach)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { start = .now }
    }

    /// One spark: a bright streak heading outward, slowing and fading as it goes,
    /// with a softer glow around it.
    private func draw(_ spark: Spark, at time: Double, from source: CGRect, in context: inout GraphicsContext) {
        let t = time - spark.delay
        guard t > 0, t < spark.life else { return }
        let progress = t / spark.life
        // Fast at first, then easing off.
        let travel = spark.speed * (1 - pow(1 - progress, 3)) * spark.life / 3
        let origin = CGPoint(x: source.minX + spark.start.x * source.width,
                             y: source.minY + spark.start.y * source.height)
        let direction = CGPoint(x: cos(spark.angle), y: sin(spark.angle))
        // A little pull downward, so the sparks arc like real ones.
        let fall = 18 * progress * progress
        let head = CGPoint(x: origin.x + direction.x * travel, y: origin.y + direction.y * travel + fall)
        let tailLength = max(2, 9 * (1 - progress))
        let tail = CGPoint(x: head.x - direction.x * tailLength, y: head.y - direction.y * tailLength - 2 * progress)
        let fade = 1 - progress * progress

        var streak = Path()
        streak.move(to: tail)
        streak.addLine(to: head)
        var glow = context
        glow.addFilter(.blur(radius: 2.5))
        glow.stroke(streak, with: .color(spark.color.opacity(0.7 * fade)),
                    style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
        context.stroke(streak, with: .color(.white.opacity(0.95 * fade)),
                       style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
    }
}

/// One spark's path: where on the view's edge it starts, which way it flies and how fast.
struct Spark {
    /// Where it starts, as fractions of the view's width and height.
    var start: CGPoint
    /// Its heading in radians, pointing away from the view.
    var angle: Double
    /// Points per second at the start.
    var speed: Double
    /// Seconds before it appears, and how long it lasts.
    var delay: Double
    var life: Double
    var color: Color

    private static let colors: [Color] = [
        Color(red: 1, green: 0.84, blue: 0.35),
        Color(red: 1, green: 0.62, blue: 0.2),
        Color(red: 1, green: 0.95, blue: 0.75),
        .frameHighlight,
    ]

    /// Sparks spread evenly around the view's outline, each with a little jitter, so
    /// every burst looks a bit different but none leaves a gap.
    static func burst(count: Int) -> [Spark] {
        var generator = SystemRandomNumberGenerator()
        return (0..<count).map { i in
            // Spread headings all the way around, then start each spark on the edge it faces.
            let angle = (Double(i) + .random(in: 0..<0.8, using: &generator)) / Double(count) * 2 * .pi
            let dx = cos(angle), dy = sin(angle)
            let start = CGPoint(x: 0.5 + 0.5 * dx / max(abs(dx), abs(dy) * 4),
                                y: 0.5 + 0.5 * dy / max(abs(dx) / 4, abs(dy)))
            return Spark(
                start: CGPoint(x: min(max(start.x, 0), 1), y: min(max(start.y, 0), 1)),
                angle: angle,
                speed: .random(in: 70...150, using: &generator),
                delay: .random(in: 0...0.12, using: &generator),
                life: .random(in: 0.5...0.9, using: &generator),
                color: colors.randomElement(using: &generator)!
            )
        }
    }
}
