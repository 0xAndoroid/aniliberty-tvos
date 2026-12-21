import DITranquillity
import Combine
import Foundation

final class SessionServicePart: DIPart {
    static func load(container: DIContainer) {
        container.register(SessionServiceImp.init)
            .as(SessionService.self)
            .lifetime(.single)
    }
}

protocol SessionService: AnyObject {
    var currentUserID: Int? { get }
    func fetchState() -> AnyPublisher<SessionState, Never>

    func signIn(login: String, password: String) -> AnyPublisher<User, Error>
    func signIn(with data: AuthProviderData) -> AnyPublisher<User, Error>
    func getDataFor(provider: AuthProvider) -> AnyPublisher<AuthProviderData, Error>

    func accept(otp code: String) -> AnyPublisher<Void, Error>
    func getOTP(deviceID: String) -> AnyPublisher<OTPData, Error>
    /// Makes a single sign-in attempt without retrying; the caller polls until the code is accepted. The login
    /// step fails with `OTPSignInError` while the code is unaccepted, gone, or not accepted within `timeout`;
    /// later failures come from loading the profile and leave no token behind.
    func signIn(otpCode: String, deviceID: String, timeout: TimeInterval) -> AnyPublisher<User, Error>

    func logout()

    func forgetPassword(email: String) -> AnyPublisher<Void, Error>
    func resetPassword(token: String, password: String) -> AnyPublisher<Void, Error>
}

final class SessionServiceImp: SessionService, Loggable {
    var defaultLoggingTag: LogTag { .service }

    private let backendRepository: BackendRepository
    private let appConfig: AppConfigurationRepository
    private let userRepository: UserRepository
    private let tokenRepository: TokenRepository
    private let clearManager: ClearableManager

    private var bag = Set<AnyCancellable>()
    private let sessionLock = NSRecursiveLock()
    private var signInID: UUID?

    struct Authorization {
        let id = UUID()
        let token: String
    }

    private enum Session {
        case signedOut(SessionState.RestoreFailure?)
        case authenticated(Authorization, User)

        var state: SessionState {
            switch self {
            case .signedOut(let failure): return failure.map(SessionState.restoreFailed) ?? .guest
            case .authenticated(_, let user): return .user(user)
            }
        }
    }

    // nil only until the first restore, login or logout resolves. All subsequent observers share that decision.
    private let session = CurrentValueSubject<Session?, Never>(nil)
    private var restore: AnyCancellable?

    var currentUserID: Int? { session.value?.state.user?.id }

    init(clearManager: ClearableManager,
         backendRepository: BackendRepository,
         userRepository: UserRepository,
         tokenRepository: TokenRepository,
         appConfig: AppConfigurationRepository) {
        self.clearManager = clearManager
        self.backendRepository = backendRepository
        self.userRepository = userRepository
        self.tokenRepository = tokenRepository
        self.appConfig = appConfig
    }

    func fetchState() -> AnyPublisher<SessionState, Never> {
        sessions()
            .map(\.state)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }

    func authorization() -> AnyPublisher<Authorization?, Never> {
        sessions().first().map { session in
            guard case .authenticated(let authorization, _) = session else { return nil }
            return authorization
        }.eraseToAnyPublisher()
    }

    private func sessions() -> AnyPublisher<Session, Never> {
        Deferred { [self] in
            sessionLock.withLock {
                if session.value == nil && restore == nil {
                    restore = tokenRepository.getToken().first()
                        .receive(on: DispatchQueue.main)
                        .sink { [weak self] token in self?.restoreSession(token: token) }
                }
            }
            return session.compactMap { $0 }
        }.eraseToAnyPublisher()
    }

    private func restoreSession(token: String?) {
        sessionLock.withLock {
            guard session.value == nil else { return }
            guard let token else {
                session.send(.signedOut(nil))
                return
            }
            // Older builds could persist a profile from a different login than the saved token.
            let request = UserRequest(token: token)
            restore = backendRepository.request(request, retrier: SimpleRetrier { _, _, complete in complete(false) })
                .map { Result<User, Error>.success($0) }
                .catch { Just(Result<User, Error>.failure($0)) }
                .receive(on: DispatchQueue.main)
                .sink { [weak self] result in self?.finishRestore(result, token: token) }
        }
    }

    private func finishRestore(_ result: Result<User, Error>, token: String) {
        sessionLock.withLock {
            guard session.value == nil else { return }
            switch result {
            case .success(let user):
                install(user: user, token: token)
            case .failure(let error as AppError) where error.rejectsAuthorization:
                invalidate(reason: .rejected)
            case .failure:
                session.send(.signedOut(.unavailable))
            }
        }
    }

    private func install(user: User, token: String) {
        userRepository.set(user: user)
        session.send(.authenticated(Authorization(token: token), user))
    }

    func signIn(login: String, password: String) -> AnyPublisher<User, Error> {
        signIn { [backendRepository] in
            backendRepository.request(LoginRequest(login: login, password: password))
        }
    }

    func getDataFor(provider: AuthProvider) -> AnyPublisher<AuthProviderData, Error> {
        return appConfig.fetchBaseUrl().flatMap { url in
            let request = AuthProviderDataRequest(
                provider: provider,
                baseUrl: url
            )
            return self.backendRepository
                .request(request)
        }
        .receive(on: DispatchQueue.main)
        .eraseToAnyPublisher()
    }

    func signIn(with data: AuthProviderData) -> AnyPublisher<User, Error> {
        signIn { [backendRepository] in
            let request = LoginRequest(provider: data)
            return backendRepository.request(request, retrier: SimpleRetrier { error, _, completion in
                if case let .network(code) = error as? AppError, code == 404 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { completion(true) }
                } else {
                    completion(false)
                }
            })
        }
    }

    func accept(otp code: String) -> AnyPublisher<Void, Error> {
        return Deferred { [unowned self] in
            let request = AcceptOTPRequest(code: code)
            return self.backendRepository
                .request(request)
                .map { _ in }
        }
        .subscribe(on: DispatchQueue.global())
        .receive(on: DispatchQueue.main)
        .eraseToAnyPublisher()
    }

    func getOTP(deviceID: String) -> AnyPublisher<OTPData, Error> {
        return Deferred { [unowned self] in
            let request = GetOTPRequest(deviceID: deviceID)
            return self.backendRepository
                .request(request)
        }
        .subscribe(on: DispatchQueue.global())
        .receive(on: DispatchQueue.main)
        .eraseToAnyPublisher()
    }

    func signIn(otpCode: String, deviceID: String, timeout: TimeInterval) -> AnyPublisher<User, Error> {
        signIn { [backendRepository] in
            let request = LoginRequest(otpCode: otpCode, deviceID: deviceID)
            return backendRepository
                .request(request, retrier: SimpleRetrier { _, _, completion in completion(false) })
                .mapError { OTPSignInError.classify(loginError: $0) }
                .withOTPLoginTimeout(timeout)
        }
    }

    /// Only the latest subscription may install a session. Until its profile succeeds the credential belongs
    /// to that request, so cancelling a superseded login never needs to clear another session's token.
    private func signIn(_ login: @escaping () -> AnyPublisher<LoginResponse, Error>) -> AnyPublisher<User, Error> {
        Deferred { [self] in
            let id = UUID()
            sessionLock.withLock { signInID = id }
            return Deferred(createPublisher: login)
                .flatMap { [backendRepository] data in
                    backendRepository.request(UserRequest(token: data.token))
                        .map { (data.token, $0) }
                }
                .subscribe(on: DispatchQueue.global())
                .receive(on: DispatchQueue.main)
                .tryMap { [self] token, user in
                    try sessionLock.withLock {
                        guard signInID == id else { throw CancellationError() }
                        signInID = nil
                        tokenRepository.set(token: token)
                        install(user: user, token: token)
                        return user
                    }
                }
                .handleEvents(receiveCancel: { [self] in
                    sessionLock.withLock {
                        if signInID == id { signInID = nil }
                    }
                })
        }
        .eraseToAnyPublisher()
    }

    func invalidate(sessionID: UUID) {
        sessionLock.withLock {
            guard case .authenticated(let authorization, _) = session.value, authorization.id == sessionID else { return }
            invalidate()
        }
    }

    // Losing the installed credential does not cancel a replacement login. Only explicit sign-out does that.
    private func invalidate(reason: SessionState.RestoreFailure? = nil) {
        clearManager.clear()
        session.send(.signedOut(reason))
    }

    func logout() {
        sessionLock.withLock {
            signInID = nil
            let previous = session.value
            invalidate()
            guard case .authenticated(let authorization, _) = previous else { return }
            backendRepository.request(LogoutRequest(token: authorization.token))
                .subscribe(on: DispatchQueue.global())
                .sink()
                .store(in: &bag)
        }
    }

    func forgetPassword(email: String) -> AnyPublisher<Void, Error> {
        return Deferred { [unowned self] in
            let request = ForgotPasswordRequest(email: email)
            return self.backendRepository
                .request(request)
                .map { _ in }
        }
        .subscribe(on: DispatchQueue.global())
        .receive(on: DispatchQueue.main)
        .eraseToAnyPublisher()
    }

    func resetPassword(token: String, password: String) -> AnyPublisher<Void, Error> {
        return Deferred { [unowned self] in
            let request = ResetPasswordRequest(token: token, password: password)
            return self.backendRepository
                .request(request)
                .map { _ in }
        }
        .subscribe(on: DispatchQueue.global())
        .receive(on: DispatchQueue.main)
        .eraseToAnyPublisher()
    }
}

extension Publisher where Output == LoginResponse, Failure == Error {
    func withOTPLoginTimeout(_ interval: TimeInterval) -> AnyPublisher<LoginResponse, Error> {
        // Combine schedules both the response and completion here. A concurrent queue can deliver completion first.
        let queue = DispatchQueue(label: "AniLiberty.otp-login")
        return timeout(.seconds(Swift.max(interval, 0)), scheduler: queue, customError: { OTPSignInError.expired })
            .eraseToAnyPublisher()
    }
}

enum OTPSignInError: Error, Equatable {
    /// The code is not accepted on another device yet.
    case pending
    /// The code is gone or ran out of time; a new one is needed.
    case expired

    /// Classifies a login endpoint failure; anything else passes through unchanged.
    static func classify(loginError error: Error) -> Error {
        guard case let .network(code) = error as? AppError else { return error }
        switch code {
        // Until the user accepts the code the service answers 401 by its documentation
        // and 500 in practice (observed 14.11.2026).
        case 401, 500:
            return OTPSignInError.pending
        case 404:
            return OTPSignInError.expired
        default:
            return error
        }
    }
}
