import AppKit
import NudgeCore
import SwiftUI

/// Right-click menu for a row in the pill list, the dropdown, or the Snoozed group.
struct RowContextMenu: View {
    let row: PRRow
    let state: NudgeState
    let intents: NudgeIntents
    var isSnoozed = false
    let customSnooze: () -> Void
    let showDetails: () -> Void

    var body: some View {
        Button { intents.open(row) } label: { Label("Open on GitHub", systemImage: "arrow.up.right") }
            .keyboardShortcut("o", modifiers: .command)
        Button { intents.startReview(row, nil) } label: { Label("Start Review", systemImage: "play.fill") }
        Menu {
            ForEach(state.settings.actions) { action in
                Button { intents.startReview(row, action.id) } label: { Label(action.name, systemImage: action.symbol) }
            }
            if state.settings.actions.isEmpty { Text("No actions yet") }
        } label: {
            Label("Run Action", systemImage: "terminal")
        }
        Divider()
        Menu {
            snoozeItem("15 Minutes", .minutes(15))
            snoozeItem("1 Hour", .minutes(60))
            snoozeItem("3 Hours", .minutes(180))
            snoozeItem("Until Tomorrow", .untilTomorrow)
            snoozeItem("Until Next Work Day", .untilNextWorkDay)
            Divider()
            Button("Custom…", action: customSnooze)
        } label: {
            Label("Snooze", systemImage: "moon.zzz")
        }
        if isSnoozed {
            Button { intents.unsnooze(row) } label: { Label("Unsnooze", systemImage: "sun.max") }
        }
        Button { intents.hide(row) } label: { Label("Hide Until Re-requested", systemImage: "eye.slash") }
        Divider()
        Button { copy(row.pr.url.absoluteString) } label: { Label("Copy Link", systemImage: "link") }
        Button { copy(row.pr.title) } label: { Label("Copy Title", systemImage: "doc.on.doc") }
        Button { copy(row.pr.headRef) } label: { Label("Copy Branch", systemImage: "arrow.triangle.branch") }
        Button { copy("\(row.pr.repo)#\(row.pr.number)") } label: {
            Label("Copy “\(row.pr.repo)#\(String(row.pr.number))”", systemImage: "number")
        }
        Button(action: showDetails) { Label("Show Details", systemImage: "info.circle") }
    }

    private func snoozeItem(_ title: String, _ option: SnoozeOption) -> some View {
        SnoozePresetItem(title: title, option: option, config: state.settings.workHours) {
            intents.snooze(row, option)
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// Right-click menu for one of your PRs.
struct AuthoredRowContextMenu: View {
    let row: AuthoredRow
    let state: NudgeState
    let intents: NudgeIntents
    let open: () -> Void
    let customSnooze: () -> Void
    let showDetails: () -> Void

    var body: some View {
        Button(action: open) { Label("Open on GitHub", systemImage: "arrow.up.right") }
            .keyboardShortcut("o", modifiers: .command)
        if let action = row.pr.primaryAction, action != .open {
            Button { AuthoredActionMenu.perform(action, row: row, intents: intents, open: open) } label: {
                // Menus draw SF Symbols only; the merge actions go without an icon.
                if action.symbol == Glyph.merge { Text(action.label) } else { Label(action.label, systemImage: action.symbol) }
            }
        }
        let fixes = AuthoredFixActionItems(row: row, state: state, intents: intents)
        if !fixes.actions.isEmpty {
            Menu {
                fixes
            } label: {
                Label("Run Action", systemImage: "terminal")
            }
        }
        Divider()
        if row.pr.stage != .merged {
            AuthoredSnoozeItems(row: row, state: state, intents: intents, customSnooze: customSnooze)
            Button { intents.mute(row) } label: { Label("Mute Until It Needs You", systemImage: "bell.slash") }
        }
        Divider()
        Button { copy(row.pr.url.absoluteString) } label: { Label("Copy Link", systemImage: "link") }
        Button { copy(row.pr.title) } label: { Label("Copy Title", systemImage: "doc.on.doc") }
        Button { copy(row.pr.headRef) } label: { Label("Copy Branch", systemImage: "arrow.triangle.branch") }
        Button { copy("\(row.pr.repo)#\(row.pr.number)") } label: {
            Label("Copy “\(row.pr.repo)#\(String(row.pr.number))”", systemImage: "number")
        }
        Button(action: showDetails) { Label("Show Details", systemImage: "info.circle") }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// The same eligible single-action choices in the split and context menus.
struct AuthoredFixActionItems: View {
    let row: AuthoredRow
    let state: NudgeState
    let intents: NudgeIntents
    var act: (() -> Void) -> Void = { $0() }

    var actions: [ReviewAction] { FixActions.matching(in: state.settings.actions, stage: row.pr.stage) }

    var body: some View {
        ForEach(actions) { action in
            Button { act { intents.runFix(row, action.id) } } label: { Label(action.name, systemImage: action.symbol) }
        }
    }
}

struct AuthoredSnoozeItems: View {
    let row: AuthoredRow
    let state: NudgeState
    let intents: NudgeIntents
    let customSnooze: () -> Void
    var act: (() -> Void) -> Void = { $0() }

    var body: some View {
        Menu {
            preset("1 Hour", .minutes(60))
            preset("Until Tomorrow", .untilTomorrow)
            Divider()
            Button("For…", action: customSnooze)
        } label: {
            Label("Snooze", systemImage: "moon.zzz")
        }
        if row.snoozedUntil != nil {
            Button { act { intents.unsnoozeAuthored(row) } } label: { Label("Unsnooze", systemImage: "sun.max") }
        }
    }

    private func preset(_ title: String, _ option: SnoozeOption) -> some View {
        SnoozePresetItem(title: title, option: option, config: state.settings.workHours) {
            act { intents.snoozeAuthored(row, option) }
        }
    }
}

private struct SnoozePresetItem: View {
    let title: String
    let option: SnoozeOption
    let config: WorkHoursConfig
    let action: () -> Void

    var body: some View {
        let end = SnoozeParser.resolve(option, now: .now, config: config)
        Button(action: action) {
            Text(end.map { "\(title)  (\(Format.weekdayTimeIfNotToday($0)))" } ?? title)
        }
        .disabled(end == nil)
    }
}

/// Right-click menu for the collapsed capsule, the expanded pill's chrome, and the dropdown header.
struct PillContextMenu: View {
    let state: NudgeState
    let intents: NudgeIntents
    var includesOpenDropdown = true

    var body: some View {
        if includesOpenDropdown {
            Button { intents.openDropdown() } label: { Label("Open Menu Bar List", systemImage: "menubar.arrow.down.rectangle") }
        }
        Button { intents.syncNow() } label: { Label("Sync Now", systemImage: "arrow.clockwise") }
        Divider()
        Button { intents.dismissPill() } label: { Label("Hide Pill Until Next Request", systemImage: "eye.slash") }
        Menu {
            ForEach(DisplayMode.allCases, id: \.self) { mode in
                Toggle(isOn: Binding(get: { state.settings.displayMode == mode },
                                     set: { _ in intents.updateSettings { $0.displayMode = mode } })) {
                    Text(mode.title)
                }
            }
        } label: {
            Label("Show Timers", systemImage: "timer")
        }
        Divider()
        Button { intents.openSettings() } label: { Label("Settings…", systemImage: "gearshape") }
            .keyboardShortcut(",", modifiers: .command)
        Button { intents.quit() } label: { Label("Quit Nudge", systemImage: "power") }
            .keyboardShortcut("q", modifiers: .command)
    }
}
