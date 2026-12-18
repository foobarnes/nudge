import Foundation

// Decodable shapes of the GraphQL responses (see the spec's Examples and docs/spikes/phase0.md).

struct LoginNode: Decodable, Sendable { let login: String }

struct PageInfo: Decodable, Sendable {
    let hasNextPage: Bool
    let endCursor: String?
}

/// A requested reviewer. Anything that isn't a User or Team (Bot, Mannequin, EnterpriseTeam) is `.other`.
enum Reviewer: Decodable, Hashable, Sendable {
    case user(String)
    case team(org: String, slug: String)
    case other

    private enum Keys: String, CodingKey { case __typename, login, slug, organization }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let type = try c.decodeIfPresent(String.self, forKey: .__typename)
        if type == "User", let login = try? c.decode(String.self, forKey: .login) {
            self = .user(login)
        } else if type == "Team", let slug = try? c.decode(String.self, forKey: .slug),
                  let org = try? c.decode(LoginNode.self, forKey: .organization) {
            self = .team(org: org.login, slug: slug)
        } else {
            self = .other
        }
    }
}

struct ReviewRequests: Decodable, Sendable {
    struct Node: Decodable, Sendable { let requestedReviewer: Reviewer? }
    var pageInfo: PageInfo
    var nodes: [Node?]
}

enum TimelineItem: Decodable, Sendable {
    case requested(id: String, createdAt: Date, actor: String?, reviewer: Reviewer?)
    case ready(createdAt: Date)
    case other

    private enum Keys: String, CodingKey { case __typename, id, createdAt, actor, requestedReviewer }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decodeIfPresent(String.self, forKey: .__typename) {
        case "ReviewRequestedEvent":
            self = .requested(id: try c.decode(String.self, forKey: .id),
                              createdAt: try c.decode(Date.self, forKey: .createdAt),
                              actor: try c.decodeIfPresent(LoginNode.self, forKey: .actor)?.login,
                              reviewer: try c.decodeIfPresent(Reviewer.self, forKey: .requestedReviewer))
        case "ReadyForReviewEvent":
            self = .ready(createdAt: try c.decode(Date.self, forKey: .createdAt))
        default:
            self = .other
        }
    }
}

protocol PullRequestDiff {
    var additions: Int? { get }
    var deletions: Int? { get }
    var changedFiles: Int? { get }
}

extension PullRequestDiff {
    var diff: DiffStat? {
        guard let additions, let deletions, let changedFiles else { return nil }
        return DiffStat(additions: additions, deletions: deletions, files: changedFiles)
    }
}

struct LabelNode: Decodable, Sendable { let name: String }
struct NodeConnection<Node: Decodable & Sendable>: Decodable, Sendable { let nodes: [Node?] }

struct PRNode: Decodable, Sendable, PullRequestDiff {
    struct Repository: Decodable, Sendable { let nameWithOwner: String }
    struct Timeline: Decodable, Sendable { let nodes: [TimelineItem?] }

    struct Author: Decodable, Sendable {
        let login: String
        let isBot: Bool

        private enum Keys: String, CodingKey { case __typename, login }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            login = try c.decode(String.self, forKey: .login)
            isBot = try c.decodeIfPresent(String.self, forKey: .__typename) == "Bot"
        }
    }

    let id: String
    let number: Int
    let title: String
    let url: URL
    let isDraft: Bool
    let headRefName: String
    let baseRefName: String?
    let labels: NodeConnection<LabelNode>?
    /// Optional so a response or fixture without them still decodes; the row then shows no diff stats.
    let additions: Int?
    let deletions: Int?
    let changedFiles: Int?
    let author: Author?
    let repository: Repository
    var reviewRequests: ReviewRequests
    let timelineItems: Timeline

}

/// One search result: a pull request, an issue (an empty object under `... on PullRequest`), or a node that
/// came back null or malformed, which makes the snapshot incomplete.
enum SearchNode<PR: Decodable & Sendable>: Decodable, Sendable {
    case pr(PR)
    case skipped
    case failed

    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        let single = try decoder.singleValueContainer()
        if single.decodeNil() { self = .failed; return }
        if let pr = try? single.decode(PR.self) { self = .pr(pr); return }
        let isEmpty = (try? decoder.container(keyedBy: AnyKey.self))?.allKeys.isEmpty ?? false
        self = isEmpty ? .skipped : .failed
    }
}

struct GraphQLError: Decodable, Sendable {
    let type: String?
    let message: String
    /// The index for an error on a top-level `nodes` element, rather than on one of its fields.
    let nodeIndex: Int?

    private enum CodingKeys: String, CodingKey { case type, message, path }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        type = try fields.decodeIfPresent(String.self, forKey: .type)
        message = try fields.decode(String.self, forKey: .message)
        if var path = try? fields.nestedUnkeyedContainer(forKey: .path),
           (try? path.decode(String.self)) == "nodes", let index = try? path.decode(Int.self), path.isAtEnd {
            nodeIndex = index
        } else {
            nodeIndex = nil
        }
    }
}

struct GraphQLResponse<D: Decodable & Sendable>: Decodable, Sendable {
    let data: D?
    let errors: [GraphQLError]?
}

struct WaitingData: Decodable, Sendable {
    struct Search: Decodable, Sendable {
        let issueCount: Int
        let pageInfo: PageInfo
        let nodes: [SearchNode<PRNode>]
    }
    struct RateLimit: Decodable, Sendable { let cost: Int; let remaining: Int }
    let viewer: LoginNode
    let search: Search
    let rateLimit: RateLimit?
}

struct ReviewersData: Decodable, Sendable {
    struct Node: Decodable, Sendable { let reviewRequests: ReviewRequests? }
    let node: Node?
}

struct TeamConnection: Decodable, Sendable {
    struct Team: Decodable, Sendable { let slug: String }
    let nodes: [Team?]
    let pageInfo: PageInfo
}

struct TeamsData: Decodable, Sendable {
    struct Org: Decodable, Sendable {
        let login: String
        let teams: TeamConnection
    }
    struct Orgs: Decodable, Sendable {
        let nodes: [Org?]
        let pageInfo: PageInfo
    }
    struct Viewer: Decodable, Sendable { let organizations: Orgs }
    let viewer: Viewer
}

struct OrgTeamsData: Decodable, Sendable {
    struct Org: Decodable, Sendable { let teams: TeamConnection }
    let organization: Org?
}

struct AuthoredNode: Decodable, Sendable, PullRequestDiff {
    struct Repository: Decodable, Sendable {
        let nameWithOwner: String
        let autoMergeAllowed: Bool?
        let viewerDefaultMergeMethod: String?
        let squashMergeAllowed: Bool?
        let mergeCommitAllowed: Bool?
        let rebaseMergeAllowed: Bool?

        var mergeMethods: [MergeMethod] {
            var methods: [MergeMethod] = []
            if squashMergeAllowed == true { methods.append(.squash) }
            if mergeCommitAllowed == true { methods.append(.merge) }
            if rebaseMergeAllowed == true { methods.append(.rebase) }
            if squashMergeAllowed == nil, mergeCommitAllowed == nil, rebaseMergeAllowed == nil,
               let viewerDefaultMergeMethod, let method = MergeMethod(rawValue: viewerDefaultMergeMethod) {
                methods.append(method)
            }
            return methods
        }
    }

    struct ReviewerRequest: Decodable, Sendable {
        struct Target: Decodable, Sendable {
            let __typename: String
            let id: String?
            let login: String?

            var writeReviewer: WriteReviewer? {
                guard let id else { return nil }
                switch __typename {
                case "User": return login.map { WriteReviewer(id: id, name: $0, kind: .user) }
                case "Bot": return login.map { WriteReviewer(id: id, name: $0, kind: .bot) }
                case "Team":
                    guard let org = organization?.login, let slug else { return nil }
                    return WriteReviewer(id: id, name: "\(org)/\(slug)", kind: .team)
                default: return nil
                }
            }
            let slug: String?
            let organization: LoginNode?
        }
        let requestedReviewer: Target?
    }

    struct Review: Decodable, Sendable {
        struct Comments: Decodable, Sendable {
            struct Comment: Decodable, Sendable { let bodyText: String }
            let totalCount: Int
            let nodes: [Comment?]?
        }
        let author: LoginNode?
        let state: String
        let submittedAt: Date?
        let bodyText: String?
        let comments: Comments?

        var firstInlineBodyText: String? { comments?.nodes?.compactMap { $0?.bodyText }.first }
    }

    struct CommitNode: Decodable, Sendable {
        struct Commit: Decodable, Sendable {
            let committedDate: Date
            let statusCheckRollup: Rollup?
        }
        let commit: Commit
    }

    struct Rollup: Decodable, Sendable {
        struct Contexts: Decodable, Sendable {
            struct StateCount: Decodable, Sendable { let state: String; let count: Int }
            let totalCount: Int
            let nodes: [Check?]
            let checkRunCountsByState: [StateCount]?
            let statusContextCountsByState: [StateCount]?
        }
        let state: String
        let contexts: Contexts
    }

    struct Check: Decodable, Sendable {
        let name: String?
        let context: String?
        let status: String?
        let state: String?
        let conclusion: String?
        let startedAt: Date?
        let completedAt: Date?
        let createdAt: Date?
    }

    struct AutoMergeRequest: Decodable, Sendable { let enabledAt: Date }

    let id: String
    let number: Int
    let title: String
    let url: URL
    let isDraft: Bool
    let createdAt: Date
    let headRefName: String
    let baseRefName: String
    let headRefOid: String?
    let additions: Int?
    let deletions: Int?
    let changedFiles: Int?
    let repository: Repository
    let labels: NodeConnection<LabelNode>?
    let reviewDecision: String?
    let mergeable: String
    let mergeStateStatus: String
    let state: String?
    let mergedAt: Date?
    let autoMergeRequest: AutoMergeRequest?
    let reviewRequests: NodeConnection<ReviewerRequest>?
    let latestReviews: NodeConnection<Review>?
    let commits: NodeConnection<CommitNode>?
}

struct AuthoredData: Decodable, Sendable {
    struct Search: Decodable, Sendable {
        let pageInfo: PageInfo
        let nodes: [SearchNode<AuthoredNode>]
    }
    let search: Search
    let rateLimit: WaitingData.RateLimit?
}

struct PullRequestState: Decodable, Sendable {
    let id: String
    let state: String
}

struct PullRequestStatesData: Decodable, Sendable { let nodes: [PullRequestState?] }
