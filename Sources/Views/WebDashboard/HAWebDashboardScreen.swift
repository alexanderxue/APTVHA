//
//  HAWebDashboardScreen.swift
//  HomeAssistantTV
//
//  Home Assistant Web Dashboard container with:
//    - Standard tvOS framing (black edge rollback for 100% sidebar/tab visibility)
//    - Strictly mutually exclusive D-Pad Mode vs instant Desktop Mouse Cursor Mode
//    - Crisp macOS-style desktop arrow mouse pointer whose tip matches exact click (x, y)
//    - Floating Quick Control Bar & native tvOS keyboard bridge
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
            Color.black
                .ignoresSafeArea()

            if manager.isWebKitSupported {
                HAWebViewRepresentable(manager: manager)
                    .ignoresSafeArea()

                // Top thin loading progress bar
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

                // Instant Desktop Arrow Mouse Cursor (ONLY visible in Cursor Mode)
                if manager.isCursorMode {
                    DesktopMousePointer(isClicking: manager.isCursorClicking)
                        // Offset by half the cursor frame so the exact top-left arrow TIP sits at cursorPosition!
                        .position(
                            x: manager.cursorPosition.x + 14,
                            y: manager.cursorPosition.y + 18
                        )
                        .allowsHitTesting(false)

                    // Subtle corner indicator
                    VStack {
                        HStack {
                            Spacer()
                            HStack(spacing: 10) {
                                Image(systemName: "cursorarrow")
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundColor(TVTheme.haBlue)
                                Text("光标模式 · 播放键点击 · 长按播放键精细面板 · 退出键返回方向键")
                                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                                    .foregroundColor(.white.opacity(0.92))
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 10)
                            .background(Capsule().fill(Color.black.opacity(0.74)))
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
                            Image(systemName: manager.isCursorMode ? "cursorarrow" : "sparkles")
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
                .animation(.spring(response: 0.26, dampingFraction: 0.84), value: manager.hudMessage)
                .allowsHitTesting(false)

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
            manager.showHUD("按键模式：左右切标签 · 上下切控件 · 确认/长按精细 · 长按播放键开光标 · 退出键退应用", duration: 3.8)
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
                        Text("按键模式：方向键控焦点/长按左右调条（触控板禁用） · 长按播放键进鼠标光标模式（退出键返回）")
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

                HStack(spacing: 18) {
                    quickActionButton("开启鼠标光标模式", symbol: "cursorarrow", accent: TVTheme.haBlue) {
                        manager.showQuickBar = false
                        manager.enterCursorMode()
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

// MARK: - Crisp Desktop-Style Arrow Mouse Pointer (Tip at exact top-left of 28x36 frame)
private struct DesktopMousePointer: View {
    let isClicking: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            if isClicking {
                Circle()
                    .strokeBorder(TVTheme.haBlue, lineWidth: 3)
                    .frame(width: 28, height: 28)
                    .offset(x: -14, y: -14)
                    .opacity(0.85)
            }

            DesktopArrowShape()
                .fill(Color.black)
                .overlay(
                    DesktopArrowShape()
                        .stroke(Color.white, lineWidth: 2.5)
                )
                .frame(width: 28, height: 36)
                .shadow(color: .black.opacity(0.65), radius: 5, x: 1, y: 3)
                .scaleEffect(isClicking ? 0.90 : 1.0, anchor: .topLeading)
        }
        .frame(width: 28, height: 36, alignment: .topLeading)
        .animation(.easeOut(duration: 0.1), value: isClicking)
    }
}

private struct DesktopArrowShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width
        let h = rect.height
        // Exact arrow tip at (0, 0)
        p.move(to: CGPoint(x: 0, y: 0))
        p.addLine(to: CGPoint(x: 0, y: h * 0.80))
        p.addLine(to: CGPoint(x: w * 0.28, y: h * 0.62))
        p.addLine(to: CGPoint(x: w * 0.48, y: h * 0.96))
        p.addLine(to: CGPoint(x: w * 0.65, y: h * 0.88))
        p.addLine(to: CGPoint(x: w * 0.45, y: h * 0.55))
        p.addLine(to: CGPoint(x: w * 0.86, y: h * 0.52))
        p.closeSubpath()
        return p
    }
}
