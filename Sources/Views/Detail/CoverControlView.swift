import SwiftUI

struct CoverControlView: View {
    @EnvironmentObject private var store: AppStore
    let entity: HAEntity

    private var position: Int {
        entity.coverPosition ?? (entity.isActive ? 100 : 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack(spacing: 24) {
                coverButton("完全打开", symbol: "arrow.up.to.line", accent: TVTheme.haBlue) {
                    store.controlCover(entity, action: .open)
                }
                coverButton("暂停", symbol: "stop.fill", accent: TVTheme.warmAmber) {
                    store.controlCover(entity, action: .stop)
                }
                coverButton("完全关闭", symbol: "arrow.down.to.line", accent: TVTheme.mediaPurple) {
                    store.controlCover(entity, action: .close)
                }
                Spacer()
            }

            TVAdjustControl(
                title: "开合位置调节",
                valueText: "\(position)%",
                progress: Double(position) / 100.0,
                accentColor: TVTheme.haBlue,
                decrementSymbol: "chevron.down",
                incrementSymbol: "chevron.up",
                presets: [
                    ("0% 关", { store.setCoverPosition(entity, percent: 0) }),
                    ("25%", { store.setCoverPosition(entity, percent: 25) }),
                    ("50% 半开", { store.setCoverPosition(entity, percent: 50) }),
                    ("75%", { store.setCoverPosition(entity, percent: 75) }),
                    ("100% 开", { store.setCoverPosition(entity, percent: 100) })
                ],
                onDecrement: {
                    store.setCoverPosition(entity, percent: max(0, position - 10))
                },
                onIncrement: {
                    store.setCoverPosition(entity, percent: min(100, position + 10))
                }
            )
        }
    }

    private func coverButton(_ title: String, symbol: String, accent: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 26, weight: .bold))
                Text(title)
                    .font(.system(size: 25, weight: .bold, design: .rounded))
            }
            .padding(.horizontal, 34)
            .padding(.vertical, 20)
        }
        .buttonStyle(TVCardButtonStyle(accentColor: accent, isActive: true, cornerRadius: 22))
    }
}
