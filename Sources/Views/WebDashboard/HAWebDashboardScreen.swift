//
//  HAWebDashboardScreen.swift
//  HomeAssistantTV
//
//  Edge-to-edge full-screen Home Assistant Web Dashboard with:
//    - Zero tvOS safe-area overscan padding
//    - Strictly mutually exclusive D-Pad Mode (default) vs Cursor Mode (long-press Play/Pause)
//    - 60fps Apple TV virtual pointer overlay (shown ONLY in Cursor Mode)
//    - Subtle mode/action HUD + floating Quick Bar + native tvOS keyboard sheet
//

import SwiftUI

struct HAWebDashboardScreen: View {
    @EnvironmentObject private var store: AppStore
    @StateObject private var manager = HAWebDashboardManager()

    var onOpenSettings: () -> Void
    var onSwitchToNativeMode: () -> Void

    private let zoomSteps: [Double] = [0.85, 1.0, 1.15, 1.30]

    init(
        onOpenSettings: @escaping () -> Void,
        onSwitchToNativeMode: @escaping () -> Void
    ) {
        self.onOpenSettings = onOpenSettings
        self.onSwitchToNativeMode = onSwitchToNativeMode
    }

    var body: some View {
        ZStack {
            Color(red: 0.06, green: 0.08, blue: 0.13)
                .ignoresSafeArea()

            if manager.isWebKitSupported {
                HAWebViewRepresentable(manager: manager)
                    .ignoresSafeArea()

                // Thin top loading bar
                if manager.isLoading && manager.loadProgress < 0.99 {
                    VStack {
                        GeometryReader { geo in
                            Rectangle()
                                .fill(TVTheme.haBlue)
                                .frame(width: geo.size.width * max(0.08, manager.loadProgress), height: 4)
                                .animation(.easeOut(duration: 0.2), value: manager.loadProgress)
                        }
                        .frame(height: 4)
                        Spacer()
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                }

                // 60fps Virtual Pointer (ONLY visible in Cursor Mode!)
                if manager.isCursorMode {
                    VirtualCursorPointer(isClicking: manager.isCursorClicking)
                        .position(manager.cursorPosition)
                        .allowsHitTesting(false)

                    // Subtle corner pill indicating Cursor Mode is active
                    VStack {
                        HStack {
                            Spacer()
                            HStack(spacing: 10) {
                                Image(systemName: "cursorarrow.click.2")
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundColor(TVTheme.haBlue)
                                Text("光标模式 · 播放/确认键点击 · 长按播放键退出")
                                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                                    .foregroundColor(.white.opacity(0.92))
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 10)
                            .background(Capsule().fill(Color.black.opacity(0.72)))
                            .overlay(Capsule().strokeBorder(TVTheme.haBlue.opacity(0.5), lineWidth: 1.2))
                            .padding(.top, 16)
                            .padding(.trailing, 24)
                        }
                        Spacer()
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                }

                // Bottom auto-fading HUD Pill
                VStack {
                    Spacer()
                    if let hud = manager.hudMessage, !hud.isEmpty {
                        HStack(spacing: 12) {
                            Image(systemName: manager.isCursorMode ? "cursorarrow.click.2" : "sparkles")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundColor(TVTheme.haBlue)
                            Text(hud)
                                .font(.system(size: 22, weight: .semibold, design: .rounded))
                                .foregroundColor(.white)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 28)
                        .padding(.vertical, 14)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color(red: 0.06, green: 0.10, blue: 0.18).opacity(0.90))
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(TVTheme.haBlue.opacity(0.55), lineWidth: 1.5)
                        )
                        .shadow(color: .black.opacity(0.55), radius: 18, y: 8)
                        .padding(.bottom, 26)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .ignoresSafeArea()
                .animation(.spring(response: 0.28, dampingFraction: 0.82), value: manager.hudMessage)
                .allowsHitTesting(false)

                // Floating Quick Control Bar (Short-press Play/Pause in D-Pad Mode)
                if manager.showQuickBar {
                    quickBarOverlay
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            } else {
                TVEmptyStateView(
                    symbol: "exclamationmark.triangle.fill",
                    title: "当前 tvOS 系统不支持 WebKit 引擎",
                    message: "未能加载系统 WebKit.framework，你可以一键切换回纯原生 SwiftUI 模式控制全部家居设备。",
                    actionTitle: "切换到原生模式",
                    action: onSwitchToNativeMode
                )
            }
        }
        .animation(.spring(response: 0.26, dampingFraction: 0.84), value: manager.showQuickBar)
        .onAppear {
            manager.ensureWebView(config: store.config)
            manager.showHUD("方向键模式：左右切标签 · 上下切按钮 · 触控板滚屏 · 长按播放键切光标", duration: 3.8)
        }
        .onChange(of: store.config.baseURLString) { _, _ in
            manager.rebuildAndReload(config: store.config)
        }
        .onChange(of: store.config.token) { _, _ in
            manager.rebuildAndReload(config: store.config)
        }
        .sheet(isPresented: $manager.showTextInputSheet) {
            nativeTextInputSheet
        }
    }

    // MARK: - Floating Quick Control Bar
    private var quickBarOverlay: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.58)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 26) {
                HStack(spacing: 18) {
                    Image(systemName: "house.fill")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundColor(TVTheme.haBlue)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Home Assistant 快捷栏")
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                        Text("方向键模式：左右切标签(最左再按左→侧边栏) · 上下切按钮 · 触控板滚屏 · 长按播放键进/出光标模式")
                            .font(.system(size: 19, weight: .medium))
                            .foregroundColor(TVTheme.textSecondary)
                    }
                    Spacer()
                    Button("继续操控") {
                        manager.showQuickBar = false
                    }
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .buttonStyle(TVPillButtonStyle(accentColor: TVTheme.haBlue, isSelected: true))
                }

                // Row 1: Primary Quick Actions
                HStack(spacing: 18) {
                    quickActionButton(
                        manager.isCursorMode ? "退出光标模式" : "开启光标模式",
                        symbol: "cursorarrow.click.2",
                        accent: TVTheme.haBlue
                    ) {
                        manager.showQuickBar = false
                        manager.toggleCursorMode()
                    }
                    quickActionButton("展开/收起侧边栏", symbol: "sidebar.left", accent: TVTheme.coolCyan) {
                        manager.toggleSidebar()
                    }
                    quickActionButton("刷新仪表盘", symbol: "arrow.clockwise", accent: TVTheme.ecoGreen) {
                        manager.showQuickBar = false
                        manager.reloadPage()
                    }
                    quickActionButton("原生精简视图", symbol: "square.grid.2x2.fill", accent: TVTheme.mediaPurple) {
                        manager.showQuickBar = false
                        onSwitchToNativeMode()
                    }
                    quickActionButton("账号与扫码设置", symbol: "qrcode.viewfinder", accent: TVTheme.warmAmber) {
                        manager.showQuickBar = false
                        onOpenSettings()
                    }
                    Spacer()
                }
                .focusSection()

                // Row 2: Page Zoom
                VStack(alignment: .leading, spacing: 12) {
                    Text("页面缩放比例")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(TVTheme.textSecondary)
                    HStack(spacing: 16) {
                        ForEach(zoomSteps, id: \.self) { step in
                            Button("\(Int((step * 100).rounded()))%") {
                                store.config.webZoomScale = step
                                store.saveConfig()
                                manager.applyZoom(step)
                            }
                            .font(.system(size: 21, weight: .semibold, design: .rounded))
                            .buttonStyle(
                                TVPillButtonStyle(
                                    accentColor: TVTheme.coolCyan,
                                    isSelected: abs(manager.zoomScale - step) < 0.03
                                )
                            )
                        }
                        Spacer()
                    }
                }
                .focusSection()
            }
            .padding(.horizontal, 68)
            .padding(.vertical, 42)
            .background(
                RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .fill(Color(red: 0.07, green: 0.10, blue: 0.18).opacity(0.96))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .strokeBorder(TVTheme.haBlue.opacity(0.42), lineWidth: 2)
            )
            .shadow(color: .black.opacity(0.7), radius: 40, y: 18)
            .padding(.horizontal, 56)
            .padding(.top, 40)
        }
        .onExitCommand {
            manager.showQuickBar = false
        }
    }

    private func quickActionButton(_ title: String, symbol: String, accent: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 23, weight: .bold))
                    .foregroundColor(accent)
                Text(title)
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
        .buttonStyle(TVCardButtonStyle(accentColor: accent, isActive: false, cornerRadius: 20, scaleOnFocus: 1.06))
    }

    // MARK: - Native Keyboard Input Bridge Sheet
    private var nativeTextInputSheet: some View {
        ZStack {
            TVAmbientBackground()
            VStack(spacing: 28) {
                Text("输入文本到网页控件")
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .foregroundColor(.white)

                TextField(manager.textInputPlaceholder, text: $manager.textInputDraft)
                    .font(.system(size: 28))
                    .padding(.horizontal, 24)
                    .padding(.vertical, 16)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.10)))
                    .frame(maxWidth: 760)

                HStack(spacing: 24) {
                    Button("确认写入") {
                        manager.commitTextInput()
                    }
                    .font(.system(size: 24, weight: .bold))
                    .buttonStyle(TVPillButtonStyle(accentColor: TVTheme.haBlue, isSelected: true))

                    Button("取消") {
                        manager.showTextInputSheet = false
                    }
                    .font(.system(size: 24, weight: .semibold))
                    .buttonStyle(TVPillButtonStyle(accentColor: TVTheme.textMuted, isSelected: false))
                }
            }
            .padding(60)
        }
    }
}

// MARK: - Glowing Apple TV Virtual Pointer
private struct VirtualCursorPointer: View {
    let isClicking: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(TVTheme.haBlue.opacity(isClicking ? 0.45 : 0.24))
                .frame(width: isClicking ? 48 : 38, height: isClicking ? 48 : 38)

            Circle()
                .fill(Color.white.opacity(0.94))
                .frame(width: isClicking ? 18 : 22, height: isClicking ? 18 : 22)
                .overlay(
                    Circle()
                        .strokeBorder(TVTheme.haBlue, lineWidth: 3)
                )
                .shadow(color: Color.black.opacity(0.55), radius: 8, y: 3)
        }
        .animation(.spring(response: 0.16, dampingFraction: 0.7), value: isClicking)
    }
}
