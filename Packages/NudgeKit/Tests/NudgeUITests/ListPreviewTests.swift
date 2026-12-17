import NudgeCore
@testable import NudgeUI
import SwiftUI
import Testing

/// One List-settings combination to render.
struct PreviewCase: Sendable, CustomTestStringConvertible {
    let name: String
    let settings: NudgeSettings
    var testDescription: String { name }

    init(_ name: String, _ change: (inout NudgeSettings) -> Void = { _ in }) {
        var settings = NudgeSettings()
        change(&settings)
        self.name = name
        self.settings = settings
    }

    static let all: [PreviewCase] =
        [PreviewCase("defaults")]
        + RowSwitch.allCases.map { s in PreviewCase("\(s) flipped") { $0[keyPath: s.key].toggle() } }
        + [PreviewCase("every switch on") { s in RowSwitch.allCases.forEach { s[keyPath: $0.key] = true } }]
        + RowGrouping.allCases.filter { $0 != .none }.map { g in PreviewCase("grouped by \(g)") { $0.groupBy = g } }
        + RowSort.allCases.filter { $0 != .longestWaiting }.map { o in PreviewCase("sorted by \(o)") { $0.sortBy = o } }
        + [PreviewCase("busy: by repo, largest diff, every switch on") { s in
            s.groupBy = .repository
            s.sortBy = .largestDiff
            RowSwitch.allCases.forEach { s[keyPath: $0.key] = true }
        }]
}

/// The five row switches on the List tab.
enum RowSwitch: CaseIterable, Sendable {
    case prNumber, fileCount, diffBar, workTime, tintUrgentRows

    var key: WritableKeyPath<NudgeSettings, Bool> {
        switch self {
        case .prNumber: \.showPRNumber
        case .fileCount: \.showFileCount
        case .diffBar: \.showDiffBar
        case .workTime: \.showWorkTime
        case .tintUrgentRows: \.tintUrgentRows
        }
    }
}

/// Every `NudgeSettings` field, sorted by whether the List tab's preview shows it. A new field fails
/// `everySettingIsSorted` until it is added to one side, and every previewed one must visibly change the preview.
enum SettingsCoverage {
    /// Settings the request list draws, each with a value other than its default.
    static let previewed: [String: @Sendable (inout NudgeSettings) -> Void] = [
        "sortBy": { $0.sortBy = .newest },
        "groupBy": { $0.groupBy = .repository },
        "showPRNumber": { $0.showPRNumber.toggle() },
        "showFileCount": { $0.showFileCount.toggle() },
        "showDiffBar": { $0.showDiffBar.toggle() },
        "showWorkTime": { $0.showWorkTime.toggle() },
        "tintUrgentRows": { $0.tintUrgentRows.toggle() },
        "durationStyle": { $0.durationStyle = .rounded },
    ]

    /// Settings the preview doesn't show: other tabs, or only on hover (snooze label, actions).
    static let notPreviewed: Set<String> = [
        "displayMode", "launchAtLogin", "showInDock", "jiggleOnNewRequests", "soundOnNewRequests", "workHours",
        "thresholds", "terminalApp", "defaultSnooze", "lastCustomSnoozeText", "orgRules", "repoRules", "actions",
        "allowedURLSchemes",
        // P1 persists these settings. Authored views and their preview coverage arrive in later phases.
        "trackAuthored", "listOpensOn", "placeAuthored", "showWaitingOnOthers", "includeDrafts", "authoredDetail",
        "filters", "pillLayout", "menuBarCount", "authoredAlerts", "combineAuthoredUpdates", "authoredReminder",
        "allowMergeFromBanners", "authoredOrgRules", "authoredRepoRules",
    ]
}

/// The Settings › List preview has to be the dropdown's own list, not a look-alike: these render it and the real
/// `RowList` side by side and compare pixels, then check that every setting on the tab visibly changes it.
@MainActor
@Suite(.serialized)
struct ListPreviewTests {
    /// The dropdown's list width: the panel less its 8pt padding on each side.
    static let width = Tokens.Size.dropdownWidth - 16
    /// Built once per test, so every render in a test shows the same timers.
    let rows = SampleRows.all(now: .now)

    private func preview(_ settings: NudgeSettings) -> Snapshot.Bitmap {
        Snapshot.render(ListPreview(settings: settings, rows: rows, live: false), width: Self.width)
    }

    /// What the dropdown draws for the same requests and settings, built here rather than through `ListPreview`.
    private func dropdownList(_ settings: NudgeSettings) -> Snapshot.Bitmap {
        let state = NudgeState()
        state.settings = settings
        state.rows = rows
        return Snapshot.render(RowList(state: state, intents: NudgeIntents(), live: false), width: Self.width)
    }

    @Test(arguments: PreviewCase.all)
    func matchesTheDropdownList(_ c: PreviewCase) {
        let preview = preview(c.settings)
        let list = dropdownList(c.settings)
        // Four rows at least: a blank render would match a blank render. In points, since CI draws at 1x and Macs at 2x.
        #expect(preview.rep.size.height >= 4 * 40, "preview rendered \(preview.rep.size.height)pt tall: \(preview.write("preview-\(c.name)"))")
        #expect(preview == list, "preview \(preview.write("preview-\(c.name)")) vs list \(list.write("list-\(c.name)"))")
    }

    @Test func everySettingIsSorted() {
        let fields = Set(Mirror(reflecting: NudgeSettings()).children.compactMap(\.label))
        let sorted = Set(SettingsCoverage.previewed.keys).union(SettingsCoverage.notPreviewed)
        let unsorted = fields.subtracting(sorted).sorted()
        #expect(unsorted.isEmpty, """
            New NudgeSettings field \(unsorted): add it to SettingsCoverage.previewed (with a non-default value) if \
            the request list draws it, otherwise to SettingsCoverage.notPreviewed.
            """)
        #expect(sorted.subtracting(fields).isEmpty, "SettingsCoverage names fields that no longer exist: \(sorted.subtracting(fields).sorted())")
        #expect(Set(SettingsCoverage.previewed.keys).isDisjoint(with: SettingsCoverage.notPreviewed))
    }

    /// Fails for a List setting the preview can't show, such as one applied while building rows rather than drawing
    /// them (the samples are built once).
    @Test(arguments: SettingsCoverage.previewed.keys.sorted())
    func eachPreviewedSettingChangesThePreview(_ name: String) throws {
        let change = try #require(SettingsCoverage.previewed[name])
        var changed = NudgeSettings()
        change(&changed)
        let before = preview(NudgeSettings())
        let after = preview(changed)
        #expect(after != before, "\(name) changed nothing in the preview: \(after.write("setting-\(name)"))")
        #expect(after == dropdownList(changed), "with \(name) changed the preview no longer matches the dropdown list")
        #expect(preview(NudgeSettings()) == before, "changing \(name) back didn't restore the default preview")
    }

    /// A grouping that put every sample in one group would show a single header and look like it did nothing.
    @Test(arguments: RowGrouping.allCases.filter { $0 != .none })
    func samplesSplitIntoSeveralGroups(_ grouping: RowGrouping) {
        let groups = RowArrangement.arrange(rows, sort: .longestWaiting, group: grouping)
        #expect(groups.count >= 2, "the samples fall into \(groups.count) \(grouping) group")
    }

    @Test(arguments: RowGrouping.allCases.filter { $0 != .none })
    func eachGroupingChangesThePreview(_ grouping: RowGrouping) {
        var settings = NudgeSettings()
        settings.groupBy = grouping
        #expect(preview(settings) != preview(NudgeSettings()), "grouping by \(grouping) changed nothing")
    }

    @Test(arguments: RowSort.allCases.filter { $0 != .longestWaiting })
    func eachSortChangesThePreview(_ sort: RowSort) {
        var settings = NudgeSettings()
        settings.sortBy = sort
        #expect(preview(settings) != preview(NudgeSettings()), "sorting by \(sort) changed nothing")
    }

    /// The List tab passes `state.settings` straight in; a change there redraws the preview already on screen.
    @Test(arguments: RowSwitch.allCases)
    func followsSettingsChangesLive(_ s: RowSwitch) {
        let state = NudgeState()
        let host = Snapshot.Host(Follower(state: state, rows: rows), width: Self.width)
        let before = host.bitmap()
        state.settings[keyPath: s.key].toggle()
        let after = host.bitmap()
        #expect(after != before, "\(s) didn't redraw the preview on screen")
        #expect(after == preview(state.settings), "the redrawn preview doesn't match a fresh one: \(after.write("live-\(s)"))")
    }

    /// Reads the settings from an observed state, as `ListSettingsView` does.
    private struct Follower: View {
        let state: NudgeState
        let rows: [PRRow]
        var body: some View { ListPreview(settings: state.settings, rows: rows, live: false) }
    }
}
