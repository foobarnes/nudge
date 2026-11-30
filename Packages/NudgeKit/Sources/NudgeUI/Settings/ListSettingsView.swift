import NudgeCore
import SwiftUI

/// How the request list (dropdown and expanded widget) is ordered and what each row shows.
struct ListSettingsView: View {
    let state: NudgeState
    let intents: NudgeIntents

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SettingsHeader(title: "List", subtitle: "How requests are ordered and what each row shows.")
                // Beside the settings when the window is wide enough for both; above them otherwise.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 20) {
                        cards.frame(minWidth: 380, idealWidth: 380, maxWidth: .infinity)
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

    private var cards: some View {
        VStack(alignment: .leading, spacing: 16) {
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
                SettingsRow(title: "Time format", note: "Hover any time for the exact value.") {
                    Segmented(segments: [
                        .init(option: DurationStyle.exact, title: "Exact"),
                        .init(option: .rounded, title: "Rounded"),
                    ], selection: intents.setting(\.durationStyle, from: state),
                    trackFill: .black.opacity(0.28), selectedFill: .white.opacity(0.18),
                    text: Tokens.Palette.settingsLabel, selectedText: .white, height: 28)
                    .frame(width: GeneralSettingsView.menuWidth)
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
                Divider().overlay(.white.opacity(0.07))
                rowDetail("Tint urgent rows", note: "A faint amber or red fill behind rows past the escalation thresholds. The timer color shows urgency either way.", \.tintUrgentRows)
            }
        }
    }

    private func rowDetail(_ title: String, note: String, _ key: WritableKeyPath<NudgeSettings, Bool>) -> some View {
        SettingsRow(title: title, note: note) {
            Toggle(title, isOn: intents.setting(key, from: state))
                .labelsHidden().toggleStyle(SettingsSwitchStyle())
        }
    }
}

/// The two places the time format applies, with sample times that change as the setting does: the collapsed widget
/// waiting 1d 11h 12m ("1d 11h" or "35h") and a row's 9h 12m of work time ("9h 12m" or "9h"). Hovering either shows
/// the exact value the real one reveals: the live clock the widget opens to, and the hover card's work time.
private struct DurationStylePreview: View {
    let style: DurationStyle
    private static let waiting: TimeInterval = 126_720   // 1d 11h 12m
    private static let work: TimeInterval = 33_120       // 9h 12m

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 28) {
            sample("Widget", exact: "Waiting \(DurationFormat.clock(Self.waiting))") {
                HStack(spacing: 8) {
                    TierDot(tier: .red, isTeam: false)
                    // The hidden exact text holds the wider width, so the box doesn't resize as the setting flips.
                    ZStack(alignment: .leading) {
                        timer(.exact).hidden()
                        timer(style)
                    }
                }
            }
            sample("Row", exact: "\(DurationFormat.compact(Self.work)) of work time") {
                ZStack(alignment: .leading) {
                    WorkChip(seconds: Self.work, tier: .red, plain: true).hidden()
                    WorkChip(seconds: Self.work, tier: .red, plain: true, style: style)
                }
            }
        }
        .contentTransition(.numericText())
        .motion(Motion.roll, value: style)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .fixedSize()
        .background(Tokens.Palette.settingsField, in: RoundedRectangle(cornerRadius: Tokens.Radius.settingsField, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(style == .rounded ? "Example: 35 hours, 9 hours work" : "Example: 1 day 11 hours, 9 hours 12 minutes work")
    }

    private func timer(_ style: DurationStyle) -> some View {
        Text(verbatim: DurationFormat.string(Self.waiting, style))
            .font(Tokens.Typo.pillTimer).monospacedDigit().tracking(-0.42)
            .foregroundStyle(Tokens.Tier.text(.red))
    }

    private func sample(_ caption: String, exact: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(caption).font(Tokens.Typo.caption).foregroundStyle(Tokens.Palette.settingsSecondary)
            content().frame(height: 28, alignment: .leading)
                .contentShape(Rectangle())
                .tooltip(exact)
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
