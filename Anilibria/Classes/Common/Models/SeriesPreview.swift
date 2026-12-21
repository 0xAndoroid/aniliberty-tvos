import Foundation

/// The part of a title a poster card shows before the title itself loads.
struct SeriesPreview: Hashable {
    let id: Int
    let name: String
    let poster: URL?

    init(id: Int, name: String, poster: URL?) {
        self.id = id
        self.name = name
        self.poster = poster
    }

    init(_ series: Series) {
        self.init(id: series.id, name: series.name?.main ?? "", poster: series.poster)
    }
}
