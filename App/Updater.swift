import AppKit
import NudgeCore
import Sparkle

/// Sparkle updates for release builds. The feed URL and public key come from Info.plist; local builds have no key,
/// so the updater stays off and never replaces a dev build.
@MainActor
final class Updater: NSObject, SPUUpdaterDelegate {
    private var controller: SPUStandardUpdaterController?
    private let state: NudgeState
    /// The update the last check found, for the banner's Skip.
    private var availableItem: SUAppcastItem?

    init(state: NudgeState) {
        self.state = state
        super.init()
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        guard !key.isEmpty else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
        self.controller = controller
        state.updates = UpdateStatus(lastChecked: controller.updater.lastUpdateCheckDate,
                                     checksAutomatically: controller.updater.automaticallyChecksForUpdates)
    }

    var isEnabled: Bool { controller != nil }

    /// Activates first: Nudge is a menu bar app, so Sparkle's modal alert would otherwise open behind other apps'
    /// windows and swallow every click in Nudge until it's found.
    func checkForUpdates() {
        NSApp.activate()
        controller?.checkForUpdates(nil)
    }

    /// Settings → About: checks without Sparkle's alerts and reports into `state.updates`. Installing goes through
    /// `checkForUpdates()`, which shows Sparkle's own prompt for the update found here.
    func checkForUpdateInformation() {
        guard let updater = controller?.updater, updater.canCheckForUpdates else { return }
        state.updates?.phase = .checking
        updater.checkForUpdateInformation()
    }

    /// The banner's Skip. Sparkle has no public call for this, so it records the skip the way its own Skip This
    /// Version button does (`SPUSkippedUpdate`), under the same user-defaults keys it reads back before every
    /// background check. The keys have been stable since Sparkle 1.
    func skipAvailableUpdate() {
        guard let item = availableItem else { return }
        let defaults = UserDefaults.standard
        if item.isMajorUpgrade, let major = item.minimumAutoupdateVersion {
            defaults.set(major, forKey: "SUSkippedMajorVersion")
            defaults.set(item.versionString, forKey: "SUSkippedMajorSubreleaseVersion")
        } else {
            defaults.set(item.versionString, forKey: "SUSkippedVersion")
        }
        availableItem = nil
        state.updates?.phase = .idle
    }

    func setChecksAutomatically(_ on: Bool) {
        controller?.updater.automaticallyChecksForUpdates = on
        state.updates?.checksAutomatically = on
    }

    /// A menu bar app rarely quits, so an update downloaded in the background would wait forever for "install on
    /// quit". Install and relaunch right away instead; it takes about a second.
    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                             immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        immediateInstallHandler()
        return true
    }

    // Every check reports here, including the hourly background one and the menu's "Check for Updates…".

    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        MainActor.assumeIsolated {
            availableItem = item
            state.updates?.phase = .available(version: version)
        }
    }

    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        MainActor.assumeIsolated { state.updates?.phase = .upToDate }
    }

    /// The buttons in Sparkle's prompt. Skip clears the banner for good: background checks (and the About check,
    /// which also runs as one) leave skipped versions out. Remind Me Later keeps it up.
    nonisolated func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice,
                             forUpdate updateItem: SUAppcastItem, state updateState: SPUUserUpdateState) {
        let version = updateItem.displayVersionString
        let installing = choice == .install || updateState.stage == .installing
        MainActor.assumeIsolated {
            switch choice {
            case .skip: state.updates?.phase = .idle
            default: state.updates?.phase = installing ? .installing(version: version) : .available(version: version)
            }
        }
    }

    nonisolated func userDidCancelDownload(_ updater: SPUUpdater) {
        MainActor.assumeIsolated { backToAvailable() }
    }

    nonisolated func updater(_ updater: SPUUpdater, failedToDownloadUpdate item: SUAppcastItem, error: any Error) {
        let message = error.localizedDescription
        MainActor.assumeIsolated { state.updates?.phase = .failed(message: message) }
    }

    nonisolated func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        let error = error as NSError?
        let canceled = error?.code == Int(SUError.installationCanceledError.rawValue)
        let benign: Set<Int> = [Int(SUError.noUpdateError.rawValue), Int(SUError.installationCanceledError.rawValue)]
        let message = error.flatMap { benign.contains($0.code) ? nil : $0.localizedDescription }
        MainActor.assumeIsolated {
            if canceled { backToAvailable() }
            guard var updates = state.updates else { return }
            if let message {
                updates.phase = .failed(message: message)
            } else {
                updates.lastChecked = .now
                if updates.phase == .checking { updates.phase = .idle }
            }
            state.updates = updates
        }
    }

    /// An install that stopped short (download canceled, authorization declined) puts the banner back.
    private func backToAvailable() {
        if case let .installing(version) = state.updates?.phase { state.updates?.phase = .available(version: version) }
    }
}
