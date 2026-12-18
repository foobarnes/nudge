import NudgeCore
@testable import NudgeUI
import SwiftUI
import Testing

@MainActor
struct ListSettingsTests {
    @Test(arguments: [false, true])
    func savedAuthoredDetailOnlyChangesListSettingsWhenTracked(_ tracked: Bool) {
        let state = NudgeState()
        state.settings.trackAuthored = tracked
        state.settings.authoredDetail = .checksAndAge
        let host = Snapshot.Host(Cards(state: state), width: 450)
        let before = host.bitmap()

        state.settings.authoredDetail = .off

        let changed = host.bitmap() != before
        #expect(changed == tracked, "Only a visible Your PR detail picker should change")
    }

    // Render the settings column without the live sample timers from the adjacent preview.
    private struct Cards: View {
        let state: NudgeState
        var body: some View { ListSettingsView(state: state, intents: NudgeIntents()).cards }
    }
}
