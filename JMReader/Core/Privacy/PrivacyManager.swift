import SwiftUI
import LocalAuthentication

enum PrivateMode {
    static var enabled: Bool { UserDefaults.standard.bool(forKey:"plus.private") }
    static let session = URLSession(configuration:.ephemeral)
}

// A scene-local window covers presented sheets and full screen readers too.
struct PrivacyManager: UIViewRepresentable {
    func makeUIView(context: Context) -> Shield { Shield() }
    func updateUIView(_ uiView: Shield, context: Context) {}

    final class Shield: UIView {
        private var shieldWindow: UIWindow?
        private var left: Date?
        private var locked = false
        private var auth: LAContext?
        private var requiresAuth: Bool { UserDefaults.standard.bool(forKey:"plus.lock") }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let scene = window?.windowScene, shieldWindow?.windowScene !== scene else { return }
            NotificationCenter.default.removeObserver(self)
            let screen = UIWindow(windowScene:scene)
            screen.windowLevel = .alert + 1
            let controller = UIViewController()
            controller.view.backgroundColor = .systemBackground
            let button = UIButton(type:.system)
            button.setTitle("解锁阅读器",for:.normal)
            button.addTarget(self,action:#selector(unlock),for:.touchUpInside)
            button.translatesAutoresizingMaskIntoConstraints = false
            controller.view.addSubview(button)
            NSLayoutConstraint.activate([button.centerXAnchor.constraint(equalTo:controller.view.centerXAnchor),
                button.centerYAnchor.constraint(equalTo:controller.view.centerYAnchor)])
            screen.rootViewController = controller
            shieldWindow = screen
            locked = requiresAuth
            for pair in [(UIScene.willDeactivateNotification,#selector(hideContent)),
                         (UIScene.didEnterBackgroundNotification,#selector(background)),
                         (UIScene.didActivateNotification,#selector(activate))] {
                NotificationCenter.default.addObserver(self,selector:pair.1,name:pair.0,object:scene)
            }
            hideContent()
            if scene.activationState == .foregroundActive { activate() }
        }
        @objc func hideContent() {
            shieldWindow?.isHidden = !(requiresAuth || UserDefaults.standard.object(forKey:"plus.shield") as? Bool != false)
        }
        @objc func background() {
            left = Date()
            auth?.invalidate()
            auth = nil
            hideContent()
        }
        @objc func activate() {
            if let date = left, requiresAuth,
               Date().timeIntervalSince(date) >= Double(UserDefaults.standard.integer(forKey:"plus.delay")) {
                locked = true
            }
            left = nil
            shieldWindow?.isHidden = !locked
        }
        @objc func unlock() {
            guard auth == nil, locked, window?.windowScene?.activationState == .foregroundActive else { return }
            let context = LAContext()
            auth = context
            context.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:"打开阅读器") { [weak self] success,_ in
                DispatchQueue.main.async {
                    guard let self, self.auth === context else { return }
                    self.auth = nil
                    if success {
                        self.locked = false
                        self.shieldWindow?.isHidden = self.window?.windowScene?.activationState != .foregroundActive
                    }
                }
            }
        }
    }
}
