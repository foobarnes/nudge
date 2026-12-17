import Foundation
@testable import NudgeCore
import Testing

@Suite struct FixActionsTests {
    private func action(_ name: String, on: Set<ReviewAction.Trigger> = [.fixMyPR],
                        when stages: Set<ReviewAction.FixStage> = ReviewAction.defaultFixWhen) -> ReviewAction {
        ReviewAction(name: name, symbol: "play", kind: .terminal, template: "", runOn: on, fixWhen: stages)
    }

    @Test func batchRunsOnlyMatchingActionsInSettingsOrder() {
        let both = action("Both", on: [.startReview, .fixMyPR])
        let startOnly = action("Start", on: [.startReview])
        let commentsOnly = action("Comments", when: [.comments])
        let fix = action("Fix", when: [.changes])
        let manual = action("Manual", on: [])
        let actions = [both, startOnly, commentsOnly, fix, manual]
        let pr = makeActionPR()

        #expect(FixActions.plan(for: pr, in: actions) == .run([both, fix]))
        #expect(FixActions.plan(for: pr, in: actions, actionID: fix.id) == .run([fix]))
        #expect(FixActions.plan(for: pr, in: actions, actionID: commentsOnly.id) == .none)
        #expect(FixActions.plan(for: pr, in: actions, actionID: startOnly.id) == .none)
        #expect(FixActions.plan(for: pr, in: actions, actionID: UUID()) == .none)
    }

    @Test func disablingAndReenablingKeepsTheFixOnlyTrigger() throws {
        var fix = action("Fix only")
        let pr = makeActionPR()
        fix.runsAutomatically = false
        let saved = try JSONEncoder().encode(fix)
        fix = try JSONDecoder().decode(ReviewAction.self, from: saved)
        #expect(fix.runOn == [.fixMyPR])
        #expect(FixActions.plan(for: pr, in: [fix]) == .open(pr.url.appendingPathComponent("files")))
        #expect(FixActions.plan(for: pr, in: [fix], actionID: fix.id) == .run([fix]))

        fix.runsAutomatically = true
        #expect(fix.runOn == [.fixMyPR])
        #expect(!fix.runOnStart)
        #expect(FixActions.plan(for: pr, in: [fix]) == .run([fix]))
    }

    @Test func legacyStartEditsDoNotUnpauseFixActions() throws {
        var fix = action("Fix only")
        let pr = makeActionPR()
        let fallback = FixActions.Plan.open(pr.url.appendingPathComponent("files"))
        fix.runsAutomatically = false

        fix.runOnStart = true
        #expect(fix.runOnStart, "The review-only Start checkbox can still enable Start")
        #expect(FixActions.plan(for: pr, in: [fix]) == fallback)
        fix = try JSONDecoder().decode(ReviewAction.self, from: JSONEncoder().encode(fix))
        #expect(fix.runOnStart)
        #expect(FixActions.plan(for: pr, in: [fix]) == fallback)

        fix.runOnStart = false
        fix = try JSONDecoder().decode(ReviewAction.self, from: JSONEncoder().encode(fix))
        #expect(!fix.runOnStart)
        #expect(fix.runOn == [.fixMyPR])
        #expect(FixActions.plan(for: pr, in: [fix]) == fallback)
    }

    @Test(arguments: [(Stage.failing, "/checks"), (.changes, "/files"), (.comments, "/files"),
                      (.conflict, "/conflicts"), (.ready, ""), (.inReview, "")])
    func batchWithoutAMatchOpensTheStagePage(stage: Stage, suffix: String) {
        let pr = makeActionPR(stage: stage)
        let startOnly = action("Start", on: [.startReview])
        let expected = URL(string: "https://github.com/acme/api/pull/4219\(suffix)")!
        #expect(FixActions.plan(for: pr, in: [startOnly]) == .open(expected))
    }
}
