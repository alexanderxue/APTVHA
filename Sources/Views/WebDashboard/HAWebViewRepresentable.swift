//
//  HAWebViewRepresentable.swift
//  HomeAssistantTV
//
//  Zero-margin full-bleed GCEventViewController hosting the embedded WKWebView.
//  Implements strictly mutually exclusive D-Pad Mode vs Cursor Mode:
//    - Long-press Play/Pause (>= 0.55s): toggle Cursor Mode ON / OFF
//    - D-Pad Mode (default):
//        * Touchpad pan = smooth vertical page scrolling
//        * Up/Down/Left/Right = HA Shadow-DOM focus / tab / slider / 2D sidebar nav
//        * Short Select = click; Long Select (>= 0.55s) = HA hold_action (more-info)
//        * Short Play/Pause = Quick Control Bar (or toggle mute in full-screen camera)
//    - Cursor Mode:
//        * D-Pad arrows completely disabled
//        * Touchpad pan = 60fps virtual mouse pointer
//        * Short Play/Pause OR Short Select = mouse click at cursor
//        * Long Select (>= 0.55s) = fine-control popup at cursor
//        * Long Play/Pause (>= 0.55s) = exit Cursor Mode back to D-Pad Mode
//    - Mute key (HID keyboardMute): toggles full-screen camera audio mute/unmute
//

import SwiftUI
import UIKit
import GameController

struct HAWebViewRepresentable: UIViewControllerRepresentable {
    @ObservedObject var manager: HAWebDashboardManager

    func makeUIViewController(context: Context) -> HAWebViewController {
        HAWebViewController(manager: manager)
    }

    func updateUIViewController(_ uiViewController: HAWebViewController, context: Context) {
        uiViewController.syncWebViewAndInputState()
    }
}

final class HAWebViewController: GCEventViewController, UIGestureRecognizerDelegate {
    private let manager: HAWebDashboardManager
    private weak var attachedWebView: UIView?
    private var panGesture: UIPanGestureRecognizer?

    // Long-press timers for Select (fine-control popup) & Play/Pause (toggle Cursor Mode)
    private var selectHoldTimer: Timer?
    private var didTriggerSelectHold = false

    private var playPauseHoldTimer: Timer?
    private var didTriggerPlayPauseHold = false

    init(manager: HAWebDashboardManager) {
        self.manager = manager
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var isWebControlActive: Bool {
        if manager.showQuickBar || manager.showTextInputSheet {
            return false
        }
        if presentedViewController != nil || view.window?.rootViewController?.presentedViewController != nil {
            return false
        }
        return true
    }

    override var canBecomeFirstResponder: Bool {
        isWebControlActive
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.06, green: 0.08, blue: 0.13, alpha: 1.0)
        // Strip tvOS overscan safe-area margins so sidebar & top tabs sit 100% flush to screen edges!
        edgesForExtendedLayout = .all
        extendedLayoutIncludesOpaqueBars = true
        viewRespectsSystemMinimumLayoutMargins = false
        view.insetsLayoutMarginsFromSafeArea = false
        view.directionalLayoutMargins = .zero

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleTouchpadPan(_:)))
        pan.cancelsTouchesInView = false
        pan.delegate = self
        view.addGestureRecognizer(pan)
        panGesture = pan

        syncWebViewAndInputState()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        zeroOutSystemSafeAreaInsets()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        zeroOutSystemSafeAreaInsets()
        attachedWebView?.frame = view.bounds
        manager.updateViewportSize(view.bounds.size)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        zeroOutSystemSafeAreaInsets()
        syncWebViewAndInputState()
        manager.updateViewportSize(view.bounds.size)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        cancelTimers()
        if isFirstResponder {
            resignFirstResponder()
        }
    }

    /// Cancels tvOS's default (60pt top/bottom, 80pt left/right) overscan safe-area insets
    /// so WKWebView reports env(safe-area-inset-*) == 0px and renders edge-to-edge like desktop web.
    private func zeroOutSystemSafeAreaInsets() {
        guard let window = view.window else { return }
        let sys = window.safeAreaInsets
        let target = UIEdgeInsets(top: -sys.top, left: -sys.left, bottom: -sys.bottom, right: -sys.right)
        if additionalSafeAreaInsets != target {
            additionalSafeAreaInsets = target
        }
    }

    func syncWebViewAndInputState() {
        if let targetWebView = manager.webView, attachedWebView !== targetWebView {
            attachedWebView?.removeFromSuperview()
            attachedWebView = targetWebView
            targetWebView.insetsLayoutMarginsFromSafeArea = false
            targetWebView.frame = view.bounds
            targetWebView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(targetWebView)
        }

        let active = isWebControlActive
        controllerUserInteractionEnabled = !active
        panGesture?.isEnabled = active

        if active {
            if !isFirstResponder && canBecomeFirstResponder {
                becomeFirstResponder()
            }
        } else {
            cancelTimers()
            if isFirstResponder {
                resignFirstResponder()
            }
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGesture {
            return isWebControlActive
        }
        return true
    }

    // MARK: - Touchpad Pan (D-Pad Mode = Vertical Scroll, Cursor Mode = Cursor Move)

    @objc private func handleTouchpadPan(_ gesture: UIPanGestureRecognizer) {
        guard isWebControlActive else { return }
        let delta = gesture.translation(in: view)
        gesture.setTranslation(.zero, in: view)
        if abs(delta.x) > 0.2 || abs(delta.y) > 0.2 {
            manager.handleTouchpadPan(translation: CGSize(width: delta.x, height: delta.y))
        }
    }

    // MARK: - Siri Remote Button Presses

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard isWebControlActive else {
            super.pressesBegan(presses, with: event)
            return
        }

        var handled = false
        for press in presses {
            // Hardware/HID Mute button -> toggle camera audio mute/unmute
            if press.key?.keyCode == .keyboardMute {
                handled = true
                manager.toggleCameraMute()
                continue
            }

            switch press.type {
            case .leftArrow:
                handled = true
                if !manager.isCursorMode {
                    manager.handleDPad("left")
                }

            case .rightArrow:
                handled = true
                if !manager.isCursorMode {
                    manager.handleDPad("right")
                }

            case .upArrow:
                handled = true
                if !manager.isCursorMode {
                    manager.handleDPad("up")
                }

            case .downArrow:
                handled = true
                if !manager.isCursorMode {
                    manager.handleDPad("down")
                }

            case .select:
                handled = true
                didTriggerSelectHold = false
                selectHoldTimer?.invalidate()
                selectHoldTimer = Timer.scheduledTimer(withTimeInterval: 0.55, repeats: false) { [weak self] _ in
                    Task { @MainActor in
                        guard let self else { return }
                        self.didTriggerSelectHold = true
                        self.manager.performHoldSelect()
                    }
                }

            case .playPause:
                handled = true
                didTriggerPlayPauseHold = false
                playPauseHoldTimer?.invalidate()
                // Long-press Play/Pause (>= 0.55s) toggles Cursor Mode ON / OFF!
                playPauseHoldTimer = Timer.scheduledTimer(withTimeInterval: 0.55, repeats: false) { [weak self] _ in
                    Task { @MainActor in
                        guard let self else { return }
                        self.didTriggerPlayPauseHold = true
                        self.manager.toggleCursorMode()
                    }
                }

            case .menu:
                handled = true
                manager.handleMenuPress()

            default:
                break
            }
        }

        if !handled {
            super.pressesBegan(presses, with: event)
        }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard isWebControlActive else {
            super.pressesEnded(presses, with: event)
            return
        }

        var handled = false
        for press in presses {
            if press.key?.keyCode == .keyboardMute {
                handled = true
                continue
            }

            switch press.type {
            case .leftArrow, .rightArrow, .upArrow, .downArrow, .menu:
                handled = true

            case .select:
                handled = true
                selectHoldTimer?.invalidate()
                selectHoldTimer = nil
                if !didTriggerSelectHold {
                    manager.performPrimarySelect()
                }
                didTriggerSelectHold = false

            case .playPause:
                handled = true
                playPauseHoldTimer?.invalidate()
                playPauseHoldTimer = nil
                if !didTriggerPlayPauseHold {
                    if manager.isCameraFullScreen {
                        manager.toggleCameraMute()
                    } else if manager.isCursorMode {
                        // In Cursor Mode, short-press Play/Pause acts as confirm/left-click!
                        manager.performPrimarySelect()
                    } else {
                        // In D-Pad Mode, short-press Play/Pause opens the Quick Bar
                        manager.showQuickBar.toggle()
                    }
                }
                didTriggerPlayPauseHold = false

            default:
                break
            }
        }

        if !handled {
            super.pressesEnded(presses, with: event)
        }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        cancelTimers()
        super.pressesCancelled(presses, with: event)
    }

    private func cancelTimers() {
        selectHoldTimer?.invalidate()
        selectHoldTimer = nil
        didTriggerSelectHold = false
        playPauseHoldTimer?.invalidate()
        playPauseHoldTimer = nil
        didTriggerPlayPauseHold = false
    }
}
