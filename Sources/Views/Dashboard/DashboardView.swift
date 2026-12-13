import SwiftUI

struct DashboardView: View {
    @EnvironmentObject private var store: AppStore
    var onSelectRoom: (HAArea) -> Void
    var onSwitchTab: (TVMainTab) -> Void

    private let gridColumns = [
        GridItem(.flexible(), spacing: TVTheme.gridSpacing),
        GridItem(.flexible(), spacing: TVTheme.gridSpacing),
        GridItem(.flexible(), spacing: TVTheme.gridSpacing),
        GridItem(.flexible(), spacing: TVTheme.gridSpacing)
    ]

    private var activeDevicesCount: Int {
        store.entities(forDomainGroup: []).filter { $0.isActive }.count
    }

    private var activeMediaPlayers: [HAEntity] {
        store.entities(forDomainGroup: [.mediaPlayer]).filter { $0.isActive }
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: TVTheme.sectionSpacing) {
                heroSummaryBar

                // Favorites shelf (or helpful quick-start grid if no favorites yet)
                if !store.favoriteEntities.isEmpty {
                    VStack(alignment: .leading, spacing: 24) {
                        TVSectionHeader(
                            title: "我的收藏",
                            subtitle: "\(store.favoriteEntities.count) 个常用设备",
                            symbol: "star.fill",
                            accent: TVTheme.warmAmber
                        )
                        LazyVGrid(columns: gridColumns, spacing: TVTheme.gridSpacing) {
                            ForEach(store.favoriteEntities) { entity in
                                EntityCardView(entity: entity, showAreaSubtitle: true)
                            }
                        }
                    }
                    .focusSection()
                }

                // Quick Scenes & Scripts horizontal shelf
                if !store.sceneAndScriptEntities.isEmpty {
                    VStack(alignment: .leading, spacing: 22) {
                        TVSectionHeader(
                            title: "快捷场景与脚本",
                            subtitle: "点按一键执行",
                            symbol: "sparkles",
                            accent: TVTheme.mediaPurple
                        )
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 26) {
                                ForEach(store.sceneAndScriptEntities) { entity in
                                    ScenePillCard(entity: entity)
                                }
                            }
                            .padding(.vertical, 18)
                            .padding(.horizontal, 8)
                        }
                    }
                    .focusSection()
                }

                // Active Media Players strip (if anything is currently playing)
                if !activeMediaPlayers.isEmpty {
                    VStack(alignment: .leading, spacing: 22) {
                        TVSectionHeader(
                            title: "正在播放",
                            subtitle: "\(activeMediaPlayers.count) 台设备",
                            symbol: "play.tv.fill",
                            accent: TVTheme.mediaPurple
                        )
                        LazyVGrid(columns: gridColumns, spacing: TVTheme.gridSpacing) {
                            ForEach(activeMediaPlayers) { entity in
                                EntityCardView(entity: entity, showAreaSubtitle: true, compact: true)
                            }
                        }
                    }
                    .focusSection()
                }

                // Rooms quick overview
                if !store.areasWithEntities.isEmpty {
                    VStack(alignment: .leading, spacing: 22) {
                        TVSectionHeader(
                            title: "家庭房间",
                            subtitle: "\(store.areasWithEntities.count) 个区域",
                            symbol: "square.split.2x2.fill",
                            accent: TVTheme.haBlue
                        )
                        LazyVGrid(columns: gridColumns, spacing: TVTheme.gridSpacing) {
                            ForEach(store.areasWithEntities) { area in
                                RoomSummaryCard(
                                    area: area,
                                    entityCount: store.entities(inArea: area.areaId).count,
                                    activeLights: store.activeLightsCount(inArea: area.areaId),
                                    temperatureText: store.temperatureText(inArea: area.areaId)
                                ) {
                                    onSelectRoom(area)
                                }
                            }
                        }
                    }
                    .focusSection()
                }

                // Fallback quick lights/switches if user has neither favorites nor rooms yet
                if store.favoriteEntities.isEmpty && store.areasWithEntities.isEmpty {
                    let quickControllable = Array(store.entities(forDomainGroup: [.light, .switchDomain, .climate, .cover]).prefix(12))
                    if !quickControllable.isEmpty {
                        VStack(alignment: .leading, spacing: 22) {
                            TVSectionHeader(
                                title: "常用设备",
                                subtitle: "长按任意卡片可添加到首页收藏",
                                symbol: "house.fill",
                                accent: TVTheme.haBlue
                            )
                            LazyVGrid(columns: gridColumns, spacing: TVTheme.gridSpacing) {
                                ForEach(quickControllable) { entity in
                                    EntityCardView(entity: entity)
                                }
                            }
                        }
                        .focusSection()
                    }
                }
            }
            .padding(.horizontal, TVTheme.horizontalPadding)
            .padding(.top, 24)
            .padding(.bottom, 70)
        }
    }

    // MARK: - Hero Living Room Status Bar
    private var heroSummaryBar: some View {
        HStack(spacing: 28) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    Image(systemName: "house.fill")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundColor(TVTheme.haBlue)
                    Text("Home Assistant")
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .foregroundColor(TVTheme.textPrimary)
                    ConnectionStatusBadge(state: store.connectionState)
                }

                RemoteHintBar()
            }

            Spacer()

            // Quick stat cards
            HStack(spacing: 20) {
                if let weather = store.weatherEntity {
                    HeroMetricPill(
                        symbol: "cloud.sun.fill",
                        label: weather.friendlyName,
                        value: weather.stateDisplayText,
                        accent: TVTheme.coolCyan
                    ) {
                        store.selectedDetailEntityId = weather.entityId
                    }
                }

                HeroMetricPill(
                    symbol: "lightbulb.fill",
                    label: "开启灯光",
                    value: "\(store.activeLightsCount) 盏",
                    accent: store.activeLightsCount > 0 ? TVTheme.warmAmber : TVTheme.textMuted
                ) {
                    onSwitchTab(.devices)
                }

                HeroMetricPill(
                    symbol: "video.fill",
                    label: "安防监控",
                    value: "\(store.cameraEntities.count) 路",
                    accent: TVTheme.haBlue
                ) {
                    onSwitchTab(.cameras)
                }

                HeroMetricPill(
                    symbol: "bolt.fill",
                    label: "运行中设备",
                    value: "\(activeDevicesCount)",
                    accent: TVTheme.ecoGreen
                ) {
                    onSwitchTab(.devices)
                }
            }
        }
        .padding(.vertical, 8)
    }
}

// MARK: - Hero Metric Chip
private struct HeroMetricPill: View {
    let symbol: String
    let label: String
    let value: String
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundColor(accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(value)
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundColor(TVTheme.textPrimary)
                        .lineLimit(1)
                    Text(label)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundColor(TVTheme.textMuted)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
        }
        .buttonStyle(TVCardButtonStyle(accentColor: accent, isActive: false, cornerRadius: 20, scaleOnFocus: 1.07))
    }
}

// MARK: - Scene / Script Action Pill Card
private struct ScenePillCard: View {
    @EnvironmentObject private var store: AppStore
    let entity: HAEntity

    var body: some View {
        Button {
            store.primaryAction(for: entity)
        } label: {
            HStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(TVTheme.mediaPurple.opacity(0.28))
                        .frame(width: 52, height: 52)
                    Image(systemName: entity.sfSymbol)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundColor(TVTheme.mediaPurple)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(entity.friendlyName)
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundColor(TVTheme.textPrimary)
                        .lineLimit(1)
                    Text(entity.domain.categoryName)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundColor(TVTheme.textMuted)
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 20)
            .frame(minWidth: 260, alignment: .leading)
        }
        .buttonStyle(TVCardButtonStyle(accentColor: TVTheme.mediaPurple, isActive: true, cornerRadius: 22))
        .onPlayPauseCommand {
            store.selectedDetailEntityId = entity.entityId
        }
        .contextMenu {
            Button {
                store.toggleFavorite(entity)
            } label: {
                Label(store.isFavorite(entity) ? "取消收藏" : "添加到收藏", systemImage: "star")
            }
        }
    }
}

// MARK: - Room Summary Card (used in Dashboard & Rooms)
struct RoomSummaryCard: View {
    let area: HAArea
    let entityCount: Int
    let activeLights: Int
    let temperatureText: String?
    let onTap: () -> Void

    private var accent: Color {
        activeLights > 0 ? TVTheme.warmAmber : TVTheme.haBlue
    }

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(accent.opacity(0.24))
                            .frame(width: 56, height: 56)
                        Image(systemName: roomSymbol(for: area.name))
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundColor(accent)
                    }
                    Spacer()
                    if let temp = temperatureText {
                        Text(temp)
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .foregroundColor(TVTheme.coolCyan)
                            .monospacedDigit()
                    }
                }

                Spacer(minLength: 6)

                Text(area.name)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundColor(TVTheme.textPrimary)
                    .lineLimit(1)

                HStack(spacing: 12) {
                    if activeLights > 0 {
                        Label("\(activeLights) 盏灯亮", systemImage: "lightbulb.fill")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundColor(TVTheme.warmAmber)
                    } else {
                        Text("灯光已全关")
                            .font(.system(size: 19, weight: .medium))
                            .foregroundColor(TVTheme.textMuted)
                    }
                    Spacer()
                    Text("\(entityCount) 项")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundColor(TVTheme.textSecondary)
                }
            }
            .padding(26)
            .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
        }
        .buttonStyle(TVCardButtonStyle(accentColor: accent, isActive: activeLights > 0, cornerRadius: TVTheme.cardRadius))
    }

    private func roomSymbol(for name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("客") || lower.contains("living") { return "sofa.fill" }
        if lower.contains("卧") || lower.contains("房") || lower.contains("bed") { return "bed.double.fill" }
        if lower.contains("厨") || lower.contains("kitchen") { return "fork.knife" }
        if lower.contains("卫") || lower.contains("浴") || lower.contains("bath") { return "shower.fill" }
        if lower.contains("书") || lower.contains("办") || lower.contains("office") || lower.contains("study") { return "desktopcomputer" }
        if lower.contains("阳") || lower.contains("院") || lower.contains("balcony") { return "sun.max.fill" }
        if lower.contains("餐") || lower.contains("dining") { return "cup.and.saucer.fill" }
        if lower.contains("玄") || lower.contains("门") || lower.contains("entry") { return "door.left.hand.closed" }
        return "square.split.2x2.fill"
    }
}
