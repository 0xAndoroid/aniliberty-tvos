import UIKit

protocol ActionSheetRoutable: BaseRoutable, BackRoute {}

final class ActionSheetRouter: BaseRouter, ActionSheetRoutable {}
