import SwiftUI

extension View {
    /// The look of the panels floating over the canvas: a rounded sheet of material with a
    /// thin edge and a soft shadow, the window's full height unless collapsed to its title bar.
    func floatingPanel(width: CGFloat, isCollapsed: Bool) -> some View {
        frame(width: width)
            .frame(maxHeight: isCollapsed ? nil : .infinity, alignment: .top)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: FloatingPanel.cornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: FloatingPanel.cornerRadius)
                    .strokeBorder(Color(nsColor: .separatorColor))
            }
            .clipShape(RoundedRectangle(cornerRadius: FloatingPanel.cornerRadius))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
    }
}

extension View {
    /// Shows a floating panel, or slides it off toward `edge` and fades it out. A hidden
    /// panel stays in place, unseen and untouchable, so it keeps its state.
    func panelVisibility(_ isShown: Bool, edge: HorizontalEdge) -> some View {
        let away = FloatingPanel.width / 3 * (edge == .leading ? -1 : 1)
        return opacity(isShown ? 1 : 0)
            .offset(x: isShown ? 0 : away)
            .allowsHitTesting(isShown)
            .accessibilityHidden(!isShown)
    }
}

enum FloatingPanel {
    static let width: CGFloat = 240
    static let cornerRadius: CGFloat = 10
    /// The gap between a panel and the canvas's edges.
    static let inset: CGFloat = 8
}

/// A floating panel's title, which collapses the panel to its title bar when clicked, and
/// opens it again.
struct PanelCollapseButton: View {
    let title: String
    @Binding var isCollapsed: Bool

    var body: some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { isCollapsed.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
            }
            .padding(.leading, 12)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isCollapsed ? "Show \(title)" : "Collapse \(title)")
    }
}

/// The Design panel, floating over the right edge of the canvas: the selection's
/// position, size, appearance and fill. Collapses to its title bar like Layers.
struct DesignPanel: View {
    let document: DesignDocument
    /// Collapsed to its title bar. Saved with the file, and the default for new files.
    @State private var isCollapsed: Bool

    init(document: DesignDocument) {
        self.document = document
        _isCollapsed = State(initialValue: document.viewState.designPanelCollapsed)
    }

    var body: some View {
        VStack(spacing: 0) {
            PanelCollapseButton(title: "Design", isCollapsed: $isCollapsed)
            if !isCollapsed {
                Divider()
                InspectorView(document: document)
            }
        }
        .floatingPanel(width: FloatingPanel.width, isCollapsed: isCollapsed)
        .onChange(of: isCollapsed) { _, collapsed in
            document.updateViewState(makeDefault: true) { $0.designPanelCollapsed = collapsed }
        }
    }
}
