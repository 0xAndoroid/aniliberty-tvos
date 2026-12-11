import UIKit

public typealias ActionFunc = () -> Void
public typealias Action<T> = (T) -> Void

struct Constants {
    static let downloadFolder: String = "Anilibria Files"
}

struct URLS {
    static let donate: URL? = URL(string: "https://anilibria.top/support")

    static let vk: URL? = URL(string: "https://vk.com/anilibria")
    static let youtube: URL? = URL(string: "https://www.youtube.com/user/anilibriatv")
    static let patreon: URL? = URL(string: "https://www.patreon.com/anilibria")
    static let telegram: URL? = URL(string: "https://t.me/anilibria")
    static let discord: URL? = URL(string: "https://discord.gg/M6yCGeGN9B")
    static let boosty: URL? = URL(string: "https://boosty.to/anilibriatv")

    static let signUp: URL? = URL(string: "https://anilibria.top/app/auth/registration/newRegistration")

    static let config: URL = URL(
        string: "https://gist.githubusercontent.com/Allui/ede8643134477a9ea84eea967b0e18e4/raw/config.json"
    )!
}

struct Css {
    static func text(_ size: Double = 15) -> String {
        return "<style type=\"text/css\"> * { font-size: \(size)px; font-family: -apple-system; } </style>"
    }
}

struct URLHelper {
    static func searchUrl(text: String) -> URL? {
        let query = text.split(separator: " ")
            .compactMap {
                $0.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
            }
            .joined(separator: "+")
        return URL(string: "https://www.google.ru/search?q=\(query)")
    }
    
    static func releaseUrl(_ series: Series?) -> URL? {
        if let value = series {
            return URL(string: "https://anilibria.top/anime/releases/release/\(value.alias)/episodes")
        }
        return nil
    }
}

struct Regexp {
    static let email = #"[A-z0-9._%+-]+@[A-z0-9.-]+\.[A-z0-9]{2,6}"#
}
