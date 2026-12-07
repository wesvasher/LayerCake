import SwiftUI

/// A fill that blends between colors, for rectangles, ellipses, lines and arrows.
/// Where it starts and ends is kept relative to the layer's box, so it stretches,
/// turns and mirrors with the layer.
struct LayerGradient: Hashable, Codable, Sendable {
    enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case linear, radial
        var id: Self { self }
        var title: String {
            switch self {
            case .linear: "Linear"
            case .radial: "Radial"
            }
        }
    }

    /// One color along the gradient, at `location` from 0 (the start) to 1 (the end).
    struct Stop: Hashable, Codable, Sendable {
        var location: Double
        var color: VectorColor
    }

    var kind = Kind.linear
    /// In the order they were added; see `sortedStops` for the order along the gradient.
    var stops: [Stop]
    /// Where it starts and ends, as fractions of the layer's box, (0, 0) its top-left corner.
    /// A radial gradient starts in the middle of its circle and ends on its edge.
    var start = CGPoint(x: 0, y: 0.5)
    var end = CGPoint(x: 1, y: 0.5)

    /// The gradient a solid color turns into, like Figma's: the color fading away, left to right.
    static func fading(_ color: Color) -> LayerGradient {
        let solid = VectorColor(color)
        var clear = solid
        clear.alpha = 0
        return LayerGradient(stops: [Stop(location: 0, color: solid), Stop(location: 1, color: clear)])
    }

    var sortedStops: [Stop] { stops.sorted { $0.location < $1.location } }

    /// The indices of `stops`, in order along the gradient.
    var stopOrder: [Int] { stops.indices.sorted { stops[$0].location < stops[$1].location } }

    var gradient: Gradient {
        Gradient(stops: sortedStops.map { Gradient.Stop(color: $0.color.color, location: $0.location) })
    }

    /// The same colors running the other way.
    func reversed() -> LayerGradient {
        var result = self
        result.stops = stops.map { Stop(location: 1 - $0.location, color: $0.color) }
        return result
    }

    /// Turned a quarter turn clockwise around the middle of the layer's box.
    func turnedClockwise() -> LayerGradient {
        func turn(_ p: CGPoint) -> CGPoint { CGPoint(x: 0.5 - (p.y - 0.5), y: 0.5 + (p.x - 0.5)) }
        var result = self
        result.start = turn(start)
        result.end = turn(end)
        return result
    }

    /// The color at `location`, blended from the stops either side.
    func color(at location: Double) -> VectorColor {
        let sorted = sortedStops
        guard let first = sorted.first, let last = sorted.last else { return .black }
        if location <= first.location { return first.color }
        if location >= last.location { return last.color }
        for (a, b) in zip(sorted, sorted.dropFirst()) where location <= b.location {
            let t = b.location > a.location ? (location - a.location) / (b.location - a.location) : 0
            func mix(_ x: Double, _ y: Double) -> Double { x + (y - x) * t }
            return VectorColor(red: mix(a.color.red, b.color.red), green: mix(a.color.green, b.color.green),
                               blue: mix(a.color.blue, b.color.blue), alpha: mix(a.color.alpha, b.color.alpha))
        }
        return last.color
    }

    /// Adds a stop halfway between the stop at `index` and the next one along (or the one
    /// before, for the last), in the color the gradient already has there. Returns its index.
    mutating func addStop(after index: Int) -> Int {
        let order = stopOrder
        guard let position = order.firstIndex(of: index) else { return index }
        let here = stops[index].location
        let other = position + 1 < order.count ? stops[order[position + 1]].location
            : position > 0 ? stops[order[position - 1]].location : 1
        let location = (here + other) / 2
        stops.append(Stop(location: location, color: color(at: location)))
        return stops.count - 1
    }

    /// The circle's radius for a radial gradient filling a box of `size`.
    func radius(in size: CGSize) -> CGFloat {
        hypot((end.x - start.x) * size.width, (end.y - start.y) * size.height)
    }

    /// How SwiftUI paints it into a box of `size`.
    func shapeStyle(in size: CGSize) -> AnyShapeStyle {
        switch kind {
        case .linear:
            AnyShapeStyle(LinearGradient(gradient: gradient, startPoint: UnitPoint(x: start.x, y: start.y),
                                         endPoint: UnitPoint(x: end.x, y: end.y)))
        case .radial:
            AnyShapeStyle(RadialGradient(gradient: gradient, center: UnitPoint(x: start.x, y: start.y),
                                         startRadius: 0, endRadius: max(radius(in: size), 0.001)))
        }
    }

    /// Paints it inside `path`, in a Core Graphics context where the layer's box is `box`.
    func fill(_ path: CGPath, in box: CGRect, alpha: CGFloat, evenOdd: Bool = false, context: CGContext) {
        let sorted = sortedStops
        guard !sorted.isEmpty, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return }
        var locations = sorted.map { CGFloat($0.location) }
        guard let cg = CGGradient(colorsSpace: space, colors: sorted.map(\.color.cgColor) as CFArray,
                                  locations: &locations) else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.setAlpha(alpha)
        context.addPath(path)
        context.clip(using: evenOdd ? .evenOdd : .winding)
        let from = CGPoint(x: box.minX + start.x * box.width, y: box.minY + start.y * box.height)
        let to = CGPoint(x: box.minX + end.x * box.width, y: box.minY + end.y * box.height)
        switch kind {
        case .linear:
            context.drawLinearGradient(cg, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        case .radial:
            context.drawRadialGradient(cg, startCenter: from, startRadius: 0, endCenter: from,
                                       endRadius: radius(in: box.size), options: [.drawsAfterEndLocation])
        }
    }
}

extension Layer {
    /// Whether its fill can be a gradient: the shapes drawn in their own fill color, and
    /// vectors, whose filled shapes all take the one gradient across the layer.
    var canHaveGradient: Bool { [.rectangle, .ellipse, .line, .arrow, .vector].contains(kind) }

    /// The gradient it's painted with: nil while its fill is solid, though a gradient set
    /// up before is kept. Setting nil switches to solid and keeps the gradient; setting
    /// one switches to it.
    var activeGradient: LayerGradient? {
        get { solidFill ? nil : gradient }
        set {
            if let newValue { gradient = newValue }
            solidFill = newValue == nil && gradient != nil
        }
    }

    /// What its shape is painted with: its gradient, or else its fill color.
    var fillStyle: AnyShapeStyle {
        if canHaveGradient, let gradient = activeGradient { gradient.shapeStyle(in: frame.size) } else { AnyShapeStyle(fill) }
    }
}

// MARK: - Inspector

/// A shape's fill in the inspector: a swatch that opens the fill palette, and the color's
/// hex code or the gradient's kind.
struct FillBox: View {
    @Binding var fill: Color
    /// The gradient in use, nil for a solid fill.
    @Binding var gradient: LayerGradient?
    /// The gradient kept from before while the fill is solid, to bring back.
    let savedGradient: () -> LayerGradient?
    /// The gradients saved in the file.
    let library: GradientLibrary
    /// Shows or hides the gradient's handles on the canvas.
    let showHandles: (Bool) -> Void
    @State private var isPicking = false
    @Environment(\.paletteOpener) private var paletteOpener

    var body: some View {
        HStack(spacing: 8) {
            Button {
                // Docked under the Design panel, or else a popover.
                if let paletteOpener {
                    paletteOpener.open(OpenPalette(title: "Fill") { [$fill, $gradient, savedGradient, library, showHandles] in
                        AnyView(FillPalette(fill: $fill, gradient: $gradient, savedGradient: savedGradient, library: library,
                                            showHandles: showHandles))
                    })
                } else {
                    isPicking.toggle()
                }
            } label: {
                ZStack {
                    Checkerboard(square: 4)
                    if let gradient {
                        Rectangle().fill(LinearGradient(gradient: gradient.gradient, startPoint: .leading, endPoint: .trailing))
                    } else {
                        Rectangle().fill(fill)
                    }
                }
                .frame(width: 16, height: 16)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5) }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Pick a color or gradient")
            .accessibilityLabel("Fill")
            .popover(isPresented: $isPicking, arrowEdge: .leading) {
                PaletteContainer(title: "Fill") { [$fill, $gradient, savedGradient, library, showHandles] in
                    FillPalette(fill: $fill, gradient: $gradient, savedGradient: savedGradient, library: library,
                                showHandles: showHandles)
                }
            }
            if let gradient {
                Text(gradient.kind.title)
            } else {
                Text(ColorBox.hex(fill)).monospacedDigit()
            }
            Spacer(minLength: 0)
            if gradient == nil, let alpha = ColorBox.alpha(fill), alpha < 1 {
                Text("\(Int((alpha * 100).rounded())) %").foregroundStyle(.secondary)
            }
        }
        .inspectorBox()
    }
}

/// The fill palette: Solid, the color picker, or Gradient, the gradient's stops and the
/// picker for the chosen stop. Picking Gradient puts handles on the shape to drag where it
/// starts and ends.
struct FillPalette: View {
    @Binding var fill: Color
    @Binding var gradient: LayerGradient?
    let savedGradient: () -> LayerGradient?
    let library: GradientLibrary
    let showHandles: (Bool) -> Void
    /// The stop being edited, an index into the gradient's stops.
    @State private var selectedStop = 0
    /// What the hidden gradient tab is laid out with before there's a gradient.
    private static let placeholder = LayerGradient.fading(.gray)

    var body: some View {
        VStack(spacing: 0) {
            Picker("Fill", selection: Binding(
                get: { gradient != nil },
                set: { isGradient in
                    // Back to the gradient set up before, if there was one.
                    gradient = isGradient ? (gradient ?? savedGradient() ?? .fading(fill)) : nil
                    selectedStop = 0
                    showHandles(isGradient)
                }
            )) {
                Text("Solid").tag(false)
                Text("Gradient").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
            Divider()
            // Both tabs are laid out, the other one hidden and given values it can't change,
            // so the palette is the taller one's height and doesn't jump as tabs switch.
            let isGradient = gradient != nil
            // Hidden, the gradient tab shows a gradient that doesn't follow the solid color,
            // so dragging that color doesn't redraw the hidden tab too.
            let shown = gradient ?? savedGradient() ?? Self.placeholder
            ZStack(alignment: .top) {
                GradientEditor(gradient: isGradient ? Binding(get: { gradient ?? shown }, set: { gradient = $0 }) : .constant(shown),
                               selectedStop: isGradient ? $selectedStop : .constant(0), library: library)
                    .tabVisible(isGradient)
                ColorPalette(color: isGradient ? .constant(fill) : $fill)
                    .tabVisible(!isGradient)
            }
        }
        .font(.system(size: InspectorMetrics.fontSize))
        .onAppear { showHandles(gradient != nil) }
    }
}

/// A gradient's kind, its colors on a bar with a marker per stop, the list of stops, and
/// the color picker for the chosen stop.
struct GradientEditor: View {
    @Binding var gradient: LayerGradient
    @Binding var selectedStop: Int
    let library: GradientLibrary

    private static let margin: CGFloat = 12

    var body: some View {
        let selected = gradient.stops.indices.contains(selectedStop) ? selectedStop : 0
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                Picker("Type", selection: $gradient.kind) {
                    ForEach(LayerGradient.Kind.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                Spacer()
                iconButton("arrow.left.arrow.right", help: "Flip the gradient") { gradient = gradient.reversed() }
                iconButton("arrow.clockwise", help: "Turn the gradient 90°") { gradient = gradient.turnedClockwise() }
            }
            GradientBar(gradient: $gradient, selectedStop: $selectedStop)
            HStack {
                Text("Stops").font(.system(size: InspectorMetrics.fontSize, weight: .semibold))
                Spacer()
                iconButton("plus", help: "Add a stop") {
                    selectedStop = gradient.addStop(after: selected)
                }
            }
            VStack(spacing: 2) {
                ForEach(gradient.stopOrder, id: \.self) { index in
                    stopRow(index, isSelected: index == selected)
                }
            }
            .padding(.horizontal, -Self.margin)
            Divider().padding(.horizontal, -Self.margin)
            ColorPalette(color: Binding(
                get: { gradient.stops[selected].color.color },
                set: { gradient.stops[selected].color = VectorColor($0) }
            ))
            .padding(.horizontal, -Self.margin)
            .padding(.top, -2)
            Divider().padding(.horizontal, -Self.margin)
            SavedGradientsSection(gradient: $gradient, library: library)
                .padding(.bottom, Self.margin)
        }
        .padding(.horizontal, Self.margin)
        .padding(.top, Self.margin)
    }

    /// A stop: where it is, its color and opacity, and a button to take it out. Click to
    /// choose it for the picker below.
    private func stopRow(_ index: Int, isSelected: Bool) -> some View {
        let stop = gradient.stops[index]
        return HStack(spacing: 6) {
            percentField(Binding(
                get: { stop.location },
                set: { gradient.stops[index].location = min(max($0, 0), 1) }
            ))
            .frame(width: 52)
            HStack(spacing: 6) {
                ZStack {
                    Checkerboard(square: 4)
                    Rectangle().fill(stop.color.color)
                }
                .frame(width: 14, height: 14)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                Text(ColorBox.hex(stop.color.color)).monospacedDigit()
                Spacer(minLength: 0)
                percentField(Binding(
                    get: { stop.color.alpha },
                    set: { gradient.stops[index].color.alpha = min(max($0, 0), 1) }
                ))
                .frame(width: 44)
            }
            .inspectorBox()
            iconButton("minus", help: "Remove this stop") {
                gradient.stops.remove(at: index)
                selectedStop = min(selectedStop, gradient.stops.count - 1)
            }
            .disabled(gradient.stops.count <= 2)
        }
        .padding(.horizontal, Self.margin)
        .padding(.vertical, 3)
        .background(isSelected ? Color.accentColor.opacity(0.18) : .clear)
        .contentShape(Rectangle())
        .onTapGesture { selectedStop = index }
    }

    /// A number from 0 to 1, typed as a percentage, or scrubbed with a middle-button drag.
    private func percentField(_ value: Binding<Double>) -> some View {
        HStack(spacing: 1) {
            TextField("", value: Binding(
                get: { Int((value.wrappedValue * 100).rounded()) },
                set: { value.wrappedValue = Double($0) / 100 }
            ), format: .number)
            .textFieldStyle(.plain)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            Text("%").foregroundStyle(.secondary)
        }
        .inspectorBox()
        .paletteScrub(value.wrappedValue * 100, range: 0...100) { value.wrappedValue = $0 / 100 }
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: InspectorMetrics.iconColumn, height: InspectorMetrics.rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// The gradient drawn left to right, with a marker above it for each stop. Click a marker
/// to choose its stop, drag it to move the stop, or click the bar to add a stop there.
private struct GradientBar: View {
    @Binding var gradient: LayerGradient
    @Binding var selectedStop: Int

    private static let space = "gradientBar"
    private static let markerSize: CGFloat = 18
    private static let barHeight: CGFloat = 24

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .topLeading) {
                ZStack {
                    Checkerboard(square: 4)
                    LinearGradient(gradient: gradient.gradient, startPoint: .leading, endPoint: .trailing)
                }
                .frame(height: Self.barHeight)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5) }
                .offset(y: Self.markerSize + 4)
                .onTapGesture { location in
                    let at = min(max(location.x / max(width, 1), 0), 1)
                    gradient.stops.append(.init(location: at, color: gradient.color(at: at)))
                    selectedStop = gradient.stops.count - 1
                }
                ForEach(gradient.stops.indices, id: \.self) { index in
                    marker(index, width: width)
                }
            }
            .coordinateSpace(.named(Self.space))
        }
        .frame(height: Self.markerSize + 4 + Self.barHeight)
    }

    private func marker(_ index: Int, width: CGFloat) -> some View {
        let stop = gradient.stops[index]
        let isSelected = index == selectedStop
        return ZStack {
            Checkerboard(square: 3)
            Rectangle().fill(stop.color.color)
        }
        .frame(width: Self.markerSize - 6, height: Self.markerSize - 6)
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .padding(3)
        .background(isSelected ? Color.accentColor : Color(white: 0.45), in: RoundedRectangle(cornerRadius: 4))
        .offset(x: stop.location * width - Self.markerSize / 2)
        .zIndex(isSelected ? 1 : 0)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                .onChanged { drag in
                    selectedStop = index
                    gradient.stops[index].location = min(max(drag.location.x / max(width, 1), 0), 1)
                }
        )
        .help("Drag to move this stop")
    }
}

// MARK: - Canvas handles

/// The start and end of the selected shape's gradient, drawn over it on the canvas as two
/// round handles joined by a line. Drag either one anywhere, even past the shape's edges.
struct GradientEditOverlay: View {
    let layer: Layer
    let gradient: LayerGradient
    let document: DesignDocument
    let zoom: CGFloat
    @Environment(\.undoManager) private var undoManager

    private static let space = "gradientEdit"

    var body: some View {
        let size = layer.frame.size
        let start = CGPoint(x: gradient.start.x * size.width, y: gradient.start.y * size.height)
        let end = CGPoint(x: gradient.end.x * size.width, y: gradient.end.y * size.height)
        let stops = gradient.sortedStops
        ZStack(alignment: .topLeading) {
            Path { path in
                path.move(to: start)
                path.addLine(to: end)
            }
            .stroke(Color.white, lineWidth: 1.5 / zoom)
            .shadow(color: .black.opacity(0.5), radius: 1 / zoom)
            .allowsHitTesting(false)
            if gradient.kind == .radial {
                let radius = gradient.radius(in: size)
                Circle()
                    .stroke(Color.white.opacity(0.8), style: StrokeStyle(lineWidth: 1 / zoom, dash: [4 / zoom, 3 / zoom]))
                    .frame(width: radius * 2, height: radius * 2)
                    .position(start)
                    .allowsHitTesting(false)
            }
            handle(at: start, color: stops.first?.color.color ?? .white, isStart: true)
            handle(at: end, color: stops.last?.color.color ?? .white, isStart: false)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .coordinateSpace(.named(Self.space))
        // Drawn and dragged the way the layer is: mirrored, then turned around its middle.
        .scaleEffect(x: layer.flipX ? -1 : 1, y: layer.flipY ? -1 : 1)
        .rotationEffect(.degrees(layer.rotation))
        .offset(x: layer.frame.minX, y: layer.frame.minY)
    }

    private func handle(at point: CGPoint, color: Color, isStart: Bool) -> some View {
        let diameter = 14 / zoom
        return ZStack {
            Checkerboard(square: 3 / zoom)
            Circle().fill(color)
        }
        .clipShape(Circle())
        .overlay { Circle().strokeBorder(Color.white, lineWidth: 2 / zoom) }
        .shadow(color: .black.opacity(0.4), radius: 2 / zoom)
        .frame(width: diameter, height: diameter)
        // A bigger target than the circle itself.
        .padding(4 / zoom)
        .contentShape(Circle())
        .position(point)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                .onChanged { drag in move(isStart: isStart, to: drag.location) }
        )
        .help(isStart ? "Drag to move where the gradient starts" : "Drag to move where the gradient ends")
    }

    private func move(isStart: Bool, to location: CGPoint) {
        let size = layer.frame.size
        let unit = CGPoint(x: size.width > 0 ? location.x / size.width : 0,
                           y: size.height > 0 ? location.y / size.height : 0)
        document.updateLayer(layer.id, actionName: "Move Gradient", undoManager: undoManager,
                             coalesceKey: "Move Gradient-\(layer.id)") {
            if isStart { $0.gradient?.start = unit } else { $0.gradient?.end = unit }
        }
    }
}

private extension View {
    /// Shown and usable, or else still taking up its room but invisible, unclickable and
    /// left out for VoiceOver.
    func tabVisible(_ visible: Bool) -> some View {
        opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
            .accessibilityHidden(!visible)
    }
}
