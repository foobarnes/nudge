import AppKit
import NudgeCore
import NudgeUI
import SwiftUI

// Dev harness: `swift run NudgeGallery [-scene <name>] [-dark] [-shot] [-fast] [-slow] [-notKey] [-letters]`.
// `-letters` keeps every avatar on its letter, so captures repeat without the network.
// Prints "WINDOW <number>" once shown, for `screencapture -l <number>`. Menus and popovers are opened by hand.
// `-slow` runs the pill morph at 1/8 speed (frame inspection); `-notKey` hands key status to a helper window so
// glass can be compared key vs. not key. The morph* scenes toggle the pill every 2.5s in each anchor corner; the
// clear* scenes review the last request (capsule, or open card) and replay the all-clear every 5s. `newRequest`
// replays an arrival (jiggle, violet badge) and a reminder every 9s; `pillNew` holds the new-request look.
// `hoverCardPopover` opens the real popover card on a fresh row, closes it, turns the row amber (one more line of
// chips) and reopens it, printing "REOPENED": the sequence that used to reopen the card clipped at its old height.

@main
struct GalleryApp: App {
    @NSApplicationDelegateAdaptor(GalleryDelegate.self) private var delegate
    @State private var scene = Scene.initial

    var body: some SwiftUI.Scene {
        Window("Nudge Gallery", id: "gallery") {
            GalleryView(scene: $scene)
                .onAppear { delegate.install() }
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
    }
}

enum Scene: String, CaseIterable, Identifiable {
    case pillMixed, pillFresh, pillAmber, pillRed, pillTeam, pillOffHours, pillStale, pillAuthError, pillAllClear,
         pillCheck, pillDimmed, pillLoading, pillExpanded, pillExpandedBottom, pillExpandedSnoozed, pillExpandedNotice
    case dropdown, dropdownSnoozed, dropdownEmpty, dropdownLoading, dropdownAuthError, dropdownNotice, dropdownGrouped, dropdownUpdate,
         dropdownUpdateInstalling, updateFlow, updateSkip
    case rowRest, rowHovered, rowHoveredRed, rowHoveredAmber, rowHoveredTeam, hoverCards, hoverCardPopover,
         workTimePopover, snoozeMenu
    case settingsGeneral, settingsGeneralUpdate, settingsList, settingsListBusy, settingsListNarrow, settingsNotifications,
         settingsActions, settingsAbout
    case settingsAboutChecking, settingsAboutUpToDate, settingsAboutAvailable, settingsAboutFailed
    case morphTopTrailing, morphTopLeading, morphBottomTrailing, morphBottomLeading
    case clearCollapsed, clearExpanded, clearCheck
    case newRequest, pillNew
    // Your PRs · Phase 2 (list). `rowAuthoredDetail` stacks the four Your PR detail choices; `rowAuthoredActions`
    // points at one row per primary action; `stageLanguage` lists every chip, tooltip and track.
    case rowAuthoredRest, rowAuthoredHovered, rowAuthoredDetail, rowAuthoredActions, stageLanguage, hoverCardAuthored, hoverCardAuthoredOverflow, hoverCardAuthoredLongBody,
         dropdownAll, dropdownYourPRs, pillExpandedAll, pillExpandedYourPRs, settingsListYourPRs
    // Phase 4 Notifications gallery scenes.
    case settingsNotificationsYourPRs, settingsNotificationsYourPRsRules
    case settingsActionsFix, settingsActionsFixNarrow
    // Your PRs · Phase 3 (pills). Replay drives local state only, including a second cue for the same unread PR.
    case pillTwin, pillStacked, pillStackedBottom, pillYoursOnly, pillYoursReady, pillYoursNew, pillYoursHover,
         pillTwinOffHours, pillYoursAllClear, pillYoursReplay, settingsGeneralYourPRs
    case settingsListFilters
    case rowAuthoredMerging, rowAuthoredAutoMergeMethods, settingsNotificationsYourPRsMerge

    var id: String { rawValue }

    var isAuthoredList: Bool {
        switch self {
        case .rowAuthoredRest, .rowAuthoredHovered, .rowAuthoredDetail, .rowAuthoredActions, .stageLanguage,
             .hoverCardAuthored, .hoverCardAuthoredOverflow, .hoverCardAuthoredLongBody, .dropdownAll, .dropdownYourPRs, .pillExpandedAll, .pillExpandedYourPRs,
             .settingsListYourPRs, .settingsListFilters, .rowAuthoredMerging, .rowAuthoredAutoMergeMethods: true
        default: false
        }
    }

    var isMorph: Bool { rawValue.hasPrefix("morph") }
    var isClear: Bool { rawValue.hasPrefix("clear") }
    var isSettings: Bool { rawValue.hasPrefix("settings") }

    var anchor: Alignment {
        switch self {
        case .morphTopLeading: .topLeading
        case .morphBottomTrailing, .pillStackedBottom: .bottomTrailing
        case .morphBottomLeading, .pillExpandedBottom: .bottomLeading
        default: .topTrailing
        }
    }

    static var initial: Scene {
        let name = UserDefaults.standard.string(forKey: "scene") ?? ""
        return Scene(rawValue: name) ?? .pillMixed
    }

    var size: CGSize {
        switch self {
        case .pillYoursHover: CGSize(width: 540, height: 180)
        case .rowAuthoredRest, .rowAuthoredHovered: CGSize(width: 500, height: 200)
        case .rowAuthoredDetail: CGSize(width: 500, height: 330)
        case .rowAuthoredActions: CGSize(width: 500, height: 520)
        case .rowAuthoredMerging: CGSize(width: 500, height: 260)
        case .rowAuthoredAutoMergeMethods: CGSize(width: 500, height: 300)
        case .stageLanguage: CGSize(width: 700, height: 540)
        case .hoverCardAuthored: CGSize(width: 460, height: 330)
        case .hoverCardAuthoredOverflow, .hoverCardAuthoredLongBody: CGSize(width: 460, height: 490)
        case .dropdownAll, .dropdownYourPRs: CGSize(width: 460, height: 800)
        case .pillExpandedAll, .pillExpandedYourPRs: CGSize(width: 520, height: 540)
        case .settingsListYourPRs, .settingsListFilters: CGSize(width: 984, height: 2030)
        case .pillExpanded, .pillExpandedBottom, .pillExpandedSnoozed, .pillExpandedNotice,
             .morphTopTrailing, .morphTopLeading, .morphBottomTrailing, .morphBottomLeading,
             .clearCollapsed, .clearExpanded, .clearCheck: CGSize(width: 520, height: 540)
        case .dropdown, .dropdownSnoozed, .dropdownEmpty, .dropdownLoading, .dropdownAuthError, .dropdownNotice, .dropdownGrouped, .dropdownUpdate,
             .dropdownUpdateInstalling, .updateFlow:
            CGSize(width: 460, height: 660)
        case .rowRest, .rowHovered, .rowHoveredRed, .rowHoveredAmber, .rowHoveredTeam: CGSize(width: 500, height: 200)
        case .hoverCards: CGSize(width: 460, height: 440)
        case .updateSkip: CGSize(width: 520, height: 230)
        case .hoverCardPopover: CGSize(width: 500, height: 680)
        case .workTimePopover, .snoozeMenu: CGSize(width: 440, height: 360)
        case .settingsListNarrow, .settingsActionsFixNarrow: CGSize(width: 808, height: 728)
        case _ where isSettings: CGSize(width: 984, height: 728)
        default: CGSize(width: 420, height: 180)
        }
    }

    /// Dark wallpaper for the settings scenes, off hours, and every scene under `-dark` so dark-mode contrast is real.
    var wallpaperIsDark: Bool {
        if ProcessInfo.processInfo.arguments.contains("-dark") { return true }
        return switch self {
        case .pillOffHours, .pillTwinOffHours: true
        default: isSettings
        }
    }
}

struct GalleryView: View {
    @Binding var scene: Scene
    @State private var state = NudgeState.sample(.mixed)
    @State private var cardRow = SampleRows.longBranch(now: .now, tier: .fresh)
    @State private var cardOpen = true
    @State private var skipShown = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            Wallpaper(dark: scene.wallpaperIsDark)
            content
            Picker("Scene", selection: $scene) {
                ForEach(Scene.allCases) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden()
            .frame(width: 180)
            .padding(8)
            .opacity(ProcessInfo.processInfo.arguments.contains("-shot") ? 0 : 1)
        }
        .frame(width: scene.size.width, height: scene.size.height)
        .placeholderAvatars(ProcessInfo.processInfo.arguments.contains("-letters"))
        .environment(\.pillMotionScale, ProcessInfo.processInfo.arguments.contains("-slow") ? 8 : 1)
        .onChange(of: scene, initial: true) { _, scene in state = Self.state(for: scene) }
        .task(id: scene) {
            if scene.isClear { return await replayAllClear() }
            if scene == .newRequest { return await replayNewRequest() }
            if scene == .pillYoursReplay { return await replayAuthoredPill() }
            if scene == .hoverCardPopover { return await reopenGrownCard() }
            if scene == .updateFlow { return await replayUpdate() }
            if scene == .updateSkip { return await replaySkip() }
            guard scene.isMorph else { return }
            let slow = ProcessInfo.processInfo.arguments.contains("-slow")
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(slow ? 20_000 : 2500))
                state.pillExpanded.toggle()
                print("TOGGLE expanded=\(state.pillExpanded)")   // frame captures are timed from this line
                fflush(stdout)
            }
        }
    }

    /// One request left; it's reviewed (printing "CLEAR", the capture's time zero), then comes back for the next round.
    private func replayAllClear() async {
        let slow = ProcessInfo.processInfo.arguments.contains("-slow")
        let last = Self.state(for: scene).rows.prefix(1)
        while !Task.isCancelled {
            state.rows = Array(last)
            state.pillExpanded = scene == .clearExpanded
            try? await Task.sleep(for: .milliseconds(slow ? 4000 : 1500))
            state.rows = []
            print("CLEAR")
            fflush(stdout)
            try? await Task.sleep(for: .milliseconds(slow ? 20_000 : 3500))
            state.pillExpanded = false
        }
    }

    private func reopenGrownCard() async {
        cardRow = SampleRows.longBranch(now: .now, tier: .fresh)
        cardOpen = true
        do {
            try await Task.sleep(for: .milliseconds(1500))
            cardOpen = false
            try await Task.sleep(for: .milliseconds(800))
            cardRow = SampleRows.longBranch(now: .now, tier: .amber)
            try await Task.sleep(for: .milliseconds(500))
        } catch { return }
        cardOpen = true
        print("REOPENED")
        fflush(stdout)
    }

    /// No update, then one is found (printing "AVAILABLE", the capture's time zero), the user installs it
    /// ("INSTALLING"), and Nudge relaunches on the new version ("DONE").
    private func replayUpdate() async {
        while !Task.isCancelled {
            state.updates?.phase = .idle
            try? await Task.sleep(for: .milliseconds(1500))
            state.updates?.phase = .available(version: "0.5.0")
            print("AVAILABLE")
            fflush(stdout)
            try? await Task.sleep(for: .milliseconds(3000))
            state.updates?.phase = .installing(version: "0.5.0")
            print("INSTALLING")
            fflush(stdout)
            try? await Task.sleep(for: .milliseconds(2500))
            state.updates?.phase = .upToDate
            print("DONE")
            fflush(stdout)
            try? await Task.sleep(for: .milliseconds(1000))
        }
    }

    /// The banner's hover: Skip slides out from behind Update ("SHOWN"), then tucks back.
    private func replaySkip() async {
        while !Task.isCancelled {
            skipShown = false
            try? await Task.sleep(for: .milliseconds(1400))
            skipShown = true
            print("SHOWN")
            fflush(stdout)
            try? await Task.sleep(for: .milliseconds(1800))
        }
    }

    private func replayAuthoredPill() async {
        let rows = Self.state(for: scene).authoredRows
        guard let first = rows.first(where: { $0.pr.stage == .failing }) else { return }
        while !Task.isCancelled {
            // The two pulses deliberately keep the same ID and change its stage twice.
            for stage in [Stage.changes, .failing] {
                try? await Task.sleep(for: .seconds(1.8))
                guard !Task.isCancelled else { return }
                let pr = first.pr
                let changed = AuthoredRow(pr: AuthoredPR(prID: pr.id, repo: pr.repo, title: pr.title, headRef: pr.headRef,
                                                       baseRef: pr.baseRef, number: pr.number, url: pr.url,
                                                       createdAt: pr.createdAt, stage: .changes))
                state.authoredRows = rows.map { $0.id == first.id && stage == .changes ? changed : $0 }
                state.newAuthoredIDs = [first.id]
                state.newAuthoredPulse += 1
                print("AUTHORED PULSE \(state.newAuthoredPulse), \(stage.rawValue), same PR \(first.id)")
                fflush(stdout)
            }
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            state.newAuthoredIDs = []
            state.authoredRows = rows.filter { !$0.pr.stage.isYourMove }
            print("AUTHORED QUEUE EMPTY")
            fflush(stdout)
            try? await Task.sleep(for: .seconds(1.8))
            state.authoredRows = rows
        }
    }

    /// Two requests wait; a third arrives (printing "NEW", the capture's time zero), a reminder follows 3s later
    /// ("REMIND"), then it's opened and the round restarts.
    private func replayNewRequest() async {
        let waiting = Self.state(for: scene).rows
        let arriving = SampleRows.teamWithOthers(now: .now)
        while !Task.isCancelled {
            state.rows = waiting
            try? await Task.sleep(for: .milliseconds(1500))
            state.rows = waiting + [arriving]
            state.newRowIDs = [arriving.id]
            state.newRequestPulse += 1
            print("NEW")
            fflush(stdout)
            try? await Task.sleep(for: .milliseconds(3000))
            state.reminderPulse += 1
            print("REMIND")
            fflush(stdout)
            try? await Task.sleep(for: .milliseconds(3000))
            state.acknowledgeNewRows()
            try? await Task.sleep(for: .milliseconds(1500))
        }
    }

    @ViewBuilder private var content: some View {
        if scene.isAuthoredList { authoredContent } else { reviewContent }
    }

    /// Your PRs · Phase 2 (list).
    @ViewBuilder private var authoredContent: some View {
        let samples = SampleRows.authoredStageExamples(now: .now)
        switch scene {
        case .rowAuthoredRest, .rowAuthoredHovered:
            glassPanel {
                AuthoredGalleryViews.row(samples[1], state: state, intents: intents, revealed: scene == .rowAuthoredHovered)
                AuthoredGalleryViews.row(samples[6], state: state, intents: intents, revealed: false)
            }
        case .rowAuthoredDetail:
            glassPanel {
                ForEach(AuthoredDetail.allCases, id: \.self) { detail in
                    AuthoredGalleryViews.row(samples[0], state: Self.authoredState { $0.authoredDetail = detail },
                                             intents: intents, revealed: false)
                }
            }
        case .rowAuthoredActions:
            // One row per primary action: failing, conflict, comments, no reviewer, ready, in review, running.
            glassPanel {
                ForEach([0, 6, 5, 7, 2, 3, 4], id: \.self) { index in
                    AuthoredGalleryViews.row(samples[index], state: state, intents: intents, revealed: true)
                }
            }
        case .rowAuthoredAutoMergeMethods:
            let row = SampleRows.autoMergeMethodChoice(now: .now)
            VStack(alignment: .trailing, spacing: 6) {
                glassPanel { AuthoredGalleryViews.row(row, state: state, intents: intents, revealed: true) }
                glassCard { AuthoredGalleryViews.rowActionMenu(row, state: state, intents: intents) }
                    .fixedSize()
            }
            .padding(24)
        case .rowAuthoredMerging:
            let ready = samples[2]
            let merging = Self.authoredState()
            let merged = samples.last { $0.pr.stage == .merged }
            let _ = merging.authoredWrites[ready.id] = .merge
            glassPanel {
                AuthoredGalleryViews.row(ready, state: state, intents: intents, revealed: false)
                AuthoredGalleryViews.row(ready, state: merging, intents: intents, revealed: false)
                if let merged { AuthoredGalleryViews.row(merged, state: state, intents: intents, revealed: false) }
            }
        case .stageLanguage:
            glassCard { AuthoredGalleryViews.stageSheet() }.padding(24)
        case .hoverCardAuthored:
            glassCard { AuthoredGalleryViews.hoverCard(samples[0]) }.padding(24)
        case .hoverCardAuthoredOverflow:
            let sample = samples[2].pr
            let reviewers = (1...20).map { ReviewerState(login: "reviewer-\($0)", verdict: .approved) }
            let pr = AuthoredPR(prID: sample.id, repo: sample.repo, title: sample.title, headRef: sample.headRef,
                                baseRef: sample.baseRef, number: sample.number, url: sample.url,
                                createdAt: sample.createdAt, stage: .ready, stageSince: sample.stageSince,
                                track: Track(reviews: .approved, merge: .mergeable), reviewers: reviewers,
                                diff: sample.diff)
            glassCard { AuthoredGalleryViews.hoverCard(AuthoredRow(pr: pr)) }.padding(24)
        case .hoverCardAuthoredLongBody:
            let title = String(repeating: "Wide title text with multiple words ", count: 7)
            let reviewers = (1...20).map { ReviewerState(login: "reviewer-\($0)", verdict: .pending) }
            let checks = (1...3).map { "check-\($0) " + String(repeating: "W", count: 240) }
            let sample = samples[0].pr
            let pr = AuthoredPR(prID: sample.id, repo: sample.repo, title: title, headRef: sample.headRef,
                                baseRef: sample.baseRef, number: sample.number, url: sample.url,
                                createdAt: sample.createdAt, stage: .failing, stageSince: sample.stageSince,
                                track: sample.track, reviewers: reviewers, failingChecks: checks, checkCounts: sample.checkCounts)
            glassCard { AuthoredGalleryViews.hoverCard(AuthoredRow(pr: pr)) }.padding(24)
        case .dropdownAll, .dropdownYourPRs:
            DropdownView(state: state, intents: intents).padding(8)
        case .pillExpandedAll, .pillExpandedYourPRs:
            pill
        default:
            SettingsRootView(state: state, intents: intents, initialTab: .list).padding(24)
        }
    }

    @MainActor private static func authoredState(_ change: (inout NudgeSettings) -> Void = { _ in }) -> NudgeState {
        let state = NudgeState.sampleAuthored()
        change(&state.settings)
        return state
    }

    @ViewBuilder private var reviewContent: some View {
        switch scene {
        case .pillMixed, .pillFresh, .pillAmber, .pillRed, .pillTeam, .pillOffHours, .pillStale, .pillAuthError,
             .pillAllClear, .pillCheck, .pillDimmed, .pillLoading, .pillExpanded, .pillExpandedBottom,
             .pillExpandedSnoozed, .pillExpandedNotice:
            pill
        case .morphTopTrailing, .morphTopLeading, .morphBottomTrailing, .morphBottomLeading,
             .clearCollapsed, .clearExpanded, .clearCheck, .newRequest, .pillNew,
             .pillTwin, .pillStacked, .pillStackedBottom, .pillYoursOnly, .pillYoursReady, .pillYoursNew,
             .pillYoursHover, .pillTwinOffHours, .pillYoursAllClear, .pillYoursReplay:
            pill
        case .dropdown, .dropdownSnoozed, .dropdownEmpty, .dropdownLoading, .dropdownAuthError, .dropdownNotice, .dropdownGrouped, .dropdownUpdate,
             .dropdownUpdateInstalling, .updateFlow:
            DropdownView(state: state, intents: intents).padding(8)
        case .rowRest, .rowHovered, .rowHoveredRed, .rowHoveredAmber, .rowHoveredTeam:
            // Hovered row: red (0), amber (1) or team (3); another row rests below it.
            let hovered = scene == .rowHoveredRed ? 0 : scene == .rowHoveredTeam ? 3 : 1
            glassPanel {
                GalleryViews.row(state.rows[hovered], state: state, intents: intents, revealed: scene != .rowRest)
                GalleryViews.row(state.rows[hovered == 3 ? 2 : 3], state: state, intents: intents, revealed: false)
            }
        case .hoverCards:
            VStack(spacing: 16) {
                glassCard { GalleryViews.hoverCard(SampleRows.longTitle(now: .now), intents: intents) }
                glassCard { GalleryViews.hoverCard(SampleRows.teamWithOthers(now: .now), intents: intents) }
            }
            .padding(24)
        case .hoverCardPopover:
            // Centred, so the card fits whichever way the popover opens.
            glassPanel { GalleryViews.row(cardRow, state: state, intents: intents, cardEdge: .bottom, cardOpen: cardOpen) }
                .frame(maxHeight: .infinity)
        case .updateSkip:
            glassPanel { GalleryViews.updateBanner(version: "0.5.0", compact: true, skipShown: skipShown) }
        case .workTimePopover:
            glassCard { GalleryViews.workTimePopover(state: state) }.padding(24)
        case .snoozeMenu:
            glassCard { GalleryViews.snoozeMenu(state: state, intents: intents) }.padding(24)
        case .settingsNotificationsYourPRs, .settingsNotificationsYourPRsRules, .settingsNotificationsYourPRsMerge:
            GalleryViews.authoredNotificationSettings(state: state, intents: intents,
                                                      rules: scene == .settingsNotificationsYourPRsRules)
                .id(scene).padding(24)
        case .settingsActionsFix, .settingsActionsFixNarrow:
            SettingsRootView(state: state, intents: intents, initialTab: .actions).padding(24)
        case .settingsListNarrow:
            // The window's minimum width: the List preview moves above the settings.
            SettingsRootView(state: state, intents: intents, initialTab: tab).frame(width: 760).padding(24)
        case .settingsGeneral, .settingsGeneralUpdate, .settingsGeneralYourPRs, .settingsList, .settingsListBusy, .settingsNotifications,
             .settingsActions, .settingsAbout, .settingsAboutChecking, .settingsAboutUpToDate, .settingsAboutAvailable,
             .settingsAboutFailed:
            SettingsRootView(state: state, intents: intents, initialTab: tab).padding(24)
        default:
            EmptyView()   // the authored scenes draw in `authoredContent`
        }
    }

    /// The pill's layout size is always its card size; an overlay keeps its anchor corner in place even when the
    /// scene is smaller than that (the shell's window root works the same way).
    private var pill: some View {
        Color.clear
            .overlay(alignment: scene.anchor) {
                PillView(state: state, intents: intents, anchor: scene.anchor, authoredHovered: scene == .pillYoursHover)
            }
            .padding(24)
    }

    private func glassPanel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 2, content: content)
            .padding(10)
            .frame(width: 420)
            .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
            .padding(24)
    }

    private func glassCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().glassEffect(.regular, in: .rect(cornerRadius: 14, style: .continuous))
    }

    private var tab: SettingsTab {
        switch scene {
        case .settingsList, .settingsListBusy, .settingsListNarrow: .list
        case .settingsNotifications: .notifications
        case .settingsActions: .actions
        case .settingsAbout, .settingsAboutChecking, .settingsAboutUpToDate, .settingsAboutAvailable,
             .settingsAboutFailed: .about
        default: .general
        }
    }

    private var intents: NudgeIntents {
        var intents = NudgeIntents(
            snooze: { row, option in
                state.rows.removeAll { $0.id == row.id }
                let until = SnoozeParser.resolve(option, now: .now, config: state.settings.workHours) ?? .now
                state.snoozedRows.append(SampleRows.snoozed(row, until: until))
            },
            unsnooze: { row in
                state.snoozedRows.removeAll { $0.id == row.id }
                state.rows.append(row)
            },
            hide: { row in state.rows.removeAll { $0.id == row.id } },
            updateSettings: { change in change(&state.settings) })
        intents.checkForUpdates = { state.updates?.phase = .checking }
        intents.installUpdate = {
            if case let .available(version) = state.updates?.phase { state.updates?.phase = .installing(version: version) }
        }
        intents.skipUpdate = { state.updates?.phase = .idle }
        intents.setChecksForUpdatesAutomatically = { state.updates?.checksAutomatically = $0 }
        return intents
    }

    @MainActor private static func state(for scene: Scene) -> NudgeState {
        let s: NudgeState
        switch scene {
        case .dropdownYourPRs:
            s = .sampleAuthored(filter: .mine)
            s.settings.listOpensOn = .mine   // the dropdown applies List opens on as it appears
        case .pillExpandedAll, .pillExpandedYourPRs:
            s = .sampleAuthored(filter: scene == .pillExpandedAll ? .all : .mine)
            s.settings.listOpensOn = scene == .pillExpandedAll ? .all : .mine   // applied as the card opens
            s.pillExpanded = true
        case .settingsListFilters:
            s = .sampleAuthored()
            s.settings.filters = [
                ListFilter(lane: .review, field: .author, value: "dependabot"),
                ListFilter(lane: .authored, field: .label, value: "wip"),
                ListFilter(lane: .both, field: .repo, value: "acme/sandbox-*"),
            ]
        case _ where scene.isAuthoredList: s = .sampleAuthored()
        case .pillTwin, .pillStacked, .pillStackedBottom, .pillYoursOnly, .pillYoursReady, .pillYoursNew,
             .pillYoursHover, .pillTwinOffHours, .pillYoursAllClear, .pillYoursReplay, .settingsGeneralYourPRs:
            s = .sampleAuthored()
            if scene == .pillStacked || scene == .pillStackedBottom { s.settings.pillLayout = .stacked }
            if scene == .pillStackedBottom { s.pillEdge = .bottom }
            if scene == .pillYoursOnly || scene == .pillYoursReady || scene == .pillYoursAllClear { s.rows = [] }
            if scene == .pillYoursReady { s.authoredRows = s.authoredRows.filter { $0.pr.stage == .ready } }
            if scene == .pillYoursAllClear { s.authoredRows = s.authoredWaiting }
            if scene == .pillYoursNew { s.newAuthoredIDs = Set(s.authoredNeedsYou.prefix(1).map(\.id)) }
            if scene == .pillTwinOffHours { s.isOffHours = true }
        case .pillFresh, .newRequest: s = .sample(.fresh)
        case .pillNew:
            s = .sample(.fresh)
            s.newRowIDs = [s.rows[1].id]
        case .pillAmber: s = .sample(.amber)
        case .pillTeam: s = .sample(.teamOnly)
        case .pillOffHours: s = .sample(.offHours)
        case .pillStale: s = .sample(.stale)
        case .pillAuthError, .dropdownAuthError: s = .sample(.authError)
        case .pillAllClear: s = .sample(.empty)
        case .clearCheck:
            s = .sample(.mixed)
            s.settings.displayMode = .widgetAlways
        case .pillCheck:
            s = .sample(.empty)
            s.settings.displayMode = .widgetAlways
        case .pillDimmed:
            s = .sample(.mixed)
            s.pillDimmed = true
        case .pillLoading, .dropdownLoading: s = .sample(.loading)
        case .pillExpanded:
            s = .sample(.mixed)
            s.pillExpanded = true
        case .pillExpandedBottom, .morphBottomTrailing, .morphBottomLeading:
            s = .sample(.mixed)
            s.pillExpanded = scene == .pillExpandedBottom
            s.pillEdge = .bottom
        case .pillExpandedSnoozed:
            s = .sample(.snoozed)
            s.pillExpanded = true
        case .pillExpandedNotice:
            s = .sample(.notice)
            s.pillExpanded = true
        case .dropdownSnoozed: s = .sample(.snoozed)
        case .dropdownEmpty: s = .sample(.empty)
        case .dropdownNotice: s = .sample(.notice)
        case .dropdownGrouped:
            s = .sample(.mixed)
            s.settings.groupBy = .repository
        case .dropdownUpdate, .settingsGeneralUpdate:
            s = .sample(.mixed)
            s.updates?.phase = .available(version: "0.5.0")
        case .dropdownUpdateInstalling:
            s = .sample(.mixed)
            s.updates?.phase = .installing(version: "0.5.0")
        case .settingsListBusy:
            // Every row detail on and grouped: the tallest List preview.
            s = .sample(.mixed)
            s.settings.groupBy = .repository
            s.settings.showPRNumber = true
            s.settings.showFileCount = true
            s.settings.showDiffBar = true
            s.settings.tintUrgentRows = true
        case .settingsActionsFix, .settingsActionsFixNarrow:
            s = .sample(.mixed)
            s.settings.trackAuthored = true
            s.settings.actions = SampleRows.fixActions
            s.settings.terminalApp = .ghostty
        case .settingsAboutChecking, .settingsAboutUpToDate, .settingsAboutAvailable, .settingsAboutFailed:
            s = .sample(.mixed)
            s.updates?.phase = switch scene {
            case .settingsAboutChecking: .checking
            case .settingsAboutUpToDate: .upToDate
            case .settingsAboutAvailable: .available(version: "0.5.0")
            default: .failed(message: "Couldn't reach GitHub. Check your connection.")
            }
        case .settingsNotificationsYourPRs, .settingsNotificationsYourPRsRules, .settingsNotificationsYourPRsMerge:
            s = GalleryViews.authoredNotificationState(now: Date(timeIntervalSince1970: 1_797_526_800))
            s.settings.allowMergeFromBanners = scene == .settingsNotificationsYourPRsMerge
        default: s = .sample(.mixed)
        }
        return s
    }
}

struct Wallpaper: View {
    let dark: Bool

    var body: some View {
        ZStack {
            Color(dark ? Color(hex: 0x141824) : Color(hex: 0x9FB2C4))
            RadialGradient(colors: [dark ? Color(hex: 0x3D6FB6) : Color(hex: 0xC7B9A8), .clear],
                           center: .init(x: 0.18, y: 0.8), startRadius: 0, endRadius: 380)
            RadialGradient(colors: [dark ? Color(hex: 0xD0703F) : Color(hex: 0x6F88A4), .clear],
                           center: .init(x: 0.82, y: 0.2), startRadius: 0, endRadius: 420)
            if !dark {
                RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.78))
                    .frame(width: 300, height: 220).offset(x: -120, y: 60)
            }
        }
        .ignoresSafeArea()
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

@MainActor
final class GalleryDelegate: NSObject, NSApplicationDelegate {
    private var installed = false
    private var keyHolder: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        let dark = ProcessInfo.processInfo.arguments.contains("-dark")
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    }

    func install() {
        guard !installed else { return }
        installed = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(ProcessInfo.processInfo.arguments.contains("-fast") ? 250 : 700))
            guard let window = NSApp.windows.first(where: { $0.isVisible }) else { return }
            window.makeKeyAndOrderFront(nil)
            // Screen recordings capture a rect, so keep other apps' windows from covering it mid-capture.
            // Pinned to the primary display's top-left, so a `screencapture -R` rect can be computed.
            if ProcessInfo.processInfo.arguments.contains("-shot") {
                window.level = .floating
                if let primary = NSScreen.screens.first?.visibleFrame {
                    window.setFrameTopLeftPoint(NSPoint(x: primary.minX + 40, y: primary.maxY - 40))
                }
            }
            if ProcessInfo.processInfo.arguments.contains("-notKey") {
                // A helper window takes key status so the gallery window renders its glass as inactive.
                let helper = NSWindow(contentRect: NSRect(x: window.frame.minX, y: window.frame.minY - 60, width: 120, height: 40),
                                      styleMask: [.titled], backing: .buffered, defer: false)
                helper.title = "key holder"
                helper.makeKeyAndOrderFront(nil)
                keyHolder = helper
            }
            let fast = ProcessInfo.processInfo.arguments.contains("-fast")
            try? await Task.sleep(for: .milliseconds(fast ? 150 : 1200))
            print("WINDOW \(window.windowNumber)")
            fflush(stdout)
        }
    }
}
