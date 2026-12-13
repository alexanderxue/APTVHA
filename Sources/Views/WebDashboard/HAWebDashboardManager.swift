//
//  HAWebDashboardManager.swift
//  HomeAssistantTV
//
//  Coordinates the embedded WKWebView with strictly mutually exclusive
//  D-Pad Navigation Mode (default) and Cursor Mode (toggled via long-press
//  Play/Pause), plus full-screen camera mute toggle, zoom, and native keyboard.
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

    /// Strictly mutually exclusive modes:
    /// - false (default): D-Pad navigation + touchpad vertical page scroll
    /// - true (long-press Play/Pause): Mouse-like Cursor Mode, D-Pad navigation stopped
    @Published var isCursorMode: Bool = false
    @Published var cursorPosition: CGPoint = CGPoint(x: 960, y: 540)
    @Published var isCursorClicking: Bool = false
    @Published var isCameraFullScreen: Bool = false
    @Published var zoomScale: Double = 1.0

    @Published var showQuickBar: Bool = false
    @Published var hudMessage: String?

    // Native tvOS keyboard bridge when user clicks a web <input>
    @Published var showTextInputSheet: Bool = false
    @Published var textInputDraft: String = ""
    @Published var textInputPlaceholder: String = ""

    private(set) var viewportSize: CGSize = CGSize(width: 1920, height: 1080)
    private var loadedBaseURL: String?
    private var progressTimer: Timer?
    private var hudDismissTask: Task<Void, Never>?
    private var lastCursorJSTime: TimeInterval = 0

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
            x: min(max(cursorPosition.x, 10), size.width - 10),
            y: min(max(cursorPosition.y, 10), size.height - 10)
        )
    }

    // MARK: - Mode Switching (Long-Press Play/Pause)

    func toggleCursorMode() {
        isCursorMode.toggle()
        if isCursorMode {
            // Center cursor gracefully if off-edge
            cursorPosition = CGPoint(
                x: min(max(cursorPosition.x, 60), max(120, viewportSize.width - 60)),
                y: min(max(cursorPosition.y, 60), max(120, viewportSize.height - 60))
            )
            ensureRuntimeAndEval("window.__HATV__.enterCursorMode()")
            showHUD("已进入光标模式 · 播放/确认键点击 · 长按确认键精细控制 · 再长按播放键退出", duration: 3.4)
        } else {
            ensureRuntimeAndEval("window.__HATV__.exitCursorMode()")
            showHUD("已退出光标模式，恢复方向键控制", duration: 2.0)
        }
    }

    // MARK: - D-Pad Mode Controls (Inactive in Cursor Mode)

    func handleDPad(_ direction: String) {
        guard webView != nil, !isCursorMode else { return }
        if isCameraFullScreen { return }
        ensureRuntimeAndEval("window.__HATV__.dpad('\(direction)')") { [weak self] result in
            guard let self, let dict = Self.parseJSON(result) else { return }
            let label = (dict["label"] as? String) ?? ""
            if !label.isEmpty {
                let action = (dict["action"] as? String) ?? ""
                let dur: Double = (action == "slider") ? 1.3 : 1.9
                self.showHUD(label, duration: dur)
            }
        }
    }

    // MARK: - Select & Hold Controls

    func performPrimarySelect() {
        guard webView != nil else { return }
        if isCameraFullScreen {
            toggleCameraMute()
            return
        }
        if isCursorMode {
            flashCursorClick()
            let x = Int(cursorPosition.x.rounded())
            let y = Int(cursorPosition.y.rounded())
            ensureRuntimeAndEval("window.__HATV__.cursorClick(\(x), \(y))") { [weak self] result in
                self?.handleClickResult(result)
            }
        } else {
            ensureRuntimeAndEval("window.__HATV__.clickFocused()") { [weak self] result in
                self?.handleClickResult(result)
            }
        }
    }

    func performHoldSelect() {
        guard webView != nil, !isCameraFullScreen else { return }
        if isCursorMode {
            flashCursorClick()
            let x = Int(cursorPosition.x.rounded())
            let y = Int(cursorPosition.y.rounded())
            ensureRuntimeAndEval("window.__HATV__.cursorHold(\(x), \(y))") { [weak self] _ in
                self?.showHUD("已调出精细控制窗口", duration: 1.6)
            }
        } else {
            ensureRuntimeAndEval("window.__HATV__.holdFocused()") { [weak self] _ in
                self?.showHUD("已调出精细控制窗口", duration: 1.6)
            }
        }
    }

    // MARK: - Touchpad Pan (D-Pad Mode = Vertical Scroll, Cursor Mode = Cursor Move)

    func handleTouchpadPan(translation: CGSize) {
        guard webView != nil, !isCameraFullScreen else { return }
        if isCursorMode {
            moveCursor(by: CGSize(width: translation.width * 1.35, height: translation.height * 1.35))
        } else {
            // In D-Pad Mode, touchpad strictly scrolls the dashboard vertically!
            let dy = -translation.height * 1.85
            if abs(dy) > 1.5 {
                ensureRuntimeAndEval("window.__HATV__.scrollBy(0, \(Int(dy.rounded())))")
            }
        }
    }

    func moveCursor(by delta: CGSize) {
        guard isCursorMode else { return }
        let nx = min(max(cursorPosition.x + delta.width, 8), max(100, viewportSize.width - 8))
        let ny = min(max(cursorPosition.y + delta.height, 8), max(100, viewportSize.height - 8))
        cursorPosition = CGPoint(x: nx, y: ny)

        let now = Date().timeIntervalSinceReferenceDate
        if now - lastCursorJSTime >= 0.032 {
            lastCursorJSTime = now
            ensureRuntimeAndEval("window.__HATV__.cursorMove(\(Int(nx)), \(Int(ny)))")
        }
    }

    // MARK: - Camera Mute & Menu / Back / Sidebar / Zoom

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
        ensureRuntimeAndEval("window.__HATV__.closeTopDialogOrBack()") { [weak self] result in
            guard let self else { return }
            let status = (result as? String) ?? "none"
            switch status {
            case "camera_closed":
                self.isCameraFullScreen = false
                self.showHUD("已退出全屏监控", duration: 1.4)
            case "dialog_closed":
                self.showHUD("已关闭弹窗", duration: 1.2)
            case "sidebar_closed":
                self.showHUD("已收起侧边栏", duration: 1.4)
            default:
                if self.isCursorMode {
                    self.toggleCursorMode()
                } else {
                    self.showQuickBar = true
                }
            }
        }
    }

    func toggleSidebar() {
        showQuickBar = false
        ensureRuntimeAndEval("window.__HATV__.toggleSidebar()")
        showHUD("已切换侧边栏", duration: 1.5)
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
            showHUD("全屏监控 · 按静音键或确认键切换声音 · Menu 退出", duration: 2.8)
            return
        }
        if (dict["isTextInput"] as? Bool) == true {
            textInputDraft = (dict["value"] as? String) ?? ""
            textInputPlaceholder = (dict["placeholder"] as? String) ?? "请输入文本"
            showTextInputSheet = true
        }
    }

    private func flashCursorClick() {
        isCursorClicking = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
            self?.isCursorClicking = false
        }
    }

    private func ensureRuntimeAndEval(_ call: String, completion: ((Any?) -> Void)? = nil) {
        guard let webView else { return }
        let wrapped = """
        (function() {
          if (!window.__HATV__ || window.__HATV__.version !== 3) {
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
                    self.ensureRuntimeAndEval("window.__HATV__.enforceLayout()")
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
