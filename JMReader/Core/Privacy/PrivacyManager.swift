// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
import SwiftUI
import LocalAuthentication
import CoreImage

enum PrivateMode {
    static var enabled: Bool { UserDefaults.standard.bool(forKey:"plus.private") }
    static let session = URLSession(configuration:.ephemeral)
}

// A scene-local window covers presented sheets and full screen readers too.
struct PrivacyManager: UIViewRepresentable {
    static let now = Notification.Name("JMReader.LockNow")
    static func shouldLock(elapsed:TimeInterval,delay:Int)->Bool {
        elapsed >= Double(max(0,delay))
    }
    private static let context = CIContext(options:[.cacheIntermediates:false])
    @MainActor static func obscured(_ source:UIView) -> UIImage? {
        let size = source.bounds.size
        guard size.width > 0,size.height > 0 else { return nil }
        let scale = 144 / max(size.width,size.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let tiny = UIGraphicsImageRenderer(size:CGSize(width:ceil(size.width*scale),height:ceil(size.height*scale)),format:format)
            .image { renderer in
                renderer.cgContext.scaleBy(x:scale,y:scale)
                source.layer.render(in:renderer.cgContext)
            }
        guard let image = tiny.cgImage else { return nil }
        let input = CIImage(cgImage:image)
        let output = input.clampedToExtent().applyingGaussianBlur(sigma:9).cropped(to:input.extent)
        guard let result = context.createCGImage(output,from:input.extent) else { return nil }
        return UIImage(cgImage:result)
    }
    func makeUIView(context: Context) -> Shield { Shield() }
    func updateUIView(_ uiView: Shield, context: Context) {}

    final class Shield: UIView {
        private var shieldWindow: UIWindow?
        private var left: TimeInterval?
        private var prompt = true
        private let button = UIButton(type:.system)
        private let blur = UIImageView()
        private let dim = UIView()
        private var active:Bool { window?.windowScene?.activationState == .foregroundActive }
        private var locked = false
        private var auth: LAContext?
        private var requiresAuth: Bool { UserDefaults.standard.bool(forKey:"plus.lock") }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let scene = window?.windowScene else {
                auth?.invalidate()
                auth = nil
                prompt = true
                return
            }
            guard shieldWindow?.windowScene !== scene else {
                if active { activate() }
                return
            }
            auth?.invalidate()
            auth = nil
            left = nil
            prompt = true
            shieldWindow?.isHidden = true
            blur.image = nil
            NotificationCenter.default.removeObserver(self)
            let screen = UIWindow(windowScene:scene)
            screen.windowLevel = .alert + 1
            let controller = UIViewController()
            screen.backgroundColor = .clear
            controller.view.backgroundColor = .black
            for layer in [blur,dim] {
                layer.frame = controller.view.bounds
                layer.autoresizingMask = [.flexibleWidth,.flexibleHeight]
                controller.view.addSubview(layer)
            }
            blur.contentMode = .scaleToFill
            dim.backgroundColor = UIColor.black.withAlphaComponent(0.28)
            var config = UIButton.Configuration.filled()
            if #available(iOS 26.0,*) { config = .prominentGlass() }
            config.title = "解锁阅读器"
            config.image = UIImage(systemName:"lock.fill",withConfiguration:UIImage.SymbolConfiguration(pointSize:32))
            config.imagePlacement = .top
            config.imagePadding = 12
            config.buttonSize = .large
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var result = attributes
                result.font = UIFont.preferredFont(forTextStyle:.title2)
                return result
            }
            button.configuration = config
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
            NotificationCenter.default.addObserver(self,selector:#selector(lockNow),name:PrivacyManager.now,object:nil)
            hideContent()
            if scene.activationState == .foregroundActive { activate() }
        }
        @objc func hideContent() {
            let defaults = UserDefaults.standard
            let protect = locked || requiresAuth || defaults.object(forKey:"plus.shield") as? Bool != false
            button.isHidden = true
            if protect && !locked && defaults.bool(forKey:"plus.blur"), let source = window {
                if blur.image == nil { blur.image = PrivacyManager.obscured(source) }
            } else { blur.image = nil }
            blur.isHidden = blur.image == nil
            dim.isHidden = blur.isHidden
            shieldWindow?.isHidden = !protect
        }
        @objc func background() {
            left = ProcessInfo.processInfo.systemUptime
            if locked { prompt = true }
            auth?.invalidate()
            auth = nil
            hideContent()
        }
        @objc func lockNow() {
            guard requiresAuth else { return }
            auth?.invalidate()
            auth = nil
            locked = true
            prompt = true
            if active { activate() } else { hideContent() }
        }
        @objc func activate() {
            if !requiresAuth { locked = false }
            if let start = left, requiresAuth,
               PrivacyManager.shouldLock(elapsed:ProcessInfo.processInfo.systemUptime-start,
                                         delay:UserDefaults.standard.integer(forKey:"plus.delay")) {
                locked = true
                prompt = true
            }
            left = nil
            shieldWindow?.isHidden = !locked
            guard locked else { blur.image = nil; return }
            hideContent()
            shieldWindow?.rootViewController?.view.backgroundColor = .black
            button.isHidden = false
            if prompt && auth == nil {
                prompt = false
                DispatchQueue.main.async { [weak self] in self?.unlock() }
            }
        }
        @objc func unlock() {
            guard auth == nil, locked, window?.windowScene?.activationState == .foregroundActive else { return }
            let context = LAContext()
            auth = context
            context.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:"打开阅读器") { [weak self] success,_ in
                DispatchQueue.main.async {
                    guard let self, self.auth === context, let scene = self.window?.windowScene,
                          scene === self.shieldWindow?.windowScene, scene.activationState != .background else { return }
                    self.auth = nil
                    if success {
                        self.locked = false
                        if self.active { self.blur.image = nil }
                        self.button.isHidden = true
                        self.shieldWindow?.isHidden = self.active
                    } else {
                        self.button.configuration?.title = "验证未通过，重新解锁"
                    }
                }
            }
        }
    }
}
