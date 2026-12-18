import NudgeCore
import SwiftUI
import Testing
@testable import NudgeUI

@MainActor
struct PillLayoutTests {
    @Test(arguments: [false, true])
    func stackedLayoutKeepsTimerAtAnchoredEdge(bottom: Bool) {
        let state = NudgeState.sampleAuthored()
        state.settings.pillLayout = .stacked
        let sizes = render(state, anchor: bottom ? .bottomTrailing : .topTrailing)
        #expect(sizes.timer.width > 0 && sizes.authored.width > 0)
        #expect(sizes.authoredOffset == CGSize(width: 0, height: bottom ? -54 : 54))
        #expect(sizes.collapsed.height == 100)
    }

    @Test func sideBySideHoverWidensOnlyAuthoredPill() {
        let state = NudgeState.sampleAuthored()
        let rest = render(state)
        let hover = render(state, hovered: true)
        #expect(rest.timer == hover.timer)
        #expect(hover.authored.width > rest.authored.width)
        #expect(rest.authoredOffset.width == -(rest.timer.width + 8))
        #expect(hover.collapsed.width == hover.timer.width + hover.authored.width + 8)
    }

    @Test func soloStageCountsKeepTheWholeHoverTarget() throws {
        let state = NudgeState.sampleAuthored()
        state.rows = []
        state.authoredRows = [try #require(state.authoredNeedsYou.first)]
        let rest = render(state)
        let hover = render(state, hovered: true)
        #expect(rest.authored.width > 0)
        #expect(hover.authored.width >= rest.authored.width)
    }

    @Test func onlyYourMoveCountsAndTrackOffIgnoresAuthoredState() {
        let state = NudgeState.sampleAuthored()
        state.rows = []
        let authored = render(state)
        #expect(authored.timer == .zero)
        #expect(authored.collapsed == authored.authored)
        state.authoredRows = state.authoredWaiting
        #expect(render(state).authored == .zero)

        let reviews = NudgeState.sampleAuthored()
        reviews.settings.trackAuthored = false
        reviews.settings.pillLayout = .stacked
        reviews.newAuthoredIDs = Set(reviews.authoredRows.map(\.id))
        reviews.newAuthoredPulse = 1
        let off = render(reviews)
        reviews.authoredRows = []
        let legacy = render(reviews)
        #expect(off == legacy)
    }

    private func render(_ state: NudgeState, anchor: Alignment = .topTrailing, hovered: Bool = false)
        -> PillSizes {
        var sizes = PillSizes()
        let view = PillView(state: state, intents: NudgeIntents(), anchor: anchor, authoredHovered: hovered)
            .onPreferenceChange(PillSizesKey.self) { value in MainActor.assumeIsolated { sizes = value } }
        _ = Snapshot.render(view, width: 520)
        return sizes
    }
}
