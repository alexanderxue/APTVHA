import SwiftUI

// MARK: - Live Connection Status Pill
struct ConnectionStatusBadge: View {
    let state: HAConnectionState

    private var dotColor: Color {
        switch state {
        case .connected: return TVTheme.ecoGreen
        case .connecting, .authenticating, .reconnecting: return TVTheme.warmAmber
        case .failed: return TVTheme.alertRed
        case .disconnected: return TVTheme.textMuted
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(dotColor)
                .frame(width: 11, height: 11)
                .shadow(color: dotColor.opacity(0.8), radius: 6)
            Text(state.displayText)
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .foregroundColor(TVTheme.textPrimary.opacity(0.9))
                .lineLimit(1)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(
            Capsule(style: .continuous)
                .fill(Color.white.opacity(0.085))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(dotColor.opacity(0.35), lineWidth: 1.2)
        )
    }
}

// MARK: - Floating Siri Remote Operation Toast
struct TVToastOverlay: View {
    let message: String?

    var body: some View {
        VStack {
            if let message, !message.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundColor(TVTheme.haBlue)
                    Text(message)
                        .font(.system(size: 24, weight: .semibold, design: .rounded))
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 30)
                .padding(.vertical, 16)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color(red: 0.08, green: 0.13, blue: 0.22).opacity(0.94))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(TVTheme.haBlue.opacity(0.55), lineWidth: 1.5)
                )
                .shadow(color: Color.black.opacity(0.55), radius: 22, y: 10)
                .padding(.top, 26)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer()
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: message)
        .allowsHitTesting(false)
    }
}

// MARK: - Subtle Siri Remote Key Hint Bar
struct RemoteHintBar: View {
    var hints: [(icon: String, text: String)] = [
        ("hand.tap.fill", "点按：开关 / 执行"),
        ("playpause.fill", "播放键：详细调节"),
        ("ellipsis.circle.fill", "长按：收藏 / 菜单")
    ]

    var body: some View {
        HStack(spacing: 26) {
            ForEach(Array(hints.enumerated()), id: \.offset) { _, hint in
                HStack(spacing: 8) {
                    Image(systemName: hint.icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(TVTheme.haBlue.opacity(0.85))
                    Text(hint.text)
                        .font(.system(size: 19, weight: .medium, design: .rounded))
                        .foregroundColor(TVTheme.textMuted)
                }
            }
        }
    }
}
