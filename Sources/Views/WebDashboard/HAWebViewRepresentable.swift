//
//  HAWebViewRepresentable.swift
//  HomeAssistantTV
//
//  GCEventViewController hosting the embedded WKWebView:
//    - D-Pad Mode (default):
//        * Touchpad pan gesture COMPLETELY DISABLED (zero accidental scroll!)
//        * Up/Down/Left/Right = HA focus / tab / 2D sidebar nav
//        * When focused on a slider (curtain/light bar): holding Left/Right smoothly
//          previews target value and commits ONCE on button release!
//        * Select short = click; Select long (>=0.5s) = fine-control popup
//        * Play/Pause short = Quick Bar; Play/Pause long (>=0.5s) = enter Cursor Mode
//    - Cursor Mode (desktop mouse):
//        * Touchpad pan gesture ENABLED -> instant 60fps desktop mouse cursor
//        * Play/Pause short = left click; Play/Pause long (>=0.5s) = fine-control popup
//        * Menu (Exit) = exit Cursor Mode back to D-Pad Mode
//        * Select & D-Pad arrows = completely disabled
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

    private var selectHoldTimer: Timer?
    private var didTriggerSelectHold = false

    private var playPauseHoldTimer: Timer?
    private var didTriggerPlayPauseHold = false

    // Continuous hold-to-adjust slider timer (Left/Right when focused on slider)
    private var sliderHoldTimer: Timer?
    private var isDraggingSliderHold = false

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
        view.backgroundColor = .black
        edgesForExtendedLayout = .all
        extendedLayoutIncludesOpaqueBars = true

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleTouchpadPan(_:)))
        pan.cancelsTouchesInView = false
        pan.delegate = self
        view.addGestureRecognizer(pan)
        panGesture = pan

        syncWebViewAndInputState()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        attachedWebView?.frame = view.bounds
        manager.updateViewportSize(view.bounds.size)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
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

    func syncWebViewAndInputState() {
        if let targetWebView = manager.webView, attachedWebView !== targetWebView {
            attachedWebView?.removeFromSuperview()
            attachedWebView = targetWebView
            targetWebView.frame = view.bounds
            targetWebView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            // Prevent tvOS WKWebView's built-in focus/gesture engine from stealing D-Pad or touchpad events!
            targetWebView.isUserInteractionEnabled = false
            view.addSubview(targetWebView)
        }

        let active = isWebControlActive
        controllerUserInteractionEnabled = !active
        // STRICTLY disable touchpad pan in D-Pad Mode to prevent accidental scrolls!
        panGesture?.isEnabled = active && manager.isCursorMode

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
            return isWebControlActive && manager.isCursorMode
        }
        return true
    }

    // MARK: - Touchpad Pan (Cursor Mode ONLY)

    @objc private func handleTouchpadPan(_ gesture: UIPanGestureRecognizer) {
        guard isWebControlActive, manager.isCursorMode else { return }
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
            if press.key?.keyCode == .keyboardMute {
                handled = true
                manager.toggleCameraMute()
                continue
            }

            switch press.type {
            case .leftArrow:
                handled = true
                if !manager.isCursorMode {
                    if manager.isFocusedOnSlider {
                        beginSliderHold(delta: -1)
                    } else {
                        manager.handleDPad("left")
                    }
                }

            case .rightArrow:
                handled = true
                if !manager.isCursorMode {
                    if manager.isFocusedOnSlider {
                        beginSliderHold(delta: 1)
                    } else {
                        manager.handleDPad("right")
                    }
                }

            case .upArrow:
                handled = true
                if !manager.isCursorMode {
                    cancelSliderHold(commit: false)
                    manager.handleDPad("up")
                }

            case .downArrow:
                handled = true
                if !manager.isCursorMode {
                    cancelSliderHold(commit: false)
                    manager.handleDPad("down")
                }

            case .select:
                handled = true
                if !manager.isCursorMode {
                    didTriggerSelectHold = false
                    selectHoldTimer?.invalidate()
                    selectHoldTimer = Timer.scheduledTimer(withTimeInterval: 0.50, repeats: false) { [weak self] _ in
                        Task { @MainActor in
                            guard let self else { return }
                            self.didTriggerSelectHold = true
                            self.manager.performDPadHoldSelect()
                        }
                    }
                }

            case .playPause:
                handled = true
                didTriggerPlayPauseHold = false
                playPauseHoldTimer?.invalidate()
                playPauseHoldTimer = Timer.scheduledTimer(withTimeInterval: 0.50, repeats: false) { [weak self] _ in
                    Task { @MainActor in
                        guard let self else { return }
                        self.didTriggerPlayPauseHold = true
                        if self.manager.isCursorMode {
                            self.manager.performCursorHold()
                        } else {
                            self.manager.enterCursorMode()
                        }
                    }
                }

            case .menu:
                cancelSliderHold(commit: false)
                // Only intercept Menu to exit Cursor Mode, full-screen camera, or open fine-control dialog.
                // In normal D-Pad mode on main dashboard, let tvOS handle Menu natively (exit app)!
                if manager.isCursorMode || manager.isCameraFullScreen || manager.isDialogOpen {
                    handled = true
                    manager.handleMenuPress()
                }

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
            case .leftArrow, .rightArrow:
                handled = true
                if isDraggingSliderHold {
                    // Commit the final accumulated slider target ONCE on key release!
                    cancelSliderHold(commit: true)
                }

            case .upArrow, .downArrow:
                handled = true

            case .menu:
                if manager.isCursorMode || manager.isCameraFullScreen || manager.isDialogOpen {
                    handled = true
                }

            case .select:
                handled = true
                selectHoldTimer?.invalidate()
                selectHoldTimer = nil
                if !manager.isCursorMode && !didTriggerSelectHold {
                    manager.performDPadSelect()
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
                        manager.performCursorClick()
                    } else {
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

    // MARK: - Hold-to-Adjust Slider Timing

    private func beginSliderHold(delta: Int) {
        cancelSliderHold(commit: false)
        isDraggingSliderHold = true
        // Immediate 5% visual step on initial press
        manager.sliderPreviewStep(delta: delta, stepPct: 5)
        // Continuous ramp while held down (5% every 95ms -> ~0 to 100% in ~1.8s)
        sliderHoldTimer = Timer.scheduledTimer(withTimeInterval: 0.095, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isDraggingSliderHold else { return }
                self.manager.sliderPreviewStep(delta: delta, stepPct: 5)
            }
        }
    }

    private func cancelSliderHold(commit: Bool) {
        sliderHoldTimer?.invalidate()
        sliderHoldTimer = nil
        let wasDragging = isDraggingSliderHold
        isDraggingSliderHold = false
        if commit && wasDragging {
            manager.sliderCommitFinalValue()
        }
    }

    private func cancelTimers() {
        selectHoldTimer?.invalidate()
        selectHoldTimer = nil
        didTriggerSelectHold = false
        playPauseHoldTimer?.invalidate()
        playPauseHoldTimer = nil
        didTriggerPlayPauseHold = false
        cancelSliderHold(commit: false)
    }
}
