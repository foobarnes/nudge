import Foundation
import Testing
@testable import NudgeCore

struct AuthoredNotificationPlannerTests {
    private let now = Date(timeIntervalSince1970: 1_797_526_800) // Thursday, 17:00 UTC
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private var defaults: NudgeSettings {
        var settings = NudgeSettings()
        settings.trackAuthored = true
        settings.workHours = WorkHoursConfig(weekdays: [2, 3, 4, 5, 6], startMinute: 9 * 60, endMinute: 18 * 60)
        return settings
    }

    @Test(arguments: AuthoredEvent.allCases, AlertLevel.allCases)
    func eachEventRespectsItsAlertChoice(event: AuthoredEvent, level: AlertLevel) {
        let (stage, title): (Stage, String) = switch event {
        case .checksFailed: (.failing, "2 checks failed")
        case .changesRequested: (.changes, "alice requested changes")
        case .comments: (.comments, "alice left 3 comments")
        case .conflict: (.conflict, "Conflicts with main")
        case .ready: (.ready, "Ready to merge")
        case .noReviewer: (.noReviewer, "Nobody is reviewing")
        case .approvalProgress: (.partial, "alice approved")
        case .merged: (.merged, "Merged")
        }
        var settings = defaults
        settings.authoredAlerts[event] = level
        var planner = AuthoredNotificationPlanner()
        _ = planner.ingest([pr(.inReview)], at: now, settings: settings, calendar: calendar)
        let result = planner.ingest([pr(stage)], at: now, settings: settings, calendar: calendar)
        #expect(result.cueIDs == (level == .off ? [] : ["pr-1"]))
        #expect(result.banners.map(\.title) == (level == .banner ? [title] : []))
        if level == .banner {
            let detail: String? = switch event {
            case .checksFailed: "lint, test"
            case .changesRequested, .comments: "“First line”"
            case .conflict: "4 files"
            case .ready: "Approved by alice · 14 checks passed"
            default: nil
            }
            #expect(result.banners.first?.body == "acme/api#1 · PR 1" + (detail.map { "\n" + $0 } ?? ""))
        }
        let unchanged = planner.ingest([pr(stage)], at: now, settings: settings, calendar: calendar)
        #expect(unchanged.cueIDs.isEmpty && unchanged.banners.isEmpty)
    }

    @Test func hiddenAndSilentFollowRepoOverridesWithoutAffectingReviews() {
        var settings = defaults
        settings.orgRules["acme"] = .hidden // Applies only to review requests.
        settings.authoredOrgRules["ACME"] = .hidden
        var planner = AuthoredNotificationPlanner()
        _ = planner.ingest([], at: now, settings: settings, calendar: calendar)
        let hidden = planner.ingest([pr(.failing)], at: now, settings: settings, calendar: calendar)
        #expect(hidden.cueIDs.isEmpty && hidden.banners.isEmpty)
        settings.authoredRepoRules["acme/api"] = .silent
        let silent = planner.ingest([pr(.changes)], at: now, settings: settings, calendar: calendar)
        #expect(silent.cueIDs == ["pr-1"] && silent.banners.isEmpty)
        settings.authoredRepoRules["acme/api"] = .notify
        let notify = planner.ingest([pr(.ready)], at: now, settings: settings, calendar: calendar)
        #expect(notify.banners.map(\.title) == ["Ready to merge"])
    }

    @Test func combiningOrdersUrgentPRsAndCarriesAllTargets() {
        var settings = defaults
        var planner = AuthoredNotificationPlanner()
        _ = planner.ingest([], at: now, settings: settings, calendar: calendar)
        let combined = planner.ingest([pr(.ready, 3), pr(.failing), pr(.changes, 2)], at: now,
                                      settings: settings, calendar: calendar)
        #expect(combined.banners.map(\.title) == ["3 of your PRs need you"])
        #expect(combined.banners.first?.body == "Checks failed on #1 · changes requested on #2 · #3 is ready to merge")
        #expect(combined.banners.first?.authoredStages == ["pr-1": .failing, "pr-2": .changes, "pr-3": .ready])
        settings.combineAuthoredUpdates = false
        _ = planner.ingest([], at: now, settings: settings, calendar: calendar)
        let separate = planner.ingest([pr(.ready, 3), pr(.failing)], at: now, settings: settings, calendar: calendar)
        #expect(separate.banners.map(\.rowID) == ["pr-1", "pr-3"])
        #expect(separate.banners.first?.body == "acme/api#1 · PR 1\nlint, test")
    }

    @Test func offHoursUpdatesWaitAndRemindersCountOnlyWorkTime() {
        let settings = defaults
        let evening = now.addingTimeInterval(2 * 3600)
        let morning = now.addingTimeInterval(16 * 3600)
        var planner = AuthoredNotificationPlanner()
        _ = planner.ingest([pr(.inReview)], at: now, settings: settings, calendar: calendar)
        let offHours = planner.ingest([pr(.failing)], at: evening, settings: settings, calendar: calendar)
        #expect(offHours.cueIDs.isEmpty && offHours.banners.isEmpty)
        #expect(planner.tick(at: morning, settings: settings, calendar: calendar).banners.map(\.title) == ["2 checks failed"])
        #expect(planner.tick(at: morning.addingTimeInterval(7 * 3600), settings: settings, calendar: calendar).banners.isEmpty)
        let due = morning.addingTimeInterval(8 * 3600)
        #expect(planner.tick(at: due, settings: settings, calendar: calendar).banners.map(\.title) == ["Still your move · 8h of work time"])
        #expect(planner.tick(at: due, settings: settings, calendar: calendar).banners.isEmpty)
        let monday = due.addingTimeInterval(3 * 86_400 - 3600)
        #expect(planner.tick(at: monday, settings: settings, calendar: calendar).banners.map(\.title) == ["Still your move · 8h of work time"])
    }

    @Test func noReviewerWaitsOneHourAfterOpening() {
        let settings = defaults
        var planner = AuthoredNotificationPlanner()
        let opened = pr(.noReviewer, createdAt: now.addingTimeInterval(-1800))
        let first = planner.ingest([opened], at: now, settings: settings, calendar: calendar)
        #expect(first.cueIDs.isEmpty)
        let due = planner.tick(at: now.addingTimeInterval(1800), settings: settings, calendar: calendar)
        #expect(due.cueIDs == [opened.id] && due.banners.isEmpty)
    }

    @MainActor @Test func muteAndSnoozeSuppressCountsAndMuteEndsAtStageChange() throws {
        let controller = NudgeController(state: NudgeState(), store: Store(defaults: freshDefaults()),
                                         source: .fixture(fixtureURL("zero-prs.json")), now: { now }, calendar: calendar)
        controller.updateSettings { $0 = defaults }
        var posted: [PlannedNotification] = []
        controller.onNotify = { posted.append($0) }
        func sync(_ stage: Stage, viewer: String = "octocat", complete: Bool = true) {
            controller.apply(.synced(SyncResult(snapshot: SyncSnapshot(prs: [], isComplete: true, fetchedAt: now,
                authored: [pr(stage)], authoredIsComplete: complete), viewer: viewer, orgs: [], capped: false, notice: nil)))
        }
        sync(.failing)
        let row = try #require(controller.state.authoredNeedsYou.first)
        controller.mute(row)
        sync(.failing)
        #expect(controller.state.authoredNeedsYou.isEmpty)
        #expect(controller.state.authoredWaiting.map(\.id) == [row.id])
        #expect(posted.isEmpty)
        sync(.changes, complete: false)
        #expect(posted.isEmpty)
        sync(.changes)
        #expect(controller.state.authoredNeedsYou.map(\.id) == [row.id])
        #expect(posted.map(\.title) == ["alice requested changes"])
        #expect(controller.state.newAuthoredIDs == [row.id])
        controller.snoozeAuthored(try #require(controller.state.authoredNeedsYou.first), .minutes(60))
        sync(.ready)
        #expect(controller.state.authoredNeedsYou.isEmpty)
        #expect(controller.state.newAuthoredIDs.isEmpty)
        #expect(posted.count == 1)
        sync(.ready, viewer: "another-viewer")
        #expect(controller.state.authoredNeedsYou.map(\.id) == [row.id])
        #expect(posted.count == 1, "A new account seeds independently")
    }

    @MainActor @Test func authoredBannerActionsUseOnlyMatchingCurrentRows() {
        let row = AuthoredRow(pr: pr(.ready))
        let suppressed = AuthoredRow(pr: pr(.ready), isMuted: true)
        let stale = AuthoredRow(pr: pr(.inReview))
        var log: [String] = []
        var intents = NudgeIntents(startReview: { _, _ in Issue.record("Routed into the review lane") })
        intents.mute = { log.append("mute \($0.id)") }
        intents.runFix = { row, action in log.append("fix \(row.id)"); #expect(action == nil) }
        intents.snoozeAuthored = { row, option in
            #expect(row.id == "pr-1")
            switch option {
            case .minutes(60): log.append("snooze hour")
            case .untilTomorrow: log.append("snooze tomorrow")
            default: Issue.record("Unexpected snooze: \(option)")
            }
        }
        let stages = [row.id: Stage.ready]
        for action in [AuthoredBanner.Action.mute, .runActions, .snooze1h, .snoozeTomorrow] {
            action.perform(rowID: row.id, stages: stages, rows: [stale], intents: intents)
            action.perform(rowID: row.id, stages: stages, rows: [suppressed], intents: intents)
            action.perform(rowID: row.id, stages: stages, rows: [row], intents: intents)
        }
        #expect(log == ["mute pr-1", "fix pr-1", "snooze hour", "snooze tomorrow"])
    }

    @MainActor @Test func deliveredAuthoredBannersReconcileOnlyAgainstKnownTargets() throws {
        let controller = NudgeController(state: NudgeState(), store: Store(defaults: freshDefaults()),
            source: .fixture(fixtureURL("zero-prs.json")), now: { now }, calendar: calendar)
        controller.updateSettings { $0 = defaults }
        func sync(_ prs: [AuthoredPR], complete: Bool, capped: Bool = false, reviewsComplete: Bool = true) {
            let snapshot = SyncSnapshot(prs: [], isComplete: reviewsComplete, fetchedAt: now, authored: prs,
                                        authoredIsComplete: complete, authoredCappedIDs: capped ? Set(prs.map(\.id)) : nil,
                                        authoredFetchedAt: now)
            controller.apply(.synced(SyncResult(snapshot: snapshot, viewer: "octocat", orgs: [], capped: false, notice: nil)))
        }
        let combined: [String: Stage] = ["pr-1": .ready, "pr-2": .changes]
        let missing: [String: Stage] = ["pr-2": .changes]
        let ready = pr(.ready)
        let waiting = pr(.inReview)
        let changes = pr(.changes, 2)
        sync([ready, changes], complete: true)
        #expect(AuthoredBanner.reconciliation(in: controller.state)?.shouldRemove(targets: combined) == false)
        sync([ready], complete: true)
        #expect(AuthoredBanner.reconciliation(in: controller.state)?.shouldRemove(targets: combined) == true)

        sync([ready], complete: false, capped: true, reviewsComplete: false)
        #expect(AuthoredBanner.reconciliation(in: controller.state)?.shouldRemove(targets: combined) == false)
        sync([waiting], complete: false, capped: true)
        #expect(AuthoredBanner.reconciliation(in: controller.state)?.shouldRemove(targets: combined) == true)
        #expect(AuthoredBanner.reconciliation(in: controller.state)?.shouldRemove(targets: missing) == false)
        sync([ready], complete: false, capped: true)
        controller.mute(try #require(controller.state.authoredRows.first))
        #expect(AuthoredBanner.reconciliation(in: controller.state)?.shouldRemove(targets: combined) == true)

        sync([waiting], complete: false)
        #expect(AuthoredBanner.reconciliation(in: controller.state) == nil)
        sync([waiting], complete: false, capped: true)
        controller.apply(.failed(.offline))
        #expect(AuthoredBanner.reconciliation(in: controller.state) == nil)

        sync([ready, changes], complete: true)
        #expect(AuthoredBanner.reconciliation(in: controller.state)?.shouldRemove(targets: combined) == false)
        controller.updateSettings { $0.authoredRepoRules[ready.repo] = .silent }
        #expect(AuthoredBanner.reconciliation(in: controller.state)?.shouldRemove(targets: combined) == true)
        sync([ready], complete: false, capped: true)
        controller.updateSettings { $0.authoredRepoRules[ready.repo] = .hidden }
        #expect(controller.state.authoredRows.isEmpty)
        #expect(AuthoredBanner.reconciliation(in: controller.state)?.shouldRemove(targets: combined) == true)
        #expect(AuthoredBanner.reconciliation(in: controller.state)?.shouldRemove(targets: missing) == false)
        controller.updateSettings { $0.trackAuthored = false }
        #expect(AuthoredBanner.reconciliation(in: controller.state)?.shouldRemove(targets: combined) == true)
    }

    @MainActor @Test func authoredMuteSurvivesRestartUntilTheStageChanges() throws {
        let store = Store(defaults: freshDefaults())
        store.save(defaults)
        func controller() -> NudgeController {
            NudgeController(state: NudgeState(), store: store, source: .fixture(fixtureURL("zero-prs.json")),
                            now: { now }, calendar: calendar)
        }
        func sync(_ controller: NudgeController, _ stage: Stage, viewer: String = "octocat") {
            controller.apply(.synced(SyncResult(snapshot: SyncSnapshot(prs: [], isComplete: true, fetchedAt: now,
                authored: [pr(stage)]), viewer: viewer, orgs: [], capped: false, notice: nil)))
        }
        let first = controller()
        sync(first, .failing)
        first.mute(try #require(first.state.authoredNeedsYou.first))
        let relaunched = controller()
        sync(relaunched, .failing)
        #expect(relaunched.state.authoredNeedsYou.isEmpty)
        #expect(relaunched.state.authoredWaiting.first?.isSuppressed == true)
        sync(relaunched, .changes)
        let changed = try #require(relaunched.state.authoredNeedsYou.first)
        #expect(changed.pr.stage == .changes)
        let next = controller()
        sync(next, .failing)
        #expect(next.state.authoredNeedsYou.first?.pr.stage == .failing, "An expired mute does not revive on restart")
        sync(next, .changes)
        next.mute(try #require(next.state.authoredNeedsYou.first))
        sync(next, .changes, viewer: "another-viewer")
        #expect(next.state.authoredNeedsYou.first?.id == changed.id)
        sync(next, .changes)
        #expect(next.state.authoredNeedsYou.first?.id == changed.id, "Switching back doesn't bring mutes back")
    }

    @Test func inlineOnlyReviewBannerKeepsTheTotalAndQuotesTheFirstInlineComment() throws {
        let data = try Data(contentsOf: fixtureURL("authored-stages.json"))
        let fixture = try #require(JSONSerialization.jsonObject(with: data) as? [String: JSON])
        let base = try #require(fixture["base"])
        let overrides = try #require(fixture["inlineOnlyComments"])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let node = try decoder.decode(AuthoredNode.self, from: JSONSerialization.data(withJSONObject:
            base.merging(overrides) { _, value in value }))
        let authored = StageResolver.resolve(node, viewer: "octocat", now: now)
        #expect(authored.stage == .comments)
        #expect(authored.commentCount == 3)
        #expect(authored.latestFeedback == nil, "The body-based feedback field does not take inline text")
        #expect(GitHubClient.authoredQuery.contains("comments(first: 1)"))
        var planner = AuthoredNotificationPlanner()
        _ = planner.ingest([], at: now, settings: defaults, calendar: calendar)
        let result = planner.ingest([authored], at: now, settings: defaults, calendar: calendar)
        #expect(result.banners.first?.title == "carmen left 3 comments")
        #expect(result.banners.first?.body == "tinyparse/tinyparse#512 · Handle CRLF line endings in the tokenizer\n“Use <escaped> text here.”")
    }

    @Test func bannersCreditOnlyTheReviewerWhoGaveTheVerdict() throws {
        let data = try Data(contentsOf: fixtureURL("authored-stages.json"))
        let fixture = try #require(JSONSerialization.jsonObject(with: data) as? [String: JSON])
        let base = try #require(fixture["base"])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for requestedChanges in [true, false] {
            var json = base
            json["latestReviews"] = ["nodes": [
                ["author": ["login": "alice"], "state": requestedChanges ? "CHANGES_REQUESTED" : "COMMENTED",
                 "submittedAt": "2026-12-17T14:20:00Z", "bodyText": "This one blocks.", "comments": ["totalCount": 2]],
                ["author": ["login": "bob"], "state": "COMMENTED", "submittedAt": "2026-12-17T14:30:00Z",
                 "bodyText": "Small nit.", "comments": ["totalCount": 3]]
            ] as [JSON]]
            let node = try decoder.decode(AuthoredNode.self, from: JSONSerialization.data(withJSONObject: json))
            let authored = StageResolver.resolve(node, viewer: "octocat", now: now)
            var planner = AuthoredNotificationPlanner()
            _ = planner.ingest([], at: now, settings: defaults, calendar: calendar)
            let result = planner.ingest([authored], at: now, settings: defaults, calendar: calendar)
            let banner = try #require(result.banners.first)
            if requestedChanges {
                #expect(banner.title == "alice requested changes")
                #expect(banner.body.hasSuffix("“This one blocks.”"))
            } else {
                #expect(authored.commentCount == 5)
                #expect(banner.title == "bob left 3 comments")
                #expect(banner.body.hasSuffix("“Small nit.”"))
            }
        }
    }

    @Test func pillOnlyRemindersNeverPostBanners() {
        var settings = defaults
        settings.authoredAlerts[.checksFailed] = .pill
        settings.authoredReminder = 60
        var planner = AuthoredNotificationPlanner()
        _ = planner.ingest([pr(.failing)], at: now, settings: settings, calendar: calendar)
        let due = planner.tick(at: now.addingTimeInterval(60), settings: settings, calendar: calendar)
        #expect(due.banners.isEmpty)
        #expect(due.cueIDs == ["pr-1"])
    }

    @Test func oneBannerCombinesOptedInProgressWithYourMoveUpdates() {
        var settings = defaults
        settings.authoredAlerts[.approvalProgress] = .banner
        settings.authoredAlerts[.merged] = .banner
        var planner = AuthoredNotificationPlanner()
        _ = planner.ingest([], at: now, settings: settings, calendar: calendar)
        let updates = planner.ingest([pr(.partial, 2), pr(.merged, 3), pr(.failing)], at: now,
                                     settings: settings, calendar: calendar)
        #expect(updates.banners.count == 1)
        #expect(updates.banners.first?.title == "Updates on 3 of your PRs")
        #expect(updates.banners.first?.body == "Checks failed on #1 · #2 approved · #3 merged")
        #expect(updates.banners.first?.authoredStages.count == 3)
    }

    @Test func dismissedApprovalDoesNotResurfaceWhenWorkResumes() {
        var settings = defaults
        settings.authoredAlerts[.approvalProgress] = .banner
        let evening = now.addingTimeInterval(2 * 3600)
        var planner = AuthoredNotificationPlanner()
        let first = pr(.partial)
        _ = planner.ingest([first], at: now, settings: settings, calendar: calendar)
        _ = planner.ingest([pr(.partial, approvers: ["alice", "bob"])], at: evening, settings: settings, calendar: calendar)
        _ = planner.ingest([first], at: evening.addingTimeInterval(60), settings: settings, calendar: calendar)
        let morning = planner.tick(at: now.addingTimeInterval(16 * 3600), settings: settings, calendar: calendar)
        #expect(morning.banners.isEmpty && morning.cueIDs.isEmpty)
    }

    @MainActor @Test func wakeWaitsForFreshAuthoredStateBeforeReleasingQueuedEvents() {
        let clock = TestClock(now)
        let controller = NudgeController(state: NudgeState(), store: Store(defaults: freshDefaults()),
            source: .fixture(fixtureURL("zero-prs.json")), now: { clock.now }, calendar: calendar)
        controller.updateSettings { $0 = defaults }
        var posted: [PlannedNotification] = []
        controller.onNotify = { posted.append($0) }
        func sync(_ stage: Stage, authoredFetchedAt: Date? = nil) {
            let snapshot = SyncSnapshot(prs: [], isComplete: true, fetchedAt: clock.now, authored: [pr(stage)],
                                        authoredIsComplete: true, authoredCappedIDs: nil,
                                        authoredFetchedAt: authoredFetchedAt ?? clock.now)
            controller.apply(.synced(SyncResult(snapshot: snapshot, viewer: "octocat", orgs: [], capped: false, notice: nil)))
        }
        sync(.inReview)
        clock.advance(2 * 3600)
        sync(.failing)
        let evening = clock.now
        clock.advance(14 * 3600)
        controller.handleWake()
        controller.tick()
        #expect(posted.isEmpty)
        sync(.failing, authoredFetchedAt: evening)
        #expect(posted.isEmpty)
        sync(.inReview)
        #expect(posted.isEmpty)
        sync(.ready)
        #expect(posted.map(\.title) == ["Ready to merge"])
    }

    @MainActor @Test(arguments: [false, true])
    func snoozedAuthoredRowStaysReachableUntilExpiry(showWaiting: Bool) throws {
        let store = Store(defaults: freshDefaults())
        let clock = TestClock(now)
        let state = NudgeState()
        let controller = NudgeController(state: state, store: store, source: .fixture(fixtureURL("zero-prs.json")),
                                         now: { clock.now }, calendar: calendar)
        controller.updateSettings { $0 = defaults; $0.showWaitingOnOthers = showWaiting }
        let snapshot = SyncSnapshot(prs: [], isComplete: true, fetchedAt: now, authored: [pr(.failing), pr(.inReview, 2)])
        controller.apply(.synced(SyncResult(snapshot: snapshot, viewer: "octocat", orgs: [], capped: false, notice: nil)))
        let row = try #require(state.authoredNeedsYou.first)
        controller.snoozeAuthored(row, .minutes(60))
        #expect(state.waitingOnYouCount == 0)
        for filter in [ListFilterMode.all, .mine] {
            state.listFilter = filter
            #expect(state.listSections.map(\.kind) == (showWaiting ? [.snoozed, .waitingOnOthers] : [.snoozed]))
            #expect(state.listEntries.map(\.prID) == (showWaiting ? [row.id, "pr-2"] : [row.id]))
            #expect(state.listedAuthoredCount == state.listEntries.count)
        }
        state.listFilter = .review
        #expect(state.listEntries.isEmpty)
        state.listFilter = .mine
        controller.updateSettings { $0.filters = [ListFilter(lane: .authored, field: .title, value: "PR 1")] }
        #expect(!state.listEntries.contains { $0.prID == row.id })
        controller.updateSettings { $0.filters = [] }
        #expect(state.listEntries.first?.prID == row.id)
        clock.advance(3600)
        controller.tick()
        #expect(state.authoredNeedsYou.map(\.id) == [row.id])
        #expect(state.newAuthoredIDs.isEmpty)
        #expect(store.loadAuthoredSuppression(login: "octocat").snoozes?[row.id] == nil)
    }

    @MainActor @Test(arguments: [false, true])
    func unsnoozeClearsOnlyTheCurrentDeadlineAndKeepsMute(muted: Bool) throws {
        let store = Store(defaults: freshDefaults())
        let state = NudgeState()
        let controller = NudgeController(state: state, store: store, source: .fixture(fixtureURL("zero-prs.json")),
                                         now: { now }, calendar: calendar)
        controller.updateSettings { $0 = defaults; $0.showWaitingOnOthers = false }
        var posted: [PlannedNotification] = []
        controller.onNotify = { posted.append($0) }
        func sync(_ stage: Stage) {
            let snapshot = SyncSnapshot(prs: [], isComplete: true, fetchedAt: now, authored: [pr(stage)])
            controller.apply(.synced(SyncResult(snapshot: snapshot, viewer: "octocat", orgs: [], capped: false, notice: nil)))
        }
        sync(.failing)
        let row = try #require(state.authoredNeedsYou.first)
        controller.snoozeAuthored(row, .minutes(60))
        let original = try #require(state.authoredSnoozed.first)
        controller.snoozeAuthored(original, .minutes(30))
        controller.unsnoozeAuthored(original)
        sync(.ready)
        let current = try #require(state.listEntries.first?.authored)
        #expect(current.snoozedUntil == now.addingTimeInterval(1800))
        #expect(current.isSuppressed && !current.isMuted)
        if muted { controller.mute(current) }
        controller.unsnoozeAuthored(current)
        sync(.ready)
        #expect(state.authoredSnoozed.isEmpty)
        #expect(state.authoredRows.first?.isMuted == muted)
        #expect(state.waitingOnYouCount == (muted ? 0 : 1))
        #expect(state.listEntries.count == (muted ? 0 : 1))
        #expect(store.loadAuthoredSuppression(login: "octocat").snoozes?[row.id] == nil)
        #expect(state.newAuthoredIDs.isEmpty && posted.isEmpty)
    }

    @MainActor @Test func snoozeSurvivesRelaunchAndExpiresAtItsOriginalDeadline() throws {
        let store = Store(defaults: freshDefaults())
        store.save(defaults)
        let clock = TestClock(now)
        func launch(viewer: String = "octocat") -> NudgeController {
            let controller = NudgeController(state: NudgeState(), store: store, source: .fixture(fixtureURL("zero-prs.json")),
                                             now: { clock.now }, calendar: calendar)
            controller.apply(.synced(SyncResult(snapshot: SyncSnapshot(prs: [], isComplete: true, fetchedAt: clock.now,
                authored: [pr(.failing)]), viewer: viewer, orgs: [], capped: false, notice: nil)))
            return controller
        }
        let first = launch()
        first.snoozeAuthored(try #require(first.state.authoredNeedsYou.first), .minutes(60))
        clock.advance(3599)
        let relaunched = launch()
        #expect(relaunched.state.authoredNeedsYou.isEmpty)
        clock.advance(1)
        relaunched.tick()
        let current = try #require(relaunched.state.authoredNeedsYou.first)
        relaunched.snoozeAuthored(current, .minutes(60))
        #expect(launch(viewer: "another-viewer").state.authoredNeedsYou.count == 1)
        #expect(launch().state.authoredNeedsYou.count == 1)
    }

    @MainActor @Test func filtersSuppressAuthoredBannersAndCuesWithoutResettingStagesOrMutes() throws {
        let controller = NudgeController(state: NudgeState(), store: Store(defaults: freshDefaults()),
            source: .fixture(fixtureURL("zero-prs.json")), now: { now }, calendar: calendar)
        controller.updateSettings { $0 = defaults }
        var posted: [PlannedNotification] = []
        controller.onNotify = { posted.append($0) }
        let rule = ListFilter(lane: .authored, field: .title, value: "PR 1")
        func sync(_ stage: Stage) {
            controller.apply(.synced(SyncResult(snapshot: SyncSnapshot(prs: [], isComplete: true, fetchedAt: now,
                authored: [pr(stage)]), viewer: "octocat", orgs: [], capped: false, notice: nil)))
        }

        sync(.inReview)
        sync(.failing)
        #expect(posted.count == 1)
        #expect(controller.state.newAuthoredIDs == ["pr-1"])
        controller.updateSettings { $0.filters = [rule] }
        #expect(controller.state.newAuthoredIDs.isEmpty)
        #expect(controller.state.authoredRows.isEmpty)
        controller.updateSettings { $0.filters = [] }
        #expect(controller.state.authoredNeedsYou.count == 1)
        #expect(posted.count == 1)
        controller.mute(try #require(controller.state.authoredNeedsYou.first))

        controller.updateSettings { $0.filters = [rule] }
        sync(.failing)
        controller.updateSettings { $0.filters = [] }
        #expect(controller.state.authoredWaiting.first?.isSuppressed == true)
        controller.updateSettings { $0.filters = [rule] }
        sync(.changes)
        controller.updateSettings { $0.filters = [] }
        sync(.changes)
        #expect(controller.state.authoredNeedsYou.first?.pr.stage == .changes)
        #expect(controller.state.newAuthoredIDs.isEmpty)
        #expect(posted.count == 1)

        sync(.ready)
        #expect(posted.map(\.title).last == "Ready to merge")
        #expect(posted.count == 2)
        #expect(controller.state.newAuthoredIDs == ["pr-1"])
    }

    @MainActor @Test func ruleEditsMatchOmittedAuthoredPRsDuringCappedAndFailedSyncs() throws {
        let controller = NudgeController(state: NudgeState(), store: Store(defaults: freshDefaults()),
            source: .fixture(fixtureURL("zero-prs.json")), now: { now }, calendar: calendar)
        controller.updateSettings { $0 = defaults }
        func sync(_ prs: [AuthoredPR], capped: Bool = false) {
            let snapshot = SyncSnapshot(prs: [], isComplete: true, fetchedAt: now, authored: prs,
                authoredIsComplete: !capped, authoredCappedIDs: capped ? Set(prs.map(\.id)) : nil, authoredFetchedAt: now)
            controller.apply(.synced(SyncResult(snapshot: snapshot, viewer: "octocat", orgs: [], capped: false, notice: nil)))
        }
        let matched = ["pr-1": Stage.ready]
        let combined = ["pr-1": Stage.ready, "pr-3": .ready]
        let omitted = ["pr-3": Stage.ready]
        let draft = ["pr-2": Stage.ready]
        let rule = ListFilter(lane: .authored, field: .title, value: "PR 1")
        sync([pr(.ready), pr(.ready, 2), pr(.ready, 3)])
        sync([pr(.draft, 2)], capped: true)
        let capped = try #require(AuthoredBanner.reconciliation(in: controller.state))
        #expect(capped.shouldRemove(targets: draft))
        #expect(!capped.shouldRemove(targets: matched))
        controller.updateSettings { $0.filters = [rule] }
        let filtered = try #require(AuthoredBanner.reconciliation(in: controller.state))
        #expect(filtered.matchesFilter(targets: combined))
        #expect(filtered.shouldRemove(targets: combined))
        #expect(!filtered.shouldRemove(targets: omitted))

        controller.apply(.failed(.offline))
        let failed = try #require(AuthoredBanner.reconciliation(in: controller.state))
        #expect(failed.matchesFilter(targets: matched))
        #expect(failed.shouldRemove(targets: matched))
        #expect(!failed.shouldRemove(targets: draft))
        controller.updateSettings { $0.filters = [] }
        #expect(AuthoredBanner.reconciliation(in: controller.state) == nil)
        controller.updateSettings { $0.filters = [rule] }
        #expect(AuthoredBanner.reconciliation(in: controller.state)?.matchesFilter(targets: matched) == true)
        sync([pr(.draft, 2)])
        #expect(AuthoredBanner.reconciliation(in: controller.state)?.matchesFilter(targets: matched) == false)
    }

    @Test func excludedAuthoredEpisodesDropQueuedEventsAndSkipReminderDelivery() {
        var settings = defaults
        settings.authoredReminder = 30 * 60
        let afterHours = now.addingTimeInterval(2 * 3600)
        let morning = now.addingTimeInterval(16 * 3600)
        let due = morning.addingTimeInterval(3600)
        var planner = AuthoredNotificationPlanner()
        _ = planner.ingest([pr(.inReview)], at: now, settings: settings, calendar: calendar)
        _ = planner.ingest([pr(.failing)], at: afterHours, settings: settings, calendar: calendar)
        planner.setExclusions(["pr-1"])
        planner.setExclusions([])
        let revealed = planner.tick(at: morning, settings: settings, calendar: calendar)
        #expect(revealed.banners.isEmpty)
        #expect(revealed.cueIDs.isEmpty)
        planner.setExclusions(["pr-1"])
        let hidden = planner.tick(at: due, settings: settings, calendar: calendar)
        #expect(hidden.banners.isEmpty)
        #expect(hidden.cueIDs.isEmpty)
        planner.setExclusions([])
        let reminder = planner.tick(at: due, settings: settings, calendar: calendar)
        #expect(reminder.banners.count == 1)
        #expect(reminder.banners.first?.title.hasPrefix("Still your move") == true)
        #expect(reminder.cueIDs == ["pr-1"])
    }

    private func pr(_ stage: Stage, _ number: Int = 1, createdAt: Date? = nil,
                    approvers: [String] = ["alice"]) -> AuthoredPR {
        AuthoredPR(prID: "pr-\(number)", repo: "acme/api", title: "PR \(number)", headRef: "feature",
                   baseRef: "main", number: number, url: URL(string: "https://github.com/acme/api/pull/\(number)")!,
                   createdAt: createdAt ?? now.addingTimeInterval(-7200), stage: stage, stageSince: now,
                   reviewers: stage == .inReview ? [] : approvers.map { ReviewerState(login: $0, verdict: .approved) },
                   failingChecks: ["lint", "test"], checkCounts: CheckCounts(failed: 2, total: 14), commentCount: 3,
                   latestFeedback: "First line\nsecond line", feedbackAuthor: "alice",
                   diff: DiffStat(additions: 8, deletions: 1, files: 4),
                   notificationReview: .init(author: "alice", excerpt: "First line", inlineCommentCount: 3))
    }
}
