import AppKit
import SwiftUI

/// A name in a panel that becomes a text field while it's being renamed: Return or
/// clicking elsewhere keeps the new name, Escape keeps the old one. An empty name is
/// ignored. Which item is being renamed is `DesignDocument.renamingID`.
struct RenamableName: View {
    let name: String
    let isRenaming: Bool
    var font: Font = .body
    /// Called with the new name, trimmed, when it differs from the old one.
    let rename: (String) -> Void
    /// Called when renaming ends, either way.
    let finish: () -> Void

    @State private var draft = ""
    @State private var isActive = false
    @FocusState private var isFocused: Bool

    var body: some View {
        if isRenaming {
            TextField("Name", text: $draft)
                .textFieldStyle(.plain)
                .font(font)
                .focused($isFocused)
                .onAppear {
                    draft = name
                    isActive = true
                    // Once the field is in the window; focusing selects the whole name.
                    DispatchQueue.main.async { isFocused = true }
                }
                .onSubmit { end(keeping: true) }
                .onExitCommand { end(keeping: false) }
                .onChange(of: isFocused) { was, now in
                    if was && !now { end(keeping: true) }
                }
                .onDisappear { end(keeping: true) }
        } else {
            Text(name)
                .font(font)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private func end(keeping: Bool) {
        guard isActive else { return }
        isActive = false
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if keeping, !trimmed.isEmpty, trimmed != name { rename(trimmed) }
        finish()
    }

    /// Whether the click being handled is the second of a double-click.
    @MainActor static var isDoubleClick: Bool { (NSApp.currentEvent?.clickCount ?? 0) == 2 }
}
