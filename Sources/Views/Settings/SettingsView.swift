import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore

    @State private var urlDraft: String = ""
    @State private var tokenDraft: String = ""
    @State private var isTesting = false
    @State private var showResetConfirm = false

    private let refreshOptions = [10, 30, 60, 120]

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 36) {
                HStack(spacing: 20) {
                    TVSectionHeader(
                        title: "服务器与系统设置",
                        subtitle: "支持使用 iPhone 弹出“Apple TV 键盘”直接粘贴长 Token",
                        symbol: "gearshape.fill",
                        accent: TVTheme.haBlue
                    )
                    ConnectionStatusBadge(state: store.connectionState)
                }

                // Server Credentials Card
                VStack(alignment: .leading, spacing: 26) {
                    Text("Home Assistant 连接配置")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundColor(TVTheme.textPrimary)

                    VStack(alignment: .leading, spacing: 10) {
                        Text("服务器地址（支持局域网 HTTP 或公网 HTTPS）")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundColor(TVTheme.textSecondary)
                        TextField("例如：http://192.168.1.100:8123", text: $urlDraft)
                            .font(.system(size: 24, design: .monospaced))
                            .textContentType(.URL)
                            .autocorrectionDisabled(true)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 14)
                            .background(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(Color.white.opacity(0.08))
                            )
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("长期访问令牌（Long-Lived Access Token）")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundColor(TVTheme.textSecondary)
                        SecureField("在 HA 网页端左下角个人资料 → 安全 → 创建令牌", text: $tokenDraft)
                            .font(.system(size: 24, design: .monospaced))
                            .autocorrectionDisabled(true)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 14)
                            .background(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(Color.white.opacity(0.08))
                            )
                    }

                    HStack(spacing: 22) {
                        Button {
                            applyDrafts()
                            store.connect()
                        } label: {
                            Label("保存并连接", systemImage: "bolt.horizontal.circle.fill")
                                .font(.system(size: 24, weight: .bold, design: .rounded))
                                .padding(.horizontal, 34)
                                .padding(.vertical, 18)
                        }
                        .buttonStyle(TVCardButtonStyle(accentColor: TVTheme.haBlue, isActive: true, cornerRadius: 20))

                        Button {
                            applyDrafts()
                            Task {
                                isTesting = true
                                _ = await store.testConnection()
                                isTesting = false
                            }
                        } label: {
                            HStack(spacing: 12) {
                                if isTesting {
                                    ProgressView()
                                } else {
                                    Image(systemName: "checkmark.shield.fill")
                                        .font(.system(size: 24, weight: .bold))
                                }
                                Text(isTesting ? "测试中…" : "测试连通性")
                                    .font(.system(size: 24, weight: .bold, design: .rounded))
                            }
                            .padding(.horizontal, 30)
                            .padding(.vertical, 18)
                        }
                        .buttonStyle(TVCardButtonStyle(accentColor: TVTheme.ecoGreen, isActive: false, cornerRadius: 20))

                        if store.connectionState.isConnected {
                            Button {
                                store.disconnect()
                            } label: {
                                Label("断开连接", systemImage: "xmark.circle")
                                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                            }
                            .buttonStyle(TVPillButtonStyle(accentColor: TVTheme.alertRed, isSelected: false))
                        }

                        Spacer()
                    }
                }
                .padding(34)
                .background(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .fill(Color.white.opacity(0.055))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 1.5)
                )
                .focusSection()

                // Display & Sync Preferences Card
                VStack(alignment: .leading, spacing: 26) {
                    Text("显示与同步偏好")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundColor(TVTheme.textPrimary)

                    HStack(spacing: 24) {
                        Button {
                            store.config.showSensorsInRooms.toggle()
                            store.saveConfig()
                        } label: {
                            Label(
                                store.config.showSensorsInRooms ? "房间页显示传感器：开启" : "房间页显示传感器：关闭",
                                systemImage: store.config.showSensorsInRooms ? "checkmark.circle.fill" : "circle"
                            )
                            .font(.system(size: 22, weight: .semibold, design: .rounded))
                        }
                        .buttonStyle(
                            TVPillButtonStyle(
                                accentColor: TVTheme.haBlue,
                                isSelected: store.config.showSensorsInRooms
                            )
                        )

                        Button {
                            Task {
                                await store.refreshStatesViaREST()
                                store.toast("已刷新全部实体状态")
                            }
                        } label: {
                            Label("手动全量刷新", systemImage: "arrow.clockwise")
                                .font(.system(size: 22, weight: .semibold, design: .rounded))
                        }
                        .buttonStyle(TVPillButtonStyle(accentColor: TVTheme.ecoGreen, isSelected: false))

                        Spacer()
                    }

                    VStack(alignment: .leading, spacing: 14) {
                        Text("断线兜底 REST 轮询间隔")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundColor(TVTheme.textSecondary)
                        HStack(spacing: 16) {
                            ForEach(refreshOptions, id: \.self) { sec in
                                Button("\(sec) 秒") {
                                    store.config.refreshIntervalSeconds = sec
                                    store.saveConfig()
                                    store.toast("已设置轮询间隔为 \(sec) 秒")
                                }
                                .font(.system(size: 21, weight: .semibold, design: .rounded))
                                .buttonStyle(
                                    TVPillButtonStyle(
                                        accentColor: TVTheme.haBlue,
                                        isSelected: store.config.refreshIntervalSeconds == sec
                                    )
                                )
                            }
                            Spacer()
                        }
                    }
                }
                .padding(34)
                .background(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .fill(Color.white.opacity(0.055))
                )
                .focusSection()

                // Remote Tips & Stats Card
                HStack(alignment: .top, spacing: 30) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Siri 遥控器操作指南")
                            .font(.system(size: 26, weight: .bold, design: .rounded))
                            .foregroundColor(TVTheme.textPrimary)
                        tipRow("方向键 / 触控板", "在卡片、房间与标签栏之间原生焦点切换")
                        tipRow("点按确认键", "快速开关灯具/插座、触发场景与脚本、暂停/播放媒体")
                        tipRow("播放/暂停键", "对准任意设备卡片按下，直达调光/调温/窗帘详控面板")
                        tipRow("长按确认键", "呼出快捷菜单，一键收藏或取消收藏到首页")
                        tipRow("全屏监控", "左右方向键无缝切换不同摄像头，Menu 键退出全屏")
                    }
                    .padding(30)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 26, style: .continuous)
                            .fill(Color.white.opacity(0.055))
                    )

                    VStack(alignment: .leading, spacing: 18) {
                        Text("当前同步概览")
                            .font(.system(size: 26, weight: .bold, design: .rounded))
                            .foregroundColor(TVTheme.textPrimary)
                        statLine("已加载实体", "\(store.entities.count) 个")
                        statLine("已识别房间", "\(store.areas.count) 个")
                        statLine("首页收藏", "\(store.favoriteEntities.count) 个")
                        statLine("监控摄像头", "\(store.cameraEntities.count) 路")

                        Spacer(minLength: 10)

                        Button {
                            showResetConfirm = true
                        } label: {
                            Label("重置全部本地配置", systemImage: "trash.fill")
                                .font(.system(size: 21, weight: .semibold, design: .rounded))
                        }
                        .buttonStyle(TVPillButtonStyle(accentColor: TVTheme.alertRed, isSelected: false))
                    }
                    .padding(30)
                    .frame(width: 440, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 26, style: .continuous)
                            .fill(Color.white.opacity(0.055))
                    )
                }
                .focusSection()
            }
            .padding(.horizontal, TVTheme.horizontalPadding)
            .padding(.top, 24)
            .padding(.bottom, 70)
        }
        .onAppear {
            urlDraft = store.config.baseURLString
            tokenDraft = store.config.token
        }
        .alert("确认重置服务器配置？", isPresented: $showResetConfirm) {
            Button("取消", role: .cancel) {}
            Button("重置", role: .destructive) {
                store.resetConfig()
                urlDraft = store.config.baseURLString
                tokenDraft = ""
            }
        } message: {
            Text("将清除本地保存的服务器地址、Token 与收藏列表。")
        }
    }

    private func applyDrafts() {
        store.config.baseURLString = urlDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        store.config.token = tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        store.saveConfig()
    }

    private func tipRow(_ key: String, _ desc: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(key)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundColor(TVTheme.haBlue)
                .frame(width: 190, alignment: .leading)
            Text(desc)
                .font(.system(size: 20))
                .foregroundColor(TVTheme.textSecondary)
        }
    }

    private func statLine(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 21))
                .foregroundColor(TVTheme.textSecondary)
            Spacer()
            Text(value)
                .font(.system(size: 23, weight: .bold, design: .rounded))
                .foregroundColor(TVTheme.textPrimary)
                .monospacedDigit()
        }
    }
}
