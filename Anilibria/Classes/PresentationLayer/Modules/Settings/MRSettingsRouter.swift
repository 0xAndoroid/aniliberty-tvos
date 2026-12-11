import UIKit

protocol SettingsRoutable: BaseRoutable, ActionSheetRoute {}

final class SettingsRouter: BaseRouter, SettingsRoutable {}
