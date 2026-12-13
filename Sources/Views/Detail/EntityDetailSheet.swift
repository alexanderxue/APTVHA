import SwiftUI
import UIKit

// MARK: - Unified Entity Detail Modal (Triggered by Play/Pause, Long-Press, or Complex Devices)
struct EntityDetailSheet: View {
    @EnvironmentObject private var store: AppStore
    let entity: HAEntity
    let onDismiss: () -> Void

    private var liveEntity: HAEntity {
        store.entities[entity.entityId] ?? entity
    }

    var body: some View {
        ZStack {
            TVAmbientBackground(accent: liveEntity.accentColor)

            VStack(alignment: .leading, spacing: 32) {
                // Header Bar
                HStack(spacing: 24) {
                    ZStack {
                        Circle()
                            .fill(liveEntity.accentColor.opacity(0.26))
                            .frame(width: 84, height: 84)
                        Image(systemName: liveEntity.sfSymbol)
                            .font(.system(size: 38, weight: .bold))
                            .foregroundColor(liveEntity.isActive ? liveEntity.accentColor : TVTheme.textPrimary)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(liveEntity.friendlyName)
                            .font(.system(size: 40, weight: .bold, design: .rounded))
                            .foregroundColor(TVTheme.textPrimary)
                            .lineLimit(1)

                        HStack(spacing: 16) {
                            Text(liveEntity.stateDisplayText)
                                .font(.system(size: 24, weight: .semibold, design: .rounded))
                                .foregroundColor(liveEntity.accentColor)
                            if let area = store.areaName(for: liveEntity) {
                                Text("· \(area)")
                                    .font(.system(size: 22))
                                    .foregroundColor(TVTheme.textSecondary)
                            }
                            Text("· \(liveEntity.entityId)")
                                .font(.system(size: 19, design: .monospaced))
                                .foregroundColor(TVTheme.textMuted)
                        }
                    }

                    Spacer()

                    Button {
                        store.toggleFavorite(liveEntity)
                    } label: {
                        Label(
                            store.isFavorite(liveEntity) ? "已收藏" : "收藏到首页",
                            systemImage: store.isFavorite(liveEntity) ? "star.fill" : "star"
                        )
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                    }
                    .buttonStyle(
                        TVPillButtonStyle(
                            accentColor: TVTheme.warmAmber,
                            isSelected: store.isFavorite(liveEntity)
                        )
                    )

                    Button("完成", action: onDismiss)
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .buttonStyle(TVPillButtonStyle(accentColor: TVTheme.haBlue, isSelected: false))
                }
                .focusSection()

                // Domain-Specific Rich Remote Controls
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 28) {
                        domainBody
                    }
                    .padding(.vertical, 12)
                    .padding(.horizontal, 8)
                }
                .focusSection()
            }
            .padding(.horizontal, 84)
            .padding(.vertical, 52)
        }
        .onExitCommand(perform: onDismiss)
    }

    @ViewBuilder
    private var domainBody: some View {
        switch liveEntity.domain {
        case .light:
            LightControlView(entity: liveEntity)
        case .climate:
            ClimateControlView(entity: liveEntity)
        case .cover:
            CoverControlView(entity: liveEntity)
        case .mediaPlayer:
            MediaPlayerControlView(entity: liveEntity)
        case .fan:
            FanControlView(entity: liveEntity)
        case .vacuum:
            VacuumControlView(entity: liveEntity)
        case .camera:
            CameraDetailInlineView(entity: liveEntity)
        default:
            GenericEntityDetailView(entity: liveEntity)
        }
    }
}

// MARK: - Generic Entity Inspector + Quick Action
private struct GenericEntityDetailView: View {
    @EnvironmentObject private var store: AppStore
    let entity: HAEntity

    private var sortedAttributes: [(String, String)] {
        entity.attributes
            .compactMap { key, val -> (String, String)? in
                guard key != "friendly_name", let text = val.stringValue, !text.isEmpty else { return nil }
                return (key, text)
            }
            .sorted { $0.0 < $1.0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            if entity.domain.isControllable || entity.domain.isActionOnly || entity.domain == .automation {
                HStack(spacing: 24) {
                    Button {
                        store.primaryAction(for: entity)
                    } label: {
                        Label(
                            entity.domain.isActionOnly
                                ? "立即执行"
                                : (entity.isActive ? "关闭设备" : "开启设备"),
                            systemImage: entity.domain.isActionOnly ? "play.fill" : "power"
                        )
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .padding(.horizontal, 40)
                        .padding(.vertical, 20)
                    }
                    .buttonStyle(TVCardButtonStyle(accentColor: entity.accentColor, isActive: true, cornerRadius: 22))
                    Spacer()
                }
            }

            if !sortedAttributes.isEmpty {
                VStack(alignment: .leading, spacing: 16) {
                    Text("实体属性")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .foregroundColor(TVTheme.textSecondary)

                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 24),
                            GridItem(.flexible(), spacing: 24)
                        ],
                        spacing: 16
                    ) {
                        ForEach(sortedAttributes.prefix(16), id: \.0) { key, value in
                            HStack {
                                Text(key)
                                    .font(.system(size: 20, design: .monospaced))
                                    .foregroundColor(TVTheme.textMuted)
                                    .lineLimit(1)
                                Spacer()
                                Text(value)
                                    .font(.system(size: 21, weight: .semibold))
                                    .foregroundColor(TVTheme.textPrimary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 22)
                            .padding(.vertical, 16)
                            .background(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(Color.white.opacity(0.06))
                            )
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Inline Camera Snapshot inside Detail Sheet
private struct CameraDetailInlineView: View {
    @EnvironmentObject private var store: AppStore
    let entity: HAEntity

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            ZStack {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(Color.black.opacity(0.6))
                if let data = store.cameraImages[entity.entityId],
                   let uiImage = UIImage(data: data) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                } else {
                    ProgressView().scaleEffect(1.5)
                }
            }
            .frame(height: 520)

            Button {
                Task { await store.loadCameraImage(entity) }
            } label: {
                Label("刷新监控画面", systemImage: "arrow.clockwise")
                    .font(.system(size: 24, weight: .bold))
            }
            .buttonStyle(TVPillButtonStyle(accentColor: TVTheme.haBlue, isSelected: true))
        }
        .task {
            while !Task.isCancelled {
                await store.loadCameraImage(entity)
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }
}
