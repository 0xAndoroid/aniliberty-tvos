public struct SeriesRequest: AuthorizableAPIRequest {
    typealias ResponseObject = Series

    var requestData: RequestData

    init(id: Int) {
        requestData = .init(endpoint: "/anime/releases/\(id)")
    }
}
