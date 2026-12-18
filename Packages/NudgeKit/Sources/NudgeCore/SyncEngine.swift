import Foundation

struct SyncResult: Sendable {
    let snapshot: SyncSnapshot
    let viewer: String
    /// Orgs the viewer belongs to, from the team query.
    let orgs: [String]
    let capped: Bool
    /// A non-fatal problem, e.g. orgs hidden by SAML SSO.
    let notice: SyncProblem?
}

enum SyncUpdate: Sendable {
    case synced(SyncResult)
    case failed(SyncError)
}

/// Polls GitHub. Launch, wake, manual, and timer triggers coalesce into one in-flight sync plus at most one
/// follow-up; results carry a generation and stale generations are dropped.
actor SyncEngine {
    enum Trigger: Sendable { case launch, timer, wake, manual }

    private struct AuthoredCache {
        let viewer: String
        var prs: [AuthoredPR] = []
        var fetchedAt: Date?
        var useSlowerInterval = false
        var retryAt: Date?
        var isComplete = true
        var cappedIDs: Set<String>?
        var notice: SyncProblem?
    }

    static let interval: TimeInterval = 15
    static let backoff: [TimeInterval] = [60, 120, 300]
    static let manualCooldown: TimeInterval = 10
    static let teamCacheTTL: TimeInterval = 3600

    private let tokens: TokenProviding
    private let client: GitHubClient
    private let now: @Sendable () -> Date
    private let trackAuthored: @Sendable () async -> Bool
    private let deliver: @Sendable (SyncUpdate) async -> Void

    private var inFlight = false
    private var followUp: Trigger?
    private var generation = 0
    private var deliveredGeneration = 0
    private var failures = 0
    private var blockedUntil: Date?
    private var lastManual: Date?
    private var teamCache: (login: String, teams: GitHubClient.Teams, fetchedAt: Date)?
    private var authoredCache: AuthoredCache?
    private var loop: Task<Void, Never>?

    init(tokens: TokenProviding, client: GitHubClient, now: @escaping @Sendable () -> Date = { Date() },
         trackAuthored: @escaping @Sendable () async -> Bool = { false },
         deliver: @escaping @Sendable (SyncUpdate) async -> Void) {
        self.tokens = tokens; self.client = client; self.now = now; self.deliver = deliver
        self.trackAuthored = trackAuthored
    }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            await self?.trigger(.launch)
            while !Task.isCancelled, let delay = await self?.nextDelay() {
                try? await Task.sleep(for: .seconds(delay), tolerance: .seconds(3))
                guard !Task.isCancelled else { return }
                await self?.trigger(.timer)
            }
        }
    }

    /// Stops polling and discards any sync still in flight.
    func stop() {
        loop?.cancel()
        loop = nil
        generation += 1
        deliveredGeneration = generation
    }

    /// Runs a sync, or schedules one follow-up if a sync is in flight. Returns once the syncs it ran finish.
    func trigger(_ reason: Trigger) async {
        let now = now()
        if reason != .launch, let blockedUntil, now < blockedUntil { return }
        if reason == .manual {
            if let lastManual, now.timeIntervalSince(lastManual) < Self.manualCooldown { return }
            lastManual = now
        }
        guard !inFlight else {
            if followUp == nil || reason != .timer { followUp = reason }
            return
        }
        inFlight = true
        var next: Trigger? = reason
        while let trigger = next {
            followUp = nil
            await syncOnce(trigger)
            next = followUp
        }
        inFlight = false
    }

    /// 15s normally; 60s → 2m → 5m after consecutive failures; never before a rate-limit reset.
    func nextDelay() -> TimeInterval {
        let base = failures == 0 ? Self.interval : Self.backoff[min(failures, Self.backoff.count) - 1]
        guard let blockedUntil else { return base }
        return max(base, blockedUntil.timeIntervalSince(now()))
    }

    private func syncOnce(_ trigger: Trigger) async {
        generation += 1
        let mine = generation
        let update: SyncUpdate
        do {
            update = .synced(try await fetch(trigger))
            failures = 0
            blockedUntil = nil
        } catch {
            let error = error as? SyncError ?? .badResponse(String(describing: error))
            failures += 1
            if case let .rateLimited(until) = error { blockedUntil = until ?? now().addingTimeInterval(nextDelay()) }
            update = .failed(error)
        }
        guard mine > deliveredGeneration else { return }
        deliveredGeneration = mine
        await deliver(update)
    }

    private func fetch(_ trigger: Trigger) async throws -> SyncResult {
        let hourly = teamCache.map { now().timeIntervalSince($0.fetchedAt) >= Self.teamCacheTTL } ?? false
        do {
            return try await fetch(token: tokens.token(refresh: hourly), trigger: trigger)
        } catch SyncError.unauthorized {
            do {
                return try await fetch(token: tokens.token(refresh: true), trigger: trigger)
            } catch SyncError.unauthorized {
                throw SyncError.notLoggedIn
            }
        }
    }

    private func fetch(token: String, trigger: Trigger) async throws -> SyncResult {
        let startedAt = now()
        let waiting = try await client.fetchWaiting(token: token)
        let teams = try await teams(for: waiting.viewer, token: token)
        let prs = ReviewRequestResolver.resolve(nodes: waiting.nodes, viewer: waiting.viewer, teams: teams.teams)
        guard await trackAuthored() else {
            authoredCache = nil
            return SyncResult(snapshot: SyncSnapshot(prs: prs, isComplete: waiting.isComplete, fetchedAt: startedAt),
                              viewer: waiting.viewer, orgs: teams.orgs, capped: waiting.capped, notice: waiting.sso)
        }
        let authored = await fetchAuthored(token: token, waiting: waiting, trigger: trigger)
        let snapshot = SyncSnapshot(prs: prs, isComplete: waiting.isComplete, fetchedAt: startedAt,
                                    authored: authored.prs, authoredIsComplete: authored.isComplete,
                                    authoredCappedIDs: authored.cappedIDs,
                                    authoredFetchedAt: authored.fetchedAt ?? startedAt)
        return SyncResult(snapshot: snapshot, viewer: waiting.viewer, orgs: teams.orgs,
                          capped: waiting.capped, notice: waiting.sso ?? authored.notice)
    }

    private func fetchAuthored(token: String, waiting: GitHubClient.Waiting, trigger: Trigger) async -> AuthoredCache {
        let stamp = now()
        var cache = authoredCache.flatMap { $0.viewer == waiting.viewer ? $0 : nil }
            ?? AuthoredCache(viewer: waiting.viewer)
        cache.prs.removeAll { $0.mergedExpiry.map { $0 <= stamp } == true }
        let interval = cache.useSlowerInterval ? Self.interval * 4 : Self.interval
        let coolingDown = cache.retryAt.map { stamp < $0 } ?? false
        let skipTimer = trigger == .timer && cache.useSlowerInterval
            && cache.fetchedAt.map { stamp.timeIntervalSince($0) < interval } == true
        if !coolingDown && !skipTimer {
            cache.fetchedAt = stamp
            do {
                let result = try await client.fetchAuthored(token: token)
                let hourlyCost = Double((waiting.pageCosts + result.pageCosts).reduce(0, +)) * (3600 / Self.interval)
                cache.useSlowerInterval = hourlyCost > 5_000
                cache.isComplete = result.isComplete
                cache.notice = result.notice
                let observedAt = now()
                var prs = result.nodes.map { StageResolver.resolve($0, viewer: waiting.viewer, now: observedAt) }
                let seen = Set(prs.map(\.id))
                cache.cappedIDs = result.capped && result.pagesSucceeded ? seen : nil
                let missing = cache.prs.filter { !seen.contains($0.id) }
                prs += missing.filter { $0.stage == .merged }
                let open = missing.filter { $0.stage != .merged }
                if result.isComplete && !open.isEmpty {
                    let states = try await client.fetchState(ids: open.map(\.id), token: token)
                    let mergedAt = now()
                    for pr in open {
                        switch states[pr.id] {
                        case "MERGED": prs.append(pr.markingMerged(at: mergedAt))
                        case "OPEN":
                            // The state lookup confirms existence but cannot refresh checks or reviews.
                            prs.append(pr)
                            cache.isComplete = false
                        case "CLOSED", nil: break
                        default: throw SyncError.badResponse("authored PR state lookup")
                        }
                    }
                } else if !result.isComplete, cache.cappedIDs == nil {
                    prs += open
                }
                if !cache.isComplete, cache.notice == nil {
                    let message = result.capped ? "Some of your PRs may be missing." : "Some of your PRs could not be refreshed."
                    cache.notice = SyncProblem(message: message, fix: nil)
                }
                cache.prs = prs
                cache.retryAt = nil
            } catch {
                let error = error as? SyncError ?? .offline
                cache.isComplete = false
                cache.cappedIDs = nil
                if case let .sso(problem) = error {
                    cache.notice = problem
                } else {
                    cache.notice = SyncProblem(message: "Your PRs could not be refreshed. \(error.problem.message)",
                                               fix: error.problem.fix)
                }
                if case let .rateLimited(until) = error {
                    cache.retryAt = until ?? now().addingTimeInterval(Self.backoff[0])
                }
            }
        }
        authoredCache = cache
        return cache
    }

    /// Hourly, and immediately when the viewer changes (a `gh` account switch).
    private func teams(for login: String, token: String) async throws -> GitHubClient.Teams {
        let cached = teamCache?.login == login ? teamCache : nil
        if let cached, now().timeIntervalSince(cached.fetchedAt) < Self.teamCacheTTL { return cached.teams }
        do {
            let teams = try await client.fetchTeams(token: token, login: login)
            teamCache = (login, teams, now())
            return teams
        } catch let error as SyncError {
            switch error {
            case .offline, .badResponse: if let cached { return cached.teams }
            default: break
            }
            throw error
        }
    }
}
