import AppKit
import NudgeCore

@MainActor
struct AuthoredWritePresenter {
    func confirm(_ confirmation: AuthoredWriteConfirmation) async -> [WriteReviewer]? {
        let alert = NSAlert()
        alert.messageText = confirmation.title
        alert.informativeText = confirmation.detail
        alert.alertStyle = confirmation.action == .merge ? .warning : .informational
        let submit = alert.addButton(withTitle: confirmation.action.label)
        let cancel = alert.addButton(withTitle: "Cancel")
        submit.keyEquivalent = ""
        cancel.keyEquivalent = "\r"

        var picker: NSPopUpButton?
        if confirmation.action == .requestReview {
            let reviewers = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26), pullsDown: false)
            reviewers.addItems(withTitles: confirmation.reviewers.map(\.name))
            reviewers.setAccessibilityLabel("Reviewer")
            alert.accessoryView = reviewers
            alert.addButton(withTitle: "Choose on GitHub")
            picker = reviewers
        }

        let response = await present(alert)
        if response == .alertThirdButtonReturn, confirmation.action == .requestReview {
            NSWorkspace.shared.open(confirmation.pr.url)
        }
        guard response == .alertFirstButtonReturn else { return nil }
        if let picker, confirmation.reviewers.indices.contains(picker.indexOfSelectedItem) {
            return [confirmation.reviewers[picker.indexOfSelectedItem]]
        }
        return confirmation.reviewers
    }

    func show(_ problem: SyncProblem, pr: AuthoredPR) async {
        let alert = NSAlert()
        alert.messageText = problem.message
        alert.informativeText = problem.fix ?? ""
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Open on GitHub")
        if await present(alert) == .alertSecondButtonReturn { NSWorkspace.shared.open(pr.url) }
    }

    private func present(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        NSApp.activate()
        if let window = NSApp.keyWindow, window.styleMask.contains(.titled), window.isVisible,
           window.attachedSheet == nil {
            return await withCheckedContinuation { continuation in
                alert.beginSheetModal(for: window) { continuation.resume(returning: $0) }
            }
        }
        return alert.runModal()
    }
}
