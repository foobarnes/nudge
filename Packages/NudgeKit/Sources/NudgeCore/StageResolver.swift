import Foundation

enum StageResolver {
    private static let failedStates: Set<String> = [
        "FAILURE", "ERROR", "ACTION_REQUIRED", "CANCELLED", "STALE", "STARTUP_FAILURE", "TIMED_OUT"
    ]
    private static let runningStates: Set<String> = [
        "EXPECTED", "PENDING", "QUEUED", "IN_PROGRESS", "REQUESTED", "WAITING", "PENDING_DEPLOYMENT"
    ]

    static func resolve(_ node: AuthoredNode, viewer: String, now: Date) -> AuthoredPR {
        let commit = node.commits?.nodes.compactMap { $0 }.last?.commit
        let pushedAt = commit?.committedDate
        let submitted = submittedReviews(node, viewer: viewer)
        var seen = Set<String>()
        let reviews = submitted.filter { seen.insert($0.login.lowercased()).inserted && $0.review.state != "DISMISSED" }
        let changes = reviews.filter { $0.review.state == "CHANGES_REQUESTED" }
        let approvals = reviews.filter { $0.review.state == "APPROVED" }
        let comments = reviews.filter {
            $0.review.state == "COMMENTED" && $0.review.submittedAt.map { $0 > (pushedAt ?? node.createdAt) } == true
        }
        let reviewers = reviewerStates(node, reviews: reviews, viewer: viewer)
        let pending = reviewers.contains { $0.verdict == .pending }
        let requestedChanges = node.reviewDecision == "CHANGES_REQUESTED" || !changes.isEmpty
        let approved = node.reviewDecision == "APPROVED" || (node.reviewDecision == nil && !approvals.isEmpty)
        let rollup = commit?.statusCheckRollup
        let checks = rollup?.contexts.nodes.compactMap { $0 } ?? []
        let failing = checks.filter { failedStates.contains($0.conclusion ?? $0.state ?? "") }
        let running = checks.filter { runningStates.contains($0.status ?? $0.state ?? "") }
        let checkTrack: Track.Checks = switch rollup?.state {
        case "FAILURE", "ERROR": .failed
        case "PENDING", "EXPECTED": .running
        case "SUCCESS": .passed
        case nil: .none
        default: .running
        }
        let conflict = node.mergeable == "CONFLICTING" || node.mergeStateStatus == "DIRTY"
        let checksSettled = checkTrack == .passed || checkTrack == .none
        let canMerge = !conflict && checksSettled && node.mergeable == "MERGEABLE"
            && ["CLEAN", "HAS_HOOKS"].contains(node.mergeStateStatus)
        let reviewsTrack: Track.Reviews = if requestedChanges { .changes }
            else if !comments.isEmpty { .comments }
            else if approved { .approved }
            else if !approvals.isEmpty { .partial }
            else if pending { .pending }
            else { .none }

        let stage: Stage
        let since: Date?
        let latestCheck = checks.compactMap { $0.completedAt ?? $0.startedAt ?? $0.createdAt }.max()
        let latestApproval = approvals.first?.review.submittedAt
        switch () {
        case _ where node.state == "MERGED": (stage, since) = (.merged, node.mergedAt ?? now)
        case _ where node.isDraft: (stage, since) = (.draft, node.createdAt)
        case _ where checkTrack == .failed:
            (stage, since) = (.failing, newest(pushedAt, failing.compactMap { $0.completedAt ?? $0.createdAt }.max()))
        case _ where requestedChanges: (stage, since) = (.changes, newest(pushedAt, changes.first?.review.submittedAt))
        case _ where !comments.isEmpty: (stage, since) = (.comments, comments.first?.review.submittedAt)
        case _ where conflict: (stage, since) = (.conflict, pushedAt)
        case _ where !pending && reviews.isEmpty && !approved: (stage, since) = (.noReviewer, node.createdAt)
        case _ where approved && canMerge:
            (stage, since) = (.ready, newest(pushedAt, latestApproval, latestCheck))
        case _ where approved && checkTrack == .running:
            (stage, since) = (.runningApproved, newest(pushedAt, latestApproval, latestCheck))
        case _ where !approvals.isEmpty && pending: (stage, since) = (.partial, latestApproval ?? pushedAt)
        case _ where pending: (stage, since) = (.inReview, pushedAt)
        case _ where checkTrack == .running: (stage, since) = (.running, newest(pushedAt, latestCheck))
        default: (stage, since) = (.blocked, newest(pushedAt, latestApproval, latestCheck))
        }

        let failedCount = count(in: rollup?.contexts, states: failedStates) ?? failing.count
        let runningCount = count(in: rollup?.contexts, states: runningStates) ?? running.count
        let feedback = (changes + comments).max { reviewDate($0.review) < reviewDate($1.review) }
        let notificationReview: SubmittedReview? = switch stage {
        case .changes: changes.first
        case .comments: comments.first
        default: nil
        }
        let attribution = notificationReview.map { item -> AuthoredPR.NotificationReview in
            let excerpt = [item.review.bodyText, item.review.firstInlineBodyText]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }?.split(whereSeparator: \.isNewline).first.map { String($0.prefix(300)) }
            return AuthoredPR.NotificationReview(author: item.login, excerpt: excerpt,
                                                 inlineCommentCount: item.review.comments?.totalCount ?? 0)
        }
        // A push clears the comments stage, not the review text available to an action.
        let actionReview = submitted.first { ["CHANGES_REQUESTED", "COMMENTED"].contains($0.review.state) }?.review
        let actionFeedback = [actionReview?.bodyText, actionReview?.firstInlineBodyText]
            .compactMap { $0 }.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let track = Track(checks: checkTrack, reviews: reviewsTrack,
                          merge: stage == .merged ? .merged : conflict ? .conflict : canMerge ? .mergeable : .blocked)
        return AuthoredPR(
            prID: node.id, repo: node.repository.nameWithOwner, title: node.title, headRef: node.headRefName,
            baseRef: node.baseRefName, number: node.number, url: node.url, createdAt: node.createdAt, stage: stage,
            stageSince: since, track: track, reviewers: reviewers, failingChecks: failing.compactMap { $0.name ?? $0.context },
            checkCounts: CheckCounts(failed: failedCount, total: rollup?.contexts.totalCount ?? 0, running: runningCount),
            commentCount: comments.reduce(0) { $0 + ($1.review.comments?.totalCount ?? 0) },
            latestFeedback: feedback?.review.bodyText,
            feedbackAuthor: feedback?.login, actionFeedback: actionFeedback ?? "",
            labels: node.labels?.nodes.compactMap { $0?.name } ?? [], diff: node.diff,
            isDraft: node.isDraft, autoMergeAllowed: node.repository.autoMergeAllowed ?? false,
            autoMergeEnabled: node.autoMergeRequest != nil, defaultMergeMethod: node.repository.viewerDefaultMergeMethod,
            githubReportsMergeBlocked: node.mergeStateStatus == "BLOCKED", notificationReview: attribution,
            mergeMethods: node.repository.mergeMethods, headOID: node.headRefOid,
            requestedReviewers: (node.reviewRequests?.nodes ?? []).compactMap { $0?.requestedReviewer?.writeReviewer })
    }

    private struct SubmittedReview {
        let login: String
        let review: AuthoredNode.Review
    }

    private static func submittedReviews(_ node: AuthoredNode, viewer: String) -> [SubmittedReview] {
        let submitted = (node.latestReviews?.nodes ?? []).compactMap { review -> SubmittedReview? in
            guard let review, review.state != "PENDING", let login = review.author?.login,
                  login.caseInsensitiveCompare(viewer) != .orderedSame else { return nil }
            return SubmittedReview(login: login, review: review)
        }
        return submitted.sorted { reviewDate($0.review) > reviewDate($1.review) }
    }

    private static func reviewerStates(_ node: AuthoredNode, reviews: [SubmittedReview], viewer: String) -> [ReviewerState] {
        let pending = (node.reviewRequests?.nodes ?? []).compactMap { request -> ReviewerState? in
            guard let target = request?.requestedReviewer else { return nil }
            if target.__typename == "Team", let slug = target.slug, let org = target.organization?.login {
                return ReviewerState(login: "\(org)/\(slug)", verdict: .pending, isTeam: true)
            }
            guard let login = target.login, login.caseInsensitiveCompare(viewer) != .orderedSame else { return nil }
            return ReviewerState(login: login, verdict: .pending)
        }
        let submitted = reviews.compactMap { item -> ReviewerState? in
            let verdict: Verdict
            switch item.review.state {
            case "APPROVED": verdict = .approved
            case "CHANGES_REQUESTED": verdict = .changes
            case "COMMENTED": verdict = .commented
            default: return nil
            }
            return ReviewerState(login: item.login, verdict: verdict)
        }
        // `latestReviews` excludes pending review requests. If GitHub returns both, count the active request once.
        let requested = Set(pending.map { $0.login.lowercased() })
        var seen = Set<String>()
        return (submitted.filter { !requested.contains($0.login.lowercased()) } + pending)
            .filter { seen.insert($0.login.lowercased()).inserted }
    }

    private static func reviewDate(_ review: AuthoredNode.Review) -> Date { review.submittedAt ?? .distantPast }
    private static func newest(_ dates: Date?...) -> Date? { dates.compactMap { $0 }.max() }

    private static func count(in contexts: AuthoredNode.Rollup.Contexts?, states: Set<String>) -> Int? {
        guard let checks = contexts?.checkRunCountsByState, let statuses = contexts?.statusContextCountsByState else {
            return nil
        }
        return (checks + statuses).filter { states.contains($0.state) }.reduce(0) { $0 + $1.count }
    }
}
