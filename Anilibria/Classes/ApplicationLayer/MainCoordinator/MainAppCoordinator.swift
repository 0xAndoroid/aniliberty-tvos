import DITranquillity
import Foundation
import UIKit

public class MainAppCoordinator: Loggable {
    public var defaultLoggingTag: LogTag {
        return .unnamed
    }

    public static let shared: MainAppCoordinator = {
        let dependencyConfiguration = DependenciesConfigurationBase()
        let coordinator = MainAppCoordinator(configuration: dependencyConfiguration)
        return coordinator
    }()

    private var configuration: DependenciesConfiguration
    public var container: DIContainer

    private let router: AppRouter

    public var window: UIWindow? {
        return router.window
    }

    init(configuration: DependenciesConfiguration) {
        self.configuration = configuration
        self.configuration.setup()
        self.container = self.configuration.configuredContainer()
        self.router = AppRouter()

        self.log(.debug, "Dependencies are configured")
    }

    func start(on window: UIWindow) {
        MainTheme.shared.apply()
        self.log(.debug, "App coordinator started")
        router.openDefaultScene(on: window)
    }
}
