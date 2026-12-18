import AppKit
import NudgeCore
import SwiftUI

/// Details card for a PR row. Independent of how it is presented (popover today, in-panel overlay if the shell needs it).
struct PRHoverCard: View {
    let row: PRRow
    let intents: NudgeIntents
    var now: Date = .now
    @State private var copiedLink = false
    @State private var copiedBranch = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(row.pr.title)
                .font(Tokens.Typo.rowTitle)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            VStack(alignment: .leading, spacing: 6) {
                repoLine
                branchLine
                if let diff = row.pr.diff {
                    HStack(spacing: 8) {
                        Label("\(diff.filesLabel) changed", systemImage: "doc").labelStyle(MiniLabelStyle())
                        DiffStatView(diff: diff)
                    }
                }
            }
            .font(Tokens.Typo.rowSubtitle)
            .foregroundStyle(Tokens.Palette.secondary)

            Text(requestLine).font(Tokens.Typo.rowSubtitle).foregroundStyle(Tokens.Palette.secondary)

            timeLine

            if !chips.isEmpty {
                HStack(spacing: 6) {
                    ForEach(chips, id: \.text) { chip in
                        Chip(symbol: chip.symbol, text: chip.text, fill: chip.fill, color: chip.color)
                    }
                }
            }

            HStack(spacing: Tokens.Space.actionsGap) {
                Button { intents.open(row) } label: { Label("Open on GitHub", systemImage: "arrow.up.right") }
                    .buttonStyle(MiniButtonStyle(role: .primary))
                Button { copy(row.pr.url.absoluteString, flag: $copiedLink) } label: {
                    Label(copiedLink ? "Copied" : "Copy link", systemImage: copiedLink ? "checkmark" : "link")
                        .contentTransition(.opacity)
                }
                .buttonStyle(MiniButtonStyle())
                .animation(Motion.crossfade, value: copiedLink)
            }
            .labelStyle(MiniLabelStyle())
            .padding(.top, 2)
        }
        .padding(14)
        .frame(width: 360, alignment: .leading)   // fixed: a width range measures the branch unwrapped and clips its height
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(Tokens.Palette.text)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Details for \(row.pr.title)")
    }

    private var repoLine: some View {
        HStack(spacing: 6) {
            Avatar(login: row.pr.owner, size: 16)
            Text(verbatim: "\(row.pr.repo) #\(row.pr.number)").fontWeight(.semibold)
            Text("·")
            Text("by \(row.pr.author)")
        }
        .fixedSize()
    }

    private var branchLine: some View {
        HoverCardBranch(branch: row.pr.headRef, copied: copiedBranch) { copy(row.pr.headRef, flag: $copiedBranch) }
    }

    private var requestLine: String {
        switch row.pr.via {
        case .direct:
            var line = row.pr.requestedBy.map { "\($0) requested your review" } ?? "Review requested"
            if let at = row.pr.requestedAt { line += " · \(Format.weekdayTimeIfNotToday(at, now: now))" }
            return line
        case let .team(org, slug):
            var line = "Requested from \(org)/\(slug)"
            let others = row.pr.otherTeams.map(\.label)
            if !others.isEmpty { line += " · also \(others.joined(separator: ", "))" }
            if let at = row.pr.requestedAt { line += " · \(Format.weekdayTimeIfNotToday(at, now: now))" }
            return line
        }
    }

    @ViewBuilder private var timeLine: some View {
        if let since = row.pr.waitingSince {
            let waiting = Text(verbatim: "Waiting \(DurationFormat.compact(now.timeIntervalSince(since)))").bold()
            let work = Text(verbatim: " · \(DurationFormat.compact(row.workSeconds ?? 0)) of work time")
                .foregroundStyle(Tokens.Palette.secondary)
            Text("\(waiting)\(work)")
                .font(Tokens.Typo.settingsBody)
                .monospacedDigit()
        } else {
            Text("Request time unknown").font(Tokens.Typo.settingsBody).foregroundStyle(Tokens.Palette.secondary)
        }
    }

    private struct ChipSpec { let symbol: String; let text: String; let fill: Color; let color: Color }

    private var chips: [ChipSpec] {
        var chips: [ChipSpec] = []
        if let until = row.snoozedUntil {
            chips.append(ChipSpec(symbol: "moon.fill", text: "Snoozed until \(Format.weekdayTimeIfNotToday(until, now: now))",
                                  fill: Tokens.Palette.fill, color: Tokens.Palette.secondary))
        }
        if row.level == .silent {
            chips.append(ChipSpec(symbol: "bell.slash.fill", text: "Silent", fill: Tokens.Palette.fill, color: Tokens.Palette.secondary))
        }
        if row.tier != .fresh {
            chips.append(ChipSpec(symbol: "circle.fill", text: row.tier.title,
                                  fill: Tokens.Tier.chipFill(row.tier), color: Tokens.Tier.text(row.tier)))
        }
        return chips
    }

    /// Spoken summary for VoiceOver custom content.
    var summary: String {
        var parts = [requestLine]
        if let since = row.pr.waitingSince {
            parts.append("waiting \(Format.spoken(now.timeIntervalSince(since))), \(Format.spoken(row.workSeconds ?? 0)) of work time")
        } else {
            parts.append("request time unknown")
        }
        parts.append(contentsOf: chips.map(\.text))
        return parts.joined(separator: ". ")
    }

    private func copy(_ text: String, flag: Binding<Bool>) { HoverCardCopy.copy(text, flag: flag) }
}

/// Details card for one of your PRs: the review card's top (title, repo, branch, diff), then who has reviewed it
/// and how, the checks, whether it can merge, and when its stage began. Everything here is other people's text
/// (titles, logins, check names), drawn as plain text.
struct AuthoredHoverCard: View {
    let row: AuthoredRow
    let open: () -> Void
    var now: Date = .now
    @State private var copiedLink = false
    @State private var copiedBranch = false

    private var pr: AuthoredPR { row.pr }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .vertical) {
                details
                ScrollView { details }
                    .frame(height: 340)
                    .accessibilityLabel("Pull request details")
            }
            .frame(maxHeight: 340)

            HStack(spacing: Tokens.Space.actionsGap) {
                Button(action: open) { Label("Open on GitHub", systemImage: "arrow.up.right") }
                    .buttonStyle(MiniButtonStyle(role: .primary))
                Button { HoverCardCopy.copy(pr.url.absoluteString, flag: $copiedLink) } label: {
                    Label(copiedLink ? "Copied" : "Copy link", systemImage: copiedLink ? "checkmark" : "link")
                        .contentTransition(.opacity)
                }
                .buttonStyle(MiniButtonStyle())
                .animation(Motion.crossfade, value: copiedLink)
            }
            .labelStyle(MiniLabelStyle())
            .padding(.top, 2)
        }
        .padding(14)
        .frame(width: 360, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(Tokens.Palette.text)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Details for \(pr.title)")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: pr.title)
                .font(Tokens.Typo.rowTitle)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Avatar(login: pr.owner, size: 16)
                    Text(verbatim: "\(pr.repo) #\(pr.number)").fontWeight(.semibold)
                    Text(verbatim: "·")
                    Text("by you")
                }
                .fixedSize()
                HoverCardBranch(branch: pr.headRef, copied: copiedBranch) {
                    HoverCardCopy.copy(pr.headRef, flag: $copiedBranch)
                }
                if let diff = pr.diff {
                    HStack(spacing: 8) {
                        Label("\(diff.filesLabel) changed", systemImage: "doc").labelStyle(MiniLabelStyle())
                        DiffStatView(diff: diff)
                    }
                }
            }
            .font(Tokens.Typo.rowSubtitle)
            .foregroundStyle(Tokens.Palette.secondary)

            status

            timeLine
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Reviewers with their verdicts, then the checks and merge lines, in one filled box.
    private var status: some View {
        VStack(alignment: .leading, spacing: 7) {
            reviewerRows
            line(pr.track.checks.symbol, pr.track.checks.color, pr.checksLine)
            line(Glyph.merge, pr.track.merge.color, pr.mergeLine)
        }
        .font(Tokens.Typo.rowSubtitle)
        .foregroundStyle(Tokens.Palette.secondary)
        .padding(.horizontal, 10).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tokens.Palette.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var reviewerRows: some View {
        ForEach(pr.reviewers, id: \.login) { reviewer in
            HStack(spacing: 8) {
                if reviewer.isTeam {
                    Image(systemName: "person.2.fill").font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Tokens.Palette.secondary).frame(width: 16, height: 16)
                } else {
                    Avatar(login: reviewer.login, size: 16)
                }
                Text(verbatim: reviewer.login).fontWeight(.semibold).foregroundStyle(Tokens.Palette.text)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                VerdictChip(verdict: reviewer.verdict)
            }
        }
    }

    private func line(_ symbol: String, _ color: Color, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Glyph(name: symbol, size: 12).font(.system(size: 10, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 16)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            Text(verbatim: text).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var timeLine: some View {
        let opened = Text(verbatim: "opened \(Format.ago(pr.createdAt, now: now))").foregroundStyle(Tokens.Palette.secondary)
        let line: Text = if let stage = pr.stageLine(now: now) {
            Text("\(Text(verbatim: stage).bold())\(Text(verbatim: " · ").foregroundStyle(Tokens.Palette.secondary))\(opened)")
        } else {
            opened
        }
        return line.font(Tokens.Typo.settingsBody).monospacedDigit()
    }

    /// Spoken summary for VoiceOver custom content.
    var summary: String {
        var parts = ["\(pr.repo) \(pr.number), by you"]
        parts += pr.reviewers.map { "\($0.login): \($0.verdict.title)" }
        parts += [pr.checksLine, pr.mergeLine]
        if let stage = pr.stageLine(now: now) { parts.append(stage) }
        parts.append("opened \(Format.spoken(now.timeIntervalSince(pr.createdAt))) ago")
        return parts.joined(separator: ". ")
    }
}

/// The branch in a hover card: wraps up to three lines (the card never clips it), with a copy button beside it.
struct HoverCardBranch: View {
    let branch: String
    let copied: Bool
    let copy: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            Text(branch)
                .font(Tokens.Typo.codeSmall)
                .lineLimit(3)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(Tokens.Palette.fill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .fixedSize(horizontal: false, vertical: true)
            CopyIconButton(copied: copied, label: "Copy branch name", action: copy)
        }
    }
}

@MainActor enum HoverCardCopy {
    /// Copies `text` and raises `flag` for 1.5s so the button can show a check.
    static func copy(_ text: String, flag: Binding<Bool>) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        flag.wrappedValue = true
        Task {
            try? await Task.sleep(for: .milliseconds(1500))
            flag.wrappedValue = false
        }
    }
}

/// 20pt copy glyph that turns into a green check while `copied` is set. Arrow cursor, like every button.
struct CopyIconButton: View {
    let copied: Bool
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .foregroundStyle(copied ? Tokens.Palette.check : Tokens.Palette.secondary)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(CopyIconButtonStyle())
        .focusable(false)
        .tooltip(copied ? "Copied" : label)
        .animation(Motion.crossfade, value: copied)
        .accessibilityLabel(copied ? "Copied" : label)
    }
}

private struct CopyIconButtonStyle: ButtonStyle {
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        configuration.label
            .font(.system(size: 10, weight: .bold))
            .frame(width: 20, height: 20)
            .background(Tokens.Palette.text.opacity(configuration.isPressed ? 0.18 : hovered ? 0.11 : 0), in: shape)
            .contentShape(shape)
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.12), value: hovered)
    }
}

// MARK: - Presentation

/// Which row's card is open, plus the conditions that keep cards closed (scrolling, an open menu or popover).
@MainActor @Observable
final class HoverCardCoordinator {
    var openID: String?
    var scrolling = false
    var menuOpen = false
    var popoverOpen = false
    /// Bumped by any row click. Presenters drop their pending open so a card never pops right after a click.
    private(set) var clicks = 0
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    nonisolated init() {}

    var suppressed: Bool { scrolling || menuOpen || popoverOpen }

    func toggle(_ id: String) {
        openID = openID == id ? nil : id
    }

    func close(_ id: String) {
        if openID == id { openID = nil }
    }

    /// A row was clicked (open, start, snooze, hide): the card is done.
    func rowClicked() {
        openID = nil
        clicks += 1
    }

    /// Tracks NSMenu sessions (Start ⌄ and the system menus) so cards never open under a menu.
    func activate() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { self.menuOpen = true; self.openID = nil }
            },
            center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { self.menuOpen = false }
            },
        ]
    }
}

extension EnvironmentValues {
    @Entry var hoverCards = HoverCardCoordinator()
}

/// Hover intent: ~450ms over the title or subtitle opens, ~900ms anywhere else on the row (never over the action
/// buttons). Leaving both row and card closes after a 300ms grace (Radix HoverCard's default), long enough to cross
/// the arrow gap. Another row takes over an open card only once that grace has run out, so crossing a neighbor on the
/// way to the card doesn't steal it.
enum HoverCardTiming {
    static let textDelay: Duration = .milliseconds(450)
    static let rowDelay: Duration = .milliseconds(900)
    static let closeGrace: Duration = .milliseconds(300)
}

struct HoverCardPresenter<Card: View>: ViewModifier {
    /// The row's id in `HoverCardCoordinator.openID`.
    let id: String
    /// The card's content, read to VoiceOver as custom content.
    let summary: String
    let card: () -> Card
    let arrowEdge: Edge
    let textHovered: Bool
    let rowHovered: Bool
    let actionsHovered: Bool
    @Environment(\.hoverCards) private var cards
    @State private var cardHovered = false
    @State private var openTask: Task<Void, Never>?
    @State private var deadline: ContinuousClock.Instant?
    @State private var closeTask: Task<Void, Never>?

    private var isPresented: Binding<Bool> {
        Binding(get: { cards.openID == id }, set: { if !$0 { cards.close(id) } })
    }

    func body(content: Content) -> some View {
        content
            .anchoredPopover(isPresented: isPresented, arrowEdge: arrowEdge) {
                card()
                    .onHover { inside in
                        cardHovered = inside
                        inside ? cancelClose() : scheduleClose()
                    }
            }
            .onChange(of: rowHovered) { _, inside in
                if inside { arm(after: HoverCardTiming.rowDelay) } else { disarm(); if !cardHovered { scheduleClose() } }
            }
            .onChange(of: textHovered) { _, inside in
                if inside { arm(after: HoverCardTiming.textDelay) }
            }
            .onChange(of: actionsHovered) { _, inside in
                if inside { disarm() } else if rowHovered { arm(after: HoverCardTiming.rowDelay) }
            }
            .onChange(of: cards.clicks) { _, _ in disarm() }
            .onChange(of: cards.suppressed) { _, suppressed in
                if suppressed { disarm(); cards.close(id) } else if rowHovered { arm(after: HoverCardTiming.rowDelay) }
            }
            .onDisappear { disarm(); closeTask?.cancel(); cards.close(id) }
            .accessibilityCustomContent(Text("Details"), Text(verbatim: summary))
            .accessibilityAction(named: "Show details") { cards.toggle(id) }
    }

    /// Opens after `delay`, unless an earlier deadline is already pending. With another row's card open, waits out
    /// that card's close grace instead: if the pointer was only passing through on its way there, leaving this row
    /// disarms it first.
    private func arm(after delay: Duration) {
        guard !cards.suppressed, !actionsHovered else { return }
        closeTask?.cancel()
        let switching = cards.openID.map { $0 != id } ?? false
        let target = ContinuousClock.now + (switching ? HoverCardTiming.closeGrace : delay)
        if let deadline, deadline <= target { return }
        openTask?.cancel()
        deadline = target
        openTask = Task {
            try? await Task.sleep(until: target, clock: .continuous)
            guard !Task.isCancelled else { return }
            deadline = nil
            if !cards.suppressed { cards.openID = id }
        }
    }

    private func disarm() {
        openTask?.cancel()
        openTask = nil
        deadline = nil
    }

    private func scheduleClose() {
        closeTask?.cancel()
        closeTask = Task {
            try? await Task.sleep(for: HoverCardTiming.closeGrace)
            guard !Task.isCancelled, !cardHovered, !rowHovered else { return }
            cards.close(id)
        }
    }

    private func cancelClose() { closeTask?.cancel() }
}

extension View {
    func hoverCard(row: PRRow, intents: NudgeIntents, arrowEdge: Edge,
                   textHovered: Bool, rowHovered: Bool, actionsHovered: Bool = false) -> some View {
        modifier(HoverCardPresenter(id: row.id, summary: PRHoverCard(row: row, intents: intents).summary,
                                    card: { PRHoverCard(row: row, intents: intents) }, arrowEdge: arrowEdge,
                                    textHovered: textHovered, rowHovered: rowHovered, actionsHovered: actionsHovered))
    }

    /// The card for one of your PRs. `id` is the row's `ListEntry` id; `open` opens the PR on GitHub.
    func hoverCard(authored row: AuthoredRow, id: String, open: @escaping () -> Void, arrowEdge: Edge,
                   textHovered: Bool, rowHovered: Bool, actionsHovered: Bool = false) -> some View {
        modifier(HoverCardPresenter(id: id, summary: AuthoredHoverCard(row: row, open: open).summary,
                                    card: { AuthoredHoverCard(row: row, open: open) }, arrowEdge: arrowEdge,
                                    textHovered: textHovered, rowHovered: rowHovered, actionsHovered: actionsHovered))
    }

    /// An `NSPopover` with `.applicationDefined` behavior anchored to this view: a click outside it is never swallowed
    /// (it reaches the row underneath), so the caller closes it by hover intent through `isPresented`.
    /// SwiftUI's `.popover` is transient and eats the dismissing click, which is why a row click under an open
    /// card used to do nothing.
    func anchoredPopover<Content: View>(isPresented: Binding<Bool>, arrowEdge: Edge,
                                        @ViewBuilder content: @escaping () -> Content) -> some View {
        background { AnchoredPopover(isPresented: isPresented, arrowEdge: arrowEdge, content: content) }
    }
}

private struct AnchoredPopover<Content: View>: NSViewRepresentable {
    @Binding var isPresented: Bool
    let arrowEdge: Edge
    let content: () -> Content

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView { NSView(frame: .zero) }

    func updateNSView(_ view: NSView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onClose = { isPresented = false }
        coordinator.wantsShown = isPresented
        if isPresented {
            let popover = coordinator.popover(for: content())
            DispatchQueue.main.async {
                // Sized here rather than when the content is set: that happens inside a SwiftUI update, where the
                // hosting view still measures the previous card. A card that grew while closed (a tier chip
                // appeared) reopened at its old height, clipped top and bottom.
                coordinator.fit()
                guard coordinator.wantsShown, !popover.isShown, let window = view.window,
                      let root = window.contentView else { return }
                // Anchored to the window's content view with the anchor's converted frame, so the popover never
                // tracks SwiftUI's re-layout of the hosted anchor view.
                let rect = root.convert(view.convert(view.bounds, to: nil), from: nil)
                popover.show(relativeTo: rect, of: root, preferredEdge: edge(in: root))
            }
        } else if let popover = coordinator.popoverIfLoaded, popover.isShown {
            popover.close()
        }
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.wantsShown = false
        coordinator.popoverIfLoaded?.close()
    }

    /// SwiftUI's `arrowEdge` names the anchor edge the arrow touches. `preferredEdge` names an edge in `root`'s
    /// coordinates, where `minY` is the top in a flipped view: the dropdown's hosting view, not the pill's root.
    private func edge(in root: NSView) -> NSRectEdge {
        switch arrowEdge {
        case .top: root.isFlipped ? .minY : .maxY
        case .bottom: root.isFlipped ? .maxY : .minY
        case .leading: .minX
        case .trailing: .maxX
        }
    }

    @MainActor final class Coordinator: NSObject, NSPopoverDelegate {
        var wantsShown = false
        var onClose: () -> Void = {}
        private(set) var host: PopoverContentController<Content>?
        private(set) var popoverIfLoaded: NSPopover?

        func popover(for content: Content) -> NSPopover {
            if let popover = popoverIfLoaded, let host {
                host.rootView = content
                return popover
            }
            let host = PopoverContentController(rootView: content)
            let popover = NSPopover()
            popover.behavior = .applicationDefined
            popover.animates = true
            popover.contentViewController = host
            popover.delegate = self
            self.host = host
            popoverIfLoaded = popover
            return popover
        }

        /// The popover must know the content's size before it shows: it positions itself for `contentSize` (320×320
        /// by default) and a later shrink keeps the bottom edge, leaving the popover well below its anchor.
        func fit() {
            guard let host, let popover = popoverIfLoaded, let size = host.measure(),
                  popover.contentSize != size else { return }
            popover.contentSize = size
        }

        nonisolated func popoverDidClose(_ notification: Notification) {
            MainActor.assumeIsolated { if wantsShown { onClose() } }
        }
    }
}

/// Hosts the popover's SwiftUI content in a view that takes the first click. Nudge is never the active app, so
/// without this the first click on a card button only "activates" the popover window and is lost.
private final class PopoverContentController<Content: View>: NSViewController {
    private let hosting: FirstMouseHostingView<Content>

    init(rootView: Content) {
        hosting = FirstMouseHostingView(rootView: rootView)
        hosting.sizingOptions = [.intrinsicContentSize]
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func loadView() { view = hosting }

    var rootView: Content {
        get { hosting.rootView }
        set { hosting.rootView = newValue }
    }

    /// The content's size, or nil before it has one. Only correct outside a SwiftUI update (see `updateNSView`).
    /// Intrinsic, not `fittingSize`: once shown, `fittingSize` reports the popover's current height.
    func measure() -> NSSize? {
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.intrinsicContentSize
        return size.width > 0 && size.height > 0 ? size : nil
    }
}

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// A click makes the popover window active, and an active popover draws its content with vibrant blending,
    /// which washes the secondary text out. The card's own colors are tuned for glass already.
    override var allowsVibrancy: Bool { false }
}

extension ScreenEdge {
    /// Popover arrow edge that opens the card away from the snapped screen edge.
    var cardArrowEdge: Edge {
        switch self {
        case .top: .bottom
        case .bottom: .top
        case .left: .trailing
        case .right: .leading
        }
    }
}
