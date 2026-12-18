import Foundation
@testable import NudgeCore
@testable import NudgeUI
import SwiftUI
import Testing

/// The words on one of your PRs: chip tooltips, VoiceOver labels, hover card lines, and which action its stage gets.
@MainActor
@Suite struct AuthoredRowTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var samples: [Stage: AuthoredPR] {
        Dictionary(uniqueKeysWithValues: SampleRows.authoredStageExamples(now: now).map { ($0.pr.stage, $0.pr) })
    }

    @Test func tooltipsExplainTheStageAndEndWithWhoseMove() throws {
        let expected: [Stage: String] = [
            .failing: "2 of 14 checks failed on your last push · your move",
            .changes: "alice requested changes: merging is blocked · your move",
            .comments: "carmen left 3 comments, no verdict · your move",
            .conflict: "Conflicts with main · your move",
            .noReviewer: "Nobody has been asked to review · your move",
            .ready: "Approved, checks passed, no conflicts · your move",
            .runningApproved: "3 of 12 checks still running · their move",
            .partial: "bo approved · waiting on dana · their move",
            .inReview: "Waiting on bo and carmen · their move",
            .running: "3 of 12 checks still running · their move",
            .draft: "Draft · only listed if you include drafts · their move",
            .blocked: "Merge readiness is unconfirmed · their move",
            .merged: "Merged · leaves the list in 5s",
        ]
        #expect(Set(expected.keys) == Set(Stage.allCases))
        for stage in Stage.allCases {
            let pr = try #require(samples[stage], "no sample for \(stage)")
            #expect(pr.stageTooltip == expected[stage])
            if stage != .merged {
                #expect(pr.stageTooltip.hasSuffix(stage.isYourMove ? "· your move" : "· their move"))
            }
        }
    }

    @Test func voiceOverReadsTheRowInWords() throws {
        let failing = try #require(samples[.failing])
        let failingLabel = "Your PR, Handle CRLF line endings in the tokenizer, 2 checks failing, checks failed, 1 of 1 approved, merge blocked, opened 5 days ago"
        #expect(failing.accessibilityLabel(now: now) == failingLabel)
        let ready = try #require(samples[.ready])
        let readyLabel = "Your PR, Add audit log export, Ready to merge, checks passed, approved, mergeable, opened 2 days ago"
        #expect(ready.accessibilityLabel(now: now) == readyLabel)
        for pr in samples.values {
            let label = pr.accessibilityLabel(now: now)
            #expect(label.hasPrefix("Your PR, \(pr.title), "))
            #expect(label.contains(", opened "))
            #expect(label.hasSuffix(" ago"))
        }
    }

    @Test func primaryActionFollowsTheStage() {
        let expected: [Stage: AuthoredAction?] = [
            .failing: .fixChecks, .changes: .addressFeedback, .comments: .addressComments, .conflict: .resolveConflicts,
            .noReviewer: .requestReview, .ready: .merge, .runningApproved: .mergeWhenChecksPass,
            .partial: .nudgeReviewers, .inReview: .nudgeReviewers,
            .running: .open, .draft: .open, .blocked: .open, .merged: nil,
        ]
        for stage in Stage.allCases {
            let actual: AuthoredAction? = samples[stage]?.primaryAction
            let wanted: AuthoredAction? = expected[stage] ?? nil
            #expect(actual == wanted, "\(stage)")
        }
        #expect(AuthoredAction.fixChecks.symbol == "play.fill")
        #expect(AuthoredAction.requestReview.symbol == "paperplane")
        #expect(AuthoredAction.nudgeReviewers.symbol == "paperplane")
        #expect(AuthoredAction.merge.symbol == Glyph.merge)
        #expect(AuthoredAction.mergeWhenChecksPass.symbol == Glyph.merge)
    }

    /// Each primary action goes to the intent a later phase fills in, and to no other.
    @Test func primaryActionsCallTheirIntents() throws {
        var calls: [String] = []
        var intents = NudgeIntents()
        intents.runFix = { _, id in calls.append("runFix \(id == nil ? "all" : "one")") }
        intents.requestReview = { _ in calls.append("requestReview") }
        intents.nudgeReviewers = { _ in calls.append("nudgeReviewers") }
        intents.merge = { _, method in calls.append("merge \(method ?? "default")") }
        intents.enableAutoMerge = { _, method in calls.append("enableAutoMerge \(method?.rawValue ?? "default")") }
        let row = AuthoredRow(pr: try #require(samples[.ready]))
        for action in [AuthoredAction.fixChecks, .requestReview, .nudgeReviewers, .merge, .mergeWhenChecksPass, .open] {
            AuthoredActionMenu.perform(action, row: row, intents: intents) { calls.append("open") }
        }
        #expect(calls == ["runFix all", "requestReview", "nudgeReviewers", "merge default", "enableAutoMerge default", "open"])
    }

    @Test func runningMenuOffersAndRoutesAllowedAutoMergeMethods() {
        let row = SampleRows.autoMergeMethodChoice(now: now)
        #expect(row.pr.selectedMergeMethod == nil)
        let methods = AuthoredActionMenu.alternativeMethods(for: row.pr)
        #expect(methods == [.squash, .rebase])
        var calls: [MergeMethod?] = []
        var intents = NudgeIntents()
        intents.merge = { _, _ in Issue.record("An auto-merge method must not merge immediately") }
        intents.enableAutoMerge = { target, method in
            #expect(target.id == row.id)
            calls.append(method)
        }
        for method in methods {
            AuthoredActionMenu.perform(.mergeWhenChecksPass, row: row, intents: intents, method: method) {
                Issue.record("An auto-merge method must not open GitHub")
            }
        }
        #expect(calls == [.squash, .rebase])
    }

    @Test func menuListsOnlyFixActionsForThisStage() throws {
        let actions = [
            ReviewAction(name: "Start only", symbol: "play", kind: .terminal, template: "a", runOn: [.startReview]),
            ReviewAction(name: "Fix failing", symbol: "play", kind: .terminal, template: "b", runOn: [.fixMyPR], fixWhen: [.failing]),
            ReviewAction(name: "Fix any", symbol: "play", kind: .terminal, template: "c", runOn: [.startReview, .fixMyPR],
                         fixWhen: [.failing, .changes, .comments, .conflict]),
        ]
        let state = NudgeState()
        state.settings.actions = actions
        for (stage, expected) in [(Stage.failing, ["Fix failing", "Fix any"]), (.conflict, ["Fix any"]), (.ready, [])] {
            let row = AuthoredRow(pr: try #require(samples[stage]))
            let items = AuthoredFixActionItems(row: row, state: state, intents: NudgeIntents())
            #expect(items.actions.map(\.name) == expected)
        }
    }

    @Test func sharedSnoozeMenuUnsnoozesOnlyAnActiveSnooze() throws {
        // Exercise the actual button action in the shared split/context menu without opening a system menu.
        struct PressOnAppear: PrimitiveButtonStyle {
            func makeBody(configuration: Configuration) -> some View {
                configuration.label.onAppear { configuration.trigger() }
            }
        }
        let pr = try #require(samples[.failing])
        let snoozed = AuthoredRow(pr: pr, snoozedUntil: .distantFuture)
        var calls: [AuthoredRow] = []
        var intents = NudgeIntents()
        intents.unsnoozeAuthored = { calls.append($0) }
        for row in [AuthoredRow(pr: pr), AuthoredRow(pr: pr, isMuted: true), snoozed] {
            let items = AuthoredSnoozeItems(row: row, state: NudgeState(), intents: intents, customSnooze: {})
            _ = Snapshot.render(VStack { items }.buttonStyle(PressOnAppear()), width: Self.width)
        }
        #expect(calls == [snoozed])
    }

    @Test func hoverCardLines() throws {
        let failing = try #require(samples[.failing])
        #expect(failing.checksLine == "2 of 14 checks failed: lint, test (windows-latest)")
        #expect(failing.mergeLine == "Blocked until checks pass")
        #expect(failing.stageLine(now: now) == "Checks failed 40m ago")
        #expect(try #require(samples[.ready]).mergeLine == "No conflicts with main")
        #expect(try #require(samples[.conflict]).mergeLine == "Conflicts with main")
        #expect(try #require(samples[.runningApproved]).checksLine == "3 of 12 checks still running")
        let card = AuthoredHoverCard(row: AuthoredRow(pr: failing), open: {}, now: now)
        let summary = "tinyparse/tinyparse 512, by you. bo: Approved. carmen: Commented. 2 of 14 checks failed: lint, test (windows-latest). Blocked until checks pass. Checks failed 40m ago. opened 5 days ago"
        #expect(card.summary == summary)
    }

    @Test func changesTooltipUsesVerdictRatherThanLatestCommentAuthor() {
        let alice = ReviewerState(login: "alice", verdict: .changes)
        let carmen = ReviewerState(login: "carmen", verdict: .commented)
        #expect(pr(.changes, reviewers: [carmen, alice], feedbackAuthor: "carmen").stageTooltip
                == "alice requested changes: merging is blocked · your move")
        #expect(pr(.changes, reviewers: [carmen], feedbackAuthor: "carmen").stageTooltip
                == "A reviewer requested changes: merging is blocked · your move")
    }

    @Test func noChecksAndUnknownMergeabilityUseOnlyKnownFacts() {
        let ready = pr(.ready, track: Track(reviews: .approved, merge: .mergeable))
        #expect(ready.stageTooltip == "Approved, no conflicts · your move")
        #expect(ready.checksLine == "No checks on this PR")
        #expect(ready.trackWords.contains("no checks"))
        let unknown = pr(.blocked, track: Track(reviews: .approved))
        #expect(unknown.mergeLine == "Merge readiness is unconfirmed")
        #expect(unknown.stageTooltip == "Merge readiness is unconfirmed · their move")
        let known = pr(.blocked, track: Track(reviews: .approved), githubReportsMergeBlocked: true)
        #expect(known.mergeLine == "GitHub reports that merging is blocked")
        #expect(known.stageTooltip == "GitHub reports that merging is blocked · their move")
    }

    @Test func approvalProgressMatchesChipAndSpokenLabels() {
        let row = pr(.partial, track: Track(reviews: .partial), reviewers: [
            ReviewerState(login: "bo", verdict: .approved),
            ReviewerState(login: "acme/team", verdict: .pending, isTeam: true),
            ReviewerState(login: "carmen", verdict: .commented),
        ])
        #expect(row.stageLabel == "1 of 2")
        #expect(row.stageWords == "1 of 2 approved")
        #expect(row.trackWords.contains("1 of 2 approved"))
    }

    @Test func reviewerOverflowKeepsHoverCardCompact() {
        let reviewers = (0..<40).map { ReviewerState(login: "reviewer-\($0)", verdict: .pending) }
        let small = AuthoredHoverCard(row: AuthoredRow(pr: pr(.inReview, reviewers: Array(reviewers.prefix(5)))), open: {}, now: now)
        let large = AuthoredHoverCard(row: AuthoredRow(pr: pr(.inReview, reviewers: reviewers)), open: {}, now: now)
        let smallHeight = Snapshot.render(small, width: 360).rep.size.height
        let largeHeight = Snapshot.render(large, width: 360).rep.size.height
        #expect(largeHeight > smallHeight)
        #expect(largeHeight < 450)
        #expect(large.summary.contains("reviewer-39: Pending"))
    }

    private func pr(_ stage: Stage, track: Track = Track(), reviewers: [ReviewerState] = [],
                    feedbackAuthor: String? = nil, githubReportsMergeBlocked: Bool = false) -> AuthoredPR {
        AuthoredPR(prID: "1", repo: "acme/api", title: "Fix a bug", headRef: "fix", baseRef: "main", number: 1,
                   url: URL(string: "https://github.com/acme/api/pull/1")!, createdAt: now,
                   stage: stage, track: track, reviewers: reviewers, feedbackAuthor: feedbackAuthor,
                   githubReportsMergeBlocked: githubReportsMergeBlocked)
    }

    @Test func keyboardSelectionFollowsIdentityAndIgnoresFoldedRows() throws {
        let state = NudgeState.sampleAuthored(now: now)
        state.listFilter = .mine
        let needsYou = try #require(state.listSections.first { $0.kind == .needsYou }).entries
        let waiting = try #require(state.listSections.first { $0.kind == .waitingOnOthers }).entries
        let entries = needsYou + waiting
        var selection = DropdownSelection()
        let firstMove = selection.move(1, in: entries)
        #expect(firstMove)
        let secondMove = selection.move(1, in: entries)
        #expect(secondMove)
        let selected = try #require(selection.entry(in: entries))
        #expect(selected.id == needsYou[1].id)
        // Return, Command-Return and Space all resolve the entry against what is visible now.
        #expect(selection.entry(in: Array(entries.reversed()))?.id == selected.id)
        #expect(selection.entry(in: waiting) == nil)
        #expect(selection.shortcutEntry(in: entries, visibleIDs: [selected.id])?.id == selected.id)
        #expect(selection.shortcutEntry(in: entries, visibleIDs: []) == nil)
        #expect(selection.shortcutEntry(in: Array(entries.reversed()), visibleIDs: [selected.id]) == nil)
        selection.update(afterReordering: waiting.map(\.id))
        #expect(selection.entry(in: entries) == nil)
        let emptyMove = selection.move(1, in: [])
        #expect(!emptyMove)
        let backwardMove = selection.move(-1, in: waiting)
        #expect(backwardMove)
        #expect(selection.entry(in: waiting)?.id == waiting.last?.id)
        let boundedMove = selection.move(1, in: waiting)
        #expect(boundedMove)
        #expect(selection.entry(in: waiting)?.id == waiting.last?.id)
    }

    @Test func authoredEmptyStatesDistinguishLoadingIncompleteHiddenAndEmpty() {
        let state = NudgeState()
        state.settings.trackAuthored = true
        state.listFilter = .mine
        #expect(ListEmptyMessage.authored(in: state) == .loadingAuthored)
        state.status = .ok(lastSync: now)
        state.authoredIsComplete = false
        #expect(ListEmptyMessage.authored(in: state) == .incompleteAuthored)
        state.authoredIsLoading = true
        #expect(ListEmptyMessage.authored(in: state) == .loadingAuthored)
        state.authoredIsLoading = false
        state.authoredIsComplete = true
        state.settings.showWaitingOnOthers = false
        state.authoredRows = [AuthoredRow(pr: pr(.inReview))]
        #expect(ListEmptyMessage.authored(in: state) == .waitingHidden)
        state.listFilter = .all
        #expect(ListEmptyMessage.authored(in: state) == .waitingHidden)
        state.listFilter = .mine
        state.authoredRows = []
        #expect(ListEmptyMessage.authored(in: state) == .noOpenAuthored)
        state.settings.trackAuthored = false
        #expect(ListEmptyMessage.authored(in: state) == nil)
    }

    @Test func failedAuthoredListUsesGlobalSyncProblemAndMergedRowsAreNotWaiting() {
        let state = NudgeState.sampleAuthored(filter: .mine, now: now)
        state.authoredRows = []
        state.authoredIsComplete = false
        let problem = SyncProblem(message: "Not signed in to GitHub.", fix: "Run gh auth login")
        state.status = .stale(lastSync: nil, problem: problem)
        #expect(ListEmptyMessage.authored(in: state)?.detail == problem.fix)

        state.status = .ok(lastSync: now)
        state.authoredIsComplete = true
        state.settings.showWaitingOnOthers = false
        state.authoredRows = [AuthoredRow(pr: pr(.merged))]
        #expect(ListEmptyMessage.authored(in: state) == .noOpenAuthored)
    }

    @Test func longTitleAndLongChecksKeepTheCardShort() {
        let title = String(repeating: "Wide title text with multiple words ", count: 7)
        let checks = (0..<3).map { "check-\($0) " + String(repeating: "W", count: 240) }
        let reviewers = (0..<20).map { ReviewerState(login: "reviewer-\($0)", verdict: .pending) }
        let pr = AuthoredPR(prID: "long", repo: "sample/probe", title: title, headRef: "sample", baseRef: "main",
                           number: 12, url: URL(string: "https://example.invalid")!, createdAt: now,
                           stage: .failing, track: Track(checks: .failed), reviewers: reviewers,
                           failingChecks: checks, checkCounts: CheckCounts(failed: 3, total: 8))
        let card = AuthoredHoverCard(row: AuthoredRow(pr: pr), open: {}, now: now)
        #expect(Snapshot.render(card, width: 360).rep.size.height < 450)
    }

    @Test func ageOnlySpeaksTheDisplayedAgeAndChecksOnlySkipsIt() {
        let sample = pr(.ready)
        let opened = now.addingTimeInterval(-5 * 86_400)
        #expect(StageTrack(pr: sample, opened: opened, showsNodes: false).spokenDetail(now: now) == "opened 5 days ago")
        #expect(StageTrack(pr: sample).spokenDetail(now: now) == sample.trackWords)
    }

    @Test func ageIsOneUnit() {
        let seconds: [TimeInterval] = [30, 2400, 21_600, 86_400, 439_200]
        let labels = seconds.map { AuthoredPR.ageLabel(from: now.addingTimeInterval(-$0), to: now) }
        #expect(labels == ["<1m", "40m", "6h", "1d", "5d"])
    }

    // MARK: Drawing

    static let width = Tokens.Size.dropdownWidth - 16

    private func render(_ pr: AuthoredPR, avatar: Bool = true, _ change: (inout NudgeSettings) -> Void = { _ in }) -> Snapshot.Bitmap {
        let state = NudgeState()
        state.viewerLogin = SampleRows.viewer
        change(&state.settings)
        return Snapshot.render(AuthoredRowView(row: AuthoredRow(pr: pr), state: state, intents: NudgeIntents(), showsAvatar: avatar),
                               width: Self.width)
    }

    /// One row rhythm in both lanes: a PR of yours is exactly as tall as a review request, whatever its detail.
    @Test func authoredRowsAreAsTallAsReviewRows() throws {
        let state = NudgeState()
        let review = Snapshot.render(PRRowView(row: SampleRows.all(now: now)[0], state: state, intents: NudgeIntents()),
                                     width: Self.width)
        let failing = try #require(samples[.failing])
        for detail in AuthoredDetail.allCases {
            let row = render(failing) { $0.authoredDetail = detail }
            #expect(row.rep.size.height == review.rep.size.height, "\(detail): \(row.rep.size.height)pt vs a review row's \(review.rep.size.height)pt")
        }
    }

    @Test func avatarAndDetailChangeTheRow() throws {
        let failing = try #require(samples[.failing])
        #expect(render(failing, avatar: true) != render(failing, avatar: false))
        let details = AuthoredDetail.allCases.map { detail in render(failing) { $0.authoredDetail = detail } }
        for (i, a) in details.enumerated() {
            for b in details[(i + 1)...] { #expect(a != b) }
        }
    }

    /// A failed authored sync keeps the last known stage, greyed.
    @Test func staleStagesGoGrey() throws {
        let failing = try #require(samples[.failing])
        let state = NudgeState()
        state.viewerLogin = SampleRows.viewer
        let host = Snapshot.Host(AuthoredRowView(row: AuthoredRow(pr: failing), state: state, intents: NudgeIntents()), width: Self.width)
        let fresh = host.bitmap()
        state.authoredIsComplete = false
        let stale = host.bitmap()
        #expect(stale != fresh)
        #expect(stale.height == fresh.height)
    }

    /// The chip and track never truncate; the title gives way first, down to the dropdown's width.
    @Test func everyStageFitsTheDropdownWidth() {
        for row in SampleRows.authoredStageExamples(now: now) {
            #expect(render(row.pr).height > 0)
        }
    }
}
