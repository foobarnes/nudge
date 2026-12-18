import AppKit
import NudgeCore
import SwiftUI

/// All | To review N | Your PRs N, under the list's header. A filter rather than a saved setting, so it stays a
/// segmented control where Settings uses pop-up pickers. Shown only while your PRs are tracked.
struct ListFilterBar: View {
    let state: NudgeState
    /// What the panel's own padding lacks of 10pt, so the bar sits 10pt from the panel's edges.
    var inset: CGFloat = 2
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var thumb

    var body: some View {
        HStack(spacing: 2) {
            segment(.all, "All", count: nil)
            segment(.review, "To review", count: state.rows.count)
            segment(.mine, "Your PRs", count: state.listedAuthoredCount)
        }
        .padding(2)
        .background(Tokens.Palette.fill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .padding(.horizontal, inset)
        .padding(.bottom, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Show")
    }

    private func segment(_ mode: ListFilterMode, _ title: String, count: Int?) -> some View {
        let on = state.listFilter == mode
        return Button {
            withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy(duration: 0.2)) {
                state.listFilter = mode
            }
            state.acknowledgeVisibleReviewRows()
        } label: {
            HStack(spacing: 5) {
                Text(title).foregroundStyle(Tokens.Palette.text)
                if let count {
                    Text(verbatim: "\(count)").monospacedDigit()
                        .foregroundStyle(Tokens.Palette.secondary)
                        .contentTransition(.numericText())
                        .motion(Motion.roll, value: count)
                }
            }
            .font(Tokens.Typo.button.weight(on ? .bold : .semibold))
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .frame(height: Self.height)
            .background {
                if reduceMotion {
                    highlight.opacity(on ? 1 : 0)
                } else if on {
                    highlight.matchedGeometryEffect(id: "thumb", in: thumb)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count.map { "\(title), \($0)" } ?? title)
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }

    private var highlight: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(Self.thumbFill)
            .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
    }

    static let height: CGFloat = 26
    /// White on light glass, a lighter step on dark: the selected segment of the pre-#43 `Segmented`.
    private static let thumbFill = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor.white.withAlphaComponent(0.2) : .white
    })
}
