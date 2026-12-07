import AppKit
import SwiftUI

/// How a window's file stands, for the save status in the top bar.
enum SaveStatus: Equatable {
    /// A new file that hasn't been given a name and place yet.
    case neverSaved
    /// Changes not yet written to the file.
    case edited
    case saving
    case saved

    /// The status of a file at `fileURL` (nil for a new one), with unsaved changes or not,
    /// while a save is under way or not.
    static func of(fileURL: URL?, isEdited: Bool, isSaving: Bool) -> SaveStatus {
        guard fileURL != nil else { return .neverSaved }
        if isSaving { return .saving }
        return isEdited ? .edited : .saved
    }

    var title: String {
        switch self {
        case .neverSaved: "Not Saved"
        case .edited: "Edited"
        case .saving: "Saving…"
        case .saved: "Saved"
        }
    }

    var systemImage: String {
        switch self {
        case .neverSaved: "exclamationmark.circle"
        case .edited: "circle.dotted"
        case .saving: "arrow.triangle.2.circlepath"
        case .saved: "checkmark.circle"
        }
    }

    var help: String {
        switch self {
        case .neverSaved: "This file hasn't been saved yet. Click to choose where to save it."
        case .edited: "Saving shortly"
        case .saving: "Saving your changes"
        case .saved: "All changes are saved"
        }
    }
}

/// Saves the window's file a moment after each change, rather than waiting for macOS's
/// own occasional autosave, and reports how saving is going. Changes are noticed through
/// the file's undo manager, which every edit goes through. A new, unnamed file isn't
/// saved until it's given a name with File → Save.
struct AutosaveReader: NSViewRepresentable {
    @Binding var status: SaveStatus

    /// How long after the last change the file is saved, so a burst of edits saves once.
    static let delay: Duration = .seconds(1)

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onStatus = { status = $0 }
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.onStatus = { status = $0 }
    }

    final class ReaderView: NSView {
        var onStatus: (SaveStatus) -> Void = { _ in }
        private var observers: [NSObjectProtocol] = []
        private var saveTask: Task<Void, Never>?
        private var refreshTimer: Timer?
        private var isSaving = false
        /// When the last change came, if it hasn't been saved yet. The document only
        /// counts a change as unsaved a moment after it's made, so this covers the gap.
        private var unsavedChangeTime: Date?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private var document: NSDocument? {
            window?.windowController?.document as? NSDocument
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopWatching()
            guard window != nil else { return }
            // The window's document is attached once the window is set up.
            Task { @MainActor [weak self] in
                await Task.yield()
                self?.startWatching()
            }
        }

        private func startWatching() {
            guard let document, let undoManager = document.undoManager else { return }
            let center = NotificationCenter.default
            for name in [Notification.Name.NSUndoManagerDidCloseUndoGroup, .NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
                observers.append(center.addObserver(forName: name, object: undoManager, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.changed() }
                })
            }
            // Saves made another way, such as ⌘S or Save As, show up here too.
            refreshTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            report()
        }

        /// Catches saves made another way: once the document says it's clean, well after
        /// the last change, that change is saved.
        private func refresh() {
            if let time = unsavedChangeTime, Date.now.timeIntervalSince(time) > 2,
               let document, !document.isDocumentEdited, !isSaving {
                unsavedChangeTime = nil
            }
            report()
        }

        private func stopWatching() {
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            refreshTimer?.invalidate()
            refreshTimer = nil
            saveTask?.cancel()
        }

        /// Something changed: save once things have settled.
        private func changed() {
            unsavedChangeTime = .now
            report()
            saveTask?.cancel()
            saveTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: AutosaveReader.delay)
                guard !Task.isCancelled else { return }
                self?.save()
            }
        }

        private func save() {
            guard let document, document.fileURL != nil, unsavedChangeTime != nil || document.isDocumentEdited, !isSaving else {
                report()
                return
            }
            isSaving = true
            report()
            // The same as File → Save, so the window's "Edited" note clears too.
            document.save(nil)
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(400))
                guard let self else { return }
                isSaving = false
                // Unless another change came in while saving.
                if let time = unsavedChangeTime, Date.now.timeIntervalSince(time) >= 0.4 { unsavedChangeTime = nil }
                report()
            }
        }

        private func report() {
            guard let document else { return }
            onStatus(SaveStatus.of(fileURL: document.fileURL, isEdited: unsavedChangeTime != nil || document.isDocumentEdited,
                                   isSaving: isSaving))
        }

        isolated deinit {
            stopWatching()
        }
    }
}

/// The save status in the top bar: Saved, Saving…, Edited or Not Saved. Clicking it on a
/// file that's never been saved asks where to save it.
struct SaveStatusView: View {
    let status: SaveStatus

    var body: some View {
        Button {
            // File → Save, for the window this is in.
            NSApp.sendAction(#selector(NSDocument.save(_:)), to: nil, from: nil)
        } label: {
            Label(status.title, systemImage: status.systemImage)
                .labelStyle(.titleAndIcon)
                .font(.callout)
                .foregroundStyle(status == .neverSaved ? Color.orange : .secondary)
                .contentTransition(.symbolEffect(.replace))
                .padding(.horizontal, 6)
        }
        .buttonStyle(.plain)
        .disabled(status != .neverSaved)
        .help(status.help)
        .animation(.snappy(duration: 0.2), value: status)
    }
}
