import UIKit

protocol HistoryRoutable: BaseRoutable, SeriesRoute {}

final class HistoryRouter: BaseRouter, HistoryRoutable {}
