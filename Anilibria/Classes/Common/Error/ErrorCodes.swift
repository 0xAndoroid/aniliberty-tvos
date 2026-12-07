import Foundation

public enum MRKitErrorCode: Int {
    case unknownNetworkError = 10000
    case noAlternative = 10300
    case noBaseUrl = 10301
    case emptyResponse = 10400
    case parsingError = 10401
    case unexpected = 10500
}
