import NudgeCore
import SwiftUI

/// The Settings › List preview: sample requests drawn by `RowList`, the list the dropdown and the widget draw, so
/// it shows the real rows, group headers, sort, and grouping for `settings`, and follows any change to them. With
/// Track your PRs on it is the mixed list (All): sample PRs of yours among the requests, then Waiting on others. It
/// builds no row UI of its own; `ListPreviewTests` holds it to the dropdown's list pixel for pixel.
struct ListPreview: View {
    let settings: NudgeSettings
    /// The dropdown's clock (`H:MM:SS`, ticking) by default; tests turn it off so renders stay identical.
    var live = true
    /// Fixed when the preview appears, so timers keep counting as settings change instead of restarting.
    @State private var rows: [PRRow]
    @State private var authored: [AuthoredRow]

    init(settings: NudgeSettings, rows: [PRRow] = SampleRows.all(now: .now),
         authored: [AuthoredRow] = SampleRows.authored(now: .now), live: Bool = true) {
        self.settings = settings
        self.live = live
        _rows = State(initialValue: rows)
        _authored = State(initialValue: authored)
    }

    var body: some View {
        RowList(state: Self.state(settings: settings, rows: rows, authored: authored), intents: NudgeIntents(), live: live)
    }

    /// A throwaway state holding only what the list reads: the samples and the settings.
    static func state(settings: NudgeSettings, rows: [PRRow], authored: [AuthoredRow]) -> NudgeState {
        let state = NudgeState()
        state.settings = settings
        state.rows = rows.filter { row in !settings.filters.contains { $0.matches(row.pr) } }
        state.authoredRows = settings.trackAuthored ? authored.filter { row in
            !settings.filters.contains { $0.matches(row.pr, viewer: SampleRows.viewer) }
        } : []
        state.viewerLogin = SampleRows.viewer
        return state
    }
}

/// The preview as the List tab shows it: a dropdown-width glass panel, captioned below so its top lines up with the
/// first settings card. Display only; clicks and hovers do nothing, avatars stay letters (the sample owners are made
/// up), and VoiceOver reads it as one element.
struct ListPreviewPanel: View {
    let settings: NudgeSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ListPreview(settings: settings)
                .padding(8)
                .frame(width: Tokens.Size.dropdownWidth)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(Tokens.Palette.text)
                .glassEffect(.regular, in: .rect(cornerRadius: Tokens.Radius.dropdown, style: .continuous))
                .environment(\.loadsAvatars, false)
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Preview of the request list with sample requests")
            Text(settings.trackAuthored ? "Sample requests and PRs, drawn as the dropdown and widget draw yours."
                                        : "Sample requests, drawn as the dropdown and widget draw yours.")
                .font(Tokens.Typo.rowSubtitle)
                .foregroundStyle(Tokens.Palette.settingsSecondary)
                .padding(.horizontal, 4)
                .frame(width: Tokens.Size.dropdownWidth, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
        }
    }
}
