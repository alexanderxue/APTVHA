import SwiftUI
import UIKit

struct CamerasView: View {
    @EnvironmentObject private var store: AppStore
    @State private var fullScreenCameraIndex: Int?
    @State private var autoRefreshEnabled = true

    private let gridColumns = [
        GridItem(.flexible(), spacing: 36),
        GridItem(.flexible(), spacing: 36)
    ]

    var body: some View {
        ZStack {
            VStack(alignment: .leading, spacing: 26) {
                HStack(spacing: 20) {
                    TVSectionHeader(
                        title: "家庭监控",
                        subtitle: "\(store.cameraEntities.count) 路摄像头 · 点按全屏观看",
                        symbol: "video.fill",
                        accent: TVTheme.haBlue
                    )

                    Button {
                        Task { await refreshAllCameras() }
                    } label: {
                        Label("立即刷新", systemImage: "arrow.clockwise")
                            .font(.system(size: 21, weight: .semibold, design: .rounded))
                    }
                    .buttonStyle(TVPillButtonStyle(accentColor: TVTheme.haBlue, isSelected: false))

                    Button {
                        autoRefreshEnabled.toggle()
                    } label: {
                        Label(autoRefreshEnabled ? "自动刷新：开" : "自动刷新：关", systemImage: autoRefreshEnabled ? "livephoto" : "pause.circle")
                            .font(.system(size: 21, weight: .semibold, design: .rounded))
                    }
                    .buttonStyle(TVPillButtonStyle(accentColor: TVTheme.ecoGreen, isSelected: autoRefreshEnabled))
                }
                .focusSection()

                if store.cameraEntities.isEmpty {
                    TVEmptyStateView(
                        symbol: "video.slash.fill",
                        title: "未发现摄像头实体",
                        message: "连接 Home Assistant 后，所有 `camera.*` 实体会自动出现在这里。"
                    )
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(columns: gridColumns, spacing: 36) {
                            ForEach(Array(store.cameraEntities.enumerated()), id: \.element.id) { index, camera in
                                CameraGridTile(entity: camera) {
                                    fullScreenCameraIndex = index
                                }
                            }
                        }
                        .padding(.vertical, 16)
                        .padding(.horizontal, 8)
                    }
                    .focusSection()
                }
            }
            .padding(.horizontal, TVTheme.horizontalPadding)
            .padding(.top, 24)
            .padding(.bottom, 40)
        }
        .task(id: autoRefreshEnabled) {
            await refreshAllCameras()
            while autoRefreshEnabled && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if Task.isCancelled { break }
                if fullScreenCameraIndex == nil {
                    await refreshAllCameras()
                }
            }
        }
        .fullScreenCover(isPresented: Binding(
            get: { fullScreenCameraIndex != nil },
            set: { if !$0 { fullScreenCameraIndex = nil } }
        )) {
            if let idx = fullScreenCameraIndex, !store.cameraEntities.isEmpty {
                CameraFullScreenViewer(
                    cameras: store.cameraEntities,
                    currentIndex: idx,
                    onClose: { fullScreenCameraIndex = nil }
                )
                .environmentObject(store)
            }
        }
    }

    private func refreshAllCameras() async {
        let cams = store.cameraEntities
        await withTaskGroup(of: Void.self) { group in
            for cam in cams {
                group.addTask {
                    await store.loadCameraImage(cam)
                }
            }
        }
    }
}

// MARK: - Camera Tile Card
private struct CameraGridTile: View {
    @EnvironmentObject private var store: AppStore
    let entity: HAEntity
    let onOpen: () -> Void

    private var imageData: Data? { store.cameraImages[entity.entityId] }
    private var state: CameraImageState { store.cameraImageState[entity.entityId] ?? .idle }

    var body: some View {
        Button(action: onOpen) {
            VStack(spacing: 0) {
                ZStack {
                    Color.black.opacity(0.55)
                    if let data = imageData, let uiImage = UIImage(data: data) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(maxWidth: .infinity, maxHeight: 380)
                            .clipped()
                    } else if case .failed(let err) = state {
                        VStack(spacing: 12) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 40))
                                .foregroundColor(TVTheme.warmAmber)
                            Text(err)
                                .font(.system(size: 20))
                                .foregroundColor(TVTheme.textSecondary)
                                .lineLimit(2)
                        }
                        .padding(20)
                    } else {
                        ProgressView()
                            .scaleEffect(1.4)
                    }

                    // LIVE indicator pill
                    VStack {
                        HStack {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(imageData != nil ? TVTheme.ecoGreen : TVTheme.warmAmber)
                                    .frame(width: 9, height: 9)
                                Text(entity.stateDisplayText)
                                    .font(.system(size: 18, weight: .bold, design: .rounded))
                                    .foregroundColor(.white)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.black.opacity(0.62)))
                            Spacer()
                        }
                        Spacer()
                    }
                    .padding(18)
                }
                .frame(height: 360)

                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entity.friendlyName)
                            .font(.system(size: 26, weight: .bold, design: .rounded))
                            .foregroundColor(TVTheme.textPrimary)
                            .lineLimit(1)
                        if let area = store.areaName(for: entity) {
                            Text(area)
                                .font(.system(size: 19))
                                .foregroundColor(TVTheme.textMuted)
                        }
                    }
                    Spacer()
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(TVTheme.haBlue)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
            }
        }
        .buttonStyle(TVCardButtonStyle(accentColor: TVTheme.haBlue, isActive: false, cornerRadius: TVTheme.cardRadius, scaleOnFocus: 1.035))
        .onPlayPauseCommand {
            Task { await store.loadCameraImage(entity) }
        }
    }
}

// MARK: - Full-Screen Camera Viewer (Siri Remote Left/Right switches camera, Menu closes)
private struct CameraFullScreenViewer: View {
    @EnvironmentObject private var store: AppStore
    let cameras: [HAEntity]
    @State var currentIndex: Int
    let onClose: () -> Void

    private var currentCamera: HAEntity {
        cameras[min(max(currentIndex, 0), cameras.count - 1)]
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let data = store.cameraImages[currentCamera.entityId],
               let uiImage = UIImage(data: data) {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 16) {
                    ProgressView()
                        .scaleEffect(1.8)
                    Text("正在拉取实时画面…")
                        .font(.system(size: 26, weight: .medium))
                        .foregroundColor(TVTheme.textSecondary)
                }
            }

            // Cinema HUD Overlay
            VStack {
                HStack {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(currentCamera.friendlyName)
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                        Text("第 \(currentIndex + 1) / \(cameras.count) 路 · 遥控器左右键切换 · 确认键刷新 · Menu 返回")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundColor(TVTheme.textSecondary)
                    }
                    Spacer()
                    Button("关闭", action: onClose)
                        .font(.system(size: 22, weight: .bold))
                        .buttonStyle(TVPillButtonStyle(accentColor: TVTheme.haBlue, isSelected: false))
                }
                .padding(.horizontal, 60)
                .padding(.top, 44)
                .padding(.bottom, 24)
                .background(
                    LinearGradient(
                        colors: [Color.black.opacity(0.78), Color.clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .ignoresSafeArea(edges: .top)
                )

                Spacer()

                HStack(spacing: 24) {
                    if cameras.count > 1 {
                        Button {
                            stepCamera(-1)
                        } label: {
                            Label("上一路", systemImage: "chevron.left")
                                .font(.system(size: 22, weight: .semibold))
                        }
                        .buttonStyle(TVPillButtonStyle(accentColor: TVTheme.haBlue, isSelected: false))
                    }

                    Button {
                        Task { await store.loadCameraImage(currentCamera) }
                    } label: {
                        Label("立即刷新画面", systemImage: "arrow.clockwise")
                            .font(.system(size: 22, weight: .semibold))
                    }
                    .buttonStyle(TVPillButtonStyle(accentColor: TVTheme.ecoGreen, isSelected: true))

                    if cameras.count > 1 {
                        Button {
                            stepCamera(1)
                        } label: {
                            Label("下一路", systemImage: "chevron.right")
                                .font(.system(size: 22, weight: .semibold))
                        }
                        .buttonStyle(TVPillButtonStyle(accentColor: TVTheme.haBlue, isSelected: false))
                    }
                }
                .padding(.bottom, 44)
            }
        }
        .onMoveCommand { direction in
            switch direction {
            case .left: stepCamera(-1)
            case .right: stepCamera(1)
            default: break
            }
        }
        .onExitCommand(perform: onClose)
        .task(id: currentCamera.entityId) {
            while !Task.isCancelled {
                await store.loadCameraImage(currentCamera)
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }

    private func stepCamera(_ delta: Int) {
        guard !cameras.isEmpty else { return }
        currentIndex = (currentIndex + delta + cameras.count) % cameras.count
    }
}
