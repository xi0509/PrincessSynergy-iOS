//
//  GameViewController.swift
//  WKWebView 承载游戏本体 + 悬浮菜单 + 音频会话/中断处理
//  触摸操作本体（方向盘/按钮）在 www/ios/ios_shim.js 的 PS.pad 里
//

import UIKit
import WebKit
import AVFoundation

final class GameViewController: UIViewController {

    private let library = GameLibrary.shared
    private var server: LocalHTTPServer?
    private var webView: WKWebView!
    private var menuButton: UIButton!
    private var statusLabel: UILabel?
    private var didReloadAfterCrash = false

    private static let bridgeScript = """
    window.PSNative = window.PSNative || {};
    window.PSNative.platform = 'ios';
    window.PSNative.version = '1.0.0';
    window.PSNative.storage = 'http';
    window.PSNative.post = function (payload) {
      try { window.webkit.messageHandlers.psNative.postMessage(payload); } catch (e) {}
    };
    window.PSNative.haptic = function (style) {
      window.PSNative.post({ cmd: 'haptic', style: style || 'light' });
    };
    window.PSNative.toast = function (text) {
      window.PSNative.post({ cmd: 'toast', text: String(text).slice(0, 200) });
    };
    """

    // MARK: - 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        Self.configureAudioSession()
        startServerThenWebView()
        observeAudio()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        UIApplication.shared.isIdleTimerDisabled = true
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        UIApplication.shared.isIdleTimerDisabled = false
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        server?.stop()
    }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }

    // MARK: - 音频

    static func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
            NSLog("[PS] AVAudioSession 已激活（playback，静音键不影响）")
        } catch {
            NSLog("[PS] AVAudioSession 配置失败：\(error)")
        }
    }

    private func observeAudio() {
        NotificationCenter.default.addObserver(self, selector: #selector(handleInterruption(_:)),
                                              name: AVAudioSession.interruptionNotification, object: nil)
    }

    @objc private func handleInterruption(_ note: Notification) {
        guard let info = note.userInfo,
              let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .ended {
            Self.configureAudioSession()
            runJS("window.PS && PS.unlockAudio && PS.unlockAudio();")
            runJS("window.PS && PS.resumeBgmLater && PS.resumeBgmLater();")
        }
    }

    // MARK: - 服务 + WebView

    private func startServerThenWebView() {
        guard let root = library.wwwRoot else {
            showStatus("找不到游戏数据")
            return
        }
        do {
            try library.prepareDirectories()
            library.seedSavesIfNeeded()
        } catch {
            NSLog("[PS] 创建目录失败：\(error)")
        }
        let server = LocalHTTPServer(root: root, saveRoot: library.saveRoot)
        do {
            try server.start()
        } catch {
            NSLog("[PS] 启动失败：\(error)")
            showStatus("本机服务启动失败：\n\(error.localizedDescription)")
            return
        }
        self.server = server
        guard let base = server.baseURL else {
            showStatus("本机服务未获得端口")
            return
        }
        buildWebView(baseURL: base)
    }

    private func buildWebView(baseURL: URL) {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.suppressesIncrementalRendering = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        if #available(iOS 14.0, *) {
            configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        }
        configuration.websiteDataStore = .default()

        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: Self.bridgeScript,
                                              injectionTime: .atDocumentStart,
                                              forMainFrameOnly: true))
        controller.add(self, name: "psNative")
        configuration.userContentController = controller

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.allowsBackForwardNavigationGestures = false
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        self.webView = webView

        buildOverlayMenu()
        webView.load(URLRequest(url: baseURL.appendingPathComponent("index.html"),
                                cachePolicy: .reloadIgnoringLocalCacheData,
                                timeoutInterval: 30))
    }

    // MARK: - 悬浮菜单（操作本体在网页层的虚拟手柄里）

    private func buildOverlayMenu() {
        let menu = UIButton(type: .system)
        menu.setTitle("☰", for: .normal)
        menu.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        menu.setTitleColor(UIColor(white: 1, alpha: 0.8), for: .normal)
        menu.backgroundColor = UIColor(white: 0, alpha: 0.2)
        menu.layer.cornerRadius = 15
        menu.layer.borderWidth = 0.5
        menu.layer.borderColor = UIColor(white: 1, alpha: 0.18).cgColor
        menu.alpha = 0.4
        menu.translatesAutoresizingMaskIntoConstraints = false
        menu.addTarget(self, action: #selector(toggleVirtualPad), for: .touchUpInside)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress))
        longPress.minimumPressDuration = 0.9
        menu.addGestureRecognizer(longPress)

        view.addSubview(menu)
        menuButton = menu

        NSLayoutConstraint.activate([
            menu.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -6),
            menu.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4),
            menu.widthAnchor.constraint(equalToConstant: 30),
            menu.heightAnchor.constraint(equalToConstant: 30)
        ])
    }

    /// ☰：显示 / 隐藏网页层虚拟手柄（长按：调试日志开关）
    @objc private func toggleVirtualPad() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        runJS("if (window.PS && PS.pad) { PS.pad.toggle(); }")
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()
        runJS("if (window.PS) { PS.opts.debug = !PS.opts.debug; PS.banner(PS.opts.debug ? '调试模式：开' : '调试模式：关'); }")
    }

    // MARK: - JS 桥

    private func runJS(_ script: String) {
        DispatchQueue.main.async {
            self.webView?.evaluateJavaScript(script) { _, error in
                if let error = error {
                    NSLog("[PS] JS 执行失败：\(script) → \(error.localizedDescription)")
                }
            }
        }
    }

    private func showStatus(_ text: String) {
        let label = UILabel()
        label.text = text
        label.numberOfLines = 0
        label.textAlignment = .center
        label.textColor = .white
        label.font = .systemFont(ofSize: 16, weight: .medium)
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            label.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, multiplier: 0.8)
        ])
        statusLabel = label
    }
}

// MARK: - WKScriptMessageHandler

extension GameViewController: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let cmd = body["cmd"] as? String else { return }
        switch cmd {
        case "haptic":
            let style = body["style"] as? String ?? "light"
            let generator: UIImpactFeedbackGenerator
            switch style {
            case "heavy": generator = UIImpactFeedbackGenerator(style: .heavy)
            case "medium": generator = UIImpactFeedbackGenerator(style: .medium)
            default: generator = UIImpactFeedbackGenerator(style: .light)
            }
            generator.impactOccurred()
        case "toast":
            if let text = body["text"] as? String, statusLabel == nil {
                NSLog("[PS] toast: \(text)")
            }
        case "log":
            NSLog("[PS-js] \(body["text"] ?? "")")
        default:
            break
        }
    }
}

// MARK: - WKNavigationDelegate

extension GameViewController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        didReloadAfterCrash = false
        runJS("if (window.PS && PS.onNativeReady) { PS.onNativeReady(); }")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        NSLog("[PS] 加载失败：\(error)")
        if statusLabel == nil {
            showStatus("加载失败：\n\(error.localizedDescription)\n\n请确认游戏包已通过 prepare_game.py 处理并成功导入。")
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        NSLog("[PS] 导航失败：\(error)")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        NSLog("[PS] WebContent 进程被系统回收")
        guard !didReloadAfterCrash else { return }
        didReloadAfterCrash = true
        webView.reload()
    }
}
