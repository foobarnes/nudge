import Darwin
import Foundation

extension ListFilter {
    public func matches(_ pr: WaitingPR) -> Bool {
        guard lane != .authored else { return false }
        return matches(author: pr.author, labels: pr.labels, repo: pr.repo, baseRef: pr.baseRef,
                       diff: pr.diff, title: pr.title)
    }

    public func matches(_ pr: AuthoredPR, viewer: String?) -> Bool {
        guard lane != .review else { return false }
        return matches(author: viewer, labels: pr.labels, repo: pr.repo, baseRef: pr.baseRef,
                       diff: pr.diff, title: pr.title)
    }

    private func matches(author: String?, labels: [String], repo: String, baseRef: String?,
                         diff: DiffStat?, title: String) -> Bool {
        let pattern = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pattern.isEmpty else { return false }
        switch field {
        case .author:
            return author?.caseInsensitiveCompare(pattern) == .orderedSame
        case .label:
            return labels.contains { $0.caseInsensitiveCompare(pattern) == .orderedSame }
        case .repo:
            // Match the full owner/name. fnmatch handles wildcards without treating the pattern as shell source.
            return !pattern.utf8.contains(0) && !repo.utf8.contains(0)
                && fnmatch(pattern.lowercased(), repo.lowercased(), FNM_PATHNAME) == 0
        case .baseBranch:
            return baseRef == pattern
        case .size:
            return diff.map { String(describing: DiffSize(lines: $0.lines)) } == pattern.lowercased()
        case .title:
            return title.range(of: pattern, options: .caseInsensitive) != nil
        }
    }
}

extension SyncSnapshot {
    func applyingListFilters(_ filters: [ListFilter], viewer: String?,
                             knownReviews: some Sequence<WaitingPR>) -> SyncSnapshot {
        guard !filters.isEmpty else { return self }
        let filteredURLs = Set(knownReviews.lazy.filter { pr in filters.contains { $0.matches(pr) } }.map(\.url))
        return SyncSnapshot(prs: prs.filter { !filteredURLs.contains($0.url) }, isComplete: reviewsAreComplete,
                            fetchedAt: fetchedAt,
                            authored: authored.filter { pr in !filters.contains { $0.matches(pr, viewer: viewer) } },
                            authoredIsComplete: authoredIsComplete, authoredCappedIDs: authoredCappedIDs,
                            authoredFetchedAt: authoredFetchedAt, filteredReviewURLs: filteredURLs)
    }
}
