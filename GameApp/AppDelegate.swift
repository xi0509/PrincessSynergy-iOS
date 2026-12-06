//
//  AppDelegate.swift / RootViewController
//

import UIKit

extension Notification.Name {
    static let psIncomingZip = Notification.Name("PSIncomingZip")
}

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.backgroundColor = .black
        window.rootViewController = RootViewController()
        window.makeKeyAndVisible()
        self.window = window
        return true
    }

    func application(_ app: UIApplication, open url: URL,
                     options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        if url.pathExtension.lowercased() == "zip" {
            NotificationCenter.default.post(name: .psIncomingZip, object: url)
            return true
        }
        return false
    }

    func applicationDidReceiveMemoryWarning(_ application: UIApplication) {
        NSLog("[PS] 内存警告")
    }
}

final class RootViewController: UIViewController {

    private var current: UIViewController?
    private var pendingZip: URL?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        NotificationCenter.default.addObserver(self, selector: #selector(handleIncomingZip(_:)),
                                              name: .psIncomingZip, object: nil)
        refresh()
    }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }

    @objc private func handleIncomingZip(_ note: Notification) {
        guard let url = note.object as? URL else { return }
        if let setup = current as? SetupViewController {
            setup.importZip(url)
        } else {
            pendingZip = url
            refresh()
        }
    }

    func refresh() {
        if let current = current {
            current.willMove(toParent: nil)
            current.view.removeFromSuperview()
            current.removeFromParent()
        }
        let controller: UIViewController
        if GameLibrary.shared.hasGame {
            controller = GameViewController()
        } else {
            let setup = SetupViewController()
            setup.onInstalled = { [weak self] in self?.refresh() }
            controller = setup
        }
        addChild(controller)
        controller.view.frame = view.bounds
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(controller.view)
        controller.didMove(toParent: self)
        current = controller

        if let zip = pendingZip, let setup = controller as? SetupViewController {
            pendingZip = nil
            setup.importZip(zip)
        }
    }
}
