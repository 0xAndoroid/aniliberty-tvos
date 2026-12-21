public struct LogoutRequest: BackendAPIRequest {
    typealias ResponseObject = Unit

    var requestData: RequestData = .init(
        endpoint: "/accounts/users/auth/logout",
        method: .POST
    )

    init(token: String) {
        requestData.headers["Authorization"] = "Bearer \(token)"
    }
}
