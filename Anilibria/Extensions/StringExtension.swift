import UIKit

extension String {
    public func trim(_ charset: String? = nil) -> String {
        if charset == nil {
            return self.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
        }
        return self.trimmingCharacters(in: CharacterSet(charactersIn: charset!))
    }
}

extension String {
    func html2AttributedString(with cssStyle: String = "") -> NSAttributedString? {
        let str = cssStyle + self
        if let data = str.data(using: .unicode, allowLossyConversion: true) {
            let result = try? NSAttributedString(data: data,
                                                 options: [.documentType: NSAttributedString.DocumentType.html],
                                                 documentAttributes: nil)
            return result
        }
        return nil
    }
}

extension String {
    func toURL() -> URL? {
        var urlString = self
        if !(urlString.starts(with: "http://") || urlString.starts(with: "https://")) {
            urlString = "http://\(urlString)"
        }
        urlString = urlString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        return URL(string: urlString)
    }
}

extension String {
    mutating func removingRegexMatches(pattern: String, replaceWith: String = "") {
        if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
            let range = NSRange(location: 0, length: utf16.count)
            self = regex.stringByReplacingMatches(in: self, options: [], range: range, withTemplate: replaceWith)
        }
    }
}

extension String {
    func match(pattern: String) -> Bool {
        NSPredicate(format: "SELF MATCHES %@", pattern).evaluate(with: self)
    }
}
