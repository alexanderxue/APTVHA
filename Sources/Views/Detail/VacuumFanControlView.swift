import SwiftUI

// MARK: - Fan Control View
struct FanControlView: View {
    @EnvironmentObject private var store: AppStore
    let entity: HAEntity

    private var speed: Int {
        entity.isActive ? (entity.fanPercentage ?? 50) : 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack(spacing: 24) {
                Button {
                    store.toggleFan(entity)
                } label: {
                    Label(entity.isActive ? "关闭风扇" : "开启风扇", systemImage: "fanblades.fill")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .padding(.horizontal, 40)
                        .padding(.vertical, 20)
                }
                .buttonStyle(TVCardButtonStyle(accentColor: TVTheme.ecoGreen, isActive: entity.isActive, cornerRadius: 22))
                Spacer()
            }

            TVAdjustControl(
                title: "风速百分比",
                valueText: "\(speed)%",
                progress: Double(speed) / 100.0,
                accentColor: TVTheme.ecoGreen,
                decrementSymbol: "wind",
                incrementSymbol: "wind",
                presets: [
                    ("25% 轻风", { store.setFanPercentage(entity, percent: 25) }),
                    ("50% 中风", { store.setFanPercentage(entity, percent: 50) }),
                    ("75% 强风", { store.setFanPercentage(entity, percent: 75) }),
                    ("100% 最大", { store.setFanPercentage(entity, percent: 100) })
                ],
                onDecrement: {
                    store.setFanPercentage(entity, percent: max(10, speed - 15))
                },
                onIncrement: {
                    store.setFanPercentage(entity, percent: min(100, speed + 15))
                }
            )
        }
    }
}

// MARK: - Vacuum Control View
struct VacuumControlView: View {
    @EnvironmentObject private var store: AppStore
    let entity: HAEntity

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            if let battery = entity.batteryLevel {
                HStack(spacing: 14) {
                    Image(systemName: "battery.100")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundColor(TVTheme.ecoGreen)
                    Text("当前电量：\(battery)%")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundColor(TVTheme.textPrimary)
                }
                .padding(24)
                .background(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                )
            }

            HStack(spacing: 24) {
                vacuumButton("开始清扫", symbol: "play.fill", accent: TVTheme.ecoGreen, active: entity.isActive) {
                    store.controlVacuum(entity, command: "start")
                }
                vacuumButton("暂停", symbol: "pause.fill", accent: TVTheme.warmAmber, active: false) {
                    store.controlVacuum(entity, command: "pause")
                }
                vacuumButton("返回基站", symbol: "house.fill", accent: TVTheme.haBlue, active: false) {
                    store.controlVacuum(entity, command: "return_to_base")
                }
                vacuumButton("定位寻找", symbol: "bell.and.waves.left.and.right.fill", accent: TVTheme.mediaPurple, active: false) {
                    store.controlVacuum(entity, command: "locate")
                }
                Spacer()
            }
        }
    }

    private func vacuumButton(_ title: String, symbol: String, accent: Color, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 30, weight: .bold))
                Text(title)
                    .font(.system(size: 22, weight: .bold, design: .rounded))
            }
            .frame(minWidth: 190, minHeight: 120)
            .padding(.horizontal, 16)
        }
        .buttonStyle(TVCardButtonStyle(accentColor: accent, isActive: active, cornerRadius: 24))
    }
}
