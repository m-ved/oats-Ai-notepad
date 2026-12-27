import SwiftUI

// MARK: - Original MeetingEngine Brand Mark

/// Minimal original brand mark combining an editorial page silhouette with three
/// quiet acoustic waveform strokes (notes + conversation + local intelligence).
/// Avoids generic microphones and sparkle-heavy AI tropes.
struct MEBrandMark: View {
    var size: CGFloat = 24

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(MEColors.accent)
            Canvas { context, canvasSize in
                let w = canvasSize.width
                let h = canvasSize.height
                let strokeColor = Color.white

                // Subtle editorial notebook lines on the left half
                let leftX = w * 0.24
                let lineWidth = max(1.1, w * 0.065)
                for (idx, yFrac) in [0.33, 0.50, 0.67].enumerated() {
                    let len = idx == 2 ? w * 0.18 : w * 0.24
                    var line = Path()
                    line.move(to: CGPoint(x: leftX, y: h * yFrac))
                    line.addLine(to: CGPoint(x: leftX + len, y: h * yFrac))
                    context.stroke(line, with: .color(strokeColor.opacity(0.85)),
                                   style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                }

                // Three calm acoustic rhythm bars on the right half
                let bars: [(x: CGFloat, height: CGFloat)] = [
                    (0.60, 0.24),
                    (0.70, 0.44),
                    (0.80, 0.28)
                ]
                for bar in bars {
                    let bh = h * bar.height
                    let y0 = (h - bh) * 0.5
                    var p = Path()
                    p.move(to: CGPoint(x: w * bar.x, y: y0))
                    p.addLine(to: CGPoint(x: w * bar.x, y: y0 + bh))
                    context.stroke(p, with: .color(strokeColor),
                                   style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Pills & Badges

struct METagPill: View {
    let text: String
    var systemImage: String? = nil
    var tint: Color = MEColors.textSecondary
    var background: Color = MEColors.subtleSurface

    var body: some View {
        HStack(spacing: 5) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 10.5, weight: .medium))
            }
            Text(text)
                .font(METypography.micro)
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(background, in: Capsule())
    }
}

struct MEShortcutBadge: View {
    let keys: String

    var body: some View {
        Text(keys)
            .font(METypography.monoShortcut)
            .foregroundStyle(MEColors.textTertiary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(MEColors.subtleSurface, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(MEColors.borderSubtle, lineWidth: 1)
            )
    }
}

/// Discreet local-offline privacy indicator.
struct MELocalStatusBadge: View {
    let modelName: String
    var compact: Bool = false

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(MEColors.accent)
                .frame(width: 6, height: 6)
            Text(compact ? "On-device" : "Local · \(modelName)")
                .font(METypography.micro)
                .foregroundStyle(MEColors.textSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(MEColors.subtleSurface.opacity(0.85), in: Capsule())
        .overlay(Capsule().strokeBorder(MEColors.borderSubtle, lineWidth: 1))
        .help("All audio capture and AI transcription happen locally on your Mac.")
    }
}

// MARK: - Interactive Buttons

struct MEPrimaryButton: View {
    let title: String
    var systemImage: String? = nil
    var trailingImage: String? = nil
    var action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 12.5, weight: .semibold))
                }
                Text(title)
                    .font(METypography.controlLabel)
                    .lineLimit(1)
                if let trailingImage {
                    Image(systemName: trailingImage)
                        .font(.system(size: 12, weight: .semibold))
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(MEColors.accentOnFill)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(hovered ? MEColors.accentHover : MEColors.accent,
                        in: RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

struct MESecondaryButton: View {
    let title: String
    var systemImage: String? = nil
    var tint: Color = MEColors.textPrimary
    var action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 12, weight: .medium))
                }
                Text(title)
                    .font(METypography.controlLabel)
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(tint)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(hovered ? MEColors.hover : MEColors.elevated,
                        in: RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: MERadius.sm, style: .continuous)
                    .strokeBorder(MEColors.borderSubtle, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

struct MEIconButton: View {
    let systemImage: String
    let helpText: String
    var isActive: Bool = false
    var tint: Color? = nil
    var action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(tint ?? (isActive ? MEColors.accent : MEColors.textSecondary))
                .frame(width: 28, height: 28)
                .background(
                    isActive ? MEColors.accentSoft : (hovered ? MEColors.hover : Color.clear),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(helpText)
        .accessibilityLabel(helpText)
    }
}

// MARK: - Editorial Segmented Tab Switcher

struct MESegmentedTabs<Option: Hashable & Identifiable>: View {
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String
    var icon: ((Option) -> String?)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let active = selection == option
                Button {
                    withAnimation(MEAnimations.quick(reduceMotion: reduceMotion)) {
                        selection = option
                    }
                } label: {
                    HStack(spacing: 5) {
                        if let name = icon?(option) {
                            Image(systemName: name)
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        Text(label(option))
                            .font(METypography.metadataMedium)
                    }
                    .foregroundStyle(active ? MEColors.textPrimary : MEColors.textSecondary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(
                        active ? MEColors.elevated : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(active ? MEColors.borderSubtle : Color.clear, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(MEColors.subtleSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

// MARK: - Compact Simulated Audio Waveform (Lightweight, Reduce-Motion Safe)

struct MECompactWaveform: View {
    let levels: [CGFloat]
    var isActive: Bool
    var color: Color = MEColors.accent
    var barWidth: CGFloat = 2.5
    var maxHeight: CGFloat = 16
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(Array(levels.enumerated()), id: \.offset) { idx, level in
                let effective = isActive ? (reduceMotion ? 0.45 : max(0.18, min(1.0, level))) : 0.18
                Capsule(style: .continuous)
                    .fill(isActive ? color : MEColors.textTertiary.opacity(0.45))
                    .frame(width: barWidth, height: max(3, maxHeight * effective))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: level)
                    .id(idx)
            }
        }
        .frame(height: maxHeight)
        .accessibilityHidden(true)
    }
}

// MARK: - Calm Empty State

struct MEEmptyStateView: View {
    let symbol: String
    let title: String
    let subtitle: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: MESpacing.sm) {
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(MEColors.textTertiary)
                .padding(.bottom, MESpacing.xxs)
            Text(title)
                .font(METypography.subheading)
                .foregroundStyle(MEColors.textPrimary)
            Text(subtitle)
                .font(METypography.rowPreview)
                .foregroundStyle(MEColors.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
            if let actionTitle, let action {
                MEPrimaryButton(title: actionTitle, action: action)
                    .padding(.top, MESpacing.xs)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(MESpacing.xxl)
    }
}

// MARK: - Participant Avatar Cluster

struct MEAvatarChip: View {
    let initials: String
    let colorIndex: Int
    var size: CGFloat = 22

    var body: some View {
        Text(initials)
            .font(.system(size: size * 0.40, weight: .semibold))
            .foregroundStyle(MEColors.speakerColor(index: colorIndex))
            .frame(width: size, height: size)
            .background(MEColors.elevated, in: Circle())
            .background(MEColors.speakerColor(index: colorIndex).opacity(0.16), in: Circle())
            .overlay(Circle().strokeBorder(MEColors.canvas, lineWidth: 1.5))
    }
}
