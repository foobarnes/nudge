import Foundation
@testable import NudgeCore
import Synchronization
import Testing

@Suite struct SyncEngineTests {
    final class Updates: Sendable {
        private let value = Mutex<[SyncUpdate]>([])
        var all: [SyncUpdate] { value.withLock { $0 } }
        func append(_ update: SyncUpdate) { value.withLock { $0.append(update) } }
        var viewers: [String] {
            all.compactMap { if case let .synced(r) = $0 { r.viewer } else { nil } }
        }
        var errors: [SyncError] {
            all.compactMap { if case let .failed(e) = $0 { e } else { nil } }
        }
    }

    let clock = TestClock(iso("2026-01-05T15:00:00Z"))
    let updates = Updates()
    static func pr() -> JSON {
        prJSON(reviewers: [team("acme", "backend")],
               events: [requested("RRE_t", "2026-01-05T10:00:00Z", team("acme", "backend"))])
    }

    func engine(tokens: FakeTokens = FakeTokens(), authored: Bool = false, _ handler: @escaping FakeTransport.Handler)
        -> (SyncEngine, FakeTransport) {
        let transport = FakeTransport(handler)
        let clock = clock, updates = updates
        let engine = SyncEngine(tokens: tokens, client: GitHubClient(transport: transport, now: { clock.now }),
                                now: { clock.now }, trackAuthored: { authored },
                                deliver: { updates.append($0) })
        return (engine, transport)
    }

    func ok(viewer: String = "octocat") -> FakeTransport.Handler {
        return { op, _, _ in
            op == "Waiting" ? .data(waitingPage(viewer: viewer, nodes: [Self.pr()])) : .data(teamsPage([("acme", ["backend"])]))
        }
    }

    @Test func resolvesTeamRequestsWithTeamCache() async throws {
        let (engine, transport) = engine(ok())
        await engine.trigger(.launch)
        guard case let .synced(result) = try #require(updates.all.first) else { Issue.record("no sync"); return }
        #expect(result.snapshot.prs.map(\.via) == [.team(org: "acme", slug: "backend")])
        #expect(result.snapshot.isComplete)
        #expect(await transport.count("Authored") == 0)
        #expect(result.snapshot.fetchedAt == clock.now)
        #expect(result.orgs == ["acme"])

        clock.advance(60)
        await engine.trigger(.timer)
        #expect(await transport.count("Teams") == 1, "cached within the hour")
        clock.advance(3600)
        await engine.trigger(.timer)
        #expect(await transport.count("Teams") == 2, "refreshed hourly")
    }

    @Test func authoredFailureKeepsReviewSyncAndLastAuthoredStages() async throws {
        let failing = Mutex(false)
        let viewer = Mutex("octocat")
        let (engine, _) = engine(authored: true) { op, _, _ in
            switch op {
            case "Waiting": return .data(waitingPage(viewer: viewer.withLock { $0 }, nodes: [Self.pr()]))
            case "Teams": return .data(teamsPage([("acme", ["backend"])]))
            case "Authored":
                if failing.withLock({ $0 }) { return FakeResponse(status: 429, json: [:]) }
                return .data(waitingPage(nodes: [try Self.authoredNode("noReviewer")]))
            default: throw SyncError.badResponse("unexpected operation: \(op)")
            }
        }
        await engine.trigger(.launch)
        failing.withLock { $0 = true }
        clock.advance(15)
        await engine.trigger(.timer)
        guard case let .synced(result) = try #require(updates.all.last) else { Issue.record("no sync"); return }
        #expect(result.snapshot.prs.count == 1)
        #expect(result.snapshot.reviewsAreComplete)
        #expect(!result.snapshot.isComplete)
        #expect(!result.snapshot.authoredIsComplete)
        #expect(result.snapshot.authored.map(\.stage) == [.noReviewer])
        #expect(result.notice != nil)

        viewer.withLock { $0 = "alice" }
        clock.advance(15)
        await engine.trigger(.timer)
        guard case let .synced(switched) = try #require(updates.all.last) else { Issue.record("no sync"); return }
        #expect(switched.viewer == "alice")
        #expect(switched.snapshot.authored.isEmpty)
    }

    @Test func disappearanceLooksUpOnlyMissingPRsAndKeepsMergedForFiveSeconds() async throws {
        let disappeared = Mutex(false)
        let (engine, transport) = engine(authored: true) { op, _, _ in
            switch op {
            case "Waiting": return .data(waitingPage(nodes: []))
            case "Teams": return .data(teamsPage([]))
            case "Authored":
                if disappeared.withLock({ $0 }) { return .data(waitingPage(nodes: [])) }
                var second = try Self.authoredNode("draft")
                second["id"] = "PR_draft"
                var third = try Self.authoredNode("ready")
                third["id"] = "PR_closed"
                return .data(waitingPage(nodes: [try Self.authoredNode("ready"), second, third]))
            case "AuthoredStates": return .data(["nodes": [["id": "PR_512", "state": "MERGED"],
                                                            ["id": "PR_draft", "state": "CLOSED"],
                                                            ["id": "PR_closed", "state": "CLOSED"]]])
            default: throw SyncError.badResponse("unexpected operation: \(op)")
            }
        }
        await engine.trigger(.launch)
        guard case let .synced(initial) = try #require(updates.all.last) else { Issue.record("no sync"); return }
        #expect(initial.snapshot.authored.map(\.id) == ["PR_512", "PR_draft", "PR_closed"])
        disappeared.withLock { $0 = true }
        clock.advance(15)
        await engine.trigger(.timer)
        guard case let .synced(merged) = try #require(updates.all.last) else { Issue.record("no sync"); return }
        #expect(merged.snapshot.authored.map(\.stage) == [.merged])
        #expect(merged.snapshot.authored.first?.stageSince == clock.now)
        clock.advance(4)
        await engine.trigger(.wake)
        guard case let .synced(stillMerged) = try #require(updates.all.last) else { Issue.record("no sync"); return }
        #expect(stillMerged.snapshot.authored.map(\.stage) == [.merged])
        clock.advance(1)
        await engine.trigger(.wake)
        guard case let .synced(expired) = try #require(updates.all.last) else { Issue.record("no sync"); return }
        #expect(expired.snapshot.authored.isEmpty)
        #expect(await transport.count("AuthoredStates") == 1)
    }

    @Test(arguments: ["NOT_FOUND", "FORBIDDEN"])
    func inaccessibleDisappearanceDoesNotKeepAuthoredSyncStale(errorType: String) async throws {
        let disappeared = Mutex(false)
        let (engine, transport) = engine(authored: true) { op, _, _ in
            switch op {
            case "Waiting": return .data(waitingPage(nodes: [Self.pr()]))
            case "Teams": return .data(teamsPage([("acme", ["backend"])]))
            case "Authored":
                if disappeared.withLock({ $0 }) { return .data(waitingPage(nodes: [])) }
                var inaccessible = try Self.authoredNode("draft")
                inaccessible["id"] = "PR_inaccessible"
                inaccessible["repository"] = ["nameWithOwner": "acme/private"]
                return .data(waitingPage(nodes: [inaccessible, try Self.authoredNode("ready")]))
            case "AuthoredStates":
                return .data(["nodes": [NSNull(), ["id": "PR_512", "state": "MERGED"]]], errors: [[
                    "type": errorType, "path": ["nodes", 0], "message": "Could not access the node",
                ]])
            default: throw SyncError.badResponse("unexpected operation: \(op)")
            }
        }
        await engine.trigger(.launch)
        disappeared.withLock { $0 = true }
        clock.advance(15)
        await engine.trigger(.timer)
        guard case let .synced(result) = try #require(updates.all.last) else { Issue.record("no sync"); return }
        #expect(result.snapshot.prs.count == 1)
        #expect(result.snapshot.authoredIsComplete)
        #expect(result.snapshot.authored.map(\.id) == ["PR_512"])
        #expect(result.snapshot.authored.map(\.stage) == [.merged])
        #expect(result.notice == nil)

        clock.advance(15)
        await engine.trigger(.timer)
        guard case let .synced(next) = try #require(updates.all.last) else { Issue.record("no sync"); return }
        #expect(next.snapshot.authoredIsComplete)
        #expect(next.snapshot.authored.isEmpty)
        #expect(await transport.count("AuthoredStates") == 1)
    }

    @MainActor @Test(arguments: [false, true])
    func disappearanceWithOpenSiblingOrSAMLStaysStaleUntilRetry(saml: Bool) async throws {
        let poll = Mutex(0)
        let (engine, transport) = engine(authored: true) { op, _, _ in
            switch op {
            case "Waiting": return .data(waitingPage(nodes: [Self.pr()]))
            case "Teams": return .data(teamsPage([("acme", ["backend"])]))
            case "Authored":
                let index = poll.withLock { $0 }
                if index == 1 { return .data(waitingPage(nodes: [])) }
                let ready = try Self.authoredNode("ready")
                var restricted = ready
                restricted["id"] = "private"
                return .data(waitingPage(nodes: index == 0 || saml ? [restricted, ready] : [ready]))
            case "AuthoredStates":
                let message = saml ? "Resource protected by organization SAML enforcement for the `acme` organization."
                    : "Inaccessible"
                return .data(["nodes": [NSNull(), ["id": "PR_512", "state": saml ? "MERGED" : "OPEN"]]], errors: [[
                    "type": "FORBIDDEN", "path": ["nodes", 0], "message": message,
                ]])
            default: throw SyncError.badResponse("unexpected operation: \(op)")
            }
        }
        let controller = NudgeController(state: NudgeState(), store: Store(defaults: freshDefaults()),
            source: .fixture(fixtureURL("zero-prs.json")), now: { self.clock.now }, calendar: newYork)
        controller.updateSettings { $0.trackAuthored = true; $0.authoredAlerts[.merged] = .banner }
        var posted: [PlannedNotification] = []
        controller.onNotify = { if $0.kind == .authored { posted.append($0) } }
        await engine.trigger(.launch)
        controller.apply(try #require(updates.all.last))
        poll.withLock { $0 = 1 }
        clock.advance(15)
        await engine.trigger(.timer)
        guard case let .synced(stale) = try #require(updates.all.last) else { Issue.record("no sync"); return }
        controller.apply(.synced(stale))
        #expect(stale.snapshot.reviewsAreComplete && stale.snapshot.prs.count == 1)
        #expect(!stale.snapshot.authoredIsComplete)
        #expect(stale.snapshot.authoredCappedIDs == nil)
        #expect(stale.snapshot.authored.map(\.id) == (saml ? ["private", "PR_512"] : ["PR_512"]))
        #expect(stale.snapshot.authored.allSatisfy { $0.stage == .ready })
        #expect(stale.notice != nil)
        if saml { #expect(stale.notice == SyncError.ssoProblem(org: "acme")) }
        #expect(AuthoredBanner.reconciliation(in: controller.state) == nil)

        poll.withLock { $0 = 2 }
        clock.advance(15)
        await engine.trigger(.timer)
        guard case let .synced(recovered) = try #require(updates.all.last) else { Issue.record("no sync"); return }
        controller.apply(.synced(recovered))
        #expect(recovered.snapshot.authoredIsComplete)
        #expect(recovered.notice == nil)
        #expect(await transport.count("AuthoredStates") == 1)
        #expect(posted.isEmpty)
        #expect(controller.state.newAuthoredIDs.isEmpty)
    }

    @Test func transientDisappearanceLookupKeepsLastKnownStageUntilRetry() async throws {
        let poll = Mutex(0)
        let (engine, transport) = engine(authored: true) { op, _, _ in
            switch op {
            case "Waiting": return .data(waitingPage(nodes: [Self.pr()]))
            case "Teams": return .data(teamsPage([("acme", ["backend"])]))
            case "Authored":
                let nodes = try poll.withLock { $0 } == 0 ? [Self.authoredNode("ready")] : []
                return .data(waitingPage(nodes: nodes))
            case "AuthoredStates":
                if poll.withLock({ $0 }) == 1 {
                    return .data(["nodes": [NSNull()]], errors: [[
                        "type": "INTERNAL", "path": ["nodes", 0], "message": "Temporary error",
                    ]])
                }
                return .data(["nodes": [["id": "PR_512", "state": "MERGED"]]])
            default: throw SyncError.badResponse("unexpected operation: \(op)")
            }
        }
        await engine.trigger(.launch)
        poll.withLock { $0 = 1 }
        clock.advance(15)
        await engine.trigger(.timer)
        guard case let .synced(stale) = try #require(updates.all.last) else { Issue.record("no sync"); return }
        #expect(stale.snapshot.reviewsAreComplete)
        #expect(!stale.snapshot.authoredIsComplete)
        #expect(stale.snapshot.authored.map(\.stage) == [.ready])
        #expect(stale.notice != nil)

        poll.withLock { $0 = 2 }
        clock.advance(15)
        await engine.trigger(.timer)
        guard case let .synced(recovered) = try #require(updates.all.last) else { Issue.record("no sync"); return }
        #expect(recovered.snapshot.authoredIsComplete)
        #expect(recovered.snapshot.authored.map(\.stage) == [.merged])
        #expect(recovered.notice == nil)
        #expect(await transport.count("AuthoredStates") == 2)
    }

    @Test func cappedAuthoredSearchReportsItsOwnLimitAndKeepsReviewResultsComplete() async throws {
        let (engine, transport) = engine(authored: true) { op, vars, _ in
            switch op {
            case "Waiting": return .data(waitingPage(nodes: [Self.pr()]))
            case "Teams": return .data(teamsPage([("acme", ["backend"])]))
            case "Authored": return .data(waitingPage(nodes: [], next: (vars["cursor"] ?? "p0") + "+"))
            default: throw SyncError.badResponse("unexpected operation: \(op)")
            }
        }
        await engine.trigger(.launch)
        guard case let .synced(result) = try #require(updates.all.last) else { Issue.record("no sync"); return }
        #expect(result.snapshot.prs.count == 1)
        #expect(result.snapshot.reviewsAreComplete)
        #expect(!result.snapshot.authoredIsComplete)
        #expect(!result.capped, "the review list's cap notice says 200+ results")
        #expect(result.notice?.message == "Some of your PRs may be missing.")
        #expect(await transport.count("Authored") == 4)
        #expect(await transport.count("AuthoredStates") == 0)
    }

    @MainActor @Test func repeatedStageChangesCueTheSameUnreadAuthoredPR() async throws {
        let stage = Mutex("inReview")
        let (engine, _) = engine(authored: true) { op, _, _ in
            switch op {
            case "Waiting": return .data(waitingPage(nodes: []))
            case "Teams": return .data(teamsPage([]))
            case "Authored": return .data(waitingPage(nodes: [try Self.authoredNode(stage.withLock { $0 })]))
            default: throw SyncError.badResponse("unexpected operation: \(op)")
            }
        }
        let state = NudgeState()
        let controller = NudgeController(state: state, store: Store(defaults: freshDefaults()),
            source: .fixture(fixtureURL("zero-prs.json")), now: { self.clock.now }, calendar: newYork)
        controller.updateSettings {
            $0.trackAuthored = true
            $0.authoredAlerts[.checksFailed] = .pill
            $0.authoredAlerts[.ready] = .pill
        }
        var posted: [PlannedNotification] = []
        controller.onNotify = { posted.append($0) }

        await engine.trigger(.launch)
        controller.apply(try #require(updates.all.last))
        #expect(state.newAuthoredPulse == 0)

        for (index, nextStage) in ["failing", "ready"].enumerated() {
            stage.withLock { $0 = nextStage }
            clock.advance(15)
            await engine.trigger(.timer)
            controller.apply(try #require(updates.all.last))
            #expect(state.authoredNeedsYou.first?.pr.stage.rawValue == nextStage)
            #expect(state.newAuthoredIDs == ["PR_512"])
            #expect(state.newAuthoredPulse == index + 1)
        }
        #expect(state.newRequestPulse == 0)
        #expect(posted.isEmpty)
    }

    @MainActor @Test func cappedPagesPlanVisibleChangesButDoNotExpireMissingMutes() async throws {
        let visible = Mutex("failing")
        let (engine, transport) = engine(authored: true) { op, vars, _ in
            switch op {
            case "Waiting": return .data(waitingPage(nodes: []))
            case "Teams": return .data(teamsPage([]))
            case "Authored":
                let stage = visible.withLock { $0 }
                if stage == "error" { return FakeResponse(status: 429, json: [:]) }
                let nodes = try stage.isEmpty ? [] : [Self.authoredNode(stage)]
                return .data(waitingPage(nodes: nodes, next: (vars["cursor"] ?? "page") + "+"))
            default: throw SyncError.badResponse("unexpected operation: \(op)")
            }
        }
        let controller = NudgeController(state: NudgeState(), store: Store(defaults: freshDefaults()),
            source: .fixture(fixtureURL("zero-prs.json")), now: { self.clock.now }, calendar: newYork)
        controller.updateSettings { $0.trackAuthored = true }
        var posted: [PlannedNotification] = []
        controller.onNotify = { posted.append($0) }
        func sync(_ stage: String) async throws {
            visible.withLock { $0 = stage }
            clock.advance(15)
            await engine.trigger(.timer)
            controller.apply(try #require(updates.all.last))
        }
        try await sync("failing")
        controller.mute(try #require(controller.state.authoredNeedsYou.first))
        try await sync("")
        try await sync("failing")
        #expect(controller.state.authoredNeedsYou.isEmpty)
        #expect(posted.isEmpty)
        try await sync("ready")
        #expect(controller.state.authoredNeedsYou.first?.pr.stage == .ready)
        #expect(posted.map(\.title) == ["Ready to merge"])
        try await sync("error")
        #expect(posted.count == 1)
        #expect(await transport.count("AuthoredStates") == 0)
    }

    @MainActor @Test(arguments: [false, true])
    func cappedPagesRemoveReadyBannerForObservedDraftWithDraftsExcluded(muted: Bool) async throws {
        let stage = Mutex<String?>("inReview")
        let (engine, transport) = engine(authored: true) { op, vars, _ in
            switch op {
            case "Waiting": return .data(waitingPage(nodes: []))
            case "Teams": return .data(teamsPage([]))
            case "Authored":
                let cursor = vars["cursor"]
                var nodes: [JSON] = []
                if cursor == nil, let firstPageStage = stage.withLock({ $0 }) {
                    nodes = [try Self.authoredNode(firstPageStage)]
                }
                return .data(waitingPage(nodes: nodes, next: (cursor ?? "page") + "+"))
            default: throw SyncError.badResponse("unexpected operation: \(op)")
            }
        }
        let controller = NudgeController(state: NudgeState(), store: Store(defaults: freshDefaults()),
            source: .fixture(fixtureURL("zero-prs.json")), now: { self.clock.now }, calendar: newYork)
        controller.updateSettings { $0.trackAuthored = true }
        var posted: [PlannedNotification] = []
        controller.onNotify = { posted.append($0) }
        func sync(_ nextStage: String?) async throws {
            stage.withLock { $0 = nextStage }
            clock.advance(15)
            await engine.trigger(.timer)
            controller.apply(try #require(updates.all.last))
        }

        #expect(!controller.state.settings.includeDrafts)
        try await sync("inReview")
        try await sync("ready")
        let banner = try #require(posted.last)
        #expect(banner.title == "Ready to merge")
        #expect(AuthoredBanner.reconciliation(in: controller.state)?.shouldRemove(targets: banner.authoredStages) == false)

        if muted { controller.mute(try #require(controller.state.authoredNeedsYou.first)) }
        try await sync(nil)
        #expect(controller.state.authoredRows.isEmpty)
        #expect(AuthoredBanner.reconciliation(in: controller.state)?.shouldRemove(targets: banner.authoredStages) == false)
        try await sync("ready")
        #expect(controller.state.authoredNeedsYou.isEmpty == muted)
        #expect(posted.count == 1)

        let pulse = controller.state.newAuthoredPulse
        try await sync("draft")
        #expect(controller.state.authoredRows.isEmpty)
        #expect(controller.state.authoredNeedsYou.isEmpty)
        #expect(posted.count == 1)
        #expect(controller.state.newAuthoredPulse == pulse)
        #expect(AuthoredBanner.reconciliation(in: controller.state)?.shouldRemove(targets: banner.authoredStages) == true)

        try await sync("ready")
        #expect(controller.state.authoredNeedsYou.first?.pr.stage == .ready)
        #expect(posted.map(\.title) == ["Ready to merge", "Ready to merge"])
        #expect(controller.state.newAuthoredPulse == pulse + 1)
        #expect(await transport.count("Authored") == 24)
        #expect(await transport.count("AuthoredStates") == 0)
    }

    @Test func expensivePagesSlowPeriodicAuthoredSyncAndManualAndWakeStillRefresh() async {
        let (engine, transport) = engine(authored: true) { op, _, _ in
            switch op {
            case "Waiting": return .data(waitingPage(nodes: []))
            case "Teams": return .data(teamsPage([]))
            case "Authored":
                var response = waitingPage(nodes: [])
                response["rateLimit"] = ["cost": 21, "remaining": 4500]
                return .data(response)
            default: throw SyncError.badResponse("unexpected operation: \(op)")
            }
        }
        await engine.trigger(.launch)
        for _ in 0..<4 {
            clock.advance(15)
            await engine.trigger(.timer)
        }
        #expect(await transport.count("Waiting") == 5)
        #expect(await transport.count("Authored") == 2)
        await engine.trigger(.manual)
        await engine.trigger(.wake)
        #expect(await transport.count("Authored") == 4)
    }

    private static func authoredNode(_ stage: String) throws -> JSON {
        let data = try Data(contentsOf: fixtureURL("authored-stages.json"))
        let fixtures = try #require(JSONSerialization.jsonObject(with: data) as? [String: JSON])
        let base = try #require(fixtures["base"])
        return try base.merging(#require(fixtures[stage])) { _, value in value }
    }

    @Test func accountSwitchRefetchesTeams() async {
        let viewer = Mutex("octocat")
        let (engine, transport) = engine { op, _, _ in
            op == "Waiting" ? .data(waitingPage(viewer: viewer.withLock { $0 }, nodes: [Self.pr()]))
                            : .data(teamsPage([("acme", ["backend"])]))
        }
        await engine.trigger(.launch)
        viewer.withLock { $0 = "alice" }
        clock.advance(60)
        await engine.trigger(.timer)
        #expect(updates.viewers == ["octocat", "alice"])
        #expect(await transport.count("Teams") == 2)
    }

    @Test func singleFlightWithOneFollowUp() async throws {
        let (engine, transport) = engine(ok())
        await transport.pause()
        let first = Task { await engine.trigger(.launch) }
        while await transport.count("Waiting") == 0 { await Task.yield() }
        await engine.trigger(.wake)
        await engine.trigger(.timer)
        await engine.trigger(.manual)
        await transport.resume()
        await first.value
        #expect(await transport.count("Waiting") == 2)
        #expect(updates.all.count == 2)
    }

    @Test func manualSyncCooldown() async {
        let (engine, transport) = engine(ok())
        await engine.trigger(.manual)
        clock.advance(5)
        await engine.trigger(.manual)
        #expect(await transport.count("Waiting") == 1)
        clock.advance(6)
        await engine.trigger(.manual)
        #expect(await transport.count("Waiting") == 2)
    }

    @Test func backoffThenReset() async {
        let failing = Mutex(true)
        let ok = ok()
        let (engine, _) = engine { op, vars, token in
            if failing.withLock({ $0 }) { throw URLError(.timedOut) }
            return try ok(op, vars, token)
        }
        #expect(await engine.nextDelay() == 15)
        var delays: [TimeInterval] = []
        for _ in 0..<4 {
            await engine.trigger(.timer)
            delays.append(await engine.nextDelay())
        }
        #expect(delays == [60, 120, 300, 300])
        #expect(updates.errors == Array(repeating: .offline, count: 4))
        failing.withLock { $0 = false }
        await engine.trigger(.timer)
        #expect(await engine.nextDelay() == 15)
    }

    @Test func rateLimitBlocksUntilReset() async {
        let limited = Mutex(true)
        let ok = ok()
        let (engine, transport) = engine { op, vars, token in
            if limited.withLock({ $0 }) { return FakeResponse(status: 429, headers: ["retry-after": "600"], json: [:]) }
            return try ok(op, vars, token)
        }
        await engine.trigger(.launch)
        #expect(updates.errors == [.rateLimited(until: clock.now.addingTimeInterval(600))])
        #expect(await engine.nextDelay() == 600)
        limited.withLock { $0 = false }
        clock.advance(300)
        await engine.trigger(.manual)
        await engine.trigger(.wake)
        #expect(await transport.count("Waiting") == 1)
        clock.advance(301)
        await engine.trigger(.timer)
        #expect(await transport.count("Waiting") == 2)
    }

    @Test func unauthorizedRereadsTokenOnce() async {
        let tokens = FakeTokens(["old", "new"])
        let ok = ok()
        let (engine, _) = engine(tokens: tokens) { op, vars, token in
            token == "old" ? FakeResponse(status: 401, json: [:]) : try ok(op, vars, token)
        }
        await engine.trigger(.launch)
        #expect(updates.viewers == ["octocat"])
        #expect(await tokens.refreshes == 1)
    }

    @Test func unauthorizedTwiceIsNotLoggedIn() async {
        let (engine, _) = engine { _, _, _ in FakeResponse(status: 401, json: [:]) }
        await engine.trigger(.launch)
        #expect(updates.errors == [.notLoggedIn])
    }

    @Test func stopDiscardsInFlightResult() async {
        let (engine, transport) = engine(ok())
        await transport.pause()
        let first = Task { await engine.trigger(.launch) }
        while await transport.count("Waiting") == 0 { await Task.yield() }
        await engine.stop()
        await transport.resume()
        await first.value
        #expect(updates.all.isEmpty)
    }
}
