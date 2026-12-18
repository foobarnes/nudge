import Foundation
@testable import NudgeCore
import Testing

@Suite struct ListFilterTests {
    @Test(arguments: [
        (ListFilter.Field.author, " alice ", "al"),
        (.label, " WORK IN PROGRESS ", "progress"),
        (.repo, "ACME/sandbox-?*", "acme/sandbox"),
        (.baseBranch, " release/v2 ", "feature/work"),
        (.size, " M ", "s"),
        (.title, " Token Refresh ", "token-refresh"),
    ])
    func matchesTheSameFieldsInBothLanes(field: ListFilter.Field, match: String, miss: String) {
        let url = URL(string: "https://github.com/acme/sandbox-app/pull/42")!
        let diff = DiffStat(additions: 35, deletions: 15, files: 2)
        let review = WaitingPR(prID: "review", repo: "acme/sandbox-app", number: 42, title: "Fix token refresh",
                               url: url, author: "Alice", headRef: "feature/work", via: .direct, requestedBy: "bo",
                               requestKey: "request", requestedAt: nil, waitingSince: nil, diff: diff,
                               baseRef: "release/v2", labels: ["Work in progress"])
        let authored = AuthoredPR(prID: "authored", repo: review.repo, title: review.title, headRef: review.headRef,
                                  baseRef: "release/v2", number: 43, url: url, createdAt: .distantPast,
                                  stage: .failing, stageSince: nil, track: Track(), labels: ["Work in progress"], diff: diff)
        var rule = ListFilter(lane: .both, field: field, value: match)
        #expect(rule.matches(review))
        #expect(rule.matches(authored, viewer: "Alice"))
        rule.lane = .review
        #expect(rule.matches(review))
        #expect(!rule.matches(authored, viewer: "Alice"))
        rule.lane = .authored
        #expect(!rule.matches(review))
        #expect(rule.matches(authored, viewer: "Alice"))
        rule.lane = .both
        rule.value = miss
        #expect(!rule.matches(review))
        #expect(!rule.matches(authored, viewer: "Alice"))
        rule.value = " \n "
        #expect(!rule.matches(review))
        #expect(!rule.matches(authored, viewer: "Alice"))
    }

    @Test func unknownMetadataAndInvalidRulesDoNotMatch() {
        let pr = makePR(repo: "acme/sandbox-app")
        for (field, value): (ListFilter.Field, String) in [(.baseBranch, "main"), (.size, "xs"), (.label, "wip"),
                                                          (.repo, "["), (.repo, "sandbox-*"), (.repo, "acme/*\0")] {
            #expect(!ListFilter(lane: .both, field: field, value: value).matches(pr))
        }
    }
}

extension NudgeControllerTests {
    @Test func filtersDriveRowsAndBothCountsWithTrackingOnAndOff() {
        let c = controller("authored-dev.json")
        c.start()
        defer { c.stop() }
        c.updateSettings { $0.trackAuthored = true }
        let baseline = c.state.waitingOnYouCount
        let baselineAuthored = c.state.authoredNeedsYou.count
        let failingID = c.state.authoredRows.first { $0.pr.number == 512 }?.id
        var filteredSnapshot: SyncSnapshot?
        c.onSnapshot = { filteredSnapshot = $0 }
        c.state.newAuthoredIDs = Set([failingID].compactMap { $0 })
        c.updateSettings {
            $0.filters = [ListFilter(lane: .review, field: .repo, value: "acme/*"),
                          ListFilter(lane: .authored, field: .repo, value: "tinyparse/*")]
        }
        #expect(c.state.rows.isEmpty)
        #expect(!c.state.authoredRows.contains { $0.pr.number == 512 })
        #expect(c.state.waitingOnYouCount == baseline - 6)
        #expect(c.state.authoredNeedsYou.count == baselineAuthored - 2)
        #expect(c.state.newAuthoredIDs.isEmpty)
        #expect(filteredSnapshot?.authored.contains { $0.repo == "tinyparse/tinyparse" } == false)
        c.updateSettings { $0.trackAuthored = false }
        #expect(c.state.waitingOnYouCount == 0)
        c.updateSettings { $0.filters = [] }
        #expect(c.state.rows.map(\.pr.number) == [4188, 4211, 930, 88])
        #expect(c.state.waitingOnYouCount == 4)
    }

    @Test func filterEditsAndPillAcknowledgmentKeepTheOtherLaneUnread() throws {
        let c = controller("authored-dev.json")
        c.start()
        defer { c.stop() }
        c.updateSettings { $0.trackAuthored = true }
        let review = try #require(c.state.rows.first)
        let authored = try #require(c.state.authoredNeedsYou.first { $0.pr.number == 512 })
        let reviewRule = ListFilter(lane: .review, field: .title, value: review.pr.title)
        let authoredRule = ListFilter(lane: .authored, field: .title, value: authored.pr.title)
        let reviewPulse = c.state.newRequestPulse
        let authoredPulse = c.state.newAuthoredPulse

        c.state.newRowIDs = [review.id]
        c.state.newAuthoredIDs = [authored.id]
        c.state.listFilter = .review
        c.updateSettings { $0.filters = [reviewRule] }
        c.state.acknowledgeVisibleRows()
        #expect(c.state.newRowIDs.isEmpty)
        #expect(c.state.newAuthoredIDs == [authored.id])

        c.updateSettings { $0.filters = [] }
        #expect(c.state.newRowIDs.isEmpty)
        c.state.newRowIDs = [review.id]
        c.state.listFilter = .mine
        c.updateSettings { $0.filters = [authoredRule] }
        c.state.acknowledgeVisibleRows()
        #expect(c.state.newAuthoredIDs.isEmpty)
        #expect(c.state.newRowIDs == [review.id])

        c.updateSettings { $0.filters = [] }
        #expect(c.state.newAuthoredIDs.isEmpty)
        #expect(c.state.newRequestPulse == reviewPulse)
        #expect(c.state.newAuthoredPulse == authoredPulse)
    }

    @Test func filteredRequestsDoNotDeliverWhileHiddenOrLookNewOnReveal() {
        let c = controller()
        var posted: [PlannedNotification] = []
        c.onNotify = { posted.append($0) }
        let pr = makePR(waitingSince: now.addingTimeInterval(-7 * 86_400))
        let rule = ListFilter(lane: .review, field: .title, value: "Fix token")
        c.updateSettings { $0.filters = [rule] }
        applyReviews([pr], to: c, complete: false)
        #expect(posted.isEmpty)
        applyReviews([pr], to: c)
        #expect(posted.isEmpty)
        #expect(c.state.rows.isEmpty)
        c.updateSettings { $0.filters = [] }
        applyReviews([pr], to: c)
        #expect(posted.isEmpty, "first complete snapshot seeded the existing request and its red tier")
        #expect(c.state.rows.map(\.pr) == [pr])
    }

    @Test func hidingAnAlertedReviewForOverADayDoesNotMakeItNewAgain() {
        let c = controller()
        var posted: [PlannedNotification] = []
        c.onNotify = { posted.append($0) }
        let pr = makePR(waitingSince: now)
        let rule = ListFilter(lane: .review, field: .title, value: "Fix token")
        applyReviews([], to: c)
        applyReviews([pr], to: c)
        #expect(posted.map(\.kind) == [.newRequest])
        #expect(c.state.newRowIDs == [pr.requestKey])
        c.updateSettings { $0.filters = [rule] }
        #expect(c.state.newRowIDs.isEmpty)
        #expect(c.row(withID: pr.requestKey) == nil)
        applyReviews([pr], to: c, elapsed: 25 * 3600)
        c.updateSettings { $0.filters = [] }
        applyReviews([pr], to: c, elapsed: 25 * 3600 + 1)
        #expect(posted.map(\.kind) == [.newRequest])
        #expect(c.state.rows.map(\.pr) == [pr])
    }

    @Test func aNewMatchingRequestOnAPartialSyncDoesNotNotifyOrRemindWhileHidden() {
        let c = controller()
        var posted: [PlannedNotification] = []
        c.onNotify = { posted.append($0) }
        applyReviews([], to: c)
        let pr = makePR(waitingSince: now.addingTimeInterval(-7 * 86_400))
        c.updateSettings { $0.filters = [ListFilter(lane: .review, field: .title, value: "Fix token")] }
        applyReviews([pr], to: c, complete: false)
        #expect(posted.isEmpty)
        c.updateSettings { $0.filters = [] }
        applyReviews([pr], to: c)
        #expect(posted.map(\.kind) == [.redReminder], "revealing a known request is not a new arrival")
    }

    @Test func ruleEditsReconcileKnownReviewsOmittedFromAPartialSnapshot() {
        let c = controller()
        var snapshot: SyncSnapshot?
        var posted: [PlannedNotification] = []
        c.onSnapshot = { snapshot = $0 }
        c.onNotify = { posted.append($0) }
        let matched = makePR(id: "matched", repo: "acme/matched")
        let unrelated = makePR(id: "unrelated", repo: "acme/unrelated", key: "RRE_b")
        applyReviews([], to: c)
        applyReviews([matched, unrelated], to: c)
        #expect(Set(posted.compactMap(\.url)) == [matched.url, unrelated.url])
        applyReviews([], to: c, complete: false)
        #expect(snapshot?.filteredReviewURLs.isEmpty == true)
        c.updateSettings { $0.filters = [ListFilter(lane: .review, field: .repo, value: "acme/matched")] }
        #expect(snapshot?.reviewsAreComplete == false)
        #expect(snapshot?.prs.isEmpty == true)
        #expect(snapshot?.filteredReviewURLs == [matched.url])
        applyReviews([], to: c, complete: false)
        #expect(snapshot?.filteredReviewURLs == [matched.url])
        applyReviews([], to: c)
        #expect(snapshot?.reviewsAreComplete == true)
        #expect(snapshot?.filteredReviewURLs.isEmpty == true, "a complete snapshot can forget departed reviews")
    }

    private func applyReviews(_ prs: [WaitingPR], to controller: NudgeController, complete: Bool = true,
                              elapsed: TimeInterval = 0) {
        let snapshot = SyncSnapshot(prs: prs, isComplete: complete, fetchedAt: now.addingTimeInterval(elapsed))
        controller.apply(.synced(SyncResult(snapshot: snapshot, viewer: "octocat", orgs: [], capped: false, notice: nil)))
    }
}
