import UIKit

protocol NewsRoutable: BaseRoutable, AppUrlRoute {}

final class NewsRouter: BaseRouter, NewsRoutable {}
