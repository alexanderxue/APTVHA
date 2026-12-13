//
//  HAWebViewRepresentable.swift
//  HomeAssistantTV
//
//  GCEventViewController wrapper for the embedded tvOS WKWebView.
//  Cleanly separates Siri Remote hardware D-Pad clicks (Left/Right = Lovelace
//  tabs, Up/Down = card buttons, Select = click/hold, PlayPause = Quick Bar,
//  Menu = close dialog / Quick Bar) from Siri Remote Touchpad swipes
//  (smooth virtual mouse cursor + edge scrolling).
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

    // Long-press detection for Siri Remote Select button (triggers HA hold_action / more-info)
    private var selectHoldTimer: Timer?
    private var didTriggerSelectHold = false

    // Continuous cursor movement timer when holding D-Pad in pure cursor mode
    private var cursorHoldTimer: Timer?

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
        // When web control is active, disable UIKit focus hijack so we receive raw
        // Siri Remote D-Pad & Touchpad events cleanly. When Quick Bar / Sheet is open,
        // hand focus straight back to SwiftUI!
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

    // MARK: - Touchpad Pan (Virtual Cursor / Scroll)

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
            switch press.type {
            case .leftArrow:
                handled = true
                if manager.inputMode == .cursorOnly {
                    startCursorMoveHold(dx: -24, dy: 0)
                } else {
                    manager.switchTab(delta: -1)
                }

            case .rightArrow:
                handled = true
                if manager.inputMode == .cursorOnly {
                    startCursorMoveHold(dx: 24, dy: 0)
                } else {
                    manager.switchTab(delta: 1)
                }

            case .upArrow:
                handled = true
                if manager.inputMode == .cursorOnly {
                    startCursorMoveHold(dx: 0, dy: -24)
                } else {
                    manager.moveFocus(delta: -1)
                }

            case .downArrow:
                handled = true
                if manager.inputMode == .cursorOnly {
                    startCursorMoveHold(dx: 0, dy: 24)
                } else {
                    manager.moveFocus(delta: 1)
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
                manager.showQuickBar.toggle()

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
            switch press.type {
            case .leftArrow, .rightArrow, .upArrow, .downArrow:
                handled = true
                cursorHoldTimer?.invalidate()
                cursorHoldTimer = nil

            case .select:
                handled = true
                selectHoldTimer?.invalidate()
                selectHoldTimer = nil
                if !didTriggerSelectHold {
                    manager.performPrimarySelect()
                }
                didTriggerSelectHold = false

            case .playPause, .menu:
                handled = true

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

    private func startCursorMoveHold(dx: CGFloat, dy: CGFloat) {
        manager.moveCursor(by: CGSize(width: dx, height: dy))
        cursorHoldTimer?.invalidate()
        cursorHoldTimer = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.manager.moveCursor(by: CGSize(width: dx * 0.7, height: dy * 0.7))
            }
        }
    }

    private func cancelTimers() {
        selectHoldTimer?.invalidate()
        selectHoldTimer = nil
        cursorHoldTimer?.invalidate()
        cursorHoldTimer = nil
        didTriggerSelectHold = false
    }
}
