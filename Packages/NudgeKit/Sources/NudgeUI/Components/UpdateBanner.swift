import NudgeCore
import SwiftUI

/// The call to action while a newer version is waiting: a brand-violet strip with one Update button, the whole strip
/// being the button. Violet under white text reads the same on the dropdown's glass and the dark settings window.
/// After Install in Sparkle's prompt it holds a spinner until Nudge relaunches.
struct UpdateBanner: View {
    let offer: UpdateStatus.Offer
    var compact = false
    let install: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: install) {
            HStack(spacing: compact ? 10 : 12) {
                badge
                VStack(alignment: .leading, spacing: 1) {
                    Text(offer.installing ? "Installing Nudge \(offer.version)…" : "Nudge \(offer.version) is ready")
                        .font(compact ? Tokens.Typo.menuItem.weight(.bold) : Tokens.Typo.settingsBody.weight(.bold))
                    Text(offer.installing ? "Nudge relaunches when it's done." : "Installs and relaunches in about a second.")
                        .font(compact ? Tokens.Typo.caption : Tokens.Typo.rowSubtitle)
                        .foregroundStyle(.white.opacity(0.8))
                }
                .foregroundStyle(.white)
                .contentTransition(.opacity)
                Spacer(minLength: 8)
                if !offer.installing {
                    Text("Update")
                        .font(compact ? Tokens.Typo.button.weight(.bold) : Tokens.Typo.settingsBody.weight(.bold))
                        .foregroundStyle(Tokens.Palette.accentPressed)
                        .padding(.horizontal, compact ? 12 : 14)
                        .frame(height: compact ? 24 : 30)
                        .background(.white.opacity(hovered ? 1 : 0.92), in: Capsule())
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            .padding(.leading, compact ? 8 : 10).padding(.trailing, compact ? 8 : 12).padding(.vertical, compact ? 7 : 10)
            .frame(minHeight: compact ? 40 : 52)
            .background(fill, in: shape)
            .overlay { shape.strokeBorder(.white.opacity(0.18), lineWidth: 0.5) }
            .shadow(color: Tokens.Palette.accent.opacity(lifted ? 0.45 : 0.3), radius: lifted ? 10 : 6, y: 2)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .focusable(false)
        // Not `.disabled`, which would fade the whole strip while the spinner runs.
        .allowsHitTesting(!offer.installing)
        .onHover { hovered = $0 }
        .motion(Motion.crossfade, value: hovered)
        .motion(Motion.crossfade, value: offer)
        .help(offer.installing ? "" : "Install Nudge \(offer.version)")
        .accessibilityLabel(offer.installing ? "Installing Nudge \(offer.version)" : "Nudge \(offer.version) is ready")
        .accessibilityHint(offer.installing ? "" : "Installs the update and relaunches Nudge")
    }

    private var lifted: Bool { hovered && !offer.installing }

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
        LinearGradient(colors: [Tokens.Palette.accent, Color(hex: lifted ? 0x9D5CFF : 0x9A4DFF)],
                       startPoint: .leading, endPoint: .trailing)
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
