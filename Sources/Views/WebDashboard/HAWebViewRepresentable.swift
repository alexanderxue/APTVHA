//
//  HAWebViewRepresentable.swift
//  HomeAssistantTV
//
//  GCEventViewController hosting the embedded WKWebView with standard tvOS
//  framing (black margin rollback for full sidebar/tab compatibility) and
//  exact button mapping:
//    - D-Pad Mode (default):
//        * Up/Down/Left/Right = Lovelace focus / tab / slider / 2D sidebar nav
//        * Touchpad pan = smooth vertical scrolling
//        * Select short = click; Select long (>=0.5s) = fine-control popup
//        * Play/Pause short = Quick Bar; Play/Pause long (>=0.5s) = enter Cursor Mode
//    - Cursor Mode (desktop mouse):
//        * Touchpad pan = instant 60fps desktop arrow cursor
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

    // MARK: - Touchpad Pan (D-Pad Mode = Vertical Scroll, Cursor Mode = Desktop Mouse Move)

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
                // In Cursor Mode, Select is intentionally disabled per user spec!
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
                            // Cursor Mode: Long-press Play/Pause -> open fine-control more-info dialog!
                            self.manager.performCursorHold()
                        } else {
                            // D-Pad Mode: Long-press Play/Pause -> enter Cursor Mode!
                            self.manager.enterCursorMode()
                        }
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
                        // Cursor Mode: Short-press Play/Pause -> exact mouse click at cursor tip!
                        manager.performCursorClick()
                    } else {
                        // D-Pad Mode: Short-press Play/Pause -> Quick Bar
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
