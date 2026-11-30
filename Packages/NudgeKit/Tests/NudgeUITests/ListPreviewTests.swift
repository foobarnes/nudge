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

/// The Settings › List preview has to be the dropdown's own list, not a look-alike: these render it and the real
/// `RowList` side by side and compare pixels, then check that every setting on the tab visibly changes it.
@MainActor
@Suite(.serialized)
struct ListPreviewTests {
    /// The dropdown's list width: the panel less its 8pt padding on each side.
    static let width = Tokens.Size.panelWidth - 16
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

    @Test(arguments: RowSwitch.allCases)
    func eachSwitchChangesThePreview(_ s: RowSwitch) {
        var flipped = NudgeSettings()
        flipped[keyPath: s.key].toggle()
        let before = preview(NudgeSettings())
        let after = preview(flipped)
        #expect(before != after, "\(s) changed nothing: \(after.write("switch-\(s)"))")
        #expect(preview(NudgeSettings()) == before, "\(s) back off didn't restore the defaults")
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
