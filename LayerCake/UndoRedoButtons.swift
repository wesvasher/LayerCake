import SwiftUI

/// Undo and Redo in the top bar, like Edit → Undo (⌘Z) and Redo (⇧⌘Z). Each is off when
/// there's nothing to undo or redo, and its tooltip names what it would undo or redo.
struct UndoRedoButtons: View {
    let undoManager: UndoManager?

    @State private var canUndo = false
    @State private var canRedo = false
    @State private var undoTitle = "Undo"
    @State private var redoTitle = "Redo"

    var body: some View {
        ControlGroup {
            Button {
                undoManager?.undo()
            } label: {
                Label("Undo", systemImage: "arrow.uturn.backward")
            }
            .disabled(!canUndo)
            .help("\(undoTitle) (⌘Z)")

            Button {
                undoManager?.redo()
            } label: {
                Label("Redo", systemImage: "arrow.uturn.forward")
            }
            .disabled(!canRedo)
            .help("\(redoTitle) (⇧⌘Z)")
        }
        .onAppear(perform: refresh)
        .onChange(of: undoManager) { refresh() }
        // UndoManager doesn't tell SwiftUI when it changes, but it does post these. Not its
        // checkpoint notification: asking canUndo posts that, which would loop forever.
        .onReceive(NotificationCenter.default.publisher(for: .NSUndoManagerDidCloseUndoGroup)) { refresh(from: $0) }
        .onReceive(NotificationCenter.default.publisher(for: .NSUndoManagerDidUndoChange)) { refresh(from: $0) }
        .onReceive(NotificationCenter.default.publisher(for: .NSUndoManagerDidRedoChange)) { refresh(from: $0) }
    }

    /// Updates the buttons when the notification is about this window's undo manager.
    private func refresh(from notification: Notification) {
        guard let undoManager, notification.object as? UndoManager === undoManager else { return }
        refresh()
    }

    private func refresh() {
        canUndo = undoManager?.canUndo ?? false
        canRedo = undoManager?.canRedo ?? false
        undoTitle = undoManager?.undoMenuItemTitle ?? "Undo"
        redoTitle = undoManager?.redoMenuItemTitle ?? "Redo"
    }
}
