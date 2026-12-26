import SwiftUI
import UIKit

private struct BackNavigationProbe: UIViewControllerRepresentable {
    final class Listener: UIViewController {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let edge = navigationController?.interactivePopGestureRecognizer else { return }
            edge.delegate = nil
            edge.isEnabled = true
        }
    }

    func makeUIViewController(context: Context) -> Listener { Listener() }
    func updateUIViewController(_ controller: Listener, context: Context) {}
}

private struct Surface<Outline: Shape>: ViewModifier {
    let outline: Outline
    let responds: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            let material: Glass = responds ? .regular.interactive() : .regular
            content.glassEffect(material, in: outline)
        } else {
            content.background(.ultraThinMaterial, in: outline)
                .overlay { outline.stroke(.white.opacity(0.15), lineWidth: 1) }
                .shadow(color: Color.black.opacity(0.22), radius: 10, y: 4)
        }
    }
}

extension View {
    func glassSurface<S: Shape>(_ shape: S, interactive: Bool = false) -> some View {
        modifier(Surface(outline: shape, responds: interactive))
    }

    @ViewBuilder func tabMinimizeOnScroll() -> some View {
        if #available(iOS 26, *) { tabBarMinimizeBehavior(.never) }
        else { self }
    }

    func restoreSwipeBack() -> some View {
        background { BackNavigationProbe() }
    }

    func swipeAnywhereBack(enabled: Bool = true, action: @escaping () -> Void) -> some View {
        let back = DragGesture(minimumDistance: 30).onEnded { gesture in
            let distance = gesture.translation
            guard enabled, abs(distance.height) < 70, distance.width > 90 else { return }
            action()
        }
        return simultaneousGesture(back)
    }
}
