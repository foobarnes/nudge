import NudgeCore
import SwiftUI

/// Where one of your PRs stands: a symbol and a word or two, in the stage's tone. It ends line one where a review
/// request shows its timer, and explains itself in a tooltip that ends with whose move it is.
///
/// Drawn to `Chip`'s measures (symbol 10pt semibold, text 12 bold, padding 3 × 8, radius 9); it is its own view only
/// because Merged uses Nudge's merge glyph, which is not an SF Symbol.
struct StageChip: View {
    let pr: AuthoredPR
    /// Off in a static sheet (the gallery), where a tooltip window would have nothing to hover.
    var explains = true
    /// The last authored sync failed: the stage is the last one known, so it goes grey like a stale timer.
    var stale = false
    var merging = false

    var body: some View {
        let tone: Tokens.StageColor.Tone = merging ? .blue : stale ? .grey : Tokens.StageColor.tone(pr.stage)
        let label = merging ? "Merging" : pr.stageLabel
        let tooltip = merging ? "GitHub is merging this pull request" : pr.stageTooltip
        let chip = HStack(spacing: 5) {
            Glyph(name: merging ? Glyph.merge : pr.stage.symbol, size: 11).font(.system(size: 10, weight: .semibold))
            Text(verbatim: label).font(Tokens.Typo.chip).monospacedDigit()
                .contentTransition(.numericText())
        }
        .foregroundStyle(Tokens.StageColor.text(tone))
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Tokens.StageColor.fill(tone), in: RoundedRectangle(cornerRadius: Tokens.Radius.chip, style: .continuous))
        .fixedSize()
        .motion(Motion.roll, value: label)
        .motion(Motion.crossfade, value: pr.stage)
        .motion(Motion.tint, value: stale)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(stale && !merging ? "\(tooltip), as of the last sync" : tooltip)
        if explains { chip.tooltip(tooltip) } else { chip }
    }
}

/// A reviewer's verdict in the hover card.
struct VerdictChip: View {
    let verdict: Verdict

    var body: some View {
        Chip(symbol: verdict.symbol, text: verdict.title, fill: Tokens.StageColor.fill(verdict.tone),
             color: Tokens.StageColor.text(verdict.tone))
    }
}

extension Verdict {
    var title: String {
        switch self {
        case .approved: "Approved"
        case .changes: "Changes requested"
        case .commented: "Commented"
        case .pending: "Pending"
        }
    }

    var symbol: String {
        switch self {
        case .approved: "checkmark.circle.fill"
        case .changes: "plusminus.circle.fill"
        case .commented: "text.bubble.fill"
        case .pending: "clock"
        }
    }

    var tone: Tokens.StageColor.Tone {
        switch self {
        case .approved: .green
        case .changes: .red
        case .commented: .amber
        case .pending: .grey
        }
    }
}

extension Stage {
    var symbol: String {
        switch self {
        case .failing: "xmark.circle.fill"
        case .changes: "plusminus.circle.fill"
        case .comments: "text.bubble.fill"
        case .conflict: "exclamationmark.triangle.fill"
        case .noReviewer: "plus.circle.fill"
        case .ready: "checkmark.circle.fill"
        case .runningApproved, .running: "circle.dotted"
        case .partial: "circle.lefthalf.filled"
        case .inReview: "clock"
        case .draft: "circle.dashed"
        case .blocked: "lock"
        case .merged: Glyph.merge
        }
    }

    /// The Fix my PR condition this stage answers to, if any.
    var fixStage: ReviewAction.FixStage? {
        switch self {
        case .failing: .failing
        case .changes: .changes
        case .comments: .comments
        case .conflict: .conflict
        default: nil
        }
    }
}

/// What the violet button does for a PR of yours. It follows the stage.
enum AuthoredAction: Hashable {
    case fixChecks, addressFeedback, addressComments, resolveConflicts
    case requestReview, nudgeReviewers, merge, mergeWhenChecksPass, open

    var label: String {
        switch self {
        case .fixChecks: "Fix checks"
        case .addressFeedback: "Address feedback"
        case .addressComments: "Address comments"
        case .resolveConflicts: "Resolve conflicts"
        case .requestReview: "Request review"
        case .nudgeReviewers: "Nudge reviewers"
        case .merge: "Merge"
        case .mergeWhenChecksPass: "Merge when checks pass"
        case .open: "Open on GitHub"
        }
    }

    var symbol: String {
        switch self {
        case .fixChecks, .addressFeedback, .addressComments, .resolveConflicts: "play.fill"
        case .requestReview, .nudgeReviewers: "paperplane"
        case .merge, .mergeWhenChecksPass: Glyph.merge
        case .open: "arrow.up.right"
        }
    }

    /// Runs the Fix my PR actions (chosen in Settings › Actions) rather than one fixed thing.
    var runsFix: Bool {
        switch self {
        case .fixChecks, .addressFeedback, .addressComments, .resolveConflicts: true
        default: false
        }
    }
}

extension AuthoredPR {
    /// nil once merged: the row is on its way out.
    var primaryAction: AuthoredAction? {
        switch stage {
        case .failing: .fixChecks
        case .changes: .addressFeedback
        case .comments: .addressComments
        case .conflict: .resolveConflicts
        case .noReviewer: .requestReview
        case .ready: .merge
        case .runningApproved: .mergeWhenChecksPass
        case .partial, .inReview: .nudgeReviewers
        case .running, .draft, .blocked: .open
        case .merged: nil
        }
    }

    /// The actions the split menu can run alone on this PR: scoped to Fix my PR and to this stage.
    func fixActions(in actions: [ReviewAction]) -> [ReviewAction] {
        guard let fixStage = stage.fixStage else { return [] }
        return actions.filter { $0.runOn.contains(.fixMyPR) && $0.fixWhen.contains(fixStage) }
    }

    var whoseMove: String { stage.isYourMove ? "your move" : "their move" }

    /// The chip's tooltip: what the stage means for this PR, then whose move it is.
    var stageTooltip: String {
        let pending = reviewers.filter { $0.verdict == .pending }.map(\.login)
        let approvers = reviewers.filter { $0.verdict == .approved }.map(\.login)
        if stage == .merged { return "Merged · leaves the list in 5s" }
        let what: String = switch stage {
        case .failing:
            checkCounts.total > 0
                ? "\(checkCounts.failed) of \(checkCounts.total) checks failed on your last push"
                : "Checks failed on your last push"
        case .changes:
            "\(reviewers.first { $0.verdict == .changes }?.login ?? "A reviewer") requested changes: merging is blocked"
        case .comments:
            "\(Self.list(commenters) ?? "A reviewer") \(commentCount == 1 ? "left 1 comment" : commentCount > 1 ? "left \(commentCount) comments" : "commented"), no verdict"
        case .conflict: "Conflicts with \(baseRef)"
        case .noReviewer: "Nobody has been asked to review"
        case .ready: track.checks == .passed ? "Approved, checks passed, no conflicts" : "Approved, no conflicts"
        case .runningApproved, .running:
            checkCounts.total > 0 && checkCounts.running > 0
                ? "\(checkCounts.running) of \(checkCounts.total) checks still running" : "Checks still running"
        case .partial:
            [Self.list(approvers).map { "\($0) approved" }, Self.list(pending).map { "waiting on \($0)" }]
                .compactMap { $0 }.joined(separator: " · ")
        case .inReview: Self.list(pending).map { "Waiting on \($0)" } ?? "Waiting on review"
        case .draft: "Draft · only listed if you include drafts"
        case .blocked: mergeReadiness
        case .merged: "Merged"
        }
        return "\(what) · \(whoseMove)"
    }

    private var commenters: [String] {
        let logins = reviewers.filter { $0.verdict == .commented }.map(\.login)
        return logins.isEmpty ? feedbackAuthor.map { [$0] } ?? [] : logins
    }

    /// "bo", "bo and carmen", "bo, carmen and dana".
    static func list(_ names: [String]) -> String? {
        guard let last = names.last else { return nil }
        return names.count == 1 ? last : "\(names.dropLast().joined(separator: ", ")) and \(last)"
    }

    /// The stage in words, for VoiceOver ("2 checks failing", "Changes requested").
    var stageWords: String {
        switch stage {
        case .failing: checkCounts.failed > 0 ? "\(checkCounts.failed) check\(checkCounts.failed == 1 ? "" : "s") failing" : "Checks failing"
        case .changes: "Changes requested"
        case .comments: commentCount == 1 ? "1 review comment" : commentCount > 1 ? "\(commentCount) review comments" : "Review comments"
        case .conflict: "Merge conflict"
        case .noReviewer: "No reviewer"
        case .ready: "Ready to merge"
        case .runningApproved, .running: "Checks running"
        case .partial: reviewWords
        case .inReview: "In review"
        case .draft: "Draft"
        case .blocked: mergeReadiness
        case .merged: "Merged"
        }
    }

    /// The track in words: "checks failed, 1 of 2 approved, merge blocked".
    var trackWords: String {
        let merge = stage == .blocked ? mergeReadiness : track.merge.words
        return "\(track.checks.words), \(track.reviews == .partial ? reviewWords : track.reviews.words), \(merge)"
    }

    private var reviewWords: String { "\(approvalProgress) approved" }

    /// "Your PR, <title>, <stage words>, <track words>, opened <age> ago".
    func accessibilityLabel(now: Date = .now) -> String {
        "Your PR, \(title), \(stageWords), \(trackWords), opened \(Format.spoken(now.timeIntervalSince(createdAt))) ago"
    }

    /// One unit, rounded down: "40m", "6h", "5d".
    static func ageLabel(from start: Date, to now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(start)))
        if s >= 86_400 { return "\(s / 86_400)d" }
        if s >= 3600 { return "\(s / 3600)h" }
        return s < 60 ? "<1m" : "\(s / 60)m"
    }

    // MARK: Hover card lines

    /// "2 of 14 checks failed: lint, test (windows-latest)".
    var checksLine: String {
        switch track.checks {
        case .failed:
            let head = checkCounts.total > 0 ? "\(checkCounts.failed) of \(checkCounts.total) checks failed" : "Checks failed"
            guard !failingChecks.isEmpty else { return head }
            let shown = failingChecks.prefix(3).joined(separator: ", ")
            return "\(head): \(shown)\(failingChecks.count > 3 ? " and \(failingChecks.count - 3) more" : "")"
        case .passed: return checkCounts.total > 0 ? "All \(checkCounts.total) checks passed" : "Checks passed"
        case .running:
            return checkCounts.total > 0 && checkCounts.running > 0
                ? "\(checkCounts.running) of \(checkCounts.total) checks still running" : "Checks running"
        case .none: return "No checks on this PR"
        }
    }

    var mergeLine: String {
        switch track.merge {
        case .merged: return "Merged into \(baseRef)"
        case .conflict: return "Conflicts with \(baseRef)"
        case .mergeable: return "No conflicts with \(baseRef)"
        case .blocked:
            if isDraft { return "Draft: not ready to merge" }
            if track.checks == .failed { return "Blocked until checks pass" }
            if track.checks == .running { return "Waits on checks" }
            if track.reviews == .changes { return "Blocked until the changes are approved" }
            return mergeReadiness
        }
    }

    private var mergeReadiness: String {
        githubReportsMergeBlocked ? "GitHub reports that merging is blocked" : "Merge readiness is unconfirmed"
    }

    /// "Checks failed 40m ago": when the current stage began. nil when GitHub didn't say.
    func stageLine(now: Date = .now) -> String? {
        guard let stageSince else { return nil }
        let ago = Format.ago(stageSince, now: now), age = Self.ageLabel(from: stageSince, to: now)
        return switch stage {
        case .failing: "Checks failed \(ago)"
        case .changes: "Changes requested \(ago)"
        case .comments: "Comments left \(ago)"
        case .conflict: "Conflict found \(ago)"
        case .noReviewer: "No reviewer for \(age)"
        case .ready: "Ready \(ago)"
        case .runningApproved, .running: "Checks started \(ago)"
        case .partial: "Last approval \(ago)"
        case .inReview: "In review for \(age)"
        case .draft: "Draft for \(age)"
        case .blocked: githubReportsMergeBlocked ? "Blocked for \(age)" : "Merge readiness unconfirmed for \(age)"
        case .merged: "Merged \(ago)"
        }
    }
}
