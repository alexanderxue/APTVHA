import SwiftUI

// MARK: - Siri Remote Friendly Value Adjuster (tvOS Replacement for iOS Slider)
/// tvOS does not provide SwiftUI's Slider. TVAdjustControl lets users adjust
/// brightness, color temperature, target temperature, cover position, fan speed,
/// or volume naturally using Siri Remote left/right/select buttons and quick presets.
struct TVAdjustControl: View {
    let title: String
    let valueText: String
    let progress: Double            // 0.0 ... 1.0
    var accentColor: Color = TVTheme.haBlue
    var decrementSymbol: String = "minus"
    var incrementSymbol: String = "plus"
    var presets: [(label: String, action: () -> Void)] = []
    let onDecrement: () -> Void
    let onIncrement: () -> Void

    @FocusState private var barFocused: Bool

    private var clampedProgress: Double {
        min(max(progress, 0.0), 1.0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text(title)
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .foregroundColor(TVTheme.textSecondary)
                Spacer()
                Text(valueText)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundColor(TVTheme.textPrimary)
                    .monospacedDigit()
            }

            HStack(spacing: 24) {
                Button(action: onDecrement) {
                    Image(systemName: decrementSymbol)
                        .font(.system(size: 28, weight: .bold))
                        .frame(width: 72, height: 64)
                }
                .buttonStyle(TVCardButtonStyle(accentColor: accentColor, isActive: false, cornerRadius: 20, scaleOnFocus: 1.08))

                // Interactive focusable bar: focus and press Left/Right on Siri Remote to step
                Button(action: {}) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule(style: .continuous)
                                .fill(Color.white.opacity(0.12))
                            Capsule(style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [accentColor.opacity(0.85), accentColor],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(24, geo.size.width * clampedProgress))
                        }
                    }
                    .frame(height: 26)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 19)
                }
                .buttonStyle(TVCardButtonStyle(accentColor: accentColor, isActive: true, cornerRadius: 20, scaleOnFocus: 1.03))
                .focused($barFocused)
                .onMoveCommand { direction in
                    switch direction {
                    case .left:
                        onDecrement()
                    case .right:
                        onIncrement()
                    default:
                        break
                    }
                }

                Button(action: onIncrement) {
                    Image(systemName: incrementSymbol)
                        .font(.system(size: 28, weight: .bold))
                        .frame(width: 72, height: 64)
                }
                .buttonStyle(TVCardButtonStyle(accentColor: accentColor, isActive: false, cornerRadius: 20, scaleOnFocus: 1.08))
            }

            if !presets.isEmpty {
                HStack(spacing: 16) {
                    ForEach(Array(presets.enumerated()), id: \.offset) { _, preset in
                        Button(preset.label, action: preset.action)
                            .font(.system(size: 21, weight: .semibold, design: .rounded))
                            .buttonStyle(TVPillButtonStyle(accentColor: accentColor, isSelected: false))
                    }
                    Spacer()
                }
            }
        }
        .padding(28)
        .background(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(Color.white.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Color.white.opacity(0.09), lineWidth: 1.5)
        )
    }
}
