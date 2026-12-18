import AppKit
import NudgeCore
@testable import NudgeUI
import SwiftUI
import Testing

/// Writes every review-only surface to PNG, for a before/after comparison across two checkouts:
///
///     NUDGE_RENDER_DIR=/tmp/before swift test --filter TrackOffRenders   # on the older commit
///     NUDGE_RENDER_DIR=/tmp/after  swift test --filter TrackOffRenders   # on the newer one
///     diff -rq /tmp/before /tmp/after
///
/// Track your PRs stays off throughout, so the two folders must hold the same bytes. It uses only views and samples
/// that predate Your PRs, so this one file can be dropped into an older checkout unchanged. Skipped unless
/// `NUDGE_RENDER_DIR` is set.
///
/// Repeatable by construction: letter avatars (no network), a state built just before each draw so every timer
/// reads the same second, a pinned clock for the hover cards (which print times of day), one fixed frame per
/// surface, and the pill drawn only after its opening spring has settled. The snoozed scenes print a wall-clock
/// time ("back at 4:12 PM"); they are drawn against a pinned snooze end for the same reason.
@MainActor
@Suite(.serialized)
struct TrackOffRenders {
    nonisolated static let directory = ProcessInfo.processInfo.environment["NUDGE_RENDER_DIR"]
    /// 2 Dec 2026, 2:14 PM in the machine's time zone: the boards' clock.
    nonisolated static let pinned = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 14, minute: 14))!

    @Test(.enabled(if: directory != nil), arguments: [ColorScheme.dark, .light])
    func lists(_ scheme: ColorScheme) throws {
        for c in PreviewCase.all where !c.name.hasPrefix("tracking") {
            for (label, width) in [("dropdown", Tokens.Size.dropdownWidth - 16), ("widget", Tokens.Size.panelWidth - 20)] {
                let state = NudgeState()
                state.settings = c.settings
                state.rows = SampleRows.all(now: .now)
                try write("list-\(label)-\(c.name)", scheme, width: width) {
                    RowList(state: state, intents: NudgeIntents(), live: false)
                }
            }
        }
    }

    @Test(.enabled(if: directory != nil), arguments: [ColorScheme.dark, .light])
    func rows(_ scheme: ColorScheme) throws {
        for (index, _) in SampleRows.all(now: .now).enumerated() {
            for revealed in [false, true] {
                let state = NudgeState.sample(.mixed, now: .now)
                try write("row-\(index)-\(revealed ? "hovered" : "rest")", scheme, width: Tokens.Size.panelWidth - 20) {
                    PRRowView(row: state.rows[index], state: state, intents: NudgeIntents(), live: true, isActive: revealed)
                }
            }
        }
    }

    @Test(.enabled(if: directory != nil), arguments: [ColorScheme.dark, .light])
    func dropdowns(_ scheme: ColorScheme) throws {
        let scenes: [(String, SampleScenario, (NudgeState) -> Void)] = [
            ("mixed", .mixed, { _ in }),
            ("snoozed", .snoozed, { $0.snoozedRows = $0.snoozedRows.map { SampleRows.snoozed($0, until: Self.pinned) } }),
            ("empty", .empty, { _ in }), ("loading", .loading, { _ in }), ("auth-error", .authError, { _ in }),
            ("notice", .notice, { _ in }), ("stale", .stale, { _ in }), ("team-only", .teamOnly, { _ in }),
            ("grouped", .mixed, { $0.settings.groupBy = .repository }),
            ("update", .mixed, { $0.updates?.phase = .available(version: "0.5.0") }),
        ]
        for (name, scenario, change) in scenes {
            let state = NudgeState.sample(scenario, now: .now)
            change(state)
            try write("dropdown-\(name)", scheme, width: Tokens.Size.dropdownWidth + 32) {
                DropdownView(state: state, intents: NudgeIntents())
            }
        }
    }

    @Test(.enabled(if: directory != nil), arguments: [ColorScheme.dark, .light])
    func pills(_ scheme: ColorScheme) throws {
        let scenes: [(String, SampleScenario, Bool, Alignment, (NudgeState) -> Void)] = [
            ("collapsed", .mixed, false, .topTrailing, { _ in }),
            ("collapsed-fresh", .fresh, false, .topTrailing, { _ in }),
            ("collapsed-off-hours", .offHours, false, .topTrailing, { _ in }),
            ("collapsed-stale", .stale, false, .topTrailing, { _ in }),
            ("expanded", .mixed, true, .topTrailing, { _ in }),
            ("expanded-bottom", .mixed, true, .bottomLeading, { $0.pillEdge = .bottom }),
            ("expanded-notice", .notice, true, .topTrailing, { _ in }),
            ("expanded-snoozed", .snoozed, true, .topTrailing,
             { $0.snoozedRows = $0.snoozedRows.map { SampleRows.snoozed($0, until: Self.pinned) } }),
            ("expanded-grouped", .mixed, true, .topTrailing, { $0.settings.groupBy = .urgency }),
        ]
        for (name, scenario, expanded, anchor, change) in scenes {
            // The pill springs to its size as it appears, so it is drawn once that has settled. The samples start
            // that much later, and the clocks read the same second whenever inside it the draw lands.
            let state = NudgeState.sample(scenario, now: Date.now.addingTimeInterval(Self.pillSettle + 0.9))
            state.pillExpanded = expanded
            change(state)
            try write("pill-\(name)", scheme, width: Tokens.Size.panelWidth, settle: Self.pillSettle) {
                PillView(state: state, intents: NudgeIntents(), anchor: anchor)
            }
        }
    }

    @Test(.enabled(if: directory != nil), arguments: [ColorScheme.dark, .light])
    func hoverCards(_ scheme: ColorScheme) throws {
        let now = Self.pinned
        let rows = SampleRows.all(now: now)
            + [SampleRows.longTitle(now: now), SampleRows.teamWithOthers(now: now), SampleRows.longBranch(now: now, tier: .amber),
               SampleRows.snoozed(SampleRows.all(now: now)[1], until: now.addingTimeInterval(3600))]
        for (index, row) in rows.enumerated() {
            try write("hover-card-\(index)", scheme, width: 360) { PRHoverCard(row: row, intents: NudgeIntents(), now: now) }
        }
    }

    /// The settings tabs this change doesn't touch. (List gains a card and is compared by eye, not by byte.)
    @Test(.enabled(if: directory != nil))
    func otherSettingsTabs() throws {
        for (name, tab) in [("general", SettingsTab.general), ("notifications", .notifications), ("actions", .actions), ("about", .about)] {
            let state = NudgeState.sample(.mixed, now: .now)
            state.updates = UpdateStatus(lastChecked: nil)   // "Last checked" would print a wall-clock time
            try write("settings-\(name)", .dark, width: 936) {
                SettingsRootView(state: state, intents: NudgeIntents(), initialTab: tab).frame(height: 680)
            }
        }
    }

    /// Past the morph spring and the timers' first tick (and its roll), short of their second.
    static let pillSettle: TimeInterval = 1.6

    // MARK: Drawing

    /// Builds the view just before drawing it, so its timers start from the same instant in every run.
    private func write<V: View>(_ name: String, _ scheme: ColorScheme, width: CGFloat, settle: TimeInterval = 0,
                                @ViewBuilder _ view: () -> V) throws {
        let start = Date.now
        let directory = try #require(Self.directory)
        let folder = URL(fileURLWithPath: directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let dark = scheme == .dark
        let host = NSHostingView(rootView: AnyView(view()
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true)
            .background(dark ? Color(hex: 0x141824) : Color(hex: 0x9FB2C4))
            .environment(\.colorScheme, scheme)
            .environment(\.loadsAvatars, false)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 100), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        RunLoop.main.run(until: .now.addingTimeInterval(0.05))
        host.layoutSubtreeIfNeeded()
        let size = NSSize(width: width, height: host.fittingSize.height)
        window.setContentSize(size)
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: max(start.addingTimeInterval(settle), .now.addingTimeInterval(0.1)))
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        let file = "\(name.replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: ":", with: ""))-\(dark ? "dark" : "light").png"
        try png.write(to: folder.appending(path: file))
    }
}
