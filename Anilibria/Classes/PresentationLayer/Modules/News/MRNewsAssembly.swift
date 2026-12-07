import UIKit

final class NewsAssembly {
    static func createModule(parent: Router? = nil) -> NewsViewController {
        let module = NewsViewController()
        let router = NewsRouter(view: module, parent: parent)
        module.handler = MainAppCoordinator.shared.container.resolve()
        module.handler.bind(view: module, router: router)
        return module
    }
}

protocol NewsRoute {}

extension NewsRoute where Self: RouterProtocol {}
