import Foundation

struct RequestData {
    var baseUrl: String? = nil

    /// Path of request without baseUrl and version of API
    ///
    /// Example: "users/detail"
    var endpoint: String = ""

    var apiVersion: String = "api/v1"

    var method: NetworkManager.Method = .GET

    var parameters: [String: Any] = [:]

    var body: (any Encodable)?

    var sessionID: UUID?

    var headers: [String: String] = ["Content-Type": "application/json"]
}

protocol BackendAPIRequest {
    associatedtype ResponseObject: Decodable
    var requestData: RequestData { get set }
    var customResponseConverter: BackendResponseConverter? { get }
    var decodingInfo: [CodingUserInfoKey : any Sendable]? { get }
}

extension BackendAPIRequest {
    var customResponseConverter: BackendResponseConverter? { nil }
    var decodingInfo: [CodingUserInfoKey : any Sendable]? { nil }
}

public struct Unit: Decodable, ExpressibleByNilLiteral {
    public init() {}
    public init(nilLiteral: ()) {}
}
