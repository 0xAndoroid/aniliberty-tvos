import Foundation
import UIKit

public enum MenuItemType: String {
    case feed, catalog, news, collections, other
}

public final class MenuItem: NSObject {
    let type: MenuItemType
    let icon: UIImage?

    public init(type: MenuItemType, icon: UIImage?) {
        self.type = type
        self.icon = icon
    }

    public override func isEqual(_ object: Any?) -> Bool {
        if let other = object as? MenuItem {
            return self.type == other.type
        }
        return super.isEqual(object)
    }
}

public final class MenuItemsFactory {
    static func create() -> [MenuItem] {
        return [
            MenuItem(type: .feed, icon: .System.news),
            MenuItem(type: .catalog, icon: .System.search),
            MenuItem(type: .news, icon: .iconYoutube),
            MenuItem(type: .collections, icon: .System.book),
            MenuItem(type: .other, icon: .System.dots)
        ]
    }
}
