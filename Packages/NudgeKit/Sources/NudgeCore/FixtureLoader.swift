import Foundation

/// Loads synthetic PRs for DEBUG `-NudgeFixture`. Review-only fixtures use a top-level array.
/// Mixed fixtures use an object with `reviews` and `authored` arrays. Ages are relative to load time.
enum FixtureLoader {
    struct Entry: Decodable {
        let repo: String
        let number: Int
        let title: String
        let author: String
        var headRef: String?
        var baseRef: String?
        var labels: [String]?
        /// "direct" or "org/slug".
        var via: String?
        var otherTeams: [String]?
        var requestedBy: String?
        var secondsAgo: TimeInterval?
        var additions: Int?
        var deletions: Int?
        var files: Int?
    }

    private struct AuthoredEntry: Decodable {
        let repo: String
        let number: Int
        let title: String
        let stage: Stage
        let openedSecondsAgo: TimeInterval
        var stageSecondsAgo: TimeInterval?
        var headRef: String?
        var baseRef: String?
        var track: Track?
        var reviewers: [ReviewerState]?
        var failingChecks: [String]?
        var checkCounts: CheckCounts?
        var commentCount: Int?
        var latestFeedback: String?
        var feedbackAuthor: String?
        var labels: [String]?
        var additions: Int?
        var deletions: Int?
        var files: Int?
        var autoMergeAllowed: Bool?
        var defaultMergeMethod: String?
        var githubReportsMergeBlocked: Bool?

        func resolve(now: Date) -> AuthoredPR {
            let createdAt = now.addingTimeInterval(-openedSecondsAgo)
            let stageSince = stageSecondsAgo.map { now.addingTimeInterval(-$0) }
            return AuthoredPR(
                prID: "PR_authored_fixture_\(repo)_\(number)", repo: repo, title: title, headRef: headRef ?? "feature",
                baseRef: baseRef ?? "main", number: number,
                url: URL(string: "https://github.com")!.appending(path: "\(repo)/pull/\(number)"),
                createdAt: createdAt, stage: stage, stageSince: stageSince ?? (stage == .merged ? now : createdAt),
                track: track ?? Track(), reviewers: reviewers ?? [], failingChecks: failingChecks ?? [],
                checkCounts: checkCounts ?? CheckCounts(), commentCount: commentCount ?? 0, latestFeedback: latestFeedback,
                feedbackAuthor: feedbackAuthor, labels: labels ?? [],
                diff: files.map { DiffStat(additions: additions ?? 0, deletions: deletions ?? 0, files: $0) },
                autoMergeAllowed: autoMergeAllowed ?? false, defaultMergeMethod: defaultMergeMethod,
                githubReportsMergeBlocked: githubReportsMergeBlocked ?? false)
        }
    }

    private struct Entries: Decodable {
        let reviews: [Entry]
        let authored: [AuthoredEntry]

        init(from decoder: Decoder) throws {
            if var array = try? decoder.unkeyedContainer() {
                var reviews: [Entry] = []
                while !array.isAtEnd { reviews.append(try array.decode(Entry.self)) }
                self.reviews = reviews
                authored = []
            } else {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                reviews = try c.decodeIfPresent([Entry].self, forKey: .reviews) ?? []
                authored = try c.decodeIfPresent([AuthoredEntry].self, forKey: .authored) ?? []
            }
        }

        private enum CodingKeys: String, CodingKey { case reviews, authored }
    }

    struct Fixture {
        let reviews: [WaitingPR]
        let authored: [AuthoredPR]
    }

    static func load(_ url: URL, now: Date = Date()) throws -> Fixture {
        let entries = try JSONDecoder().decode(Entries.self, from: Data(contentsOf: url))
        return Fixture(reviews: entries.reviews.map { waitingPR($0, now: now) },
                       authored: entries.authored.map { $0.resolve(now: now) })
    }

    static func waitingPR(_ e: Entry, now: Date) -> WaitingPR {
        let since = e.secondsAgo.map { now.addingTimeInterval(-$0) }
        let id = "PR_fixture_\(e.repo.replacingOccurrences(of: "/", with: "_"))_\(e.number)"
        let via = target(e.via)
        return WaitingPR(
            prID: id, repo: e.repo, number: e.number, title: e.title,
            url: URL(string: "https://github.com/\(e.repo)/pull/\(e.number)")!, author: e.author,
            headRef: e.headRef ?? "main", via: via, otherTeams: (e.otherTeams ?? []).map(target),
            requestedBy: e.requestedBy, requestKey: since == nil ? "\(id)#\(e.via ?? "direct")#unknown" : "RRE_\(id)",
            requestedAt: since, waitingSince: since,
            diff: e.files.map { DiffStat(additions: e.additions ?? 0, deletions: e.deletions ?? 0, files: $0) },
            baseRef: e.baseRef, labels: e.labels ?? [])
    }

    private static func target(_ text: String?) -> RequestTarget {
        let parts = (text ?? "direct").split(separator: "/").map(String.init)
        return parts.count == 2 ? .team(org: parts[0], slug: parts[1]) : .direct
    }
}
