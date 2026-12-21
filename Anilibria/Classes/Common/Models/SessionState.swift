public enum SessionState: Hashable {
    case user(User)
    case guest
    case restoreFailed(RestoreFailure)

    public enum RestoreFailure: Error, Hashable, ErrorDisplayable {
        case rejected
        case unavailable

        public var displayMessage: String? {
            switch self {
            case .rejected: return L10n.Error.authorizationInvalid
            case .unavailable: return L10n.Error.profileUnavailable
            }
        }
    }

    var user: User? {
        if case .user(let user) = self { return user }
        return nil
    }
}
