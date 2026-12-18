import Foundation
@testable import NudgeCore
import Testing

@Suite struct SettingsMigrationTests {
    @Test func decodesReviewOnlySettingsAndRoundTripsNewFields() throws {
        let data = try Data(contentsOf: fixtureURL("review-only-settings.json"))
        let decoder = JSONDecoder()
        var settings = try decoder.decode(NudgeSettings.self, from: data)
        #expect(settings.displayMode == .widgetAlways)
        #expect(settings.orgRules == ["acme": .silent])
        #expect(settings.actions.map(\.runOn) == [[.startReview], []])
        #expect(settings.actions.allSatisfy { $0.fixWhen == [.changes, .failing, .comments] })
        #expect(settings.trackAuthored)
        #expect(!settings.includeDrafts)
        #expect(settings.listOpensOn == .all)
        #expect(settings.placeAuthored == .mixed)
        #expect(settings.showWaitingOnOthers)
        #expect(settings.authoredDetail == .checksAndAge)
        #expect(settings.filters.isEmpty)
        #expect(settings.pillLayout == .sideBySide)
        #expect(settings.menuBarCount == .split)
        #expect(settings.authoredAlerts == [
            .checksFailed: .banner, .changesRequested: .banner, .comments: .banner, .conflict: .banner,
            .ready: .banner, .noReviewer: .pill, .approvalProgress: .off, .merged: .pill
        ])
        #expect(settings.combineAuthoredUpdates)
        #expect(settings.authoredReminder == 8 * 3600)
        #expect(!settings.allowMergeFromBanners)
        #expect(settings.authoredOrgRules.isEmpty && settings.authoredRepoRules.isEmpty)

        settings.actions[0].runOn = [.startReview, .fixMyPR]
        settings.actions[0].runOnStart = false
        settings.actions[0].fixWhen = [.conflict]
        settings.filters = [ListFilter(lane: .authored, field: .label, value: "wip")]
        settings.authoredAlerts[.ready] = .off
        settings.authoredOrgRules["acme"] = .hidden
        let encoded = try JSONEncoder().encode(settings)
        let reloaded = try decoder.decode(NudgeSettings.self, from: encoded)
        #expect(reloaded == settings)
        #expect(reloaded.actions[0].runOn == [.fixMyPR])
        #expect(!String(decoding: encoded, as: UTF8.self).contains("runOnStart"))
    }

    @Test func preservesExplicitAuthoredTrackingOptOut() throws {
        let data = Data(#"{"trackAuthored": false}"#.utf8)
        let settings = try JSONDecoder().decode(NudgeSettings.self, from: data)
        #expect(!settings.trackAuthored)
    }

    @Test func unknownChoicesKeepKnownSettings() throws {
        let data = Data("""
        {
          "trackAuthored": true, "listOpensOn": "future", "placeAuthored": "before", "pillLayout": "future",
          "menuBarCount": "future", "authoredDetail": "future",
          "authoredAlerts": {"ready":"off", "comments":"future", "anotherEvent":"banner"},
          "authoredOrgRules": {"acme":"silent", "widgets-inc":"future"},
          "actions": [{"id":"D7260393-7D30-4ECF-B529-D7C1EB08CD8D", "name":"Fix", "symbol":"play",
                       "kind":"terminal", "template":"review-tool {url}", "repeatCount":1,
                       "runOnStart":true, "runOn":["fixMyPR","future"], "fixWhen":["conflict","future"]}]
        }
        """.utf8)
        let settings = try JSONDecoder().decode(NudgeSettings.self, from: data)
        #expect(settings.trackAuthored)
        #expect(settings.listOpensOn == .all)
        #expect(settings.placeAuthored == .before)
        #expect(settings.pillLayout == .sideBySide)
        #expect(settings.menuBarCount == .split)
        #expect(settings.authoredDetail == .checksAndAge)
        #expect(settings.authoredAlerts[.ready] == .off)
        #expect(settings.authoredAlerts[.comments] == .banner)
        #expect(settings.authoredOrgRules == ["acme": .silent])
        #expect(settings.actions.first?.runOn == [.fixMyPR])
        #expect(settings.actions.first?.fixWhen == [.conflict])
    }
}
