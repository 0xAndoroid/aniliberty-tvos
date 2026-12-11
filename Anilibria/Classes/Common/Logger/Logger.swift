import Foundation

public enum LogTag: String {
    case unnamed
    case observable
    case model
    case viewModel
    case view
    case service
    case repository
    case presenter
}

public enum LogLevel: Int {
    case verbose = 0
    case debug = 1
    case info = 2
    case warning = 3
    case error = 4
}

public protocol Loggable {
    var defaultLoggingTag: LogTag { get }

    func log(_ level: LogLevel, _ message: String)
    func log(_ level: LogLevel, tag: LogTag, _ message: String)
}

public extension Loggable {
    func log(_ level: LogLevel, _ message: String) {
        self.log(level, tag: defaultLoggingTag, message)
    }

    func log(_ level: LogLevel, tag: LogTag, _ message: String) {
        Logger.sharedInstance.log(level, tag: tag, className: String(describing: type(of: self)), message)
    }
}

protocol LoggerType {
    func log(_ level: LogLevel, tag: LogTag, className: String, _ message: String)
}

final class Logger {
    internal var activeLogger: LoggerType?
    fileprivate(set) static var sharedInstance = Logger()

    static func setSharedInstance(_ logger: Logger) {
        self.sharedInstance = logger
    }

    func setupLogger(_ logger: LoggerType) {
        assert(self.activeLogger == nil, "Changing logger is disallowed to maintain consistency")
        self.activeLogger = logger
    }

    func log(_ level: LogLevel, tag: LogTag, className: String, _ message: String) {
        self.activeLogger?.log(level, tag: tag, className: className, message)
    }
}
