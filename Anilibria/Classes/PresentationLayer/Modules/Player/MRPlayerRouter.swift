import UIKit

protocol PlayerRoutable: BaseRoutable, BackRoute, ActionSheetRoute, PlaylistItemSelectionRoute {}

final class PlayerRouter: BaseRouter, PlayerRoutable {}
