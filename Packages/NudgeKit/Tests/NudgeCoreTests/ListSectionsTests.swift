import Foundation
@testable import NudgeCore
import Testing

/// The list's three filters: what each shows, in which sections, and where your PRs sit among review requests.
@Suite struct ListSectionsTests {
    let now = at("2026-01-09 17:00")

    /// Oldest-first, as `NudgeController` hands rows over.
    var reviews: [PRRow] {
        [
            review("r-red", hoursAgo: 26, tier: .red, lines: 170),
            review("r-amber", hoursAgo: 5, tier: .amber, lines: 17),
            review("r-fresh", hoursAgo: 1, tier: .fresh, lines: 449),
        ]
    }

    var needsYou: [AuthoredRow] {
        [
            authored("ready", stage: .ready, stageHoursAgo: 0.1, lines: 98),
            authored("changes", stage: .changes, stageHoursAgo: 20, lines: 260),
            authored("failing", stage: .failing, stageHoursAgo: 0.6, lines: 39),
            authored("comments", stage: .comments, stageHoursAgo: 2, lines: 5),
        ]
    }

    var waiting: [AuthoredRow] {
        [
            authored("running", stage: .runningApproved, stageHoursAgo: 0.1, lines: 40),
            authored("in-review", stage: .inReview, stageHoursAgo: 6, lines: 124),
        ]
    }

    func sections(_ filter: ListFilterMode, _ change: (inout NudgeSettings) -> Void = { _ in }) -> [ListSection] {
        var settings = NudgeSettings()
        settings.trackAuthored = true
        change(&settings)
        return RowArrangement.sections(reviews: reviews, needsYou: needsYou, waiting: waiting, filter: filter,
                                       settings: settings, viewer: "octocat")
    }

    func ids(_ section: ListSection) -> [String] { section.entries.map(\.prID) }

    // MARK: Filters

    @Test func toReviewIsTodaysList() {
        let all = sections(.review)
        #expect(all.map(\.kind) == [.main])
        #expect(ids(all[0]) == ["r-red", "r-amber", "r-fresh"])
        // The same groups `RowArrangement.arrange` builds for the review-only list.
        #expect(all[0].groups.map(\.key) == [.all])
    }

    @Test func trackingOffShowsOnlyReviewRequestsWhateverTheFilter() {
        for filter in ListFilterMode.allCases {
            let all = sections(filter) { $0.trackAuthored = false }
            #expect(all.map(\.kind) == [.main])
            #expect(ids(all[0]) == ["r-red", "r-amber", "r-fresh"])
        }
    }

    @Test func allMixesByUrgencyThenWaitingOnOthers() {
        let all = sections(.all)
        #expect(all.map(\.kind) == [.main, .waitingOnOthers])
        // Red review, your red stages by time in stage, amber review, your amber stage, Ready, then fresh reviews.
        #expect(ids(all[0]) == ["r-red", "changes", "failing", "r-amber", "comments", "ready", "r-fresh"])
        // Their move: longest in stage first.
        #expect(ids(all[1]) == ["in-review", "running"])
        #expect(all[1].count == 2)
    }

    @Test func yourPRsSplitsIntoNeedsYouAndWaitingOnOthers() {
        let mine = sections(.mine)
        #expect(mine.map(\.kind) == [.needsYou, .waitingOnOthers])
        #expect(ids(mine[0]) == ["changes", "comments", "failing", "ready"])
        #expect(ids(mine[1]) == ["in-review", "running"])
        #expect(mine.flatMap(\.entries).allSatisfy { $0.authored != nil })
    }

    @Test func emptySectionsAreLeftOut() {
        var settings = NudgeSettings()
        settings.trackAuthored = true
        let onlyWaiting = RowArrangement.sections(reviews: [], needsYou: [], waiting: waiting, filter: .mine,
                                                  settings: settings, viewer: nil)
        #expect(onlyWaiting.map(\.kind) == [.waitingOnOthers])
        let nothing = RowArrangement.sections(reviews: [], needsYou: [], waiting: [], filter: .all,
                                              settings: settings, viewer: nil)
        #expect(nothing.isEmpty)
    }

    @Test func waitingOnOthersCanBeTurnedOff() {
        #expect(sections(.all) { $0.showWaitingOnOthers = false }.map(\.kind) == [.main])
        #expect(sections(.mine) { $0.showWaitingOnOthers = false }.map(\.kind) == [.needsYou])
    }

    // MARK: Placement

    @Test func placement() {
        let after = sections(.all) { $0.placeAuthored = .after }
        #expect(ids(after[0]) == ["r-red", "r-amber", "r-fresh", "changes", "comments", "failing", "ready"])
        let before = sections(.all) { $0.placeAuthored = .before }
        #expect(ids(before[0]) == ["changes", "comments", "failing", "ready", "r-red", "r-amber", "r-fresh"])
        // Placement only moves your-move PRs; Waiting on others stays at the end.
        #expect(after.last?.kind == .waitingOnOthers)
        #expect(before.last?.kind == .waitingOnOthers)
    }

    // MARK: Sort and group

    @Test func otherSortsCompareBothLanesOnOneKey() {
        let newest = sections(.all) { $0.sortBy = .newest }
        // Reviews by request time, your PRs by when their stage began.
        #expect(ids(newest[0]) == ["ready", "failing", "r-fresh", "comments", "r-amber", "changes", "r-red"])
        let smallest = sections(.all) { $0.sortBy = .smallestDiff }
        #expect(ids(smallest[0]) == ["comments", "r-amber", "failing", "ready", "r-red", "changes", "r-fresh"])
        // Their-move rows follow the sort inside their own section.
        #expect(ids(newest[1]) == ["running", "in-review"])
    }

    @Test func sortAppliesWithinEachLaneWhenPlacedApart() {
        let after = sections(.all) { $0.placeAuthored = .after; $0.sortBy = .newest }
        #expect(ids(after[0]) == ["r-fresh", "r-amber", "r-red", "ready", "failing", "comments", "changes"])
    }

    @Test func groupByAppliesInsideEachSection() {
        let all = sections(.all) { $0.groupBy = .urgency }
        #expect(all[0].groups.map(\.key) == [.tier(.red), .tier(.amber), .tier(.fresh)])
        #expect(all[0].groups[0].entries.map(\.prID) == ["r-red", "changes", "failing"])
        #expect(all[1].groups.map(\.key) == [.tier(.fresh)])

        let mine = sections(.mine) { $0.groupBy = .repository }
        #expect(mine[0].groups.map(\.key) == [.repository("acme/api")])
        #expect(sections(.mine) { $0.groupBy = .author }[0].groups.map(\.key) == [.author("octocat")])
    }

    // MARK: State

    @MainActor @Test func stateCountsAndOpening() {
        let state = NudgeState()
        state.settings.trackAuthored = true
        state.rows = reviews
        state.authoredRows = needsYou + waiting
        #expect(state.waitingOnYouCount == 7)
        #expect(state.listSections.map(\.kind) == [.main, .waitingOnOthers])
        #expect(state.listEntries.count == 9)

        state.listFilter = .review
        state.settings.listOpensOn = .mine
        state.listOpened()
        #expect(state.listFilter == .mine)
        #expect(state.listSections.map(\.kind) == [.needsYou, .waitingOnOthers])

        // Where you left it: opening keeps the filter.
        state.settings.listOpensOn = .lastUsed
        state.listFilter = .review
        state.listOpened()
        #expect(state.listFilter == .review)
    }

    @MainActor @Test func openingAndSwitchingFiltersAcknowledgesVisibleLanes() {
        let state = NudgeState()
        state.settings.trackAuthored = true
        state.settings.listOpensOn = .mine
        let reviewID = reviews[0].id
        let authoredID = needsYou[0].id
        state.newRowIDs = [reviewID]
        state.newAuthoredIDs = [authoredID]

        state.listOpened()
        state.acknowledgeVisibleRows()
        #expect(state.newRowIDs == [reviewID])
        #expect(state.newAuthoredIDs.isEmpty)

        state.newAuthoredIDs = [authoredID]
        state.listFilter = .review
        state.acknowledgeVisibleRows()
        #expect(state.newRowIDs.isEmpty)
        #expect(state.newAuthoredIDs == [authoredID])

        state.newRowIDs = [reviewID]
        state.listFilter = .all
        state.acknowledgeVisibleRows()
        #expect(state.newRowIDs.isEmpty)
        #expect(state.newAuthoredIDs.isEmpty)

        state.listFilter = .mine
        state.settings.trackAuthored = false
        state.newRowIDs = [reviewID]
        state.newAuthoredIDs = [authoredID]
        state.acknowledgeVisibleRows()
        #expect(state.newRowIDs.isEmpty)
        #expect(state.newAuthoredIDs == [authoredID])
    }

    @MainActor @Test func trackingOffCountsAndListsOnlyReviewRequests() {
        let state = NudgeState()
        state.settings.trackAuthored = false
        state.rows = reviews
        state.authoredRows = needsYou   // stale rows must not leak into a build with tracking off
        state.listFilter = .mine
        #expect(state.effectiveListFilter == .review)
        #expect(state.waitingOnYouCount == 3)
        #expect(state.listEntries.map(\.prID) == ["r-red", "r-amber", "r-fresh"])
    }

    // MARK: Builders

    private func review(_ id: String, hoursAgo: Double, tier: Tier, lines: Int) -> PRRow {
        let since = now.addingTimeInterval(-hoursAgo * 3600)
        let pr = WaitingPR(prID: id, repo: "acme/api", number: 1, title: id,
                           url: URL(string: "https://github.com/acme/api/pull/1")!, author: "alice", headRef: id,
                           via: .direct, requestedBy: nil, requestKey: id, requestedAt: since, waitingSince: since,
                           diff: DiffStat(additions: lines, deletions: 0, files: 1))
        return PRRow(pr: pr, level: .notify, tier: tier, workSeconds: nil, workSecondsToNextTier: nil,
                     snoozedUntil: nil, computedAt: now)
    }

    private func authored(_ id: String, stage: Stage, stageHoursAgo: Double, lines: Int) -> AuthoredRow {
        AuthoredRow(pr: AuthoredPR(
            prID: id, repo: "acme/api", title: id, headRef: id, baseRef: "main", number: 2,
            url: URL(string: "https://github.com/acme/api/pull/2")!, createdAt: now.addingTimeInterval(-5 * 86_400),
            stage: stage, stageSince: now.addingTimeInterval(-stageHoursAgo * 3600),
            diff: DiffStat(additions: lines, deletions: 0, files: 1)))
    }
}
