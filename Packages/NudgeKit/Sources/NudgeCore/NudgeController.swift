import Foundation

/// Drives `NudgeState` from sync results, the minute tick, and user intents.
@MainActor
final class NudgeController: NudgeEngine {
    enum Source {
        case github(TokenProviding, GitHubClient)
        /// DEBUG fixture mode: a JSON file of synthetic PRs stands in for GitHub.
        case fixture(URL)
    }

    static let fixtureViewer = "octocat"

    let state: NudgeState
    var onNotify: ((PlannedNotification) -> Void)?
    var onSnapshot: ((SyncSnapshot) -> Void)?

    private let store: Store
    private let source: Source
    private let now: @MainActor () -> Date
    private let fixedCalendar: Calendar?
    private var engine: SyncEngine?
    private var tickTask: Task<Void, Never>?
    private var mergedExpiryTask: Task<Void, Never>?
    private var login: String?
    private var requests = RequestState()
    private var prs: [WaitingPR] = []
    // A partial fetch can omit a review without proving that it left. Retain metadata for explicit alert cleanup.
    private var knownReviews: [String: WaitingPR] = [:]
    private var authored: [AuthoredPR] = []
    private var knownAuthored: [String: AuthoredPR] = [:]
    private var writeInProgress = false
    private var locallyMergedIDs: Set<String> = []
    private var pendingAutoMerge: [String: Date] = [:]
    private var authoredNotifications = AuthoredNotificationPlanner()
    private var authoredPagesSucceeded = false
    private var authoredRefreshRequiredSince: Date?
    private var viewerOrgs: [String] = []
    private var lastSync: Date?
    private var fixtureSnapshot: FixtureLoader.Fixture?
    private var problemNotified = false

    /// `calendar` pins a time zone for tests; otherwise the current system calendar is read on every use.
    init(state: NudgeState, store: Store, source: Source, now: @escaping @MainActor () -> Date = { Date() },
         calendar: Calendar? = nil) {
        self.state = state; self.store = store; self.source = source; self.now = now; self.fixedCalendar = calendar
        state.settings = store.loadSettings()
    }

    private var calendar: Calendar { fixedCalendar ?? .current }
    private var isStale: Bool { if case .stale = state.status { true } else { false } }

    // MARK: NudgeEngine

    func start() {
        switch source {
        case let .fixture(url):
            loadFixture(url)
        case let .github(tokens, client):
            guard engine == nil else { return }
            let engine = SyncEngine(tokens: tokens, client: client, trackAuthored: { [weak self] in
                await self?.state.settings.trackAuthored ?? false
            }) { [weak self] update in await self?.apply(update) }
            self.engine = engine
            Task { await engine.start() }
        }
        startTicking()
    }

    func stop() {
        mergedExpiryTask?.cancel()
        mergedExpiryTask = nil
        tickTask?.cancel()
        tickTask = nil
        if let engine { Task { await engine.stop() } }
        engine = nil
    }

    func syncNow() {
        if let engine { Task { await engine.trigger(.manual) } }
        if let fixtureSnapshot { applyFixture(fixtureSnapshot) }
    }

    func handleWake() {
        authoredRefreshRequiredSince = now()
        if let engine { Task { await engine.trigger(.wake) } }
        tick()
    }

    func snooze(_ row: PRRow, _ option: SnoozeOption) {
        guard let until = SnoozeParser.resolve(option, now: now(), config: state.settings.workHours, calendar: calendar)
        else { return }
        requests.snoozes[row.id] = until
        saveRequests()
        rebuild()
    }

    func unsnooze(_ row: PRRow) {
        requests.snoozes[row.id] = nil
        saveRequests()
        tick()
    }

    func hide(_ row: PRRow) {
        requests.hidden.insert(row.id)
        saveRequests()
        rebuild()
    }

    func mute(_ row: AuthoredRow) {
        guard let current = state.authoredRows.first(where: { $0.id == row.id }) else { return }
        let stamp = now()
        authoredNotifications.mute(current.pr)
        saveAuthoredSuppression()
        rebuildAuthored(at: stamp)
    }

    func snoozeAuthored(_ row: AuthoredRow, _ option: SnoozeOption) {
        let stamp = now()
        guard let current = state.authoredRows.first(where: { $0.id == row.id }),
              let until = SnoozeParser.resolve(option, now: stamp, config: state.settings.workHours, calendar: calendar)
        else { return }
        authoredNotifications.snooze(current.pr, until: until)
        saveAuthoredSuppression()
        rebuildAuthored(at: stamp)
    }

    func unsnoozeAuthored(_ row: AuthoredRow) {
        guard let until = row.snoozedUntil,
              state.authoredRows.contains(where: { $0.id == row.id && $0.snoozedUntil == until }) else { return }
        authoredNotifications.unsnooze(row.id)
        saveAuthoredSuppression()
        rebuildAuthored(at: now())
    }

    func writeAuthored(_ action: AuthoredWriteAction, row: AuthoredRow, method: MergeMethod?, banner: AuthoredBanner.Merge? = nil,
                       confirm: (AuthoredWriteConfirmation) async -> [WriteReviewer]?) async -> SyncProblem? {
        guard !writeInProgress else { return nil }
        guard let login, let pr = currentWritePR(for: row.pr) else { return AuthoredWriteError.changed.problem }
        writeInProgress = true
        defer {
            writeInProgress = false
            state.authoredWrites[pr.id] = nil
        }

        do {
            let mergeMethod: MergeMethod?
            switch action {
            case .merge, .autoMerge:
                guard let selected = method ?? pr.selectedMergeMethod, pr.mergeMethods.contains(selected) else {
                    throw AuthoredWriteError.methodUnavailable
                }
                if action == .merge, pr.stage != .ready || pr.githubReportsMergeBlocked { throw AuthoredWriteError.mergeBlocked }
                if action == .autoMerge {
                    if pendingAutoMerge[pr.id] != nil { throw AuthoredWriteError.waitingForAutoMergeRefresh }
                    guard pr.autoMergeAllowed, !pr.autoMergeEnabled, pr.stage == .runningApproved else {
                        throw AuthoredWriteError.autoMergeUnavailable
                    }
                }
                mergeMethod = selected
            case .requestReview, .nudgeReviewers:
                guard !pr.isDraft else { throw AuthoredWriteError.changed }
                mergeMethod = nil
            }

            var reviewers = action == .nudgeReviewers ? pr.requestedReviewers : []
            let github: (writer: GitHubWriter, tokens: TokenProviding)?
            var token: String
            switch source {
            case let .github(tokens, client):
                if mergeMethod != nil, pr.headOID == nil { throw AuthoredWriteError.changed }
                let writer = GitHubWriter(client: client)
                token = try await writer.verifiedToken(from: tokens, for: login)
                github = (writer, tokens)
                if action == .requestReview {
                    reviewers = try await writer.suggestedReviewers(pr: pr, viewer: login, token: token)
                }
            case .fixture:
                token = ""
                github = nil
                if action == .requestReview || action == .nudgeReviewers {
                    reviewers = [WriteReviewer(id: "fixture-reviewer", name: "alice", kind: .user)]
                }
            }

            if action == .requestReview || action == .nudgeReviewers, reviewers.isEmpty { throw AuthoredWriteError.noReviewers }
            guard self.login == login else { throw AuthoredWriteError.accountChanged }
            let confirmed = store.confirmedWrites(login: login, repo: pr.repo).contains(action.rawValue)
            // A split-menu choice stays explicit even if a sync made it the viewer's default.
            // A banner carries its implicit method only so we can validate the displayed choice.
            let explicitlySelectedMethod = method != nil && banner == nil
            if action == .requestReview || !confirmed || explicitlySelectedMethod {
                let confirmation = AuthoredWriteConfirmation(action: action, pr: pr, method: mergeMethod, reviewers: reviewers)
                guard let selected = await confirm(confirmation) else { return nil }
                if action == .requestReview {
                    guard selected.count == 1, selected.allSatisfy(reviewers.contains) else { throw AuthoredWriteError.noReviewers }
                    reviewers = selected
                }
                if let github {
                    token = try await github.writer.verifiedToken(from: github.tokens, for: login)
                }
            }

            try Task.checkCancellation()
            guard self.login == login else { throw AuthoredWriteError.accountChanged }
            guard let current = currentWritePR(for: pr), current.stage == pr.stage,
                  current.mergeMethods == pr.mergeMethods, current.selectedMergeMethod == pr.selectedMergeMethod,
                  current.requestedReviewers == pr.requestedReviewers else { throw AuthoredWriteError.changed }
            if let banner {
                guard state.settings.allowMergeFromBanners else { throw AuthoredWriteError.bannerDisabled }
                guard let row = state.authoredRows.first(where: { $0.id == pr.id }), banner.matches(row) else {
                    throw AuthoredWriteError.changed
                }
            }
            if action == .autoMerge, !current.autoMergeAllowed || current.autoMergeEnabled {
                throw AuthoredWriteError.autoMergeUnavailable
            }
            state.authoredWrites[pr.id] = action
            if let github {
                try await github.writer.perform(action, pr: current, method: mergeMethod, reviewers: reviewers, token: token)
            } else {
                try await Task.sleep(for: .seconds(1))
            }
            store.confirmWrite(action, login: login, repo: pr.repo)
            guard self.login == login else { return nil }
            if action == .merge {
                locallyMergedIDs.insert(pr.id)
                authored.removeAll { $0.id == pr.id }
                authored.append(current.markingMerged(at: now()))
                rebuildAuthored(at: now())
            }
            if action == .autoMerge { pendingAutoMerge[pr.id] = now() }
            if let engine { Task { await engine.trigger(.manual) } }
            return nil
        } catch is CancellationError {
            return nil
        } catch SyncError.insufficientScopes {
            return SyncProblem(message: "Your gh login can't write to this repository.", fix: "Run gh auth refresh -s repo")
        } catch let error as AuthoredWriteError {
            return error.problem
        } catch let error as SyncError {
            return SyncProblem(message: error.problem.message,
                               fix: error.problem.fix ?? "Check the PR on GitHub before trying again.")
        } catch {
            return SyncProblem(message: "Couldn't complete the GitHub action.",
                               fix: "Check the PR on GitHub before trying again.")
        }
    }

    private func currentWritePR(for pr: AuthoredPR) -> AuthoredPR? {
        guard state.settings.trackAuthored, authoredPagesSucceeded, !isStale,
              let current = state.authoredRows.first(where: { $0.id == pr.id })?.pr,
              current.stage != .merged, current.headOID == pr.headOID, current.baseRef == pr.baseRef else { return nil }
        return current
    }

    func updateSettings(_ change: (inout NudgeSettings) -> Void) {
        let wasTracking = state.settings.trackAuthored
        let includedDrafts = state.settings.includeDrafts
        let previousFilters = state.settings.filters
        change(&state.settings)
        store.save(state.settings)
        if wasTracking != state.settings.trackAuthored
            || (state.settings.trackAuthored && includedDrafts != state.settings.includeDrafts) {
            if !state.settings.trackAuthored {
                authored = []
                knownAuthored.removeAll()
                authoredNotifications = AuthoredNotificationPlanner(mutedStages: authoredNotifications.mutedStages,
                                                                    snoozes: authoredNotifications.snoozes)
                authoredPagesSucceeded = false
                state.newAuthoredIDs = []
                state.authoredIsComplete = true
                state.authoredIsLoading = false
                state.authoredCappedIDs = nil
            } else if !wasTracking {
                state.authoredIsComplete = false
                state.authoredIsLoading = true
            }
            if let fixtureSnapshot { applyFixture(fixtureSnapshot); return }
            if let engine { Task { await engine.trigger(.wake) } }
        }
        updateAuthoredFilterMatches()
        tick()
        if previousFilters != state.settings.filters, let lastSync {
            // A local edit can identify newly filtered PRs, but does not establish which PRs left the queue.
            let snapshot = SyncSnapshot(prs: prs, isComplete: false, fetchedAt: lastSync, authored: authored,
                                        authoredIsComplete: false)
            onSnapshot?(filteredSnapshot(snapshot))
        }
    }

    func row(withID rowID: String) -> PRRow? {
        state.rows.first { $0.id == rowID } ?? state.snoozedRows.first { $0.id == rowID }
    }

    // MARK: Sync results

    func apply(_ update: SyncUpdate) {
        switch update {
        case let .synced(result):
            if login != result.viewer { switchAccount(to: result.viewer) }
            prs = result.snapshot.prs
            if result.snapshot.reviewsAreComplete { knownReviews.removeAll(keepingCapacity: true) }
            for pr in prs { knownReviews[pr.prID] = pr }
            if state.settings.trackAuthored {
                let writeMerges = authored.filter { $0.stage == .merged && locallyMergedIDs.contains($0.id) }
                authored = result.snapshot.authored.filter { !locallyMergedIDs.contains($0.id) } + writeMerges
                if result.snapshot.authoredIsComplete { knownAuthored.removeAll(keepingCapacity: true) }
                for pr in authored { knownAuthored[pr.id] = pr }
                state.authoredIsComplete = result.snapshot.authoredIsComplete
                state.authoredIsLoading = false
                state.authoredCappedIDs = result.snapshot.authoredCappedIDs
                authoredPagesSucceeded = result.snapshot.authoredIsComplete || result.snapshot.authoredCappedIDs != nil
                if authoredPagesSucceeded, !pendingAutoMerge.isEmpty {
                    let observed = Set(result.snapshot.authored.map(\.id))
                    pendingAutoMerge = pendingAutoMerge.filter { id, completedAt in
                        // A sync already in flight can still report the pre-write state.
                        result.snapshot.authoredFetchedAt <= completedAt || (!result.snapshot.authoredIsComplete && !observed.contains(id))
                    }
                }
            }
            viewerOrgs = result.orgs
            lastSync = result.snapshot.fetchedAt
            problemNotified = false
            state.status = .ok(lastSync: result.snapshot.fetchedAt)
            state.resultsCapped = result.capped
            state.notice = result.notice
            updateAuthoredFilterMatches()
            let snapshot = filteredSnapshot(result.snapshot)
            let banners = NotificationPlanner.ingest(result.snapshot, &requests, settings: state.settings,
                                                     excluding: snapshot.filteredReviewURLs, calendar: calendar)
            saveRequests()
            post(banners)
            if state.settings.trackAuthored, authoredPagesSucceeded,
               authoredRefreshRequiredSince.map({ result.snapshot.authoredFetchedAt >= $0 }) ?? true {
                authoredRefreshRequiredSince = nil
                let mutedStages = authoredNotifications.mutedStages
                postAuthored(authoredNotifications.ingest(authored, at: now(), settings: state.settings, calendar: calendar,
                                                         isComplete: result.snapshot.authoredIsComplete))
                if mutedStages != authoredNotifications.mutedStages { saveAuthoredSuppression() }
            }
            tick()
            onSnapshot?(snapshot)
        case let .failed(error):
            authoredPagesSucceeded = false
            state.authoredIsComplete = !state.settings.trackAuthored
            state.authoredIsLoading = false
            state.authoredCappedIDs = nil
            state.status = .stale(lastSync: lastSync, problem: error.problem)
            if error == .notLoggedIn, !problemNotified {
                problemNotified = true
                post([NotificationPlanner.problem(error.problem)])
            }
            rebuild()
        }
    }

    private func updateAuthoredFilterMatches() {
        let filters = state.settings.filters
        let matched = Set(knownAuthored.values.lazy.filter { pr in
            filters.contains { $0.matches(pr, viewer: self.login) }
        }.map(\.id))
        if state.filteredAuthoredIDs != matched { state.filteredAuthoredIDs = matched }
        authoredNotifications.setExclusions(matched)
    }

    private func filteredSnapshot(_ snapshot: SyncSnapshot) -> SyncSnapshot {
        snapshot.applyingListFilters(state.settings.filters, viewer: login, knownReviews: knownReviews.values)
    }

    private func switchAccount(to viewer: String) {
        if let login { store.save(requests, login: login) }
        knownReviews.removeAll()
        knownAuthored.removeAll()
        authored = []
        locallyMergedIDs.removeAll()
        pendingAutoMerge.removeAll()
        let suppression = login == nil ? store.loadAuthoredSuppression(login: viewer) : .init(login: viewer)
        authoredNotifications = AuthoredNotificationPlanner(mutedStages: suppression.stages, snoozes: suppression.snoozes ?? [:])
        state.newAuthoredIDs = []
        login = viewer
        saveAuthoredSuppression()
        requests = store.loadState(login: viewer)
    }

    private func saveAuthoredSuppression() {
        guard let login else { return }
        store.save(Store.AuthoredSuppression(login: login, stages: authoredNotifications.mutedStages,
                                             snoozes: authoredNotifications.snoozes))
    }

    private func loadFixture(_ url: URL) {
        do {
            let fixture = try FixtureLoader.load(url, now: now())
            fixtureSnapshot = fixture
            applyFixture(fixture)
        } catch {
            apply(.failed(.badResponse("fixture: \(error.localizedDescription)")))
        }
    }

    private func applyFixture(_ fixture: FixtureLoader.Fixture) {
        let stamp = now()
        let authored = state.settings.trackAuthored ? fixture.authored.filter {
            $0.mergedExpiry.map { $0 > stamp } ?? true
        } : []
        let snapshot = SyncSnapshot(prs: fixture.reviews, isComplete: true, fetchedAt: stamp, authored: authored)
        apply(.synced(SyncResult(snapshot: snapshot, viewer: Self.fixtureViewer, orgs: [], capped: false, notice: nil)))
    }

    // MARK: Tick and rows

    private func startTicking() {
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                let seconds = Date().timeIntervalSince1970
                let untilNextMinute = (seconds / 60).rounded(.down) * 60 + 60 - seconds
                try? await Task.sleep(for: .seconds(untilNextMinute), tolerance: .seconds(1))
                self?.tick()
            }
        }
    }

    /// Expires snoozes, plans red reminders, and recomputes tiers.
    func tick() {
        let before = requests
        let planned = NotificationPlanner.tick(reviewsPassingFilters, &requests, settings: state.settings, now: now(),
                                               isStale: isStale, calendar: calendar)
        if requests != before { saveRequests() }
        post(planned)
        let stamp = now()
        let snoozes = authoredNotifications.snoozes
        authoredNotifications.expireSnoozes(at: stamp)
        if snoozes != authoredNotifications.snoozes { saveAuthoredSuppression() }
        if state.settings.trackAuthored, authoredPagesSucceeded, authoredRefreshRequiredSince == nil, !isStale {
            postAuthored(authoredNotifications.tick(at: stamp, settings: state.settings, calendar: calendar))
        }
        rebuild()
    }

    private func post(_ planned: [PlannedNotification]) {
        for notification in planned {
            if notification.kind == .newRequest {
                state.newRequestPulse += 1
                if let id = notification.rowID { state.newRowIDs.insert(id) }
            }
            onNotify?(notification)
        }
    }

    private func postAuthored(_ plan: AuthoredNotificationPlanner.Plan) {
        if !plan.cueIDs.isEmpty {
            state.newAuthoredIDs.formUnion(plan.cueIDs)
            state.newAuthoredPulse += 1
        }
        post(plan.banners)
    }

    private func saveRequests() {
        if let login { store.save(requests, login: login) }
    }

    private var reviewsPassingFilters: [WaitingPR] {
        let filters = state.settings.filters
        return filters.isEmpty ? prs : prs.filter { pr in !filters.contains { $0.matches(pr) } }
    }

    private func rebuild() {
        let now = now(), settings = state.settings
        var visible: [PRRow] = [], snoozed: [PRRow] = []
        for pr in reviewsPassingFilters {
            let level = RuleResolver.level(pr, settings)
            guard level != .hidden, !requests.hidden.contains(pr.requestKey) else { continue }
            let work = pr.waitingSince.map {
                WorkTime.elapsed(from: $0, to: now, config: settings.workHours, calendar: calendar)
            }
            let row = PRRow(
                pr: pr, level: level, tier: work.map { TierPolicy.tier(workSeconds: $0, settings.thresholds) } ?? .fresh,
                workSeconds: work, workSecondsToNextTier: work.flatMap {
                    TierPolicy.secondsToNextTier(workSeconds: $0, settings.thresholds)
                },
                snoozedUntil: requests.snoozes[pr.requestKey].flatMap { $0 > now ? $0 : nil }, computedAt: now)
            if row.snoozedUntil == nil { visible.append(row) } else { snoozed.append(row) }
        }
        state.rows = visible.sorted(by: Self.oldestFirst)
        state.snoozedRows = snoozed.sorted(by: Self.oldestFirst)
        let stillNew = state.newRowIDs.intersection(visible.map(\.id))   // reviewed, snoozed, or hidden: no longer new
        if stillNew != state.newRowIDs { state.newRowIDs = stillNew }
        state.isOffHours = !settings.workHours.weekdays.isEmpty
            && !WorkTime.isWorking(at: now, config: settings.workHours, calendar: calendar)
        rebuildAuthored(at: now)
        state.viewerLogin = login
        state.knownOrgs = knownOrgs()
    }

    private func rebuildAuthored(at stamp: Date) {
        mergedExpiryTask?.cancel()
        mergedExpiryTask = nil
        let settings = state.settings
        guard settings.trackAuthored else {
            if !state.authoredRows.isEmpty { state.authoredRows = [] }
            state.hasHiddenAuthoredRows = false
            if !state.authoredOrgs.isEmpty { state.authoredOrgs = [] }
            return
        }
        authored.removeAll { $0.mergedExpiry.map { $0 <= stamp } == true }
        let prs = authored.filter { settings.includeDrafts || !$0.isDraft }
        let rows = prs.compactMap { pr -> AuthoredRow? in
            guard !state.filteredAuthoredIDs.contains(pr.id) else { return nil }
            let level = AuthoredNotificationPlanner.level(for: pr, settings: settings)
            guard level != .hidden else { return nil }
            return AuthoredRow(pr: pr, level: level, isMuted: authoredNotifications.mutedStages[pr.id] != nil,
                               snoozedUntil: authoredNotifications.snoozedUntil(pr.id, at: stamp))
        }
        let hasHidden = rows.count { $0.pr.stage != .merged } < prs.count { $0.stage != .merged }
        if hasHidden != state.hasHiddenAuthoredRows { state.hasHiddenAuthoredRows = hasHidden }
        if rows != state.authoredRows { state.authoredRows = rows }
        let eligible = rows.filter { !$0.isSuppressed && ($0.needsYou || $0.pr.stage == .partial || $0.pr.stage == .merged) }
        let stillNew = state.newAuthoredIDs.intersection(eligible.map(\.id))
        if stillNew != state.newAuthoredIDs { state.newAuthoredIDs = stillNew }
        let counts = Dictionary(grouping: prs.filter { $0.stage != .merged }, by: { $0.owner.lowercased() }).mapValues(\.count)
        let orgs = Set(viewerOrgs.map { $0.lowercased() }).union(counts.keys).union(login.map { [$0.lowercased()] } ?? [])
        let summaries = orgs.sorted().map {
            OrgSummary(login: $0, isViewer: $0 == login?.lowercased(), waitingCount: counts[$0] ?? 0)
        }
        if summaries != state.authoredOrgs { state.authoredOrgs = summaries }
        guard let expiry = authored.compactMap(\.mergedExpiry).min() else { return }
        mergedExpiryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(expiry.timeIntervalSince(stamp))) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            self.rebuildAuthored(at: self.now())
        }
    }

    private static func oldestFirst(_ a: PRRow, _ b: PRRow) -> Bool {
        switch (a.pr.waitingSince, b.pr.waitingSince) {
        case let (x?, y?): x < y
        case (.some, nil): true
        case (nil, .some): false
        case (nil, nil): a.pr.repo == b.pr.repo ? a.pr.number < b.pr.number : a.pr.repo < b.pr.repo
        }
    }

    /// Viewer orgs, orgs seen in results, and the viewer's own login for personal repos.
    private func knownOrgs() -> [OrgSummary] {
        let counts = Dictionary(grouping: prs, by: \.owner).mapValues(\.count)
        let logins = Set(viewerOrgs).union(counts.keys).union(login.map { [$0] } ?? [])
        return logins.sorted { $0.lowercased() < $1.lowercased() }.map {
            OrgSummary(login: $0, isViewer: $0 == login, waitingCount: counts[$0] ?? 0)
        }
    }
}

@MainActor
func _makeEngine(_ state: NudgeState, _ fixtureURL: URL?) -> NudgeEngine {
    let source: NudgeController.Source = fixtureURL.map { .fixture($0) }
        ?? .github(GhTokenProvider(), GitHubClient(transport: URLSessionTransport()))
    return NudgeController(state: state, store: Store(defaults: .standard), source: source)
}
