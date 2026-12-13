import SwiftUI

struct ClimateControlView: View {
    @EnvironmentObject private var store: AppStore
    let entity: HAEntity

    private var minT: Double { entity.minTemp ?? 16.0 }
    private var maxT: Double { max(minT + 1.0, entity.maxTemp ?? 30.0) }
    private var targetT: Double { entity.targetTemperature ?? 24.0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            // Big Thermostat Hero Display
            HStack(spacing: 36) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("目标温度")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundColor(TVTheme.textSecondary)
                    Text(String(format: "%.1f°C", targetT))
                        .font(.system(size: 74, weight: .bold, design: .rounded))
                        .foregroundColor(entity.accentColor)
                        .monospacedDigit()
                }

                if let current = entity.currentTemperature {
                    Divider()
                        .frame(height: 90)
                        .background(Color.white.opacity(0.18))
                    VStack(alignment: .leading, spacing: 8) {
                        Text("当前室温")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundColor(TVTheme.textSecondary)
                        Text(String(format: "%.1f°C", current))
                            .font(.system(size: 56, weight: .semibold, design: .rounded))
                            .foregroundColor(TVTheme.textPrimary)
                            .monospacedDigit()
                    }
                }

                Spacer()
            }
            .padding(32)
            .background(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(Color.white.opacity(0.06))
            )

            // Temperature Stepper Control
            TVAdjustControl(
                title: "温度调节（步进 0.5°C）",
                valueText: String(format: "%.1f°C", targetT),
                progress: (targetT - minT) / (maxT - minT),
                accentColor: entity.accentColor,
                decrementSymbol: "minus",
                incrementSymbol: "plus",
                presets: [
                    ("20°C", { store.setClimateTemperature(entity, temperature: clampTemp(20)) }),
                    ("22°C", { store.setClimateTemperature(entity, temperature: clampTemp(22)) }),
                    ("24°C", { store.setClimateTemperature(entity, temperature: clampTemp(24)) }),
                    ("26°C", { store.setClimateTemperature(entity, temperature: clampTemp(26)) })
                ],
                onDecrement: {
                    store.setClimateTemperature(entity, temperature: clampTemp(targetT - 0.5))
                },
                onIncrement: {
                    store.setClimateTemperature(entity, temperature: clampTemp(targetT + 0.5))
                }
            )

            // HVAC Mode Selector
            if !entity.hvacModes.isEmpty {
                VStack(alignment: .leading, spacing: 18) {
                    Text("运行模式")
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .foregroundColor(TVTheme.textSecondary)
                    HStack(spacing: 18) {
                        ForEach(entity.hvacModes, id: \.self) { mode in
                            let selected = entity.state.lowercased() == mode.lowercased()
                            Button {
                                store.setClimateHVACMode(entity, mode: mode)
                            } label: {
                                Label(localizedHVAC(mode), systemImage: hvacSymbol(mode))
                                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                            }
                            .buttonStyle(TVPillButtonStyle(accentColor: hvacColor(mode), isSelected: selected))
                        }
                        Spacer()
                    }
                }
                .padding(28)
                .background(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .fill(Color.white.opacity(0.055))
                )
            }

            // Fan Mode Selector
            if !entity.fanModes.isEmpty {
                VStack(alignment: .leading, spacing: 18) {
                    Text("风速模式")
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .foregroundColor(TVTheme.textSecondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 16) {
                            ForEach(entity.fanModes, id: \.self) { fan in
                                let selected = entity.currentFanMode?.lowercased() == fan.lowercased()
                                Button(fan) {
                                    store.setClimateFanMode(entity, mode: fan)
                                }
                                .font(.system(size: 21, weight: .semibold, design: .rounded))
                                .buttonStyle(TVPillButtonStyle(accentColor: TVTheme.haBlue, isSelected: selected))
                            }
                        }
                        .padding(.vertical, 8)
                    }
                }
                .padding(28)
                .background(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .fill(Color.white.opacity(0.055))
                )
            }
        }
    }

    private func clampTemp(_ t: Double) -> Double {
        min(max(t, minT), maxT)
    }

    private func localizedHVAC(_ mode: String) -> String {
        switch mode.lowercased() {
        case "off": return "关闭"
        case "cool": return "制冷"
        case "heat": return "制热"
        case "auto", "heat_cool": return "自动"
        case "dry": return "除湿"
        case "fan_only": return "送风"
        default: return mode
        }
    }

    private func hvacSymbol(_ mode: String) -> String {
        switch mode.lowercased() {
        case "off": return "power"
        case "cool": return "snowflake"
        case "heat": return "flame.fill"
        case "auto", "heat_cool": return "a.circle.fill"
        case "dry": return "drop.fill"
        case "fan_only": return "wind"
        default: return "thermometer.medium"
        }
    }

    private func hvacColor(_ mode: String) -> Color {
        switch mode.lowercased() {
        case "cool": return TVTheme.coolCyan
        case "heat": return TVTheme.heatOrange
        case "dry": return TVTheme.warmAmber
        case "auto", "heat_cool": return TVTheme.ecoGreen
        case "off": return TVTheme.alertRed
        default: return TVTheme.haBlue
        }
    }
}
