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

    nonisolated static let reviewCategory = "REVIEW_REQUEST"
    nonisolated static let authoredCategory = "YOUR_PR"
    nonisolated private static let authoredReadyCategory = "YOUR_PR_READY"
    nonisolated private static let mergeKey = "authoredMerge"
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
    private var filteredReviewURLs: Set<URL> = []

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
        let merge = UNNotificationAction(identifier: AuthoredBanner.Merge.actionID, title: "Merge", options: [.foreground])
        let ready = UNNotificationCategory(identifier: Self.authoredReadyCategory,
                                           actions: [merge] + authored.actions.filter {
                                               $0.identifier != AuthoredBanner.Action.runActions.rawValue
                                           }, intentIdentifiers: [])
        center.setNotificationCategories([review, authored, ready, summary])
    }

    func connect(engine: NudgeEngine, intents: NudgeIntents) {
        self.engine = engine
        self.intents = intents
        observeChanges({ [state] in
            AuthoredBanner.reconciliation(in: state)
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
        let bannerMerge = state.settings.allowMergeFromBanners ? planned.bannerMerge : nil
        switch planned.kind {
        case .newRequest, .redReminder:
            content.categoryIdentifier = Self.reviewCategory
            content.sound = .default
        case .authored:
            if let bannerMerge {
                content.categoryIdentifier = Self.authoredReadyCategory
                content.body += "\nMerge method: \(bannerMerge.method.label)"
            } else {
                content.categoryIdentifier = planned.rowID == nil ? Self.authoredSummaryCategory : Self.authoredCategory
            }
            content.sound = .default
        case .authProblem, .actionFailed:
            break
        }
        var info: [String: Any] = [:]
        info[Self.rowKey] = planned.rowID
        info[Self.urlKey] = planned.url?.absoluteString
        if !planned.authoredStages.isEmpty { info[Self.stagesKey] = planned.authoredStages.mapValues(\.rawValue) }
        if let bannerMerge { info[Self.mergeKey] = try? JSONEncoder().encode(bannerMerge) }
        content.userInfo = info
        // Identifier = request key, so a repeat post replaces the banner instead of stacking.
        center.add(UNNotificationRequest(identifier: planned.id, content: content, trigger: nil))
    }

    func reconcileReviewNotifications(with snapshot: SyncSnapshot) {
        reviewCleanup?.cancel()
        reviewCleanup = nil
        let filtered = snapshot.filteredReviewURLs
        filteredReviewURLs = filtered
        guard snapshot.reviewsAreComplete || !filtered.isEmpty else { return }

        let waiting = Set(snapshot.prs.map(\.url))
        let remove: (UNNotificationRequest) -> Bool = { request in
            guard let url = Self.reviewURL(request) else { return false }
            return filtered.contains(url) || (snapshot.reviewsAreComplete && !waiting.contains(url))
        }
        reviewCleanup = Task {
            if !filtered.isEmpty {
                let pending = await center.pendingNotificationRequests()
                guard !Task.isCancelled else { return }
                let ids = pending.filter { request in
                    Self.reviewURL(request).map(filtered.contains) ?? false
                }.map(\.identifier)
                if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
            }
            let delivered = await center.deliveredNotifications()
            guard !Task.isCancelled else { return }
            let ids = delivered.map(\.request).filter(remove).map(\.identifier)
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }

    private func reconcileAuthoredNotifications(with reconciliation: AuthoredBanner.Reconciliation?) {
        authoredCleanup?.cancel()
        guard let reconciliation else { return }
        authoredCleanup = Task {
            if reconciliation.hasFilterMatches {
                let pending = await center.pendingNotificationRequests()
                guard !Task.isCancelled else { return }
                let matches = pending.filter { request in
                    Self.isAuthoredCategory(request.content.categoryIdentifier)
                        && reconciliation.matchesFilter(targets: Self.authoredTargets(request.content.userInfo))
                }.map(\.identifier)
                if !matches.isEmpty { center.removePendingNotificationRequests(withIdentifiers: matches) }
            }
            let delivered = await center.deliveredNotifications()
            guard !Task.isCancelled else { return }
            let obsolete = delivered.map(\.request).filter { request in
                Self.isAuthoredCategory(request.content.categoryIdentifier)
                    && reconciliation.shouldRemove(targets: Self.authoredTargets(request.content.userInfo))
            }.map(\.identifier)
            if !obsolete.isEmpty { center.removeDeliveredNotifications(withIdentifiers: obsolete) }
        }
    }

    nonisolated private static func isAuthoredCategory(_ category: String) -> Bool {
        category == authoredCategory || category == authoredReadyCategory || category == authoredSummaryCategory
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
        if let url = Self.reviewURL(notification.request), await isFilteredReview(url) { return [] }
        let content = notification.request.content
        if Self.isAuthoredCategory(content.categoryIdentifier),
           await isFilteredAuthored(Self.authoredTargets(content.userInfo)) { return [] }
        return [.banner, .list, .sound]
    }

    private func isFilteredReview(_ url: URL) -> Bool { filteredReviewURLs.contains(url) }

    private func isFilteredAuthored(_ targets: [String: Stage]) -> Bool {
        AuthoredBanner.reconciliation(in: state)?.matchesFilter(targets: targets) == true
    }

    nonisolated private static func reviewURL(_ request: UNNotificationRequest) -> URL? {
        guard request.content.categoryIdentifier == reviewCategory else { return nil }
        return (request.content.userInfo[urlKey] as? String).flatMap(URL.init(string:))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let action = response.actionIdentifier
        let content = response.notification.request.content
        let info = content.userInfo
        let rowID = info[Self.rowKey] as? String
        let url = (info[Self.urlKey] as? String).flatMap(URL.init(string:))
        if Self.isAuthoredCategory(content.categoryIdentifier) {
            let merge = (info[Self.mergeKey] as? Data).flatMap { try? JSONDecoder().decode(AuthoredBanner.Merge.self, from: $0) }
            await handleAuthored(action: action, rowID: rowID, url: url, stages: Self.authoredTargets(info), merge: merge)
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

    private func handleAuthored(action: String, rowID: String?, url: URL?, stages: [String: Stage], merge: AuthoredBanner.Merge?) {
        if action == AuthoredBanner.Merge.actionID {
            if merge?.perform(rowID: rowID, state: state, intents: intents) != true {
                alert(title: "Couldn't merge from this banner", body: "Open the PR to check its current status.", url: url)
            }
            return
        }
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
