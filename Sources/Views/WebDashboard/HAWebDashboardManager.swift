//
//  HAWebDashboardManager.swift
//  HomeAssistantTV
//
//  Coordinates the embedded WKWebView with strictly mutually exclusive:
//    - D-Pad Mode (default): D-Pad nav, Select click/hold, touchpad vertical scroll,
//      long-press Play/Pause to enter Cursor Mode.
//    - Desktop Mouse Cursor Mode: zero-lag 60fps desktop arrow cursor, touchpad moves
//      pointer anywhere, short Play/Pause = click, long Play/Pause = fine-control popup,
//      Menu = exit Cursor Mode, Select & D-Pad disabled.
//

import SwiftUI
import UIKit
import Combine

@MainActor
final class HAWebDashboardManager: ObservableObject {
    @Published private(set) var webView: UIView?
    @Published private(set) var isWebKitSupported: Bool = true
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var loadProgress: Double = 0.0

    @Published var isCursorMode: Bool = false
    @Published var cursorPosition: CGPoint = CGPoint(x: 960, y: 540)
    @Published var isCursorClicking: Bool = false
    @Published var isCameraFullScreen: Bool = false
    @Published var zoomScale: Double = 1.0

    @Published var showQuickBar: Bool = false
    @Published var hudMessage: String?

    @Published var showTextInputSheet: Bool = false
    @Published var textInputDraft: String = ""
    @Published var textInputPlaceholder: String = ""

    private(set) var viewportSize: CGSize = CGSize(width: 1920, height: 1080)
    private var loadedBaseURL: String?
    private var progressTimer: Timer?
    private var hudDismissTask: Task<Void, Never>?
    private var lastCursorJSTime: TimeInterval = 0
    private var lastScrollJSTime: TimeInterval = 0
    private var pendingScrollDY: CGFloat = 0

    // MARK: - Lifecycle & Loading

    func ensureWebView(config: ServerConfig) {
        zoomScale = config.webZoomScale
        let targetURLString = config.normalizedBaseURL
        guard !targetURLString.isEmpty, let url = config.baseURL else { return }

        if webView != nil, loadedBaseURL == targetURLString {
            return
        }

        let authScript = HAWebControllerJS.autoAuthScript(
            baseURL: targetURLString,
            token: config.token,
            webTokensJSON: KeychainHelper.loadWebTokensJSON()
        )
        let scripts = [authScript, HAWebControllerJS.runtimeScript]

        guard let created = HAWebKitBridge.shared.makeWebView(
            frame: CGRect(origin: .zero, size: viewportSize),
            userScripts: scripts
        ) else {
            isWebKitSupported = false
            return
        }

        isWebKitSupported = true
        webView = created
        loadedBaseURL = targetURLString
        HAWebKitBridge.loadURL(url, on: created)
        startProgressMonitor()
    }

    func rebuildAndReload(config: ServerConfig) {
        loadedBaseURL = nil
        webView = nil
        isCameraFullScreen = false
        ensureWebView(config: config)
    }

    func reloadPage() {
        guard let webView else { return }
        isCameraFullScreen = false
        HAWebKitBridge.reload(on: webView)
        showHUD("正在刷新 Home Assistant 仪表盘…")
    }

    func updateViewportSize(_ size: CGSize) {
        guard size.width > 100 && size.height > 100 else { return }
        viewportSize = size
        cursorPosition = CGPoint(
            x: min(max(cursorPosition.x, 4), size.width - 4),
            y: min(max(cursorPosition.y, 4), size.height - 4)
        )
    }

    // MARK: - Mode Switching

    func enterCursorMode() {
        guard !isCursorMode else { return }
        isCursorMode = true
        cursorPosition = CGPoint(
            x: min(max(cursorPosition.x, 80), max(160, viewportSize.width - 80)),
            y: min(max(cursorPosition.y, 80), max(160, viewportSize.height - 80))
        )
        ensureRuntimeAndEval("window.__HATV__.enterCursorMode()")
        showHUD("鼠标光标模式 · 播放键点击 · 长按播放键精细面板 · 退出键返回方向键", duration: 3.2)
    }

    func exitCursorMode() {
        guard isCursorMode else { return }
        isCursorMode = false
        ensureRuntimeAndEval("window.__HATV__.exitCursorMode()")
        showHUD("已退出光标模式，返回方向键控制", duration: 1.8)
    }

    // MARK: - D-Pad Mode Controls (Disabled in Cursor Mode)

    func handleDPad(_ direction: String) {
        guard webView != nil, !isCursorMode, !isCameraFullScreen else { return }
        ensureRuntimeAndEval("window.__HATV__.dpad('\(direction)')") { [weak self] result in
            guard let self, let dict = Self.parseJSON(result) else { return }
            let label = (dict["label"] as? String) ?? ""
            if !label.isEmpty {
                let action = (dict["action"] as? String) ?? ""
                self.showHUD(label, duration: action == "slider" ? 1.3 : 1.9)
            }
        }
    }

    // MARK: - D-Pad Select / Cursor PlayPause Click & Hold

    func performDPadSelect() {
        guard webView != nil, !isCursorMode else { return }
        if isCameraFullScreen {
            toggleCameraMute()
            return
        }
        ensureRuntimeAndEval("window.__HATV__.clickFocused()") { [weak self] result in
            self?.handleClickResult(result)
        }
    }

    func performDPadHoldSelect() {
        guard webView != nil, !isCursorMode, !isCameraFullScreen else { return }
        ensureRuntimeAndEval("window.__HATV__.holdFocused()") { [weak self] _ in
            self?.showHUD("已展开精细控制面板", duration: 1.5)
        }
    }

    func performCursorClick() {
        guard webView != nil, isCursorMode else { return }
        if isCameraFullScreen {
            toggleCameraMute()
            return
        }
        flashCursorClick()
        let x = Int(cursorPosition.x.rounded())
        let y = Int(cursorPosition.y.rounded())
        ensureRuntimeAndEval("window.__HATV__.cursorClick(\(x), \(y))") { [weak self] result in
            self?.handleClickResult(result)
        }
    }

    func performCursorHold() {
        guard webView != nil, isCursorMode, !isCameraFullScreen else { return }
        flashCursorClick()
        let x = Int(cursorPosition.x.rounded())
        let y = Int(cursorPosition.y.rounded())
        ensureRuntimeAndEval("window.__HATV__.cursorHold(\(x), \(y))") { [weak self] _ in
            self?.showHUD("已展开精细控制面板", duration: 1.5)
        }
    }

    // MARK: - Touchpad Pan (D-Pad = Smooth Vertical Scroll, Cursor = Instant Desktop Mouse!)

    func handleTouchpadPan(translation: CGSize) {
        guard webView != nil, !isCameraFullScreen else { return }

        if isCursorMode {
            // Instant 60fps desktop mouse movement (zero IPC lag!)
            let nx = min(max(cursorPosition.x + translation.width * 1.45, 2), max(100, viewportSize.width - 2))
            let ny = min(max(cursorPosition.y + translation.height * 1.45, 2), max(100, viewportSize.height - 2))
            cursorPosition = CGPoint(x: nx, y: ny)

            let now = Date().timeIntervalSinceReferenceDate
            if now - lastCursorJSTime >= 0.035 {
                lastCursorJSTime = now
                // Ultra-lightweight 30-byte call (does NOT re-send runtime script!)
                evalFast("window.__HATV__&&window.__HATV__.cm(\(Int(nx)),\(Int(ny)))")
            }
        } else {
            // D-Pad Mode: touchpad smoothly scrolls the active HA scroll container vertically
            pendingScrollDY += -translation.height * 2.4
            let now = Date().timeIntervalSinceReferenceDate
            if now - lastScrollJSTime >= 0.025 && abs(pendingScrollDY) >= 2.0 {
                let dy = Int(pendingScrollDY.rounded())
                pendingScrollDY = 0
                lastScrollJSTime = now
                evalFast("window.__HATV__&&window.__HATV__.scrollBy(0,\(dy))")
            }
        }
    }

    // MARK: - Camera Mute / Menu / Sidebar / Zoom

    func toggleCameraMute() {
        guard webView != nil else { return }
        ensureRuntimeAndEval("window.__HATV__.toggleCameraMute()") { [weak self] result in
            guard let self, let dict = Self.parseJSON(result) else { return }
            let msg = (dict["message"] as? String) ?? "已切换静音状态"
            self.showHUD(msg, duration: 2.0)
        }
    }

    func handleMenuPress() {
        if showTextInputSheet {
            showTextInputSheet = false
            return
        }
        if showQuickBar {
            showQuickBar = false
            return
        }

        // In Cursor Mode: exit full-screen camera / open dialog first, otherwise immediately exit Cursor Mode!
        if isCursorMode {
            if isCameraFullScreen {
                ensureRuntimeAndEval("window.__HATV__.closeTopDialogOrBack()") { [weak self] _ in
                    self?.isCameraFullScreen = false
                    self?.showHUD("已退出全屏监控", duration: 1.4)
                }
                return
            }
            exitCursorMode()
            return
        }

        // In D-Pad Mode: close camera/dialog/sidebar first, else open Quick Bar
        ensureRuntimeAndEval("window.__HATV__.closeTopDialogOrBack()") { [weak self] result in
            guard let self else { return }
            switch (result as? String) ?? "none" {
            case "camera_closed":
                self.isCameraFullScreen = false
                self.showHUD("已退出全屏监控", duration: 1.4)
            case "dialog_closed":
                self.showHUD("已关闭弹窗", duration: 1.2)
            case "sidebar_closed":
                self.showHUD("已收起侧边栏", duration: 1.4)
            default:
                self.showQuickBar = true
            }
        }
    }

    func toggleSidebar() {
        showQuickBar = false
        ensureRuntimeAndEval("window.__HATV__.toggleSidebar()") { [weak self] result in
            let state = (result as? String) == "opened" ? "已展开侧边栏" : "已收起侧边栏"
            self?.showHUD(state, duration: 1.5)
        }
    }

    func applyZoom(_ scale: Double) {
        zoomScale = scale
        let clamped = min(max(scale, 0.75), 1.5)
        ensureRuntimeAndEval("window.__HATV__.setZoom(\(clamped))")
        showHUD("缩放比例：\(Int((clamped * 100).rounded()))%", duration: 1.5)
    }

    func commitTextInput() {
        let lit = HAWebControllerJS.jsStringLiteral(textInputDraft)
        ensureRuntimeAndEval("window.__HATV__.setTextInputValue(\(lit))")
        showTextInputSheet = false
    }

    // MARK: - Internals

    private func handleClickResult(_ result: Any?) {
        guard let dict = Self.parseJSON(result) else { return }
        if (dict["isCameraFullScreen"] as? Bool) == true {
            isCameraFullScreen = true
            showHUD("全屏监控 · 按静音键或播放键切换声音 · 退出键关闭", duration: 2.6)
            return
        }
        if (dict["isTextInput"] as? Bool) == true {
            textInputDraft = (dict["value"] as? String) ?? ""
            textInputPlaceholder = (dict["placeholder"] as? String) ?? "请输入文本"
            showTextInputSheet = true
            return
        }
        if let label = dict["label"] as? String, !label.isEmpty, label.contains("侧边栏") || label.contains("%") {
            showHUD(label, duration: 1.4)
        }
    }

    private func flashCursorClick() {
        isCursorClicking = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) { [weak self] in
            self?.isCursorClicking = false
        }
    }

    /// Ultra-fast JS call for 30–60Hz cursor moves & touchpad scrolling (zero script re-injection overhead).
    private func evalFast(_ script: String) {
        guard let webView else { return }
        HAWebKitBridge.evaluateJavaScript(script, on: webView, completion: nil)
    }

    /// Ensures __HATV__ v4 is mounted (lazy recovery after navigation) then invokes the call.
    private func ensureRuntimeAndEval(_ call: String, completion: ((Any?) -> Void)? = nil) {
        guard let webView else { return }
        let wrapped = """
        (function() {
          if (!window.__HATV__ || window.__HATV__.version !== 4) {
            \(HAWebControllerJS.runtimeScript)
          }
          return \(call);
        })();
        """
        HAWebKitBridge.evaluateJavaScript(wrapped, on: webView) { result, _ in
            completion?(result)
        }
    }

    private func startProgressMonitor() {
        progressTimer?.invalidate()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let webView = self.webView else { return }
                let loading = HAWebKitBridge.isLoading(on: webView)
                let progress = HAWebKitBridge.estimatedProgress(on: webView)
                let finishedNow = self.isLoading && !loading
                self.isLoading = loading
                self.loadProgress = progress
                if finishedNow || (!loading && progress >= 0.99) {
                    // Mount v4 runtime once after page load so fast cursor/scroll calls work immediately!
                    self.ensureRuntimeAndEval("window.__HATV__.version")
                    if abs(self.zoomScale - 1.0) > 0.01 {
                        self.ensureRuntimeAndEval("window.__HATV__.setZoom(\(self.zoomScale))")
                    }
                }
            }
        }
    }

    func showHUD(_ message: String, duration: Double = 2.0) {
        hudMessage = message
        hudDismissTask?.cancel()
        hudDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run { self?.hudMessage = nil }
        }
    }

    private static func parseJSON(_ value: Any?) -> [String: Any]? {
        guard let str = value as? String,
              let data = str.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return obj
    }
}
