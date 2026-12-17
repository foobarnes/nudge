import Foundation

/// Plans authored cues and banners from complete snapshots and the work clock, independently of review requests.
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
        var snoozedUntil: Date?

        func isSnoozed(at now: Date) -> Bool { snoozedUntil.map { $0 > now } == true }
    }

    private var entries: [String: Entry] = [:]
    private var seeded = false
    private(set) var mutedStages: [String: Stage]

    init(mutedStages: [String: Stage] = [:]) { self.mutedStages = mutedStages }

    mutating func ingest(_ prs: [AuthoredPR], at now: Date, settings: NudgeSettings, calendar: Calendar) -> Plan {
        var next: [String: Entry] = [:]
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
                if let newApproval = pr.reviewers.first(where: { $0.verdict == .approved && !oldApprovals.contains($0.login) }) {
                    entry.pending = .approvalProgress
                    entry.approvalAuthor = newApproval.login
                }
            }
            next[pr.id] = entry
        }
        entries = next
        mutedStages = mutedStages.filter { entries[$0.key]?.pr.stage == $0.value }
        seeded = true
        return tick(at: now, settings: settings, calendar: calendar)
    }

    mutating func mute(_ pr: AuthoredPR) {
        mutedStages[pr.id] = pr.stage
        entries[pr.id]?.pending = nil
    }

    mutating func snooze(_ pr: AuthoredPR, until: Date, at now: Date) {
        var entry = entries[pr.id] ?? Entry(pr: pr, reminderFrom: now)
        entry.pr = pr
        entry.pending = nil
        entry.snoozedUntil = until
        entries[pr.id] = entry
    }

    func isSuppressed(_ id: String, at now: Date) -> Bool {
        mutedStages[id] != nil || entries[id]?.isSnoozed(at: now) == true
    }

    static func level(for pr: AuthoredPR, settings: NudgeSettings) -> NotifyLevel {
        RuleResolver.level(repo: pr.repo, orgRules: settings.authoredOrgRules, repoRules: settings.authoredRepoRules)
    }

    mutating func tick(at now: Date, settings: NudgeSettings, calendar: Calendar) -> Plan {
        let working = settings.workHours.weekdays.isEmpty
            || WorkTime.isWorking(at: now, config: settings.workHours, calendar: calendar)
        var plan = Plan()
        var updates: [Update] = []
        for id in entries.keys {
            guard var entry = entries[id] else { continue }
            defer { entries[id] = entry }
            let pr = entry.pr
            guard pr.mergedExpiry.map({ $0 > now }) ?? true else { continue }
            let level = Self.level(for: pr, settings: settings)
            guard settings.trackAuthored, settings.includeDrafts || !pr.isDraft, level != .hidden,
                  !isSuppressed(id, at: now) else {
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
                  Self.event(for: pr.stage).map({ (settings.authoredAlerts[$0] ?? $0.defaultAlert) != .off }) == true,
                  settings.authoredReminder > 0,
                  WorkTime.elapsed(from: entry.reminderFrom, to: now, config: settings.workHours, calendar: calendar)
                    >= settings.authoredReminder else { continue }
            entry.reminderFrom = now
            let hours = settings.authoredReminder / 3600
            let amount = hours == hours.rounded() ? "\(Int(hours))h" : DurationFormat.compact(settings.authoredReminder)
            plan.cueIDs.insert(id)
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
                                       authoredStages: [pr.id: pr.stage])
        }
    }

    private static func update(_ event: AuthoredEvent, pr: AuthoredPR, approvalAuthor: String?) -> Update {
        let number = "#\(pr.number)"
        let inline = event == .comments ? pr.firstInlineComment : nil
        let feedback = [pr.latestFeedback, inline].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }.flatMap { $0.split(whereSeparator: \.isNewline).first }.map { "“\($0)”" }
        switch event {
        case .checksFailed:
            let count = pr.checkCounts.failed
            let title = count == 0 ? "Checks failed" : count == 1 ? "1 check failed" : "\(count) checks failed"
            let names = pr.failingChecks.isEmpty ? nil : pr.failingChecks.joined(separator: ", ")
            return Update(pr: pr, title: title, detail: names, clause: "Checks failed on \(number)")
        case .changesRequested:
            let title = pr.feedbackAuthor.map { "\($0) requested changes" } ?? "Changes requested"
            return Update(pr: pr, title: title, detail: feedback, clause: "changes requested on \(number)")
        case .comments:
            let count = pr.commentCount
            let comments = count == 0 ? "comments" : count == 1 ? "1 comment" : "\(count) comments"
            let title = pr.feedbackAuthor.map { "\($0) left \(comments)" } ?? "Review comments"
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
        let needsYou = ordered.filter { $0.pr.stage.isYourMove }
        guard combine, needsYou.count > 1 else { return ordered.map(\.banner) }
        let targets = Dictionary(uniqueKeysWithValues: needsYou.map { ($0.pr.id, $0.pr.stage) })
        let body = needsYou.map(\.clause).joined(separator: " · ")
        let combined = PlannedNotification(id: "authored-combined", kind: .authored,
                                           title: "\(needsYou.count) of your PRs need you",
                                           body: body.prefix(1).uppercased() + body.dropFirst(), rowID: nil, url: nil,
                                           authoredStages: targets)
        return [combined] + ordered.filter { !$0.pr.stage.isYourMove }.map(\.banner)
    }
}


/// Validates actions against current authored rows, including banners that outlive a stage or account change.
public enum AuthoredBanner {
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

    public static func stages(in rows: [AuthoredRow]) -> [String: Stage] {
        Dictionary(rows.filter(eligible).map { ($0.id, $0.pr.stage) }, uniquingKeysWith: { first, _ in first })
    }

    public static func isCurrent(targets: [String: Stage], stages: [String: Stage]) -> Bool {
        !targets.isEmpty && targets.allSatisfy { stages[$0.key] == $0.value }
    }

    private static func eligible(_ row: AuthoredRow) -> Bool { row.level == .notify && !row.isSuppressed }
}
