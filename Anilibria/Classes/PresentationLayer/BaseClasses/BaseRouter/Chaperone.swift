import UIKit

public protocol ChaperoneRouter {
    func move()
}

public class ModalRouter: NSObject, ChaperoneRouter {
    fileprivate weak var target: UIViewController!
    fileprivate weak var parent: UIViewController?

    init(target: UIViewController, parent: UIViewController?) {
        self.target = target
        self.parent = parent
        if parent == nil {
            self.target.modalPresentationStyle = .fullScreen
        }
    }

    public func move() {
        if let vc = parent {
            vc.present(target, animated: true)
        } else {
            self.presentModal(self.target)
        }
    }

    private func presentModal(_ controller: UIViewController) {
        guard let current = UIApplication.getWindow() else { return }
        current.topControllerInHierarchy()?.present(controller, animated: true)
    }
}

public class PushRouter: ChaperoneRouter {
    let target: UIViewController
    let parent: UIViewController

    init(target: UIViewController, parent: UIViewController) {
        self.target = target
        self.parent = parent
    }

    public func move() {
        guard let navigation = parent.navigationController, navigation.topViewController != target else { return }
        navigation.pushViewController(target, animated: true)
    }
}

public final class SetWindowRouter: ChaperoneRouter {
    let target: UIViewController
    let window: UIWindow

    init(target: UIViewController, window: UIWindow) {
        self.target = target
        self.window = window
    }

    public func move() {
        let windows = UIApplication.shared.windows.filter {
            $0 != window
        }
        for other in windows {
            UIView.animate(withDuration: 0.5, delay: 0, options: .curveEaseInOut) {
                other.alpha = 0
            } completion: { _ in
                other.isHidden = true
                other.rootViewController?.dismiss(animated: false)
            }
        }
        if let old = window.rootViewController {
            old.dismiss(animated: false, completion: {
                old.view.removeFromSuperview()
            })
        }

        window.alpha = 0
        UIView.animate(withDuration: 0.5, delay: 0, options: .curveEaseInOut) {
            self.window.alpha = 1
        }

        window.rootViewController = target
        window.makeKeyAndVisible()
    }
}

public final class PresentRouter<T: UIPresentationController>: ModalRouter, UIViewControllerTransitioningDelegate {
    let presentation: T.Type
    let configure: ((T) -> Void)?

    init(target: UIViewController, from parent: UIViewController?, use presentation: T.Type, configure: ((T) -> Void)?) {
        self.presentation = presentation
        self.configure = configure
        super.init(target: target, parent: parent)

        self.target.modalTransitionStyle = .crossDissolve
        self.target.modalPresentationStyle = .custom
        self.target.modalPresentationCapturesStatusBarAppearance = true
        self.target.transitioningDelegate = self
        self.target.storeLink(self)
    }

    public func presentationController(forPresented presented: UIViewController,
                                       presenting: UIViewController?,
                                       source: UIViewController) -> UIPresentationController? {
        let value = presentation.init(presentedViewController: presented, presenting: presenting)
        self.configure?(value)
        return value
    }
}

private extension UIViewController {
    func storeLink(_ item: Any?) {
        let holder = HolderHelper()
        holder.storedObject = item
        self.view.addLayoutGuide(holder)
    }
}

private final class HolderHelper: UILayoutGuide {
    var storedObject: Any?
}

private extension UIWindow {

    func topControllerInHierarchy() -> UIViewController? {
        var topController = self.rootViewController

        while topController?.presentedViewController != nil {
            topController = topController?.presentedViewController
        }

        guard let topViewController: UIViewController = topController else {
            return topController
        }

        if let tabBarController = topViewController as? UITabBarController {
            if let navController = tabBarController.selectedViewController as? UINavigationController {
                topController = navController.visibleViewController
            }
        } else if let topNavController = topViewController as? UINavigationController {
            topController = topNavController.visibleViewController
        }

        return topController
    }
}
