import Foundation

public enum MergeMethod: String, CaseIterable, Codable, Sendable {
    case squash = "SQUASH"
    case merge = "MERGE"
    case rebase = "REBASE"

    public var label: String {
        switch self {
        case .squash: "Squash"
        case .merge: "Merge commit"
        case .rebase: "Rebase"
        }
    }
}

public enum AuthoredWriteAction: String, Sendable {
    case merge, autoMerge, requestReview, nudgeReviewers

    public var label: String {
        switch self {
        case .merge: "Merge"
        case .autoMerge: "Merge when checks pass"
        case .requestReview: "Request review"
        case .nudgeReviewers: "Nudge reviewers"
        }
    }
}

public struct WriteReviewer: Hashable, Sendable {
    public enum Kind: Sendable { case user, team, bot }
    public let id: String
    public let name: String
    public let kind: Kind
}

public struct AuthoredWriteConfirmation: Sendable {
    public let action: AuthoredWriteAction
    public let pr: AuthoredPR
    public let method: MergeMethod?
    public let reviewers: [WriteReviewer]

    public var title: String {
        switch action {
        case .merge: "Merge #\(pr.number) into \(pr.baseRef) with \(method?.label.lowercased() ?? "GitHub")?"
        case .autoMerge: "Merge #\(pr.number) with \(method?.label.lowercased() ?? "GitHub") when checks pass?"
        case .requestReview: "Request review on #\(pr.number)?"
        case .nudgeReviewers: "Nudge reviewers on #\(pr.number)?"
        }
    }

    public var detail: String {
        let effect: String = switch action {
        case .merge: "This updates \(pr.baseRef)."
        case .autoMerge: "GitHub will merge into \(pr.baseRef) once its requirements are met."
        case .requestReview: "Choose a reviewer to request through GitHub."
        case .nudgeReviewers: "GitHub will re-request review from \(reviewers.map(\.name).joined(separator: ", "))."
        }
        return "\(pr.repo)\n\n\(effect) You can undo this only on GitHub."
    }
}

enum AuthoredWriteError: Error {
    case mergeBlocked, autoMergeUnavailable, methodUnavailable, noReviewers, changed, reviewerRejected
    case accountChanged, bannerDisabled, waitingForAutoMergeRefresh

    var problem: SyncProblem {
        switch self {
        case .mergeBlocked: SyncProblem(message: "GitHub blocked the merge.", fix: "Open the PR on GitHub to check merge requirements.")
        case .autoMergeUnavailable: SyncProblem(message: "GitHub couldn't enable auto-merge.", fix: "Check the repository's auto-merge settings and branch rules on GitHub.")
        case .methodUnavailable: SyncProblem(message: "This merge method is unavailable.", fix: "Choose an allowed method or check repository settings on GitHub.")
        case .noReviewers: SyncProblem(message: "No eligible reviewers found.", fix: "Open the PR on GitHub to choose a reviewer.")
        case .accountChanged: SyncProblem(message: "Your gh account changed.", fix: "Refresh Nudge and check which GitHub account is active before trying again.")
        case .bannerDisabled: SyncProblem(message: "Merge from banners is off.", fix: "Open the pull request in Nudge or on GitHub to merge it.")
        case .waitingForAutoMergeRefresh: SyncProblem(message: "Auto-merge was enabled.", fix: "Refresh the list to see its current status.")
        case .changed: SyncProblem(message: "This pull request changed.", fix: "Refresh the list and check the pull request before trying again.")
        case .reviewerRejected: SyncProblem(message: "GitHub rejected the review request.", fix: "Open the PR on GitHub to check reviewer access.")
        }
    }
}

struct GitHubWriter {
    let client: GitHubClient

    private struct Viewer: Decodable, Sendable { let login: String }
    private struct ViewerData: Decodable, Sendable { let viewer: Viewer }

    /// Returns the exact credential whose viewer was verified, so the mutation cannot pick up a different token.
    func verifiedToken(from tokens: TokenProviding, for login: String) async throws -> String {
        let token = try await tokens.token(refresh: true)
        let (data, errors) = try await client.query("query WriteViewer { viewer { login } }", [:], token: token,
                                                    as: ViewerData.self)
        guard errors.isEmpty, data.viewer.login.caseInsensitiveCompare(login) == .orderedSame else {
            throw AuthoredWriteError.accountChanged
        }
        return token
    }

    private struct Input: Encodable {
        let pullRequestId: String
        var mergeMethod: String?
        var expectedHeadOid: String?
        var userIds: [String]?
        var teamIds: [String]?
        var botIds: [String]?
        var union: Bool?
    }

    private struct Variables: Encodable { let input: Input }

    private struct Result: Decodable, Sendable {
        struct Payload: Decodable, Sendable {
            struct PR: Decodable, Sendable {
                let id: String
                let merged: Bool?
                let autoMergeRequest: AuthoredNode.AutoMergeRequest?
            }
            let pullRequest: PR?
        }
        let mergePullRequest: Payload?
        let enablePullRequestAutoMerge: Payload?
        let requestReviews: Payload?
    }

    func perform(_ action: AuthoredWriteAction, pr: AuthoredPR, method: MergeMethod?,
                 reviewers: [WriteReviewer] = [], token: String) async throws {
        try Task.checkCancellation()
        var input = Input(pullRequestId: pr.id)
        let mutation: String
        switch action {
        case .merge, .autoMerge:
            guard let method, pr.mergeMethods.contains(method) else { throw AuthoredWriteError.methodUnavailable }
            if action == .merge {
                guard pr.stage == .ready, !pr.githubReportsMergeBlocked else { throw AuthoredWriteError.mergeBlocked }
                mutation = Self.merge
            } else {
                guard pr.autoMergeAllowed, !pr.autoMergeEnabled else { throw AuthoredWriteError.autoMergeUnavailable }
                mutation = Self.autoMerge
            }
            input.mergeMethod = method.rawValue
            input.expectedHeadOid = pr.headOID
        case .requestReview, .nudgeReviewers:
            guard !reviewers.isEmpty else { throw AuthoredWriteError.noReviewers }
            input.userIds = reviewers.filter { $0.kind == .user }.map(\.id)
            input.teamIds = reviewers.filter { $0.kind == .team }.map(\.id)
            input.botIds = reviewers.filter { $0.kind == .bot }.map(\.id)
            input.union = true
            mutation = Self.requestReviews
        }

        do {
            let (result, _) = try await client.query(mutation, variables: Variables(input: input), token: token,
                                                     as: Result.self, mutation: true)
            switch action {
            case .merge:
                guard result.mergePullRequest?.pullRequest?.id == pr.id,
                      result.mergePullRequest?.pullRequest?.merged == true else { throw AuthoredWriteError.mergeBlocked }
            case .autoMerge:
                guard result.enablePullRequestAutoMerge?.pullRequest?.id == pr.id,
                      result.enablePullRequestAutoMerge?.pullRequest?.autoMergeRequest != nil else {
                    throw AuthoredWriteError.autoMergeUnavailable
                }
            case .requestReview, .nudgeReviewers:
                guard result.requestReviews?.pullRequest?.id == pr.id else { throw AuthoredWriteError.reviewerRejected }
            }
        } catch let rejection as GitHubClient.Rejection {
            let reason = rejection.message.lowercased()
            if reason.contains("head") && (reason.contains("oid") || reason.contains("sha")) { throw AuthoredWriteError.changed }
            if reason.contains("not allowed") && ["squash", "rebase", "merge commit"].contains(where: reason.contains) {
                throw AuthoredWriteError.methodUnavailable
            }
            switch action {
            case .merge: throw AuthoredWriteError.mergeBlocked
            case .autoMerge: throw AuthoredWriteError.autoMergeUnavailable
            case .requestReview, .nudgeReviewers: throw AuthoredWriteError.reviewerRejected
            }
        }
    }

    func suggestedReviewers(pr: AuthoredPR, viewer: String, token: String) async throws -> [WriteReviewer] {
        struct Data: Decodable, Sendable {
            struct Node: Decodable, Sendable {
                struct Suggestion: Decodable, Sendable {
                    struct User: Decodable, Sendable { let id: String; let login: String }
                    let reviewer: User
                }
                let suggestedReviewers: [Suggestion]?
            }
            let node: Node?
        }
        let (data, errors) = try await client.query(Self.suggestions, ["id": pr.id], token: token, as: Data.self)
        guard errors.isEmpty else { throw AuthoredWriteError.noReviewers }
        return (data.node?.suggestedReviewers ?? []).map(\.reviewer)
            .filter { $0.login.caseInsensitiveCompare(viewer) != .orderedSame }
            .map { WriteReviewer(id: $0.id, name: $0.login, kind: .user) }
    }

    private static let merge = """
    mutation MergePullRequest($input: MergePullRequestInput!) {
      mergePullRequest(input: $input) { pullRequest { id merged } }
    }
    """

    private static let autoMerge = """
    mutation EnablePullRequestAutoMerge($input: EnablePullRequestAutoMergeInput!) {
      enablePullRequestAutoMerge(input: $input) { pullRequest { id autoMergeRequest { enabledAt } } }
    }
    """

    private static let requestReviews = """
    mutation RequestReviews($input: RequestReviewsInput!) {
      requestReviews(input: $input) { pullRequest { id } }
    }
    """

    private static let suggestions = """
    query SuggestedReviewers($id: ID!) {
      node(id: $id) { ... on PullRequest { suggestedReviewers { reviewer { id login } } } }
    }
    """
}
