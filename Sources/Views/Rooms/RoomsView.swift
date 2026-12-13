import SwiftUI

struct RoomsView: View {
    @EnvironmentObject private var store: AppStore
    @Binding var selectedAreaId: String?

    private static let unassignedKey = "__unassigned__"

    private let gridColumns = [
        GridItem(.flexible(), spacing: TVTheme.gridSpacing),
        GridItem(.flexible(), spacing: TVTheme.gridSpacing),
        GridItem(.flexible(), spacing: TVTheme.gridSpacing)
    ]

    private var activeAreaId: String? {
        if let selected = selectedAreaId { return selected }
        return store.areasWithEntities.first?.areaId ?? RoomsView.unassignedKey
    }

    private var displayedEntities: [HAEntity] {
        guard let currentId = activeAreaId else { return [] }
        if currentId == RoomsView.unassignedKey {
            return store.unassignedControllableEntities()
        }
        return store.entities(inArea: currentId)
    }

    private var currentTitle: String {
        guard let currentId = activeAreaId else { return "房间" }
        if currentId == RoomsView.unassignedKey { return "未分配房间" }
        return store.areas.first(where: { $0.areaId == currentId })?.name ?? "房间"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 44) {
            // Left Focusable Room Sidebar
            VStack(alignment: .leading, spacing: 18) {
                Text("全部房间")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundColor(TVTheme.textPrimary)
                    .padding(.horizontal, 12)

                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 16) {
                        ForEach(store.areasWithEntities) { area in
                            RoomSidebarRow(
                                name: area.name,
                                activeLights: store.activeLightsCount(inArea: area.areaId),
                                temperatureText: store.temperatureText(inArea: area.areaId),
                                count: store.entities(inArea: area.areaId).count,
                                isSelected: activeAreaId == area.areaId
                            ) {
                                selectedAreaId = area.areaId
                            }
                        }

                        let unassignedCount = store.unassignedControllableEntities().count
                        if unassignedCount > 0 {
                            RoomSidebarRow(
                                name: "未分配房间",
                                activeLights: 0,
                                temperatureText: nil,
                                count: unassignedCount,
                                isSelected: activeAreaId == RoomsView.unassignedKey
                            ) {
                                selectedAreaId = RoomsView.unassignedKey
                            }
                        }
                    }
                    .padding(.vertical, 12)
                    .padding(.horizontal, 6)
                }
            }
            .frame(width: 390)
            .focusSection()

            // Right Room Entities Grid
            VStack(alignment: .leading, spacing: 26) {
                HStack(spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(currentTitle)
                            .font(.system(size: 38, weight: .bold, design: .rounded))
                            .foregroundColor(TVTheme.textPrimary)
                        if let id = activeAreaId, id != RoomsView.unassignedKey {
                            HStack(spacing: 16) {
                                if let temp = store.temperatureText(inArea: id) {
                                    Label(temp, systemImage: "thermometer.medium")
                                        .font(.system(size: 22, weight: .semibold))
                                        .foregroundColor(TVTheme.coolCyan)
                                }
                                Text("\(displayedEntities.count) 个设备")
                                    .font(.system(size: 22, weight: .medium))
                                    .foregroundColor(TVTheme.textSecondary)
                            }
                        }
                    }

                    Spacer()

                    if activeAreaId != RoomsView.unassignedKey {
                        Button {
                            store.config.showSensorsInRooms.toggle()
                            store.saveConfig()
                        } label: {
                            Label(
                                store.config.showSensorsInRooms ? "仅看常用控制" : "显示全部实体",
                                systemImage: store.config.showSensorsInRooms ? "line.3.horizontal.decrease.circle.fill" : "square.grid.3x3"
                            )
                            .font(.system(size: 21, weight: .semibold, design: .rounded))
                        }
                        .buttonStyle(
                            TVPillButtonStyle(
                                accentColor: TVTheme.haBlue,
                                isSelected: store.config.showSensorsInRooms
                            )
                        )
                    }
                }
                .focusSection()

                if displayedEntities.isEmpty {
                    TVEmptyStateView(
                        symbol: "square.dashed",
                        title: "该区域暂无可见设备",
                        message: "如果设备属于传感器类型，可点击右上角“显示传感器”查看。"
                    )
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(columns: gridColumns, spacing: TVTheme.gridSpacing) {
                            ForEach(displayedEntities) { entity in
                                EntityCardView(entity: entity)
                            }
                        }
                        .padding(.vertical, 16)
                        .padding(.horizontal, 10)
                    }
                    .focusSection()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, TVTheme.horizontalPadding)
        .padding(.top, 24)
        .padding(.bottom, 40)
    }
}

private struct RoomSidebarRow: View {
    let name: String
    let activeLights: Int
    let temperatureText: String?
    let count: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(name)
                        .font(.system(size: 25, weight: .bold, design: .rounded))
                        .foregroundColor(TVTheme.textPrimary)
                        .lineLimit(1)
                    HStack(spacing: 10) {
                        if activeLights > 0 {
                            Label("\(activeLights)", systemImage: "lightbulb.fill")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(TVTheme.warmAmber)
                        }
                        if let temp = temperatureText {
                            Text(temp)
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(TVTheme.coolCyan)
                        }
                        Text("\(count) 项")
                            .font(.system(size: 18))
                            .foregroundColor(TVTheme.textMuted)
                    }
                }
                Spacer()
                if isSelected {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(TVTheme.haBlue)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(
            TVCardButtonStyle(
                accentColor: isSelected ? TVTheme.haBlue : TVTheme.warmAmber,
                isActive: isSelected,
                cornerRadius: 20,
                scaleOnFocus: 1.04
            )
        )
    }
}
