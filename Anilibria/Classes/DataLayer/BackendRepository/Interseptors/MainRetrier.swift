import Foundation
import Combine

final class MainRetrier: LoadRetrier {
    weak var sessionService: SessionServiceImp?
    private let appConfig: AppConfigurationRepository
    private var cancellables: Set<AnyCancellable> = []

    init(appConfig: AppConfigurationRepository) {
        self.appConfig = appConfig
    }

    func need(
        retry request: any BackendAPIRequest,
        baseURL: URL?,
        error: Error,
        retryNumber: Int,
        completion: @escaping RetryCompletion
    ) {
        switch error {
        case let error as AppError where error.rejectsAuthorization:
            if let id = request.requestData.sessionID {
                sessionService?.invalidate(sessionID: id)
            }
            completion(false)
        case let error as URLError where [
            .notConnectedToInternet,
            .networkConnectionLost,
        ].contains(error.code):
            completion(false)
        default:
            appConfig.updateBaseUrl(baseURL, attempts: retryNumber + 1).sink(
                onNext: { _ in completion(true) },
                onError: { _ in completion(false) }
            ).store(in: &cancellables)
        }
    }
}
