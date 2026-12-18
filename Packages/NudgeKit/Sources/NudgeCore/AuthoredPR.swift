import Foundation

public enum Stage: String, Codable, CaseIterable, Sendable {
    case failing, changes, comments, conflict, noReviewer, ready
    case runningApproved, partial, inReview, running, draft, blocked, merged

    public var isYourMove: Bool {
        switch self {
        case .failing, .changes, .comments, .conflict, .noReviewer, .ready: true
        default: false
        }
    }
}

public enum Verdict: String, Codable, Sendable { case approved, changes, commented, pending }

public struct ReviewerState: Hashable, Codable, Sendable {
    public let login: String
    public let verdict: Verdict
    public let isTeam: Bool

    public init(login: String, verdict: Verdict, isTeam: Bool = false) {
        self.login = login
        self.verdict = verdict
        self.isTeam = isTeam
    }
}

public struct Track: Hashable, Codable, Sendable {
    public enum Checks: String, Codable, Sendable { case failed, passed, running, none }
    public enum Reviews: String, Codable, Sendable { case changes, comments, approved, partial, pending, none }
    public enum Merge: String, Codable, Sendable { case mergeable, conflict, merged, blocked }

    public let checks: Checks
    public let reviews: Reviews
    public let merge: Merge

    public init(checks: Checks = .none, reviews: Reviews = .none, merge: Merge = .blocked) {
        self.checks = checks
        self.reviews = reviews
        self.merge = merge
    }
}

public struct CheckCounts: Hashable, Codable, Sendable {
    public var failed: Int
    public var total: Int
    public var running: Int

    public init(failed: Int = 0, total: Int = 0, running: Int = 0) {
        self.failed = failed
        self.total = total
        self.running = running
    }
}

public struct AuthoredPR: Identifiable, Hashable, Sendable {
    public var id: String { prID }
    public let prID: String
    public let repo: String
    public let title: String
    public let headRef: String
    public let baseRef: String
    public let number: Int
    public let url: URL
    public let createdAt: Date
    public internal(set) var stage: Stage
    public internal(set) var stageSince: Date?
    public internal(set) var track: Track
    public let reviewers: [ReviewerState]
    public let failingChecks: [String]
    public let checkCounts: CheckCounts
    public let commentCount: Int
    public let latestFeedback: String?
    let actionFeedback: String?
    public let feedbackAuthor: String?
    /// Review attribution used by the stage's notification.
    public struct NotificationReview: Hashable, Sendable {
        let author: String
        let excerpt: String?
        let inlineCommentCount: Int
    }

    public let notificationReview: NotificationReview?
    public let labels: [String]
    public let diff: DiffStat?
    public let isDraft: Bool
    public let githubReportsMergeBlocked: Bool
    public let autoMergeAllowed: Bool
    public let autoMergeEnabled: Bool
    /// GitHub's viewer-effective method, which may be the viewer's most recently used method.
    public let defaultMergeMethod: String?
    public let mergeMethods: [MergeMethod]
    let headOID: String?
    let requestedReviewers: [WriteReviewer]

    public var selectedMergeMethod: MergeMethod? {
        if mergeMethods.count == 1 { return mergeMethods.first }
        guard let defaultMergeMethod, let method = MergeMethod(rawValue: defaultMergeMethod), mergeMethods.contains(method)
        else { return nil }
        return method
    }

    public init(prID: String, repo: String, title: String, headRef: String, baseRef: String, number: Int, url: URL,
                createdAt: Date, stage: Stage, stageSince: Date? = nil, track: Track = Track(),
                reviewers: [ReviewerState] = [], failingChecks: [String] = [], checkCounts: CheckCounts = CheckCounts(),
                commentCount: Int = 0, latestFeedback: String? = nil, feedbackAuthor: String? = nil,
                actionFeedback: String? = nil, labels: [String] = [], diff: DiffStat? = nil,
                isDraft: Bool = false, autoMergeAllowed: Bool = false,
                autoMergeEnabled: Bool = false, defaultMergeMethod: String? = nil, githubReportsMergeBlocked: Bool = false,
                notificationReview: NotificationReview? = nil, mergeMethods: [MergeMethod]? = nil,
                headOID: String? = nil, requestedReviewers: [WriteReviewer] = []) {
        self.prID = prID
        self.repo = repo
        self.title = title
        self.headRef = headRef
        self.baseRef = baseRef
        self.number = number
        self.url = url
        self.createdAt = createdAt
        self.stage = stage
        self.stageSince = stageSince
        self.track = track
        self.reviewers = reviewers
        self.failingChecks = failingChecks
        self.checkCounts = checkCounts
        self.commentCount = commentCount
        self.latestFeedback = latestFeedback?.split(whereSeparator: \.isNewline).first.map(String.init)
        self.actionFeedback = actionFeedback ?? latestFeedback
        self.feedbackAuthor = feedbackAuthor
        self.notificationReview = notificationReview
        self.labels = labels
        self.diff = diff
        self.isDraft = isDraft || stage == .draft
        self.githubReportsMergeBlocked = githubReportsMergeBlocked
        self.autoMergeAllowed = autoMergeAllowed
        self.autoMergeEnabled = autoMergeEnabled
        self.defaultMergeMethod = defaultMergeMethod
        self.mergeMethods = mergeMethods ?? defaultMergeMethod.flatMap(MergeMethod.init(rawValue:)).map { [$0] } ?? []
        self.headOID = headOID
        self.requestedReviewers = requestedReviewers
    }

    public var owner: String { String(repo.split(separator: "/").first ?? "") }
    public var name: String { String(repo.split(separator: "/").last ?? "") }
    public var approvals: Int { reviewers.count { $0.verdict == .approved } }
    public var pendingReviewers: Int { reviewers.count { $0.verdict == .pending } }

    /// Approvals out of the people or teams who approved or still have an outstanding request.
    public var approvalProgress: String { "\(approvals) of \(approvals + pendingReviewers)" }

    public var stageLabel: String {
        switch stage {
        case .failing: checkCounts.failed > 0 ? "\(checkCounts.failed) failing" : "Checks failing"
        case .changes: "Changes"
        case .comments: commentCount == 1 ? "1 comment" : commentCount > 1 ? "\(commentCount) comments" : "Comments"
        case .conflict: "Conflict"
        case .noReviewer: "No reviewer"
        case .ready: "Ready"
        case .runningApproved, .running: "Running"
        case .partial: approvalProgress
        case .inReview: "In review"
        case .draft: "Draft"
        case .blocked: "Blocked"
        case .merged: "Merged"
        }
    }

    var mergedExpiry: Date? { stage == .merged ? stageSince?.addingTimeInterval(5) : nil }

    func markingMerged(at date: Date) -> AuthoredPR {
        var pr = self
        pr.stage = .merged
        pr.stageSince = date
        pr.track = Track(checks: track.checks, reviews: track.reviews, merge: .merged)
        return pr
    }
}
