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
    var onRowVisibility: ((String, Bool) -> Void)? = nil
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
                                    .onScrollVisibilityChange { visible in onRowVisibility?(entry.id, visible) }
                                    .onDisappear { onRowVisibility?(entry.id, false) }
                                    .opacity(reveal?.shown == false ? 0 : 1)
                                    .offset(y: rowOffset)
                                    .animation(reveal.map { $0.animation(index, $0.shown) }, value: reveal?.shown)
                                    .transition(reduceMotion ? .opacity : .asymmetric(
                                        insertion: .move(edge: .leading).combined(with: .opacity),
                                        removal: .move(edge: .trailing).combined(with: .opacity)))
                            }
                        }
                    }
                }
                if sections.isEmpty, state.settings.trackAuthored { emptyNote }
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
    private var emptyNote: some View {
        let message = ListEmptyMessage.authored(in: state)
        return VStack(spacing: 3) {
            Text(message?.title ?? "Nothing is waiting on your review.")
            if let detail = message?.detail { Text(detail) }
        }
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
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(kind.title), \(count)")
        .accessibilityValue(collapsed ? "Collapsed" : "Expanded")
        .accessibilityAddTraits(.isHeader)
    }
}

enum ListEmptyMessage: Equatable {
    case loadingAuthored, incompleteAuthored, waitingHidden, authoredHidden, noOpenAuthored
    case syncProblem(SyncProblem)

    @MainActor static func authored(in state: NudgeState) -> Self? {
        guard state.effectiveListFilter != .review else { return nil }
        if let problem = state.status.problem { return .syncProblem(problem) }
        if state.status == .starting || state.authoredIsLoading { return .loadingAuthored }
        if !state.authoredIsComplete { return .incompleteAuthored }
        if !state.settings.showWaitingOnOthers, state.authoredWaiting.contains(where: { $0.pr.stage != .merged }) {
            return .waitingHidden
        }
        if state.hasHiddenAuthoredRows { return .authoredHidden }
        return state.effectiveListFilter == .mine ? .noOpenAuthored : nil
    }

    var title: String {
        switch self {
        case let .syncProblem(problem): problem.message
        case .loadingAuthored: "Looking for your pull requests."
        case .incompleteAuthored: "Your pull requests could not be fully loaded."
        case .waitingHidden: "Your pull requests are waiting on others."
        case .authoredHidden: "Your pull requests are hidden by your settings."
        case .noOpenAuthored: "You have no open pull requests."
        }
    }

    var symbol: String? {
        switch self {
        case .loadingAuthored: nil
        case .incompleteAuthored, .syncProblem: "exclamationmark.triangle"
        case .waitingHidden, .authoredHidden: "eye.slash"
        case .noOpenAuthored: "sparkles"
        }
    }

    var detail: String? {
        switch self {
        case let .syncProblem(problem): problem.fix
        case .waitingHidden: "Turn on Show Waiting on others in List settings to see them."
        case .noOpenAuthored: "PRs you open show up here with their stage."
        default: nil
        }
    }
}

extension ListSection.Kind {
    var title: String {
        switch self {
        case .main: ""
        case .needsYou: "Needs you"
        case .snoozed: "Your snoozed PRs"
        case .waitingOnOthers: "Waiting on others"
        }
    }
}
