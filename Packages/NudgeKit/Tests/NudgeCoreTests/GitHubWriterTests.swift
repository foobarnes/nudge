import Foundation
@testable import NudgeCore
import Testing

@Suite struct GitHubWriterTests {
    private let pr = AuthoredPR(
        prID: "PR_1", repo: "acme/api", title: "Fix token refresh", headRef: "fix-refresh",
        baseRef: "main", number: 1, url: URL(string: "https://github.com/acme/api/pull/1")!,
        createdAt: iso("2026-01-05T10:00:00Z"), stage: .ready,
        track: Track(checks: .passed, reviews: .approved, merge: .mergeable),
        autoMergeAllowed: true, defaultMergeMethod: "SQUASH", mergeMethods: [.merge, .squash, .rebase], headOID: "commit-1"
    )

    private var reviewers: [WriteReviewer] {
        [WriteReviewer(id: "U_1", name: "alice", kind: .user),
         WriteReviewer(id: "T_1", name: "acme/backend", kind: .team)]
    }

    private func writer(_ handler: @escaping FakeTransport.Handler) -> (GitHubWriter, FakeTransport) {
        let transport = FakeTransport(handler)
        let client = GitHubClient(transport: transport, now: { iso("2026-01-05T12:00:00Z") })
        return (GitHubWriter(client: client), transport)
    }

    private func input(from transport: FakeTransport) async throws -> JSON {
        let body = try #require(await transport.mutationBodies.last)
        let request = try #require(try JSONSerialization.jsonObject(with: body) as? JSON)
        let variables = try #require(request["variables"] as? JSON)
        return try #require(variables["input"] as? JSON)
    }

    @Test func mergesPullRequest() async throws {
        let id = pr.prID
        let (writer, transport) = writer { _, _, _ in
            .data(["mergePullRequest": ["pullRequest": ["id": id, "merged": true]]])
        }
        try await writer.perform(.merge, pr: pr, method: .squash, token: "t")
        #expect(await transport.count("MergePullRequest") == 1)
        let input = try await input(from: transport)
        #expect(input["pullRequestId"] as? String == id)
        #expect(input["mergeMethod"] as? String == "SQUASH")
        #expect(input["expectedHeadOid"] as? String == "commit-1")
    }

    @Test func enablesAutoMerge() async throws {
        let id = pr.prID
        let (writer, transport) = writer { _, _, _ in
            .data(["enablePullRequestAutoMerge": ["pullRequest": [
                "id": id, "autoMergeRequest": ["enabledAt": "2026-01-05T12:00:00Z"],
            ]]])
        }
        try await writer.perform(.autoMerge, pr: pr, method: .squash, token: "t")
        #expect(await transport.count("EnablePullRequestAutoMerge") == 1)
        let input = try await input(from: transport)
        #expect(input["mergeMethod"] as? String == "SQUASH")
        #expect(input["expectedHeadOid"] as? String == "commit-1")
    }

    @Test func requestsReviews() async throws {
        let id = pr.prID
        let (writer, transport) = writer { _, _, _ in
            .data(["requestReviews": ["pullRequest": ["id": id]]])
        }
        try await writer.perform(.requestReview, pr: pr, method: nil, reviewers: reviewers, token: "t")
        #expect(await transport.count("RequestReviews") == 1)
    }

    @Test func nudgesReviewers() async throws {
        let id = pr.prID
        let (writer, transport) = writer { _, _, _ in
            .data(["requestReviews": ["pullRequest": ["id": id]]])
        }
        try await writer.perform(.nudgeReviewers, pr: pr, method: nil, reviewers: reviewers, token: "t")
        #expect(await transport.count("RequestReviews") == 1)
        let input = try await input(from: transport)
        #expect(input["pullRequestId"] as? String == id)
        #expect(input["userIds"] as? [String] == ["U_1"])
        #expect(input["teamIds"] as? [String] == ["T_1"])
        #expect(input["union"] as? Bool == true)
    }

    @Test func rejectsEmptyNudgeWithoutSendingRequest() async throws {
        let (writer, transport) = writer { operation, _, _ in
            throw SyncError.badResponse("unexpected \(operation)")
        }
        await #expect {
            try await writer.perform(.nudgeReviewers, pr: pr, method: nil, reviewers: [], token: "t")
        } throws: { error in
            guard let error = error as? AuthoredWriteError, case .noReviewers = error else { return false }
            return true
        }
        #expect(await transport.calls.isEmpty)
    }

    @Test func throwsOnInsufficientScopesWithoutRetrying() async throws {
        let (writer, transport) = writer { _, _, _ in
            FakeResponse(json: ["errors": [["type": "INSUFFICIENT_SCOPES", "message": "needs repo scope"]]])
        }
        await #expect(throws: SyncError.insufficientScopes) {
            try await writer.perform(.merge, pr: pr, method: .squash, token: "t")
        }
        #expect(await transport.count("MergePullRequest") == 1)
    }

    @Test func mapsGitHubMergeRejectionToMergeBlocked() async throws {
        let (writer, transport) = writer { _, _, _ in
            .data(["mergePullRequest": NSNull()], errors: [[
                "type": "UNPROCESSABLE", "path": ["mergePullRequest"],
                "message": "Pull request is not mergeable due to branch protection rules.",
            ]])
        }
        await #expect {
            try await writer.perform(.merge, pr: pr, method: .squash, token: "t")
        } throws: { error in
            guard let error = error as? AuthoredWriteError, case .mergeBlocked = error else { return false }
            return true
        }
        #expect(await transport.count("MergePullRequest") == 1)
    }

    @Test func mapsRepositoryAutoMergePolicyToAutoMergeUnavailable() async throws {
        let (writer, transport) = writer { _, _, _ in
            .data(["enablePullRequestAutoMerge": NSNull()], errors: [[
                "type": "UNPROCESSABLE", "path": ["enablePullRequestAutoMerge"],
                "message": "Auto merge is not allowed for this repository.",
            ]])
        }
        await #expect {
            try await writer.perform(.autoMerge, pr: pr, method: .squash, token: "t")
        } throws: { error in
            guard let error = error as? AuthoredWriteError, case .autoMergeUnavailable = error else { return false }
            return true
        }
        #expect(await transport.count("EnablePullRequestAutoMerge") == 1)
    }

    @Test func mapsDisallowedMergeMethodToMethodUnavailable() async throws {
        let (writer, transport) = writer { _, _, _ in
            .data(["mergePullRequest": NSNull()], errors: [[
                "type": "UNPROCESSABLE", "path": ["mergePullRequest"],
                "message": "Rebase merging is not allowed for this repository.",
            ]])
        }
        await #expect {
            try await writer.perform(.merge, pr: pr, method: .rebase, token: "t")
        } throws: { error in
            guard let error = error as? AuthoredWriteError, case .methodUnavailable = error else { return false }
            return true
        }
        #expect(await transport.count("MergePullRequest") == 1)
    }

    @Test(arguments: [500, 429])
    func throwsOnHTTPFailureWithoutRetrying(status: Int) async throws {
        let mutations: [(AuthoredWriteAction, MergeMethod?, String)] = [
            (.merge, .squash, "MergePullRequest"),
            (.autoMerge, .squash, "EnablePullRequestAutoMerge"),
            (.requestReview, nil, "RequestReviews"),
            (.nudgeReviewers, nil, "RequestReviews"),
        ]
        let headers = status == 429 ? ["retry-after": "30"] : [:]
        for (action, method, operation) in mutations {
            let (writer, transport) = writer { _, _, _ in
                FakeResponse(status: status, headers: headers, json: [:])
            }
            await #expect(throws: (any Error).self) {
                try await writer.perform(action, pr: pr, method: method, reviewers: reviewers, token: "t")
            }
            #expect(await transport.count(operation) == 1, "\(action) on HTTP \(status)")
            #expect(await transport.calls.count == 1)
        }
    }

    @MainActor private func controller(transport: FakeTransport, prs: [AuthoredPR],
                                       tokens: FakeTokens = FakeTokens()) -> (NudgeController, Store) {
        let store = Store(defaults: freshDefaults())
        var settings = NudgeSettings()
        settings.trackAuthored = true
        store.save(settings)
        let client = GitHubClient(transport: transport)
        let controller = NudgeController(state: NudgeState(), store: store, source: .github(tokens, client))
        controller.apply(.synced(SyncResult(snapshot: SyncSnapshot(prs: [], isComplete: true, fetchedAt: .now, authored: prs),
                                            viewer: "octocat", orgs: [], capped: false, notice: nil)))
        return (controller, store)
    }

    @MainActor @Test func cancellationDoesNotWriteOrRememberConsent() async {
        let transport = FakeTransport { operation, _, _ in
            if operation == "WriteViewer" { return .data(["viewer": ["login": "octocat"]]) }
            throw SyncError.badResponse("unexpected mutation")
        }
        let (controller, store) = controller(transport: transport, prs: [pr])
        let problem = await controller.writeAuthored(.merge, row: AuthoredRow(pr: pr), method: nil) { confirmation in
            #expect(confirmation.title == "Merge #1 into main with squash?")
            #expect(confirmation.detail.contains("undo this only on GitHub"))
            return nil
        }
        #expect(problem == nil)
        #expect(await transport.count("WriteViewer") == 1)
        #expect(await transport.mutationBodies.isEmpty)
        #expect(store.confirmedWrites(login: "octocat", repo: pr.repo).isEmpty)
    }

    @MainActor @Test(arguments: [nil, MergeMethod.rebase] as [MergeMethod?])
    func usesDefaultOrExplicitAlternative(method: MergeMethod?) async throws {
        let id = pr.id
        let transport = FakeTransport { operation, _, _ in
            if operation == "WriteViewer" { return .data(["viewer": ["login": "octocat"]]) }
            return .data(["mergePullRequest": ["pullRequest": ["id": id, "merged": true]]])
        }
        let (controller, store) = controller(transport: transport, prs: [pr])
        let selected = method ?? .squash
        let problem = await controller.writeAuthored(.merge, row: AuthoredRow(pr: pr), method: method) {
            #expect($0.method == selected)
            #expect($0.title == "Merge #1 into main with \(selected.label.lowercased())?")
            return []
        }
        #expect(problem == nil)
        let input = try await input(from: transport)
        #expect(input["mergeMethod"] as? String == selected.rawValue)
        #expect(controller.state.authoredRows.first?.pr.stage == .merged)
        #expect(store.confirmedWrites(login: "octocat", repo: pr.repo) == ["merge"])
    }

    @Test(arguments: [
        ([MergeMethod.rebase], "SQUASH", MergeMethod.rebase),
        ([.merge, .squash, .rebase], "SQUASH", .squash),
        ([.merge, .rebase], "SQUASH", nil),
    ])
    func choosesOnlyEnabledOrViewerEffectiveMethod(scenario: ([MergeMethod], String, MergeMethod?)) {
        let (allowed, viewerMethod, expected) = scenario
        let row = AuthoredPR(prID: pr.id, repo: pr.repo, title: pr.title, headRef: pr.headRef, baseRef: pr.baseRef,
                             number: pr.number, url: pr.url, createdAt: pr.createdAt, stage: .ready,
                             defaultMergeMethod: viewerMethod, mergeMethods: allowed, headOID: pr.headOID)
        #expect(row.selectedMergeMethod == expected)
        #expect(AuthoredBanner.Merge(pr: row)?.method == expected)
    }

    @MainActor @Test func scopeErrorOffersRepoScopeAndNeverRetries() async {
        let transport = FakeTransport { operation, _, _ in
            if operation == "WriteViewer" { return .data(["viewer": ["login": "octocat"]]) }
            return FakeResponse(json: ["errors": [["type": "INSUFFICIENT_SCOPES", "message": "needs repo scope"]]])
        }
        let (controller, store) = controller(transport: transport, prs: [pr])
        let problem = await controller.writeAuthored(.merge, row: AuthoredRow(pr: pr), method: nil) { _ in [] }
        #expect(problem?.fix == "Run gh auth refresh -s repo")
        #expect(await transport.count("MergePullRequest") == 1)
        #expect(store.confirmedWrites(login: "octocat", repo: pr.repo).isEmpty)
    }

    @MainActor @Test(arguments: [true, false])
    func checksTokenViewerBeforeConsentAndAgainAfterConfirmation(savedConsent: Bool) async {
        let id = pr.id
        let tokens = FakeTokens(["initial", savedConsent ? "wrong" : "same", "wrong"])
        let transport = FakeTransport { operation, _, token in
            switch operation {
            case "WriteViewer": return .data(["viewer": ["login": token == "wrong" ? "other-account" : "octocat"]])
            case "MergePullRequest": return .data(["mergePullRequest": ["pullRequest": ["id": id, "merged": true]]])
            default: throw SyncError.badResponse("Unexpected operation")
            }
        }
        let (controller, store) = controller(transport: transport, prs: [pr], tokens: tokens)
        if savedConsent { store.confirmWrite(.merge, login: "octocat", repo: pr.repo) }
        var prompts = 0
        let problem = await controller.writeAuthored(.merge, row: AuthoredRow(pr: pr), method: nil) { _ in
            prompts += 1
            return []
        }
        #expect(problem?.message == "Your gh account changed.")
        #expect(prompts == (savedConsent ? 0 : 1))
        #expect(await transport.count("WriteViewer") == (savedConsent ? 1 : 2))
        #expect(await transport.count("MergePullRequest") == 0)
        #expect(store.confirmedWrites(login: "octocat", repo: pr.repo).contains("merge") == savedConsent)
    }

    @MainActor @Test func usesTheReverifiedTokenAfterConfirmation() async {
        let id = pr.id
        let tokens = FakeTokens(["initial", "old", "new"])
        let transport = FakeTransport { operation, _, token in
            if operation == "WriteViewer" { return .data(["viewer": ["login": "octocat"]]) }
            #expect(operation == "MergePullRequest")
            #expect(token == "new")
            return .data(["mergePullRequest": ["pullRequest": ["id": id, "merged": true]]])
        }
        let (controller, _) = controller(transport: transport, prs: [pr], tokens: tokens)
        let problem = await controller.writeAuthored(.merge, row: AuthoredRow(pr: pr), method: nil) { _ in [] }
        #expect(problem == nil)
        #expect(await transport.count("WriteViewer") == 2)
        #expect(await transport.count("MergePullRequest") == 1)
    }

    @MainActor @Test func rechecksBannerOptInAfterConfirmation() async throws {
        let id = pr.id
        let transport = FakeTransport { operation, _, _ in
            if operation == "WriteViewer" { return .data(["viewer": ["login": "octocat"]]) }
            return .data(["mergePullRequest": ["pullRequest": ["id": id, "merged": true]]])
        }
        let (controller, store) = controller(transport: transport, prs: [pr])
        let banner = try #require(AuthoredBanner.Merge(pr: pr))
        controller.updateSettings { $0.allowMergeFromBanners = true }
        var write: Task<SyncProblem?, Never>?
        var intents = NudgeIntents()
        intents.mergeFromBanner = { row, banner in
            write = Task {
                await controller.writeAuthored(.merge, row: row, method: banner.method, banner: banner) { _ in
                    controller.updateSettings { $0.allowMergeFromBanners = false }
                    return []
                }
            }
        }
        #expect(banner.perform(rowID: id, state: controller.state, intents: intents))
        let task = try #require(write)
        let problem = await task.value
        #expect(problem?.message == "Merge from banners is off.")
        #expect(await transport.count("MergePullRequest") == 0)
        #expect(store.confirmedWrites(login: "octocat", repo: pr.repo).isEmpty)
    }

    @MainActor @Test(arguments: [AuthoredWriteAction.merge, .autoMerge], [true, false])
    func explicitSelectionStillConfirmsAfterViewerChoiceChanges(action: AuthoredWriteAction, explicit: Bool) async throws {
        let stage: Stage = action == .merge ? .ready : .runningApproved
        func pullRequest(viewerMethod: String?) -> AuthoredPR {
            AuthoredPR(prID: pr.id, repo: pr.repo, title: pr.title, headRef: pr.headRef, baseRef: pr.baseRef,
                       number: pr.number, url: pr.url, createdAt: pr.createdAt, stage: stage,
                       autoMergeAllowed: true, defaultMergeMethod: viewerMethod, mergeMethods: [.squash, .rebase],
                       headOID: pr.headOID)
        }
        let selectedRow = AuthoredRow(pr: pullRequest(viewerMethod: action == .merge ? "SQUASH" : nil))
        let current = pullRequest(viewerMethod: "REBASE")
        let id = current.id
        let transport = FakeTransport { operation, _, _ in
            switch operation {
            case "WriteViewer": return .data(["viewer": ["login": "octocat"]])
            case "MergePullRequest": return .data(["mergePullRequest": ["pullRequest": ["id": id, "merged": true]]])
            case "EnablePullRequestAutoMerge":
                return .data(["enablePullRequestAutoMerge": ["pullRequest": ["id": id,
                              "autoMergeRequest": ["enabledAt": "2026-12-18T12:00:00Z"]]]])
            default: throw SyncError.badResponse("Unexpected operation")
            }
        }
        let (controller, store) = controller(transport: transport, prs: [selectedRow.pr])
        store.confirmWrite(action, login: "octocat", repo: current.repo)
        controller.apply(.synced(SyncResult(snapshot: SyncSnapshot(prs: [], isComplete: true, fetchedAt: .now,
                                                                   authored: [current]), viewer: "octocat",
                                            orgs: [], capped: false, notice: nil)))
        let title = action == .merge ? "Merge #1 into main with rebase?" : "Merge #1 with rebase when checks pass?"
        if explicit {
            var cancelledPrompts = 0
            let cancelled = await controller.writeAuthored(action, row: selectedRow, method: .rebase) { confirmation in
                cancelledPrompts += 1
                #expect(confirmation.title == title)
                return nil
            }
            let mutationsAfterCancel = await transport.mutationBodies.count
            #expect(cancelled == nil)
            #expect(cancelledPrompts == 1)
            #expect(mutationsAfterCancel == 0)
        }

        var acceptedPrompts = 0
        let row = explicit ? selectedRow : AuthoredRow(pr: current)
        let result = await controller.writeAuthored(action, row: row, method: explicit ? .rebase : nil) { confirmation in
            acceptedPrompts += 1
            #expect(confirmation.title == title)
            return []
        }
        #expect(result == nil)
        #expect(acceptedPrompts == (explicit ? 1 : 0))
        _ = await controller.writeAuthored(action, row: row, method: explicit ? .rebase : nil) { _ in
            Issue.record("A repeat after success must not reach confirmation")
            return nil
        }
        let operation = action == .merge ? "MergePullRequest" : "EnablePullRequestAutoMerge"
        let sent = await transport.count(operation)
        let total = await transport.mutationBodies.count
        #expect(sent == 1)
        #expect(total == 1)
        let variables = try await input(from: transport)
        #expect(variables["mergeMethod"] as? String == "REBASE")
        #expect(variables["expectedHeadOid"] as? String == current.headOID)
    }

    @MainActor @Test func explicitAutoMergeMethodWorksWithoutAViewerChoice() async throws {
        let running = AuthoredPR(prID: pr.id, repo: pr.repo, title: pr.title, headRef: pr.headRef, baseRef: pr.baseRef,
                                 number: pr.number, url: pr.url, createdAt: pr.createdAt, stage: .runningApproved,
                                 autoMergeAllowed: true, defaultMergeMethod: "MERGE", mergeMethods: [.squash, .rebase],
                                 headOID: pr.headOID)
        let id = running.id
        let transport = FakeTransport { operation, _, _ in
            if operation == "WriteViewer" { return .data(["viewer": ["login": "octocat"]]) }
            return .data(["enablePullRequestAutoMerge": ["pullRequest": ["id": id,
                        "autoMergeRequest": ["enabledAt": "2026-12-18T12:00:00Z"]]]])
        }
        let (controller, store) = controller(transport: transport, prs: [running])
        store.confirmWrite(.autoMerge, login: "octocat", repo: running.repo)
        let row = AuthoredRow(pr: running)
        let unavailable = await controller.writeAuthored(.autoMerge, row: row, method: nil) { _ in
            Issue.record("An unknown implicit method must not reach confirmation")
            return nil
        }
        #expect(unavailable?.message == "This merge method is unavailable.")
        #expect(await transport.mutationBodies.isEmpty)

        var confirmations = 0
        let result = await controller.writeAuthored(.autoMerge, row: row, method: .rebase) { confirmation in
            confirmations += 1
            #expect(confirmation.title == "Merge #1 with rebase when checks pass?")
            return []
        }
        #expect(result == nil)
        #expect(confirmations == 1)
        #expect(await transport.count("EnablePullRequestAutoMerge") == 1)
        #expect(await transport.count("MergePullRequest") == 0)
        let variables = try await input(from: transport)
        #expect(variables["mergeMethod"] as? String == "REBASE")
        #expect(variables["expectedHeadOid"] as? String == running.headOID)
    }

    @MainActor @Test func autoMergeCanRecoverFromFailureButDoesNotRepeatAfterSuccess() async {
        var running = pr
        running.stage = .runningApproved
        let id = running.id
        let transport = FakeTransport { operation, _, token in
            if operation == "WriteViewer" { return .data(["viewer": ["login": "octocat"]]) }
            if token == "reject" { return FakeResponse(status: 500, json: [:]) }
            return .data(["enablePullRequestAutoMerge": ["pullRequest": ["id": id,
                        "autoMergeRequest": ["enabledAt": "2026-12-18T12:00:00Z"]]]])
        }
        let tokens = FakeTokens(["initial", "read", "reject", "read", "accept"])
        let (controller, store) = controller(transport: transport, prs: [running], tokens: tokens)
        func attempt() async -> SyncProblem? {
            await controller.writeAuthored(.autoMerge, row: AuthoredRow(pr: running), method: nil) { _ in [] }
        }
        let failure = await attempt()
        #expect(failure != nil)
        #expect(store.confirmedWrites(login: "octocat", repo: pr.repo).isEmpty)
        let staleFetch = Date.now
        let success = await attempt()
        #expect(success == nil)
        func apply(fetchedAt: Date) {
            controller.apply(.synced(SyncResult(snapshot: SyncSnapshot(prs: [], isComplete: true, fetchedAt: fetchedAt,
                                                                       authored: [running]), viewer: "octocat",
                                                orgs: [], capped: false, notice: nil)))
        }
        _ = await attempt()
        apply(fetchedAt: staleFetch)
        _ = await attempt()
        #expect(await transport.count("EnablePullRequestAutoMerge") == 2)
        apply(fetchedAt: .now)
        let recovered = await attempt()
        #expect(recovered == nil)
        #expect(await transport.count("EnablePullRequestAutoMerge") == 3)
    }

    @MainActor @Test func bannerMergeRequiresOptInAndUnchangedReadyRow() throws {
        let merge = try #require(AuthoredBanner.Merge(pr: pr))
        let state = NudgeState()
        state.settings.trackAuthored = true
        state.authoredRows = [AuthoredRow(pr: pr)]
        var intents = NudgeIntents()
        var writes = 0
        intents.mergeFromBanner = { row, payload in
            #expect(row.id == pr.id)
            #expect(payload.method == .squash)
            writes += 1
        }
        #expect(!merge.perform(rowID: pr.id, state: state, intents: intents))
        state.settings.allowMergeFromBanners = true
        #expect(merge.perform(rowID: pr.id, state: state, intents: intents))
        var changed = pr
        changed.stage = .failing
        state.authoredRows = [AuthoredRow(pr: changed)]
        #expect(!merge.perform(rowID: pr.id, state: state, intents: intents))
        state.authoredRows = [AuthoredRow(pr: pr, isMuted: true)]
        #expect(!merge.perform(rowID: pr.id, state: state, intents: intents))
        state.authoredRows = [AuthoredRow(pr: pr, snoozedUntil: .distantFuture)]
        #expect(!merge.perform(rowID: pr.id, state: state, intents: intents))
        #expect(writes == 1)
    }
}
