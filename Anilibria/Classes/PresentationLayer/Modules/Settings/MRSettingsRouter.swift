import UIKit

protocol SettingsRoutable: BaseRoutable, ActionSheetRoute, PermissionRoute {}

final class SettingsRouter: BaseRouter, SettingsRoutable {}
