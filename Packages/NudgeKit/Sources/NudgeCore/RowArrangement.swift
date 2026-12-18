import Foundation

/// Display order for the request list: Settings' Sort by and Group by. `NudgeState.rows` stays oldest-first (the
/// pill's hero timer reads its first row); only the list is rearranged.
public enum RowArrangement {
    /// `rows` arrive oldest-first, and ties keep that order. Groups follow the sort: a group appears where its first
    /// row would.
    public static func arrange(_ rows: [PRRow], sort: RowSort, group: RowGrouping) -> [RowGroup] {
        let sorted = rows.enumerated().sorted { a, b in
            switch compare(a.element, b.element, sort) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: a.offset < b.offset
            }
        }.map(\.element)
        guard !sorted.isEmpty else { return [] }
        guard group != .none else { return [RowGroup(key: .all, rows: sorted)] }
        var order: [RowGroup.Key] = []
        var buckets: [RowGroup.Key: [PRRow]] = [:]
        for row in sorted {
            let key = key(row, group)
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(row)
        }
        return order.map { RowGroup(key: $0, rows: buckets[$0] ?? []) }
    }

    private static func compare(_ a: PRRow, _ b: PRRow, _ sort: RowSort) -> ComparisonResult {
        switch sort {
        case .longestWaiting: .orderedSame
        case .newest: nilLast(a.pr.waitingSince, b.pr.waitingSince, descending: true)
        case .smallestDiff: nilLast(a.pr.diff?.lines, b.pr.diff?.lines)
        case .largestDiff: nilLast(a.pr.diff?.lines, b.pr.diff?.lines, descending: true)
        case .fewestFiles: nilLast(a.pr.diff?.files, b.pr.diff?.files)
        case .mostFiles: nilLast(a.pr.diff?.files, b.pr.diff?.files, descending: true)
        case .repository: nilLast(a.pr.repo.lowercased(), b.pr.repo.lowercased())
        }
    }

    /// Unknown values (no diff, no request time) go last in either direction.
    private static func nilLast<T: Comparable>(_ a: T?, _ b: T?, descending: Bool = false) -> ComparisonResult {
        switch (a, b) {
        case let (x?, y?) where x == y: .orderedSame
        case let (x?, y?): (x < y) != descending ? .orderedAscending : .orderedDescending
        case (.some, nil): .orderedAscending
        case (nil, .some): .orderedDescending
        case (nil, nil): .orderedSame
        }
    }

    private static func key(_ row: PRRow, _ group: RowGrouping) -> RowGroup.Key {
        switch group {
        case .none: .all
        case .repository: .repository(row.pr.repo)
        case .owner: .owner(row.pr.owner)
        case .urgency: .tier(row.tier)
        case .size: .size(row.pr.diff.map { DiffSize(lines: $0.lines) })
        case .author: .author(row.pr.author)
        }
    }
}

// MARK: - Sections (review requests and your PRs)

/// One row of the list: a review request or one of your PRs.
public enum ListEntry: Identifiable, Hashable, Sendable {
    case review(PRRow)
    case authored(AuthoredRow)

    /// Unique across both lanes, so a PR that is somehow in both keeps two rows.
    public var id: String {
        switch self {
        case let .review(row): row.id
        case let .authored(row): "authored:\(row.id)"
        }
    }

    public var review: PRRow? { if case let .review(row) = self { row } else { nil } }
    public var authored: AuthoredRow? { if case let .authored(row) = self { row } else { nil } }

    public var prID: String { review?.pr.prID ?? authored?.pr.prID ?? "" }
    var repo: String { review?.pr.repo ?? authored?.pr.repo ?? "" }
    var diff: DiffStat? { if let review { review.pr.diff } else { authored?.pr.diff } }
    /// What "waiting" counts from: the request for a review, the current stage for one of your PRs.
    var waitingSince: Date? { if let review { review.pr.waitingSince } else { authored?.pr.stageSince } }

    /// Where the row sits when both lanes mix by urgency. Red means you are holding someone up in either lane;
    /// Ready outranks a fresh request because it is one click from done.
    var urgency: Int {
        switch self {
        case let .review(row):
            switch row.tier {
            case .red: 3
            case .amber: 2
            case .fresh: 0
            }
        case let .authored(row):
            switch row.pr.stage {
            case .failing, .changes: 3
            case .comments, .conflict, .noReviewer: 2
            case .ready: 1
            default: 0
            }
        }
    }

    /// Urgency as a review tier, for Group by: Urgency.
    var tier: Tier { urgency == 3 ? .red : urgency == 2 ? .amber : .fresh }
}

public struct ListGroup: Identifiable, Hashable, Sendable {
    public var id: RowGroup.Key { key }
    public let key: RowGroup.Key
    public let entries: [ListEntry]
}

/// A run of the list under one optional header. Group by applies inside each section.
public struct ListSection: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable {
        /// No header: review requests, with your-move PRs under All.
        case main
        case needsYou, snoozed, waitingOnOthers
    }

    public var id: Kind { kind }
    public let kind: Kind
    public let groups: [ListGroup]

    public var entries: [ListEntry] { groups.flatMap(\.entries) }
    public var count: Int { groups.reduce(0) { $0 + $1.entries.count } }
}

extension RowArrangement {
    /// The list under `filter`. With Track your PRs off this is exactly `arrange`'s list, whatever the filter.
    public static func sections(reviews: [PRRow], needsYou: [AuthoredRow], waiting: [AuthoredRow],
                                snoozed: [AuthoredRow] = [], filter: ListFilterMode, settings: NudgeSettings,
                                viewer: String?) -> [ListSection] {
        let sort = settings.sortBy
        func section(_ kind: ListSection.Kind, _ entries: [ListEntry]) -> ListSection? {
            guard !entries.isEmpty else { return nil }
            var order: [RowGroup.Key] = []
            var buckets: [RowGroup.Key: [ListEntry]] = [:]
            for entry in entries {
                let key = key(entry, settings.groupBy, viewer: viewer)
                if buckets[key] == nil { order.append(key) }
                buckets[key, default: []].append(entry)
            }
            return ListSection(kind: kind, groups: order.map { ListGroup(key: $0, entries: buckets[$0] ?? []) })
        }
        let reviewEntries = arrange(reviews, sort: sort, group: .none).flatMap(\.rows).map(ListEntry.review)
        guard settings.trackAuthored, filter != .review else {
            return [section(.main, reviewEntries)].compactMap { $0 }
        }
        let mine = sorted(needsYou.sorted(by: longestInStage).map(ListEntry.authored), sort)
        let others = settings.showWaitingOnOthers
            ? sorted(waiting.sorted(by: longestInStage).map(ListEntry.authored), sort) : []
        let first: ListSection?
        if filter == .mine {
            first = section(.needsYou, mine)
        } else {
            let main: [ListEntry] = switch settings.placeAuthored {
            case .after: reviewEntries + mine
            case .before: mine + reviewEntries
            case .mixed: sort == .longestWaiting ? mixedByUrgency(reviewEntries, mine) : sorted(reviewEntries + mine, sort)
            }
            first = section(.main, main)
        }
        let deferred = sorted(snoozed.sorted(by: longestInStage).map(ListEntry.authored), sort)
        return [first, section(.snoozed, deferred), section(.waitingOnOthers, others)].compactMap { $0 }
    }

    /// Stable: both lanes keep their own order inside an urgency level, review requests ahead of your PRs.
    private static func mixedByUrgency(_ reviews: [ListEntry], _ mine: [ListEntry]) -> [ListEntry] {
        (reviews + mine).enumerated().sorted { a, b in
            a.element.urgency == b.element.urgency ? a.offset < b.offset : a.element.urgency > b.element.urgency
        }.map(\.element)
    }

    /// Entries under Sort by. The authored rows arrive ordered by stage time; ties keep their order.
    private static func sorted(_ entries: [ListEntry], _ sort: RowSort) -> [ListEntry] {
        guard sort != .longestWaiting else { return entries }
        return entries.enumerated().sorted { a, b in
            let result: ComparisonResult = switch sort {
            case .longestWaiting: .orderedSame
            case .newest: nilLast(a.element.waitingSince, b.element.waitingSince, descending: true)
            case .smallestDiff: nilLast(a.element.diff?.lines, b.element.diff?.lines)
            case .largestDiff: nilLast(a.element.diff?.lines, b.element.diff?.lines, descending: true)
            case .fewestFiles: nilLast(a.element.diff?.files, b.element.diff?.files)
            case .mostFiles: nilLast(a.element.diff?.files, b.element.diff?.files, descending: true)
            case .repository: nilLast(a.element.repo.lowercased(), b.element.repo.lowercased())
            }
            return result == .orderedSame ? a.offset < b.offset : result == .orderedAscending
        }.map(\.element)
    }

    private static func longestInStage(_ a: AuthoredRow, _ b: AuthoredRow) -> Bool {
        switch nilLast(a.pr.stageSince, b.pr.stageSince) {
        case .orderedAscending: true
        case .orderedDescending: false
        case .orderedSame: a.pr.repo == b.pr.repo ? a.pr.number < b.pr.number : a.pr.repo < b.pr.repo
        }
    }

    private static func key(_ entry: ListEntry, _ group: RowGrouping, viewer: String?) -> RowGroup.Key {
        switch (entry, group) {
        case let (.review(row), _): key(row, group)
        case (.authored, .none): .all
        case let (.authored(row), .repository): .repository(row.pr.repo)
        case let (.authored(row), .owner): .owner(row.pr.owner)
        case (.authored, .urgency): .tier(entry.tier)
        case let (.authored(row), .size): .size(row.pr.diff.map { DiffSize(lines: $0.lines) })
        case (.authored, .author): .author(viewer ?? "you")
        }
    }
}

extension NudgeState {
    /// All and Your PRs exist only while your PRs are tracked; otherwise the list is today's.
    public var effectiveListFilter: ListFilterMode { settings.trackAuthored ? listFilter : .review }

    public var showsReviewLane: Bool { effectiveListFilter != .mine }

    public var showsAuthoredLane: Bool { effectiveListFilter != .review }

    public func acknowledgeVisibleRows() {
        if showsReviewLane { acknowledgeNewRows() }
        if showsAuthoredLane { acknowledgeNewAuthoredRows() }
    }

    /// The list as shown, under the filter, Place your PRs, Sort by and Group by.
    public var listSections: [ListSection] {
        let tracked = settings.trackAuthored
        return RowArrangement.sections(reviews: rows, needsYou: tracked ? authoredNeedsYou : [],
                                       waiting: tracked ? authoredWaiting : [], snoozed: tracked ? authoredSnoozed : [],
                                       filter: effectiveListFilter, settings: settings, viewer: viewerLogin)
    }

    public var listEntries: [ListEntry] { listSections.flatMap(\.entries) }

    /// The header's number: review requests plus your PRs that need you.
    public var waitingOnYouCount: Int { rows.count + (settings.trackAuthored ? authoredNeedsYou.count : 0) }

    /// Your PRs the Your PRs filter lists, for its count.
    public var listedAuthoredCount: Int {
        guard settings.trackAuthored else { return 0 }
        return authoredRows.count - (settings.showWaitingOnOthers ? 0 : authoredWaiting.count)
    }

    /// The list is opening: start on Settings' List opens on, or stay where it was left.
    public func listOpened() {
        let filter: ListFilterMode? = switch settings.listOpensOn {
        case .all: .all
        case .review: .review
        case .mine: .mine
        case .lastUsed: nil
        }
        if let filter, filter != listFilter { listFilter = filter }
    }
}

public enum RowSort: String, Codable, CaseIterable, Sendable {
    case longestWaiting, newest, smallestDiff, largestDiff, fewestFiles, mostFiles, repository
}

public enum RowGrouping: String, Codable, CaseIterable, Sendable {
    case none, repository, owner, urgency, size, author
}

/// Lines changed (added + removed), in the usual size-label buckets.
public enum DiffSize: Int, Comparable, CaseIterable, Sendable {
    case xs, s, m, l, xl

    public init(lines: Int) {
        self = switch lines {
        case ..<10: .xs
        case ..<50: .s
        case ..<250: .m
        case ..<1000: .l
        default: .xl
        }
    }

    public static func < (a: DiffSize, b: DiffSize) -> Bool { a.rawValue < b.rawValue }
}

public struct RowGroup: Identifiable, Hashable, Sendable {
    public enum Key: Hashable, Sendable {
        /// Group by: None. The list shows no header.
        case all
        case repository(String)
        case owner(String)
        case tier(Tier)
        /// nil: GitHub didn't report the diff.
        case size(DiffSize?)
        case author(String)
    }

    public var id: Key { key }
    public let key: Key
    public let rows: [PRRow]

    public init(key: Key, rows: [PRRow]) { self.key = key; self.rows = rows }
}
