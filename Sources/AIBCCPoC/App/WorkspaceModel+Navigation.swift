import Foundation

/// Leaving an open edit asks first, whichever way the user navigates
/// (sidebar, barrack list, ⌘K, notices) — r5: only the document list asked.
/// The model's own entry points that move the user (⌘⇧A, the terminal and
/// pane menus, search hits, notices, new panes) guard themselves, so no
/// caller can skip the question (r6).
struct PendingNavigation {
    /// Whether there is still somewhere to go, asked before the edit is discarded.
    let leads: @MainActor () -> Bool
    let action: @MainActor () -> Void
}

extension WorkspaceModel {
    func navigate(_ action: @escaping @MainActor () -> Void) {
        navigate(while: { true }, action)
    }

    func navigate(while leads: @escaping @MainActor () -> Bool, _ action: @escaping @MainActor () -> Void) {
        guard editInProgress else { return action() }
        pendingNavigation = PendingNavigation(leads: leads, action: action)
        isConfirmingNavigation = true
    }

    /// The user chose to discard the edit. With nowhere left to go (the
    /// session ended while the question was open), the edit stays.
    func confirmNavigation() {
        let pending = pendingNavigation
        cancelNavigation()
        guard pending?.leads() != false else { return }
        editInProgress = false
        // The editor drops its buffer even where the action leaves it on
        // screen; clearing the flag alone left a dirty editor unguarded (r6).
        discardRevision += 1
        pending?.action()
    }

    /// A session record of the selected barrack, in History.
    func openSessionRecord(_ id: String) {
        navigate { [weak self] in
            self?.showRecord(id)
        }
    }

    func cancelNavigation() {
        pendingNavigation = nil
        isConfirmingNavigation = false
    }
}
