import SwiftUI

struct MediaPlayerControlView: View {
    @EnvironmentObject private var store: AppStore
    let entity: HAEntity

    private var volumePercent: Int {
        Int(((entity.volumeLevel ?? 0.5) * 100.0).rounded())
    }

    private var isMuted: Bool {
        entity.attribute("is_volume_muted")?.boolValue ?? false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            // Now Playing Banner
            HStack(spacing: 24) {
                ZStack {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(TVTheme.mediaPurple.opacity(0.25))
                        .frame(width: 96, height: 96)
                    Image(systemName: entity.isActive ? "waveform" : "music.note")
                        .font(.system(size: 40, weight: .bold))
                        .foregroundColor(TVTheme.mediaPurple)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(entity.mediaTitle ?? "暂无正在播放的内容")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundColor(TVTheme.textPrimary)
                        .lineLimit(1)
                    if let artist = entity.mediaArtist, !artist.isEmpty {
                        Text(artist)
                            .font(.system(size: 24, weight: .medium))
                            .foregroundColor(TVTheme.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
            }
            .padding(28)
            .background(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(Color.white.opacity(0.06))
            )

            // Transport Controls
            HStack(spacing: 22) {
                mediaActionBtn("上一曲", symbol: "backward.end.fill", active: false) {
                    store.controlMediaPlayer(entity, action: .previous)
                }
                mediaActionBtn(
                    entity.isActive ? "暂停" : "播放",
                    symbol: entity.isActive ? "pause.fill" : "play.fill",
                    active: true
                ) {
                    store.controlMediaPlayer(entity, action: entity.isActive ? .pause : .play)
                }
                mediaActionBtn("下一曲", symbol: "forward.end.fill", active: false) {
                    store.controlMediaPlayer(entity, action: .next)
                }
                mediaActionBtn("停止", symbol: "stop.fill", active: false) {
                    store.controlMediaPlayer(entity, action: .stop)
                }
                mediaActionBtn(
                    isMuted ? "取消静音" : "静音",
                    symbol: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    active: isMuted
                ) {
                    store.toggleMediaMute(entity)
                }
                mediaActionBtn("电源", symbol: "power", active: entity.state.lowercased() != "off") {
                    store.toggleMediaPower(entity)
                }
                Spacer()
            }

            // Volume Control
            TVAdjustControl(
                title: "音量调节",
                valueText: "\(volumePercent)%",
                progress: Double(volumePercent) / 100.0,
                accentColor: TVTheme.mediaPurple,
                decrementSymbol: "speaker.wave.1.fill",
                incrementSymbol: "speaker.wave.3.fill",
                presets: [
                    ("15%", { store.setMediaVolume(entity, level: 0.15) }),
                    ("35%", { store.setMediaVolume(entity, level: 0.35) }),
                    ("60%", { store.setMediaVolume(entity, level: 0.60) }),
                    ("85%", { store.setMediaVolume(entity, level: 0.85) })
                ],
                onDecrement: {
                    let next = max(0.0, (entity.volumeLevel ?? 0.5) - 0.05)
                    store.setMediaVolume(entity, level: next)
                },
                onIncrement: {
                    let next = min(1.0, (entity.volumeLevel ?? 0.5) + 0.05)
                    store.setMediaVolume(entity, level: next)
                }
            )
        }
    }

    private func mediaActionBtn(_ title: String, symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 28, weight: .bold))
                Text(title)
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
            }
            .frame(minWidth: 132, minHeight: 96)
            .padding(.horizontal, 14)
        }
        .buttonStyle(TVCardButtonStyle(accentColor: TVTheme.mediaPurple, isActive: active, cornerRadius: 22))
    }
}
