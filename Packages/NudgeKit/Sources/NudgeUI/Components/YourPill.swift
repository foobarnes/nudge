import NudgeCore
import SwiftUI

/// The authored companion to the timer: neutral glass, with urgency confined to the badge and stage.
struct YourPill: View {
    let rows: [AuthoredRow]
    let state: NudgeState
    let alone: Bool
    let hovered: Bool
    let presented: Bool
    let open: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.pillMotionScale) private var motionScale
    @State private var glow = 0
    @State private var jiggle = 0

    private var groups: [[AuthoredRow]] {
        let byStage = Dictionary(grouping: rows, by: \.pr.stage)
        return Stage.allCases.compactMap { byStage[$0] }
    }
    private var stale: Bool { !state.authoredIsComplete || state.status.problem != nil }
    private var unread: Bool { rows.contains { state.newAuthoredIDs.contains($0.id) } }

    var body: some View {
        let groups = groups
        let top = groups.first?.first?.pr
        HStack(spacing: 9) {
            Avatar(login: state.viewerLogin ?? "?", size: 22).clipShape(Circle())
            badge(rows.count, tone: top.map { tone($0.stage) } ?? .grey, highlighted: unread)
            if alone || hovered {
                ZStack {
                    // A single chip can be narrower than the solo label. Keep its space so the pill
                    // doesn't shrink out from under the pointer and immediately lose hover.
                    if alone, let top {
                        HStack(spacing: 9) {
                            Text("·").foregroundStyle(Tokens.Palette.secondary)
                            HStack(spacing: 5) {
                                Glyph(name: top.stage.symbol, size: 14).font(.system(size: 14, weight: .heavy))
                                Text(verbatim: top.stageLabel).font(Tokens.Typo.pillCount)
                            }
                            .foregroundStyle(Tokens.StageColor.text(tone(top.stage)))
                        }
                        .opacity(hovered ? 0 : 1)
                    }
                    if hovered { stageCounts(groups) }
                }
            }
        }
        .padding(.leading, 12).padding(.trailing, 15)
        .frame(height: Tokens.Size.pillHeight)
        .fixedSize()
        .background {
            Capsule().fill(Tokens.Palette.glassScrim)
            Capsule().fill(Tokens.Palette.accentGlyph)
                .modifier(Glow(trigger: glow, active: unread && presented, reduced: reduceMotion))
        }
        .glassEffect(.regular, in: .capsule)
        .animation(MorphTiming(reduced: reduceMotion, scale: motionScale).resize, value: hovered)
        .motion(Motion.crossfade, value: top?.stage)
        .modifier(Jiggle(trigger: jiggle))
        .onChange(of: state.newAuthoredPulse, initial: true) {
            guard state.newAuthoredPulse > 0, presented, unread else { return }
            glow += 1
            if state.settings.jiggleOnNewRequests, !reduceMotion { jiggle += 1 }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label(groups))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
        .accessibilityHint("Opens the list on Your PRs")
    }

    private func stageCounts(_ groups: [[AuthoredRow]]) -> some View {
        HStack(spacing: 9) {
            ForEach(groups, id: \.first?.pr.stage) { group in
                if let pr = group.first?.pr {
                    HStack(spacing: 4) {
                        Glyph(name: pr.stage.symbol, size: 11).font(.system(size: 11, weight: .semibold))
                        Text(verbatim: "\(group.count)")
                            .font(.system(size: 13, weight: .heavy, design: .rounded)).monospacedDigit()
                            .contentTransition(.numericText())
                            .motion(Motion.roll, value: group.count)
                    }
                    .foregroundStyle(Tokens.StageColor.text(tone(pr.stage)))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Tokens.StageColor.fill(tone(pr.stage)), in: Capsule())
                    .transition(.opacity)
                }
            }
        }
    }

    private func tone(_ stage: Stage) -> Tokens.StageColor.Tone {
        stale ? .grey : Tokens.StageColor.tone(stage)
    }

    private func label(_ groups: [[AuthoredRow]]) -> String {
        let leading = rows.count == 1 ? "1 of your pull requests needs you" : "\(rows.count) of your pull requests need you"
        let stages = groups.compactMap { group -> String? in
            guard let pr = group.first?.pr else { return nil }
            return "\(group.count) \(pr.stage.pillWords)"
        }
        return ([leading] + stages + (unread ? ["new activity"] : []) + (stale ? ["as of the last sync"] : []))
            .joined(separator: ", ")
    }

    private func badge(_ count: Int, tone: Tokens.StageColor.Tone, highlighted: Bool) -> some View {
        Text(verbatim: "\(count)")
            .font(Tokens.Typo.pillCount).monospacedDigit()
            .foregroundStyle(highlighted ? Color.white : Tokens.StageColor.text(tone))
            .contentTransition(.numericText())
            .motion(Motion.roll, value: count)
            .padding(.horizontal, 7)
            .frame(minWidth: 26, minHeight: 25)
            .background(highlighted ? Tokens.Palette.accent : Tokens.StageColor.fill(tone), in: Capsule())
            .motion(Motion.crossfade, value: highlighted)
    }
}

private extension Stage {
    var pillWords: String {
        switch self {
        case .failing: "with failing checks"
        case .changes: "with changes requested"
        case .comments: "with review comments"
        case .conflict: "with merge conflicts"
        case .noReviewer: "without a reviewer"
        case .ready: "ready to merge"
        default: "waiting on others"
        }
    }
}
