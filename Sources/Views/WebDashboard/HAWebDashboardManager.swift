//
//  HAWebDashboardManager.swift
//  HomeAssistantTV
//
//  Coordinates the embedded WKWebView, seamless D-Pad Focus + Touchpad Cursor
//  control modes, HUD feedback, zoom scale, and native tvOS keyboard bridge.
//

import SwiftUI
import UIKit
import Combine

enum HAWebInputMode: String, CaseIterable, Identifiable {
    case hybrid = "融合模式（方向键焦点 + 触控板光标）"
    case cursorOnly = "纯光标模式（方向键与触控板均控光标）"
    case scroll = "触控板滚屏模式"

    var id: String { rawValue }

    var shortTitle: String {
        switch self {
        case .hybrid: return "融合操控"
        case .cursorOnly: return "纯光标"
        case .scroll: return "触控滚屏"
        }
    }

    var symbol: String {
        switch self {
        case .hybrid: return "cursorarrow.and.square.on.square.dashed"
        case .cursorOnly: return "cursorarrow.motionlines"
        case .scroll: return "arrow.up.and.down.circle.fill"
        }
    }
}

@MainActor
final class HAWebDashboardManager: ObservableObject {
    @Published private(set) var webView: UIView?
    @Published private(set) var isWebKitSupported: Bool = true
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var loadProgress: Double = 0.0

    @Published var inputMode: HAWebInputMode = .hybrid
    @Published var cursorPosition: CGPoint = CGPoint(x: 960, y: 540)
    @Published var isCursorVisible: Bool = false
    @Published var isCursorClicking: Bool = false
    @Published var zoomScale: Double = 1.0

    @Published var showQuickBar: Bool = false
    @Published var hudMessage: String?

    // Native tvOS keyboard bridge when user taps a web <input>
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
        ensureWebView(config: config)
    }

    func reloadPage() {
        guard let webView else { return }
        HAWebKitBridge.reload(on: webView)
        showHUD("正在刷新 Home Assistant 仪表盘…")
    }

    func updateViewportSize(_ size: CGSize) {
        guard size.width > 100 && size.height > 100 else { return }
        viewportSize = size
        cursorPosition = CGPoint(
            x: min(max(cursorPosition.x, 12), size.width - 12),
            y: min(max(cursorPosition.y, 12), size.height - 12)
        )
    }

    // MARK: - Remote Actions (D-Pad Focus + Lovelace Tabs)

    func moveFocus(delta: Int) {
        guard webView != nil else { return }
        if inputMode == .cursorOnly {
            moveCursor(by: CGSize(width: 0, height: CGFloat(delta) * 58))
            return
        }
        isCursorVisible = false
        ensureRuntimeAndEval("window.__HATV__.moveFocus(\(delta))") { [weak self] result in
            guard let self, let dict = Self.parseJSON(result) else { return }
            let label = (dict["label"] as? String) ?? ""
            let idx = (dict["index"] as? Int) ?? 0
            let total = (dict["total"] as? Int) ?? 0
            if !label.isEmpty && total > 0 {
                let suffix = (dict["isSlider"] as? Bool) == true ? " · 左右键可调节" : ""
                self.showHUD("\(label) (\(idx)/\(total))\(suffix)", duration: 1.8)
            }
        }
    }

    func switchTab(delta: Int) {
        guard webView != nil else { return }
        if inputMode == .cursorOnly {
            moveCursor(by: CGSize(width: CGFloat(delta) * 58, height: 0))
            return
        }
        isCursorVisible = false
        ensureRuntimeAndEval("window.__HATV__.switchTab(\(delta))") { [weak self] result in
            guard let self, let dict = Self.parseJSON(result) else { return }
            let action = (dict["action"] as? String) ?? "tab"
            let label = (dict["label"] as? String) ?? ""
            if action == "slider" {
                self.showHUD("已调节：\(label)", duration: 1.4)
            } else if (dict["ok"] as? Bool) == true {
                let idx = (dict["index"] as? Int) ?? 0
                let total = (dict["total"] as? Int) ?? 0
                self.showHUD("标签页：\(label) (\(idx)/\(total))", duration: 2.0)
            } else if !label.isEmpty {
                self.showHUD(label, duration: 1.5)
            }
        }
    }

    func performPrimarySelect() {
        guard webView != nil else { return }
        if isCursorVisible || inputMode == .cursorOnly {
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
        guard webView != nil else { return }
        if isCursorVisible || inputMode == .cursorOnly {
            flashCursorClick()
            let x = Int(cursorPosition.x.rounded())
            let y = Int(cursorPosition.y.rounded())
            ensureRuntimeAndEval("window.__HATV__.cursorHold(\(x), \(y))") { [weak self] _ in
                self?.showHUD("长按操作：呼出精细控制", duration: 1.6)
            }
        } else {
            ensureRuntimeAndEval("window.__HATV__.holdFocused()") { [weak self] _ in
                self?.showHUD("长按操作：呼出精细控制", duration: 1.6)
            }
        }
    }

    // MARK: - Touchpad Virtual Cursor & Scroll

    func handleTouchpadPan(translation: CGSize) {
        if inputMode == .scroll {
            scrollPage(dx: -translation.width * 1.6, dy: -translation.height * 1.6)
            return
        }
        // In hybrid or cursorOnly mode, touching/swiping the Siri Remote touchpad
        // immediately wakes the smooth glowing virtual cursor!
        moveCursor(by: CGSize(width: translation.width * 1.35, height: translation.height * 1.35))
    }

    func moveCursor(by delta: CGSize) {
        if !isCursorVisible {
            isCursorVisible = true
        }
        let nx = min(max(cursorPosition.x + delta.width, 10), max(100, viewportSize.width - 10))
        let ny = min(max(cursorPosition.y + delta.height, 10), max(100, viewportSize.height - 10))
        cursorPosition = CGPoint(x: nx, y: ny)

        // Throttle JS hover + edge auto-scroll dispatch to ~30Hz for silky 60fps UI cursor
        let now = Date().timeIntervalSinceReferenceDate
        if now - lastCursorJSTime >= 0.032 {
            lastCursorJSTime = now
            ensureRuntimeAndEval("window.__HATV__.cursorMove(\(Int(nx)), \(Int(ny)))")
        }
    }

    func scrollPage(dx: CGFloat, dy: CGFloat) {
        ensureRuntimeAndEval("window.__HATV__.scrollBy(\(Int(dx)), \(Int(dy)))")
    }

    // MARK: - Menu / Sidebar / Zoom / Keyboard

    func handleMenuPress() {
        if showTextInputSheet {
            showTextInputSheet = false
            return
        }
        if showQuickBar {
            showQuickBar = false
            return
        }
        // First try closing any open Home Assistant dialog (e.g. more-info popup)
        ensureRuntimeAndEval("window.__HATV__.closeTopDialogOrBack()") { [weak self] result in
            guard let self else { return }
            if (result as? String) == "closed" {
                self.showHUD("已关闭弹窗", duration: 1.2)
            } else {
                self.showQuickBar = true
            }
        }
    }

    func toggleSidebar() {
        showQuickBar = false
        ensureRuntimeAndEval("window.__HATV__.toggleSidebar()")
        showHUD("已切换 Home Assistant 侧边栏", duration: 1.6)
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
        // Guard against navigation resets by lazily re-mounting __HATV__ if absent
        let wrapped = """
        (function() {
          if (!window.__HATV__ || window.__HATV__.version !== 2) {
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
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let webView = self.webView else { return }
                let loading = HAWebKitBridge.isLoading(on: webView)
                let progress = HAWebKitBridge.estimatedProgress(on: webView)
                self.isLoading = loading
                self.loadProgress = progress
                if !loading && progress >= 0.99 {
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
