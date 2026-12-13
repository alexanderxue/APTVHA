import SwiftUI

enum TVDeviceCategory: String, CaseIterable, Identifiable {
    case controllable = "全部可控"
    case lights = "灯光"
    case switches = "开关"
    case climate = "空调/温控"
    case covers = "窗帘"
    case fans = "风扇"
    case media = "媒体"
    case vacuum = "扫地机"
    case actions = "场景/自动化"
    case sensors = "传感器"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .controllable: return "square.grid.2x2.fill"
        case .lights: return "lightbulb.fill"
        case .switches: return "switch.2"
        case .climate: return "thermometer.medium"
        case .covers: return "blinds.horizontal.closed"
        case .fans: return "fanblades.fill"
        case .media: return "play.tv.fill"
        case .vacuum: return "aqi.medium"
        case .actions: return "sparkles"
        case .sensors: return "gauge.medium"
        }
    }

    var domains: [HADomain] {
        switch self {
        case .controllable: return []
        case .lights: return [.light]
        case .switches: return [.switchDomain, .inputBoolean]
        case .climate: return [.climate, .waterHeater]
        case .covers: return [.cover]
        case .fans: return [.fan]
        case .media: return [.mediaPlayer]
        case .vacuum: return [.vacuum]
        case .actions: return [.scene, .script, .button, .automation]
        case .sensors: return [.sensor, .binarySensor, .weather]
        }
    }
}

struct DevicesView: View {
    @EnvironmentObject private var store: AppStore
    @State private var selectedCategory: TVDeviceCategory = .lights
    @State private var searchText: String = ""
    @State private var onlyActive: Bool = false

    private let gridColumns = [
        GridItem(.flexible(), spacing: TVTheme.gridSpacing),
        GridItem(.flexible(), spacing: TVTheme.gridSpacing),
        GridItem(.flexible(), spacing: TVTheme.gridSpacing),
        GridItem(.flexible(), spacing: TVTheme.gridSpacing)
    ]

    private var filteredEntities: [HAEntity] {
        let base = store.entities(forDomainGroup: selectedCategory.domains, search: searchText)
        let list = onlyActive ? base.filter { $0.isActive } : base
        // Cap massive unfiltered sensor lists gracefully to keep tvOS scrolling silky smooth
        if selectedCategory == .sensors && searchText.isEmpty && list.count > 120 {
            return Array(list.prefix(120))
        }
        return list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            // Top Category Filter Bar
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(TVDeviceCategory.allCases) { category in
                        Button {
                            selectedCategory = category
                        } label: {
                            Label(category.rawValue, systemImage: category.symbol)
                                .font(.system(size: 21, weight: .semibold, design: .rounded))
                        }
                        .buttonStyle(
                            TVPillButtonStyle(
                                accentColor: TVTheme.haBlue,
                                isSelected: selectedCategory == category
                            )
                        )
                    }
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 6)
            }
            .focusSection()

            // Search + Quick Active Filter Row
            HStack(spacing: 22) {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 22))
                        .foregroundColor(TVTheme.textMuted)
                    TextField("搜索设备名称或实体 ID（支持 iPhone 远程键盘）", text: $searchText)
                        .font(.system(size: 22))
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                )
                .frame(maxWidth: 640)

                Button {
                    onlyActive.toggle()
                } label: {
                    Label(onlyActive ? "仅看开启中" : "显示全部状态", systemImage: onlyActive ? "bolt.fill" : "line.3.horizontal.decrease.circle")
                        .font(.system(size: 21, weight: .semibold, design: .rounded))
                }
                .buttonStyle(TVPillButtonStyle(accentColor: TVTheme.warmAmber, isSelected: onlyActive))

                if !searchText.isEmpty {
                    Button("清除搜索") {
                        searchText = ""
                    }
                    .font(.system(size: 21, weight: .semibold, design: .rounded))
                    .buttonStyle(TVPillButtonStyle(accentColor: TVTheme.alertRed, isSelected: false))
                }

                Spacer()

                Text("共 \(filteredEntities.count) 项")
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .foregroundColor(TVTheme.textSecondary)
            }
            .focusSection()

            // Device Grid
            if filteredEntities.isEmpty {
                TVEmptyStateView(
                    symbol: selectedCategory.symbol,
                    title: "没有匹配的设备",
                    message: onlyActive
                        ? "当前分类下没有处于开启状态的设备，试试切换为“显示全部状态”。"
                        : "尝试切换上方分类或清空搜索关键词。"
                )
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: gridColumns, spacing: TVTheme.gridSpacing) {
                        ForEach(filteredEntities) { entity in
                            EntityCardView(entity: entity, showAreaSubtitle: true)
                        }
                    }
                    .padding(.vertical, 16)
                    .padding(.horizontal, 8)
                }
                .focusSection()
            }
        }
        .padding(.horizontal, TVTheme.horizontalPadding)
        .padding(.top, 20)
        .padding(.bottom, 30)
    }
}
