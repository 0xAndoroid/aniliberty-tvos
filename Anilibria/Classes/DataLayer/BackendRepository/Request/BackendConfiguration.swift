import Foundation

final class BackendConfiguration {
    var converter: BackendResponseConverter

    var interceptor: AsyncRequestModifier?

    var retrier: LoadRetrier?

    public init(converter: BackendResponseConverter,
                interceptor: AsyncRequestModifier? = nil,
                retrier: LoadRetrier? = nil) {
        self.converter = converter
        self.interceptor = interceptor
        self.retrier = retrier
    }
}
