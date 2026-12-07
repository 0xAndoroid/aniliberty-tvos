import UIKit

protocol CatalogRoutable: BaseRoutable, FilterRoute, SearchRoute, SeriesRoute, AppUrlRoute {}

final class CatalogRouter: BaseRouter, CatalogRoutable {}
