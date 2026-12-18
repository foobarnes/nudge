import NudgeCore
import SwiftUI

/// How the list (dropdown and expanded widget) is ordered, what each row shows, and how your own PRs join it.
struct ListSettingsView: View {
    let state: NudgeState
    let intents: NudgeIntents

    private var tracksAuthored: Bool { state.settings.trackAuthored }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SettingsHeader(title: "List", subtitle: tracksAuthored
                    ? "How requests and your PRs are ordered, what each row shows, and what stays out."
                    : "How requests are ordered and what each row shows.")
                // Beside the settings when the window is wide enough for both; above them otherwise.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 16) {
                        cards.frame(minWidth: 300, idealWidth: 300, maxWidth: .infinity)
                        ListPreviewPanel(settings: state.settings)
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        ListPreviewPanel(settings: state.settings)
                        cards
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    var cards: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsCard {
                SettingsRow(title: "Sort by", note: tracksAuthored
                    ? "Order of the list. Your PRs count their wait from when their stage last changed. The menu bar and widget timers always show the longest review wait."
                    : "Order of the request list. The menu bar and widget timers always show the longest wait.") {
                    SelectionPicker(title: "Sort by", selection: intents.setting(\.sortBy, from: state),
                                 options: RowSort.allCases.map { ($0, $0.title) })
                }
                Divider().overlay(.white.opacity(0.07))
                SettingsRow(title: "Group by", note: tracksAuthored
                    ? "Groups follow the sort: the group holding the first request comes first. Your PRs group inside each section."
                    : "Groups follow the sort: the group holding the first request comes first.") {
                    SelectionPicker(title: "Group by", selection: intents.setting(\.groupBy, from: state),
                                 options: RowGrouping.allCases.map { ($0, $0.title) })
                }
            }

            SettingsCard {
                SettingsRow(title: "Time format", note: "Hover any time for the exact value.") {
                    SelectionPicker(title: "Time format", selection: intents.setting(\.durationStyle, from: state),
                                    options: [(.exact, "Exact"), (.rounded, "Rounded")])
                }
                DurationStylePreview(style: state.settings.durationStyle)
                    .padding(.bottom, 6)
            }

            SettingsCard {
                rowDetail("Show PR number", note: "#6903 before the title. The hover card always shows it.", \.showPRNumber)
                Divider().overlay(.white.opacity(0.07))
                rowDetail("Show file count", note: "“12 files” before the line counts. The hover card always shows it.", \.showFileCount)
                Divider().overlay(.white.opacity(0.07))
                rowDetail("Show diff bar", note: "GitHub's five green and red squares after the line counts.", \.showDiffBar)
                Divider().overlay(.white.opacity(0.07))
                rowDetail("Show work time", note: "“9h 12m work” under the timer: waiting time inside your working hours. Hovering the timer breaks it down either way.", \.showWorkTime)
                if tracksAuthored {
                    Divider().overlay(.white.opacity(0.07))
                    SettingsRow(title: "Your PR detail", note: "Where work time sits on your PRs: checks, reviews and merge, then age. Or age only, checks only, or off.") {
                        SelectionPicker(title: "Your PR detail", selection: intents.setting(\.authoredDetail, from: state),
                                        options: AuthoredDetail.allCases.map { ($0, $0.title) })
                    }
                }
                Divider().overlay(.white.opacity(0.07))
                rowDetail("Tint urgent rows", note: "A faint amber or red fill behind rows past the escalation thresholds. The timer color shows urgency either way.", \.tintUrgentRows)
            }

            yourPullRequests
            ListFiltersCard(filters: intents.setting(\.filters, from: state))
        }
        // Beside the preview the column is measured wider than it is laid out; without this its longest notes
        // lose their last line to make up the difference.
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Whether your own PRs are tracked, and how they join the list. The rest of the card waits on the first switch.
    private var yourPullRequests: some View {
        let tracked = state.settings.trackAuthored
        return SettingsCard {
            SettingsLabel("Your pull requests").padding(.bottom, 2)
            rowDetail("Track your PRs", note: "Open PRs you authored, in the orgs and repos Nudge watches, led by your avatar under All. Hidden orgs stay hidden.", \.trackAuthored)
            Group {
                Divider().overlay(.white.opacity(0.07))
                SettingsRow(title: "List opens on", note: "All, To review or Your PRs, the filter under the list's header; or wherever you left it.") {
                    SelectionPicker(title: "List opens on", selection: intents.setting(\.listOpensOn, from: state),
                                    options: ListOpensOn.allCases.map { ($0, $0.title) })
                }
                Divider().overlay(.white.opacity(0.07))
                SettingsRow(title: "Place your PRs", note: "Where your PRs sit under All. Mixed puts a failing PR beside an old review request; they can also follow or lead review requests.") {
                    SelectionPicker(title: "Place your PRs", selection: intents.setting(\.placeAuthored, from: state),
                                    options: AuthoredPlacement.allCases.map { ($0, $0.title) })
                }
                Divider().overlay(.white.opacity(0.07))
                rowDetail("Show Waiting on others", note: "Your PRs that need nothing from you, in a section at the end. Off leaves them out until they need you.", \.showWaitingOnOthers)
                Divider().overlay(.white.opacity(0.07))
                rowDetail("Include drafts", note: "Drafts show under Waiting on others with a dashed chip, and never notify.", \.includeDrafts)
            }
            .disabled(!tracked)
            .opacity(tracked ? 1 : 0.5)
            .motion(Motion.crossfade, value: tracked)
        }
    }

    private func rowDetail(_ title: String, note: String, _ key: WritableKeyPath<NudgeSettings, Bool>) -> some View {
        SettingsRow(title: title, note: note) {
            Toggle(title, isOn: intents.setting(key, from: state))
                .labelsHidden().toggleStyle(SettingsSwitchStyle())
        }
    }
}

/// The collapsed widget's timer for a request waiting 1d 11h 12m ("1d 11h" or "35h"), changing as the setting does.
/// Rows aren't sampled here: the list preview beside the settings already draws their work time. Hovering shows the
/// exact value, the live clock the real widget opens to.
private struct DurationStylePreview: View {
    let style: DurationStyle
    private static let waiting: TimeInterval = 126_720   // 1d 11h 12m

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Widget").font(Tokens.Typo.caption).foregroundStyle(Tokens.Palette.settingsSecondary)
            HStack(spacing: 8) {
                TierDot(tier: .red, isTeam: false)
                // The hidden exact text holds the wider width, so the box doesn't resize as the setting flips.
                ZStack(alignment: .leading) {
                    timer(.exact).hidden()
                    timer(style)
                }
            }
            .frame(height: 28, alignment: .leading)
            .contentShape(Rectangle())
            .tooltip("Waiting \(DurationFormat.clock(Self.waiting))")
        }
        .contentTransition(.numericText())
        .motion(Motion.roll, value: style)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .fixedSize()
        .background(Tokens.Palette.settingsField, in: RoundedRectangle(cornerRadius: Tokens.Radius.settingsField, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(style == .rounded ? "Example widget timer: 35 hours" : "Example widget timer: 1 day 11 hours")
    }

    private func timer(_ style: DurationStyle) -> some View {
        Text(verbatim: DurationFormat.string(Self.waiting, style))
            .font(Tokens.Typo.pillTimer).monospacedDigit().tracking(-0.42)
            .foregroundStyle(Tokens.Tier.text(.red))
    }
}

extension RowSort {
    var title: String {
        switch self {
        case .longestWaiting: "Longest waiting"
        case .newest: "Newest request"
        case .smallestDiff: "Smallest diff first"
        case .largestDiff: "Largest diff first"
        case .fewestFiles: "Fewest files first"
        case .mostFiles: "Most files first"
        case .repository: "Repository, A to Z"
        }
    }
}

extension RowGrouping {
    var title: String {
        switch self {
        case .none: "None"
        case .repository: "Repository"
        case .owner: "Owner"
        case .urgency: "Urgency"
        case .size: "Diff size"
        case .author: "Author"
        }
    }
}

extension AuthoredDetail {
    var title: String {
        switch self {
        case .checksAndAge: "Checks and age"
        case .age: "Age only"
        case .checks: "Checks only"
        case .off: "Off"
        }
    }
}

extension ListOpensOn {
    var title: String {
        switch self {
        case .all: "All"
        case .review: "To review"
        case .mine: "Your PRs"
        case .lastUsed: "Where you left it"
        }
    }
}

extension AuthoredPlacement {
    var title: String {
        switch self {
        case .mixed: "Mixed, by urgency"
        case .after: "After review requests"
        case .before: "Before review requests"
        }
    }
}
