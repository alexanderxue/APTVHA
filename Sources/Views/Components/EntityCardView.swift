import SwiftUI

// MARK: - Domain Accent Color Mapping
extension HAEntity {
    var accentColor: Color {
        if isUnavailable { return Color.gray }
        switch domain {
        case .light:
            if isActive, let rgb = rgbColor {
                return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
            }
            return TVTheme.warmAmber
        case .climate:
            switch state.lowercased() {
            case "heat": return TVTheme.heatOrange
            case "cool": return TVTheme.coolCyan
            case "dry": return TVTheme.warmAmber
            case "auto", "heat_cool": return TVTheme.ecoGreen
            default: return TVTheme.coolCyan
            }
        case .waterHeater:
            return TVTheme.heatOrange
        case .mediaPlayer:
            return TVTheme.mediaPurple
        case .scene, .script, .button:
            return TVTheme.mediaPurple
        case .vacuum, .fan:
            return TVTheme.ecoGreen
        case .alarmControlPanel, .lock:
            return TVTheme.alertRed
        case .cover:
            return TVTheme.haBlue
        default:
            return TVTheme.haBlue
        }
    }

    /// Whether this entity has a rich detail control sheet (dimmer, thermostat, cover slider, etc.)
    var hasRichDetailControl: Bool {
        switch domain {
        case .light, .climate, .cover, .mediaPlayer, .fan, .vacuum, .camera, .waterHeater:
            return true
        default:
            return false
        }
    }
}

// MARK: - Primary Smart Home Entity Tile (Native Siri Remote Focus Engine)
struct EntityCardView: View {
    @EnvironmentObject private var store: AppStore
    let entity: HAEntity
    var showAreaSubtitle: Bool = false
    var compact: Bool = false

    @Environment(\.isFocused) private var envFocused
    @State private var pulseActive = false

    private var isFavorite: Bool {
        store.isFavorite(entity)
    }

    private var areaLabel: String? {
        showAreaSubtitle ? store.areaName(for: entity) : nil
    }

    private var iconBadgeColor: Color {
        if entity.isUnavailable { return Color.white.opacity(0.18) }
        return entity.isActive ? entity.accentColor : Color.white.opacity(0.14)
    }

    var body: some View {
        Button {
            triggerPulse()
            store.primaryAction(for: entity)
        } label: {
            VStack(alignment: .leading, spacing: compact ? 12 : 16) {
                HStack(alignment: .top) {
                    ZStack {
                        Circle()
                            .fill(iconBadgeColor.opacity(entity.isActive ? 0.28 : 0.16))
                            .frame(width: compact ? 56 : 66, height: compact ? 56 : 66)
                        Image(systemName: entity.sfSymbol)
                            .font(.system(size: compact ? 26 : 30, weight: .semibold))
                            .foregroundColor(
                                entity.isUnavailable
                                    ? TVTheme.textMuted
                                    : (entity.isActive ? entity.accentColor : TVTheme.textPrimary.opacity(0.88))
                            )
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 6) {
                        if isFavorite {
                            Image(systemName: "star.fill")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(TVTheme.warmAmber)
                        }
                        if entity.hasRichDetailControl {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundColor(TVTheme.textMuted)
                        }
                    }
                }

                Spacer(minLength: 4)

                VStack(alignment: .leading, spacing: 6) {
                    Text(entity.friendlyName)
                        .font(.system(size: compact ? 23 : 26, weight: .bold, design: .rounded))
                        .foregroundColor(entity.isUnavailable ? TVTheme.textMuted : TVTheme.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 8) {
                        Circle()
                            .fill(
                                entity.isUnavailable
                                    ? TVTheme.alertRed.opacity(0.7)
                                    : (entity.isActive ? entity.accentColor : TVTheme.textMuted.opacity(0.6))
                            )
                            .frame(width: 9, height: 9)

                        Text(entity.stateDisplayText)
                            .font(.system(size: compact ? 20 : 22, weight: .medium, design: .rounded))
                            .foregroundColor(
                                entity.isActive ? TVTheme.textPrimary.opacity(0.92) : TVTheme.textSecondary
                            )
                            .lineLimit(1)

                        if let areaLabel, !areaLabel.isEmpty {
                            Text("· \(areaLabel)")
                                .font(.system(size: 19, weight: .regular))
                                .foregroundColor(TVTheme.textMuted)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .padding(compact ? 22 : 26)
            .frame(maxWidth: .infinity, minHeight: compact ? 185 : 216, alignment: .topLeading)
            .opacity(entity.isUnavailable ? 0.62 : 1.0)
            .scaleEffect(pulseActive ? 0.96 : 1.0)
        }
        .buttonStyle(
            TVCardButtonStyle(
                accentColor: entity.accentColor,
                isActive: entity.isActive,
                cornerRadius: TVTheme.cardRadius
            )
        )
        // Native Siri Remote Play/Pause shortcut: instantly open rich detail controls!
        .onPlayPauseCommand {
            store.selectedDetailEntityId = entity.entityId
        }
        // Native Siri Remote Long-Press Select context menu
        .contextMenu {
            Button {
                store.selectedDetailEntityId = entity.entityId
            } label: {
                Label("详细控制与属性", systemImage: "slider.horizontal.3")
            }

            Button {
                store.toggleFavorite(entity)
            } label: {
                Label(isFavorite ? "取消首页收藏" : "添加到首页收藏", systemImage: isFavorite ? "star.slash" : "star.fill")
            }

            if !entity.domain.isActionOnly {
                Button {
                    store.primaryAction(for: entity)
                } label: {
                    Label(entity.isActive ? "关闭设备" : "开启设备", systemImage: "power")
                }
            }
        }
    }

    private func triggerPulse() {
        withAnimation(.easeOut(duration: 0.1)) {
            pulseActive = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                pulseActive = false
            }
        }
    }
}
