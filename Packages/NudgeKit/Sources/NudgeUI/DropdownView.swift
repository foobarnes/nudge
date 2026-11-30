import NudgeCore
import SwiftUI

/// The status-item panel: header (Sync, Settings, Quit), rows, snoozed group, display mode.
public struct DropdownView: View {
    private let state: NudgeState
    private let intents: NudgeIntents
    @State private var activeIndex: Int?
    @State private var snoozedOpen = false
    @State private var cards = HoverCardCoordinator()
    @FocusState private var focused: Bool

    public init(state: NudgeState, intents: NudgeIntents) {
        self.state = state
        self.intents = intents
    }

    private var displayMode: Binding<DisplayMode> {
        Binding(get: { state.settings.displayMode },
                set: { mode in intents.updateSettings { $0.displayMode = mode } })
    }

    public var body: some View {
        VStack(spacing: 2) {
            header
            if let offer = state.updates?.offer {
                UpdateBanner(offer: offer, compact: true, install: intents.installUpdate, skip: intents.skipUpdate)
                    .padding(.horizontal, 2).padding(.bottom, 6)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if state.rows.isEmpty { emptyState } else {
                RowList(state: state, intents: intents, live: true, activeID: activeRow?.id)
            }
            if !state.snoozedRows.isEmpty { snoozed }
            NoticeLine(notice: state.notice)
            displayModeSection
        }
        .padding(8)
        .frame(width: Tokens.Size.panelWidth)
        .frame(maxHeight: Tokens.Size.panelMaxHeight + 200)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(Tokens.Palette.text)
        .motion(Motion.crossfade, value: state.updates?.offer == nil)
        .glassEffect(.regular, in: .rect(cornerRadius: Tokens.Radius.dropdown, style: .continuous))
        .padding(16)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onKeyPress(.downArrow) { move(1) }
        .onKeyPress(.upArrow) { move(-1) }
        .onKeyPress(.return, phases: .down) { press in
            guard let row = activeRow else { return .ignored }
            if press.modifiers.contains(.command) { intents.startReview(row, nil) }
            else if press.modifiers.contains(.option) { cards.toggle(row.id) }
            else { intents.open(row) }
            return .handled
        }
        .onKeyPress(.space) {
            guard let row = activeRow else { return .ignored }
            cards.toggle(row.id)
            return .handled
        }
        .environment(\.hoverCards, cards)
        .onChange(of: state.orderedRows.map(\.id)) { _, ids in
            if let i = activeIndex, i >= ids.count { activeIndex = ids.isEmpty ? nil : ids.count - 1 }
        }
    }

    /// Arrow keys walk the list as shown, so they follow Sort by and Group by.
    private var activeRow: PRRow? {
        let rows = state.orderedRows
        return activeIndex.flatMap { rows.indices.contains($0) ? rows[$0] : nil }
    }

    private func move(_ delta: Int) -> KeyPress.Result {
        let count = state.rows.count
        guard count > 0 else { return .ignored }
        let next = (activeIndex ?? (delta > 0 ? -1 : count)) + delta
        activeIndex = min(max(next, 0), count - 1)
        return .handled
    }

    // MARK: Sections

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Tokens.Typo.heading)
                    .contentTransition(.numericText())
                    .motion(Motion.roll, value: state.rows.count)
                HStack(spacing: 5) {
                    SyncedDot(status: state.status)
                    SyncedLabel(status: state.status)
                }
                .font(Tokens.Typo.caption).foregroundStyle(Tokens.Palette.secondary)
            }
            Spacer()
            HeaderButtons(intents: intents, includesQuit: true)
        }
        .padding(.leading, 10).padding(.trailing, 4).padding(.top, 4).padding(.bottom, 6)
        .contentShape(Rectangle())
        .contextMenu { PillContextMenu(state: state, intents: intents, includesOpenDropdown: false) }
    }

    private var title: String {
        switch state.rows.count {
        case 0: state.status == .starting ? "Syncing…" : isAllClear ? "All clear" : "Nothing waiting on you"
        case 1: "1 waiting on you"
        case let n: "\(n) waiting on you"
        }
    }

    private var isAllClear: Bool {
        if case .ok = state.status { state.rows.isEmpty } else { false }
    }

    /// Fills the list's place so the panel has a body, not just a header and a footer: all clear, the first sync,
    /// or the sync problem.
    @ViewBuilder private var emptyState: some View {
        if isAllClear {
            EmptyMessage(symbol: "sparkles", message: "Nothing is waiting on your review.",
                         detail: "New requests show up here as soon as they land.")
                .transition(.opacity)
        } else if state.status == .starting {
            EmptyMessage(symbol: nil, message: "Looking for pull requests that need your review.", detail: nil)
        } else if let problem = state.status.problem {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Tokens.Palette.warning)
                VStack(alignment: .leading, spacing: 2) {
                    Text(problem.message).font(Tokens.Typo.settingsBody.weight(.semibold))
                    if let fix = problem.fix { Text(fix).font(Tokens.Typo.rowSubtitle).foregroundStyle(Tokens.Palette.secondary) }
                }
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Tokens.Palette.fill, in: RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous))
        }
    }

    private var snoozed: some View {
        VStack(spacing: 2) {
            Button { withAnimation(Motion.crossfade) { snoozedOpen.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(snoozedOpen ? 90 : 0))
                    Text("Snoozed (\(state.snoozedRows.count))")
                    Spacer()
                    if !snoozedOpen, let back = state.snoozedRows.compactMap(\.snoozedUntil).min() {
                        Text("back at \(Format.weekdayTimeIfNotToday(back))")
                    }
                }
                .font(Tokens.Typo.rowSubtitle.weight(.semibold))
                .foregroundStyle(Tokens.Palette.secondary)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            if snoozedOpen {
                ForEach(state.snoozedRows) { row in
                    SnoozedRowView(row: row, state: state, intents: intents)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var displayModeSection: some View {
        VStack(spacing: 0) {
            MenuDivider()
            // A preference, not the panel's content: secondary text and a compact control so it doesn't outweigh
            // the list (or the empty state) above it.
            HStack(spacing: 8) {
                MenuIcon(symbol: "timer")
                Text("Show timers").font(Tokens.Typo.menuItem).foregroundStyle(Tokens.Palette.secondary)
                Spacer(minLength: 12)
                Segmented(segments: [
                    .init(option: DisplayMode.menuBarOnly, title: "Menu bar"),
                    .init(option: .widgetAlways, title: "Widget"),
                    .init(option: .auto, title: "Auto"),
                ], selection: displayMode, text: Tokens.Palette.secondary, height: 20)
                .frame(width: 236)
                .accessibilityLabel("Show timers")
                .accessibilityHint(state.settings.displayMode.hint)
            }
            .padding(.leading, 11).padding(.trailing, 6).padding(.vertical, 5)
            .help(state.settings.displayMode.hint)
        }
    }

}

private struct SnoozedRowView: View {
    let row: PRRow
    let state: NudgeState
    let intents: NudgeIntents
    @Environment(\.hoverCards) private var cards
    @State private var hovered = false
    @State private var textHovered = false
    @State private var actionsHovered = false
    @State private var showSnooze = false

    var body: some View {
        Button { cards.rowClicked(); intents.open(row) } label: {
            HStack(spacing: Tokens.Space.rowGap) {
                TierDot(tier: row.tier, isTeam: row.pr.via.isTeam, dimmed: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.pr.title).font(Tokens.Typo.rowTitle).foregroundStyle(Tokens.Palette.secondary).lineLimit(1)
                    Text(row.snoozedUntil.map { "back at \(Format.weekdayTimeIfNotToday($0))" } ?? row.subtitle)
                        .font(Tokens.Typo.rowSubtitle).foregroundStyle(Tokens.Palette.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onHover { textHovered = $0 }
                IconButton(symbol: "sun.max", label: "Unsnooze") { cards.rowClicked(); intents.unsnooze(row) }
                    .onHover { actionsHovered = $0 }
                    .popover(isPresented: $showSnooze, arrowEdge: .bottom) {
                        SnoozeMenu(row: row, state: state, intents: intents) { showSnooze = false }
                    }
            }
            .padding(.horizontal, Tokens.Space.rowH).padding(.vertical, Tokens.Space.rowV)
        }
        .buttonStyle(RowButtonStyle(highlighted: hovered || showSnooze))
        .focusable(false)
        .onHover { hovered = $0 }
        .hoverCard(row: row, intents: intents, arrowEdge: .bottom,
                   textHovered: textHovered, rowHovered: hovered, actionsHovered: actionsHovered)
        .contextMenu {
            RowContextMenu(row: row, state: state, intents: intents, isSnoozed: true,
                           customSnooze: { showSnooze = true }, showDetails: { cards.toggle(row.id) })
        }
        .onChange(of: showSnooze) { _, open in cards.popoverOpen = open }
        .motion(Motion.crossfade, value: hovered)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityHint("Opens the pull request")
    }
}

/// The centered message in place of an empty list. With no symbol it shows a spinner (the first sync).
private struct EmptyMessage: View {
    let symbol: String?
    let message: String
    let detail: String?

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().fill(Tokens.Palette.accentGlyph.opacity(0.14))
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(Tokens.Palette.accentGlyph)
                        .symbolEffect(.bounce, options: .nonRepeating, value: symbol)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: 44, height: 44)
            .accessibilityHidden(true)
            VStack(spacing: 3) {
                Text(message).font(Tokens.Typo.menuItem.weight(.semibold))
                if let detail {
                    Text(detail).font(Tokens.Typo.rowSubtitle).foregroundStyle(Tokens.Palette.secondary)
                }
            }
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 14).padding(.bottom, 18)
        .accessibilityElement(children: .combine)
    }
}

/// Fixed-width glyph column so menu titles line up whatever the symbol's shape.
private struct MenuIcon: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Tokens.Palette.secondary)
            .frame(width: 18)
            .accessibilityHidden(true)
    }
}

private struct MenuDivider: View {
    var body: some View {
        Rectangle().fill(Tokens.Palette.hairline).frame(height: 1)
            .padding(.horizontal, 10).padding(.vertical, 4)
    }
}

extension DisplayMode {
    var title: String {
        switch self {
        case .menuBarOnly: "Menu bar"
        case .widgetAlways: "Widget"
        case .auto: "Auto"
        }
    }

    var hint: String {
        switch self {
        case .menuBarOnly: "Timers live in the menu bar only."
        case .widgetAlways: "The floating pill stays on screen, even when nothing is waiting."
        case .auto: "Auto shows the floating pill while anything is waiting."
        }
    }
}
