import NudgeCore
import SwiftUI

/// Checks → reviews → merge as three small nodes, then the PR's age: line two's right side on a PR of yours, where a
/// review request shows its work time. Each part follows Settings › List › Your PR detail.
struct StageTrack: View {
    let pr: AuthoredPR
    private var track: Track { pr.track }
    /// When the PR was opened; nil leaves the age out.
    var opened: Date? = nil
    var showsNodes = true

    var body: some View {
        if let opened {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                content(now: context.date)
            }
        } else {
            content(now: .now)
        }
    }

    private func content(now: Date) -> some View {
        HStack(spacing: 8) {
            if showsNodes {
                HStack(spacing: 2) {
                    node(track.checks.symbol, track.checks.color)
                    connector
                    node(track.reviews.symbol, track.reviews.color)
                    connector
                    node(Glyph.merge, track.merge.color)
                }
                .motion(Motion.crossfade, value: track)
            }
            if let opened {
                Text(verbatim: AuthoredPR.ageLabel(from: opened, to: now))
                    .font(Tokens.Typo.chip).monospacedDigit()
                    .foregroundStyle(Tokens.Palette.secondary)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenDetail(now: now))
    }

    func spokenDetail(now: Date) -> String {
        let age = opened.map { "opened \(Format.spoken(now.timeIntervalSince($0))) ago" }
        return [showsNodes ? pr.trackWords : nil, age].compactMap { $0 }.joined(separator: ", ")
    }

    private func node(_ symbol: String, _ color: Color) -> some View {
        Glyph(name: symbol, size: Self.nodeSize)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: Self.nodeSize, height: Self.nodeSize)
    }

    private var connector: some View {
        Capsule().fill(Tokens.Palette.fillStrong).frame(width: 5, height: 1.5)
    }

    private static let nodeSize: CGFloat = 12
}

/// An SF Symbol by name, or Nudge's own merge glyph (`Glyph.merge`), so a stage's icon travels as one string through
/// chips, track nodes and icon buttons.
struct Glyph: View {
    static let merge = "nudge.merge"

    let name: String
    /// Side of the merge glyph's box. SF Symbols size from the font instead.
    var size: CGFloat = 12

    var body: some View {
        if name == Self.merge {
            MergeGlyph().frame(width: size, height: size)
        } else {
            Image(systemName: name)
        }
    }
}

/// GitHub's merge mark: a trunk between two nodes and a branch curving into a third. Stroked in the foreground
/// style, like a symbol.
struct MergeGlyph: View {
    var body: some View {
        GeometryReader { proxy in
            let s = min(proxy.size.width, proxy.size.height)
            Path { path in
                let r = 0.125 * s
                let top = CGPoint(x: 0.27 * s, y: 0.2 * s), bottom = CGPoint(x: 0.27 * s, y: 0.8 * s)
                let side = CGPoint(x: 0.75 * s, y: 0.56 * s)
                for center in [top, bottom, side] {
                    path.addEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
                }
                path.move(to: CGPoint(x: top.x, y: top.y + r))
                path.addLine(to: CGPoint(x: bottom.x, y: bottom.y - r))
                path.move(to: CGPoint(x: top.x, y: top.y + r))
                path.addCurve(to: CGPoint(x: side.x - r, y: side.y),
                              control1: CGPoint(x: top.x, y: 0.47 * s), control2: CGPoint(x: 0.4 * s, y: side.y))
            }
            .stroke(style: StrokeStyle(lineWidth: max(1, 0.105 * s), lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

extension Track.Checks {
    var symbol: String {
        switch self {
        case .failed: "xmark.circle.fill"
        case .passed: "checkmark.circle.fill"
        case .running: "circle.dotted"
        case .none: "clock"
        }
    }

    var color: Color {
        switch self {
        case .failed: Tokens.StageColor.text(.red)
        case .passed: Tokens.StageColor.text(.green)
        case .running: Tokens.StageColor.text(.blue)
        case .none: Tokens.StageColor.quietTrackNode
        }
    }

    var words: String {
        switch self {
        case .failed: "checks failed"
        case .passed: "checks passed"
        case .running: "checks running"
        case .none: "no checks"
        }
    }
}

extension Track.Reviews {
    var symbol: String {
        switch self {
        case .changes: "plusminus.circle.fill"
        case .comments: "text.bubble.fill"
        case .approved: "checkmark.circle.fill"
        case .partial: "circle.lefthalf.filled"
        case .pending, .none: "clock"
        }
    }

    var color: Color {
        switch self {
        case .changes: Tokens.StageColor.text(.red)
        case .comments: Tokens.StageColor.text(.amber)
        case .approved: Tokens.StageColor.text(.green)
        case .partial: Tokens.Palette.secondary
        case .pending, .none: Tokens.StageColor.quietTrackNode
        }
    }

    var words: String {
        switch self {
        case .changes: "changes requested"
        case .comments: "comments left"
        case .approved: "approved"
        case .partial: "partly approved"
        case .pending: "review pending"
        case .none: "no reviews"
        }
    }
}

extension Track.Merge {
    var color: Color {
        switch self {
        case .mergeable: Tokens.StageColor.text(.green)
        case .conflict: Tokens.StageColor.text(.amber)
        case .merged: Tokens.StageColor.text(.violet)
        case .blocked: Tokens.StageColor.quietTrackNode
        }
    }

    var words: String {
        switch self {
        case .mergeable: "mergeable"
        case .conflict: "merge conflict"
        case .merged: "merged"
        case .blocked: "merge blocked"
        }
    }
}
