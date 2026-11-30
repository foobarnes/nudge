import NudgeCore
import SwiftUI

/// How the request list (dropdown and expanded widget) is ordered and what each row shows.
struct ListSettingsView: View {
    let state: NudgeState
    let intents: NudgeIntents
    private static let sample: TimeInterval = 126_720   // 1d 11h 12m

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SettingsHeader(title: "List", subtitle: "How requests are ordered and what each row shows.")

                SettingsCard {
                    SettingsRow(title: "Sort by", note: "Order of the request list. The menu bar and widget timers always show the longest wait.") {
                        SettingsMenu(title: "Sort by", selection: intents.setting(\.sortBy, from: state),
                                     options: RowSort.allCases.map { ($0, $0.title) })
                        .frame(width: GeneralSettingsView.menuWidth)
                    }
                    Divider().overlay(.white.opacity(0.07))
                    SettingsRow(title: "Group by", note: "Groups follow the sort: the group holding the first request comes first.") {
                        SettingsMenu(title: "Group by", selection: intents.setting(\.groupBy, from: state),
                                     options: RowGrouping.allCases.map { ($0, $0.title) })
                        .frame(width: GeneralSettingsView.menuWidth)
                    }
                }

                SettingsCard {
                    SettingsRow(title: "Time format", note: "The widget timer and each row's work time. Hover any time for the exact value.") {
                        // Each choice is its own example (1d 11h 12m either way), so the options show what they do.
                        Segmented(segments: [
                            .init(option: DurationStyle.exact, title: DurationFormat.string(Self.sample, .exact),
                                  accessibilityLabel: "Exact"),
                            .init(option: .rounded, title: DurationFormat.string(Self.sample, .rounded),
                                  accessibilityLabel: "Rounded"),
                        ], selection: intents.setting(\.durationStyle, from: state),
                        trackFill: .black.opacity(0.28), selectedFill: .white.opacity(0.18),
                        text: Tokens.Palette.settingsLabel, selectedText: .white, height: 28)
                        .monospacedDigit()
                        .frame(width: GeneralSettingsView.menuWidth)
                    }
                }

                SettingsCard {
                    rowDetail("Show PR number", note: "#6903 before the title. The hover card always shows it.", \.showPRNumber)
                    Divider().overlay(.white.opacity(0.07))
                    rowDetail("Show file count", note: "“12 files” before the line counts. The hover card always shows it.", \.showFileCount)
                    Divider().overlay(.white.opacity(0.07))
                    rowDetail("Show diff bar", note: "GitHub's five green and red squares after the line counts.", \.showDiffBar)
                    Divider().overlay(.white.opacity(0.07))
                    rowDetail("Show work time", note: "“9h 12m work” under the timer: waiting time inside your working hours. Hovering the timer breaks it down either way.", \.showWorkTime)
                    Divider().overlay(.white.opacity(0.07))
                    rowDetail("Tint urgent rows", note: "A faint amber or red fill behind rows past the escalation thresholds. The timer color shows urgency either way.", \.tintUrgentRows)
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func rowDetail(_ title: String, note: String, _ key: WritableKeyPath<NudgeSettings, Bool>) -> some View {
        SettingsRow(title: title, note: note) {
            Toggle(title, isOn: intents.setting(key, from: state))
                .labelsHidden().toggleStyle(SettingsSwitchStyle())
        }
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
