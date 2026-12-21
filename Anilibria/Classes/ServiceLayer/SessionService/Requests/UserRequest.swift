public struct UserRequest: BackendAPIRequest {
    typealias ResponseObject = User

    var requestData: RequestData = .init(
        endpoint: "/accounts/users/me/profile"
    )

    init(token: String) {
        requestData.headers["Authorization"] = "Bearer \(token)"
    }
}
