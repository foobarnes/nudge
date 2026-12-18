import Foundation
@testable import NudgeCore
import Testing

@Suite struct StageResolverTests {
    @Test(arguments: [
        "draft", "failing", "changes", "comments", "conflict", "noReviewer", "ready",
        "runningApproved", "partial", "inReview", "running", "blocked", "merged", "verdictAfterComment",
        "failingAfterCommentAndPush"
    ]) func resolvesStageFixtures(_ name: String) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try Data(contentsOf: fixtureURL("authored-stages.json"))
        let fixture = try #require(JSONSerialization.jsonObject(with: data) as? [String: JSON])
        let base = try #require(fixture["base"])
        let overrides = try #require(fixture[name])
        let node = try decoder.decode(AuthoredNode.self, from: JSONSerialization.data(withJSONObject:
            base.merging(overrides) { _, value in value }))
        let pr = StageResolver.resolve(node, viewer: "octocat", now: iso("2026-12-17T15:00:00Z"))
        let expectedStage = ["verdictAfterComment": "ready", "failingAfterCommentAndPush": "failing"][name] ?? name
        #expect(pr.stage.rawValue == expectedStage)
        switch name {
        case "failingAfterCommentAndPush":
            #expect(pr.commentCount == 0)
            #expect(pr.latestFeedback == nil)
            #expect(pr.track.reviews == .none)
            let action = ReviewAction(name: "Fix checks", symbol: "link", kind: .openURL,
                                      template: "https://example.com/?notes={feedback}", runOn: [.fixMyPR], fixWhen: [.failing])
            #expect(FixActions.plan(for: pr, in: [action]) == .run([action]))
            #expect(try ActionRendering.render(action, pr: pr, allowedSchemes: [])
                    == .url(URL(string: "https://example.com/?notes=Please%20add%20a%20test.%0AThanks.")!))
        case "failing":
            #expect(pr.failingChecks == ["lint", "test (windows-latest)"])
            #expect(pr.checkCounts == CheckCounts(failed: 2, total: 14))
            #expect(pr.stageSince == iso("2026-12-17T14:20:00Z"))
            #expect(pr.track == Track(checks: .failed, reviews: .changes, merge: .conflict))
        case "comments":
            #expect(pr.commentCount == 3)
            #expect(pr.latestFeedback == "Please add a test.")
            let action = ReviewAction(name: "Inspect", symbol: "link", kind: .openURL,
                                      template: "https://example.com/?notes={feedback}")
            #expect(try ActionRendering.render(action, pr: pr, allowedSchemes: [])
                    == .url(URL(string: "https://example.com/?notes=Please%20add%20a%20test.%0AThanks.")!))
            #expect(pr.reviewers.map(\.login) == ["review-helper[bot]"])
        case "partial":
            #expect(pr.stageLabel == "1 of 2")
            #expect(pr.reviewers.contains { $0.login == "acme/backend" && $0.verdict == .pending })
        case "inReview":
            #expect(pr.commentCount == 0)
            #expect(pr.reviewers.map(\.login) == ["alice", "acme/backend"])
        case "verdictAfterComment":
            #expect(pr.latestFeedback == nil)
            #expect(pr.commentCount == 0)
            #expect(pr.reviewers.map(\.verdict) == [.approved])
        case "runningApproved":
            #expect(!pr.stage.isYourMove)
            #expect(pr.track.merge == .blocked)
        case "blocked":
            #expect(pr.track.merge == .blocked)
            #expect(!pr.githubReportsMergeBlocked)
            let blocked = base.merging(overrides) { _, value in value }
                .merging(["mergeable": "MERGEABLE", "mergeStateStatus": "BLOCKED"]) { _, value in value }
            let blockedNode = try decoder.decode(AuthoredNode.self, from: JSONSerialization.data(withJSONObject: blocked))
            let known = StageResolver.resolve(blockedNode, viewer: "octocat", now: iso("2026-12-17T15:00:00Z"))
            #expect(known.stage == .blocked)
            #expect(known.githubReportsMergeBlocked)
        case "merged":
            #expect(pr.track.merge == .merged)
        default: break
        }
    }
}
