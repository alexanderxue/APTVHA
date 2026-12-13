//
//  HAWebKitBridge.swift
//  HomeAssistantTV
//
//  Dynamically loads tvOS's system WebKit.framework (WKWebView) via Objective-C
//  runtime reflection for sideloaded Apple TV builds. Zero private TBD linker
//  dependencies so standard Xcode tvOS SDK builds cleanly in CI.
//

import UIKit
import Foundation
import ObjectiveC
import Darwin

final class HAWebKitBridge {
    static let shared = HAWebKitBridge()

    private var isLoaded = false
    private var wkWebViewClass: UIView.Type?
    private var wkConfigClass: NSObject.Type?

    private init() {
        loadWebKitIfNeeded()
    }

    var isAvailable: Bool {
        loadWebKitIfNeeded()
        return wkWebViewClass != nil
    }

    private func loadWebKitIfNeeded() {
        if isLoaded && wkWebViewClass != nil { return }

        let candidatePaths = [
            "/System/Library/Frameworks/WebKit.framework/WebKit",
            "/System/Library/PrivateFrameworks/WebKit.framework/WebKit"
        ]
        for path in candidatePaths {
            if dlopen(path, RTLD_NOW) != nil {
                break
            }
        }

        if let cls = NSClassFromString("WKWebView") as? UIView.Type {
            self.wkWebViewClass = cls
            self.wkConfigClass = NSClassFromString("WKWebViewConfiguration") as? NSObject.Type
            self.isLoaded = true
        }
    }

    /// Creates a configured WKWebView instance with optional DocumentStart scripts
    /// (for automatic Home Assistant hassTokens localStorage injection & remote bridge).
    func makeWebView(frame: CGRect = .zero, userScripts: [String] = []) -> UIView? {
        loadWebKitIfNeeded()
        guard let cls = wkWebViewClass else { return nil }

        let view: UIView
        if let configClass = wkConfigClass {
            let config = configClass.init()
            config.setValue(true, forKey: "allowsInlineMediaPlayback")
            config.setValue(0, forKey: "mediaTypesRequiringUserActionForPlayback")

            if let ucc = config.value(forKey: "userContentController") as? NSObject,
               let userScriptClass = NSClassFromString("WKUserScript") as? NSObject.Type {
                for source in userScripts {
                    addUserScript(source, injectionTime: 0, forMainFrameOnly: true, to: ucc, scriptClass: userScriptClass)
                }
            }

            let initSel = NSSelectorFromString("initWithFrame:configuration:")
            let allocSel = NSSelectorFromString("alloc")
            if let allocObj = (cls as AnyObject).perform(allocSel)?.takeUnretainedValue(),
               let rawMethod = class_getInstanceMethod(cls, initSel) {
                let imp = method_getImplementation(rawMethod)
                typealias InitFunc = @convention(c) (AnyObject, Selector, CGRect, AnyObject) -> AnyObject
                let callable = unsafeBitCast(imp, to: InitFunc.self)
                let initialized = callable(allocObj, initSel, frame, config)
                view = (initialized as? UIView) ?? cls.init(frame: frame)
            } else {
                view = cls.init(frame: frame)
            }
        } else {
            view = cls.init(frame: frame)
        }

        // Modern Safari Desktop UA so Home Assistant serves the full Lovelace dashboard
        // with all views, tabs, custom cards, and fine-grained popups.
        let desktopSafariUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        view.setValue(desktopSafariUA, forKey: "customUserAgent")
        view.backgroundColor = UIColor(red: 0.06, green: 0.08, blue: 0.13, alpha: 1.0)
        view.isOpaque = true

        if let scrollView = view.value(forKey: "scrollView") as? UIScrollView {
            scrollView.contentInsetAdjustmentBehavior = .never
            scrollView.contentInset = .zero
            scrollView.scrollIndicatorInsets = .zero
            scrollView.showsVerticalScrollIndicator = false
            scrollView.showsHorizontalScrollIndicator = false
            scrollView.bounces = false
            scrollView.isScrollEnabled = false // Scrolling is controlled cleanly via JS + touchpad
        }

        return view
    }

    private func addUserScript(
        _ source: String,
        injectionTime: Int,
        forMainFrameOnly: Bool,
        to userContentController: NSObject,
        scriptClass: NSObject.Type
    ) {
        let allocSel = NSSelectorFromString("alloc")
        let initSel = NSSelectorFromString("initWithSource:injectionTime:forMainFrameOnly:")
        let addSel = NSSelectorFromString("addUserScript:")
        guard
            let allocObj = (scriptClass as AnyObject).perform(allocSel)?.takeUnretainedValue(),
            let rawMethod = class_getInstanceMethod(scriptClass, initSel)
        else { return }
        let imp = method_getImplementation(rawMethod)
        typealias InitScriptFunc = @convention(c) (AnyObject, Selector, NSString, Int, Bool) -> AnyObject
        let callable = unsafeBitCast(imp, to: InitScriptFunc.self)
        let scriptObj = callable(allocObj, initSel, source as NSString, injectionTime, forMainFrameOnly)
        if userContentController.responds(to: addSel) {
            _ = userContentController.perform(addSel, with: scriptObj)
        }
    }

    // MARK: - Navigation & JS Evaluation

    static func loadURL(_ url: URL, on webView: UIView) {
        let req = URLRequest(url: url)
        let sel = NSSelectorFromString("loadRequest:")
        if webView.responds(to: sel) {
            _ = webView.perform(sel, with: req)
        }
    }

    static func reload(on webView: UIView) {
        let sel = NSSelectorFromString("reload")
        if webView.responds(to: sel) {
            _ = webView.perform(sel)
        }
    }

    static func goBack(on webView: UIView) {
        let sel = NSSelectorFromString("goBack")
        if webView.responds(to: sel) {
            _ = webView.perform(sel)
        }
    }

    static func currentURL(on webView: UIView) -> URL? {
        webView.value(forKey: "URL") as? URL
    }

    static func isLoading(on webView: UIView) -> Bool {
        (webView.value(forKey: "isLoading") as? Bool) ?? false
    }

    static func estimatedProgress(on webView: UIView) -> Double {
        (webView.value(forKey: "estimatedProgress") as? Double) ?? 0.0
    }

    static func evaluateJavaScript(
        _ script: String,
        on webView: UIView,
        completion: ((Any?, Error?) -> Void)? = nil
    ) {
        let sel = NSSelectorFromString("evaluateJavaScript:completionHandler:")
        guard webView.responds(to: sel),
              let rawMethod = class_getInstanceMethod(type(of: webView), sel) else {
            completion?(nil, NSError(domain: "HAWebKitBridge", code: -1, userInfo: [NSLocalizedDescriptionKey: "evaluateJavaScript unavailable"]))
            return
        }

        typealias EvalFunc = @convention(c) (
            AnyObject,
            Selector,
            NSString,
            (@convention(block) (AnyObject?, NSError?) -> Void)?
        ) -> Void

        let imp = method_getImplementation(rawMethod)
        let callable = unsafeBitCast(imp, to: EvalFunc.self)
        callable(webView, sel, script as NSString) { result, error in
            DispatchQueue.main.async {
                completion?(result, error)
            }
        }
    }
}
