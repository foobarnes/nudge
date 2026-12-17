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

    @Test(arguments: [(Stage.failing, "/checks"), (.changes, "/files"), (.comments, "/files"),
                      (.conflict, "/conflicts"), (.ready, ""), (.inReview, "")])
    func batchWithoutAMatchOpensTheStagePage(stage: Stage, suffix: String) {
        let pr = makeActionPR(stage: stage)
        let startOnly = action("Start", on: [.startReview])
        let expected = URL(string: "https://github.com/acme/api/pull/4219\(suffix)")!
        #expect(FixActions.plan(for: pr, in: [startOnly]) == .open(expected))
    }
}
