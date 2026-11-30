import NudgeCore
import SwiftUI

/// The call to action while a newer version is waiting: a brand-violet strip with an Update button. Hovering Update
/// slides a quieter Skip out from behind it; the pair stays open while the pointer is on either. Violet under white
/// text reads the same on the dropdown's glass and the dark settings window. After Install in Sparkle's prompt the
/// strip holds a spinner until Nudge relaunches.
struct UpdateBanner: View {
    let offer: UpdateStatus.Offer
    var compact = false
    /// Gallery only: holds Skip out (or tucked away) instead of following the pointer.
    var skipShown: Bool?
    let install: () -> Void
    let skip: () -> Void
    @State private var hovered = false

    private var showsSkip: Bool { !offer.installing && (skipShown ?? hovered) }

    var body: some View {
        HStack(spacing: compact ? 10 : 12) {
            badge
            VStack(alignment: .leading, spacing: 1) {
                Text(offer.installing ? "Installing Nudge \(offer.version)…" : "Nudge \(offer.version) is ready")
                    .font(compact ? Tokens.Typo.menuItem.weight(.bold) : Tokens.Typo.settingsBody.weight(.bold))
                Text(offer.installing ? "Nudge relaunches when it's done." : "Installs and relaunches in a second.")
                    .font(compact ? Tokens.Typo.caption : Tokens.Typo.rowSubtitle)
                    .foregroundStyle(.white.opacity(0.8))
            }
            .lineLimit(1)
            .foregroundStyle(.white)
            .contentTransition(.opacity)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 6)
            if !offer.installing {
                buttons.transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .padding(.leading, compact ? 8 : 10).padding(.trailing, compact ? 8 : 12).padding(.vertical, compact ? 7 : 10)
        .frame(minHeight: compact ? 40 : 52)
        .background(fill, in: shape)
        .overlay { shape.strokeBorder(.white.opacity(0.18), lineWidth: 0.5) }
        .shadow(color: Tokens.Palette.accent.opacity(showsSkip ? 0.45 : 0.3), radius: showsSkip ? 10 : 6, y: 2)
        .motion(Motion.crossfade, value: offer)
        // On the whole strip, not the button pair: the pair's frame and Update inside it have to move in one
        // transaction, or Update jumps out of place while Skip slides.
        .motion(Motion.bounce, value: showsSkip)
        .accessibilityElement(children: .contain)
    }

    /// Skip sits before Update in the row but under it in z-order, so it slides out from Update's leading edge.
    private var buttons: some View {
        HStack(spacing: compact ? 6 : 8) {
            if showsSkip {
                pillButton("Skip", fill: .white.opacity(0.18), text: .white, action: skip)
                    .help("Skip this version. Nudge won't offer it again.")
                    .transition(.modifier(active: TuckedBehind(), identity: TuckedBehind(tucked: false)))
                    .zIndex(0)
            }
            pillButton("Update", fill: .white.opacity(showsSkip ? 1 : 0.92), text: Tokens.Palette.accentPressed, action: install)
                .help("Install Nudge \(offer.version)")
                .accessibilityAction(named: "Skip This Version", skip)
                .zIndex(1)
        }
        .fixedSize()
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }

    private func pillButton(_ title: String, fill: Color, text: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(compact ? Tokens.Typo.button.weight(.bold) : Tokens.Typo.settingsBody.weight(.bold))
                .foregroundStyle(text)
                .padding(.horizontal, compact ? 12 : 14)
                .frame(height: compact ? 24 : 30)
                .background(fill, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
    }

    private var badge: some View {
        ZStack {
            Circle().fill(.white.opacity(0.2))
            if offer.installing {
                ProgressView().controlSize(.small).tint(.white)
            } else {
                Image(systemName: "arrow.down")
                    .font(.system(size: compact ? 12 : 14, weight: .heavy))
                    .foregroundStyle(.white)
                    .symbolEffect(.bounce, options: .nonRepeating, value: offer.version)
            }
        }
        .frame(width: compact ? 26 : 32, height: compact ? 26 : 32)
        .accessibilityHidden(true)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: compact ? Tokens.Radius.row : Tokens.Radius.settingsCard, style: .continuous)
    }

    private var fill: LinearGradient {
        LinearGradient(colors: [Tokens.Palette.accent, Color(hex: showsSkip ? 0x9D5CFF : 0x9A4DFF)],
                       startPoint: .leading, endPoint: .trailing)
    }
}

/// Skip's hidden pose: shifted right under the Update button, shrunk toward it, and faded.
private struct TuckedBehind: ViewModifier {
    var tucked = true

    func body(content: Content) -> some View {
        content
            .scaleEffect(tucked ? 0.6 : 1, anchor: .trailing)
            .offset(x: tucked ? 28 : 0)
            .opacity(tucked ? 0 : 1)
    }
}

extension UpdateStatus {
    /// A newer version the banner offers: found by a check, or installing after the user chose Install.
    struct Offer: Hashable {
        let version: String
        let installing: Bool
    }

    var offer: Offer? {
        switch phase {
        case let .available(version): Offer(version: version, installing: false)
        case let .installing(version): Offer(version: version, installing: true)
        default: nil
        }
    }
}
