import Foundation
import NudgeCore
import SwiftUI

/// The sample PR the Actions editor renders its preview against. Synthetic, never real data.
public enum ActionPreview {
    public static let pr = WaitingPR(
        prID: "PR_b", repo: "acme/api", number: 4211, title: "Fix token refresh race",
        url: URL(string: "https://github.com/acme/api/pull/4211")!, author: "bo", headRef: "fix-refresh",
        via: .direct, requestedBy: "bo", requestKey: "RRE_b", requestedAt: nil, waitingSince: nil)
}

/// Synthetic requests (acme/*, alice/bo/carmen) for the gallery, previews, and the Settings › List preview, so they
/// ship in release builds too. Never real data.
public enum SampleRows {
    public static func all(now: Date) -> [PRRow] {
        [
            row(now: now, id: "PR_a", repo: "acme/api", number: 4188, title: "API-212: Rate-limit retries for webhooks",
                author: "alice", branch: "retry-webhooks", waiting: 93_852, work: 9 * 3600 + 12 * 60, tier: .red,
                toNext: nil, diff: DiffStat(additions: 128, deletions: 42, files: 6)),
            row(now: now, id: "PR_b", repo: "acme/api", number: 4211, title: "Fix token refresh race",
                author: "bo", branch: "fix-refresh", waiting: 18_190, work: 5 * 3600 + 3 * 60, tier: .amber,
                toNext: 2 * 3600 + 57 * 60, diff: DiffStat(additions: 14, deletions: 3, files: 2)),
            row(now: now, id: "PR_c", repo: "widgets-inc/web", number: 930, title: "Export reports to CSV",
                author: "carmen", branch: "csv-export", waiting: 3803, work: 2 * 3600 + 48 * 60, tier: .fresh,
                toNext: 1 * 3600 + 12 * 60, diff: DiffStat(additions: 412, deletions: 37, files: 11)),
            row(now: now, id: "PR_d", repo: "acme/infra", number: 88, title: "Bump build dependencies",
                author: "dependabot", branch: "deps", waiting: 1270, work: 1270, tier: .fresh,
                toNext: 4 * 3600 - 1270, via: .team(org: "acme", slug: "backend"),
                diff: DiffStat(additions: 6, deletions: 6, files: 1)),
        ]
    }

    /// The samples' signed-in user: the author of every authored sample, and the avatar that leads them under All.
    public static let viewer = "octocat"

    /// The five authored rows shared by the list, menu bar, pill, and settings mockups.
    public static func authored(now: Date) -> [AuthoredRow] {
        [
            authoredRow(now: now, repo: "tinyparse/tinyparse", number: 512, title: "Handle CRLF line endings in the tokenizer",
                        head: "octocat/crlf-tokens", days: 5, stageAge: 40 * 60, stage: .failing,
                        track: Track(checks: .failed, reviews: .partial),
                        reviewers: [ReviewerState(login: "bo", verdict: .approved), ReviewerState(login: "carmen", verdict: .commented)],
                        counts: CheckCounts(failed: 2, total: 14), failing: ["lint", "test (windows-latest)"],
                        diff: DiffStat(additions: 31, deletions: 8, files: 3)),
            authoredRow(now: now, repo: "acme/api", number: 4219, title: "API-198: Retry backoff for S3 uploads",
                        head: "retry-uploads", days: 3, stageAge: 20 * 3600, stage: .changes,
                        track: Track(checks: .passed, reviews: .changes),
                        reviewers: [ReviewerState(login: "alice", verdict: .changes)],
                        feedback: "Backoff should cap at 30s; see inline.", feedbackAuthor: "alice",
                        diff: DiffStat(additions: 203, deletions: 57, files: 7)),
            authoredRow(now: now, repo: "acme/api", number: 4230, title: "Add audit log export", head: "audit-export",
                        days: 2, stageAge: 2 * 60, stage: .ready,
                        track: Track(checks: .passed, reviews: .approved, merge: .mergeable),
                        reviewers: [ReviewerState(login: "bo", verdict: .approved), ReviewerState(login: "dana", verdict: .approved)],
                        counts: CheckCounts(total: 14), diff: DiffStat(additions: 86, deletions: 12, files: 4)),
            authoredRow(now: now, repo: "widgets-inc/web", number: 941, title: "Docs for the new auth flow", head: "auth-docs",
                        days: 0.25, stageAge: 6 * 3600, stage: .inReview, track: Track(checks: .passed, reviews: .pending),
                        reviewers: [ReviewerState(login: "bo", verdict: .pending), ReviewerState(login: "carmen", verdict: .pending)],
                        diff: DiffStat(additions: 120, deletions: 4, files: 3)),
            authoredRow(now: now, repo: "acme/infra", number: 97, title: "Speed up the CI cache", head: "ci-cache",
                        days: 1, stageAge: 6 * 60, stage: .runningApproved, track: Track(checks: .running, reviews: .approved),
                        reviewers: [ReviewerState(login: "dana", verdict: .approved)], counts: CheckCounts(total: 12, running: 3),
                        diff: DiffStat(additions: 18, deletions: 22, files: 2)),
        ]
    }

    public static func authoredStageExamples(now: Date) -> [AuthoredRow] {
        authored(now: now) + [
            authoredRow(now: now, repo: "acme/api", number: 4231, title: "Cache parsed headers between requests", head: "cache-headers",
                        days: 1, stageAge: 1800, stage: .comments, track: Track(checks: .passed, reviews: .comments),
                        reviewers: [ReviewerState(login: "carmen", verdict: .commented)], comments: 3,
                        feedback: "Could we keep the original casing?", feedbackAuthor: "carmen"),
            authoredRow(now: now, repo: "acme/infra", number: 99, title: "Split the config loader", head: "split-config",
                        days: 4, stageAge: 3600, stage: .conflict, track: Track(checks: .passed, reviews: .approved, merge: .conflict),
                        reviewers: [ReviewerState(login: "dana", verdict: .approved)], diff: DiffStat(additions: 64, deletions: 51, files: 3)),
            authoredRow(now: now, repo: "tinyparse/tinyparse", number: 514, title: "Add a --json flag to the CLI", head: "json-output",
                        days: 1, stageAge: 86_400, stage: .noReviewer, track: Track(checks: .passed)),
            authoredRow(now: now, repo: "acme/api", number: 4232, title: "Document the webhook payload", head: "webhook-docs",
                        days: 1, stageAge: 1200, stage: .partial, track: Track(checks: .passed, reviews: .partial),
                        reviewers: [ReviewerState(login: "bo", verdict: .approved), ReviewerState(login: "dana", verdict: .pending)]),
            authoredRow(now: now, repo: "acme/infra", number: 98, title: "Speed up dependency downloads", head: "dependency-cache",
                        days: 1, stageAge: 120, stage: .running, track: Track(checks: .running), counts: CheckCounts(total: 12, running: 3)),
            authoredRow(now: now, repo: "octocat/tools", number: 12, title: "Experiment with a faster parser", head: "fast-parser",
                        days: 1, stageAge: 86_400, stage: .draft, track: Track()),
            authoredRow(now: now, repo: "acme/api", number: 4233, title: "Update the deploy manifest", head: "deploy-manifest",
                        days: 2, stageAge: 10_800, stage: .blocked, track: Track(checks: .passed, reviews: .approved),
                        reviewers: [ReviewerState(login: "bo", verdict: .approved)]),
            authoredRow(now: now, repo: "acme/api", number: 4229, title: "Add audit log pagination", head: "audit-pagination",
                        days: 2, stageAge: 0, stage: .merged, track: Track(checks: .passed, reviews: .approved, merge: .merged),
                        reviewers: [ReviewerState(login: "bo", verdict: .approved)]),
        ]
    }

    /// Approved and waiting on checks, with no usable implicit method.
    public static func autoMergeMethodChoice(now: Date) -> AuthoredRow {
        authoredRow(now: now, repo: "acme/infra", number: 97, title: "Speed up the CI cache", head: "ci-cache",
                    days: 1, stageAge: 360, stage: .runningApproved, track: Track(checks: .running, reviews: .approved),
                    reviewers: [ReviewerState(login: "dana", verdict: .approved)], counts: CheckCounts(total: 12, running: 3),
                    defaultMergeMethod: "MERGE", mergeMethods: [.squash, .rebase])
    }

    private static func authoredRow(now: Date, repo: String, number: Int, title: String, head: String, days: Double,
                                    stageAge: TimeInterval, stage: Stage, track: Track, reviewers: [ReviewerState] = [],
                                    counts: CheckCounts = CheckCounts(), failing: [String] = [], comments: Int = 0,
                                    feedback: String? = nil, feedbackAuthor: String? = nil, diff: DiffStat? = nil,
                                    defaultMergeMethod: String = "SQUASH", mergeMethods: [MergeMethod]? = nil) -> AuthoredRow {
        AuthoredRow(pr: AuthoredPR(
            prID: "PR_authored_sample_\(number)", repo: repo, title: title, headRef: head, baseRef: "main", number: number,
            url: URL(string: "https://github.com/\(repo)/pull/\(number)")!, createdAt: now.addingTimeInterval(-days * 86_400),
            stage: stage, stageSince: now.addingTimeInterval(-stageAge), track: track, reviewers: reviewers,
            failingChecks: failing, checkCounts: counts, commentCount: comments, latestFeedback: feedback,
            feedbackAuthor: feedbackAuthor, diff: diff, autoMergeAllowed: stage == .runningApproved || stage == .ready,
            defaultMergeMethod: defaultMergeMethod, mergeMethods: mergeMethods))
    }

    /// A two-line title for the hover card.
    public static func longTitle(now: Date) -> PRRow {
        row(now: now, id: "PR_e", repo: "acme/api", number: 4302,
            title: "Migrate the webhook delivery queue to the new retry scheduler and drop the legacy cron fallback",
            author: "alice", branch: "webhook-retry-scheduler", waiting: 41_000, work: 6 * 3600 + 20 * 60, tier: .amber,
            toNext: 1 * 3600 + 40 * 60, diff: DiffStat(additions: 640, deletions: 1_212, files: 23))
    }

    /// A two-line title and a branch that wraps: the tallest hover card.
    public static func longBranch(now: Date, tier: Tier) -> PRRow {
        row(now: now, id: "PR_g", repo: "acme/web", number: 512,
            title: "Pause the nightly export while a schema migration runs",
            author: "carmen", branch: "carmen/pause-nightly-export-during-schema-migrations", waiting: 73_260,
            work: 5 * 3600 + 21 * 60, tier: tier, toNext: 40 * 60)
    }

    public static func teamWithOthers(now: Date) -> PRRow {
        row(now: now, id: "PR_f", repo: "acme/infra", number: 91, title: "Rotate CI runner credentials",
            author: "carmen", branch: "rotate-runners", waiting: 5400, work: 5400, tier: .fresh, toNext: 4 * 3600 - 5400,
            via: .team(org: "acme", slug: "backend"), otherTeams: [.team(org: "acme", slug: "platform")])
    }

    public static let actions: [ReviewAction] = [
        ReviewAction(name: "Code review", symbol: "terminal", kind: .terminal,
                     template: "review-tool \"/review {url}\" --title {title}", repeatCount: 3, runOnStart: true),
        ReviewAction(name: "Open in diagram app", symbol: "rectangle.and.pencil.and.ellipsis", kind: .openURL,
                     template: "diagram://open?pr={url}", runOnStart: true),
        .viewDiff,
        ReviewAction(name: "Log to time tracker", symbol: "clock", kind: .background,
                     template: "track start \"{repo}#{number}\""),
    ]

    public static func snoozed(_ row: PRRow, until: Date) -> PRRow {
        PRRow(pr: row.pr, level: row.level, tier: row.tier, workSeconds: row.workSeconds,
              workSecondsToNextTier: row.workSecondsToNextTier, snoozedUntil: until, computedAt: row.computedAt)
    }

    private static func row(now: Date, id: String, repo: String, number: Int, title: String, author: String,
                            branch: String, waiting: TimeInterval, work: TimeInterval, tier: Tier,
                            toNext: TimeInterval?, via: RequestTarget = .direct, otherTeams: [RequestTarget] = [],
                            diff: DiffStat? = nil) -> PRRow {
        let since = now.addingTimeInterval(-waiting)
        let pr = WaitingPR(prID: id, repo: repo, number: number, title: title,
                           url: URL(string: "https://github.com/\(repo)/pull/\(number)")!, author: author,
                           headRef: branch, via: via, otherTeams: otherTeams, requestedBy: author, requestKey: "\(id)#req",
                           requestedAt: since, waitingSince: since, diff: diff)
        return PRRow(pr: pr, level: .notify, tier: tier, workSeconds: work, workSecondsToNextTier: toNext,
                     snoozedUntil: nil, computedAt: now)
    }
}

#if DEBUG
// Synthetic data for previews and the gallery. Mirrors the mockups: acme/*, alice/bo/carmen.

public enum SampleScenario: String, CaseIterable, Sendable {
    case mixed, fresh, amber, red, teamOnly, offHours, stale, authError, empty, loading, snoozed, notice
}

public extension NudgeState {
    /// Review-only state for the legacy gallery scenes. Authored scenes opt in separately.
    static func sample(_ scenario: SampleScenario = .mixed, now: Date = .now) -> NudgeState {
        let state = NudgeState()
        let rows = SampleRows.all(now: now)
        state.status = .ok(lastSync: now.addingTimeInterval(-20))
        state.viewerLogin = "octocat"
        state.knownOrgs = [
            OrgSummary(login: "acme", isViewer: false, waitingCount: 3),
            OrgSummary(login: "widgets-inc", isViewer: false, waitingCount: 1),
            OrgSummary(login: "octocat", isViewer: true, waitingCount: 0),
        ]
        state.settings.trackAuthored = false
        state.settings.orgRules = ["acme": .notify, "widgets-inc": .notify, "octocat": .silent]
        state.settings.repoRules = ["acme/infra": .silent, "acme/docs": .hidden]
        state.settings.actions = SampleRows.actions
        state.updates = UpdateStatus(lastChecked: now.addingTimeInterval(-25 * 60))

        switch scenario {
        case .mixed: state.rows = rows
        case .fresh: state.rows = [rows[2], rows[3]]
        case .amber: state.rows = [rows[1], rows[2], rows[3]]
        case .red: state.rows = rows
        case .teamOnly: state.rows = [rows[3]]
        case .offHours:
            state.rows = [rows[1], rows[2], rows[3]]
            state.isOffHours = true
        case .stale:
            state.rows = rows
            state.status = .stale(lastSync: now.addingTimeInterval(-12 * 60),
                                  problem: SyncProblem(message: "GitHub is unreachable.", fix: nil))
        case .authError:
            state.rows = []
            state.status = .stale(lastSync: now.addingTimeInterval(-12 * 60),
                                  problem: SyncProblem(message: "Your gh login expired.", fix: "Run gh auth login"))
        case .empty: state.rows = []
        case .loading:
            state.rows = []
            state.status = .starting
        case .snoozed:
            state.rows = [rows[0], rows[2], rows[3]]
            state.snoozedRows = [SampleRows.snoozed(rows[1], until: now.addingTimeInterval(3600))]
        case .notice:
            state.rows = rows
            state.notice = SyncProblem(message: "Authorize SSO for acme", fix: "gh auth refresh")
        }
        return state
    }
}

// MARK: Your PRs · Phase 2 (list)

public extension NudgeState {
    /// The mixed sample with your PRs tracked: four review requests and the five authored samples, on `filter`.
    static func sampleAuthored(filter: ListFilterMode = .all, now: Date = .now) -> NudgeState {
        let state = NudgeState.sample(.mixed, now: now)
        state.settings.trackAuthored = true
        state.authoredRows = SampleRows.authored(now: now)
        state.listFilter = filter
        return state
    }
}

public extension View {
    /// Letter avatars in place of GitHub's, so a gallery capture repeats without the network (`-letters`).
    func placeholderAvatars(_ on: Bool) -> some View { environment(\.loadsAvatars, !on) }
}

/// Phase 2's views for the gallery: the authored row, its hover card, and the stage language sheet.
public enum AuthoredGalleryViews {
    /// Displays the production menu contents inline so gallery captures don't depend on opening a system menu.
    @MainActor public static func rowActionMenu(_ row: AuthoredRow, state: NudgeState, intents: NudgeIntents) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            AuthoredActionMenu(row: row, state: state, intents: intents, open: {}, customSnooze: {})
        }
        .buttonStyle(.plain)
        .padding(12)
    }

    @MainActor public static func row(_ row: AuthoredRow, state: NudgeState, intents: NudgeIntents, revealed: Bool,
                                      showsAvatar: Bool = true) -> some View {
        AuthoredRowView(row: row, state: state, intents: intents, showsAvatar: showsAvatar, isActive: revealed)
    }

    @MainActor public static func hoverCard(_ row: AuthoredRow) -> some View {
        AuthoredHoverCard(row: row, open: {})
    }

    /// Every stage: its chip, its tooltip as the glass capsule draws it, and its track with the PR's age.
    @MainActor public static func stageSheet(now: Date = .now) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(SampleRows.authoredStageExamples(now: now)) { row in
                HStack(spacing: 10) {
                    StageChip(pr: row.pr, explains: false).frame(width: 118, alignment: .leading)
                    TooltipBubble(text: row.pr.stageTooltip, shortcut: nil)
                    Spacer(minLength: 8)
                    StageTrack(pr: row.pr, opened: row.pr.createdAt)
                }
            }
        }
        .padding(16)
        .foregroundStyle(Tokens.Palette.text)
    }
}

/// Internal views exposed to the gallery so each can be screenshotted on its own.
public enum GalleryViews {
    @MainActor public static func workTimePopover(state: NudgeState) -> some View {
        WorkTimePopover(row: state.rows[2], config: state.settings.workHours, thresholds: state.settings.thresholds)
    }

    @MainActor public static func snoozeMenu(state: NudgeState, intents: NudgeIntents) -> some View {
        SnoozeMenu(row: state.rows[1], state: state, intents: intents) {}
    }

    @MainActor public static func hoverCard(_ row: PRRow, intents: NudgeIntents) -> some View {
        PRHoverCard(row: row, intents: intents)
    }

    @MainActor public static func row(_ row: PRRow, state: NudgeState, intents: NudgeIntents, revealed: Bool) -> some View {
        PRRowView(row: row, state: state, intents: intents, live: true, isActive: revealed)
    }

    /// The update banner with Skip held out or tucked away, since the gallery can't hover.
    @MainActor public static func updateBanner(version: String, compact: Bool, skipShown: Bool) -> some View {
        UpdateBanner(offer: .init(version: version, installing: false), compact: compact, skipShown: skipShown,
                     install: {}, skip: {})
    }

    /// A row whose hover card `cardOpen` opens instead of the pointer, presented as the app presents it (an
    /// `NSPopover`).
    @MainActor public static func row(_ row: PRRow, state: NudgeState, intents: NudgeIntents, cardEdge: Edge,
                                      cardOpen: Bool) -> some View {
        OpenCardRow(row: row, state: state, intents: intents, cardEdge: cardEdge, open: cardOpen)
    }
}

private struct OpenCardRow: View {
    let row: PRRow
    let state: NudgeState
    let intents: NudgeIntents
    let cardEdge: Edge
    let open: Bool
    @State private var cards = HoverCardCoordinator()

    var body: some View {
        PRRowView(row: row, state: state, intents: intents, live: true, isActive: true, cardEdge: cardEdge)
            .environment(\.hoverCards, cards)
            .onChange(of: open, initial: true) { _, open in cards.openID = open ? row.id : nil }
    }
}
#endif


#if DEBUG
// Phase 4 Notifications gallery fixtures.
public extension GalleryViews {
    @MainActor static func authoredNotificationState(now: Date) -> NudgeState {
        let state = NudgeState.sample(.mixed, now: now)
        state.settings.trackAuthored = true
        state.authoredRows = SampleRows.authored(now: now)
        state.authoredOrgs = [
            OrgSummary(login: "acme", isViewer: false, waitingCount: 3),
            OrgSummary(login: "tinyparse", isViewer: false, waitingCount: 1),
            OrgSummary(login: "widgets-inc", isViewer: false, waitingCount: 1),
            OrgSummary(login: "octocat", isViewer: true, waitingCount: 0),
        ]
        state.settings.authoredOrgRules = ["octocat": .silent]
        state.settings.authoredRepoRules = ["acme/infra": .silent]
        return state
    }

    @MainActor static func authoredNotificationSettings(state: NudgeState, intents: NudgeIntents,
                                                        rules: Bool) -> some View {
        SettingsRootView(state: state, intents: intents, initialTab: .notifications)
            .environment(\.loadsAvatars, false)
            .environment(\.authoredNotificationsPreview, rules ? .rules : .events)
    }
}
#endif

// Phase 5: the Actions editor previews against the same synthetic PRs as the list.
extension ActionPreview {
    static func authoredPR(for action: ReviewAction) -> AuthoredPR {
        let rows = SampleRows.authoredStageExamples(now: Date(timeIntervalSince1970: 1_800_000_000))
        let preferred = ReviewAction.FixStage.allCases.first(where: action.fixWhen.contains) ?? .changes
        return (rows.first { $0.pr.stage.rawValue == preferred.rawValue } ?? rows[0]).pr
    }
}

#if DEBUG
public extension SampleRows {
    static let fixActions: [ReviewAction] = [
        ReviewAction(name: "Address review", symbol: "text.bubble", kind: .terminal,
                     template: #"printf '%s\n' "Review {url}" --notes {feedback}"#, runOn: [.fixMyPR]),
        actions[0], actions[1],
        ReviewAction(name: "Inspect failed checks", symbol: "arrow.clockwise", kind: .background,
                     template: #"printf '%s\n' {failing}"#, runOn: [.fixMyPR], fixWhen: [.failing]),
        ReviewAction(name: "Log to time tracker", symbol: "clock", kind: .background,
                     template: #"printf '%s\n' "{repo}#{number}"#, runOn: [.startReview, .fixMyPR]),
    ]
}
#endif
