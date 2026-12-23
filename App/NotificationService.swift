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
    nonisolated private static let rowKey = "rowID"
    nonisolated private static let urlKey = "url"

    private let state: NudgeState
    private let center: UNUserNotificationCenter?
    private var engine: NudgeEngine?
    private var intents = NudgeIntents()
    private var reviewCleanup: Task<Void, Never>?

    init(state: NudgeState, enabled: Bool) {
        self.state = state
        center = enabled ? .current() : nil
        super.init()
        guard let center else { return }
        center.delegate = self
        center.setNotificationCategories([UNNotificationCategory(
            identifier: Self.reviewCategory,
            actions: [
                UNNotificationAction(identifier: Action.open.rawValue, title: "Open", options: [.foreground]),
                UNNotificationAction(identifier: Action.snooze1h.rawValue, title: "Snooze 1h"),
                UNNotificationAction(identifier: Action.snoozeTomorrow.rawValue, title: "Snooze until tomorrow"),
                UNTextInputNotificationAction(identifier: Action.snoozeFor.rawValue, title: "Snooze for…",
                                              textInputButtonTitle: "Snooze", textInputPlaceholder: "2h, 4pm, mon"),
                UNNotificationAction(identifier: Action.startReview.rawValue, title: "Start review"),
            ],
            intentIdentifiers: [])])
    }

    func connect(engine: NudgeEngine, intents: NudgeIntents) {
        self.engine = engine
        self.intents = intents
    }

    /// Asked from `applicationDidFinishLaunching`; an `.accessory` app gets the prompt without activating.
    func authorize() {
        guard let center else { return }
        Task {
            do { _ = try await center.requestAuthorization(options: [.alert, .sound]) } catch {
                NSLog("Nudge: notification authorization failed: \(error.localizedDescription)")
            }
        }
    }

    func post(_ planned: PlannedNotification) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = planned.title
        content.body = planned.body
        switch planned.kind {
        case .newRequest, .redReminder:
            content.categoryIdentifier = Self.reviewCategory
            content.sound = .default
        case .authProblem, .actionFailed:
            break
        }
        var info: [String: String] = [:]
        info[Self.rowKey] = planned.rowID
        info[Self.urlKey] = planned.url?.absoluteString
        content.userInfo = info
        // Identifier = request key, so a repeat post replaces the banner instead of stacking.
        center.add(UNNotificationRequest(identifier: planned.id, content: content, trigger: nil))
    }

    func reconcileReviewNotifications(with snapshot: SyncSnapshot) {
        reviewCleanup?.cancel()
        reviewCleanup = nil
        guard let center, snapshot.isComplete else { return }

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

    /// Whether request banners play their own sound (authorized, sounds allowed), so other cues can stay quiet.
    func bannersPlaySound() async -> Bool {
        guard let center else { return false }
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
        let info = response.notification.request.content.userInfo
        let rowID = info[Self.rowKey] as? String
        let url = (info[Self.urlKey] as? String).flatMap(URL.init(string:))
        let text = (response as? UNTextInputNotificationResponse)?.userText
        await handle(action: action, rowID: rowID, url: url, text: text)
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
