import SwiftUI

struct LightControlView: View {
    @EnvironmentObject private var store: AppStore
    let entity: HAEntity

    private let colorPresets: [(name: String, r: Double, g: Double, b: Double)] = [
        ("暖白", 1.00, 0.85, 0.65),
        ("日光", 1.00, 0.98, 0.94),
        ("冷白", 0.78, 0.90, 1.00),
        ("琥珀", 1.00, 0.56, 0.14),
        ("珊瑚红", 1.00, 0.28, 0.32),
        ("樱花粉", 1.00, 0.48, 0.78),
        ("极光紫", 0.62, 0.36, 1.00),
        ("深海蓝", 0.18, 0.54, 1.00),
        ("薄荷青", 0.16, 0.88, 0.78),
        ("森林绿", 0.24, 0.84, 0.42)
    ]

    private var currentBrightness: Int {
        entity.isActive ? (entity.brightnessPercent ?? 100) : 0
    }

    private var minK: Int { entity.minColorTempKelvin ?? 2700 }
    private var maxK: Int { max(minK + 500, entity.maxColorTempKelvin ?? 6500) }
    private var currentK: Int { entity.colorTempKelvin ?? ((minK + maxK) / 2) }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            // Power Row
            HStack(spacing: 24) {
                Button {
                    store.toggleLight(entity)
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: entity.isActive ? "lightbulb.fill" : "lightbulb.slash")
                            .font(.system(size: 28, weight: .bold))
                        Text(entity.isActive ? "关闭灯光" : "开启灯光")
                            .font(.system(size: 26, weight: .bold, design: .rounded))
                    }
                    .padding(.horizontal, 40)
                    .padding(.vertical, 20)
                }
                .buttonStyle(
                    TVCardButtonStyle(
                        accentColor: entity.accentColor,
                        isActive: entity.isActive,
                        cornerRadius: 22
                    )
                )

                Spacer()
            }

            // Brightness Stepper Bar
            if entity.supportsBrightness {
                TVAdjustControl(
                    title: "亮度调节（聚焦进度条后可用遥控器左右键微调）",
                    valueText: "\(currentBrightness)%",
                    progress: Double(currentBrightness) / 100.0,
                    accentColor: TVTheme.warmAmber,
                    decrementSymbol: "sun.min.fill",
                    incrementSymbol: "sun.max.fill",
                    presets: [
                        ("10%", { store.setLightBrightness(entity, percent: 10) }),
                        ("30%", { store.setLightBrightness(entity, percent: 30) }),
                        ("60%", { store.setLightBrightness(entity, percent: 60) }),
                        ("100%", { store.setLightBrightness(entity, percent: 100) })
                    ],
                    onDecrement: {
                        let next = max(5, currentBrightness - 10)
                        store.setLightBrightness(entity, percent: next)
                    },
                    onIncrement: {
                        let next = min(100, currentBrightness + 10)
                        store.setLightBrightness(entity, percent: next)
                    }
                )
            }

            // Color Temperature Stepper Bar
            if entity.supportsColorTemp {
                let progress = Double(currentK - minK) / Double(max(1, maxK - minK))
                TVAdjustControl(
                    title: "色温调节",
                    valueText: "\(currentK) K",
                    progress: progress,
                    accentColor: TVTheme.coolCyan,
                    decrementSymbol: "flame.fill",
                    incrementSymbol: "snowflake",
                    presets: [
                        ("暖光 2700K", { store.setLightColorTemp(entity, kelvin: max(minK, 2700)) }),
                        ("中性 4000K", { store.setLightColorTemp(entity, kelvin: min(maxK, max(minK, 4000))) }),
                        ("白光 5500K", { store.setLightColorTemp(entity, kelvin: min(maxK, max(minK, 5500))) }),
                        ("冷白 6500K", { store.setLightColorTemp(entity, kelvin: min(maxK, 6500)) })
                    ],
                    onDecrement: {
                        let next = max(minK, currentK - 300)
                        store.setLightColorTemp(entity, kelvin: next)
                    },
                    onIncrement: {
                        let next = min(maxK, currentK + 300)
                        store.setLightColorTemp(entity, kelvin: next)
                    }
                )
            }

            // RGB Swatch Grid (tvOS has no ColorPicker)
            if entity.supportsRGB {
                VStack(alignment: .leading, spacing: 18) {
                    Text("氛围色彩预设")
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .foregroundColor(TVTheme.textSecondary)

                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 20),
                            GridItem(.flexible(), spacing: 20),
                            GridItem(.flexible(), spacing: 20),
                            GridItem(.flexible(), spacing: 20),
                            GridItem(.flexible(), spacing: 20)
                        ],
                        spacing: 20
                    ) {
                        ForEach(colorPresets, id: \.name) { swatch in
                            let swatchColor = Color(red: swatch.r, green: swatch.g, blue: swatch.b)
                            Button {
                                store.setLightRGB(entity, red: swatch.r, green: swatch.g, blue: swatch.b)
                            } label: {
                                HStack(spacing: 12) {
                                    Circle()
                                        .fill(swatchColor)
                                        .frame(width: 28, height: 28)
                                        .shadow(color: swatchColor.opacity(0.65), radius: 8)
                                    Text(swatch.name)
                                        .font(.system(size: 21, weight: .semibold, design: .rounded))
                                        .foregroundColor(.white)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 18)
                                .padding(.vertical, 16)
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(TVCardButtonStyle(accentColor: swatchColor, isActive: false, cornerRadius: 18, scaleOnFocus: 1.08))
                        }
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
}
