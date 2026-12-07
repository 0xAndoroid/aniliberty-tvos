import UIKit

protocol ScheduleRoutable: BaseRoutable, SeriesRoute {}

final class ScheduleRouter: BaseRouter, ScheduleRoutable {}
