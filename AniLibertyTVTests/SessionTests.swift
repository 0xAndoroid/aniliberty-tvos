@testable import AniLibertyTV
import Combine
import Foundation
import Testing

@MainActor @Suite(.timeLimit(.minutes(1)))
struct SessionTests {
    @Test func savedTokenDeterminesViewerEvenWithAnUnrelatedCachedProfile() async throws {
        let data = SessionFixture()
        data.viewer = try data.user(1)
        let owner = try data.user(2)
        data.coldProfile = .just(owner)
        let service = data.makeService()
        let handler = MainRetrier(appConfig: data)
        handler.sessionService = service
        let outgoing = try await handler.modify(FavoriteIDsRequest()).firstValue()
        let state = try await service.fetchState().firstValue()
        #expect(outgoing.requestData.headers["Authorization"] == "Bearer old")
        #expect(state == .user(owner) && service.currentUserID == 2 && data.viewer == owner)
    }

    @Test func offlineRestoreKeepsCredentialButCannotAuthorizeUntilNextLaunch() async throws {
        let data = SessionFixture()
        data.viewer = try data.user(1)
        data.coldProfile = .fail(URLError(.notConnectedToInternet))
        let service = data.makeService()
        let handler = MainRetrier(appConfig: data)
        handler.sessionService = service
        let state = try await service.fetchState().firstValue()
        #expect(state == .restoreFailed(.unavailable))
        #expect(service.currentUserID == nil && data.token == "old")
        let owner = try data.user(2)
        data.coldProfile = .just(owner)
        let outgoing = try await handler.modify(FavoriteIDsRequest()).firstValue()
        #expect(outgoing.requestData.headers["Authorization"] == nil && service.currentUserID == nil)
        let relaunched = data.makeService()
        let restored = try await relaunched.fetchState().firstValue()
        #expect(restored == .user(owner) && data.viewer == owner && data.token == "old")
    }

    @Test(arguments: [true, false])
    func lateRestoreFollowsReplacementAndLogout(success: Bool) async throws {
        let data = SessionFixture()
        let service = data.makeService()
        let observations = AsyncStream<SessionState>.makeStream()
        let observation = service.fetchState().sink { observations.continuation.yield($0) }
        defer { observation.cancel() }
        var states = observations.stream.makeAsyncIterator()
        let finishRestore = try await data.restore.started()
        let user = try await service.signIn(login: "new", password: "test").firstValue()
        finishRestore(success ? .success(try data.user(1)) : .failure(AppError.network(statusCode: 401)))
        let first = await states.next()
        #expect(first == .user(user))
        #expect(service.currentUserID == 2)
        #expect(data.token == "new" && data.viewer == user)
        service.logout()
        let next = await states.next()
        #expect(next == .guest)
        #expect(data.token == nil && data.viewer == nil)
    }

    @Test func rejectionOnlyExpiresTheAuthorizingSession() async throws {
        let data = SessionFixture()
        data.token = nil
        let service = data.makeService()
        let handler = MainRetrier(appConfig: data)
        handler.sessionService = service
        let guest = try await handler.modify(FavoriteIDsRequest()).firstValue()
        _ = try await service.signIn(login: "new", password: "test").firstValue()
        let old = try await handler.modify(FavoriteIDsRequest()).firstValue()
        // Even if the server reissues the same token, the first login no longer owns the session.
        let user = try await service.signIn(login: "new", password: "test").firstValue()
        await reject(guest, with: handler, code: 403)
        await reject(old, with: handler, code: 401)
        #expect(service.currentUserID == user.id && data.token == "new")
        let current = try await handler.modify(FavoriteIDsRequest()).firstValue()
        #expect(current.requestData.headers["Authorization"] == "Bearer new")
        let login = Task { try await service.signIn(otpCode: "code", deviceID: "device", timeout: 5).firstValue() }
        let finishLogin = try await data.otp.started()
        await reject(current, with: handler, code: 403)
        #expect(service.currentUserID == nil && data.viewer == nil && data.token == nil)
        finishLogin(.success(try data.user(3)))
        let accepted = try await login.value
        #expect(accepted.id == 3 && service.currentUserID == 3 && data.token == "otp")
    }

    @Test func delayedLogoutKeepsTheOriginalCredential() async throws {
        let data = SessionFixture()
        let restored = try data.user(1)
        data.viewer = restored
        data.coldProfile = .just(restored)
        let service = data.makeService()
        let handler = MainRetrier(appConfig: data)
        handler.sessionService = service
        let initial = try await service.fetchState().firstValue()
        #expect(initial == .user(restored))
        service.logout()
        #expect(service.currentUserID == nil && data.token == nil && data.viewer == nil)
        _ = try await service.signIn(login: "new", password: "test").firstValue()
        var requests = data.logouts.stream.makeAsyncIterator()
        let logout = try #require(await requests.next())
        let outgoing = try await handler.modify(logout).firstValue()
        #expect(outgoing.requestData.headers["Authorization"] == "Bearer old")
        await reject(outgoing, with: handler, code: 401)
        #expect(service.currentUserID == 2 && data.token == "new")
    }

    private func reject(_ request: any BackendAPIRequest, with handler: MainRetrier, code: Int) async {
        let retry: Bool = await withCheckedContinuation { continuation in
            handler.need(retry: request, baseURL: nil, error: AppError.network(statusCode: code), retryNumber: 0) {
                continuation.resume(returning: $0)
            }
        }
        #expect(!retry)
    }

    @Test func rejectedRestoreDoesNotCancelPendingOTP() async throws {
        let data = SessionFixture()
        let service = data.makeService()
        let observations = AsyncStream<SessionState>.makeStream()
        let observation = service.fetchState().sink { observations.continuation.yield($0) }
        defer { observation.cancel() }
        var states = observations.stream.makeAsyncIterator()
        let finishRestore = try await data.restore.started()
        let login = Task { try await service.signIn(otpCode: "code", deviceID: "device", timeout: 5).firstValue() }
        let finishLogin = try await data.otp.started()
        finishRestore(.failure(AppError.network(statusCode: 403)))
        let failure = await states.next()
        #expect(failure == .restoreFailed(.rejected) && data.token == nil)
        let user = try data.user(2)
        finishLogin(.success(user))
        let accepted = try await login.value
        #expect(accepted == user && data.token == "otp")
        #expect(service.currentUserID == 2 && data.viewer == user)
    }
}

private final class PendingProfile {
    typealias Reply = Future<User, Error>.Promise
    private let requests = AsyncStream<Reply>.makeStream()

    func response() -> AnyPublisher<User, Error> {
        Future<User, Error> { self.requests.continuation.yield($0) }.eraseToAnyPublisher()
    }

    func started() async throws -> Reply {
        var iterator = requests.stream.makeAsyncIterator()
        return try #require(await iterator.next())
    }
}

private final class SessionFixture: TokenRepository, UserRepository, ClearableManager, AppConfigurationRepository, BackendRepository {
    let logouts = AsyncStream<LogoutRequest>.makeStream()
    var coldProfile: AnyPublisher<User, Error>?
    let restore = PendingProfile()
    let otp = PendingProfile()
    var token: String? = "old"
    var viewer: User?

    func makeService() -> SessionServiceImp {
        SessionServiceImp(clearManager: self, backendRepository: self, userRepository: self, tokenRepository: self, appConfig: self)
    }

    func user(_ id: Int) throws -> User {
        try JSONDecoder().decode(User.self, from: Data(#"{"id":\#(id)}"#.utf8))
    }

    func set(token: String) { self.token = token }
    func getToken() -> AnyPublisher<String?, Never> { .just(token) }
    func set(user: User) { viewer = user }
    func getUser() -> User? { viewer }
    func clear() {
        token = nil
        viewer = nil
    }

    func fetchBaseImageUrl() -> AnyPublisher<URL, Error> { .empty() }
    func fetchBaseUrl() -> AnyPublisher<URL, Error> { .empty() }
    func updateBaseUrl(_ baseUrl: URL?, attempts: Int) -> AnyPublisher<URL, Error> { .empty() }

    func request<T: BackendAPIRequest>(_ request: T, retrier: LoadRetrier) -> AnyPublisher<T.ResponseObject, Error> {
        if request is UserRequest { return self.request(request) }
        return response(LoginResponse(token: "otp"))
    }

    func request<T: BackendAPIRequest>(_ request: T) -> AnyPublisher<T.ResponseObject, Error> {
        if request is LoginRequest { return response(LoginResponse(token: "new")) }
        if let logout = request as? LogoutRequest {
            logouts.continuation.yield(logout)
            return response(Unit())
        }
        switch request.requestData.headers["Authorization"] {
        case "Bearer old":
            return (coldProfile ?? restore.response()).tryMap { try #require($0 as? T.ResponseObject) }.eraseToAnyPublisher()
        case "Bearer otp": return otp.response().tryMap { try #require($0 as? T.ResponseObject) }.eraseToAnyPublisher()
        case "Bearer new": return response(try? user(2))
        default: return .fail(AppError.network(statusCode: 401))
        }
    }

    private func response<T>(_ value: Any?) -> AnyPublisher<T, Error> {
        guard let result = value as? T else { return .fail(AppError.network(statusCode: 500)) }
        return .just(result)
    }
}
