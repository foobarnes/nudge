import NudgeCore
import SwiftUI

/// The scrolling list of rows with slide-in/out transitions, shared by the pill, the dropdown and the Settings
/// preview. With your PRs tracked it draws the filter's sections (`NudgeState.listSections`): review requests and
/// your-move PRs, then Waiting on others; or Needs you and Waiting on others under Your PRs. Otherwise it is the
/// review list alone.
struct RowList: View {
    /// Pill-only: rows fade and slide 6pt from the anchor side, staggered, as the card opens.
    struct Reveal {
        var shown: Bool
        var fromBottom: Bool
        var animation: (Int, Bool) -> Animation
    }

    let state: NudgeState
    let intents: NudgeIntents
    var live: Bool
    var cardEdge: Edge = .bottom
    var activeID: String? = nil
    var reveal: Reveal? = nil
    /// Sections folded shut by their header. The dropdown owns this so its arrow keys skip folded rows.
    var collapsed: Binding<Set<ListSection.Kind>>? = nil
    @State private var ownCollapsed: Set<ListSection.Kind> = []
    @Environment(\.hoverCards) private var cards
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var folded: Binding<Set<ListSection.Kind>> { collapsed ?? $ownCollapsed }

    var body: some View {
        let sections = state.listSections
        let filter = state.effectiveListFilter
        let ids = sections.flatMap(\.entries).map(\.id)
        let order = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
        ScrollView {
            VStack(spacing: 2) {
                ForEach(sections) { section in
                    if section.kind != .main {
                        ListSectionHeader(kind: section.kind, count: section.count,
                                          collapsed: folded.wrappedValue.contains(section.kind)) {
                            withAnimation(Motion.pick(Motion.crossfade, reduced: reduceMotion)) {
                                folded.wrappedValue.formSymmetricDifference([section.kind])
                            }
                        }
                        .opacity(reveal?.shown == false ? 0 : 1)
                        .transition(.opacity)
                    }
                    if !folded.wrappedValue.contains(section.kind) {
                        ForEach(section.groups) { group in
                            if group.key != .all {
                                RowGroupHeader(key: group.key, count: group.entries.count)
                                    .opacity(reveal?.shown == false ? 0 : 1)
                                    .transition(.opacity)
                            }
                            ForEach(group.entries) { entry in
                                let index = order[entry.id] ?? 0
                                row(entry, showsAvatar: filter == .all)
                                    .id(entry.id)
                                    .opacity(reveal?.shown == false ? 0 : 1)
                                    .offset(y: rowOffset)
                                    .animation(reveal.map { $0.animation(index, $0.shown) }, value: reveal?.shown)
                                    .transition(.asymmetric(
                                        insertion: .move(edge: .leading).combined(with: .opacity),
                                        removal: .move(edge: .trailing).combined(with: .opacity)))
                            }
                        }
                    }
                }
                if sections.isEmpty, state.settings.trackAuthored { emptyNote(filter) }
            }
            .motion(Motion.rowSlide, value: ids)
            // Switching the filter swaps the whole list in one crossfade instead of sliding every row.
            .id(filter)
            .transition(.opacity)
        }
        .motion(Motion.crossfade, value: filter)
        .scrollIndicators(.automatic)
        .scrollBounceBehavior(.basedOnSize)
        .onScrollPhaseChange { _, phase in cards.scrolling = phase != .idle }
        .onAppear { cards.activate() }
    }

    @ViewBuilder private func row(_ entry: ListEntry, showsAvatar: Bool) -> some View {
        switch entry {
        case let .review(row):
            PRRowView(row: row, state: state, intents: intents, live: live, isActive: entry.id == activeID, cardEdge: cardEdge)
        case let .authored(row):
            AuthoredRowView(row: row, state: state, intents: intents, showsAvatar: showsAvatar,
                            isActive: entry.id == activeID, cardEdge: cardEdge)
        }
    }

    /// The widget card's stand-in for an empty filter; the dropdown shows its own, larger message.
    private func emptyNote(_ filter: ListFilterMode) -> some View {
        Text(filter == .mine ? "You have no open pull requests." : "Nothing is waiting on your review.")
            .font(Tokens.Typo.rowSubtitle)
            .foregroundStyle(Tokens.Palette.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
    }

    private var rowOffset: CGFloat {
        guard let reveal, !reveal.shown, !reduceMotion else { return 0 }
        return reveal.fromBottom ? 6 : -6
    }
}

/// "Needs you" / "Waiting on others" above a run of your PRs: `RowGroupHeader`'s look, and a button that folds the
/// section like the dropdown's Snoozed group.
struct ListSectionHeader: View {
    let kind: ListSection.Kind
    let count: Int
    let collapsed: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 7) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(collapsed ? -90 : 0))
                    .frame(width: 12)
                Text(kind.title).font(Tokens.Typo.rowSubtitle.weight(.bold))
                Spacer(minLength: 8)
                Text(verbatim: "\(count)")
                    .font(Tokens.Typo.caption)
                    .monospacedDigit()
                    .foregroundStyle(Tokens.Palette.tertiary)
                    .contentTransition(.numericText())
                    .motion(Motion.roll, value: count)
            }
            .foregroundStyle(Tokens.Palette.secondary)
            .padding(.horizontal, Tokens.Space.rowH)
            .padding(.top, 8).padding(.bottom, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(kind.title), \(count)")
        .accessibilityValue(collapsed ? "Collapsed" : "Expanded")
        .accessibilityAddTraits(.isHeader)
    }
}

extension ListSection.Kind {
    var title: String {
        switch self {
        case .main: ""
        case .needsYou: "Needs you"
        case .waitingOnOthers: "Waiting on others"
        }
    }
}
