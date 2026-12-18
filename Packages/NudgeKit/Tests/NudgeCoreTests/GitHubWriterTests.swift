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

    @MainActor private func controller(transport: FakeTransport, prs: [AuthoredPR]) -> (NudgeController, Store) {
        let store = Store(defaults: freshDefaults())
        var settings = NudgeSettings()
        settings.trackAuthored = true
        store.save(settings)
        let client = GitHubClient(transport: transport)
        let controller = NudgeController(state: NudgeState(), store: store, source: .github(FakeTokens(), client))
        controller.apply(.synced(SyncResult(snapshot: SyncSnapshot(prs: [], isComplete: true, fetchedAt: .now, authored: prs),
                                            viewer: "octocat", orgs: [], capped: false, notice: nil)))
        return (controller, store)
    }

    @MainActor @Test func cancellationDoesNotWriteOrRememberConsent() async {
        let transport = FakeTransport { _, _, _ in throw SyncError.badResponse("unexpected mutation") }
        let (controller, store) = controller(transport: transport, prs: [pr])
        let problem = await controller.writeAuthored(.merge, row: AuthoredRow(pr: pr), method: nil) { confirmation in
            #expect(confirmation.title == "Merge #1 into main with squash?")
            #expect(confirmation.detail.contains("undo this only on GitHub"))
            return nil
        }
        #expect(problem == nil)
        #expect(await transport.calls.isEmpty)
        #expect(store.confirmedWrites(login: "octocat", repo: pr.repo).isEmpty)
    }

    @MainActor @Test(arguments: [nil, MergeMethod.rebase] as [MergeMethod?])
    func usesDefaultOrExplicitAlternative(method: MergeMethod?) async throws {
        let id = pr.id
        let transport = FakeTransport { _, _, _ in .data(["mergePullRequest": ["pullRequest": ["id": id, "merged": true]]]) }
        let (controller, store) = controller(transport: transport, prs: [pr])
        let selected = method ?? .squash
        let problem = await controller.writeAuthored(.merge, row: AuthoredRow(pr: pr), method: method) {
            #expect($0.method == selected)
            return []
        }
        #expect(problem == nil)
        let input = try await input(from: transport)
        #expect(input["mergeMethod"] as? String == selected.rawValue)
        #expect(controller.state.authoredRows.first?.pr.stage == .merged)
        #expect(store.confirmedWrites(login: "octocat", repo: pr.repo) == ["merge"])
    }

    @MainActor @Test func scopeErrorOffersRepoScopeAndNeverRetries() async {
        let transport = FakeTransport { _, _, _ in
            FakeResponse(json: ["errors": [["type": "INSUFFICIENT_SCOPES", "message": "needs repo scope"]]])
        }
        let (controller, store) = controller(transport: transport, prs: [pr])
        let problem = await controller.writeAuthored(.merge, row: AuthoredRow(pr: pr), method: nil) { _ in [] }
        #expect(problem?.fix == "Run gh auth refresh -s repo")
        #expect(await transport.count("MergePullRequest") == 1)
        #expect(store.confirmedWrites(login: "octocat", repo: pr.repo).isEmpty)
    }

    @MainActor @Test func bannerMergeRequiresOptInAndUnchangedReadyRow() throws {
        let merge = try #require(AuthoredBanner.Merge(pr: pr))
        let state = NudgeState()
        state.settings.trackAuthored = true
        state.authoredRows = [AuthoredRow(pr: pr)]
        var intents = NudgeIntents()
        var writes = 0
        intents.merge = { row, method in
            #expect(row.id == pr.id)
            #expect(method == "SQUASH")
            writes += 1
        }
        #expect(!merge.perform(rowID: pr.id, state: state, intents: intents))
        state.settings.allowMergeFromBanners = true
        #expect(merge.perform(rowID: pr.id, state: state, intents: intents))
        var changed = pr
        changed.stage = .failing
        state.authoredRows = [AuthoredRow(pr: changed)]
        #expect(!merge.perform(rowID: pr.id, state: state, intents: intents))
        state.authoredRows = [AuthoredRow(pr: pr, isSuppressed: true)]
        #expect(!merge.perform(rowID: pr.id, state: state, intents: intents))
        #expect(writes == 1)
    }
}
