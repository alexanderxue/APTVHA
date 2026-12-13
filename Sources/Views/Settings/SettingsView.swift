import SwiftUI

private enum TVLoginMethod: String, CaseIterable, Identifiable {
    case qrPairing = "手机扫码配对"
    case password = "账号密码登录"
    case manualToken = "手动令牌"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .qrPairing: return "qrcode.viewfinder"
        case .password: return "person.badge.key.fill"
        case .manualToken: return "key.fill"
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @StateObject private var pairingServer = PairingHTTPServer()

    var onEnterWebDashboard: (() -> Void)? = nil

    init(onEnterWebDashboard: (() -> Void)? = nil) {
        self.onEnterWebDashboard = onEnterWebDashboard
    }

    @State private var loginMethod: TVLoginMethod = .qrPairing

    // Shared server URL
    @State private var urlDraft: String = ""

    // Password login state
    @State private var usernameDraft: String = ""
    @State private var passwordDraft: String = ""
    @State private var mfaCodeDraft: String = ""
    @State private var pendingMFA: (flowId: String, clientId: String, baseURL: URL)?
    @State private var isLoggingIn = false
    @State private var loginErrorText: String?

    // Manual token state
    @State private var tokenDraft: String = ""
    @State private var isTesting = false

    @State private var showResetConfirm = false

    private let refreshOptions = [10, 30, 60, 120]

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 36) {
                // Header
                HStack(spacing: 20) {
                    TVSectionHeader(
                        title: "连接与系统设置",
                        subtitle: "推荐直接手机扫码配对，或用 Home Assistant 账号密码一键登录",
                        symbol: "gearshape.fill",
                        accent: TVTheme.haBlue
                    )
                    ConnectionStatusBadge(state: store.connectionState)
                }

                // Login Method Picker + Panel
                VStack(alignment: .leading, spacing: 28) {
                    HStack(spacing: 18) {
                        ForEach(TVLoginMethod.allCases) { method in
                            Button {
                                loginMethod = method
                                loginErrorText = nil
                                if method == .qrPairing {
                                    startPairingIfNeeded()
                                }
                            } label: {
                                Label(method.rawValue, systemImage: method.symbol)
                                    .font(.system(size: 22, weight: .bold, design: .rounded))
                            }
                            .buttonStyle(
                                TVPillButtonStyle(
                                    accentColor: TVTheme.haBlue,
                                    isSelected: loginMethod == method
                                )
                            )
                        }

                        Spacer()

                        if store.config.isConfigured, let onEnterWebDashboard {
                            Button {
                                onEnterWebDashboard()
                            } label: {
                                Label("进入 HA 原生网页仪表盘", systemImage: "macwindow")
                                    .font(.system(size: 22, weight: .bold, design: .rounded))
                            }
                            .buttonStyle(TVPillButtonStyle(accentColor: TVTheme.ecoGreen, isSelected: true))
                        }

                        if store.connectionState.isConnected {
                            Button {
                                store.disconnect()
                            } label: {
                                Label("断开连接", systemImage: "xmark.circle")
                                    .font(.system(size: 21, weight: .semibold, design: .rounded))
                            }
                            .buttonStyle(TVPillButtonStyle(accentColor: TVTheme.alertRed, isSelected: false))
                        }
                    }

                    switch loginMethod {
                    case .qrPairing:
                        qrPairingPanel
                    case .password:
                        passwordLoginPanel
                    case .manualToken:
                        manualTokenPanel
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
                                store.config.showSensorsInRooms ? "房间页显示全部实体：开启" : "房间页仅看常用控制：开启",
                                systemImage: store.config.showSensorsInRooms ? "square.grid.3x3" : "checkmark.circle.fill"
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
            wirePairingCallbacks()
            if loginMethod == .qrPairing {
                startPairingIfNeeded()
            }
        }
        .onDisappear {
            pairingServer.stop()
        }
        .alert("确认重置服务器配置？", isPresented: $showResetConfirm) {
            Button("取消", role: .cancel) {}
            Button("重置", role: .destructive) {
                store.resetConfig()
                urlDraft = store.config.baseURLString
                tokenDraft = ""
                usernameDraft = ""
                passwordDraft = ""
                pendingMFA = nil
            }
        } message: {
            Text("将清除本地保存的服务器地址、Token 与收藏列表。")
        }
    }

    // MARK: - Panel 1: iPhone QR Code Pairing (Recommended)
    private var qrPairingPanel: some View {
        HStack(alignment: .center, spacing: 46) {
            VStack(spacing: 16) {
                if let pairURL = pairingServer.pairingURL {
                    QRCodeView(content: pairURL, size: 300)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                            .frame(width: 300, height: 300)
                        VStack(spacing: 14) {
                            ProgressView().scaleEffect(1.4)
                            Text("正在启动局域网配对服务…")
                                .font(.system(size: 20))
                                .foregroundColor(TVTheme.textSecondary)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    Image(systemName: "iphone.radiowaves.left.and.right")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundColor(TVTheme.haBlue)
                    Text("用手机扫码，30 秒完成配置")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundColor(TVTheme.textPrimary)
                }

                VStack(alignment: .leading, spacing: 12) {
                    stepLine("1", "确保手机与 Apple TV 连在同一个局域网 Wi-Fi 下。")
                    stepLine("2", "用 iPhone 相机（或微信扫一扫）扫描左侧二维码打开配对网页。")
                    stepLine("3", "在手机网页中直接输入 HA 账号密码，或一键粘贴长期访问令牌并发送。")
                }

                if let pairURL = pairingServer.pairingURL {
                    HStack(spacing: 12) {
                        Text("也可在手机浏览器手动输入：")
                            .font(.system(size: 20))
                            .foregroundColor(TVTheme.textMuted)
                        Text(pairURL)
                            .font(.system(size: 23, weight: .bold, design: .monospaced))
                            .foregroundColor(TVTheme.haBlue)
                    }
                    .padding(.top, 4)
                }

                HStack(spacing: 18) {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(pairingServer.isRunning ? TVTheme.ecoGreen : TVTheme.warmAmber)
                            .frame(width: 11, height: 11)
                        Text(pairingServer.statusText)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(TVTheme.textSecondary)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(Color.white.opacity(0.07)))

                    Button {
                        pairingServer.stop()
                        pairingServer.start(currentServerURL: urlDraft)
                    } label: {
                        Label("刷新配对服务", systemImage: "arrow.clockwise")
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                    }
                    .buttonStyle(TVPillButtonStyle(accentColor: TVTheme.haBlue, isSelected: false))
                }
                .padding(.top, 6)
            }
            Spacer()
        }
    }

    // MARK: - Panel 2: Direct Username & Password Login on Apple TV
    private var passwordLoginPanel: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("直接使用 Home Assistant 账号密码登录（自动申请 10 年长期令牌，无需手动复制 Token）")
                .font(.system(size: 22, weight: .medium))
                .foregroundColor(TVTheme.textSecondary)

            VStack(alignment: .leading, spacing: 10) {
                Text("服务器地址")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundColor(TVTheme.textSecondary)
                TextField("例如：http://192.168.1.100:8123", text: $urlDraft)
                    .font(.system(size: 24, design: .monospaced))
                    .textContentType(.URL)
                    .autocorrectionDisabled(true)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 14)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.08)))
            }

            HStack(spacing: 26) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("用户名")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundColor(TVTheme.textSecondary)
                    TextField("Home Assistant 用户名", text: $usernameDraft)
                        .font(.system(size: 24))
                        .textContentType(.username)
                        .autocorrectionDisabled(true)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 14)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.08)))
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("密码")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundColor(TVTheme.textSecondary)
                    SecureField("Home Assistant 密码", text: $passwordDraft)
                        .font(.system(size: 24))
                        .textContentType(.password)
                        .autocorrectionDisabled(true)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 14)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.08)))
                }
            }

            if pendingMFA != nil {
                VStack(alignment: .leading, spacing: 10) {
                    Text("二步验证码（MFA）")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundColor(TVTheme.warmAmber)
                    TextField("请输入认证器 6 位数字验证码", text: $mfaCodeDraft)
                        .font(.system(size: 26, design: .monospaced))
                        .autocorrectionDisabled(true)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 14)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(TVTheme.warmAmber.opacity(0.14)))
                }
            }

            if let err = loginErrorText {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(TVTheme.alertRed)
                    Text(err)
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundColor(TVTheme.alertRed)
                }
            }

            HStack(spacing: 22) {
                Button {
                    Task { await performPasswordLogin() }
                } label: {
                    HStack(spacing: 12) {
                        if isLoggingIn {
                            ProgressView()
                        } else {
                            Image(systemName: "person.badge.key.fill")
                                .font(.system(size: 24, weight: .bold))
                        }
                        Text(isLoggingIn ? "正在登录…" : (pendingMFA != nil ? "提交二步验证码" : "登录并连接"))
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                    }
                    .padding(.horizontal, 36)
                    .padding(.vertical, 18)
                }
                .buttonStyle(TVCardButtonStyle(accentColor: TVTheme.haBlue, isActive: true, cornerRadius: 20))
                .disabled(isLoggingIn)

                if pendingMFA != nil {
                    Button("取消二步验证") {
                        pendingMFA = nil
                        mfaCodeDraft = ""
                    }
                    .font(.system(size: 21, weight: .semibold))
                    .buttonStyle(TVPillButtonStyle(accentColor: TVTheme.textMuted, isSelected: false))
                }

                Spacer()
            }
        }
    }

    // MARK: - Panel 3: Manual Token Fallback (uses plain TextField so iPhone paste works)
    private var manualTokenPanel: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("高级备选：如果您更习惯直接输入 Token，也可在此填写（建议优先使用“手机扫码配对”）。")
                .font(.system(size: 21))
                .foregroundColor(TVTheme.textSecondary)

            VStack(alignment: .leading, spacing: 10) {
                Text("服务器地址")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundColor(TVTheme.textSecondary)
                TextField("例如：http://192.168.1.100:8123", text: $urlDraft)
                    .font(.system(size: 24, design: .monospaced))
                    .textContentType(.URL)
                    .autocorrectionDisabled(true)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 14)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.08)))
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("长期访问令牌（Long-Lived Access Token）")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundColor(TVTheme.textSecondary)
                // Plain TextField (not SecureField) so tvOS remote keyboard allows pasting
                TextField("粘贴 eyJ... 长期访问令牌", text: $tokenDraft)
                    .font(.system(size: 22, design: .monospaced))
                    .autocorrectionDisabled(true)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 14)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.08)))
            }

            HStack(spacing: 22) {
                Button {
                    store.applyPairedCredentials(url: urlDraft, token: tokenDraft)
                } label: {
                    Label("保存并连接", systemImage: "bolt.horizontal.circle.fill")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .padding(.horizontal, 34)
                        .padding(.vertical, 18)
                }
                .buttonStyle(TVCardButtonStyle(accentColor: TVTheme.haBlue, isActive: true, cornerRadius: 20))

                Button {
                    store.config.baseURLString = urlDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    store.config.token = tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    store.saveConfig()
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

                Spacer()
            }
        }
    }

    // MARK: - Actions & Wiring
    private func wirePairingCallbacks() {
        pairingServer.onReceiveToken = { [weak store] url, token in
            guard let store else { return }
            urlDraft = url
            tokenDraft = token
            store.applyPairedCredentials(url: url, token: token)
        }

        pairingServer.onReceivePasswordLogin = { [weak store] url, username, password, mfaCode, flowId, clientId in
            guard let store else {
                return PairingAPIResponse(ok: false, message: nil, error: "应用状态不可用", mfaRequired: nil, flowId: nil, clientId: nil)
            }
            do {
                if let flowId, let clientId, let mfaCode, !mfaCode.isEmpty {
                    try await store.completeMFALogin(url: url, flowId: flowId, clientId: clientId, code: mfaCode)
                    urlDraft = store.config.baseURLString
                    tokenDraft = store.config.token
                    return PairingAPIResponse(ok: true, message: "二步验证通过，Apple TV 已自动连接！", error: nil, mfaRequired: nil, flowId: nil, clientId: nil)
                }
                let result = try await store.loginWithPassword(url: url, username: username, password: password)
                switch result {
                case .success(let token):
                    urlDraft = store.config.baseURLString
                    tokenDraft = token
                    return PairingAPIResponse(ok: true, message: "登录成功！已自动申请长期令牌并连接 Apple TV。", error: nil, mfaRequired: nil, flowId: nil, clientId: nil)
                case .mfaRequired(let fId, let cId, _):
                    return PairingAPIResponse(ok: false, message: nil, error: nil, mfaRequired: true, flowId: fId, clientId: cId)
                }
            } catch {
                let errMsg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                return PairingAPIResponse(ok: false, message: nil, error: errMsg, mfaRequired: nil, flowId: nil, clientId: nil)
            }
        }
    }

    private func startPairingIfNeeded() {
        if !pairingServer.isRunning {
            pairingServer.start(currentServerURL: urlDraft.isEmpty ? store.config.baseURLString : urlDraft)
        }
    }

    private func performPasswordLogin() async {
        loginErrorText = nil
        isLoggingIn = true
        defer { isLoggingIn = false }

        do {
            if let mfa = pendingMFA {
                try await store.completeMFALogin(
                    url: mfa.baseURL.absoluteString,
                    flowId: mfa.flowId,
                    clientId: mfa.clientId,
                    code: mfaCodeDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                )
                pendingMFA = nil
                mfaCodeDraft = ""
                passwordDraft = ""
                tokenDraft = store.config.token
            } else {
                let result = try await store.loginWithPassword(
                    url: urlDraft,
                    username: usernameDraft.trimmingCharacters(in: .whitespacesAndNewlines),
                    password: passwordDraft
                )
                switch result {
                case .success(let token):
                    passwordDraft = ""
                    tokenDraft = token
                case .mfaRequired(let flowId, let clientId, let baseURL):
                    pendingMFA = (flowId, clientId, baseURL)
                    store.toast("请输入二步验证码")
                }
            }
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            loginErrorText = msg
            store.toast(msg)
        }
    }

    private func stepLine(_ num: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(num)
                .font(.system(size: 19, weight: .bold, design: .rounded))
                .foregroundColor(TVTheme.canvasTop)
                .frame(width: 32, height: 32)
                .background(Circle().fill(TVTheme.haBlue))
            Text(text)
                .font(.system(size: 22, weight: .medium))
                .foregroundColor(TVTheme.textSecondary)
        }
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
