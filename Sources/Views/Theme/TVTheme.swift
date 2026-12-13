import SwiftUI

// MARK: - Home Assistant tvOS Visual Design System
// Designed for 10-foot living-room viewing on OLED / 4K TVs with native Siri Remote Focus Engine feel.

enum TVTheme {
    // MARK: Brand & Accent Colors
    static let haBlue = Color(red: 0.09, green: 0.74, blue: 0.96)          // #18BCF2 Home Assistant Cyan-Blue
    static let haBlueDeep = Color(red: 0.04, green: 0.45, blue: 0.76)      // #0A73C2
    static let warmAmber = Color(red: 1.00, green: 0.76, blue: 0.28)       // Active Lights
    static let coolCyan = Color(red: 0.22, green: 0.82, blue: 0.98)        // Cooling / Climate
    static let heatOrange = Color(red: 1.00, green: 0.50, blue: 0.22)      // Heating / Water Heater
    static let ecoGreen = Color(red: 0.24, green: 0.85, blue: 0.54)        // Connected / Eco / Vacuum
    static let mediaPurple = Color(red: 0.66, green: 0.48, blue: 1.00)     // Media Player / Scenes
    static let alertRed = Color(red: 1.00, green: 0.36, blue: 0.36)        // Error / Alarm / Offline

    // MARK: Ambient Surface Colors
    static let canvasTop = Color(red: 0.04, green: 0.06, blue: 0.11)       // #0A0F1C
    static let canvasBottom = Color(red: 0.07, green: 0.10, blue: 0.17)    // #121A2B
    static let cardIdleFill = Color.white.opacity(0.075)
    static let cardFocusedFill = Color.white.opacity(0.14)
    static let cardStrokeIdle = Color.white.opacity(0.10)
    static let cardStrokeFocused = Color.white.opacity(0.75)

    // MARK: Text Hierarchy
    static let textPrimary = Color.white
    static let textSecondary = Color.white.opacity(0.72)
    static let textMuted = Color.white.opacity(0.46)

    // MARK: Corner Radii & Spacing
    static let cardRadius: CGFloat = 28
    static let pillRadius: CGFloat = 18
    static let gridSpacing: CGFloat = 34
    static let sectionSpacing: CGFloat = 46
    static let horizontalPadding: CGFloat = 80

    // MARK: Focus Motion
    static let focusSpring = Animation.spring(response: 0.26, dampingFraction: 0.78)
}

// MARK: - Ambient Cinema Background
struct TVAmbientBackground: View {
    var accent: Color = TVTheme.haBlue

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [TVTheme.canvasTop, TVTheme.canvasBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [accent.opacity(0.16), Color.clear],
                center: .topTrailing,
                startRadius: 40,
                endRadius: 900
            )

            RadialGradient(
                colors: [TVTheme.haBlueDeep.opacity(0.12), Color.clear],
                center: .bottomLeading,
                startRadius: 20,
                endRadius: 800
            )
        }
        .ignoresSafeArea()
    }
}

// MARK: - Native Siri Remote Focus Card Button Style
/// Gives every interactive tile crisp Apple TV focus elevation, glowing accent halo,
/// and tactile press compression without relying on default gray tvOS focus boxes.
struct TVCardButtonStyle: ButtonStyle {
    var accentColor: Color = TVTheme.haBlue
    var isActive: Bool = false
    var cornerRadius: CGFloat = TVTheme.cardRadius
    var scaleOnFocus: CGFloat = 1.055

    func makeBody(configuration: Configuration) -> some View {
        TVCardButtonContainer(
            configuration: configuration,
            accentColor: accentColor,
            isActive: isActive,
            cornerRadius: cornerRadius,
            scaleOnFocus: scaleOnFocus
        )
    }
}

private struct TVCardButtonContainer: View {
    let configuration: ButtonStyle.Configuration
    let accentColor: Color
    let isActive: Bool
    let cornerRadius: CGFloat
    let scaleOnFocus: CGFloat

    @Environment(\.isFocused) private var isFocused

    private var fillStyle: LinearGradient {
        if isActive {
            return LinearGradient(
                colors: [
                    accentColor.opacity(isFocused ? 0.42 : 0.28),
                    accentColor.opacity(isFocused ? 0.22 : 0.12)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            return LinearGradient(
                colors: [
                    Color.white.opacity(isFocused ? 0.16 : 0.085),
                    Color.white.opacity(isFocused ? 0.09 : 0.045)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private var borderGradient: LinearGradient {
        if isFocused {
            return LinearGradient(
                colors: [
                    Color.white.opacity(0.95),
                    accentColor.opacity(0.85),
                    Color.white.opacity(0.55)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else if isActive {
            return LinearGradient(
                colors: [accentColor.opacity(0.55), accentColor.opacity(0.18)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            return LinearGradient(
                colors: [Color.white.opacity(0.14), Color.white.opacity(0.05)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    var body: some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(fillStyle)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(borderGradient, lineWidth: isFocused ? 3.5 : 1.5)
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .shadow(
                color: isFocused
                    ? (isActive ? accentColor.opacity(0.45) : Color.black.opacity(0.65))
                    : Color.black.opacity(0.25),
                radius: isFocused ? 28 : 10,
                x: 0,
                y: isFocused ? 14 : 5
            )
            .scaleEffect(configuration.isPressed ? 0.97 : (isFocused ? scaleOnFocus : 1.0))
            .animation(TVTheme.focusSpring, value: isFocused)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Pill Action Button Style (for filters, chips, modal controls)
struct TVPillButtonStyle: ButtonStyle {
    var accentColor: Color = TVTheme.haBlue
    var isSelected: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        TVPillButtonContainer(
            configuration: configuration,
            accentColor: accentColor,
            isSelected: isSelected
        )
    }
}

private struct TVPillButtonContainer: View {
    let configuration: ButtonStyle.Configuration
    let accentColor: Color
    let isSelected: Bool

    @Environment(\.isFocused) private var isFocused

    var body: some View {
        configuration.label
            .padding(.horizontal, 28)
            .padding(.vertical, 14)
            .background(
                Capsule(style: .continuous)
                    .fill(
                        isFocused
                            ? Color.white
                            : (isSelected ? accentColor.opacity(0.32) : Color.white.opacity(0.10))
                    )
            )
            .foregroundColor(
                isFocused
                    ? TVTheme.canvasTop
                    : (isSelected ? .white : TVTheme.textSecondary)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        isSelected && !isFocused ? accentColor.opacity(0.75) : Color.white.opacity(0.12),
                        lineWidth: 1.5
                    )
            )
            .shadow(color: isFocused ? Color.white.opacity(0.28) : .clear, radius: 16, y: 8)
            .scaleEffect(configuration.isPressed ? 0.96 : (isFocused ? 1.06 : 1.0))
            .animation(TVTheme.focusSpring, value: isFocused)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Reusable Section Header
struct TVSectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var symbol: String? = nil
    var accent: Color = TVTheme.haBlue

    var body: some View {
        HStack(spacing: 14) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundColor(accent)
            }
            Text(title)
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .foregroundColor(TVTheme.textPrimary)

            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundColor(TVTheme.textMuted)
                    .padding(.leading, 4)
            }
            Spacer()
        }
    }
}

// MARK: - Reusable Empty State View
struct TVEmptyStateView: View {
    let symbol: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: symbol)
                .font(.system(size: 64, weight: .light))
                .foregroundColor(TVTheme.haBlue.opacity(0.85))
            Text(title)
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundColor(TVTheme.textPrimary)
            Text(message)
                .font(.system(size: 24))
                .foregroundColor(TVTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 720)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(TVPillButtonStyle(accentColor: TVTheme.haBlue, isSelected: true))
                    .padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(60)
    }
}
