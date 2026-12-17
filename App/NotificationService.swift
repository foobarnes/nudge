import AppKit
import NudgeCore
import UserNotifications

/// Posts the engine's planned banners and the shell's own alerts, and routes banner actions back to intents.
@MainActor
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {
    enum Action: String {
        case open = "OPEN"
        case snooze1h = "SNOOZE_1H"
        case snoozeTomorrow = "SNOOZE_TOMORROW"
        case snoozeFor = "SNOOZE_FOR"
        case startReview = "START_REVIEW"
    }

    static let reviewCategory = "REVIEW_REQUEST"
    nonisolated static let authoredCategory = "YOUR_PR"
    nonisolated private static let authoredSummaryCategory = "YOUR_PR_SUMMARY"
    nonisolated private static let rowKey = "rowID"
    nonisolated private static let urlKey = "url"
    nonisolated private static let stagesKey = "authoredStages"

    private let state: NudgeState
    private let center = UNUserNotificationCenter.current()
    private var engine: NudgeEngine?
    private var intents = NudgeIntents()
    private var reviewCleanup: Task<Void, Never>?
    private var authoredCleanup: Task<Void, Never>?

    init(state: NudgeState) {
        self.state = state
        super.init()
        center.delegate = self
        let review = UNNotificationCategory(
            identifier: Self.reviewCategory,
            actions: [
                UNNotificationAction(identifier: Action.open.rawValue, title: "Open", options: [.foreground]),
                UNNotificationAction(identifier: Action.snooze1h.rawValue, title: "Snooze 1h"),
                UNNotificationAction(identifier: Action.snoozeTomorrow.rawValue, title: "Snooze until tomorrow"),
                UNTextInputNotificationAction(identifier: Action.snoozeFor.rawValue, title: "Snooze for…",
                                              textInputButtonTitle: "Snooze", textInputPlaceholder: "2h, 4pm, mon"),
                UNNotificationAction(identifier: Action.startReview.rawValue, title: "Start review"),
            ],
            intentIdentifiers: [])
        let open = UNNotificationAction(identifier: Action.open.rawValue, title: "Open", options: [.foreground])
        let authored = UNNotificationCategory(identifier: Self.authoredCategory, actions: [
            open,
            UNNotificationAction(identifier: AuthoredBanner.Action.runActions.rawValue, title: "Run actions"),
            UNNotificationAction(identifier: AuthoredBanner.Action.mute.rawValue, title: "Mute this PR"),
            UNNotificationAction(identifier: AuthoredBanner.Action.snooze1h.rawValue, title: "Snooze 1 hour"),
            UNNotificationAction(identifier: AuthoredBanner.Action.snoozeTomorrow.rawValue, title: "Snooze until tomorrow"),
        ], intentIdentifiers: [])
        let summary = UNNotificationCategory(identifier: Self.authoredSummaryCategory, actions: [open], intentIdentifiers: [])
        center.setNotificationCategories([review, authored, summary])
    }

    func connect(engine: NudgeEngine, intents: NudgeIntents) {
        self.engine = engine
        self.intents = intents
        observeChanges({ [state] in
            Self.authoredStages(in: state)
        }) { [weak self] in self?.reconcileAuthoredNotifications(with: $0) }
    }

    /// Asked from `applicationDidFinishLaunching`; an `.accessory` app gets the prompt without activating.
    func authorize() {
        Task {
            do { _ = try await center.requestAuthorization(options: [.alert, .sound]) } catch {
                NSLog("Nudge: notification authorization failed: \(error.localizedDescription)")
            }
        }
    }

    func post(_ planned: PlannedNotification) {
        let content = UNMutableNotificationContent()
        content.title = planned.title
        content.body = planned.body
        switch planned.kind {
        case .newRequest, .redReminder:
            content.categoryIdentifier = Self.reviewCategory
            content.sound = .default
        case .authored:
            content.categoryIdentifier = planned.rowID == nil ? Self.authoredSummaryCategory : Self.authoredCategory
            content.sound = .default
        case .authProblem, .actionFailed:
            break
        }
        var info: [String: Any] = [:]
        info[Self.rowKey] = planned.rowID
        info[Self.urlKey] = planned.url?.absoluteString
        if !planned.authoredStages.isEmpty { info[Self.stagesKey] = planned.authoredStages.mapValues(\.rawValue) }
        content.userInfo = info
        // Identifier = request key, so a repeat post replaces the banner instead of stacking.
        center.add(UNNotificationRequest(identifier: planned.id, content: content, trigger: nil))
    }

    func reconcileReviewNotifications(with snapshot: SyncSnapshot) {
        reviewCleanup?.cancel()
        reviewCleanup = nil
        guard snapshot.reviewsAreComplete else { return }

        let waiting = Set(snapshot.prs.map { $0.url.absoluteString })
        reviewCleanup = Task {
            let delivered = await center.deliveredNotifications()
            guard !Task.isCancelled else { return }

            let ids = delivered.compactMap { notification -> String? in
                let content = notification.request.content
                guard content.categoryIdentifier == Self.reviewCategory,
                      let url = content.userInfo[Self.urlKey] as? String,
                      !waiting.contains(url) else { return nil }
                return notification.request.identifier
            }
            if !ids.isEmpty {
                center.removeDeliveredNotifications(withIdentifiers: ids)
            }
        }
    }

    private static func authoredStages(in state: NudgeState) -> [String: Stage]? {
        guard state.settings.trackAuthored else { return [:] }
        guard state.authoredIsComplete, state.viewerLogin != nil else { return nil }
        return AuthoredBanner.stages(in: state.authoredRows)
    }

    private func reconcileAuthoredNotifications(with stages: [String: Stage]?) {
        authoredCleanup?.cancel()
        guard let stages else { return }
        authoredCleanup = Task {
            let delivered = await center.deliveredNotifications()
            guard !Task.isCancelled else { return }
            let obsolete = delivered.compactMap { notification -> String? in
                let content = notification.request.content
                guard Self.isAuthoredCategory(content.categoryIdentifier),
                      !AuthoredBanner.isCurrent(targets: Self.authoredTargets(content.userInfo), stages: stages)
                else { return nil }
                return notification.request.identifier
            }
            if !obsolete.isEmpty { center.removeDeliveredNotifications(withIdentifiers: obsolete) }
        }
    }

    nonisolated private static func isAuthoredCategory(_ category: String) -> Bool {
        category == authoredCategory || category == authoredSummaryCategory
    }

    nonisolated private static func authoredTargets(_ info: [AnyHashable: Any]) -> [String: Stage] {
        (info[stagesKey] as? [String: String] ?? [:]).compactMapValues(Stage.init(rawValue:))
    }

    /// Whether request banners play their own sound (authorized, sounds allowed), so other cues can stay quiet.
    func bannersPlaySound() async -> Bool {
        let settings = await center.notificationSettings()
        return settings.authorizationStatus == .authorized && settings.soundSetting == .enabled
    }

    /// A shell-originated banner without actions (action failures, permissions, unreadable snooze text).
    func alert(title: String, body: String, url: URL? = nil, id: String = UUID().uuidString) {
        post(PlannedNotification(id: id, kind: .actionFailed, title: title, body: body, rowID: nil, url: url))
    }

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let action = response.actionIdentifier
        let content = response.notification.request.content
        let info = content.userInfo
        let rowID = info[Self.rowKey] as? String
        let url = (info[Self.urlKey] as? String).flatMap(URL.init(string:))
        if Self.isAuthoredCategory(content.categoryIdentifier) {
            await handleAuthored(action: action, rowID: rowID, url: url, stages: Self.authoredTargets(info))
        } else {
            let text = (response as? UNTextInputNotificationResponse)?.userText
            await handle(action: action, rowID: rowID, url: url, text: text)
        }
    }

    private func handle(action: String, rowID: String?, url: URL?, text: String?) {
        let row = rowID.flatMap { engine?.row(withID: $0) }
        guard let row else {
            // The row is gone (reviewed, hidden) or this banner isn't about a row: just open its link.
            if action == UNNotificationDefaultActionIdentifier || action == Action.open.rawValue, let url {
                NSWorkspace.shared.open(url)
            }
            return
        }
        switch Action(rawValue: action) {
        case .open: intents.open(row)
        case .snooze1h: intents.snooze(row, .minutes(60))
        case .snoozeTomorrow: intents.snooze(row, .untilTomorrow)
        case .startReview: intents.startReview(row, nil)
        case .snoozeFor: snooze(row, text: text ?? "")
        case nil: if action == UNNotificationDefaultActionIdentifier { intents.open(row) }
        }
    }

    private func handleAuthored(action: String, rowID: String?, url: URL?, stages: [String: Stage]) {
        if action == UNNotificationDefaultActionIdentifier || action == Action.open.rawValue {
            if let url { NSWorkspace.shared.open(url) }
            else { intents.openDropdown() }
            return
        }
        AuthoredBanner.Action(rawValue: action)?.perform(rowID: rowID, stages: stages, rows: state.authoredRows,
                                                        intents: intents)
    }

    private func snooze(_ row: PRRow, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let until = SnoozeParser.parse(trimmed, now: .now, config: state.settings.workHours) else {
            alert(title: "Couldn't read “\(trimmed)”", body: "Try 45m, 2h, 4pm, tomorrow, or mon.")
            return
        }
        intents.snooze(row, .until(until))
        intents.updateSettings { $0.lastCustomSnoozeText = trimmed }
    }
}
