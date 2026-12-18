import NudgeCore
@testable import NudgeUI
import Testing

@MainActor struct NotificationSettingsTests {
    @Test(arguments: [false, true])
    func addingAnOverrideDoesNotReadSettingsDuringMutation(trackAuthored: Bool) {
        let state = NudgeState()
        state.settings.trackAuthored = trackAuthored
        let intents = NudgeIntents(updateSettings: { change in change(&state.settings) })
        let view = NotificationSettingsView(state: state, intents: intents, showAuthored: trackAuthored)
        view.addOverride(repo: "acme/api")
        #expect(state.settings.repoRules == (trackAuthored ? [:] : ["acme/api": .silent]))
        #expect(state.settings.authoredRepoRules == (trackAuthored ? ["acme/api": .silent] : [:]))
    }
}
