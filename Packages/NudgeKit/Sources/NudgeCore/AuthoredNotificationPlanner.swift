import Foundation

/// Plans authored cues and banners from successful snapshots and the work clock, independently of review requests.
struct AuthoredNotificationPlanner {
    struct Plan {
        var cueIDs: Set<String> = []
        var banners: [PlannedNotification] = []
    }

    private struct Entry {
        var pr: AuthoredPR
        var reminderFrom: Date
        var pending: AuthoredEvent?
        var approvalAuthor: String?
    }

    private var entries: [String: Entry] = [:]
    // Keep stage history across capped omissions. Only rows in the latest successful snapshot can deliver updates.
    private var snapshotIDs: Set<String> = []
    private var excludedIDs: Set<String> = []
    private var seeded = false
    private(set) var mutedStages: [String: Stage]
    private(set) var snoozes: [String: Date]

    init(mutedStages: [String: Stage] = [:], snoozes: [String: Date] = [:]) {
        self.mutedStages = mutedStages
        self.snoozes = snoozes
    }

    mutating func ingest(_ prs: [AuthoredPR], at now: Date, settings: NudgeSettings, calendar: Calendar,
                         isComplete: Bool = true) -> Plan {
        var next = isComplete ? [:] : entries
        snapshotIDs = Set(prs.map(\.id))
        for pr in prs {
            let previous = entries[pr.id]
            var entry = previous ?? Entry(pr: pr, reminderFrom: now)
            entry.pr = pr
            if previous?.pr.stage != pr.stage {
                entry.reminderFrom = now
                entry.pending = seeded ? Self.event(for: pr.stage) : nil
                // A young PR present on startup can still reach the one-hour mark while we watch it.
                if !seeded, pr.stage == .noReviewer, now.timeIntervalSince(pr.createdAt) < 3600 {
                    entry.pending = .noReviewer
                }
            }
            if seeded, pr.stage == .partial {
                let oldApprovals = Set(previous?.pr.reviewers.filter { $0.verdict == .approved }.map(\.login) ?? [])
                let approvers = pr.reviewers.filter { $0.verdict == .approved }.map(\.login)
                if let newApproval = approvers.first(where: { !oldApprovals.contains($0) }) {
                    entry.pending = .approvalProgress
                    entry.approvalAuthor = newApproval
                } else if entry.pending == .approvalProgress,
                          !approvers.contains(where: { $0 == entry.approvalAuthor }) {
                    entry.pending = nil
                }
            }
            if excludedIDs.contains(pr.id) { entry.pending = nil }
            next[pr.id] = entry
        }
        entries = next
        mutedStages = mutedStages.filter { id, stage in
            if !isComplete, !snapshotIDs.contains(id) { return true }
            return entries[id]?.pr.stage == stage
        }
        seeded = true
        return tick(at: now, settings: settings, calendar: calendar)
    }

    mutating func setExclusions(_ ids: Set<String>) {
        excludedIDs = ids
        for id in ids { entries[id]?.pending = nil }
    }

    mutating func mute(_ pr: AuthoredPR) {
        mutedStages[pr.id] = pr.stage
        entries[pr.id]?.pending = nil
    }

    mutating func snooze(_ pr: AuthoredPR, until: Date) {
        entries[pr.id]?.pending = nil
        snoozes[pr.id] = until
    }

    mutating func unsnooze(_ id: String) {
        snoozes[id] = nil
    }

    mutating func expireSnoozes(at now: Date) {
        snoozes = snoozes.filter { $0.value > now }
    }

    func snoozedUntil(_ id: String, at now: Date) -> Date? {
        snoozes[id].flatMap { $0 > now ? $0 : nil }
    }

    static func level(for pr: AuthoredPR, settings: NudgeSettings) -> NotifyLevel {
        RuleResolver.level(repo: pr.repo, orgRules: settings.authoredOrgRules, repoRules: settings.authoredRepoRules)
    }

    mutating func tick(at now: Date, settings: NudgeSettings, calendar: Calendar) -> Plan {
        let working = settings.workHours.weekdays.isEmpty
            || WorkTime.isWorking(at: now, config: settings.workHours, calendar: calendar)
        var plan = Plan()
        var updates: [Update] = []
        for id in snapshotIDs where !excludedIDs.contains(id) {
            guard var entry = entries[id] else { continue }
            defer { entries[id] = entry }
            let pr = entry.pr
            guard pr.mergedExpiry.map({ $0 > now }) ?? true else { continue }
            let level = Self.level(for: pr, settings: settings)
            guard settings.trackAuthored, settings.includeDrafts || !pr.isDraft, level != .hidden,
                  mutedStages[id] == nil, snoozedUntil(id, at: now) == nil else {
                entry.pending = nil
                continue
            }
            if let event = entry.pending {
                let alert = settings.authoredAlerts[event] ?? event.defaultAlert
                if alert == .off { entry.pending = nil }
                else if working, event != .noReviewer || now.timeIntervalSince(pr.createdAt) >= 3600 {
                    entry.pending = nil
                    entry.reminderFrom = now
                    plan.cueIDs.insert(id)
                    if alert == .banner, level == .notify {
                        updates.append(Self.update(event, pr: pr, approvalAuthor: entry.approvalAuthor))
                    }
                    continue
                }
            }
            guard working, entry.pending == nil, pr.stage.isYourMove, level == .notify,
                  let event = Self.event(for: pr.stage),
                  (settings.authoredAlerts[event] ?? event.defaultAlert) != .off,
                  settings.authoredReminder > 0,
                  WorkTime.elapsed(from: entry.reminderFrom, to: now, config: settings.workHours, calendar: calendar)
                    >= settings.authoredReminder else { continue }
            entry.reminderFrom = now
            plan.cueIDs.insert(id)
            guard (settings.authoredAlerts[event] ?? event.defaultAlert) == .banner else { continue }
            let hours = settings.authoredReminder / 3600
            let amount = hours == hours.rounded() ? "\(Int(hours))h" : DurationFormat.compact(settings.authoredReminder)
            updates.append(Update(pr: pr, title: "Still your move · \(amount) of work time", clause: "Still your move on #\(pr.number)"))
        }
        plan.banners = Self.banners(for: updates, combine: settings.combineAuthoredUpdates)
        return plan
    }

    private static func event(for stage: Stage) -> AuthoredEvent? {
        switch stage {
        case .failing: .checksFailed
        case .changes: .changesRequested
        case .comments: .comments
        case .conflict: .conflict
        case .ready: .ready
        case .noReviewer: .noReviewer
        case .merged: .merged
        default: nil
        }
    }

    private struct Update {
        let pr: AuthoredPR
        let title: String
        var detail: String? = nil
        let clause: String

        var banner: PlannedNotification {
            let body = "\(pr.repo)#\(pr.number) · \(pr.title)"
            return PlannedNotification(id: "authored-\(pr.id)-\(pr.stage.rawValue)", kind: .authored, title: title,
                                       body: detail.map { body + "\n" + $0 } ?? body, rowID: pr.id, url: pr.url,
                                       authoredStages: [pr.id: pr.stage], bannerMerge: AuthoredBanner.Merge(pr: pr))
        }
    }

    private static func update(_ event: AuthoredEvent, pr: AuthoredPR, approvalAuthor: String?) -> Update {
        let number = "#\(pr.number)"
        let review = pr.notificationReview
        let feedback = review?.excerpt.map { "“\($0)”" }
        switch event {
        case .checksFailed:
            let count = pr.checkCounts.failed
            let title = count == 0 ? "Checks failed" : count == 1 ? "1 check failed" : "\(count) checks failed"
            let names = pr.failingChecks.isEmpty ? nil : pr.failingChecks.joined(separator: ", ")
            return Update(pr: pr, title: title, detail: names, clause: "Checks failed on \(number)")
        case .changesRequested:
            let title = review.map { "\($0.author) requested changes" } ?? "Changes requested"
            return Update(pr: pr, title: title, detail: feedback, clause: "changes requested on \(number)")
        case .comments:
            let count = review?.inlineCommentCount ?? 0
            let comments = count == 0 ? "comments" : count == 1 ? "1 comment" : "\(count) comments"
            let title = review.map { "\($0.author) left \(comments)" } ?? "Review comments"
            return Update(pr: pr, title: title, detail: feedback, clause: "review comments on \(number)")
        case .conflict:
            return Update(pr: pr, title: "Conflicts with \(pr.baseRef)", detail: pr.diff.map { $0.files == 1 ? "1 file" : "\($0.files) files" },
                          clause: "merge conflict on \(number)")
        case .ready:
            let approvers = pr.reviewers.filter { $0.verdict == .approved }.map(\.login)
            let approved = approvers.isEmpty ? nil : "Approved by \(approvers.formatted(.list(type: .and)))"
            let total = pr.checkCounts.total
            let checks = total == 0 ? nil : total == 1 ? "1 check passed" : "\(total) checks passed"
            let detail = [approved, checks].compactMap { $0 }.joined(separator: " · ")
            return Update(pr: pr, title: "Ready to merge", detail: detail.isEmpty ? nil : detail, clause: "\(number) is ready to merge")
        case .noReviewer:
            return Update(pr: pr, title: "Nobody is reviewing", clause: "nobody is reviewing \(number)")
        case .approvalProgress:
            return Update(pr: pr, title: approvalAuthor.map { "\($0) approved" } ?? "New approval", clause: "\(number) approved")
        case .merged:
            return Update(pr: pr, title: "Merged", clause: "\(number) merged")
        }
    }

    private static func banners(for updates: [Update], combine: Bool) -> [PlannedNotification] {
        let urgency: [Stage] = [.failing, .changes, .comments, .conflict, .noReviewer, .ready]
        let ordered = updates.sorted { lhs, rhs in
            let a = lhs.pr, b = rhs.pr
            return (urgency.firstIndex(of: a.stage) ?? urgency.count, a.stageSince ?? a.createdAt, a.id)
                < (urgency.firstIndex(of: b.stage) ?? urgency.count, b.stageSince ?? b.createdAt, b.id)
        }
        guard combine, ordered.count > 1 else { return ordered.map(\.banner) }
        let targets = Dictionary(uniqueKeysWithValues: ordered.map { ($0.pr.id, $0.pr.stage) })
        let body = ordered.map(\.clause).joined(separator: " · ")
        let title = ordered.allSatisfy { $0.pr.stage.isYourMove }
            ? "\(ordered.count) of your PRs need you" : "Updates on \(ordered.count) of your PRs"
        return [PlannedNotification(id: "authored-combined", kind: .authored, title: title,
                                    body: body.prefix(1).uppercased() + body.dropFirst(), rowID: nil, url: nil,
                                    authoredStages: targets)]
    }
}


/// Validates actions against current authored rows, including banners that outlive a stage or account change.
public enum AuthoredBanner {
    public struct Merge: Codable, Hashable, Sendable {
        public static let actionID = "MERGE_AUTHORED"
        let headOID: String?
        let baseRef: String
        public let method: MergeMethod

        init?(pr: AuthoredPR) {
            guard pr.stage == .ready, !pr.githubReportsMergeBlocked, let method = pr.selectedMergeMethod else { return nil }
            headOID = pr.headOID
            baseRef = pr.baseRef
            self.method = method
        }

        @MainActor public func perform(rowID: String?, state: NudgeState, intents: NudgeIntents) -> Bool {
            guard state.settings.trackAuthored, state.settings.allowMergeFromBanners,
                  let row = state.authoredRows.first(where: { $0.id == rowID }), matches(row) else { return false }
            intents.mergeFromBanner(row, self)
            return true
        }

        func matches(_ row: AuthoredRow) -> Bool {
            AuthoredBanner.eligible(row) && Self(pr: row.pr) == self
        }
    }

    public enum Action: String, Sendable {
        case runActions = "RUN_AUTHORED_ACTIONS"
        case mute = "MUTE_AUTHORED"
        case snooze1h = "SNOOZE_1H"
        case snoozeTomorrow = "SNOOZE_TOMORROW"

        @MainActor public func perform(rowID: String?, stages: [String: Stage], rows: [AuthoredRow], intents: NudgeIntents) {
            guard let rowID, let row = rows.first(where: { $0.id == rowID }),
                  eligible(row), stages[rowID] == row.pr.stage else { return }
            switch self {
            case .runActions: intents.runFix(row, nil)
            case .mute: intents.mute(row)
            case .snooze1h: intents.snoozeAuthored(row, .minutes(60))
            case .snoozeTomorrow: intents.snoozeAuthored(row, .untilTomorrow)
            }
        }
    }

    public struct Reconciliation: Equatable {
        let stages: [String: Stage]
        var observedIDs: Set<String>?
        var filteredIDs: Set<String> = []

        public var hasFilterMatches: Bool { !filteredIDs.isEmpty }

        public func matchesFilter(targets: [String: Stage]) -> Bool {
            targets.keys.contains(where: filteredIDs.contains)
        }

        public func shouldRemove(targets: [String: Stage]) -> Bool {
            matchesFilter(targets: targets) || (targets.isEmpty && observedIDs?.isEmpty != true) || targets.contains { id, stage in
                (observedIDs?.contains(id) ?? true) && stages[id] != stage
            }
        }
    }

    @MainActor public static func reconciliation(in state: NudgeState) -> Reconciliation? {
        guard state.settings.trackAuthored else { return Reconciliation(stages: [:]) }
        let observedIDs = state.authoredIsComplete ? nil : state.authoredCappedIDs
        guard state.viewerLogin != nil else { return nil }
        let filteredIDs = state.filteredAuthoredIDs
        guard state.authoredIsComplete || observedIDs != nil || !filteredIDs.isEmpty else { return nil }
        let stages = Dictionary(state.authoredRows.filter(eligible).map { ($0.id, $0.pr.stage) },
                                uniquingKeysWith: { first, _ in first })
        return Reconciliation(stages: stages, observedIDs: state.authoredIsComplete ? nil : (observedIDs ?? []),
                              filteredIDs: filteredIDs)
    }

    private static func eligible(_ row: AuthoredRow) -> Bool { row.level == .notify && !row.isSuppressed }
}
