import UIKit

public final class PseudoInteractiveDismissManager: NSObject {
    private weak var scroll: UIScrollView?

    private var dismiss: ActionFunc?
    private let sensitivity: CGFloat = 200

    func attachTo(scroll: UIScrollView, dismiss: @escaping ActionFunc) {
        self.scroll = scroll
        scroll.alwaysBounceVertical = true
        scroll.panGestureRecognizer.addTarget(self, action: #selector(self.pan(_:)))
        self.dismiss = dismiss
    }

    @objc private func pan(_ sender: UIPanGestureRecognizer) {
        guard self.scroll?.contentOffset.y ?? 0 <= 0 else { return }

        if sender.state == .ended {
            let velocity = sender.velocity(in: self.scroll).y
            if velocity > self.sensitivity {
                self.dismiss?()
            }
        }
    }
}
